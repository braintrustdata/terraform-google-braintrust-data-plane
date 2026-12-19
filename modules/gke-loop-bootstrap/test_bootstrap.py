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
        self.disabled = set()

    def read_secret(self, name, version="latest"):
        values = self.secrets.get(name, [])
        if not values:
            return None
        return values[-1] if version == "latest" else values[int(version) - 1]

    def read_license(self, name):
        values = self.secrets.get(name, [])
        if not values or name in self.disabled:
            return None
        return {"value": values[-1], "version": name + "/versions/" + str(len(values))}

    def write_secret(self, name, value):
        self.secrets.setdefault(name, []).append(value)
        return {"name": name + "/versions/" + str(len(self.secrets[name]))}

    def access_token(self):
        return "test-token"

    def request(self, url, method="GET", body=None, missing=False):
        self.requests.append((url, method, body))
        if "/statefulsets/" in url:
            ready = self.pending_worker_checks == 0
            self.pending_worker_checks = max(0, self.pending_worker_checks - 1)
            return {"metadata": {"generation": 1}, "spec": {"replicas": 1},
                    "status": {"observedGeneration": 1, "replicas": 1, "updatedReplicas": 1, "readyReplicas": int(ready)}}
        return None if method == "GET" else {}


def config():
    return {
        "project": "test-project", "endpoint": "https://workers.example.gke.goog", "namespace": "braintrust-sandbox",
        "hostname": "workers.sandbox.example.internal", "checkpoint_store": "gs://test-checkpoints/filesystems",
        "secrets": {key: "projects/test-project/secrets/" + key for key in ("seed", "server", "client")},
        "replicas": 1, "services_version": "v2.24.0", "dns_args": ["--google-project=test-project"],
        "overrides": {"env": [{"name": "CUSTOM_SETTING", "value": "custom"}]},
        "license_secret": "license", "telemetry": "status,logs", "helm_url": "https://get.helm.sh/test.tgz",
        "helm_sha256": "", "chart_url": "https://charts.example/worker.tgz", "chart_sha256": "",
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

    def test_metadata_timeout_reports_the_last_error(self):
        cases = [
            (bootstrap.urllib.error.HTTPError("http://metadata", 403, "Forbidden", {}, None), "HTTP 403"),
            (bootstrap.urllib.error.URLError(ConnectionRefusedError("refused")), "URLError: refused"),
        ]
        for error, expected in cases:
            opener = Mock()
            opener.open.side_effect = error
            clock = iter([0, 0, 700])
            with patch.object(bootstrap.urllib.request, "build_opener", return_value=opener), \
                    patch.object(bootstrap.time, "monotonic", side_effect=lambda: next(clock)), \
                    patch.object(bootstrap.time, "sleep"):
                with self.assertRaisesRegex(RuntimeError, f"last error: {expected}"):
                    bootstrap.Api().access_token()

    def test_metadata_token_recovers_after_an_error(self):
        opener = Mock()
        opener.open.side_effect = [
            bootstrap.urllib.error.HTTPError("http://metadata", 404, "Not Found", {}, None),
            io.BytesIO(b'{"access_token":"late-token","expires_in":3600}'),
        ]
        with patch.object(bootstrap.urllib.request, "build_opener", return_value=opener), \
                patch.object(bootstrap.time, "monotonic", return_value=0), \
                patch.object(bootstrap.time, "sleep") as sleep:
            api = bootstrap.Api()
            self.assertEqual(api.access_token(), "late-token")
            self.assertEqual(api.access_token(), "late-token")
        self.assertEqual(opener.open.call_count, 2)
        sleep.assert_called_once_with(10)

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

    def test_install_waits_for_draining_workers_and_keeps_keys_out_of_helm(self):
        api, cfg = FakeApi(), config()
        api.pending_worker_checks = 1
        api.secrets["projects/test-project/secrets/license"] = [b"test-license"]
        bundles = {kind: {"cert": kind + "-cert", "key": kind + "-private-key", "ca_cert": kind + "-peer-ca"} for kind in ("server", "client")}
        archive, chart = helm_archive(), b"test-worker-chart"
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        cfg["chart_sha256"] = hashlib.sha256(chart).hexdigest()
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[io.BytesIO(archive), io.BytesIO(chart)]),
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
            self.assertIn(str(root / "worker-chart.tgz"), args)
            self.assertEqual((root / "worker-chart.tgz").read_bytes(), chart)
            sleep.assert_called_once_with(5)
        writes = [(url, body) for url, method, body in api.requests if method in ("POST", "PUT") and body.get("kind") == "Secret"]
        self.assertEqual(len(writes), 3)
        self.assertTrue(all("/namespaces/braintrust-sandbox/" in url for url, _ in writes))
        client = next(body for _, body in writes if body["metadata"]["name"] == "sandbox-client-tls")
        self.assertEqual(base64.b64decode(client["data"]["client.key"]), b"client-private-key")

    def test_chart_checksum_mismatch_prevents_helm_execution(self):
        cfg, archive = config(), helm_archive()
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        cfg["chart_sha256"] = hashlib.sha256(b"expected-chart").hexdigest()
        cfg["license_secret"] = ""
        bundles = {kind: {"cert": "cert", "key": "key", "ca_cert": "ca"} for kind in ("server", "client")}
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[io.BytesIO(archive), io.BytesIO(b"changed-chart")]),
              patch.object(bootstrap.subprocess, "run") as run):
            with self.assertRaisesRegex(RuntimeError, "Worker chart checksum mismatch"):
                bootstrap.install(FakeApi(), cfg, Path(directory))
        run.assert_not_called()

    def test_caller_overrides_cannot_change_managed_capacity_or_image(self):
        cfg = config()
        cfg["replicas"] = 0
        cfg["overrides"].update(image="stale", replicas=10)
        bundles = {key: {"cert": key} for key in ("server", "client")}
        values = bootstrap.worker_values(cfg, bundles, None)
        self.assertEqual(values["replicas"], 0)
        self.assertEqual(values["image"], "public.ecr.aws/braintrust/sandbox-service:v2.24.0")
        self.assertEqual(values["checkpointStore"], cfg["checkpoint_store"])
        self.assertNotIn("env", values)

    def install_with_license(self, api, cfg):
        bundles = {kind: {"cert": kind + "-cert", "key": kind + "-private-key", "ca_cert": kind + "-peer-ca"} for kind in ("server", "client")}
        archive, chart = helm_archive(), b"test-worker-chart"
        cfg["helm_sha256"] = hashlib.sha256(archive).hexdigest()
        cfg["chart_sha256"] = hashlib.sha256(chart).hexdigest()
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value=bundles),
              patch.object(bootstrap.urllib.request, "urlopen", side_effect=[io.BytesIO(archive), io.BytesIO(chart)]),
              patch.object(bootstrap.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run,
              patch.object(bootstrap.time, "monotonic", return_value=0),
              patch.object(bootstrap.time, "sleep")):
            root = Path(directory)
            bootstrap.install(api, cfg, root)
            return json.loads((root / "managed.json").read_text()), run

    def test_missing_license_secret_stops_before_the_chart_changes(self):
        api, cfg = FakeApi(), config()
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value={k: {"cert": k, "key": k, "ca_cert": k} for k in ("server", "client")}),
              patch.object(bootstrap.urllib.request, "urlopen") as urlopen,
              patch.object(bootstrap.subprocess, "run") as run):
            with self.assertRaisesRegex(RuntimeError, "projects/test-project/secrets/license does not exist or its latest version is not enabled"):
                bootstrap.install(api, cfg, Path(directory))
        urlopen.assert_not_called()
        run.assert_not_called()
        self.assertFalse(any(body and body.get("metadata", {}).get("name") == "sandbox-telemetry" for _, _, body in api.requests))

    def test_disabled_latest_license_version_stops_the_install(self):
        api, cfg = FakeApi(), config()
        name = "projects/test-project/secrets/license"
        api.secrets[name] = [b"old-license"]
        api.disabled.add(name)
        with (tempfile.TemporaryDirectory() as directory,
              patch.object(bootstrap, "tls_bundles", return_value={k: {"cert": k, "key": k, "ca_cert": k} for k in ("server", "client")}),
              patch.object(bootstrap.subprocess, "run") as run):
            with self.assertRaisesRegex(RuntimeError, "latest version is not enabled"):
                bootstrap.install(api, cfg, Path(directory))
        run.assert_not_called()

    def test_api_treats_missing_and_disabled_license_versions_as_absent(self):
        api = bootstrap.Api()
        api.access_token = lambda: "token"
        for code in (400, 404):
            error = bootstrap.urllib.error.HTTPError("https://example", code, "error", {}, None)
            with patch.object(bootstrap.urllib.request, "urlopen", side_effect=error):
                self.assertIsNone(api.read_license("projects/p/secrets/license"))
        response = io.BytesIO(json.dumps({"name": "projects/1/secrets/license/versions/7", "payload": {"data": base64.b64encode(b"key").decode()}}).encode())
        with patch.object(bootstrap.urllib.request, "urlopen", return_value=response) as urlopen:
            self.assertEqual(api.read_license("projects/p/secrets/license"), {"value": b"key", "version": "projects/1/secrets/license/versions/7"})
        self.assertTrue(urlopen.call_args.args[0].full_url.endswith("/projects/p/secrets/license/versions/latest:access"))

    def test_other_api_reads_still_fail_on_400(self):
        api = bootstrap.Api()
        api.access_token = lambda: "token"
        error = bootstrap.urllib.error.HTTPError("https://example", 400, "error", {}, None)
        with patch.object(bootstrap.urllib.request, "urlopen", side_effect=error):
            with self.assertRaisesRegex(RuntimeError, "Bootstrap API request failed \\(400\\)"):
                api.read_secret("projects/p/secrets/seed", "1")

    def test_no_license_secret_keeps_workers_unlicensed(self):
        api, cfg = FakeApi(), config()
        cfg["license_secret"] = ""
        values, _ = self.install_with_license(api, cfg)
        self.assertNotIn("env", values)
        self.assertFalse(any(body and body.get("metadata", {}).get("name") == "sandbox-telemetry" for _, _, body in api.requests))

    def test_license_change_changes_the_worker_template_revision(self):
        cfg = config()
        bundles = {key: {"cert": key + "-cert"} for key in ("server", "client")}
        unlicensed = bootstrap.worker_values(cfg, bundles, None)["tlsRevision"]
        self.assertEqual(unlicensed, hashlib.sha256(b"server-certclient-cert").hexdigest())
        first = bootstrap.worker_values(cfg, bundles, "projects/1/secrets/license/versions/1")
        second = bootstrap.worker_values(cfg, bundles, "projects/1/secrets/license/versions/2")
        other = bootstrap.worker_values(cfg, bundles, "projects/1/secrets/other-license/versions/1")
        self.assertEqual(len({unlicensed, first["tlsRevision"], second["tlsRevision"], other["tlsRevision"]}), 4)
        self.assertEqual(first, bootstrap.worker_values(cfg, bundles, "projects/1/secrets/license/versions/1"))
        self.assertEqual({k: v for k, v in first.items() if k != "tlsRevision"}, {k: v for k, v in second.items() if k != "tlsRevision"})

    def test_new_license_version_rolls_workers_without_secret_values_in_helm(self):
        api, cfg = FakeApi(), config()
        name = "projects/test-project/secrets/license"
        api.secrets[name] = [b"first-license-value"]
        first, _ = self.install_with_license(api, cfg)
        api.secrets[name].append(b"second-license-value")
        second, run = self.install_with_license(api, cfg)
        self.assertNotEqual(first["tlsRevision"], second["tlsRevision"])
        self.assertNotIn("license-value", json.dumps(second))
        telemetry = [body for _, _, body in api.requests if body and body.get("metadata", {}).get("name") == "sandbox-telemetry"]
        self.assertEqual(base64.b64decode(telemetry[-1]["data"]["license-key"]), b"second-license-value")
        # The chart's StatefulSet uses OnDelete. The installer waits until the controller replaced every worker.
        self.assertTrue(any("/statefulsets/sandbox-service" in url for url, _, _ in api.requests))


if __name__ == "__main__":
    unittest.main()
