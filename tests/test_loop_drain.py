"""Exercise failed Terraform destroy provisioners with mocked providers only."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
DRAIN = "module.gke_loop_bootstrap[0].terraform_data.drain_loop_workers[0]"


class LoopDrainTests(unittest.TestCase):
    def test_failed_drain_keeps_worker_infrastructure_and_access(self):
        # Provisioner failures cannot be declared with Terraform's expect_failures.
        # The fixture deliberately fails both disable and test cleanup. Its state
        # contains mock resources only; Terraform reports which ones survived.
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "drain.log"
            env = {
                **os.environ,
                "PATH": str(ROOT / "tests/fixtures/bin") + os.pathsep + os.environ["PATH"],
                "LOOP_DRAIN_TEST_EXIT": "1",
                "LOOP_DRAIN_TEST_LOG": str(log),
            }
            result = subprocess.run(
                ["terraform", "test", "-json", "-no-color",
                 "-test-directory=tests/fixtures/failed_loop_drain"],
                cwd=ROOT, env=env, text=True, capture_output=True, timeout=120,
            )
            events = [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
            errors = [event["diagnostic"] for event in events
                      if event.get("diagnostic", {}).get("severity") == "error"]
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertTrue(errors, result.stdout)
            self.assertTrue(all(error.get("address") == DRAIN and
                                error["summary"] == "local-exec provisioner error"
                                for error in errors), errors)
            runs = {event["test_run"]["run"]: event["test_run"]["status"]
                    for event in events if event.get("test_run", {}).get("progress") == "complete"}
            self.assertEqual(runs, {"create_loop": "pass", "disable_loop_with_failed_drain": "error"})
            self.assertEqual(log.read_text().splitlines(), [
                "run jobs execute projects/braintrust-test/locations/us-central1/jobs/loop-setup "
                "--update-env-vars=LOOP_BOOTSTRAP_DRAIN=1 --wait --quiet",
            ] * 2)

        retained = {resource["instance"] for event in events
                    for resource in event.get("test_cleanup", {}).get("failed_resources", [])}
        required = {
            DRAIN,
            "module.gke_loop_bootstrap[0].google_cloud_run_v2_job.install",
            "module.gke_loop_bootstrap[0].google_project_iam_member.installer_cluster[0]",
            'module.gke_loop_bootstrap[0].google_secret_manager_secret_iam_member.installer_read["client"]',
            "module.gke_isolated_workers_cluster[0].google_container_cluster.braintrust",
            "module.gke_isolated_workers_pool[0].google_container_node_pool.this",
            "module.gke_isolated_services_pool[0].google_container_node_pool.this",
            "module.gke_isolated_workers_network[0].google_compute_subnetwork.workers[0]",
            "module.gke_isolated_workers_network[0].google_compute_firewall.runtime_to_workers[0]",
            "module.gke_isolated_workers_network[0].google_dns_managed_zone.discovery[0]",
            "module.gke_isolated_workers_network[0].google_dns_managed_zone_iam_member.isolated_external_dns[0]",
            "module.gke-iam.google_storage_bucket_iam_member.sandbox_filesystems_worker[0]",
            "module.storage.google_storage_bucket.sandbox_filesystems[0]",
            "module.storage.google_kms_crypto_key_iam_member.gcp_project_gcs_cmek[0]",
        }
        self.assertFalse(required - retained, f"Failed drain removed prerequisites: {sorted(required - retained)}")


if __name__ == "__main__":
    unittest.main()
