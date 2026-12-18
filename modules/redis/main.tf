#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
locals {
  common_labels = merge(var.custom_labels, {
    braintrustdeploymentname = var.deployment_name
  })
}

#----------------------------------------------------------------------------------------------
# Redis instance
#----------------------------------------------------------------------------------------------
resource "google_redis_instance" "braintrust" {
  name                    = "${var.deployment_name}-redis"
  display_name            = "${var.deployment_name}-redis"
  tier                    = "STANDARD_HA"
  redis_version           = var.redis_version
  memory_size_gb          = var.redis_memory_size_gb
  auth_enabled            = true
  authorized_network      = var.redis_network
  connect_mode            = "PRIVATE_SERVICE_ACCESS"
  transit_encryption_mode = "DISABLED"
  customer_managed_key    = var.redis_kms_cmek_id
  labels                  = local.common_labels

  depends_on = [
    google_kms_crypto_key_iam_member.redis_sa_cmek
  ]
}

#----------------------------------------------------------------------------------------------
# Redis KMS CMEK
#----------------------------------------------------------------------------------------------
locals {
  # The caller passes the project number. A data source here would wait for
  # the module dependencies, so a pending VPC change made the member unknown
  # and replaced this grant.
  redis_service_account_email = "service-${var.project_number}@cloud-redis.iam.gserviceaccount.com"
}

resource "google_kms_crypto_key_iam_member" "redis_sa_cmek" {
  count         = var.manage_redis_kms_cmek_iam ? 1 : 0
  crypto_key_id = var.redis_kms_cmek_id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = "serviceAccount:${local.redis_service_account_email}"

}
