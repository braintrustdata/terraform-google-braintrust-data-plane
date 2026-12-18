mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}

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

  assert {
    condition = (
      output.data_retention.kms_key_id == null &&
      output.data_retention.kms_key_ring_id == null &&
      output.data_retention.kms_key_deletion_policy == null &&
      output.data_retention.external_kms_key_ids == var.kms_key_ids
    )
    error_message = "The data retention output must name the external CryptoKeys and no managed key."
  }
}

run "crypto_key_versions_are_rejected" {
  command = plan

  variables {
    kms_key_ids = {
      cloud_sql = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql/cryptoKeyVersions/1"
      redis     = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
      gcs       = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/storage"
      gke       = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/gke"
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

  assert {
    condition     = length(google_kms_crypto_key_iam_member.cloud_sql_sa_postgres_cmek) == 1
    error_message = "Module-managed Cloud SQL keys must retain their service-identity grant."
  }
}

run "external_cloud_sql_key_leaves_iam_to_key_owner" {
  command = plan
  module { source = "./modules/database" }

  variables {
    deployment_name              = "braintrust"
    postgres_network             = "projects/braintrust-test/global/networks/primary"
    postgres_kms_cmek_id         = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql"
    manage_postgres_kms_cmek_iam = false
  }

  assert {
    condition     = length(google_kms_crypto_key_iam_member.cloud_sql_sa_postgres_cmek) == 0
    error_message = "The module must not manage IAM on an externally managed Cloud SQL key."
  }
}

run "redis_uses_its_selected_crypto_key" {
  command = plan
  module { source = "./modules/redis" }

  variables {
    deployment_name      = "braintrust"
    project_number       = "123456789012"
    redis_network        = "projects/braintrust-test/global/networks/primary"
    redis_kms_cmek_id    = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
    redis_memory_size_gb = 5
  }

  assert {
    condition     = google_redis_instance.braintrust.customer_managed_key == var.redis_kms_cmek_id
    error_message = "Redis must use its selected CryptoKey."
  }

  assert {
    condition     = length(google_kms_crypto_key_iam_member.redis_sa_cmek) == 1
    error_message = "Module-managed Redis keys must retain their service-identity grant."
  }
}

run "external_redis_key_leaves_iam_to_key_owner" {
  command = plan
  module { source = "./modules/redis" }

  variables {
    deployment_name           = "braintrust"
    project_number            = "123456789012"
    redis_network             = "projects/braintrust-test/global/networks/primary"
    redis_kms_cmek_id         = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
    redis_memory_size_gb      = 5
    manage_redis_kms_cmek_iam = false
  }

  assert {
    condition     = length(google_kms_crypto_key_iam_member.redis_sa_cmek) == 0
    error_message = "The module must not manage IAM on an externally managed Redis key."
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

  assert {
    condition     = length(google_kms_crypto_key_iam_member.gcp_project_gcs_cmek) == 1
    error_message = "Module-managed GCS keys must retain their service-identity grant."
  }
}

run "external_gcs_key_leaves_iam_to_key_owner" {
  command = plan
  module { source = "./modules/storage" }

  variables {
    deployment_name         = "braintrust"
    gcs_kms_cmek_id         = "projects/customer-kms/locations/us-central1/keyRings/data/cryptoKeys/storage"
    manage_gcs_kms_cmek_iam = false
  }

  assert {
    condition     = length(google_kms_crypto_key_iam_member.gcp_project_gcs_cmek) == 0
    error_message = "The module must not manage IAM on an externally managed GCS key."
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
