#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
variable "deployment_name" {
  description = "Name of the deployment. Used to prefix resource names."
  type        = string

  validation {
    condition     = can(regex("^[a-z]([a-z0-9_-]{0,61}[a-z0-9])?$", var.deployment_name))
    error_message = "Deployment name must start with a lowercase letter, be 1-63 characters long, and contain only lowercase letters, numbers, underscores, and hyphens. It cannot end with an underscore or hyphen."
  }

  validation {
    condition     = length(var.deployment_name) >= 1 && length(var.deployment_name) <= 63
    error_message = "Deployment name must be between 1 and 63 characters long."
  }

  validation {
    condition     = var.deployment_name != ""
    error_message = "Deployment name cannot be empty."
  }
}

variable "custom_labels" {
  type        = map(string)
  description = "Optional labels to apply to all resources that support labels."
  default     = {}

  validation {
    condition = alltrue([
      for k, v in var.custom_labels :
      can(regex("^[a-z][a-z0-9_-]{0,62}$", k)) && can(regex("^[a-z0-9_-]{0,63}$", v))
    ])
    error_message = "Label keys must start with a lowercase letter and contain only lowercase letters, numbers, underscores, and dashes (max 63 chars). Values must contain only lowercase letters, numbers, underscores, and dashes (max 63 chars)."
  }

  validation {
    condition     = length(var.custom_labels) <= 63
    error_message = "A maximum of 63 custom labels are allowed."
  }
}

#----------------------------------------------------------------------------------------------
# KMS
#----------------------------------------------------------------------------------------------
variable "kms_key_ids" {
  description = "Caller-managed Cloud KMS CryptoKey resource IDs by service type. Leave null to use the module-managed shared key. Each key must be in the deployment region. Do not change these IDs after deployment."
  type = object({
    cloud_sql = string
    redis     = string
    gcs       = string
    gke       = string
  })
  default = null

  validation {
    condition     = var.kms_key_ids == null ? true : alltrue([for key_id in values(var.kms_key_ids) : can(regex("^projects/[^/]+/locations/[^/]+/keyRings/[^/]+/cryptoKeys/[^/]+$", key_id))])
    error_message = "Each kms_key_ids value must be a full CryptoKey resource ID, not a key ring or CryptoKey version ID."
  }
}

#----------------------------------------------------------------------------------------------
# VPC
#----------------------------------------------------------------------------------------------
variable "create_vpc" {
  description = "Whether to create a new VPC or use an existing one."
  type        = bool
  default     = true
}

variable "vpc_name" {
  description = "Name of the VPC to deploy resources to (when create_vpc is true)."
  type        = string
  default     = "braintrust"
}

variable "subnet_cidr_range" {
  description = "CIDR range for the subnet to deploy resources to (when create_vpc is true). After the first apply, a change must expand the range: the new range must contain the current range."
  type        = string
  default     = "10.0.0.0/24"
}

variable "subnet_flow_logs_config" {
  description = "Optional VPC flow logs configuration for the created subnet (when create_vpc is true). Set to null to disable subnet flow logs."
  type = object({
    aggregation_interval = optional(string)
    flow_sampling        = optional(number)
    metadata             = optional(string)
    metadata_fields      = optional(list(string))
    filter_expr          = optional(string)
  })
  default = null

  validation {
    condition     = var.subnet_flow_logs_config == null || var.create_vpc
    error_message = "`subnet_flow_logs_config` can only be set when `create_vpc` is true because this module only manages subnet flow logs for subnets it creates."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.aggregation_interval == null ? true : contains([
        "INTERVAL_5_SEC",
        "INTERVAL_30_SEC",
        "INTERVAL_1_MIN",
        "INTERVAL_5_MIN",
        "INTERVAL_10_MIN",
        "INTERVAL_15_MIN",
      ], var.subnet_flow_logs_config.aggregation_interval)
    )
    error_message = "`subnet_flow_logs_config.aggregation_interval` must be one of INTERVAL_5_SEC, INTERVAL_30_SEC, INTERVAL_1_MIN, INTERVAL_5_MIN, INTERVAL_10_MIN, or INTERVAL_15_MIN."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.flow_sampling == null ? true : (
        var.subnet_flow_logs_config.flow_sampling >= 0 &&
        var.subnet_flow_logs_config.flow_sampling <= 1
      )
    )
    error_message = "`subnet_flow_logs_config.flow_sampling` must be between 0 and 1 inclusive."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.metadata == null ? true : contains([
        "EXCLUDE_ALL_METADATA",
        "INCLUDE_ALL_METADATA",
        "CUSTOM_METADATA",
      ], var.subnet_flow_logs_config.metadata)
    )
    error_message = "`subnet_flow_logs_config.metadata` must be one of EXCLUDE_ALL_METADATA, INCLUDE_ALL_METADATA, or CUSTOM_METADATA."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.metadata_fields == null ? true : var.subnet_flow_logs_config.metadata == "CUSTOM_METADATA"
    )
    error_message = "`subnet_flow_logs_config.metadata_fields` can only be set when `subnet_flow_logs_config.metadata` is `CUSTOM_METADATA`."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.metadata != "CUSTOM_METADATA" ? true : (
        var.subnet_flow_logs_config.metadata_fields == null ? false : length(var.subnet_flow_logs_config.metadata_fields) > 0
      )
    )
    error_message = "`subnet_flow_logs_config.metadata_fields` must contain at least one field when `subnet_flow_logs_config.metadata` is `CUSTOM_METADATA`."
  }

  validation {
    condition = var.subnet_flow_logs_config == null ? true : (
      var.subnet_flow_logs_config.filter_expr == null ? true : trimspace(var.subnet_flow_logs_config.filter_expr) != ""
    )
    error_message = "`subnet_flow_logs_config.filter_expr` must be a non-empty string when provided."
  }
}

variable "private_service_access_prefix_length" {
  description = "Prefix length for the Private Service Access range used by Cloud SQL and Memorystore (when create_vpc is true). Valid values are 8 through 24: lower prefix lengths create larger ranges, while higher prefix lengths create smaller ranges. Smaller ranges are supported, but choose the size based on networking requirements after discussing with your Braintrust architecture team because they reduce future expansion headroom. Choose this carefully before first deployment; changing Private Service Access ranges later can require rebuilding dependent resources."
  type        = number
  default     = 16

  validation {
    condition     = var.private_service_access_prefix_length >= 8 && var.private_service_access_prefix_length <= 24
    error_message = "`private_service_access_prefix_length` must be between 8 and 24 inclusive."
  }
}

variable "private_service_access_address" {
  description = "Optional starting address for the Private Service Access range used by Cloud SQL and Memorystore (when create_vpc is true). If null, Google selects an available range. Set this when you need to avoid overlap with existing VPCs, peering, or corporate networks."
  type        = string
  default     = null
}

variable "existing_network_self_link" {
  description = "Self link of an existing VPC network (required when create_vpc is false)."
  type        = string
  default     = null

  validation {
    condition     = var.create_vpc || var.existing_network_self_link != null
    error_message = "existing_network_self_link must be provided when create_vpc is false."
  }
}

variable "existing_subnet_self_link" {
  description = "Self link of an existing subnet (required when create_vpc is false)."
  type        = string
  default     = null

  validation {
    condition     = var.create_vpc || var.existing_subnet_self_link != null
    error_message = "existing_subnet_self_link must be provided when create_vpc is false."
  }
}

#----------------------------------------------------------------------------------------------
# Database
#----------------------------------------------------------------------------------------------
variable "postgres_version" {
  type        = string
  description = "PostgreSQL version to use."
  default     = "POSTGRES_17"
}

variable "postgres_machine_type" {
  type        = string
  description = "Enterprise Plus machine type from the N2, C4A, or C4 series. The machine type selects compatible storage settings."
  default     = "db-perf-optimized-N-8"

  validation {
    condition     = can(regex("^db-(perf-optimized-(N|C4)|c4a-highmem)-[0-9]+$", var.postgres_machine_type))
    error_message = "Use an Enterprise Plus machine type from the N2, C4A, or C4 series."
  }

  validation {
    condition     = !contains(["db-c4a-highmem-2", "db-perf-optimized-C4-2"], var.postgres_machine_type)
    error_message = "C4A and C4 machine types require at least four vCPUs."
  }
}

variable "postgres_availability_type" {
  type        = string
  description = "Availability type of Cloud SQL for PostgreSQL instance."
  default     = "REGIONAL"
}

variable "postgres_disk_provisioned_iops" {
  type        = number
  description = "Hyperdisk IOPS. Null uses the Cloud SQL default for the disk size and machine type."
  default     = null

  validation {
    condition     = var.postgres_disk_provisioned_iops == null ? true : var.postgres_disk_provisioned_iops >= 3000 && floor(var.postgres_disk_provisioned_iops) == var.postgres_disk_provisioned_iops
    error_message = "Hyperdisk IOPS must be an integer of at least 3000."
  }

  validation {
    condition     = var.postgres_disk_provisioned_iops == null || can(regex("^db-(c4a-highmem|perf-optimized-C4)-[0-9]+$", var.postgres_machine_type))
    error_message = "Custom IOPS require a C4A or C4 machine type with Hyperdisk Balanced."
  }
}

variable "postgres_disk_provisioned_throughput" {
  type        = number
  description = "Hyperdisk throughput in MiB/s. Null uses the Cloud SQL default for the disk size and machine type."
  default     = null

  validation {
    condition     = var.postgres_disk_provisioned_throughput == null ? true : var.postgres_disk_provisioned_throughput >= 140 && floor(var.postgres_disk_provisioned_throughput) == var.postgres_disk_provisioned_throughput
    error_message = "Hyperdisk throughput must be an integer of at least 140 MiB/s."
  }

  validation {
    condition     = var.postgres_disk_provisioned_throughput == null || can(regex("^db-(c4a-highmem|perf-optimized-C4)-[0-9]+$", var.postgres_machine_type))
    error_message = "Custom throughput requires a C4A or C4 machine type with Hyperdisk Balanced."
  }
}

variable "postgres_disk_size" {
  type        = number
  description = "Initial PostgreSQL disk size in GB. Terraform ignores later changes to this value."
  default     = 1000
  nullable    = false

  validation {
    condition     = var.postgres_disk_size >= 10 && floor(var.postgres_disk_size) == var.postgres_disk_size
    error_message = "The initial disk size must be an integer of at least 10 GB."
  }

  validation {
    condition     = !can(regex("^db-(c4a-highmem|perf-optimized-C4)-[0-9]+$", var.postgres_machine_type)) || var.postgres_disk_size >= 20
    error_message = "Hyperdisk Balanced requires a disk size of at least 20 GB."
  }
}

variable "postgres_max_connections" {
  type        = number
  description = "Maximum number of connections for the Cloud SQL for PostgreSQL instance. Braintrust creates a high number of connections to the database. Changing this requires a DB restart."
  default     = 8000
}

variable "postgres_enable_seqscan" {
  type        = bool
  description = "Whether to enable seqscan. Setting this to true requires a DB restart. Should only be enabled if directed by Braintrust support team."
  default     = false
}

variable "postgres_max_wal_size" {
  type        = number
  description = "Cloud SQL max_wal_size flag, in MB. Null leaves the flag unset and keeps the Cloud SQL default."
  default     = null
}

variable "postgres_backup_start_time" {
  type        = string
  description = "HH:MM time format indicating when daily automatic backups of Cloud SQL for PostgreSQL should run. Defaults to 12 AM (midnight) UTC."
  default     = "00:30"
}

variable "postgres_final_backup_retention_days" {
  type        = number
  description = "Number of days to keep the final backup that Cloud SQL makes when the PostgreSQL instance is deleted. Set to null to delete the instance without a final backup."
  default     = 30

  validation {
    condition     = var.postgres_final_backup_retention_days == null ? true : var.postgres_final_backup_retention_days >= 1 && var.postgres_final_backup_retention_days <= 365 && floor(var.postgres_final_backup_retention_days) == var.postgres_final_backup_retention_days
    error_message = "The final backup retention must be null or an integer from 1 through 365 days."
  }
}

variable "postgres_maintenance_window" {
  type = object({
    day          = number
    hour         = number
    update_track = string
  })
  description = "Optional maintenance window settings for the Cloud SQL for PostgreSQL instance."
  default = {
    day          = 1 # default to Monday
    hour         = 8 # default to 12 AM
    update_track = "stable"
  }

  validation {
    condition     = var.postgres_maintenance_window.day >= 0 && var.postgres_maintenance_window.day <= 7
    error_message = "`day` must be an integer between 0 and 7 (inclusive)."
  }

  validation {
    condition     = var.postgres_maintenance_window.hour >= 0 && var.postgres_maintenance_window.hour <= 23
    error_message = "`hour` must be an integer between 0 and 23 (inclusive)."
  }

  validation {
    condition     = contains(["stable", "canary", "week5"], var.postgres_maintenance_window.update_track)
    error_message = "`update_track` must be either 'canary', 'stable', or 'week5'."
  }
}

variable "postgres_deletion_protection" {
  description = "Whether to protect the Cloud SQL for PostgreSQL instance from deletion."
  type        = bool
  default     = true
}

#----------------------------------------------------------------------------------------------
# KMS
#----------------------------------------------------------------------------------------------
variable "kms_key_deletion_policy" {
  type        = string
  description = "What Terraform does with the KMS key when the key is destroyed. ABANDON leaves the key and its versions in the project, so that retained buckets and database backups stay readable. DELETE destroys every key version. PREVENT makes the destroy fail."
  default     = "ABANDON"

  validation {
    condition     = contains(["ABANDON", "DELETE", "PREVENT"], var.kms_key_deletion_policy)
    error_message = "The KMS key deletion policy must be ABANDON, DELETE, or PREVENT."
  }
}

#----------------------------------------------------------------------------------------------
# Redis
#----------------------------------------------------------------------------------------------
variable "redis_version" {
  type        = string
  description = "The version of Redis software."
  default     = "REDIS_7_2"
}

variable "redis_memory_size_gb" {
  type        = number
  description = "The size of the Redis instance in GiB."
  default     = 3
}

#----------------------------------------------------------------------------------------------
# Storage
#----------------------------------------------------------------------------------------------
variable "gcs_additional_allowed_origins" {
  type        = list(string)
  description = "Additional allowed origins for the Braintrust GCS buckets."
  default     = []
}

variable "gcs_brainstore_logging_config" {
  description = "Optional Brainstore access log configuration. Omit log_bucket to create a dedicated bucket."
  type = object({
    log_bucket        = optional(string)
    log_object_prefix = optional(string)
  })
  default = null

  validation {
    condition = var.gcs_brainstore_logging_config == null ? true : (
      var.gcs_brainstore_logging_config.log_bucket == null ? true : trimspace(var.gcs_brainstore_logging_config.log_bucket) != ""
    )
    error_message = "`gcs_brainstore_logging_config.log_bucket` must be null or a non-empty bucket name."
  }
}

variable "gcs_api_logging_config" {
  description = "Optional API access log configuration. Omit log_bucket to use the dedicated bucket."
  type = object({
    log_bucket        = optional(string)
    log_object_prefix = optional(string)
  })
  default = null

  validation {
    condition = var.gcs_api_logging_config == null ? true : (
      var.gcs_api_logging_config.log_bucket == null ? true : trimspace(var.gcs_api_logging_config.log_bucket) != ""
    )
    error_message = "`gcs_api_logging_config.log_bucket` must be null or a non-empty bucket name."
  }
}

variable "gcs_access_log_retention_days" {
  type        = number
  description = "Number of days to retain objects in the dedicated GCS access log bucket. Set to null to retain access logs forever. Deleted (noncurrent) versions are removed after `gcs_bucket_retention_days`."
  default     = 90

  validation {
    condition     = var.gcs_access_log_retention_days == null ? true : var.gcs_access_log_retention_days >= 1 && floor(var.gcs_access_log_retention_days) == var.gcs_access_log_retention_days
    error_message = "`gcs_access_log_retention_days` must be null or a whole number of days greater than or equal to 1."
  }
}

variable "gcs_bucket_retention_days" {
  type        = number
  description = "Number of days to retain objects in the Brainstore GCS buckets."
  default     = 7
}

variable "gcs_versioning_enabled" {
  type        = bool
  description = "Boolean to enable versioning on Braintrust GCS buckets."
  default     = true
}

variable "gcs_uniform_bucket_level_access" {
  type        = bool
  description = "Boolean to enable uniform bucket level access on Braintrust GCS buckets."
  default     = true
}

variable "gcs_storage_class" {
  type        = string
  description = "Storage class of Braintrust GCS buckets."
  default     = "STANDARD"
}

variable "gcs_force_destroy" {
  description = "Whether to force destroy the GCS buckets, including the sandbox filesystems bucket. With true, Terraform deletes the objects of a bucket that it deletes. The deletion policy decides if Terraform deletes the bucket."
  type        = bool
  default     = false
}

variable "gcs_bucket_deletion_policy" {
  type        = string
  description = "What Terraform does with the Brainstore, API, and access log buckets when they are destroyed. DELETE deletes each bucket. ABANDON removes each bucket from the Terraform state and leaves the bucket and its objects in the project. PREVENT makes the destroy fail. The default null sets no policy on these buckets, so a deletion_policy in the google provider block applies. Without a provider-level policy, the provider deletes each bucket. The sandbox filesystems bucket also uses a value that you set, but null keeps that bucket (ABANDON)."
  default     = null
  nullable    = true

  validation {
    condition     = var.gcs_bucket_deletion_policy == null || contains(["ABANDON", "DELETE", "PREVENT"], coalesce(var.gcs_bucket_deletion_policy, "DELETE"))
    error_message = "The bucket deletion policy must be null, ABANDON, DELETE, or PREVENT."
  }
}

variable "gcs_soft_delete_retention_days" {
  type        = number
  description = "Number of days to retain soft-deleted objects in Braintrust GCS buckets. During this period, deleted objects can be recovered. Set to 0 to disable soft delete policy. This value must be be 0 or between 7 and 90 days."
  default     = 7

  validation {
    condition     = var.gcs_soft_delete_retention_days == 0 || (var.gcs_soft_delete_retention_days >= 7 && var.gcs_soft_delete_retention_days <= 90)
    error_message = "`gcs_soft_delete_retention_days` must be 0 or between 7 and 90 days."
  }
}

variable "custom_gcs_brainstore_lifecycle_rules" {
  description = "Additional lifecycle rules for the brainstore GCS bucket. Allows defining custom object expiration policies for specific prefixes."
  type = list(object({
    action = object({
      type          = string
      storage_class = optional(string)
    })
    condition = object({
      age                        = optional(number)
      days_since_noncurrent_time = optional(number)
      matches_prefix             = optional(list(string))
      matches_suffix             = optional(list(string))
      with_state                 = optional(string)
    })
  }))
  default = []
}

variable "custom_gcs_api_lifecycle_rules" {
  description = "Additional lifecycle rules for the API GCS bucket. Allows defining custom object expiration policies for specific prefixes."
  type = list(object({
    action = object({
      type          = string
      storage_class = optional(string)
    })
    condition = object({
      age                        = optional(number)
      days_since_noncurrent_time = optional(number)
      matches_prefix             = optional(list(string))
      matches_suffix             = optional(list(string))
      with_state                 = optional(string)
    })
  }))
  default = []
}

#----------------------------------------------------------------------------------------------
# GKE Cluster (optional)
#----------------------------------------------------------------------------------------------
variable "deploy_gke_cluster" {
  description = "Whether to deploy the GKE cluster."
  type        = bool
  default     = true
}

variable "gke_cluster_mode" {
  type        = string
  description = "GKE cluster mode. This value is immutable after cluster creation. A change replaces the cluster and requires Helm release redeployment."
  default     = "autopilot"

  validation {
    condition     = contains(["autopilot", "standard"], var.gke_cluster_mode)
    error_message = "`gke_cluster_mode` must be `autopilot` or `standard`."
  }
}

variable "gke_standard_node_pools" {
  type = map(object({
    machine_type         = string
    total_min_node_count = number
    total_max_node_count = number
    image_type           = optional(string, "COS_CONTAINERD")
    disk_type            = optional(string, "hyperdisk-balanced")
    disk_size_gb         = optional(number, 100)
    spot                 = optional(bool, false)
    location_policy      = optional(string, "BALANCED")
    node_locations       = optional(list(string))
    workload             = optional(string)
    labels               = optional(map(string), {})
    taints = optional(list(object({
      key    = string
      value  = string
      effect = string
    })), [])
    auto_repair                 = optional(bool, true)
    respect_pdb_on_delete       = optional(bool, true)
    max_surge                   = optional(number, 1)
    max_unavailable             = optional(number, 0)
    enable_secure_boot          = optional(bool, true)
    enable_integrity_monitoring = optional(bool, true)
    local_ssd_count             = optional(number)
  }))
  description = "Node pools for a Standard GKE cluster. The optional workload value lets multiple pools serve one Helm workload. The defaults use the Arm C4A machine series. Standard mode requires at least one pool for the `brainstore` workload using bundled Local SSD or a positive `local_ssd_count`. This value has no effect in Autopilot mode."
  default = {
    services = {
      machine_type         = "c4a-standard-16"
      total_min_node_count = 2
      total_max_node_count = 10
    }
    brainstore = {
      machine_type         = "c4a-standard-48-lssd"
      total_min_node_count = 6
      total_max_node_count = 10
    }
  }

  validation {
    condition = alltrue([
      for name, pool in var.gke_standard_node_pools :
      can(regex("^[a-z]([-a-z0-9]{0,38}[a-z0-9])?$", name)) &&
      pool.total_min_node_count >= 0 &&
      pool.total_max_node_count >= pool.total_min_node_count &&
      pool.disk_size_gb >= 10 &&
      contains(["BALANCED", "ANY"], pool.location_policy) &&
      (pool.workload == null ? true : can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", pool.workload))) &&
      (pool.node_locations == null ? true : length(pool.node_locations) > 0 && alltrue([for location in pool.node_locations : trimspace(location) != ""])) &&
      alltrue([
        for taint in pool.taints : contains(["NO_SCHEDULE", "PREFER_NO_SCHEDULE", "NO_EXECUTE"], taint.effect)
      ])
    ])
    error_message = "Each Standard node pool must use valid names, sizes, autoscaler limits, policies, and taints."
  }

  validation {
    condition     = var.gke_cluster_mode != "standard" || length(var.gke_standard_node_pools) > 0
    error_message = "`gke_standard_node_pools` must contain at least one pool in Standard mode."
  }

  validation {
    condition = var.gke_cluster_mode != "standard" || anytrue([
      for name, pool in var.gke_standard_node_pools :
      coalesce(pool.workload, name) == "brainstore"
    ])
    error_message = "`gke_standard_node_pools` must contain at least one pool for the `brainstore` workload in Standard mode."
  }

  # Brainstore keeps its cache on node ephemeral storage, which must be backed by
  # Local SSD. Bundled Local SSD types carry `lssd` in the machine type name;
  # other types require an explicit count that GKE validates for the selected
  # machine type and zone.
  validation {
    condition = var.gke_cluster_mode != "standard" || alltrue([
      for name, pool in var.gke_standard_node_pools :
      (endswith(pool.machine_type, "-lssd") && pool.local_ssd_count == null) ||
      (!endswith(pool.machine_type, "-lssd") && pool.local_ssd_count != null) if coalesce(pool.workload, name) == "brainstore"
    ])
    error_message = "Every pool for the `brainstore` workload must use either a bundled Local SSD machine type without `local_ssd_count`, or a non-bundled machine type with a positive `local_ssd_count`."
  }

  validation {
    condition = alltrue([
      for _, pool in var.gke_standard_node_pools :
      pool.local_ssd_count == null ? true : (
        floor(pool.local_ssd_count) == pool.local_ssd_count &&
        pool.local_ssd_count >= 1
      )
    ])
    error_message = "`local_ssd_count` must be a positive integer when set."
  }
}

variable "gke_cluster_is_private" {
  description = "Whether to deploy the GKE cluster in a private network."
  type        = bool
  default     = false
}

variable "gke_control_plane_cidr" {
  type        = string
  description = "The CIDR block for the GKE control plane."
  default     = "10.0.1.0/28"
}

variable "gke_pods_ipv4_cidr_block" {
  type        = string
  description = "Optional CIDR block or netmask size for GKE Pod IPs. For example, '10.20.0.0/20' or '/20'. Cannot be set with gke_pods_secondary_range_name. Choose this carefully before first deployment; changing GKE secondary ranges later is disruptive."
  default     = null

  validation {
    condition     = var.gke_pods_ipv4_cidr_block == null || var.gke_pods_secondary_range_name == null
    error_message = "`gke_pods_ipv4_cidr_block` cannot be set when `gke_pods_secondary_range_name` is set."
  }
}

variable "gke_pods_secondary_range_name" {
  type        = string
  description = "Optional name of a secondary range that already exists on the selected subnet for GKE Pod IPs. This variable does not create the range. Cannot be set with gke_pods_ipv4_cidr_block."
  default     = null
}

variable "gke_services_ipv4_cidr_block" {
  type        = string
  description = "Optional CIDR block or netmask size for GKE Service IPs. Most deployments should leave this unset unless they intentionally need a custom Service CIDR. For example, '10.30.0.0/22' or '/22'. Cannot be set with gke_services_secondary_range_name. Choose this carefully before first deployment; changing GKE secondary ranges later is disruptive."
  default     = null

  validation {
    condition     = var.gke_services_ipv4_cidr_block == null || var.gke_services_secondary_range_name == null
    error_message = "`gke_services_ipv4_cidr_block` cannot be set when `gke_services_secondary_range_name` is set."
  }
}

variable "gke_services_secondary_range_name" {
  type        = string
  description = "Optional name of a secondary range that already exists on the selected subnet for GKE Service IPs. This variable does not create the range. Most deployments should leave this unset unless they intentionally need a custom Service CIDR. Cannot be set with gke_services_ipv4_cidr_block."
  default     = null
}

variable "gke_control_plane_authorized_cidrs" {
  description = "List of CIDR blocks authorized to access the GKE control plane. If not provided, allows all IPs (for public clusters)."
  type        = list(string)
  default     = null
}

variable "gke_enable_master_global_access" {
  description = "Whether to enable global access to the GKE control plane from any region."
  type        = bool
  default     = false
}

variable "gke_release_channel" {
  type        = string
  description = "The release channel of the GKE cluster."
  default     = "REGULAR"
}

variable "gke_enable_private_endpoint" {
  type        = bool
  description = "Whether to enable private endpoint for the GKE cluster."
  default     = true
}

variable "gke_dns_endpoint_enabled" {
  type        = bool
  description = "Configure the IAM-authenticated DNS endpoint of the GKE cluster control plane. true allows user access through the DNS endpoint. false turns off user access through the DNS endpoint. Google-managed services can still use it. Callers still need IAM permission on the cluster. Kubernetes tokens and client certificates stay disabled on the DNS endpoint. Null keeps the existing endpoint configuration."
  default     = null
}

variable "gke_deletion_protection" {
  description = "Whether to protect the GKE cluster from deletion."
  type        = bool
  default     = true
}

variable "gke_maintenance_window" {
  type = object({
    day        = optional(number)
    start_time = string
  })
  description = "Maintenance window for the GKE cluster, in UTC. Without `day`, the window is daily at `start_time` and GKE selects its length. With `day` (1-7, Monday=1), the window is weekly on that day and lasts four hours from `start_time`."
  default = {
    start_time = "08:00"
  }
  nullable = false

  validation {
    condition     = var.gke_maintenance_window.day == null ? true : var.gke_maintenance_window.day >= 1 && var.gke_maintenance_window.day <= 7 && floor(var.gke_maintenance_window.day) == var.gke_maintenance_window.day
    error_message = "`day` must be null or an integer between 1 and 7 (inclusive), where Monday=1."
  }

  validation {
    condition     = can(regex("^([01]?[0-9]|2[0-3]):[0-5][0-9]$", var.gke_maintenance_window.start_time))
    error_message = "`start_time` must be in HH:MM format (24-hour), e.g., '08:00'."
  }
}

#----------------------------------------------------------------------------------------------
# GKE IAM
#----------------------------------------------------------------------------------------------
variable "braintrust_kube_namespace" {
  type        = string
  description = "The namespace name that Braintrust will be deployed into, in the GKE cluster."
  default     = "braintrust"
}

variable "braintrust_kube_svc_account" {
  type        = string
  description = "The service account name for Braintrust API."
  default     = "braintrust-api"
}

variable "brainstore_kube_svc_account" {
  type        = string
  description = "The service account name for Brainstore."
  default     = "brainstore"
}

variable "loop_runtime_kube_svc_account" {
  type        = string
  description = "Kubernetes service account name for Loop runtime in braintrust_kube_namespace."
  default     = "braintrust-loop-runtime"
}

# With data plane 2.0.0 and later native auth can be used instead of HMAC keys.
variable "braintrust_hmac_key_enabled" {
  type        = bool
  description = "Whether to create an HMAC key for the Braintrust API service account. Set to false when using GCS native auth (data plane 2.0.0+). When false, the braintrust_hmac_access_id and braintrust_hmac_secret outputs are null. Disabling this on an existing deployment deletes the HMAC key, so switch the API to native auth first."
  default     = true
}

variable "brainstore_impersonation_targets" {
  type        = list(string)
  description = "Full resource names of service accounts (same or other projects) that the brainstore service account can impersonate via roles/iam.serviceAccountTokenCreator. Format: projects/{project_id}/serviceAccounts/{email}. Only required if you are not granting IAM access to the brainstore service account yourself. Note: the principal running this Terraform deployment must have permission to manage IAM policies on the target service accounts (e.g. roles/iam.serviceAccountAdmin or roles/resourcemanager.projectIamAdmin)."
  default     = []
}

variable "loop_runtime_options" {
  description = "Optional worker image, capacity, Helm and telemetry overrides for the automatic Loop bootstrap."
  type = object({
    # A dedicated installer account. Never the Terraform deployment account: any pod that runs as the installer Kubernetes service account can act as it.
    installer_service_account_email = optional(string)
    services_version                = optional(string)
    worker_replicas                 = optional(number, 1)
    worker_helm_values              = optional(string, "")
    brainstore_license_secret_name  = optional(string, "brainstore-license-key")
    grant_license_access            = optional(bool, true)
    # Bind the installer Job's Kubernetes service account to the installer account. Needs setIamPolicy on that account.
    grant_installer_workload_identity = optional(bool, true)
    control_plane_telemetry           = optional(string, "status,metrics,usage")
  })
  default  = {}
  nullable = false
}

variable "enable_loop_runtime" {
  type        = bool
  description = "Provision isolated Loop workers, bootstrap their Helm release and TLS, and expose ready runtime configuration."
  default     = false
}

variable "sandbox_checkpoint_retention_days" {
  type        = number
  description = "Days before Sandbox Service checkpoint objects expire. Shared base-image chunks are retained; expired checkpoints start a fresh sandbox."
  default     = 14

  validation {
    condition     = var.sandbox_checkpoint_retention_days >= 1 && floor(var.sandbox_checkpoint_retention_days) == var.sandbox_checkpoint_retention_days
    error_message = "`sandbox_checkpoint_retention_days` must be a positive integer."
  }
}

variable "deploy_service_account_email" {
  type        = string
  default     = null
  description = "Existing deployment account. Loop never runs its installer as this account. If manage_isolated_worker_firewall_role is true (default), the module also creates the worker firewall role and grants it to this account. That needs IAM custom-role administration."
}

variable "manage_isolated_worker_firewall_role" {
  type        = bool
  default     = true
  nullable    = false
  description = "With deploy_service_account_email, create the worker firewall role and grant it to that account. Set to false if the caller already defines and grants firewall permissions for that account. The deployment account and the Loop installer do not change."
}

variable "isolated_worker_dns_roles" {
  type = object({
    zone_list = string
    records   = string
  })
  default     = null
  description = "Optional DNS role names. Null discovers existing custom roles or uses DNS Reader on the project and DNS Admin on the discovery zone for fresh projects. Role definitions are not managed by this module."
}

variable "gke_isolated_workers" {
  type = object({
    enabled = optional(bool, true)
    discovery = optional(object({
      dns_name                     = string
      runtime_source_ranges        = optional(set(string))
      external_dns_namespace       = optional(string, "braintrust-sandbox")
      external_dns_service_account = optional(string, "external-dns")
    }))
    network_cidr              = optional(string)
    node_cidr                 = optional(string)
    pod_cidr                  = optional(string)
    service_cidr              = optional(string)
    control_plane_cidr        = optional(string)
    existing_subnet_self_link = optional(string)
    services_pool = optional(object({
      machine_type         = optional(string, "e2-standard-2")
      disk_type            = optional(string, "pd-balanced")
      boot_disk_size_gb    = optional(number, 100)
      total_min_node_count = optional(number, 1)
      total_max_node_count = optional(number, 1)
      node_locations       = optional(list(string))

    }), {})
    machine_type           = optional(string, "c4-standard-4-lssd")
    boot_disk_size_gb      = optional(number, 100)
    total_min_node_count   = optional(number, 1)
    total_max_node_count   = optional(number, 10)
    node_locations         = optional(list(string))
    authorized_cidrs       = optional(list(string), [])
    master_global_access   = optional(bool, false)
    deletion_protection    = optional(bool, true)
    release_channel        = optional(string, "REGULAR")
    maintenance_start_time = optional(string, "08:00")
    respect_pdb_on_delete  = optional(bool, false)

    ingress_rules = optional(map(object({
      source_ranges = set(string)
      ports         = set(string)
    })), {})
    egress_rules = optional(map(object({
      destination_ranges = set(string)
      ports              = set(string)
    })), {})
  })
  default     = { enabled = false }
  nullable    = false
  description = "Optional worker overrides for enable_loop_runtime. An explicit object also retains the standalone worker interface; null or omission creates no workers unless Loop is enabled."

  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : try(
      (var.enable_loop_runtime || length(var.gke_isolated_workers.authorized_cidrs) > 0) && alltrue([
        for cidr in var.gke_isolated_workers.authorized_cidrs :
        can(cidrnetmask(cidr)) && tonumber(split("/", cidr)[1]) > 0 && cidrhost(cidr, 0) == split("/", cidr)[0]
      ]), false
    )
    error_message = "authorized_cidrs must be canonical non-default IPv4 ranges. Standalone workers require a non-empty allowlist; Loop uses IAM-authenticated DNS access."
  }

  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (
      var.gke_isolated_workers.network_cidr == null ? true :
      can(regex("/16$", var.gke_isolated_workers.network_cidr)) &&
      try(cidrhost(var.gke_isolated_workers.network_cidr, 0) == split("/", var.gke_isolated_workers.network_cidr)[0], false)
    )
    error_message = "network_cidr must be a canonical IPv4 /16 block reserved for isolated workers."
  }
  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (
      (var.enable_loop_runtime || var.gke_isolated_workers.existing_subnet_self_link != null || var.gke_isolated_workers.node_cidr != null || var.gke_isolated_workers.network_cidr != null) &&
      alltrue([for cidr in [var.gke_isolated_workers.pod_cidr, var.gke_isolated_workers.service_cidr, var.gke_isolated_workers.control_plane_cidr] : cidr != null || var.gke_isolated_workers.network_cidr != null || var.enable_loop_runtime])
    )
    error_message = "Provide network_cidr or explicit Pod, Service, control-plane, and node ranges. An existing subnet supplies the node range."
  }
  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (
      var.gke_isolated_workers.discovery == null ? (!var.enable_loop_runtime || var.deploy_gke_cluster) :
      var.deploy_gke_cluster || var.gke_isolated_workers.discovery.runtime_source_ranges != null
    )
    error_message = "Discovery requires runtime_source_ranges when the module does not create the primary cluster."
  }
  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (var.gke_isolated_workers.discovery == null ? true : alltrue([
      for name in compact([var.gke_isolated_workers.discovery.external_dns_namespace, var.gke_isolated_workers.discovery.external_dns_service_account]) :
      length(name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", name))
    ]))
    error_message = "External-dns namespace and service-account names must be lowercase Kubernetes names with at most 63 characters."
  }
  validation {
    condition     = !var.enable_loop_runtime || try(var.gke_isolated_workers.discovery.external_dns_service_account, "external-dns") == "external-dns"
    error_message = "Automatic Loop installation uses the worker chart's external-dns service account. Omit gke_isolated_workers.discovery.external_dns_service_account or set it to external-dns."
  }

  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (
      var.gke_isolated_workers.services_pool.total_min_node_count >= 1 &&
      floor(var.gke_isolated_workers.services_pool.total_min_node_count) == var.gke_isolated_workers.services_pool.total_min_node_count &&
      var.gke_isolated_workers.services_pool.total_max_node_count >= var.gke_isolated_workers.services_pool.total_min_node_count &&
      floor(var.gke_isolated_workers.services_pool.total_max_node_count) == var.gke_isolated_workers.services_pool.total_max_node_count &&
      var.gke_isolated_workers.services_pool.boot_disk_size_gb >= 20 &&
      floor(var.gke_isolated_workers.services_pool.boot_disk_size_gb) == var.gke_isolated_workers.services_pool.boot_disk_size_gb
    )
    error_message = "The services pool requires integer capacity limits, a positive minimum, and a boot disk of at least 20 GiB."
  }

  validation {
    condition     = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (var.create_vpc ? var.gke_isolated_workers.existing_subnet_self_link == null : try(basename(var.gke_isolated_workers.existing_subnet_self_link) != basename(var.existing_subnet_self_link), true))
    error_message = "Module-created VPCs create the worker subnet. Existing VPCs require a worker subnet separate from the primary subnet."
  }

  validation {
    condition     = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (var.create_vpc || var.enable_loop_runtime || var.gke_isolated_workers.existing_subnet_self_link != null)
    error_message = "Standalone workers in an existing VPC require gke_isolated_workers.existing_subnet_self_link; enable_loop_runtime can create its own worker subnet."
  }

  validation {
    condition     = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : can(regex("^c[34]-(standard|highcpu|highmem)-[0-9]+-lssd$", var.gke_isolated_workers.machine_type))
    error_message = "Workers require an Intel C3 or C4 machine type with bundled Local SSD."
  }
  validation {
    # The Loop installer Job runs on the services pool, and its pinned Helm binary is amd64.
    condition     = !var.enable_loop_runtime || !can(regex("^(c4a|t2a|n4a)-", var.gke_isolated_workers.services_pool.machine_type))
    error_message = "With Loop, the services pool requires an x86 machine type, because the Loop installer runs there with an amd64 Helm binary. Arm C4A, T2A, and N4A machine types are not supported."
  }
  validation {
    condition = !var.enable_loop_runtime && !var.gke_isolated_workers.enabled ? true : (
      var.gke_isolated_workers.total_min_node_count >= 1 && floor(var.gke_isolated_workers.total_min_node_count) == var.gke_isolated_workers.total_min_node_count &&
      var.gke_isolated_workers.total_max_node_count >= var.gke_isolated_workers.total_min_node_count && floor(var.gke_isolated_workers.total_max_node_count) == var.gke_isolated_workers.total_max_node_count &&
      var.gke_isolated_workers.boot_disk_size_gb >= 20 && floor(var.gke_isolated_workers.boot_disk_size_gb) == var.gke_isolated_workers.boot_disk_size_gb
    )
    error_message = "Workers require integer capacity limits, a positive minimum, and a boot disk of at least 20 GiB."
  }
}
