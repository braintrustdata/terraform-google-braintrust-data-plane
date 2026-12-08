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

run "external_gke_key_keeps_the_shared_key_without_gke_grants" {
  command = plan

  variables {
    kms_key_ids = {
      gke = "projects/customer-kms/locations/us-central1/keyRings/compute/cryptoKeys/gke"
    }
  }

  assert {
    condition = (
      length(module.kms) == 1 &&
      local.gke_kms_key_id == var.kms_key_ids.gke &&
      length(module.kms[0].google_kms_crypto_key_iam_member.gke_cluster_cmek) == 0 &&
      length(module.kms[0].google_kms_crypto_key_iam_member.gke_compute_cmek) == 0
    )
    error_message = "An external GKE key must retain the shared key for other services without granting GKE service agents access to it."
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

run "cloud_sql_uses_its_selected_crypto_key" {
  command = plan
  module { source = "./modules/database" }

  variables {
    deployment_name      = "braintrust"
    postgres_network     = "projects/braintrust-test/global/networks/primary"
    postgres_kms_cmek_id = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql"
  }

  assert {
    condition     = google_sql_database_instance.braintrust.encryption_key_name == var.postgres_kms_cmek_id
    error_message = "Cloud SQL must use its selected CryptoKey."
  }
}

run "redis_uses_its_selected_crypto_key" {
  command = plan
  module { source = "./modules/redis" }

  variables {
    deployment_name      = "braintrust"
    redis_network        = "projects/braintrust-test/global/networks/primary"
    redis_kms_cmek_id    = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
    redis_memory_size_gb = 5
  }

  assert {
    condition     = google_redis_instance.braintrust.customer_managed_key == var.redis_kms_cmek_id
    error_message = "Redis must use its selected CryptoKey."
  }
}

run "gcs_uses_its_selected_crypto_key" {
  command = plan
  module { source = "./modules/storage" }

  variables {
    deployment_name = "braintrust"
    gcs_kms_cmek_id = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/storage"
  }

  assert {
    condition = (
      google_storage_bucket.brainstore.encryption[0].default_kms_key_name == var.gcs_kms_cmek_id &&
      google_storage_bucket.api.encryption[0].default_kms_key_name == var.gcs_kms_cmek_id
    )
    error_message = "Every always-created GCS bucket must use the selected CryptoKey."
  }
}

run "gke_uses_its_selected_crypto_key" {
  command = plan
  module { source = "./modules/gke-cluster" }

  variables {
    project_id      = "braintrust-test"
    region          = "us-central1"
    deployment_name = "braintrust"
    gke_network     = "projects/braintrust-test/global/networks/primary"
    gke_subnetwork  = "projects/braintrust-test/regions/us-central1/subnetworks/primary"
    gke_kms_cmek_id = "projects/customer-kms/locations/us-central1/keyRings/compute/cryptoKeys/gke"
  }

  assert {
    condition = (
      google_container_cluster.braintrust.database_encryption[0].key_name == var.gke_kms_cmek_id &&
      google_container_cluster.braintrust.cluster_autoscaling[0].auto_provisioning_defaults[0].boot_disk_kms_key == var.gke_kms_cmek_id
    )
    error_message = "GKE control-plane state and Autopilot boot disks must use the selected CryptoKey."
  }
}
