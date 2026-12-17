#----------------------------------------------------------------------------------------------
# App-root contract
#----------------------------------------------------------------------------------------------

output "project_id" {
  value       = data.google_project.current.project_id
  description = "GCP project where the data-plane substrate is deployed."
}

output "region" {
  value       = data.google_client_config.current.region
  description = "GCP region where the data-plane substrate is deployed."
}

output "deployment_name" {
  value       = var.deployment_name
  description = "Stable deployment name used to prefix resources."
}

output "labels" {
  value = merge(var.custom_labels, {
    braintrustdeploymentname = var.deployment_name
  })
  description = "Labels for app-layer resources."
}

output "namespace" {
  value       = var.braintrust_kube_namespace
  description = "Kubernetes namespace where Braintrust workloads are deployed."
}

#----------------------------------------------------------------------------------------------
# Storage buckets
#----------------------------------------------------------------------------------------------

output "braintrust_api_bucket_name" {
  value = module.storage.api_bucket_name
}

output "brainstore_bucket_name" {
  value = module.storage.brainstore_bucket_name
}

output "access_log_bucket_name" {
  value       = module.storage.access_log_bucket_name
  description = "Dedicated GCS access log bucket, or null when the module does not manage one."
}

#----------------------------------------------------------------------------------------------
# Service account
#----------------------------------------------------------------------------------------------
output "braintrust_service_account" {
  value = module.gke-iam.braintrust_service_account
}

output "brainstore_service_account" {
  value = module.gke-iam.brainstore_service_account
}

output "loop_runtime_service_account" {
  description = "Loop Google service account email for Helm, or null when isolated workers are disabled."
  value       = module.gke-iam.loop_runtime_service_account
}

output "braintrust_hmac_access_id" {
  description = "HMAC access ID for the Braintrust service account. Null when braintrust_hmac_key_enabled is false."
  value       = module.gke-iam.braintrust_hmac_access_id
  sensitive   = true
}

output "braintrust_hmac_secret" {
  description = "HMAC secret for the Braintrust service account. Null when braintrust_hmac_key_enabled is false."
  value       = module.gke-iam.braintrust_hmac_secret
  sensitive   = true
}

#----------------------------------------------------------------------------------------------
# Database
#----------------------------------------------------------------------------------------------

output "postgres_instance_name" {
  value = module.database.postgres_instance_name
}

output "postgres_instance_ip" {
  value = module.database.postgres_instance_ip
}

output "postgres_username" {
  value = module.database.postgres_username
}

output "postgres_password" {
  value     = module.database.postgres_password
  sensitive = true
}

output "pg_url" {
  value = format(
    "postgres://%s:%s@%s:5432/postgres?sslmode=require",
    module.database.postgres_username,
    module.database.postgres_password,
    module.database.postgres_instance_ip,
  )
  description = "Postgres URL consumed by the Braintrust app root."
  sensitive   = true
}

#----------------------------------------------------------------------------------------------
# Data retention
#----------------------------------------------------------------------------------------------

output "data_retention" {
  description = "Resources that hold customer data or that keep the data readable, and the settings that control their removal. Use this output to record what a teardown keeps. A null gcs_bucket_deletion_policy means that the module sets no policy on the buckets and the provider-level policy applies. The final backup retention, the KMS key policy, and data_bucket_deletion_policies come from the resources. With kms_key_ids, the KMS key fields are null and external_kms_key_ids names the caller-managed keys. The module does not destroy those keys."
  value = {
    postgres_instance_name               = module.database.postgres_instance_name
    postgres_final_backup_retention_days = module.database.postgres_final_backup_retention_days
    kms_key_id                           = one(module.kms[*].kms_key_id)
    kms_key_ring_id                      = one(module.kms[*].kms_key_ring_id)
    kms_key_deletion_policy              = one(module.kms[*].kms_key_deletion_policy)
    external_kms_key_ids                 = var.kms_key_ids
    brainstore_bucket_name               = module.storage.brainstore_bucket_name
    api_bucket_name                      = module.storage.api_bucket_name
    access_log_bucket_name               = module.storage.access_log_bucket_name
    sandbox_filesystems_bucket_name      = module.storage.sandbox_filesystems_bucket_name
    gcs_force_destroy                    = var.gcs_force_destroy
    gcs_bucket_deletion_policy           = var.gcs_bucket_deletion_policy
    data_bucket_deletion_policies        = module.storage.data_bucket_deletion_policies
  }
}

#----------------------------------------------------------------------------------------------
# GKE
#----------------------------------------------------------------------------------------------

output "gke_cluster_name" {
  value       = var.deploy_gke_cluster ? module.gke-cluster[0].gke_cluster_name : null
  description = "GKE cluster name. Null when deploy_gke_cluster is false."
}

output "gke_cluster_endpoint" {
  value       = var.deploy_gke_cluster ? module.gke-cluster[0].gke_cluster_endpoint : null
  description = "GKE cluster endpoint. Null when deploy_gke_cluster is false."
}

output "gke_cluster_dns_endpoint" {
  value       = var.deploy_gke_cluster ? module.gke-cluster[0].gke_cluster_dns_endpoint : null
  description = "DNS name of the GKE control plane endpoint, without a scheme. Clients authenticate with a Google access token. Null when deploy_gke_cluster is false or the cluster has no DNS endpoint."
}

output "gke_cluster_master_version" {
  value       = var.deploy_gke_cluster ? module.gke-cluster[0].gke_cluster_master_version : null
  description = "GKE cluster master version. Null when deploy_gke_cluster is false."
}

output "gke_cluster_mode" {
  value       = var.deploy_gke_cluster ? var.gke_cluster_mode : null
  description = "GKE cluster mode. Null when deploy_gke_cluster is false."
}

output "gke_node_pool_names" {
  value = {
    for name, pool in module.gke-standard-node-pool : name => pool.name
  }
  description = "Standard GKE node pool names. The map is empty in Autopilot mode."
}

locals {
  isolated_workers_output = local.isolated_workers == null ? null : {
    checkpoint_store              = "gs://${module.storage.sandbox_filesystems_bucket_name}/sandbox-filesystems"
    discovery                     = module.gke_isolated_workers_network[0].discovery
    loop_egress                   = module.gke_isolated_workers_network[0].loop_egress
    name                          = module.gke_isolated_workers_cluster[0].gke_cluster_name
    id                            = module.gke_isolated_workers_cluster[0].gke_cluster_id
    location                      = module.gke_isolated_workers_cluster[0].gke_cluster_location
    project_id                    = data.google_project.current.project_id
    endpoint                      = module.gke_isolated_workers_cluster[0].gke_cluster_endpoint
    node_service_account          = module.gke_isolated_workers_cluster[0].gke_node_service_account_email
    node_pool_name                = module.gke_isolated_workers_pool[0].name
    node_selector                 = { "braintrust/node-pool" = "isolated-workers" }
    worker_tolerations            = [{ key = "braintrust.io/sandbox", operator = "Equal", value = "true", effect = "NoSchedule" }]
    services_node_pool_name       = module.gke_isolated_services_pool[0].name
    services_node_selector        = { "braintrust/node-pool" = "services" }
    services_node_service_account = module.gke_isolated_workers_cluster[0].gke_services_node_service_account_email
    network                       = module.gke_isolated_workers_network[0].network_self_link
    subnet                        = module.gke_isolated_workers_network[0].isolated_subnet_self_link
    kms_key_id                    = local.gke_kms_key_id
    node_cidr                     = module.gke_isolated_workers_network[0].node_cidr
    control_plane_cidr            = local.isolated_network_config.control_plane_cidr
    pod_cidr                      = local.isolated_network_config.pod_cidr
    service_cidr                  = local.isolated_network_config.service_cidr
  }
}

output "gke_isolated_workers" {
  description = "Isolated worker infrastructure. Null when isolated workers are absent."
  value       = local.isolated_workers_output
}

output "loop_installer_kubernetes" {
  description = "Worker cluster API endpoint for the kubernetes.isolated_workers provider, which creates the Loop installer Job. Authenticate with a Google access token. Null without enable_loop_runtime."
  value = var.enable_loop_runtime ? {
    host = "https://${module.gke_isolated_workers_cluster[0].gke_cluster_dns_endpoint}"
  } : null
}

locals {
  loop_runtime_helm_values_yaml = var.enable_loop_runtime ? module.gke_loop_bootstrap[0].helm_values_yaml : yamlencode({ loopRuntime = { enabled = false } })
}

output "loop_runtime" {
  description = "Ready-to-use Loop Helm configuration after worker bootstrap succeeds. Contains references, not credentials."
  value       = var.enable_loop_runtime ? module.gke_loop_bootstrap[0].loop_runtime : null
}

output "loop_runtime_helm_values_yaml" {
  description = "Non-secret Loop values for a Helm-managed primary release."
  value       = local.loop_runtime_helm_values_yaml
}

#----------------------------------------------------------------------------------------------
# Redis
#----------------------------------------------------------------------------------------------

output "redis_instance_port" {
  value = module.redis.redis_instance_port
}

output "redis_instance_host" {
  value = module.redis.redis_instance_host
}

output "redis_server_ca_certs" {
  value = module.redis.redis_server_ca_certs
}

output "redis_auth_string" {
  value     = module.redis.redis_auth_string
  sensitive = true
}

output "redis_url" {
  value = format(
    "redis://:%s@%s:%s",
    module.redis.redis_auth_string,
    module.redis.redis_instance_host,
    module.redis.redis_instance_port,
  )
  description = "Redis URL consumed by the Braintrust app root."
  sensitive   = true
}

output "gke_node_service_account_email" {
  value       = var.deploy_gke_cluster ? module.gke-cluster[0].gke_node_service_account_email : null
  description = "Node service account email. Null when deploy_gke_cluster is false."
}
