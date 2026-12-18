# The Loop installer account. The data plane runs the installer as a Kubernetes Job on the
# isolated worker cluster. Workload Identity gives the Job this account, which installs
# Sandbox Service through the worker cluster DNS endpoint.
# The workload identity pool exists only after the first GKE cluster, so the bootstrap cannot
# bind the Job's Kubernetes service account. The deployer makes that one grant (iam_loop_installer).
locals {
  loop_installer_definition = jsondecode(file("${path.module}/data/permissions/loop-installer.json")).roles.loop_installer
  loop_installer_permissions = sort(distinct(concat(
    flatten([for role in local.loop_installer_definition.deployment_roles : local.deployment_role_definitions[role].permissions]),
    local.loop_installer_definition.permissions,
  )))
}

# Kubernetes RBAC escalation prevention ignores IAM permissions. The Sandbox Service chart creates
# Roles and ClusterRoles, so the role includes RBAC escalate and bind. GKE does not evaluate IAM
# conditions for Kubernetes API requests, so the grant applies to every cluster in the project.
resource "google_project_iam_custom_role" "loop_installer" {
  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_loop_installer"
  title       = "Braintrust Loop installer"
  description = local.loop_installer_definition.description
  permissions = local.loop_installer_permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_member" "loop_installer" {
  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.loop_installer.name
  member  = "serviceAccount:${google_service_account.bootstrap["installer"].email}"
}

# The installer reads the Brainstore license and stores it in the worker cluster.
resource "google_secret_manager_secret_iam_member" "loop_installer_license" {
  for_each = local.license_secret_projects

  # The project comes from the secret path, like the deployment grant.
  project   = split("/", each.key)[1]
  secret_id = each.key
  role      = google_project_iam_custom_role.license[each.value].name
  member    = "serviceAccount:${google_service_account.bootstrap["installer"].email}"
}

# The installer also reads the per-deployment license secrets under license_secret_prefix.
resource "google_project_iam_member" "loop_installer_license_prefix" {
  count = local.license_prefix_enabled ? 1 : 0

  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.license[var.project_id].name
  member  = "serviceAccount:${google_service_account.bootstrap["installer"].email}"

  condition {
    title      = "bt_license_prefix"
    expression = local.license_prefix_condition
  }
}
