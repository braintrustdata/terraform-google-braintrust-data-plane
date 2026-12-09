# Shared role resources define the foundation roles.
# Identity-specific files define the permission lists and grants.
locals {
  foundation_roles = {
    observer = jsondecode(file("${path.module}/data/permissions/observer.json")).roles.observer
    state    = local.bootstrap_role_definitions.state
    evidence = local.bootstrap_role_definitions.evidence
  }
}

resource "google_project_iam_custom_role" "foundation" {
  for_each = local.foundation_roles

  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_${each.key}"
  title       = "Braintrust bootstrap ${each.key}"
  description = each.value.description
  permissions = each.value.permissions
  depends_on  = [google_project_service.required]
}
