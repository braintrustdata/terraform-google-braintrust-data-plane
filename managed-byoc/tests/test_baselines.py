import hashlib
import json
import re
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class BaselineTests(unittest.TestCase):
    def test_quota_baseline_sources(self):
        directory = ROOT / "data"
        source = json.loads((directory / "source.json").read_text())
        self.assertRegex(source["commit"], "^[0-9a-f]{40}$")
        for name, entry in source["files"].items():
            self.assertEqual(hashlib.sha256((directory / name).read_bytes()).hexdigest(), entry["sha256"], name)

    def test_contract_version(self):
        contract = json.loads((ROOT / "data" / "contract.json").read_text())
        self.assertEqual(contract, {"contract": 4})

    def test_customer_root_forwards_all_inputs(self):
        repository = ROOT.parent
        example = ROOT / "examples/customer"
        inputs = set(re.findall(r'variable "([^"]+)"', (ROOT / "variables.tf").read_text()))
        customer_inputs = set(re.findall(r'variable "([^"]+)"', (example / "variables.tf").read_text()))
        self.assertEqual(inputs, customer_inputs)
        main = (example / "main.tf").read_text()
        for name in inputs:
            self.assertRegex(main, rf"\b{name}\s*=\s*var\.{name}\b")
        for directory in [repository, repository / "examples/braintrust-data-plane", repository / "examples/braintrust-data-plane-gke-standard"]:
            text = "\n".join(p.read_text() for p in directory.glob("*.tf"))
            self.assertNotIn("managed-byoc", text)

    def test_no_temporary_grants_or_shell_execution(self):
        text = "\n".join(p.read_text() for p in ROOT.glob("*.tf"))
        for forbidden in ["local-exec", "remote-exec", "google_project_iam_policy", "google_project_iam_binding", "google_service_account_key", "google_project_iam_audit_config"]:
            self.assertNotIn(forbidden, text)
        self.assertNotIn('bootstrap["diagnostics"]', text)
        # Diagnostics uses PAM only. The entitlement grants the role, never impersonation.
        diagnostics = (ROOT / "permissions-diagnostics.tf").read_text()
        self.assertIn("google_privileged_access_manager_entitlement", diagnostics)
        self.assertNotIn("serviceAccountTokenCreator", diagnostics)
        self.assertFalse((ROOT / "scripts/quotas/request-quotas.sh").exists())

    def test_permissions_live_in_json(self):
        # Customers review the exact permissions in data/permissions. Terraform only loads them.
        for path in ROOT.glob("*.tf"):
            self.assertNotRegex(path.read_text(), r'permissions\s*=\s*\[\s*"', path.name)
            self.assertNotRegex(path.read_text(), r'_permissions\s*=\s*\[', path.name)
        # Service agent roles also live in JSON.
        for name in ["service-agents.tf", "storage.tf"]:
            self.assertNotIn('"roles/', (ROOT / name).read_text(), name)
        self.assertNotIn("serviceAgent", (ROOT / "permissions-diagnostics.tf").read_text().replace("service_agent", ""))
        files = sorted((ROOT / "data/permissions").rglob("*.json"))
        self.assertTrue(files)
        for path in files:
            data = json.loads(path.read_text())
            roles = data.get("roles", {})
            lists = [role["permissions"] for role in roles.values() if isinstance(role, dict) and "permissions" in role]
            lists += [data["includedPermissions"]] if "includedPermissions" in data else []
            for permissions in lists:
                self.assertTrue(permissions, path.name)
                self.assertEqual(len(permissions), len(set(permissions)), path.name)
                self.assertFalse([p for p in permissions if "*" in p], path.name)
            for name, role in roles.items():
                if isinstance(role, dict) and "permissions" in role:
                    self.assertEqual(role["permissions"], sorted(role["permissions"]), f"{path.name}: {name}")

    def test_firewall_matches_network_module(self):
        # The network module owns its firewall role. The deployer gets the same permissions.
        module_role = json.loads((ROOT.parent / "modules/gke-isolated-workers-network/roles/worker-firewall.json").read_text())
        deployer = json.loads((ROOT / "data/permissions/deployment.json").read_text())["roles"]["firewall"]
        self.assertEqual(sorted(module_role["includedPermissions"]), deployer["permissions"])
        self.assertEqual(deployer["group"], "data_plane")

    def test_main_module_reads_no_bootstrap_files(self):
        # The main module must deploy without the bootstrap. It must not read files from managed-byoc.
        for path in list(ROOT.parent.glob("*.tf")) + list((ROOT.parent / "modules").rglob("*.tf")):
            if ".terraform" in path.parts:
                continue
            self.assertNotIn("managed-byoc", path.read_text(), path)


if __name__ == "__main__":
    unittest.main()
