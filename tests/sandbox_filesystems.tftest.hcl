mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}
mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      id    = "projects/braintrust-test/serviceAccounts/worker-nodes@braintrust-test.iam.gserviceaccount.com"
      email = "worker-nodes@braintrust-test.iam.gserviceaccount.com"
    }
  }
  mock_data "google_client_config" {
    defaults = { region = "us-central1", project = "braintrust-test" }
  }
  mock_data "google_project" {
    defaults = { project_id = "braintrust-test", number = "123456789012" }
  }
}
mock_provider "google-beta" {}
mock_provider "random" {}

variables { deployment_name = "braintrust" }

run "disabled_workers_have_no_checkpoint_storage" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
  }
  assert {
    condition     = length(google_storage_bucket.sandbox_filesystems) == 0 && output.sandbox_filesystems_bucket_name == null
    error_message = "Disabled workers must not create checkpoint storage."
  }
}

run "workers_have_private_gc_managed_storage" {
  command = apply
  module { source = "./modules/storage" }
  variables {
    sandbox_filesystems_enabled    = true
    gcs_kms_cmek_id                = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    gcs_versioning_enabled         = true
    gcs_soft_delete_retention_days = 30
    gcs_force_destroy              = true
    custom_gcs_brainstore_lifecycle_rules = [{
      action    = { type = "Delete" }
      condition = { age = 1 }
    }]
  }
  assert {
    condition = (
      google_storage_bucket.sandbox_filesystems[0].uniform_bucket_level_access &&
      google_storage_bucket.sandbox_filesystems[0].public_access_prevention == "enforced" &&
      google_storage_bucket.sandbox_filesystems[0].storage_class == "STANDARD" &&
      google_storage_bucket.sandbox_filesystems[0].encryption[0].default_kms_key_name == var.gcs_kms_cmek_id &&
      output.sandbox_filesystems_bucket_name == google_storage_bucket.sandbox_filesystems[0].name
    )
    error_message = "Checkpoint storage must expose a private, encrypted bucket ready for recovery."
  }
  assert {
    condition = (
      !google_storage_bucket.sandbox_filesystems[0].versioning[0].enabled &&
      google_storage_bucket.sandbox_filesystems[0].soft_delete_policy[0].retention_duration_seconds == 0 &&
      length(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule) == 2 &&
      length(google_storage_bucket.sandbox_filesystems[0].retention_policy) == 0 &&
      google_storage_bucket.sandbox_filesystems[0].force_destroy &&
      google_storage_bucket.sandbox_filesystems[0].deletion_policy == "ABANDON" &&
      output.data_bucket_deletion_policies.sandbox_filesystems == "ABANDON"
    )
    error_message = "Checkpoint GC must own object deletion independently of general lifecycle settings. Without a bucket deletion policy, Terraform must retain the bucket."
  }
  assert {
    condition = (
      one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[0].action).type == "Delete" &&
      one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[0].condition).age == 14 &&
      tolist(one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[0].condition).matches_prefix) == tolist(["sandbox-filesystems/sandbox-checkpoints-v1/"])
    )
    error_message = "Checkpoint objects must expire after the default retention without expiring shared base-image chunks."
  }
  assert {
    condition = (
      one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[1].action).type == "AbortIncompleteMultipartUpload" &&
      one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[1].condition).age == 1
    )
    error_message = "Incomplete multipart uploads must be aborted after one day."
  }
}

run "checkpoint_retention_is_configurable" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id                   = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    sandbox_filesystems_enabled       = true
    sandbox_checkpoint_retention_days = 30
  }
  assert {
    condition     = one(google_storage_bucket.sandbox_filesystems[0].lifecycle_rule[0].condition).age == 30
    error_message = "Checkpoint retention must follow sandbox_checkpoint_retention_days."
  }
}

run "checkpoint_retention_rejects_zero_days" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id                   = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    sandbox_filesystems_enabled       = true
    sandbox_checkpoint_retention_days = 0
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "checkpoint_retention_rejects_negative_days" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id                   = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    sandbox_filesystems_enabled       = true
    sandbox_checkpoint_retention_days = -1
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "checkpoint_retention_rejects_fractional_days" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id                   = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    sandbox_filesystems_enabled       = true
    sandbox_checkpoint_retention_days = 1.5
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "root_checkpoint_retention_rejects_zero_days" {
  command = plan
  variables {
    sandbox_checkpoint_retention_days = 0
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "root_checkpoint_retention_rejects_negative_days" {
  command = plan
  variables {
    sandbox_checkpoint_retention_days = -1
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "root_checkpoint_retention_rejects_fractional_days" {
  command = plan
  variables {
    sandbox_checkpoint_retention_days = 1.5
  }
  expect_failures = [var.sandbox_checkpoint_retention_days]
}

run "worker_removal_releases_checkpoint_storage" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    gcs_kms_cmek_id = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
  }
  assert {
    condition     = length(google_storage_bucket.sandbox_filesystems) == 0 && output.sandbox_filesystems_bucket_name == null
    error_message = "Worker removal must abandon the checkpoint bucket according to its deletion policy."
  }
}

run "worker_identity_has_checkpoint_object_access" {
  command = plan
  module { source = "./modules/gke-iam" }
  variables {
    workload_identity_pool         = "braintrust-test.svc.id.goog"
    braintrust_api_bucket_id       = "braintrust-api"
    brainstore_gcs_bucket_id       = "braintrust-storage"
    sandbox_filesystems_enabled    = true
    sandbox_filesystems_bucket_id  = "sandbox-checkpoints"
    sandbox_worker_service_account = "worker-nodes@braintrust-test.iam.gserviceaccount.com"
  }
  assert {
    condition = (
      google_storage_bucket_iam_member.sandbox_filesystems_worker[0].bucket == "sandbox-checkpoints" &&
      google_storage_bucket_iam_member.sandbox_filesystems_worker[0].role == "roles/storage.objectUser" &&
      google_storage_bucket_iam_member.sandbox_filesystems_worker[0].member == "serviceAccount:worker-nodes@braintrust-test.iam.gserviceaccount.com"
    )
    error_message = "The worker-node identity must receive object access scoped to the checkpoint bucket."
  }
}

run "disabled_workers_have_no_checkpoint_grant" {
  command = plan
  module { source = "./modules/gke-iam" }
  variables {
    workload_identity_pool   = "braintrust-test.svc.id.goog"
    braintrust_api_bucket_id = "braintrust-api"
    brainstore_gcs_bucket_id = "braintrust-storage"
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.sandbox_filesystems_worker) == 0
    error_message = "Disabled workers must not receive checkpoint storage access."
  }
}

run "explicit_bucket_deletion_policy_applies_to_checkpoint_storage" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    sandbox_filesystems_enabled = true
    gcs_kms_cmek_id             = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
    gcs_bucket_deletion_policy  = "DELETE"
    gcs_force_destroy           = true
  }
  assert {
    condition = (
      google_storage_bucket.sandbox_filesystems[0].deletion_policy == "DELETE" &&
      google_storage_bucket.sandbox_filesystems[0].force_destroy
    )
    error_message = "An explicit bucket deletion policy and force destroy must apply to the sandbox filesystems bucket."
  }
}

run "default_checkpoint_storage_is_kept_without_force_destroy" {
  command = plan
  module { source = "./modules/storage" }
  variables {
    sandbox_filesystems_enabled = true
    gcs_kms_cmek_id             = "projects/braintrust-test/locations/us-central1/keyRings/braintrust/cryptoKeys/storage"
  }
  assert {
    condition = (
      google_storage_bucket.sandbox_filesystems[0].deletion_policy == "ABANDON" &&
      !google_storage_bucket.sandbox_filesystems[0].force_destroy
    )
    error_message = "Default inputs must keep the sandbox filesystems bucket unchanged for existing deployments."
  }
}
