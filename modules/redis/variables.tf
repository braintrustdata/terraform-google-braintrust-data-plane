#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
variable "deployment_name" {
  description = "Name of the deployment. Used to prefix resource names."
  type        = string
}

variable "project_number" {
  description = "Number of the project that contains the Redis instance. The module uses it for the Memorystore service agent."
  type        = string
}

variable "custom_labels" {
  type        = map(string)
  description = "Optional labels to apply to all resources that support labels."
  default     = {}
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

variable "redis_kms_cmek_id" {
  type        = string
  description = "ID of Cloud KMS customer managed encryption key (CMEK) to use for Braintrust Redis instance."
}

variable "manage_redis_kms_cmek_iam" {
  type        = bool
  description = "Whether this module manages the Memorystore service identity's access to redis_kms_cmek_id. Set false when the caller owns IAM for an externally managed key."
  default     = true
}

variable "redis_network" {
  type        = string
  description = "Name of the VPC network to connect to the Redis instance."
}
