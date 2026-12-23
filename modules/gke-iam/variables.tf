#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
variable "deployment_name" {
  description = "Name of the deployment. Used to prefix resource names."
  type        = string
}

#----------------------------------------------------------------------------------------------
# GKE Cluster
#----------------------------------------------------------------------------------------------
variable "braintrust_kube_namespace" {
  type        = string
  description = "The namespace of the Braintrust service account in the GKE cluster."
  default     = "braintrust"
}

variable "braintrust_kube_svc_account" {
  type        = string
  description = "The service account of the Braintrust API in the GKE cluster."
  default     = "braintrust-api"
}

variable "brainstore_kube_svc_account" {
  type        = string
  description = "The service account of the Brainstore in the GKE cluster."
  default     = "brainstore"
}

variable "workload_identity_pool" {
  type        = string
  description = "GKE Workload Identity pool used for Kubernetes service account IAM bindings, typically <project_id>.svc.id.goog."
}

variable "braintrust_api_bucket_id" {
  type        = string
  description = "The ID of the GCS bucket for Braintrust API (contains code-bundle and brainstore-cache paths)."
}

variable "brainstore_gcs_bucket_id" {
  type        = string
  description = "The ID of the GCS bucket for Brainstore."
}

# Data plane versions before 2.0.0 require HMAC keys for API GCS access. 2.0.0+ can use native auth.
variable "braintrust_hmac_key_enabled" {
  type        = bool
  description = "Whether to create an HMAC key for the Braintrust API service account."
  default     = true
}

variable "brainstore_impersonation_targets" {
  type        = list(string)
  description = "Full resource names of service accounts (same or other projects) that the brainstore service account can impersonate via roles/iam.serviceAccountTokenCreator. Format: projects/{project_id}/serviceAccounts/{email}"
  default     = []
}

variable "loop_runtime_kube_svc_account" {
  type        = string
  description = "Kubernetes service account name for Loop runtime in braintrust_kube_namespace."
  default     = "braintrust-loop-runtime"
}

variable "worker_node_recovery" {
  type        = bool
  default     = false
  description = "Grant the Loop runtime identity project-level GKE access for worker Node recovery."
}

variable "loop_runtime_enabled" {
  type        = bool
  default     = false
  description = "Create the Loop identity and bucket grants when isolated workers are enabled."
}

variable "sandbox_filesystems_enabled" {
  type        = bool
  description = "Grant checkpoint access when isolated sandbox workers are enabled."
  default     = false
}

variable "sandbox_filesystems_bucket_id" {
  type        = string
  description = "The dedicated sandbox checkpoint bucket name."
  default     = null
}

variable "sandbox_worker_service_account" {
  type        = string
  description = "The isolated worker-node service account email."
  default     = null
}

variable "loop_runtime_ca_key" {
  type        = object({ id = string })
  default     = null
  description = "Optional dedicated sandbox CA wrapping key for the Loop Runtime workload."
}
