# These runs plan the root module. They prove that the root inputs reach the resources and the data_retention output.
# The output reads the final backup and the deletion policies from the resources, not from the variables.

mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}

mock_provider "google" {
  # The apply run needs resource IDs that pass the provider validation.
  mock_resource "google_service_account" {
    defaults = {
      id    = "projects/braintrust-test/serviceAccounts/mock@braintrust-test.iam.gserviceaccount.com"
      email = "mock@braintrust-test.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_compute_network" {
    defaults = {
      id        = "projects/braintrust-test/global/networks/primary"
      self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    }
  }

  override_data {
    target = data.google_client_config.current
    values = {
      region = "us-central1"
    }
  }

  override_data {
    target = data.google_project.current
    values = {
      number     = "123456789012"
      project_id = "braintrust-test"
    }
  }
}

mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name = "retention-test"
}

run "root_defaults_reach_the_resources" {
  command = plan

  assert {
    condition     = output.data_retention.postgres_final_backup_retention_days == 30
    error_message = "The root default must give the instance a final backup of 30 days."
  }
  assert {
    condition     = output.data_retention.kms_key_deletion_policy == "ABANDON"
    error_message = "The root default must give the KMS key the ABANDON policy."
  }
  assert {
    condition     = output.data_retention.gcs_bucket_deletion_policy == null
    error_message = "The root default must leave the bucket deletion policy unset."
  }
  assert {
    condition     = output.data_retention.gcs_force_destroy == false
    error_message = "The root default must not force the deletion of bucket objects."
  }
}

run "root_values_reach_the_resources" {
  command = plan

  variables {
    postgres_final_backup_retention_days = null
    kms_key_deletion_policy              = "DELETE"
    gcs_bucket_deletion_policy           = "ABANDON"
    # The module creates the access log bucket only if a logging configuration exists.
    gcs_brainstore_logging_config = {}
  }

  assert {
    condition     = output.data_retention.postgres_final_backup_retention_days == null
    error_message = "A null root value must disable the final backup of the instance."
  }
  assert {
    condition     = output.data_retention.kms_key_deletion_policy == "DELETE"
    error_message = "The root value must reach the KMS key."
  }
  assert {
    condition = alltrue([
      output.data_retention.data_bucket_deletion_policies.brainstore == "ABANDON",
      output.data_retention.data_bucket_deletion_policies.api == "ABANDON",
      output.data_retention.data_bucket_deletion_policies.access_logs == "ABANDON",
    ])
    error_message = "The root value must reach each data bucket."
  }
}

run "root_retention_is_configurable" {
  command = plan

  variables {
    postgres_final_backup_retention_days = 90
    gcs_bucket_deletion_policy           = "PREVENT"
  }

  assert {
    condition     = output.data_retention.postgres_final_backup_retention_days == 90
    error_message = "The root retention value must reach the instance."
  }
  assert {
    condition     = output.data_retention.data_bucket_deletion_policies.brainstore == "PREVENT"
    error_message = "The root value must reach the Brainstore bucket."
  }
}

run "output_names_each_resource" {
  command = apply

  variables {
    gcs_brainstore_logging_config = {}
  }

  assert {
    condition     = strcontains(output.data_retention.postgres_instance_name, "retention-test-")
    error_message = "The output must name the database instance."
  }
  assert {
    condition     = output.data_retention.kms_key_id == module.kms[0].kms_key_id && output.data_retention.kms_key_ring_id == module.kms[0].kms_key_ring_id && output.data_retention.external_kms_key_ids == null && output.data_retention.kms_key_id != output.data_retention.kms_key_ring_id
    error_message = "The output must name the KMS key and the key ring."
  }
  assert {
    condition     = strcontains(output.data_retention.brainstore_bucket_name, "-brainstore-")
    error_message = "The output must name the Brainstore bucket."
  }
  assert {
    condition     = strcontains(output.data_retention.api_bucket_name, "-api-")
    error_message = "The output must name the API bucket."
  }
  assert {
    condition     = strcontains(output.data_retention.access_log_bucket_name, "-access-logs-")
    error_message = "The output must name the access log bucket."
  }
  assert {
    condition     = output.data_retention.sandbox_filesystems_bucket_name == null
    error_message = "Without the isolated workers, the output must name no sandbox filesystems bucket."
  }
}
