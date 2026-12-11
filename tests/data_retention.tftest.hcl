mock_provider "google" {}
mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name      = "retention-test"
  postgres_network     = "projects/test/global/networks/test"
  postgres_kms_cmek_id = "projects/test/locations/us-central1/keyRings/test/cryptoKeys/test"
  gcs_kms_cmek_id      = "projects/test/locations/us-central1/keyRings/test/cryptoKeys/test"
}

run "final_backup_is_on_by_default" {
  command = plan
  module { source = "./modules/database" }
  assert {
    condition     = google_sql_database_instance.braintrust.settings[0].final_backup_config[0].enabled
    error_message = "The instance must make a final backup by default."
  }
  assert {
    condition     = google_sql_database_instance.braintrust.settings[0].final_backup_config[0].retention_days == 30
    error_message = "The default final backup retention must be 30 days."
  }
}

run "final_backup_retention_is_configurable" {
  command = plan
  module { source = "./modules/database" }
  variables { postgres_final_backup_retention_days = 365 }
  assert {
    condition     = google_sql_database_instance.braintrust.settings[0].final_backup_config[0].retention_days == 365
    error_message = "The final backup must use the configured retention."
  }
}

run "null_disables_final_backup" {
  command = plan
  module { source = "./modules/database" }
  variables { postgres_final_backup_retention_days = null }
  assert {
    condition     = !google_sql_database_instance.braintrust.settings[0].final_backup_config[0].enabled
    error_message = "A null retention must disable the final backup."
  }
}

run "reject_zero_day_final_backup" {
  command = plan
  module { source = "./modules/database" }
  variables { postgres_final_backup_retention_days = 0 }
  expect_failures = [var.postgres_final_backup_retention_days]
}

run "reject_final_backup_above_one_year" {
  command = plan
  module { source = "./modules/database" }
  variables { postgres_final_backup_retention_days = 366 }
  expect_failures = [var.postgres_final_backup_retention_days]
}

run "kms_key_is_abandoned_by_default" {
  command = plan
  module { source = "./modules/kms" }
  assert {
    condition     = google_kms_crypto_key.kms.deletion_policy == "ABANDON"
    error_message = "A destroy must leave the key versions unchanged by default."
  }
}

run "kms_key_deletion_policy_is_configurable" {
  command = plan
  module { source = "./modules/kms" }
  variables { kms_key_deletion_policy = "DELETE" }
  assert {
    condition     = google_kms_crypto_key.kms.deletion_policy == "DELETE"
    error_message = "The key must use the configured deletion policy."
  }
}

run "reject_unknown_kms_key_deletion_policy" {
  command = plan
  module { source = "./modules/kms" }
  variables { kms_key_deletion_policy = "KEEP" }
  expect_failures = [var.kms_key_deletion_policy]
}

run "bucket_policy_is_unset_by_default" {
  command = plan
  module { source = "./modules/storage" }
  # An unset policy is unknown during the plan. A value from the module is known.
  # The provider then uses the deletion_policy of the provider block.
  assert {
    condition     = var.gcs_bucket_deletion_policy == null
    error_message = "The default bucket deletion policy must stay null."
  }
}

run "bucket_policy_can_be_delete" {
  command = plan
  module { source = "./modules/storage" }
  variables { gcs_bucket_deletion_policy = "DELETE" }
  assert {
    condition     = google_storage_bucket.brainstore.deletion_policy == "DELETE" && google_storage_bucket.api.deletion_policy == "DELETE"
    error_message = "Each data bucket must use the configured deletion policy."
  }
}

run "buckets_can_be_abandoned" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_bucket_deletion_policy    = "ABANDON"
    gcs_brainstore_logging_config = {}
  }
  assert {
    condition     = google_storage_bucket.brainstore.deletion_policy == "ABANDON" && google_storage_bucket.api.deletion_policy == "ABANDON" && google_storage_bucket.access_logs[0].deletion_policy == "ABANDON"
    error_message = "Each data bucket must use the configured deletion policy."
  }
}

run "reject_unknown_bucket_deletion_policy" {
  command = plan
  module { source = "./modules/storage" }
  variables { gcs_bucket_deletion_policy = "KEEP" }
  expect_failures = [var.gcs_bucket_deletion_policy]
}
