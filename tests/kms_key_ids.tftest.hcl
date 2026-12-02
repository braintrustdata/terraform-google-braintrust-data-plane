mock_provider "google" {
  override_data {
    target = data.google_client_config.current
    values = {
      project = "braintrust-test"
      region  = "us-central1"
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

variables { deployment_name = "braintrust" }

run "default_key_remains_shared" {
  command = plan

  assert {
    condition     = length(module.kms) == 1
    error_message = "Without overrides, the module must retain its shared managed CryptoKey."
  }
}

run "external_keys_are_wired_by_service_type" {
  command = plan

  variables {
    kms_key_ids = {
      cloud_sql = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql"
      redis     = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
      gcs       = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/storage"
      gke       = "projects/customer-kms/locations/us-central1/keyRings/compute/cryptoKeys/gke"
    }
  }

  assert {
    condition = (
      length(module.kms) == 0 &&
      local.cloud_sql_kms_key_id == var.kms_key_ids.cloud_sql &&
      local.redis_kms_key_id == var.kms_key_ids.redis &&
      local.gcs_kms_key_id == var.kms_key_ids.gcs &&
      local.gke_kms_key_id == var.kms_key_ids.gke
    )
    error_message = "Each external CryptoKey must reach only its matching service type, without creating a managed key."
  }
}

run "crypto_key_versions_are_rejected" {
  command = plan

  variables {
    kms_key_ids = {
      cloud_sql = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql/cryptoKeyVersions/1"
    }
  }

  expect_failures = [var.kms_key_ids]
}
