import base64
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location("loop_bootstrap", Path(__file__).with_name("bootstrap.py"))
bootstrap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bootstrap)


class FakeApi:
    def __init__(self):
        self.secrets = {}
        self.requests = []
        self.pending_worker_checks = 0
        self.installed_workload = None
        self.rollout_observation = None

    def read_secret(self, name, version="latest"):
        values = self.secrets.get(name, [])
        if not values:
            return None
        if version == "latest":
            return values[-1]
        return next(iter(values[int(version) - 1:int(version)]), None)

    def write_secret(self, name, value):
        self.secrets.setdefault(name, []).append(value)
        return {"name": name + "/versions/" + str(len(self.secrets[name]))}

    def access_token(self):
        return "test-token"

    def request(self, url, method="GET", body=None, missing=False):
        self.requests.append((url, method, body))
        if url.endswith("/configmaps/sandbox-rollout") and self.rollout_observation is not None:
            return {"data": self.rollout_observation}
        if "/statefulsets/" in url:
            if missing:
                return self.installed_workload
            ready = self.pending_worker_checks == 0
            self.pending_worker_checks = max(0, self.pending_worker_checks - 1)
            return {"metadata": {"generation": 1}, "spec": {"replicas": 1},
                    "status": {"observedGeneration": 1, "replicas": 1, "updatedReplicas": 1, "readyReplicas": int(ready)}}
        return None if method == "GET" else {}


CHART = "oci://public.ecr.aws/braintrust/helm/sandbox-service:2.24.0@sha256:" + "a" * 64


def config():
    return {
        "project": "test-project", "endpoint": "https://workers.example.gke.goog", "namespace": "braintrust-sandbox",
        "hostname": "workers.sandbox.example.internal", "checkpoint_store": "gs://test-checkpoints/filesystems",
        "secrets": {key: "projects/test-project/secrets/" + key for key in ("seed", "server", "client")},
        "replicas": 1, "node_pool_name": None, "services_version": "v2.24.0", "sandbox_image": None,
        "worker_image": "public.ecr.aws/braintrust/sandbox-service:release-sha", "dns_args": ["--google-project=test-project"],
        "overrides": {"env": [{"name": "CUSTOM_SETTING", "value": "custom"}]},
        "license_secret": "license", "license_version": "latest", "telemetry": "status,logs",
        "helm_url": "https://get.helm.sh/test.tgz", "helm_sha256": "", "chart": CHART,
    }


def helm_archive():
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:gz") as tar:
        content = b"test-helm"
        info = tarfile.TarInfo("linux-amd64/helm")
        info.size = len(content)
        tar.addfile(info, io.BytesIO(content))
    return buffer.getvalue()


class BootstrapTests(unittest.TestCase):
    def test_on_delete_rollout_waits_for_new_workers_to_be_ready(self):
        api = Mock()
        workload = {"metadata": {"generation": 2}, "spec": {"replicas": 1}}
        api.request.side_effect = [
            {**workload, "status": {"observedGeneration": 1, "replicas": 1, "readyReplicas": 1}},
            {**workload, "status": {"observedGeneration": 2, "replicas": 1, "updatedReplicas": 1}},
            {**workload, "status": {"observedGeneration": 2, "replicas": 1, "updatedReplicas": 1, "readyReplicas": 1}},
        ]
        with patch.object(bootstrap.time, "sleep") as sleep, patch.object(bootstrap.time, "monotonic", return_value=0):
            bootstrap.wait_for_workers(api, config(), 10)
        self.assertEqual(api.request.call_count, 3)
        self.assertEqual(sleep.call_count, 2)

    def test_pool_rollout_requires_controller_confirmation_for_the_current_revision(self):
        api, cfg = Mock(), config()
        cfg["node_pool_name"] = "replacement-pool"
        bundles = {key: {"cert": key} for key in ("server", "client")}
        values = bootstrap.worker_values(cfg, bundles, None)
        self.assertEqual(values["workerNodeSelector"], {"cloud.google.com/gke-nodepool": "replacement-pool"})
        controller = {"spec": {"template": {"spec": {"containers": [
            {"name": "worker-controller", "args": ["--configuration-revision=5"]}
        ]}}}}
        workload = {
            "metadata": {"generation": 4, "uid": "workers"},
            "spec": {"replicas": 1},
            "status": {"observedGeneration": 4, "replicas": 1, "updatedReplicas": 1, "readyReplicas": 1,
                       "updateRevision": "replacement-worker"},
        }
        observed = {"workload_uid": "workers", "revision": "replacement-worker", "replicas": "1"}
        api.request.side_effect = [controller, workload, {"data": {**observed, "configuration_revision": "4"}},
                                   workload, {"data": {**observed, "configuration_revision": "5"}}]
        with patch.object(bootstrap.time, "sleep") as sleep, patch.object(bootstrap.time, "monotonic", return_value=0):
            bootstrap.wait_for_workers(api, cfg, 10)
        sleep.assert_called_once_with(5)

    def test_on_delete_rollout_times_out_instead_of_reporting_success(self):
        api = Mock()
        api.request.return_value = {"metadata": {"generation": 1}, "spec": {"replicas": 1},
                                    "status": {"observedGeneration": 1, "replicas": 1, "updatedReplicas": 1}}
        with patch.object(bootstrap.time, "monotonic", return_value=10):
            with self.assertRaisesRegex(RuntimeError, "did not become ready"):
                bootstrap.wait_for_workers(api, config(), 10)

    def test_drain_waits_until_old_workers_are_gone(self):
        api, cfg = Mock(), config()
        cfg["replicas"] = 0
        workload = {"metadata": {"generation": 2}, "spec": {"replicas": 0}}
        api.request.side_effect = [
            {**workload, "spec": {"replicas": 1}, "status": {"observedGeneration": 2, "replicas": 1, "updatedReplicas": 1, "readyReplicas": 1}},
            {**workload, "status": {"observedGeneration": 2, "replicas": 1, "readyReplicas": 1}},
            {**workload, "status": {"observedGeneration": 2}},
        ]
        with patch.object(bootstrap.time, "sleep") as sleep, patch.object(bootstrap.time, "monotonic", return_value=0):
            bootstrap.wait_for_workers(api, cfg, 10)
        self.assertEqual(sleep.call_count, 2)

    def test_readiness_waits_for_the_live_scaled_out_capacity(self):
        api = Mock()
        workload = {"metadata": {"generation": 2}, "spec": {"replicas": 3}}
        api.request.side_effect = [
            {**workload, "status": {"observedGeneration": 2, "replicas": 2, "updatedReplicas": 2, "readyReplicas": 2}},
            {**workload, "status": {"observedGeneration": 2, "replicas": 3, "updatedReplicas": 3, "readyReplicas": 3}},
        ]
        with patch.object(bootstrap.time, "sleep") as sleep, patch.object(bootstrap.time, "monotonic", return_value=0):
            bootstrap.wait_for_workers(api, config(), 10)
        sleep.assert_called_once_with(5)

    def test_readiness_cannot_succeed_below_the_configured_minimum(self):
        api = Mock()
        api.request.return_value = {"metadata": {"generation": 1}, "spec": {"replicas": 0},
                                    "status": {"observedGeneration": 1}}
        with patch.object(bootstrap.time, "monotonic", return_value=10):
            with self.assertRaisesRegex(RuntimeError, "did not become ready"):
                bootstrap.wait_for_workers(api, config(), 10)

    def test_metadata_credentials_include_gke_email_scope_and_are_cached(self):
        opener = Mock()
        opener.open.return_value = io.BytesIO(b'{"access_token":"test-token","expires_in":3600}')
        with patch.object(bootstrap.urllib.request, "build_opener", return_value=opener):
            api = bootstrap.Api()
            self.assertEqual(api.access_token(), "test-token")
            self.assertEqual(api.access_token(), "test-token")
        opener.open.assert_called_once()
        request = opener.open.call_args.args[0]
        scopes = bootstrap.urllib.parse.parse_qs(bootstrap.urllib.parse.urlsplit(request.full_url).query)["scopes"][0]
        self.assertEqual(set(scopes.split(",")), {
            "https://www.googleapis.com/auth/cloud-platform",
            "https://www.googleapis.com/auth/userinfo.email",
        })
        self.assertEqual(request.get_header("Metadata-flavor"), "Google")

    def test_first_install_generates_persists_and_reuses_tls(self):
        api, cfg = FakeApi(), config()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            first = bootstrap.tls_bundles(api, cfg, root)
            second = bootstrap.tls_bundles(api, cfg, root)
            self.assertEqual(first, second)
            self.assertTrue(all(len(versions) == 1 for versions in api.secrets.values()))
            for kind, peer in (("client", "server"), ("server", "client")):
                cert = root / (kind + "-verify.pem")
                ca = root / (kind + "-verify-ca.pem")
                cert.write_text(first[kind]["cert"])
                ca.write_text(first[peer]["ca_cert"])
                subprocess.run(["openssl", "verify", "-CAfile", str(ca), str(cert)], check=True, capture_output=True)
            self.assertNotEqual(first["client"]["ca_cert"], first["server"]["ca_cert"])

    def test_hostname_change_preserves_client_identity_and_ca(self):
        api, cfg = FakeApi(), config()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            first = bootstrap.tls_bundles(api, cfg, root)
            cfg["hostname"] = "workers." + "x" * 50 + ".example.internal"
            second = bootstrap.tls_bundles(api, cfg, root)
            self.assertEqual(first["client"], second["client"])
            self.assertEqual(first["server"]["ca_cert"], second["server"]["ca_cert"])
            cert = root / "server-verify.pem"
            ca = root / "server-verify-ca.pem"
            cert.write_text(second["server"]["cert"])
            ca.write_text(second["client"]["ca_cert"])
            subprocess.run(["openssl", "verify", "-verify_hostname", cfg["hostname"], "-CAfile", str(ca), str(cert)], check=True, capture_output=True)
            self.assertEqual(len(api.secrets[cfg["secrets"]["seed"]]), 1)
            self.assertEqual(len(api.secrets[cfg["secrets"]["server"]]), 2)

    def test_invalid_persisted_bundle_is_not_replaced(self):
        api, cfg = FakeApi(), config()
        with tempfile.TemporaryDirectory() as directory:
            bootstrap.tls_bundles(api, cfg, Path(directory))
            name = cfg["secrets"]["client"]
            api.secrets[name] = [b'{"cert":"incomplete"}']
            with self.assertRaisesRegex(RuntimeError, "refusing to replace"):
                bootstrap.tls_bundles(api, cfg, Path(directory))
            self.assertEqual(api.secrets[name], [b'{"cert":"incomplete"}'])

    def test_first_install_waits_for_workers_and_keeps_keys_out_of_helm(self):
        api, cfg = FakeApi(), config()
        api.pending_worker_checks = 1
        cfg["license_version"] = "1"
        api.secrets["projects/test-project/secrets/license"] = [b"pinned-license", b"newer-license"]
        bundles = {kind: {"cert": kind + "-cert", "key": kind + "-private-key", "ca_cert": kind + "-peer-ca"} for kind in ("server", "client")}
        archive = helm_archive()
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[io.BytesIO(archive)]),
              patch.object(bootstrap.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run,
              patch.object(bootstrap.time, "monotonic", side_effect=[0, 1801]),
              patch.object(bootstrap.time, "sleep") as sleep):
            root = Path(directory)
            bootstrap.install(api, cfg, root)
            values = json.loads((root / "managed.json").read_text())
            self.assertNotIn("private-key", json.dumps(values))
            self.assertEqual(values["env"][0], {"name": "CUSTOM_SETTING", "value": "custom"})
            self.assertIn("secretKeyRef", values["env"][1]["valueFrom"])
            self.assertEqual(values["env"][2]["value"], "status,logs,metrics,traces")
            self.assertEqual((root / "kubeconfig.json").stat().st_mode & 0o777, 0o600)
            args = run.call_args.args[0]
            self.assertIn("--atomic", args)
            self.assertIn("--wait", args)
            self.assertNotIn("test-token", args)
            self.assertEqual(args[4], CHART)
            self.assertEqual(run.call_args.kwargs["env"]["HOME"], str(root))
            sleep.assert_called_once_with(5)
        writes = [(url, body) for url, method, body in api.requests if method in ("POST", "PUT") and body.get("kind") == "Secret"]
        self.assertEqual(len(writes), 3)
        self.assertTrue(all("/namespaces/braintrust-sandbox/" in url for url, _ in writes))
        client = next(body for _, body in writes if body["metadata"]["name"] == "sandbox-client-tls")
        self.assertEqual(base64.b64decode(client["data"]["client.key"]), b"client-private-key")
        telemetry = next(body for _, body in writes if body["metadata"]["name"] == "sandbox-telemetry")
        self.assertEqual(base64.b64decode(telemetry["data"]["license-key"]), b"pinned-license")

    def test_missing_pinned_license_fails_before_helm(self):
        api, cfg = FakeApi(), config()
        cfg["license_version"] = "2"
        api.secrets["projects/test-project/secrets/license"] = [b"available-license"]
        bundles = {kind: {"cert": "cert", "key": "key", "ca_cert": "ca"} for kind in ("server", "client")}
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.subprocess, "run") as helm):
            with self.assertRaisesRegex(RuntimeError, "configured Brainstore license secret version is unavailable"):
                bootstrap.install(api, cfg, Path(directory))
        helm.assert_not_called()

    def test_teardown_restores_capacity_on_drain_failure_and_resumes_zero_replicas(self):
        cfg, api = config(), Mock()
        def controller(replicas, revision):
            return {"metadata": {"resourceVersion": revision}, "spec": {"template": {"spec": {
                "containers": [{"name": "worker-controller", "args": [f"--replicas={replicas}", "--configuration-revision=2"]}]
            }}}}
        api.request.side_effect = [controller(1, "1"), {}, controller(0, "2"), {}]
        success = subprocess.CompletedProcess([], 0)
        with (patch.object(bootstrap, "helm_tools", return_value=("helm", "kubeconfig")),
              patch.object(bootstrap, "wait_for_workers", side_effect=[RuntimeError("busy"), None]) as wait,
              patch.object(bootstrap.subprocess, "run", return_value=success) as helm):
            with self.assertRaisesRegex(RuntimeError, "busy"):
                bootstrap.drain(api, cfg, Path("."))
            self.assertEqual([call.args[0][1] for call in helm.call_args_list], ["status"])
            patches = [call.args[2] for call in api.request.call_args_list if len(call.args) > 1]
            self.assertEqual(patches, [controller(0, "1"), controller(1, "2")])
            api.request.reset_mock()
            api.request.side_effect = None
            api.request.return_value = controller(0, "3")
            bootstrap.drain(api, cfg, Path("."))
            api.request.assert_called_once()
            self.assertEqual(wait.call_args.args[1]["replicas"], 0)
            self.assertEqual([call.args[0][1] for call in helm.call_args_list], ["status", "status", "uninstall"])

    def test_failed_helm_uninstall_restores_capacity_and_reports_the_reason(self):
        api = Mock()
        def controller(replicas, revision):
            return {"metadata": {"resourceVersion": revision}, "spec": {"template": {"spec": {
                "containers": [{"name": "worker-controller", "args": [f"--replicas={replicas}"]}]
            }}}}
        api.request.side_effect = [controller(1, "1"), {}, controller(0, "2"), {}]
        success = subprocess.CompletedProcess([], 0)
        failure = subprocess.CompletedProcess([], 1, stderr="pre-delete hook failed")
        with (patch.object(bootstrap, "helm_tools", return_value=("helm", "kubeconfig")),
              patch.object(bootstrap, "wait_for_workers"),
              patch.object(bootstrap.subprocess, "run", side_effect=[success, failure])):
            with self.assertRaisesRegex(RuntimeError, "pre-delete hook failed"):
                bootstrap.drain(api, config(), Path("."))
        self.assertEqual(api.request.call_args.args[2], controller(1, "2"))

    def test_teardown_requires_absent_release_and_workers_for_a_noop(self):
        api = Mock()
        missing = subprocess.CompletedProcess([], 1, stderr="Error: release: not found")
        with (patch.object(bootstrap, "helm_tools", return_value=("helm", "kubeconfig")),
              patch.object(bootstrap.subprocess, "run", return_value=missing) as helm):
            with self.assertRaisesRegex(RuntimeError, "Could not verify"):
                bootstrap.drain(api, config(), Path("."))
            api.request.return_value = None
            bootstrap.drain(api, config(), Path("."))
            self.assertTrue(all(call.args[0][1] == "status" for call in helm.call_args_list))

    def test_teardown_resumes_a_partial_uninstall_only_after_all_workers_are_gone(self):
        api = Mock()
        status = subprocess.CompletedProcess([], 0, stdout='{"info":{"status":"uninstalling"}}')
        success = subprocess.CompletedProcess([], 0)
        with (patch.object(bootstrap, "helm_tools", return_value=("helm", "kubeconfig")),
              patch.object(bootstrap.subprocess, "run", side_effect=[status, status, success]) as helm):
            api.request.side_effect = [None, None, {"items": [{"metadata": {"name": "sandbox-service-0"}}]}]
            with self.assertRaisesRegex(RuntimeError, "worker pods are still present"):
                bootstrap.drain(api, config(), Path("."))
            helm.assert_called_once()
            api.request.side_effect = [None, None, {"items": []}]
            bootstrap.drain(api, config(), Path("."))
            self.assertIn("--no-hooks", helm.call_args.args[0])

    def test_upgrade_waits_until_the_managed_pool_has_a_confirmed_rollout(self):
        api, cfg = FakeApi(), config()
        api.rollout_observation = {"workload_uid": "workers-uid", "revision": "observed", "replicas": "1"}
        bundles = {kind: {"cert": "cert", "key": "key", "ca_cert": "ca"} for kind in ("server", "client")}
        archive = helm_archive()
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        cases = (
            # Target pool, selector on the live template, update revision, observed generation, floor, wait.
            (None, None, "pending", 2, 1, False),
            ("existing", "existing", "observed", 2, 1, False),
            ("existing", "existing", "observed", 2, 0, True),
            ("replacement", "existing", "observed", 2, 1, True),
            ("replacement", "replacement", "pending", 2, 1, True),
            ("replacement", "replacement", "observed", 1, 1, True),
            ("replacement", "replacement", "observed", 2, 1, False),
        )
        for pool, selector, revision, observed_generation, replicas, should_wait in cases:
            with self.subTest(pool=pool, selector=selector, revision=revision, replicas=replicas, observed_generation=observed_generation):
                cfg["node_pool_name"] = pool
                cfg["replicas"] = replicas
                node_selector = {"cloud.google.com/gke-nodepool": selector} if selector else {}
                api.installed_workload = {
                    "metadata": {"uid": "workers-uid", "generation": 2},
                    "spec": {"replicas": 1, "template": {"spec": {"nodeSelector": node_selector}}},
                    "status": {"observedGeneration": observed_generation, "updateRevision": revision},
                }
                with (tempfile.TemporaryDirectory() as directory,
                      patch.object(bootstrap, "tls_bundles", return_value=bundles),
                      patch.object(bootstrap.urllib.request, "urlopen", return_value=io.BytesIO(archive)),
                      patch.object(bootstrap.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run,
                      patch.object(bootstrap, "wait_for_workers") as wait):
                    bootstrap.install(api, cfg, Path(directory))
                self.assertEqual(wait.call_count, int(should_wait))
                args = run.call_args.args[0]
                self.assertEqual("--wait" in args, should_wait)
                self.assertEqual("--atomic" in args, should_wait)

    def test_chart_must_be_digest_pinned_before_any_cluster_change(self):
        for chart in (
            "oci://public.ecr.aws/braintrust/helm/sandbox-service:2.24.0",
            "oci://public.ecr.aws/braintrust/helm/sandbox-service@sha256:" + "a" * 64,
            "oci://public.ecr.aws/braintrust/helm/sandbox-service:v2.24.0@sha256:" + "a" * 64,
            "oci://example.com/braintrust/helm/sandbox-service:2.24.0@sha256:" + "a" * 64,
            "https://charts.example/worker.tgz",
        ):
            with self.subTest(chart=chart):
                api, cfg = FakeApi(), config()
                cfg["chart"] = chart
                with (tempfile.TemporaryDirectory() as directory,
                      patch.object(bootstrap, "tls_bundles") as tls,
                      patch.object(bootstrap.urllib.request, "urlopen") as urlopen,
                      patch.object(bootstrap.subprocess, "run") as run):
                    with self.assertRaisesRegex(RuntimeError, "digest-pinned ECR Public reference"):
                        bootstrap.install(api, cfg, Path(directory))
                tls.assert_not_called()
                urlopen.assert_not_called()
                run.assert_not_called()
                self.assertEqual(api.requests, [])

    def test_legacy_chart_is_verified_before_install(self):
        api, cfg, archive = FakeApi(), config(), helm_archive()
        worker_chart = b"legacy-package"
        digest = hashlib.sha256(worker_chart).hexdigest()
        cfg["chart"] = (
            f"https://braintrust-cf-us-east-1.s3.amazonaws.com/sandbox-service/{digest}/sandbox-service-0.1.0.tgz"
        )
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        bundles = {kind: {"cert": "cert", "key": "key", "ca_cert": "ca"} for kind in ("server", "client")}
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles) as tls,
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[
                  io.BytesIO(b"wrong-package"), io.BytesIO(worker_chart), io.BytesIO(archive),
              ]),
              patch.object(bootstrap.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as helm):
            with self.assertRaisesRegex(RuntimeError, "Worker chart checksum mismatch"):
                bootstrap.install(api, cfg, Path(directory))
            tls.assert_not_called()
            bootstrap.install(api, cfg, Path(directory))
            chart = Path(directory) / "worker-chart.tgz"
            self.assertIn(str(chart), helm.call_args.args[0])
            self.assertEqual(chart.read_bytes(), worker_chart)

    def test_failed_install_reports_helm_error(self):
        api, cfg, archive = FakeApi(), config(), helm_archive()
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        bundles = {kind: {"cert": "cert", "key": "key", "ca_cert": "ca"} for kind in ("server", "client")}
        failed = subprocess.CompletedProcess([], 1, stderr=b"Error: chart reference digest mismatch")
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[io.BytesIO(archive)]),
              patch.object(bootstrap.subprocess, "run", return_value=failed)):
            with self.assertRaisesRegex(RuntimeError, "digest mismatch"):
                bootstrap.install(api, cfg, Path(directory))

    def test_released_sandbox_image_prewarms_unless_the_caller_supplies_templates(self):
        cfg = config()
        cfg["sandbox_image"] = "registry.example/codex-runtime@sha256:test"
        bundles = {key: {"cert": key} for key in ("server", "client")}
        values = bootstrap.worker_values(cfg, bundles, None)
        self.assertEqual(values["prewarmTemplates"][0]["image"], cfg["sandbox_image"])
        self.assertEqual(values["prewarmTemplates"][0]["resources"], {"vcpu_count": 1, "memory_mib": 2048})
        cfg["overrides"]["prewarmTemplates"] = []
        self.assertNotIn("prewarmTemplates", bootstrap.worker_values(cfg, bundles, None))

    def test_license_only_rotation_changes_the_worker_revision(self):
        cfg = config()
        bundles = {key: {"cert": key} for key in ("server", "client")}
        before = bootstrap.worker_values(cfg, bundles, b"old-license")
        self.assertEqual(bootstrap.worker_values(cfg, bundles, b"old-license"), before)
        rotated = bootstrap.worker_values(cfg, bundles, b"new-license")
        self.assertNotEqual(rotated.pop("tlsRevision"), before.pop("tlsRevision"))
        self.assertEqual(rotated, before)

    def test_caller_overrides_cannot_change_managed_capacity_or_image(self):
        cfg = config()
        cfg["replicas"] = 0
        cfg["overrides"].update(image="stale", replicas=10)
        bundles = {key: {"cert": key} for key in ("server", "client")}
        values = bootstrap.worker_values(cfg, bundles, None)
        self.assertEqual(values["replicas"], 0)
        self.assertEqual(values["image"], cfg["worker_image"])
        self.assertEqual(values["checkpointStore"], cfg["checkpoint_store"])
        self.assertNotIn("env", values)


if __name__ == "__main__":
    unittest.main()
