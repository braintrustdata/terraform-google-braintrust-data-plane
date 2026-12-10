mock_provider "time" {}

mock_provider "google-beta" {}

mock_provider "google" {
  mock_data "google_project_ancestry" {
    defaults = { org_id = "123456789" }
  }
  mock_data "google_project" {
    defaults = {
      project_id = "customer-project"
      number     = "123456789012"
      org_id     = "123456789"
      folder_id  = ""
    }
  }
}

variables {
  project_id                        = "customer-project"
  project_number                    = "123456789012"
  region                            = "us-central1"
  bootstrap_id                      = "bsp_019d1234-8abc-7def-8123-456789abc111"
  braintrust_bridge_service_account = "bootstrap-bridge@bridge-project.iam.gserviceaccount.com"
  organization_id                   = "123456789"
  deployment_name                   = "customer"
}

run "default_foundation" {
  command = plan

  assert {
    condition = (
      toset(keys(google_project_iam_custom_role.foundation)) == toset(["observer", "state", "evidence"]) &&
      toset(google_project_iam_custom_role.foundation["state"].permissions) == toset([
        "storage.buckets.get",
        "storage.buckets.getIamPolicy",
        "storage.objects.create",
        "storage.objects.delete",
        "storage.objects.get",
        "storage.objects.list",
        "storage.objects.update",
      ]) &&
      toset(google_project_iam_custom_role.foundation["evidence"].permissions) == toset([
        "storage.buckets.get",
        "storage.buckets.getIamPolicy",
        "storage.objects.create",
        "storage.objects.list",
      ])
    )
    error_message = "Foundation roles must preserve the state and evidence destinations and permissions."
  }

  assert {
    condition     = length(google_cloud_quotas_quota_preference.requested) == 0
    error_message = "Quota requests must require an explicit Terraform input."
  }

  assert {
    condition     = length(google_service_account.bootstrap) == 2 && !contains(keys(google_service_account.bootstrap), "diagnostics")
    error_message = "Diagnostics must not use a service account."
  }

  assert {
    condition = (
      google_privileged_access_manager_entitlement.diagnostics.max_request_duration == "14400s" &&
      google_privileged_access_manager_entitlement.diagnostics.eligible_users[0].principals == toset(["group:byoc-support@braintrustdata.com"]) &&
      length(google_privileged_access_manager_entitlement.diagnostics.approval_workflow) == 0 &&
      length(google_privileged_access_manager_entitlement.diagnostics.requester_justification_config) == 1 &&
      google_project_iam_member.pam_service_agent.member == "serviceAccount:service-org-123456789@gcp-sa-pam.iam.gserviceaccount.com" &&
      google_project_iam_member.diagnostics_pam_viewer.member == "group:byoc-support@braintrustdata.com" &&
      toset(keys(google_project_iam_member.diagnostics_revoke)) == toset(["group:byoc-support@braintrustdata.com"])
    )
    error_message = "By default, Braintrust activates diagnostics through PAM with a justification, for at most 4 hours."
  }

  assert {
    condition = (
      length(google_project_iam_member_remove.default_compute_editor) == 1 &&
      google_project_iam_member_remove.default_compute_editor[0].role == "roles/editor" &&
      google_project_iam_member_remove.default_compute_editor[0].member == "serviceAccount:123456789012-compute@developer.gserviceaccount.com"
    )
    error_message = "By default, the bootstrap removes Editor from the default Compute Engine service account."
  }

  assert {
    condition = alltrue([
      google_storage_bucket.state.deletion_policy == "ABANDON",
      google_storage_bucket.evidence.deletion_policy == "ABANDON",
      !google_storage_bucket.state.force_destroy,
      !google_storage_bucket.evidence.force_destroy,
      google_storage_bucket.state.versioning[0].enabled,
      google_storage_bucket.evidence.versioning[0].enabled,
      google_storage_bucket.state.uniform_bucket_level_access,
      google_storage_bucket.evidence.uniform_bucket_level_access,
      google_storage_bucket.state.public_access_prevention == "enforced",
      google_storage_bucket.evidence.public_access_prevention == "enforced",
    ])
    error_message = "Bootstrap removal must preserve both private, versioned storage buckets."
  }

  assert {
    condition     = alltrue([for service in google_project_service.required : !service.disable_on_destroy && !service.disable_dependent_services])
    error_message = "Bootstrap removal must leave the required APIs enabled."
  }

  assert {
    condition = (
      google_service_account_iam_member.deployment_bridge.member == "serviceAccount:bootstrap-bridge@bridge-project.iam.gserviceaccount.com" &&
      google_service_account_iam_member.observer_group.member == "group:byoc-support@braintrustdata.com" &&
      google_service_account_iam_member.deployment_bridge.role == "roles/iam.serviceAccountTokenCreator"
    )
    error_message = "Trust must use the exact assigned bridge and support group."
  }

  assert {
    condition = (
      !output.bootstrap.issuable &&
      !output.bootstrap.machine_execution_supported && output.bootstrap.diagnostics_activation_supported
    )
    error_message = "The candidate must not advertise accepted issuance or execution."
  }

  assert {
    condition = (
      google_storage_bucket.state.name != google_storage_bucket.evidence.name &&
      output.bootstrap.state.prefix != output.bootstrap.evidence.prefix &&
      google_storage_bucket_iam_member.state.bucket == google_storage_bucket.state.name &&
      google_storage_bucket_iam_member.evidence.bucket == google_storage_bucket.evidence.name
    )
    error_message = "State and evidence grants must use separate storage destinations."
  }
}

run "diagnostics_customer_approval" {
  command = plan

  variables {
    diagnostics_approval            = "customer"
    diagnostics_approvers           = ["group:approvers@customer.example"]
    diagnostics_notification_emails = ["cloud-admin@customer.example"]
    remove_default_compute_editor   = false
  }

  assert {
    condition = (
      length(google_privileged_access_manager_entitlement.diagnostics.approval_workflow) == 1 &&
      google_privileged_access_manager_entitlement.diagnostics.approval_workflow[0].manual_approvals[0].steps[0].approvers[0].principals == toset(["group:approvers@customer.example"]) &&
      google_privileged_access_manager_entitlement.diagnostics.additional_notification_targets[0].admin_email_recipients == toset(["cloud-admin@customer.example"]) &&
      toset(keys(google_project_iam_member.diagnostics_revoke)) == toset(["group:byoc-support@braintrustdata.com", "group:approvers@customer.example"])
    )
    error_message = "Customer approval must require one customer approver and let the approvers revoke grants."
  }

  assert {
    condition     = length(google_project_iam_member_remove.default_compute_editor) == 0 && !output.bootstrap.default_compute_editor_removed
    error_message = "The Editor removal must be optional."
  }

  assert {
    condition     = output.bootstrap.diagnostics.approval == "customer" && jsonencode(output.bootstrap.diagnostics.approvers) == jsonencode(["group:approvers@customer.example"])
    error_message = "The bootstrap output must report the applied approval mode and approvers."
  }
}

run "reject_customer_approval_without_approvers" {
  command = plan

  variables {
    diagnostics_approval = "customer"
  }

  expect_failures = [var.diagnostics_approvers]
}

run "reject_project_outside_organization" {
  command = plan

  override_data {
    target = data.google_project_ancestry.customer
    values = { org_id = "", parent_type = "", parent_id = "" }
  }

  expect_failures = [data.google_project_ancestry.customer]
}

run "reject_wrong_organization" {
  command = plan

  override_data {
    target = data.google_project_ancestry.customer
    values = { org_id = "987654321", parent_type = "organization", parent_id = "987654321" }
  }

  expect_failures = [data.google_project_ancestry.customer]
}

# The direct parent is a folder, so google_project reports no org_id. The ancestry still names another organization.
run "reject_wrong_organization_in_folder" {
  command = plan

  override_data {
    target = data.google_project.customer
    values = { project_id = "customer-project", number = "123456789012", org_id = "", folder_id = "555555555" }
  }
  override_data {
    target = data.google_project_ancestry.customer
    values = { org_id = "987654321", parent_type = "folder", parent_id = "555555555" }
  }

  expect_failures = [data.google_project_ancestry.customer]
}

run "accept_project_in_folder" {
  command = plan

  override_data {
    target = data.google_project.customer
    values = { project_id = "customer-project", number = "123456789012", org_id = "", folder_id = "555555555" }
  }
  override_data {
    target = data.google_project_ancestry.customer
    values = { org_id = "123456789", parent_type = "folder", parent_id = "555555555" }
  }

  assert {
    condition     = google_project_iam_member.pam_service_agent.member == "serviceAccount:service-org-123456789@gcp-sa-pam.iam.gserviceaccount.com"
    error_message = "A project in a folder must use the given organization ID."
  }
}

run "different_bootstrap_namespace" {
  command = plan

  variables {
    bootstrap_id = "bsp_019d1234-8abc-7def-8123-456789abc222"
  }

  assert {
    condition     = output.bootstrap.state.bucket != run.default_foundation.bootstrap.state.bucket
    error_message = "Different bootstrap IDs must produce different storage names."
  }
}

run "reject_project_number_mismatch" {
  command = plan

  variables {
    project_number = "555555555555"
  }

  expect_failures = [data.google_project.customer]
}

run "reject_customer_hosted_bridge" {
  command = plan

  variables {
    braintrust_bridge_service_account = "bootstrap-bridge@customer-project.iam.gserviceaccount.com"
  }

  expect_failures = [data.google_project.customer]
}

run "reject_public_bridge_principal" {
  command = plan

  variables {
    braintrust_bridge_service_account = "allUsers"
  }

  expect_failures = [var.braintrust_bridge_service_account]
}

run "reject_reserved_label_override" {
  command = plan

  variables {
    labels = { braintrust_bootstrap = "another-bootstrap" }
  }

  expect_failures = [var.labels]
}
