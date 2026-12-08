locals {
  postgres_uses_hyperdisk = can(regex("^db-(c4a-highmem|perf-optimized-C4)-[0-9]+$", var.postgres_machine_type))

  common_labels = merge(var.custom_labels, {
    braintrustdeploymentname = var.deployment_name
  })
  postgres_username = "postgres"
  postgres_password = random_password.postgres_password.result
}

data "google_client_config" "current" {}

#----------------------------------------------------------------------------------------------
# Google secret manager - Postgres password
#----------------------------------------------------------------------------------------------
resource "random_password" "postgres_password" {
  length           = 24
  special          = true
  override_special = "-_."
}

resource "google_secret_manager_secret" "postgres_password" {
  secret_id = "${var.deployment_name}-postgres-password"

  replication {
    auto {}
  }

  labels = local.common_labels
}

resource "google_secret_manager_secret_version" "postgres_password" {
  secret = google_secret_manager_secret.postgres_password.id
  secret_data = jsonencode({
    username = local.postgres_username
    password = local.postgres_password
  })

  lifecycle {
    ignore_changes = [secret_data]
  }
}

#----------------------------------------------------------------------------------------------
# Cloud SQL for PostgreSQL
#----------------------------------------------------------------------------------------------
resource "random_id" "postgres_suffix" {
  byte_length = 4
}

resource "google_sql_database_instance" "braintrust" {
  name                = "${var.deployment_name}-${random_id.postgres_suffix.hex}"
  database_version    = var.postgres_version
  encryption_key_name = var.postgres_kms_cmek_id
  deletion_protection = var.postgres_deletion_protection

  settings {
    availability_type                = var.postgres_availability_type
    tier                             = var.postgres_machine_type
    edition                          = "ENTERPRISE_PLUS"
    disk_type                        = local.postgres_uses_hyperdisk ? "HYPERDISK_BALANCED" : "PD_SSD"
    data_disk_provisioned_iops       = var.postgres_disk_provisioned_iops
    data_disk_provisioned_throughput = var.postgres_disk_provisioned_throughput
    disk_size                        = var.postgres_disk_size
    disk_autoresize                  = true
    disk_autoresize_limit            = 0

    # Braintrust will create a high number of connections to the database. Setting this to an extremely high amount of connections as changing this requires a DB restart.
    database_flags {
      name  = "max_connections"
      value = tostring(var.postgres_max_connections)
    }

    database_flags {
      name  = "cloudsql.enable_pg_cron"
      value = "on"
    }

    database_flags {
      name  = "cloudsql.enable_pg_hint_plan"
      value = "on"
    }

    database_flags {
      name  = "random_page_cost"
      value = "1"
    }

    database_flags {
      name  = "cloudsql.enable_index_advisor"
      value = "on"
    }

    database_flags {
      name  = "enable_seqscan"
      value = var.postgres_enable_seqscan ? "on" : "off"
    }

    dynamic "database_flags" {
      for_each = var.postgres_max_wal_size == null ? [] : [var.postgres_max_wal_size]
      content {
        name  = "max_wal_size"
        value = tostring(database_flags.value)
      }
    }

    ip_configuration {
      ipv4_enabled    = false
      private_network = var.postgres_network
      ssl_mode        = var.postgres_ssl_mode
    }

    backup_configuration {
      enabled                        = true
      start_time                     = var.postgres_backup_start_time
      point_in_time_recovery_enabled = true
    }

    maintenance_window {
      day          = var.postgres_maintenance_window.day
      hour         = var.postgres_maintenance_window.hour
      update_track = var.postgres_maintenance_window.update_track
    }

    insights_config {
      query_insights_enabled  = var.postgres_insights_config.query_insights_enabled
      query_plans_per_minute  = var.postgres_insights_config.query_plans_per_minute
      query_string_length     = var.postgres_insights_config.query_string_length
      record_application_tags = var.postgres_insights_config.record_application_tags
      record_client_address   = var.postgres_insights_config.record_client_address
    }

    data_cache_config {
      data_cache_enabled = true
    }

    user_labels = local.common_labels
  }

  lifecycle {
    ignore_changes = [
      settings[0].disk_size
    ]
  }

  depends_on = [
    google_kms_crypto_key_iam_member.cloud_sql_sa_postgres_cmek
  ]
}

resource "google_sql_user" "braintrust" {
  name            = "postgres"
  instance        = google_sql_database_instance.braintrust.name
  password        = random_password.postgres_password.result
  deletion_policy = var.postgres_deletion_protection ? null : "ABANDON"
}

resource "google_sql_user" "braintrust_iam" {
  name            = "${var.deployment_name}-braintrust@${data.google_client_config.current.project}.iam"
  instance        = google_sql_database_instance.braintrust.name
  type            = "CLOUD_IAM_SERVICE_ACCOUNT"
  deletion_policy = var.postgres_deletion_protection ? null : "ABANDON"
}

#----------------------------------------------------------------------------------------------
# Cloud SQL for PostgreSQL KMS CMEK
#----------------------------------------------------------------------------------------------
resource "google_project_service_identity" "cloud_sql_sa" {
  provider = google-beta
  service  = "sqladmin.googleapis.com"
}

resource "google_kms_crypto_key_iam_member" "cloud_sql_sa_postgres_cmek" {
  crypto_key_id = var.postgres_kms_cmek_id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = "serviceAccount:${google_project_service_identity.cloud_sql_sa.email}"
}
