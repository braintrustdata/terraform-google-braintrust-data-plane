output "bootstrap" {
  description = "Non-secret bootstrap metadata for later registration with Braintrust. It does not establish readiness."
  value = {
    id                               = var.bootstrap_id
    project_id                       = data.google_project.customer.project_id
    project_number                   = tostring(data.google_project.customer.number)
    region                           = var.region
    license_secrets                  = sort(tolist(var.license_secrets))
    license_secret_prefix            = var.license_secret_prefix
    issuable                         = false
    machine_execution_supported      = false
    diagnostics_activation_supported = true
    deployment_service_account       = google_service_account.bootstrap["deployment"].email
    observer_service_account         = google_service_account.bootstrap["observer"].email
    loop_installer_service_account   = google_service_account.bootstrap["installer"].email
    diagnostics = {
      entitlement = google_privileged_access_manager_entitlement.diagnostics.name
      role        = google_project_iam_custom_role.diagnostics.name
      approval    = var.diagnostics_approval
      approvers   = var.diagnostics_approval == "customer" ? sort(var.diagnostics_approvers) : []
      max_hours   = local.diagnostics_hours
    }
    default_compute_editor_removed = var.remove_default_compute_editor
    isolated_worker_dns_roles = {
      zone_list = google_project_iam_custom_role.worker_dns["dns_list"].name
      records   = google_project_iam_custom_role.worker_dns["dns_records"].name
    }
    braintrust_bridge_service_account = var.braintrust_bridge_service_account
    storage_service_account           = local.storage_service_agent_email
    required_apis                     = sort(tolist(local.services))
    service_agents = merge({
      for name, agent in local.platform_service_agents : name => {
        service       = agent.service
        email         = agent.email
        project_roles = [agent.role]
      }
      }, {
      storage = {
        service       = "storage.googleapis.com"
        email         = local.storage_service_agent_email
        project_roles = []
      }
    })
    state = {
      bucket          = google_storage_bucket.state.name
      location        = google_storage_bucket.state.location
      data_locations  = [for location in local.storage["state"].data_locations : upper(location)]
      kms_key         = local.storage_keys["state"]
      kms_key_created = local.storage["state"].kms_key == null
      prefix          = "braintrust-byoc/${var.bootstrap_id}/data-planes/"
    }
    evidence = {
      bucket          = google_storage_bucket.evidence.name
      location        = google_storage_bucket.evidence.location
      data_locations  = [for location in local.storage["evidence"].data_locations : upper(location)]
      kms_key         = local.storage_keys["evidence"]
      kms_key_created = local.storage["evidence"].kms_key == null
      prefix          = "braintrust-byoc/${var.bootstrap_id}/operations/"
    }
  }
}
