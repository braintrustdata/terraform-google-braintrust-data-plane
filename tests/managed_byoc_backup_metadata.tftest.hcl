mock_provider "google" {
  mock_data "google_project" {
    defaults = { project_id = "braintrust-test", number = "123456789012" }
  }
  mock_data "google_project_ancestry" {
    defaults = { org_id = "987654321012" }
  }
}
mock_provider "google-beta" {}
mock_provider "time" {}

run "backup_metadata_survives_instance_name_conditions" {
  command = plan
  module { source = "./managed-byoc" }
  variables {
    project_id                        = "braintrust-test"
    project_number                    = "123456789012"
    organization_id                   = "987654321012"
    region                            = "us-central1"
    bootstrap_id                      = "bsp_01a29b0f-9af5-75a2-8369-75d6b28a4318"
    braintrust_bridge_service_account = "bootstrap-bridge@braintrust-internal.iam.gserviceaccount.com"
    deployment_name                   = "braintrust"
    enable_name_conditions            = true
  }

  assert {
    condition = (
      contains(google_project_iam_custom_role.deployment["read"].permissions, "cloudsql.instances.list") &&
      contains(google_project_iam_custom_role.deployment["read"].permissions, "cloudsql.backupRuns.get") &&
      length(google_project_iam_member.deployment["read"].condition) == 0
    )
    error_message = "Deleted-instance backup metadata must remain readable at project scope when instance name conditions are enabled."
  }

  assert {
    condition = (
      length(google_project_iam_member.deployment["sql"].condition) == 1 &&
      strcontains(google_project_iam_member.deployment["sql"].condition[0].expression, "projects/braintrust-test/instances/braintrust-") &&
      google_project_iam_custom_role.deployment["sql"].permissions == toset([
        "cloudsql.backupRuns.list", "cloudsql.instances.create", "cloudsql.instances.delete",
        "cloudsql.instances.get", "cloudsql.instances.update",
      ])
    )
    error_message = "Moving backup metadata reads must preserve the instance lifecycle name condition and permission set."
  }

  assert {
    condition = alltrue([
      for permission in google_project_iam_custom_role.deployment["read"].permissions :
      !startswith(permission, "cloudsql.") || contains(["cloudsql.instances.list", "cloudsql.backupRuns.get"], permission)
    ])
    error_message = "Project-wide SQL access must be limited to the metadata permissions required by the project backup API."
  }
}
