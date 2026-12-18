locals {
  using_external_kms_keys = var.kms_key_ids != null

  external_kms_key_ids = coalesce(var.kms_key_ids, {
    cloud_sql = null
    redis     = null
    gcs       = null
    gke       = null
  })

  cloud_sql_kms_key_id = local.using_external_kms_keys ? local.external_kms_key_ids.cloud_sql : module.kms[0].kms_key_id
  redis_kms_key_id     = local.using_external_kms_keys ? local.external_kms_key_ids.redis : module.kms[0].kms_key_id
  gcs_kms_key_id       = local.using_external_kms_keys ? local.external_kms_key_ids.gcs : module.kms[0].kms_key_id
  gke_kms_key_id       = local.using_external_kms_keys ? local.external_kms_key_ids.gke : module.kms[0].gke_kms_key_id

  isolated_workers = var.enable_loop_runtime ? merge(var.gke_isolated_workers, {
    network_cidr = coalesce(var.gke_isolated_workers.network_cidr, "10.82.0.0/16")
    discovery = var.gke_isolated_workers.discovery != null ? var.gke_isolated_workers.discovery : {
      dns_name                     = "sandbox.${replace(var.deployment_name, "_", "-")}.internal"
      runtime_source_ranges        = null
      external_dns_namespace       = "braintrust-sandbox"
      external_dns_service_account = "external-dns"
    }
  }) : (var.gke_isolated_workers.enabled ? var.gke_isolated_workers : null)

  # GKE places the nodes of a regional cluster in three zones when the cluster
  # sets no node locations. The clusters in this module set none. The node pool
  # capacity check uses this count before the cluster exists.
  gke_default_node_zone_count = 3

  isolated_cluster_prefix = length(var.deployment_name) <= 19 ? replace(var.deployment_name, "_", "-") : "${substr(replace(var.deployment_name, "_", "-"), 0, 12)}-${substr(sha256(var.deployment_name), 0, 6)}"
  isolated_cluster_name   = "${local.isolated_cluster_prefix}-gke-isolated-workers"

  isolated_services_account_id = "${substr(replace(var.deployment_name, "_", "-"), 0, 13)}-${substr(sha256(var.deployment_name), 0, 6)}-iw-svc"
  isolated_workers_account_id  = "${substr(replace(var.deployment_name, "_", "-"), 0, 13)}-${substr(sha256(var.deployment_name), 0, 6)}-iw-nodes"

  isolated_allocations = try(cidrsubnets(local.isolated_workers.network_cidr, 2, 8, 6, 12), [null, null, null, null])
  isolated_network_config = local.isolated_workers == null ? null : merge(local.isolated_workers, {
    node_cidr          = local.isolated_workers.existing_subnet_self_link != null ? local.isolated_workers.node_cidr : try(coalesce(local.isolated_workers.node_cidr, local.isolated_allocations[1]), null)
    pod_cidr           = try(coalesce(local.isolated_workers.pod_cidr, local.isolated_allocations[0]), null)
    service_cidr       = try(coalesce(local.isolated_workers.service_cidr, local.isolated_allocations[2]), null)
    control_plane_cidr = try(coalesce(local.isolated_workers.control_plane_cidr, local.isolated_allocations[3]), null)
    discovery = local.isolated_workers.discovery == null ? null : merge(local.isolated_workers.discovery, {
      runtime_source_ranges = local.isolated_workers.discovery.runtime_source_ranges != null ? local.isolated_workers.discovery.runtime_source_ranges : toset(compact([
        var.create_vpc ? var.subnet_cidr_range : data.google_compute_subnetwork.primary_for_isolation[0].ip_cidr_range,
        var.deploy_gke_cluster ? module.gke-cluster[0].gke_pod_cidr : null,
      ]))
    })
  })
}

data "google_client_config" "current" {}

data "google_project" "current" {}

data "google_compute_subnetwork" "primary_for_isolation" {
  count     = local.isolated_workers == null ? 0 : (!var.create_vpc ? 1 : 0)
  self_link = var.existing_subnet_self_link
}

module "vpc" {
  source = "./modules/vpc"
  count  = var.create_vpc ? 1 : 0

  deployment_name         = var.deployment_name
  vpc_name                = var.vpc_name
  subnet_cidr_range       = var.subnet_cidr_range
  subnet_flow_logs_config = var.subnet_flow_logs_config

  private_service_access_prefix_length = var.private_service_access_prefix_length
  private_service_access_address       = var.private_service_access_address
}

module "kms" {
  source = "./modules/kms"
  count  = local.using_external_kms_keys ? 0 : 1

  deployment_name  = var.deployment_name
  custom_labels    = var.custom_labels
  grant_gke_access = (var.deploy_gke_cluster || local.isolated_workers != null) && !local.using_external_kms_keys
  project_number   = data.google_project.current.number

  kms_key_deletion_policy = var.kms_key_deletion_policy
}

module "database" {
  source = "./modules/database"

  deployment_name                      = var.deployment_name
  custom_labels                        = var.custom_labels
  postgres_network                     = var.create_vpc ? module.vpc[0].network_self_link : var.existing_network_self_link
  postgres_kms_cmek_id                 = local.cloud_sql_kms_key_id
  manage_postgres_kms_cmek_iam         = !local.using_external_kms_keys
  postgres_version                     = var.postgres_version
  postgres_availability_type           = var.postgres_availability_type
  postgres_machine_type                = var.postgres_machine_type
  postgres_disk_provisioned_iops       = var.postgres_disk_provisioned_iops
  postgres_disk_provisioned_throughput = var.postgres_disk_provisioned_throughput
  postgres_disk_size                   = var.postgres_disk_size
  postgres_max_connections             = var.postgres_max_connections
  postgres_enable_seqscan              = var.postgres_enable_seqscan
  postgres_max_wal_size                = var.postgres_max_wal_size
  postgres_backup_start_time           = var.postgres_backup_start_time
  postgres_final_backup_retention_days = var.postgres_final_backup_retention_days
  postgres_maintenance_window          = var.postgres_maintenance_window
  postgres_deletion_protection         = var.postgres_deletion_protection

  depends_on = [module.vpc]
}

module "redis" {
  source = "./modules/redis"

  deployment_name           = var.deployment_name
  project_number            = data.google_project.current.number
  custom_labels             = var.custom_labels
  redis_network             = var.create_vpc ? module.vpc[0].network_self_link : var.existing_network_self_link
  redis_kms_cmek_id         = local.redis_kms_key_id
  manage_redis_kms_cmek_iam = !local.using_external_kms_keys
  redis_version             = var.redis_version
  redis_memory_size_gb      = var.redis_memory_size_gb

  depends_on = [module.vpc]
}

module "storage" {
  source = "./modules/storage"

  deployment_name                       = var.deployment_name
  custom_labels                         = var.custom_labels
  gcs_kms_cmek_id                       = local.gcs_kms_key_id
  manage_gcs_kms_cmek_iam               = !local.using_external_kms_keys
  gcs_additional_allowed_origins        = var.gcs_additional_allowed_origins
  gcs_bucket_retention_days             = var.gcs_bucket_retention_days
  gcs_versioning_enabled                = var.gcs_versioning_enabled
  gcs_storage_class                     = var.gcs_storage_class
  gcs_uniform_bucket_level_access       = var.gcs_uniform_bucket_level_access
  gcs_force_destroy                     = var.gcs_force_destroy
  gcs_bucket_deletion_policy            = var.gcs_bucket_deletion_policy
  gcs_soft_delete_retention_days        = var.gcs_soft_delete_retention_days
  gcs_brainstore_logging_config         = var.gcs_brainstore_logging_config
  gcs_api_logging_config                = var.gcs_api_logging_config
  gcs_access_log_retention_days         = var.gcs_access_log_retention_days
  custom_gcs_brainstore_lifecycle_rules = var.custom_gcs_brainstore_lifecycle_rules
  custom_gcs_api_lifecycle_rules        = var.custom_gcs_api_lifecycle_rules
  sandbox_filesystems_enabled           = local.isolated_workers != null
  sandbox_checkpoint_retention_days     = var.sandbox_checkpoint_retention_days
}

module "gke-cluster" {
  source = "./modules/gke-cluster"
  count  = var.deploy_gke_cluster ? 1 : 0

  project_id                         = data.google_client_config.current.project
  region                             = data.google_client_config.current.region
  deployment_name                    = var.deployment_name
  custom_labels                      = var.custom_labels
  gke_cluster_mode                   = var.gke_cluster_mode
  gke_network                        = var.create_vpc ? module.vpc[0].network_self_link : var.existing_network_self_link
  gke_subnetwork                     = var.create_vpc ? module.vpc[0].subnet_self_link : var.existing_subnet_self_link
  gke_control_plane_cidr             = var.gke_control_plane_cidr
  gke_pods_ipv4_cidr_block           = var.gke_pods_ipv4_cidr_block
  gke_pods_secondary_range_name      = var.gke_pods_secondary_range_name
  gke_services_ipv4_cidr_block       = var.gke_services_ipv4_cidr_block
  gke_services_secondary_range_name  = var.gke_services_secondary_range_name
  gke_control_plane_authorized_cidrs = var.gke_control_plane_authorized_cidrs
  gke_enable_master_global_access    = var.gke_enable_master_global_access
  gke_cluster_is_private             = var.gke_cluster_is_private
  gke_release_channel                = var.gke_release_channel
  gke_enable_private_endpoint        = var.gke_enable_private_endpoint
  gke_dns_endpoint_enabled           = var.gke_dns_endpoint_enabled
  gke_deletion_protection            = var.gke_deletion_protection
  gke_kms_cmek_id                    = local.gke_kms_key_id
  gke_maintenance_window             = var.gke_maintenance_window
}

module "gke-standard-node-pool" {
  source   = "./modules/gke-node-pool"
  for_each = var.deploy_gke_cluster && var.gke_cluster_mode == "standard" ? var.gke_standard_node_pools : {}

  deployment_name             = var.deployment_name
  custom_labels               = var.custom_labels
  name                        = each.key
  project_id                  = data.google_project.current.project_id
  location                    = module.gke-cluster[0].gke_cluster_location
  cluster_id                  = module.gke-cluster[0].gke_cluster_id
  service_account_email       = module.gke-cluster[0].gke_node_service_account_email
  boot_disk_kms_key           = local.gke_kms_key_id
  machine_type                = each.value.machine_type
  image_type                  = each.value.image_type
  disk_type                   = each.value.disk_type
  disk_size_gb                = each.value.disk_size_gb
  spot                        = each.value.spot
  total_min_node_count        = each.value.total_min_node_count
  total_max_node_count        = each.value.total_max_node_count
  location_policy             = each.value.location_policy
  node_locations              = each.value.node_locations
  cluster_node_locations      = module.gke-cluster[0].gke_node_locations
  node_location_count         = each.value.node_locations == null ? local.gke_default_node_zone_count : null
  workload                    = each.value.workload
  labels                      = each.value.labels
  taints                      = each.value.taints
  auto_repair                 = each.value.auto_repair
  respect_pdb_on_delete       = each.value.respect_pdb_on_delete
  max_surge                   = each.value.max_surge
  max_unavailable             = each.value.max_unavailable
  enable_secure_boot          = each.value.enable_secure_boot
  enable_integrity_monitoring = each.value.enable_integrity_monitoring
  local_ssd_count             = each.value.local_ssd_count
}

module "gke-iam" {
  source = "./modules/gke-iam"

  deployment_name                  = var.deployment_name
  braintrust_kube_namespace        = var.braintrust_kube_namespace
  braintrust_kube_svc_account      = var.braintrust_kube_svc_account
  brainstore_kube_svc_account      = var.brainstore_kube_svc_account
  loop_runtime_enabled             = local.isolated_workers != null
  sandbox_filesystems_enabled      = local.isolated_workers != null
  sandbox_filesystems_bucket_id    = module.storage.sandbox_filesystems_bucket_name
  sandbox_worker_service_account   = local.isolated_workers == null ? null : module.gke_isolated_workers_cluster[0].gke_node_service_account_email
  loop_runtime_kube_svc_account    = var.loop_runtime_kube_svc_account
  braintrust_api_bucket_id         = module.storage.api_bucket_name
  brainstore_gcs_bucket_id         = module.storage.brainstore_bucket_name
  braintrust_hmac_key_enabled      = var.braintrust_hmac_key_enabled
  brainstore_impersonation_targets = var.brainstore_impersonation_targets
  workload_identity_pool           = var.deploy_gke_cluster ? module.gke-cluster[0].workload_identity_pool : "${data.google_project.current.project_id}.svc.id.goog"
}

module "gke_isolated_workers_network" {
  source = "./modules/gke-isolated-workers-network"
  count  = local.isolated_workers == null ? 0 : 1

  deployment_name = var.deployment_name
  network         = var.create_vpc ? module.vpc[0].network_self_link : var.existing_network_self_link
  primary_subnet  = var.create_vpc ? module.vpc[0].subnet_self_link : var.existing_subnet_self_link
  config          = local.isolated_network_config
  custom_labels   = var.custom_labels
  primary_cidrs = compact([
    var.create_vpc ? var.subnet_cidr_range : data.google_compute_subnetwork.primary_for_isolation[0].ip_cidr_range,
    var.gke_cluster_is_private ? var.gke_control_plane_cidr : null,
    var.deploy_gke_cluster ? module.gke-cluster[0].gke_pod_cidr : var.gke_pods_ipv4_cidr_block,
    var.gke_services_ipv4_cidr_block,
    var.private_service_access_address == null ? null : "${var.private_service_access_address}/${var.private_service_access_prefix_length}",
  ])

  existing_dns_roles           = var.isolated_worker_dns_roles
  deploy_service_account_email = var.deploy_service_account_email
  manage_firewall_role         = var.manage_isolated_worker_firewall_role
}

module "gke_isolated_workers_cluster" {
  source = "./modules/gke-cluster"
  count  = local.isolated_workers == null ? 0 : 1

  project_id                           = data.google_client_config.current.project
  region                               = data.google_client_config.current.region
  deployment_name                      = var.deployment_name
  custom_labels                        = var.custom_labels
  gke_cluster_name                     = local.isolated_cluster_name
  gke_cluster_mode                     = "standard"
  gke_network                          = module.gke_isolated_workers_network[0].network_self_link
  gke_subnetwork                       = module.gke_isolated_workers_network[0].isolated_subnet_self_link
  gke_cluster_is_private               = true
  gke_enable_private_endpoint          = var.enable_loop_runtime
  gke_dns_endpoint_enabled             = var.enable_loop_runtime
  gke_control_plane_cidr               = local.isolated_network_config.control_plane_cidr
  gke_pods_ipv4_cidr_block             = local.isolated_network_config.pod_cidr
  gke_services_ipv4_cidr_block         = local.isolated_network_config.service_cidr
  gke_control_plane_authorized_cidrs   = distinct(concat([module.gke_isolated_workers_network[0].node_cidr, local.isolated_network_config.pod_cidr], coalesce(local.isolated_workers.authorized_cidrs, [])))
  gke_enable_master_global_access      = local.isolated_workers.master_global_access
  gke_deletion_protection              = local.isolated_workers.deletion_protection
  gke_release_channel                  = local.isolated_workers.release_channel
  gke_node_service_account_id          = local.isolated_workers_account_id
  gke_services_node_service_account_id = local.isolated_services_account_id
  gke_node_network_tags                = [module.gke_isolated_workers_network[0].network_tag]
  gke_kms_cmek_id                      = local.gke_kms_key_id
  gke_maintenance_window               = { day = 1, start_time = local.isolated_workers.maintenance_start_time }
}

module "gke_loop_bootstrap" {
  source = "./modules/gke-loop-bootstrap"
  count  = var.enable_loop_runtime ? 1 : 0

  # The installer Job runs on the worker cluster. Configure this provider from loop_installer_kubernetes.
  providers = {
    kubernetes = kubernetes.isolated_workers
  }

  deployment_name         = var.deployment_name
  runtime_service_account = module.gke-iam.loop_runtime_service_account
  # The Job runs only as a dedicated installer account. A pod that runs as the installer
  # Kubernetes service account in any cluster of the project can act as this account.
  deploy_service_account_email = var.loop_runtime_options.installer_service_account_email
  workers                      = local.isolated_workers_output
  options                      = var.loop_runtime_options
  endpoint                     = "https://${module.gke_isolated_workers_cluster[0].gke_cluster_dns_endpoint}"
}

# Initial node counts are per zone, so a one-node minimum needs one zone.
module "gke_isolated_services_pool" {
  source = "./modules/gke-node-pool"
  count  = local.isolated_workers == null ? 0 : 1

  deployment_name        = var.deployment_name
  custom_labels          = var.custom_labels
  name                   = "services"
  project_id             = data.google_client_config.current.project
  location               = module.gke_isolated_workers_cluster[0].gke_cluster_location
  cluster_id             = module.gke_isolated_workers_cluster[0].gke_cluster_id
  service_account_email  = module.gke_isolated_workers_cluster[0].gke_services_node_service_account_email
  boot_disk_kms_key      = local.gke_kms_key_id
  machine_type           = local.isolated_workers.services_pool.machine_type
  image_type             = "COS_CONTAINERD"
  disk_type              = local.isolated_workers.services_pool.disk_type
  disk_size_gb           = local.isolated_workers.services_pool.boot_disk_size_gb
  total_min_node_count   = local.isolated_workers.services_pool.total_min_node_count
  total_max_node_count   = local.isolated_workers.services_pool.total_max_node_count
  node_locations         = local.isolated_workers.services_pool.node_locations != null ? local.isolated_workers.services_pool.node_locations : slice(sort(tolist(module.gke_isolated_workers_cluster[0].gke_node_locations)), 0, 1)
  cluster_node_locations = module.gke_isolated_workers_cluster[0].gke_node_locations
  node_location_count    = local.isolated_workers.services_pool.node_locations != null ? null : 1
  network_tags           = [module.gke_isolated_workers_network[0].network_tag]
  respect_pdb_on_delete  = local.isolated_workers.respect_pdb_on_delete
  send_pdb_opt_out       = true
  # The published Sandbox Service chart schedules its controller and DNS here.
  labels = { "braintrust.io/workload" = "sandbox-system" }
}

module "gke_isolated_workers_pool" {
  source = "./modules/gke-node-pool"
  count  = local.isolated_workers == null ? 0 : 1

  deployment_name              = var.deployment_name
  custom_labels                = var.custom_labels
  name                         = "isolated-workers"
  project_id                   = data.google_project.current.project_id
  location                     = module.gke_isolated_workers_cluster[0].gke_cluster_location
  cluster_id                   = module.gke_isolated_workers_cluster[0].gke_cluster_id
  service_account_email        = module.gke_isolated_workers_cluster[0].gke_node_service_account_email
  boot_disk_kms_key            = local.gke_kms_key_id
  machine_type                 = local.isolated_workers.machine_type
  image_type                   = "UBUNTU_CONTAINERD"
  disk_type                    = "hyperdisk-balanced"
  disk_size_gb                 = local.isolated_workers.boot_disk_size_gb
  enable_nested_virtualization = true
  raw_local_ssd                = true
  respect_pdb_on_delete        = local.isolated_workers.respect_pdb_on_delete
  send_pdb_opt_out             = true
  network_tags                 = [module.gke_isolated_workers_network[0].network_tag, "${module.gke_isolated_workers_network[0].network_tag}-workers"]
  # The published Sandbox Service chart selects and tolerates these.
  labels = { "nested-virtualization" = "enabled", "braintrust.io/workload" = "sandbox-service" }
  taints = [{
    key    = "braintrust.io/sandbox"
    value  = "true"
    effect = "NO_SCHEDULE"
  }]
  total_min_node_count = local.isolated_workers.total_min_node_count
  total_max_node_count = local.isolated_workers.total_max_node_count
  node_locations = var.enable_loop_runtime && local.isolated_workers.node_locations == null ? (
    slice(sort(tolist(module.gke_isolated_workers_cluster[0].gke_node_locations)), 0, 1)
  ) : local.isolated_workers.node_locations
  cluster_node_locations = module.gke_isolated_workers_cluster[0].gke_node_locations
  node_location_count = local.isolated_workers.node_locations != null ? null : (
    var.enable_loop_runtime ? 1 : local.gke_default_node_zone_count
  )
}
