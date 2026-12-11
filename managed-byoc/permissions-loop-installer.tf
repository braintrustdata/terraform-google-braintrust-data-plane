# The Loop installer account. The data plane runs the installer as a Kubernetes Job on the
# isolated worker cluster. Workload Identity gives the Job this account, which installs
# Sandbox Service through the worker cluster DNS endpoint.
# The workload identity pool exists only after the first GKE cluster, so the bootstrap cannot
# bind the Job's Kubernetes service account. The deployer makes that one grant (iam_loop_installer).
locals {
  loop_installer_roles           = jsondecode(file("${path.module}/data/permissions/loop-installer.json")).roles
  loop_installer_definition      = local.loop_installer_roles.loop_installer
  loop_installer_rbac_definition = local.loop_installer_roles.loop_installer_rbac
  # With name conditions off, any isolated worker cluster of the project matches.
  loop_installer_cluster_condition = local.name_conditions ? "resource.name.endsWith(${jsonencode("/clusters/${local.isolated_cluster_prefix}-gke-isolated-workers")})" : "resource.name.endsWith(\"-gke-isolated-workers\")"
  loop_installer_permissions = sort(distinct(concat(
    flatten([for role in local.loop_installer_definition.deployment_roles : local.deployment_role_definitions[role].permissions]),
    local.loop_installer_definition.permissions,
  )))
}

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

# Kubernetes RBAC escalation prevention ignores IAM permissions. The Sandbox Service chart creates
# Roles and ClusterRoles, so the installer needs escalate and bind. The condition limits them to the
# isolated worker cluster, so the installer cannot escalate on the primary cluster.
resource "google_project_iam_custom_role" "loop_installer_rbac" {
  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_loop_installer_rbac"
  title       = "Braintrust Loop installer RBAC"
  description = local.loop_installer_rbac_definition.description
  permissions = sort(local.loop_installer_rbac_definition.permissions)
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_member" "loop_installer_rbac" {
  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.loop_installer_rbac.name
  member  = "serviceAccount:${google_service_account.bootstrap["installer"].email}"
  condition {
    title       = "bt_loop_installer_worker_cluster"
    description = "Only the isolated worker cluster of the data plane."
    expression  = local.loop_installer_cluster_condition
  }
}

# The installer reads the Brainstore license and stores it in the worker cluster.
resource "google_secret_manager_secret_iam_member" "loop_installer_license" {
  for_each = local.license_secret_projects

  project   = each.value
  secret_id = each.key
  role      = google_project_iam_custom_role.license[each.value].name
  member    = "serviceAccount:${google_service_account.bootstrap["installer"].email}"
}
