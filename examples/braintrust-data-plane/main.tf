# tflint-ignore-file: terraform_module_pinned_source

module "braintrust-data-plane" {
  source = "github.com/braintrustdata/terraform-google-braintrust-data-plane"
  # Append '?ref=<version_tag>' to lock to a specific version of the module.

  # The module creates the Loop installer Job on the isolated worker cluster with this provider.
  # See provider.tf. It is unused unless enable_loop_runtime is true.
  providers = {
    google                      = google
    google-beta                 = google-beta
    kubernetes.isolated_workers = kubernetes.isolated_workers
  }

  ### Examples below are shown with the module defaults. You do not have to uncomment them
  ### unless you want to change the default value.
  ### The default values are for production-sized deployments.

  # This is primarily used for labeling and naming resources in your Google Project.
  # Do not change this after deployment.
  deployment_name = "braintrust"

  # Installs isolated Loop workers and generates TLS automatically.
  # enable_loop_runtime = true

  # Optional isolated workers use a separate Standard cluster in the same VPC.
  # Read ISOLATED_WORKERS.md before deployment.
  # gke_isolated_workers = {
  #   network_cidr     = "10.64.0.0/16"
  #   authorized_cidrs = ["192.0.2.10/32"] # Replace with operator and CI egress ranges.
  # }

  # Days before isolated worker filesystem checkpoints expire.
  # sandbox_checkpoint_retention_days = 14


  ### Network configuration
  # WARNING: You should choose these values carefully after discussing with your networking team.
  # Changing them after the fact is not possible and will require a complete rebuild of your Braintrust deployment.
  # CIDR block for the VPC. The core Braintrust services will be deployed in this VPC.
  # You might need to adjust this so it does not conflict with any other VPC CIDR blocks you intend to peer with Braintrust.

  # The CIDR range for the subnet to deploy resources to.
  # subnet_cidr_range = "10.0.0.0/24"
  # Optional VPC flow logs configuration for the created subnet.
  # subnet_flow_logs_config = {
  #   aggregation_interval = "INTERVAL_1_MIN"
  #   flow_sampling        = 0.1
  #   metadata             = "INCLUDE_ALL_METADATA"
  # }
  #
  # Private Service Access range for Cloud SQL and Memorystore. Defaults to a Google-selected /16.
  # Set these if you need the private services peering range to avoid overlap with existing networks.
  # Smaller ranges are supported, but reduce future expansion headroom.
  # Changing this after deployment can require rebuilding dependent resources.
  # private_service_access_prefix_length = 16
  # private_service_access_address       = "10.10.0.0"

  ### GKE Cluster configuration
  # Note: By default we deploy a GKE cluster. You must set deploy_gke_cluster to false to not deploy a GKE cluster, if you will provide your own GKE cluster.
  # deploy_gke_cluster = true
  # Keep the initial cluster mode after deployment.
  # A mode change replaces the cluster and causes data-plane downtime.
  # The replacement cluster requires Helm release redeployment.
  gke_cluster_mode = "autopilot"

  # gke_cluster_is_private = false # Default the cluster will be public and use public IPs addresses for the control plane
  # gke_control_plane_authorized_cidrs = null # Allow all IPs to access the control plane
  # gke_enable_private_endpoint = false # Make sure the control plane endpoint is public
  # gke_control_plane_cidr = "10.0.1.0/28" # CIDR block for the control plane if it's Private
  # Optional GKE Pod and Service IP ranges. Set these only if you need to control the secondary ranges
  # used by the cluster, especially to avoid overlap with peered VPCs or corporate networks.
  # Most deployments should leave the Service range unset unless they intentionally need a custom Service CIDR.
  # You can either provide CIDR blocks, netmask sizes such as "/20", or secondary range names
  # that already exist on the subnet.
  # Do not set both forms for the same range type. Changing these after deployment is disruptive.
  # gke_pods_ipv4_cidr_block = "10.20.0.0/20"
  # gke_services_ipv4_cidr_block = "10.30.0.0/22"
  # gke_pods_secondary_range_name = "braintrust-pods"
  # gke_services_secondary_range_name = "braintrust-services"

  ### Database configuration
  # postgres_version = "POSTGRES_17"
  # postgres_machine_type = "db-perf-optimized-N-8"
  # postgres_availability_type = "REGIONAL"
  # postgres_disk_size = 1000
  # postgres_max_connections = 8000
  # postgres_max_wal_size = 16384
  # Optional Hyperdisk performance values when using C4A or C4 machine types. Null uses Cloud SQL defaults.
  # postgres_disk_provisioned_iops       = 12000
  # postgres_disk_provisioned_throughput = 500

  ### Redis configuration
  # redis_version = "REDIS_7_2"
  # redis_memory_size_gb = 3


  ### GCS authentication
  # HMAC keys are used by the API for S3-compatible GCS access. With data plane 2.0.0 and later you can
  # instead set `api.enableGcsAuth: true` in the Helm chart to use Workload Identity and disable HMAC keys.
  # Switch the API to native auth before setting this to false on an existing deployment.
  # braintrust_hmac_key_enabled = true

  ### Advanced configuration
  # gcs_additional_allowed_origins = []
  # Create a dedicated GCS access log bucket and send both bucket logs to it.
  # gcs_brainstore_logging_config = {}
  # gcs_api_logging_config        = {}
  # Days to keep objects in the dedicated access log bucket. Defaults to 90. Set to null to keep them forever.
  # gcs_access_log_retention_days = 90
  #
  # Optional GCS access logging with existing log buckets.
  # gcs_brainstore_logging_config = {
  #   log_bucket        = "my-access-logs-bucket"
  #   log_object_prefix = "brainstore/"
  # }
  # gcs_api_logging_config = {
  #   log_bucket        = "my-access-logs-bucket"
  #   log_object_prefix = "api/"
  # }

}
