# Diagnostics access through Privileged Access Manager (PAM).
# There is no diagnostics service account. PAM grants the diagnostics role directly
# to the Braintrust engineer who requests access, for a limited time.
# At rest, nobody holds the role.
locals {
  diagnostics_group   = "group:byoc-support@braintrustdata.com"
  diagnostics_role_id = "bt_${local.suffix}_diag"
  diagnostics_hours   = 4
  # data/permissions/diagnostics.json defines the roles.
  diagnostics_definitions      = jsondecode(file("${path.module}/data/permissions/diagnostics.json"))
  diagnostics_permissions      = local.diagnostics_definitions.roles.diagnostics.permissions
  diagnostics_predefined_roles = local.diagnostics_definitions.predefined_roles.roles
  diagnostics_revokers = concat(
    [local.diagnostics_group],
    var.diagnostics_approval == "customer" ? var.diagnostics_approvers : [],
  )
  pam_service_agent = "serviceAccount:${replace(local.service_agent_definitions.pam.email, "{organization_id}", data.google_project_ancestry.customer.org_id)}"
}

resource "google_project_iam_custom_role" "diagnostics" {
  project     = data.google_project.customer.project_id
  role_id     = local.diagnostics_role_id
  title       = "Braintrust diagnostics"
  description = local.diagnostics_definitions.roles.diagnostics.description
  permissions = local.diagnostics_permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_custom_role" "diagnostics_revoke" {
  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_diag_revoke"
  title       = "Braintrust diagnostics grant revocation"
  description = local.diagnostics_definitions.roles.diagnostics_revoke.description
  permissions = local.diagnostics_definitions.roles.diagnostics_revoke.permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_member" "pam_service_agent" {
  project    = data.google_project.customer.project_id
  role       = local.service_agent_definitions.pam.role
  member     = local.pam_service_agent
  depends_on = [google_project_service.required]
}

# Engineers can see the entitlement. The group cannot change it.
resource "google_project_iam_member" "diagnostics_pam_viewer" {
  project = data.google_project.customer.project_id
  role    = "roles/privilegedaccessmanager.viewer"
  member  = local.diagnostics_group
}

resource "google_project_iam_member" "diagnostics_revoke" {
  for_each = toset(local.diagnostics_revokers)

  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.diagnostics_revoke.name
  member  = each.value
}

resource "google_privileged_access_manager_entitlement" "diagnostics" {
  entitlement_id       = "bt-${local.suffix}-diag"
  location             = "global"
  parent               = "projects/${data.google_project.customer.project_id}"
  max_request_duration = "${local.diagnostics_hours * 3600}s"

  eligible_users {
    principals = [local.diagnostics_group]
  }

  privileged_access {
    gcp_iam_access {
      resource_type = "cloudresourcemanager.googleapis.com/Project"
      resource      = "//cloudresourcemanager.googleapis.com/projects/${data.google_project.customer.project_id}"

      role_bindings {
        role = google_project_iam_custom_role.diagnostics.name
      }

      dynamic "role_bindings" {
        for_each = local.diagnostics_predefined_roles
        content {
          role = role_bindings.value
        }
      }
    }
  }

  requester_justification_config {
    unstructured {}
  }

  # Braintrust activation has no approval step. Customer approval needs one approver.
  dynamic "approval_workflow" {
    for_each = var.diagnostics_approval == "customer" ? [1] : []
    content {
      manual_approvals {
        require_approver_justification = true
        steps {
          approvals_needed          = 1
          approver_email_recipients = var.diagnostics_notification_emails
          approvers {
            principals = var.diagnostics_approvers
          }
        }
      }
    }
  }

  dynamic "additional_notification_targets" {
    for_each = length(var.diagnostics_notification_emails) > 0 ? [1] : []
    content {
      admin_email_recipients = var.diagnostics_notification_emails
    }
  }

  depends_on = [google_project_iam_member.pam_service_agent]
}
