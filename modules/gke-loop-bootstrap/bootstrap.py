"""Install isolated Loop workers. Credentials stay in Secret Manager and the cluster."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

CHART_REFERENCE = re.compile(r"oci://public\.ecr\.aws/braintrust/helm/sandbox-service:[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?@sha256:[0-9a-f]{64}")
LEGACY_CHART_REFERENCE = re.compile(
    r"https://braintrust-cf-us-east-1[.]s3[.]amazonaws[.]com/sandbox-service/"
    r"([0-9a-f]{64})/sandbox-service-0[.]1[.]0[.]tgz"
)


NODE_POOL_LABEL = "cloud.google.com/gke-nodepool"


class Api:
    def __init__(self):
        self.token = None
        self.expires = 0

    def access_token(self):
        if time.monotonic() >= self.expires:
            # GKE needs the email scope to identify the service account.
            query = urllib.parse.urlencode({"scopes": "https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email"})
            req = urllib.request.Request(
                "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token?" + query,
                headers={"Metadata-Flavor": "Google"},
            )
            opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
            with opener.open(req, timeout=10) as response:
                value = json.load(response)
            self.token = value["access_token"]
            self.expires = time.monotonic() + value["expires_in"] - 60
        return self.token

    def request(self, url, method="GET", body=None, missing=False, content_type="application/json"):
        deadline = time.monotonic() + 120
        while True:
            request = urllib.request.Request(
                url,
                data=None if body is None else json.dumps(body).encode(),
                method=method,
                headers={"Authorization": "Bearer " + self.access_token(), "Content-Type": content_type},
            )
            try:
                with urllib.request.urlopen(request, timeout=30) as response:
                    return json.load(response)
            except urllib.error.HTTPError as error:
                if error.code == 404 and missing:
                    return None
                if error.code not in (403, 429, 500, 502, 503, 504) or time.monotonic() >= deadline:
                    raise RuntimeError(f"Bootstrap API request failed ({error.code})") from None
                time.sleep(5)

    def read_secret(self, name, version="latest"):
        value = self.request(f"https://secretmanager.googleapis.com/v1/{name}/versions/{version}:access", missing=True)
        return None if value is None else base64.b64decode(value["payload"]["data"])

    def write_secret(self, name, value):
        return self.request(
            f"https://secretmanager.googleapis.com/v1/{name}:addVersion", "POST",
            {"payload": {"data": base64.b64encode(value).decode()}},
        )


def private_file(path, value):
    path.write_text(value)
    path.chmod(0o600)
    return str(path)


def openssl(*args):
    result = subprocess.run(["openssl", *args], capture_output=True)
    if result.returncode:
        raise RuntimeError("Bootstrap certificate operation failed")


def create_ca(directory, name):
    key, cert = directory / (name + ".key"), directory / (name + ".pem")
    openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
            "-keyout", str(key), "-out", str(cert), "-days", "3650", "-sha256", "-subj", "/CN=" + name,
            "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign")
    return {"key": key.read_text(), "cert": cert.read_text()}


def create_identity(directory, ca, name, hostname=None):
    key, csr, cert = directory / (name + ".key"), directory / (name + ".csr"), directory / (name + ".pem")
    ca_key = private_file(directory / (name + "-ca.key"), ca["key"])
    ca_cert = private_file(directory / (name + "-ca.pem"), ca["cert"])
    openssl("req", "-new", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
            "-keyout", str(key), "-out", str(csr), "-subj", "/CN=" + name)
    extensions = "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage="
    extensions += "serverAuth\nsubjectAltName=DNS:" + hostname + "\n" if hostname else "clientAuth\n"
    ext = private_file(directory / (name + ".ext"), extensions)
    openssl("x509", "-req", "-in", str(csr), "-CA", ca_cert, "-CAkey", ca_key, "-set_serial", str(secrets.randbits(128)),
            "-days", "3650", "-sha256", "-extfile", ext, "-out", str(cert))
    return {"cert": cert.read_text(), "key": key.read_text()}


def tls_bundles(api, config, directory):
    names = config["secrets"]
    seed_bytes = api.read_secret(names["seed"], "1")
    if seed_bytes is None:
        seed = {kind: create_ca(directory, "sandbox-" + kind + "-ca") for kind in ("server", "client")}
        api.write_secret(names["seed"], json.dumps(seed).encode())
        # Version one is canonical if two first-time installers race.
        seed_bytes = api.read_secret(names["seed"], "1")
    seed = json.loads(seed_bytes)
    bundles = {}
    for kind, peer in (("server", "client"), ("client", "server")):
        existing = api.read_secret(names[kind])
        if existing is not None:
            bundle = json.loads(existing)
            if not all(isinstance(bundle.get(field), str) and bundle[field] for field in ("cert", "key", "ca_cert")):
                raise RuntimeError("Stored TLS bundle is invalid; refusing to replace it")
            if bundle["ca_cert"] != seed[peer]["cert"]:
                raise RuntimeError("Stored TLS trust roots differ; refusing to rotate them")
            if kind == "client" or bundle.get("hostname") == config["hostname"]:
                bundles[kind] = bundle
                continue
        bundle = create_identity(directory, seed[kind], "sandbox-" + kind, config["hostname"] if kind == "server" else None)
        bundle["ca_cert"] = seed[peer]["cert"]
        if kind == "server":
            bundle["hostname"] = config["hostname"]
        api.write_secret(names[kind], json.dumps(bundle).encode())
        bundles[kind] = bundle
    return bundles


def kube_upsert(api, endpoint, namespace, name, data):
    url = f"{endpoint}/api/v1/namespaces/{namespace}/secrets/{name}"
    previous = api.request(url, missing=True)
    metadata = {"name": name, "namespace": namespace}
    if previous:
        for field in ("resourceVersion", "annotations", "labels", "ownerReferences"):
            if field in previous["metadata"]:
                metadata[field] = previous["metadata"][field]
    body = {"apiVersion": "v1", "kind": "Secret", "metadata": metadata, "type": "Opaque",
            "data": {key: base64.b64encode(value.encode()).decode() for key, value in data.items()}}
    if previous:
        api.request(url, "PUT", body)
    else:
        api.request(f"{endpoint}/api/v1/namespaces/{namespace}/secrets", "POST", body)


def worker_values(config, bundles, license_key):
    revision = hashlib.sha256((bundles["server"]["cert"] + bundles["client"]["cert"]).encode())
    if license_key is not None:
        revision.update(hashlib.sha256(license_key).digest())
    values = {
        "hostname": config["hostname"], "image": config["worker_image"],
        "replicas": config["replicas"], "gitResources": True, "nodePrep": {"enabled": True}, "tlsRevision": revision.hexdigest(),
        "externalDns": {"enabled": True, "provider": "google", "extraArgs": config["dns_args"]},
        "filesystemRetention": True, "checkpointStore": config["checkpoint_store"],
    }
    if config["node_pool_name"]:
        values["workerNodeSelector"] = {NODE_POOL_LABEL: config["node_pool_name"]}
    if config["sandbox_image"] and "prewarmTemplates" not in config["overrides"]:
        values["prewarmTemplates"] = [{
            "image": config["sandbox_image"],
            "resources": {"vcpu_count": 1, "memory_mib": 2048},
            "mounts": [],
            "durable_file_systems": [],
            "policy": {"networking": {"type": "disabled"}, "credentials": []},
            "default_workdir": "/home/exo/workspace",
        }]
    if license_key is not None:
        managed = ("BRAINSTORE_LICENSE_KEY", "BRAINSTORE_CONTROL_PLANE_TELEMETRY", "BRAINTRUST_ENV")
        values["env"] = [item for item in config["overrides"].get("env") or [] if item["name"] not in managed] + [
            {"name": managed[0], "valueFrom": {"secretKeyRef": {"name": "sandbox-telemetry", "key": "license-key"}}},
            {"name": managed[1], "value": ",".join(filter(None, [config["telemetry"], "metrics", "traces"]))},
            {"name": managed[2], "value": "customer"},
        ]
    return values


def worker_statefulset_url(config):
    return f"{config['endpoint']}/apis/apps/v1/namespaces/{config['namespace']}/statefulsets/sandbox-service"


def worker_rollout_observation(api, config):
    url = f"{config['endpoint']}/api/v1/namespaces/{config['namespace']}/configmaps/sandbox-rollout"
    return (api.request(url, missing=True) or {}).get("data", {})


def can_upgrade_async(api, config):
    observation = worker_rollout_observation(api, config)
    completed_uid = observation.get("workload_uid")
    if not completed_uid:
        return False
    workload = api.request(worker_statefulset_url(config), missing=True)
    if workload is None or workload["metadata"]["uid"] != completed_uid:
        return False
    pool_name = config["node_pool_name"]
    if not pool_name:
        return True

    # A retry can see the new selector while the controller is still draining the old pool.
    pod_spec = workload["spec"]["template"]["spec"]
    status = workload.get("status", {})
    completed_revision = observation.get("revision")
    return (
        pod_spec.get("nodeSelector", {}).get(NODE_POOL_LABEL) == pool_name
        and status.get("observedGeneration", 0) >= workload["metadata"]["generation"]
        and bool(completed_revision)
        and completed_revision == status.get("updateRevision")
        and observation.get("replicas") == str(workload["spec"]["replicas"])
    )


def wait_for_workers(api, config, deadline):
    # Helm skips readiness for OnDelete StatefulSets; the worker controller owns replacement.
    base = f"{config['endpoint']}/apis/apps/v1/namespaces/{config['namespace']}"
    configuration_revision = None
    if config["node_pool_name"]:
        deployment = api.request(f"{base}/deployments/sandbox-worker-controller")
        containers = deployment["spec"]["template"]["spec"]["containers"]
        args = next(container["args"] for container in containers if container["name"] == "worker-controller")
        configuration_revision = next(arg.partition("=")[2] for arg in args if arg.startswith("--configuration-revision="))
    while True:
        workload = api.request(worker_statefulset_url(config))
        status, replicas = workload.get("status", {}), workload["spec"]["replicas"]
        capacity_ready = replicas == 0 if config["replicas"] == 0 else replicas >= config["replicas"]
        if (status.get("observedGeneration", 0) >= workload["metadata"]["generation"]
                and capacity_ready
                and all(status.get(field, 0) == replicas for field in ("replicas", "updatedReplicas", "readyReplicas"))):
            if configuration_revision is None:
                return
            # The controller publishes this for the new revision after draining old
            # workers and discovering the retained workers.
            observation = worker_rollout_observation(api, config)
            if (observation.get("workload_uid") == workload["metadata"]["uid"]
                    and observation.get("revision") == status["updateRevision"]
                    and observation.get("configuration_revision") == configuration_revision
                    and observation.get("replicas") == str(replicas)):
                return
        if time.monotonic() >= deadline:
            raise RuntimeError("Worker replicas did not become ready; inspect worker rollout events")
        time.sleep(5)


def validate_worker_endpoint(config):
    if not re.fullmatch(r"[a-zA-Z0-9.-]+", config["hostname"]):
        raise RuntimeError("Invalid worker hostname")
    if not re.fullmatch(r"https://[a-zA-Z0-9.-]+\.gke\.goog", config["endpoint"]):
        raise RuntimeError("Worker bootstrap requires the IAM-authenticated GKE DNS endpoint")

def helm_tools(api, config, directory):
    with urllib.request.urlopen(config["helm_url"], timeout=60) as response:
        archive = response.read()
    if hashlib.sha256(archive).hexdigest() != config["helm_sha256"]:
        raise RuntimeError("Helm binary checksum mismatch")
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        helm = directory / "helm"
        helm.write_bytes(tar.extractfile("linux-amd64/helm").read())
        helm.chmod(0o700)
    kubeconfig = private_file(directory / "kubeconfig.json", json.dumps({
        "apiVersion": "v1", "kind": "Config", "current-context": "workers",
        "clusters": [{"name": "workers", "cluster": {"server": config["endpoint"]}}],
        "users": [{"name": "installer", "user": {"token": api.access_token()}}],
        "contexts": [{"name": "workers", "context": {"cluster": "workers", "user": "installer", "namespace": config["namespace"]}}],
    }))
    return helm, kubeconfig


def controller_args(controller):
    containers = controller["spec"]["template"]["spec"]["containers"]
    return next(container["args"] for container in containers if container["name"] == "worker-controller")


def set_controller_args(api, url, controller, args):
    api.request(url, "PATCH", {
        "metadata": {"resourceVersion": controller["metadata"]["resourceVersion"]},
        "spec": {"template": {"spec": {"containers": [{"name": "worker-controller", "args": args}]}}},
    }, content_type="application/strategic-merge-patch+json")


def drain(api, config, directory):
    validate_worker_endpoint(config)
    namespace = config["namespace"]
    helm, kubeconfig = helm_tools(api, config, directory)
    env = {**os.environ, "KUBECONFIG": kubeconfig}
    status = subprocess.run([str(helm), "status", "sandbox-service", "--namespace", namespace, "--output", "json"],
                            env=env, capture_output=True, text=True, timeout=60)
    endpoint = config["endpoint"]
    worker_url = f"{endpoint}/apis/apps/v1/namespaces/{namespace}/statefulsets/sandbox-service"
    if status.returncode and "release: not found" not in status.stderr:
        raise RuntimeError("Could not verify the Sandbox Service release; inspect the worker cluster")

    controller_url = f"{endpoint}/apis/apps/v1/namespaces/{namespace}/deployments/sandbox-worker-controller"
    controller = None if status.returncode else api.request(controller_url, missing=True)
    uninstall_flags = []
    restore_args = None
    if controller is None:
        workload = api.request(worker_url, missing=True)
        if workload is not None and (status.returncode or workload["spec"].get("replicas") != 0):
            raise RuntimeError("Could not verify the Sandbox Service drain; workers still require their controller")
        pods = api.request(f"{endpoint}/api/v1/namespaces/{namespace}/pods?labelSelector=app%3Dsandbox-service", missing=True)
        if pods and pods["items"]:
            raise RuntimeError("Could not verify the Sandbox Service drain; worker pods are still present")
        if status.returncode:
            return
        # A previous uninstall can remove the hook's ServiceAccount or Role.
        # Resume without the hook only after verifying the workloads are gone.
        if json.loads(status.stdout)["info"]["status"] == "uninstalling":
            uninstall_flags.append("--no-hooks")
    else:
        args = controller_args(controller)
        zero = ["--replicas=0" if arg.startswith("--replicas=") else arg for arg in args]
        if "--replicas=0" not in zero:
            raise RuntimeError("Sandbox Service controller has no worker replica argument")
        if args != zero:
            # Keep the configuration revision so the pre-delete hook checks this drain.
            set_controller_args(api, controller_url, controller, zero)
            restore_args = args

    try:
        if controller is not None:
            print("Draining Loop workers", flush=True)
            wait_for_workers(api, {**config, "replicas": 0}, time.monotonic() + 2400)
        result = subprocess.run([str(helm), "uninstall", "sandbox-service", "--namespace", namespace,
                                 "--wait", "--timeout", "120s", *uninstall_flags],
                                env=env, capture_output=True, text=True, timeout=150)
        if result.returncode:
            reason = (result.stderr or "").strip()
            raise RuntimeError(f"Sandbox Service uninstall failed: {reason or 'inspect the sandbox-check-drained hook and retry'}")
    except (OSError, RuntimeError, subprocess.TimeoutExpired):
        if restore_args is not None:
            try:
                current = api.request(controller_url, missing=True)
                if current is not None and controller_args(current) == zero:
                    set_controller_args(api, controller_url, current, restore_args)
            except (OSError, RuntimeError):
                print("Could not restore worker capacity; rerun the installer to keep Loop enabled", flush=True)
        raise


def install(api, config, directory):
    validate_worker_endpoint(config)
    chart = config["chart"]
    legacy = LEGACY_CHART_REFERENCE.fullmatch(chart)
    if not CHART_REFERENCE.fullmatch(chart) and legacy is None:
        raise RuntimeError("Worker chart must be a digest-pinned ECR Public reference")
    if legacy is not None:
        with urllib.request.urlopen(chart, timeout=60) as response:
            archive = response.read()
        if hashlib.sha256(archive).hexdigest() != legacy.group(1):
            raise RuntimeError("Worker chart checksum mismatch")
        chart = directory / "worker-chart.tgz"
        chart.write_bytes(archive)
    print("Preparing persistent worker TLS", flush=True)
    bundles = tls_bundles(api, config, directory)
    print("Configuring worker namespace and credentials", flush=True)
    endpoint, namespace = config["endpoint"], config["namespace"]
    # This also waits for the new installer's IAM grant to propagate.
    if api.request(f"{endpoint}/api/v1/namespaces/{namespace}", missing=True) is None:
        api.request(endpoint + "/api/v1/namespaces", "POST", {"apiVersion": "v1", "kind": "Namespace", "metadata": {"name": namespace}})
    client, server = bundles["client"], bundles["server"]
    kube_upsert(api, endpoint, namespace, "sandbox-client-tls", {"client.pem": client["cert"], "client.key": client["key"], "server-ca.pem": client["ca_cert"]})
    kube_upsert(api, endpoint, namespace, "sandbox-tls", {"cert.pem": server["cert"], "key.pem": server["key"], "ca_cert.pem": server["ca_cert"]})
    license_key = None
    if config["license_secret"]:
        secret_name = f"projects/{config['project']}/secrets/{config['license_secret']}"
        version = config["license_version"]
        license_key = api.read_secret(secret_name, version)
        if license_key is None and version != "latest":
            raise RuntimeError("The configured Brainstore license secret version is unavailable")
        if license_key is not None:
            kube_upsert(api, endpoint, namespace, "sandbox-telemetry", {"license-key": license_key.decode()})
    helm, kubeconfig = helm_tools(api, config, directory)
    overrides = private_file(directory / "overrides.json", json.dumps(config["overrides"]))
    managed = private_file(directory / "managed.json", json.dumps(worker_values(config, bundles, license_key)))
    wait_for_readiness = config["replicas"] == 0 or not can_upgrade_async(api, config)
    print("Applying Sandbox Service chart", flush=True)
    readiness_args = ["--wait", "--atomic"] if wait_for_readiness else []
    # Filesystem-preserving replacement can spend 30 minutes draining a worker.
    deadline = time.monotonic() + 2400
    # Helm keeps its registry config and chart cache under HOME, so keep them in the temporary directory.
    result = subprocess.run([str(helm), "upgrade", "--install", "sandbox-service", str(chart), "--namespace", namespace,
                             "--values", overrides, "--values", managed, *readiness_args, "--timeout", "2400s", "--history-max", "5"],
                            env={**os.environ, "KUBECONFIG": kubeconfig, "HOME": str(directory)}, capture_output=True)
    if result.returncode:
        # Helm now pulls the chart itself, so include its error to tell a pull failure from a rollout failure.
        detail = result.stderr.decode(errors="replace")[-2000:]
        raise RuntimeError(f"Worker chart installation failed (exit {result.returncode}); inspect worker rollout events: {detail}")
    if wait_for_readiness:
        wait_for_workers(api, config, deadline)
    print("Sandbox Service chart applied; TLS retained in Secret Manager")


def main():
    os.umask(0o077)
    config = json.loads(os.environ["LOOP_BOOTSTRAP_CONFIG"])
    with tempfile.TemporaryDirectory() as path:
        operation = drain if os.environ.get("LOOP_BOOTSTRAP_DRAIN") == "1" else install
        operation(Api(), config, Path(path))


if __name__ == "__main__":
    main()
