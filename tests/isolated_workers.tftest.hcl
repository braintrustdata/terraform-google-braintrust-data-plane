mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      id    = "projects/braintrust-test/serviceAccounts/mock-nodes@braintrust-test.iam.gserviceaccount.com"
      email = "mock-nodes@braintrust-test.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_compute_network" {
    defaults = {
      id        = "projects/braintrust-test/global/networks/primary"
      self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    }
  }

  mock_data "google_client_config" {
    defaults = { region = "us-central1", project = "braintrust-test" }
  }
  mock_data "google_project" {
    defaults = { project_id = "braintrust-test", number = "123456789012" }
  }
  mock_data "google_project_iam_custom_roles" {
    defaults = {
      roles = [
        { name = "projects/braintrust-test/roles/braintrustIsolatedDnsList", deleted = false, stage = "GA" },
        { name = "projects/braintrust-test/roles/braintrustIsolatedDnsRecords", deleted = false, stage = "GA" },
      ]
    }
  }
  mock_resource "google_container_cluster" {
    defaults = {
      cluster_ipv4_cidr = "10.20.0.0/20"
      node_locations    = ["us-central1-a", "us-central1-b"]
    }
  }
}
mock_provider "google-beta" {}
mock_provider "random" {}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = "{\"conditions\":[{\"type\":\"Completed\",\"state\":\"CONDITION_SUCCEEDED\"}]}"
    }
  }
}

variables { deployment_name = "braintrust" }

override_data {
  target = module.gke_loop_bootstrap[0].data.http.registry_token[0]
  values = { status_code = 200, response_body = "{\"token\":\"test-token\"}" }
}

override_data {
  target = module.gke_loop_bootstrap[0].data.http.chart_manifest[0]
  values = { status_code = 200, response_body = "{\"config\":{\"mediaType\":\"application/vnd.cncf.helm.config.v1+json\",\"digest\":\"sha256:cccfdbe5c143b15c9faf277026513b88abedc01a2121329d9bf356a8ab81bd62\"}}" }
}

override_data {
  target = module.gke_loop_bootstrap[0].data.http.chart_config[0]
  values = { status_code = 200, response_body = "{\"version\":\"7.8.1\",\"annotations\":{\"braintrust.dev/sandbox-release\":\"{\\\"services_version\\\":\\\"v2.29.0\\\",\\\"worker_chart_url\\\":\\\"https://braintrust-cf-us-east-1.s3.amazonaws.com/sandbox-service/df3419f86af831dcd3193df0bb02498286e9a80653a898c2969543358e241f03/sandbox-service-0.1.0.tgz\\\",\\\"worker_chart_sha256\\\":\\\"df3419f86af831dcd3193df0bb02498286e9a80653a898c2969543358e241f03\\\",\\\"worker_image\\\":\\\"public.ecr.aws/braintrust/sandbox-service:cf8b4ec00d0c048710101478f0256828f7dd19f0\\\",\\\"guest_image\\\":\\\"public.ecr.aws/braintrust/codex-runtime@sha256:4ef87976bff73780bd4a6c8ee8d2a3d2a1c76ccacee434d88d41636f8496d7c6\\\",\\\"runtime_tag\\\":\\\"v2.29.0\\\",\\\"sandbox_ca_kms\\\":true,\\\"worker_node_recovery\\\":true}\"}}" }
}

run "disabled_by_default" {
  command = plan
  assert {
    condition     = module.storage.sandbox_filesystems_bucket_name == null
    error_message = "Disabled workers must not provision checkpoint storage."
  }
  assert {
    condition     = output.loop_runtime == null && output.loop_runtime_service_account == null && output.loop_runtime_ca_key_id == null && module.kms[0].loop_runtime_ca_key_id == null && output.gke_isolated_workers == null && output.gke_cluster_mode == "autopilot" && length(module.gke_isolated_services_pool) == 0 && length(module.gke_isolated_workers_cluster) == 0
    error_message = "Existing deployments must create no isolated worker infrastructure."
  }
}

run "ca_key_requires_loop_runtime" {
  command = plan
  variables { enable_loop_runtime_ca_key = true }
  assert {
    condition     = module.kms[0].loop_runtime_ca_key_id == null && output.loop_runtime_ca_key_id == null
    error_message = "The sandbox CA key must not be created while Loop Runtime is disabled."
  }
}

run "managed_ca_key_rejects_external_kms_keys" {
  command = plan
  variables {
    enable_loop_runtime        = true
    enable_loop_runtime_ca_key = true
    kms_key_ids = {
      cloud_sql = "projects/example/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql"
      redis     = "projects/example/locations/us-central1/keyRings/data/cryptoKeys/redis"
      gcs       = "projects/example/locations/us-central1/keyRings/data/cryptoKeys/storage"
      gke       = "projects/example/locations/us-central1/keyRings/data/cryptoKeys/gke"
    }
  }
  expect_failures = [var.enable_loop_runtime_ca_key]
}

run "loop_discovery_sanitizes_deployment_name" {
  command = plan
  # Keep this regression focused on generated worker DNS, independent of primary resource naming.
  override_module { target = module.gke-iam }
  override_module {
    target = module.gke_loop_bootstrap
    outputs = {
      client_tls_secret = "projects/braintrust-test/secrets/loop-client-tls/versions/latest"
      services_version  = "v2.24.0"
      revision          = "test-revision"
    }
  }
  override_module {
    target = module.redis
    outputs = {
      redis_instance_host = "127.0.0.1"
      redis_instance_port = 6379
      redis_auth_string   = "mock-auth"
    }
  }
  override_module {
    target  = module.gke-cluster
    outputs = { gke_pod_cidr = "10.20.0.0/20" }
  }
  override_module {
    target = module.vpc
    outputs = {
      network_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
      subnet_self_link  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    }
  }
  variables {
    enable_loop_runtime = true
    deployment_name     = "foo_bar"
  }
  assert {
    condition = (
      output.gke_isolated_workers.discovery.dns_name == "sandbox.foo-bar.internal." &&
      output.gke_isolated_workers.discovery.endpoint == "https://workers.sandbox.foo-bar.internal:9400"
    )
    error_message = "Generated discovery zones and worker endpoints must replace deployment-name underscores with hyphens."
  }
}

run "autopilot_plus_workers" {
  assert {
    condition     = output.gke_isolated_workers.checkpoint_store == "gs://${module.storage.sandbox_filesystems_bucket_name}/sandbox-filesystems"
    error_message = "Workers must expose the checkpoint URI from the storage module."
  }
  override_resource {
    target = module.gke_isolated_workers_cluster[0].google_service_account.services_nodes[0]
    values = {
      email = "isolated-services@braintrust-test.iam.gserviceaccount.com"
      id    = "projects/braintrust-test/serviceAccounts/isolated-services@braintrust-test.iam.gserviceaccount.com"
    }
  }

  command = apply
  variables {
    gke_isolated_workers = {
      authorized_cidrs   = ["192.0.2.10/32"]
      discovery          = { dns_name = "workers-test.isolated.internal", runtime_source_ranges = ["10.20.0.0/20"] }
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }
  assert {
    condition     = output.gke_isolated_workers.kms_key_id == local.gke_kms_key_id
    error_message = "The isolated cluster must use the deployment key."
  }
  assert {
    condition     = output.gke_cluster_mode == "autopilot" && length(output.gke_node_pool_names) == 0
    error_message = "Isolated workers must not change the primary Autopilot mode or pools."
  }
  assert {
    condition     = output.gke_isolated_workers.name == "braintrust-gke-isolated-workers" && output.gke_isolated_workers.name != output.gke_cluster_name && output.gke_isolated_workers.endpoint == module.gke_isolated_workers_cluster[0].gke_cluster_endpoint && output.gke_isolated_workers.node_selector["braintrust/node-pool"] == "isolated-workers"
    error_message = "Workers require a distinct cluster and stable pool selector."
  }
  assert {
    condition = (
      length(module.gke_isolated_services_pool) == 1 &&
      output.gke_isolated_workers.services_node_service_account != output.gke_isolated_workers.node_service_account &&
      output.gke_isolated_workers.services_node_selector["braintrust/node-pool"] == "services"
    )
    error_message = "The isolated services pool requires a separate node identity with only node roles."
  }

  assert {
    condition = (
      output.gke_isolated_workers.discovery.endpoint == "https://workers.workers-test.isolated.internal:9400" &&
      output.gke_isolated_workers.discovery.external_dns_namespace == "braintrust-sandbox"
    )
    error_message = "Discovery must expose HTTPS and the worker chart's external-dns namespace."
  }
  assert {
    condition = (
      output.gke_isolated_workers.loop_egress.url == "http://loop-egress.workers-test.isolated.internal:4002" &&
      output.gke_isolated_workers.loop_egress.source_ranges == ["10.60.0.0/24", "10.64.0.0/18"] &&
      output.gke_isolated_workers.worker_tolerations[0].key == "braintrust.io/sandbox"
    )
    error_message = "Workers must match the published worker chart and receive the Loop egress endpoint."
  }
}

run "firewall_change_keeps_cluster_identity_known" {
  command = plan
  variables {
    gke_isolated_workers = {
      authorized_cidrs = ["192.0.2.10/32"]
      discovery        = { dns_name = "workers-test.isolated.internal", runtime_source_ranges = ["10.20.0.0/20"] }
      egress_rules = {
        custom = { destination_ranges = ["10.90.0.0/24"], ports = ["8443"] }
      }
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }
  assert {
    condition = (
      module.gke_isolated_workers_cluster[0].gke_cluster_location == "us-central1" &&
      module.gke_isolated_workers_cluster[0].workload_identity_pool == "braintrust-test.svc.id.goog" &&
      module.gke-cluster[0].gke_cluster_location == "us-central1"
    )
    error_message = "Firewall changes must preserve known cluster location and project identity during the plan."
  }
}

run "standard_plus_workers" {
  assert {
    condition     = output.gke_isolated_workers.checkpoint_store == "gs://${module.storage.sandbox_filesystems_bucket_name}/sandbox-filesystems"
    error_message = "Standard deployments must wire the same checkpoint storage."
  }
  command = apply
  variables {
    gke_cluster_mode = "standard"
    gke_isolated_workers = {
      authorized_cidrs   = ["192.0.2.10/32"]
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }
  assert {
    condition     = output.gke_cluster_mode == "standard" && toset(keys(output.gke_node_pool_names)) == toset(["services", "brainstore"])
    error_message = "The primary Standard pool map must remain independent of isolated workers."
  }
}

run "network_is_restricted" {

  command = apply
  module { source = "./modules/gke-isolated-workers-network" }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      ingress_rules      = { runtime = { source_ranges = ["10.20.0.0/20"], ports = ["8080"] } }
    }
  }
  assert {
    condition = (
      google_compute_firewall.deny["EGRESS"].destination_ranges == toset(["0.0.0.0/0"]) &&
      google_compute_firewall.deny["INGRESS"].source_ranges == toset(["0.0.0.0/0"]) &&
      length(google_compute_firewall.egress) == 0 &&
      google_compute_firewall.public_https.destination_ranges == toset(["0.0.0.0/0"]) &&
      one(google_compute_firewall.public_https.allow).protocol == "tcp" &&
      one(google_compute_firewall.public_https.allow).ports == tolist(["443"]) &&
      google_compute_firewall.private_egress.priority < google_compute_firewall.public_https.priority &&
      google_compute_firewall.internal["EGRESS"].priority < google_compute_firewall.private_egress.priority &&
      google_compute_firewall.control_plane_egress.priority < google_compute_firewall.private_egress.priority &&
      google_compute_firewall.public_https.priority < google_compute_firewall.deny["EGRESS"].priority &&
      alltrue([for cidr in ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10"] : contains(google_compute_firewall.private_egress.destination_ranges, cidr)])
    )
    error_message = "Workers require public HTTPS with higher-priority private destination denies and cluster traffic exceptions."
  }
  assert {
    condition     = google_compute_firewall.ingress["runtime"].priority < google_compute_firewall.deny["INGRESS"].priority
    error_message = "Explicit worker ingress must precede the deny rule."
  }
  assert {
    condition     = google_compute_subnetwork.workers[0].private_ip_google_access
    error_message = "Workers require Private Google Access."
  }
}

run "overlap_is_rejected" {

  command = plan
  module { source = "./modules/gke-isolated-workers-network" }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    primary_cidrs  = ["10.64.0.0/16"]
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }
  expect_failures = [terraform_data.network_contract]
}

run "arm_workers_are_rejected" {
  command = plan
  variables {
    gke_isolated_workers = {
      authorized_cidrs   = ["192.0.2.10/32"]
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      machine_type       = "c4a-standard-16-lssd"
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "worker_cluster_iam_and_endpoints" {

  command = apply
  module { source = "./modules/gke-cluster" }
  variables {
    project_id                         = "braintrust-test"
    region                             = "us-central1"
    gke_cluster_name                   = "braintrust-isolated-workers"
    gke_cluster_mode                   = "standard"
    gke_network                        = "primary"
    gke_subnetwork                     = "workers"
    gke_kms_cmek_id                    = "key"
    gke_cluster_is_private             = true
    gke_enable_private_endpoint        = false
    gke_dns_endpoint_enabled           = false
    gke_control_plane_authorized_cidrs = null
    gke_node_service_account_id        = "braintrust-iw-nodes"
  }
  assert {
    condition = (
      google_service_account.gke.account_id == "braintrust-iw-nodes" &&
      length(google_service_account.services_nodes) == 0 && length(google_project_iam_member.services_nodes) == 0
    )
    error_message = "Worker nodes require their own identity without project-wide storage or registry access."
  }
  assert {
    condition = (
      google_container_cluster.braintrust.private_cluster_config[0].enable_private_nodes &&
      !google_container_cluster.braintrust.private_cluster_config[0].enable_private_endpoint &&
      !google_container_cluster.braintrust.control_plane_endpoints_config[0].dns_endpoint_config[0].allow_external_traffic &&
      !google_container_cluster.braintrust.control_plane_endpoints_config[0].dns_endpoint_config[0].enable_k8s_tokens_via_dns
    )
    error_message = "Worker nodes must be private, with public IP control-plane access and DNS endpoint access disabled."
  }

}

run "existing_vpc_uses_isolation_network_module" {
  override_data {
    target = module.gke_isolated_workers_network[0].data.google_compute_subnetwork.existing[0]
    values = {
      network                  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
      region                   = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1"
      ip_cidr_range            = "10.60.0.0/24"
      private_ip_google_access = true
    }
  }
  command = apply
  variables {
    create_vpc                 = false
    existing_network_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    existing_subnet_self_link  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    gke_isolated_workers = {
      authorized_cidrs          = ["192.0.2.10/32"]
      existing_subnet_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/workers"
      node_cidr                 = "10.60.0.0/24"
      pod_cidr                  = "10.64.0.0/18"
      service_cidr              = "10.65.0.0/22"
      control_plane_cidr        = "10.60.1.0/28"
    }
  }

  assert {
    condition     = length(module.vpc) == 0 && length(module.gke_isolated_workers_network) == 1 && output.gke_isolated_workers.subnet == var.gke_isolated_workers.existing_subnet_self_link && output.gke_isolated_workers.network == var.existing_network_self_link
    error_message = "Existing VPCs require the isolation network module with the supplied worker subnet."
  }
}

run "existing_vpc_requires_worker_subnet" {
  command = plan
  variables {
    create_vpc                 = false
    existing_network_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    existing_subnet_self_link  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    gke_isolated_workers = {
      authorized_cidrs   = ["192.0.2.10/32"]
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }

  expect_failures = [var.gke_isolated_workers]
}

run "existing_vpc_requires_separate_worker_subnet" {
  command = plan
  variables {
    create_vpc                 = false
    existing_network_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    existing_subnet_self_link  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    gke_isolated_workers = {
      authorized_cidrs          = ["192.0.2.10/32"]
      existing_subnet_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
      node_cidr                 = "10.60.0.0/24"
      pod_cidr                  = "10.64.0.0/18"
      service_cidr              = "10.65.0.0/22"
      control_plane_cidr        = "10.60.1.0/28"
    }
  }

  expect_failures = [var.gke_isolated_workers]
}

run "supplied_subnet_receives_isolation_rules" {
  command = apply
  module { source = "./modules/gke-isolated-workers-network" }
  override_data {
    target = data.google_compute_subnetwork.existing[0]
    values = {
      network                  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
      region                   = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1"
      ip_cidr_range            = "10.60.0.0/24"
      private_ip_google_access = true
    }
  }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    config = {
      existing_subnet_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/workers"
      pod_cidr                  = "10.64.0.0/18"
      service_cidr              = "10.65.0.0/22"
      control_plane_cidr        = "10.60.1.0/28"
    }
  }
  assert {
    condition     = length(google_compute_subnetwork.workers) == 0 && output.isolated_subnet_self_link == var.config.existing_subnet_self_link && length(google_compute_firewall.deny) == 2 && output.node_cidr == "10.60.0.0/24"
    error_message = "A supplied subnet requires isolation rules without subnet creation or duplicate private DNS."
  }
}

run "supplied_subnet_requires_same_vpc" {
  command = plan
  module { source = "./modules/gke-isolated-workers-network" }
  override_data {
    target = data.google_compute_subnetwork.existing[0]
    values = {
      network                  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/wrong"
      region                   = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1"
      ip_cidr_range            = "10.60.0.0/24"
      private_ip_google_access = true
    }
  }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    config = {
      existing_subnet_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/workers"
      node_cidr                 = "10.60.0.0/24"
      pod_cidr                  = "10.64.0.0/18"
      service_cidr              = "10.65.0.0/22"
      control_plane_cidr        = "10.60.1.0/28"
    }
  }
  expect_failures = [data.google_compute_subnetwork.existing]
}

run "discovery_consumes_bootstrap_roles_without_managing_definitions" {
  command = plan
  module { source = "./modules/gke-isolated-workers-network" }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    existing_dns_roles = {
      zone_list = "projects/braintrust-test/roles/bootstrapDnsList"
      records   = "projects/braintrust-test/roles/bootstrapDnsRecords"
    }
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      discovery          = { dns_name = "test.isolated.internal", runtime_source_ranges = ["10.20.0.0/20"] }
    }
  }
  assert {
    condition = (
      length(data.google_project_iam_custom_roles.isolated_dns) == 0 &&
      google_project_iam_member.isolated_dns_zone_list[0].role == var.existing_dns_roles.zone_list &&
      google_dns_managed_zone_iam_member.isolated_external_dns[0].role == var.existing_dns_roles.records &&
      google_dns_managed_zone_iam_member.isolated_external_dns[0].managed_zone == output.discovery.zone_name
    )
    error_message = "Bootstrap-owned roles must only receive the project-list and zone-record grants, without role lifecycle operations."
  }
}

run "discovery_uses_private_zone_and_worker_only_ingress" {
  command = apply
  module { source = "./modules/gke-isolated-workers-network" }
  override_resource {
    target = google_compute_address.loop_egress[0]
    values = { address = "10.0.0.50" }
  }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      discovery          = { dns_name = "test.isolated.internal", runtime_source_ranges = ["10.20.0.0/20"] }
    }
  }
  assert {
    condition = (
      google_project_iam_member.isolated_dns_zone_list[0].role == "projects/braintrust-test/roles/braintrustIsolatedDnsList" &&
      google_dns_managed_zone_iam_member.isolated_external_dns[0].role == "projects/braintrust-test/roles/braintrustIsolatedDnsRecords" &&
      google_dns_managed_zone_iam_member.isolated_external_dns[0].managed_zone == output.discovery.zone_name
    )
    error_message = "External-dns must use a separate identity with record writes scoped to its discovery zone."
  }
  assert {
    condition = (
      google_dns_managed_zone_iam_member.isolated_external_dns[0].member == "principal://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/braintrust-test.svc.id.goog/subject/ns/braintrust-sandbox/sa/external-dns" &&
      google_project_iam_member.isolated_dns_zone_list[0].member == google_dns_managed_zone_iam_member.isolated_external_dns[0].member
    )
    error_message = "External-dns must use the worker chart's Kubernetes identity directly."
  }
  assert {
    condition = (
      google_compute_address.loop_egress[0].address_type == "INTERNAL" &&
      google_compute_address.loop_egress[0].subnetwork == var.primary_subnet &&
      google_dns_record_set.loop_egress[0].name == "loop-egress.test.isolated.internal." &&
      google_dns_record_set.loop_egress[0].rrdatas == tolist(["10.0.0.50"]) &&
      google_compute_firewall.workers_to_loop_egress[0].direction == "EGRESS" &&
      google_compute_firewall.workers_to_loop_egress[0].priority < google_compute_firewall.private_egress.priority &&
      google_compute_firewall.workers_to_loop_egress[0].target_tags == toset(["${local.name}-workers"]) &&
      google_compute_firewall.workers_to_loop_egress[0].destination_ranges == toset(["10.0.0.50/32"]) &&
      one(google_compute_firewall.workers_to_loop_egress[0].allow).ports == tolist(["4002"]) &&
      output.loop_egress.url == "http://loop-egress.test.isolated.internal:4002"
    )
    error_message = "Workers must reach only the reserved Loop egress address on TCP 4002, ahead of the private-range deny."
  }
  assert {
    condition = (
      google_dns_managed_zone.discovery[0].visibility == "private" &&
      google_dns_managed_zone.discovery[0].dns_name == "test.isolated.internal." &&
      one(google_dns_managed_zone.discovery[0].private_visibility_config[0].networks).network_url == var.network &&
      google_compute_firewall.runtime_to_workers[0].source_ranges == toset(["10.20.0.0/20"]) &&
      google_compute_firewall.runtime_to_workers[0].target_tags == toset(["${local.name}-workers"]) &&
      one(google_compute_firewall.runtime_to_workers[0].allow).ports == tolist(["9400"]) &&
      one(google_compute_firewall.runtime_to_workers[0].allow).protocol == "tcp"
    )
    error_message = "Discovery requires private DNS and TCP 9400 from explicit runtime ranges to worker nodes only."
  }
}

run "discovery_rejects_public_runtime_ingress" {
  command = plan
  module { source = "./modules/gke-isolated-workers-network" }
  variables {
    network        = "primary"
    primary_subnet = "primary"
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      discovery          = { dns_name = "test.isolated.internal", runtime_source_ranges = ["0.0.0.0/0"] }
    }
  }
  expect_failures = [var.config]
}

run "https_preserves_primary_denies_and_explicit_exceptions" {
  command = apply
  module { source = "./modules/gke-isolated-workers-network" }
  variables {
    network        = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    primary_subnet = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
    primary_cidrs  = ["11.20.0.0/20"]
    config = {
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
      discovery          = { dns_name = "test.isolated.internal", runtime_source_ranges = ["12.20.0.0/20"] }
      egress_rules       = { proxy = { destination_ranges = ["10.90.0.4/32"], ports = ["8443"] } }
    }
  }
  assert {
    condition = (
      contains(google_compute_firewall.private_egress.destination_ranges, "11.20.0.0/20") &&
      contains(google_compute_firewall.private_egress.destination_ranges, "12.20.0.0/20") &&
      google_compute_firewall.egress["proxy"].priority < google_compute_firewall.private_egress.priority &&
      one(google_compute_firewall.egress["proxy"].allow).ports == tolist(["8443"])
    )
    error_message = "Public HTTPS must not bypass known primary ranges. Explicit private egress must remain scoped and take precedence."
  }
}

run "isolated_node_identity_roles" {
  command = apply
  module { source = "./modules/gke-cluster" }
  variables {
    project_id                           = "braintrust-test"
    gke_services_node_service_account_id = "braintrust-services-nodes"
    region                               = "us-central1"
    gke_cluster_mode                     = "standard"
    gke_network                          = "primary"
    gke_subnetwork                       = "workers"
    gke_kms_cmek_id                      = "key"
  }
  assert {
    condition = (
      google_service_account.services_nodes[0].account_id == "braintrust-services-nodes" &&
      toset(keys(google_project_iam_member.services_nodes)) == toset(["roles/container.defaultNodeServiceAccount", "roles/logging.logWriter", "roles/monitoring.metricWriter", "roles/stackdriver.resourceMetadata.writer"]) &&
      alltrue([for grant in google_project_iam_member.services_nodes : grant.member == "serviceAccount:${output.gke_services_node_service_account_email}"])
    )
    error_message = "Node IAM must grant only the required node roles to its dedicated identity."
  }
}

run "one_block_and_automatic_runtime_ranges" {
  command = apply
  variables {
    # The public primary does not allocate this otherwise-overlapping range.
    gke_control_plane_cidr = "10.64.72.0/28"
    gke_isolated_workers = {
      authorized_cidrs = ["192.0.2.10/32"]
      network_cidr     = "10.64.0.0/16"
      discovery        = { dns_name = "test.isolated.internal" }
    }
  }
  assert {
    condition = (
      output.gke_isolated_workers.node_cidr == "10.64.64.0/24" &&
      output.gke_isolated_workers.pod_cidr == "10.64.0.0/18" &&
      output.gke_isolated_workers.service_cidr == "10.64.68.0/22" &&
      local.isolated_network_config.control_plane_cidr == "10.64.72.0/28" &&
      local.isolated_network_config.discovery.runtime_source_ranges == toset([var.subnet_cidr_range, "10.20.0.0/20"])
    )
    error_message = "One block must produce disjoint cluster ranges and derive runtime access from the primary cluster."
  }
}

run "reject_null_authorized_cidrs" {
  command = plan
  variables {
    gke_isolated_workers = {
      network_cidr     = "10.64.0.0/16"
      authorized_cidrs = null
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "reject_empty_authorized_cidrs" {
  command = plan
  variables {
    gke_isolated_workers = {
      network_cidr     = "10.64.0.0/16"
      authorized_cidrs = []
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "reject_default_route_authorized_cidrs" {
  command = plan
  variables {
    gke_isolated_workers = {
      network_cidr     = "10.64.0.0/16"
      authorized_cidrs = ["0.0.0.0/0"]
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "reject_malformed_authorized_cidrs" {
  command = plan
  variables {
    gke_isolated_workers = {
      network_cidr     = "10.64.0.0/16"
      authorized_cidrs = ["not-a-cidr"]
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "reject_noncanonical_authorized_cidrs" {
  command = plan
  variables {
    gke_isolated_workers = {
      network_cidr     = "10.64.0.0/16"
      authorized_cidrs = ["192.0.2.7/24"]
    }
  }
  expect_failures = [var.gke_isolated_workers]
}

run "loop_flag_provisions_its_dependencies" {
  command = apply
  variables {
    enable_loop_runtime        = true
    enable_loop_runtime_ca_key = true
    loop_runtime_options       = { helm_chart_version = "7.8.1", worker_node_recovery = true }
  }
  assert {
    condition = (
      output.loop_runtime_ca_key_id != null &&
      output.loop_runtime_ca_key_id == module.kms[0].loop_runtime_ca_key_id &&
      output.loop_runtime_ca_key_id != module.kms[0].kms_key_id &&
      yamldecode(output.loop_runtime_helm_values_yaml).loopRuntime.sandbox.caKmsKey == output.loop_runtime_ca_key_id &&
      yamldecode(output.loop_runtime_helm_values_yaml).loopRuntime.sandbox.kubernetesAuth == "gke"
    )
    error_message = "Loop Runtime must receive a dedicated CA key alongside its GKE recovery configuration."
  }
  assert {
    condition = (
      output.gke_cluster_mode == "autopilot" &&
      length(module.gke_isolated_workers_pool) == 1 &&
      length(module.gke_isolated_services_pool) == 1 &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.serviceAccount.googleServiceAccount == output.loop_runtime_service_account &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.sandbox.clientTlsSecret == module.gke_loop_bootstrap[0].client_tls_secret &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.sandbox.dnsUrl == output.gke_isolated_workers.discovery.endpoint &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.sandbox.egressGateway.address == output.gke_isolated_workers.loop_egress.address &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.sandbox.egressGateway.url == output.gke_isolated_workers.loop_egress.url &&
      yamldecode(output.loop_runtime.helm_values_yaml).loopRuntime.sandbox.egressGateway.sourceRanges == output.gke_isolated_workers.loop_egress.source_ranges &&
      output.gke_isolated_workers.discovery.endpoint == "https://workers.sandbox.braintrust.internal:9400" &&
      length(module.gke_isolated_workers_cluster[0].gke_cluster_dns_endpoint) > 0 &&
      length(module.gke_loop_bootstrap) == 1 &&
      !strcontains(output.loop_runtime.helm_values_yaml, "PRIVATE KEY")
    )
    error_message = "Enabling Loop must provision its workers, identity, private discovery and IAM-authenticated application connection without a separate worker configuration."
  }
  assert {
    condition = (
      module.gke_isolated_workers_cluster[0].gke_cluster_access.private_endpoint_enabled &&
      module.gke_isolated_workers_cluster[0].gke_cluster_access.dns.allow_external_traffic &&
      !module.gke_isolated_workers_cluster[0].gke_cluster_access.dns.enable_k8s_tokens_via_dns &&
      !module.gke_isolated_workers_cluster[0].gke_cluster_access.dns.enable_k8s_certs_via_dns
    )
    error_message = "The Loop flag must make the IP endpoint private and enable external DNS access using IAM, with Kubernetes tokens and client certificates disabled over DNS."
  }
  assert {
    condition     = toset(module.gke_isolated_workers_pool[0].node_locations) == toset(["us-central1-a"])
    error_message = "The Loop flag must default the worker pool to one cluster zone."
  }
}

run "bucket_changes_keep_the_existing_loop_execution" {
  command = plan
  variables {
    enable_loop_runtime            = true
    enable_loop_runtime_ca_key     = true
    loop_runtime_options           = { helm_chart_version = "7.8.1", worker_node_recovery = true }
    gcs_additional_allowed_origins = ["https://extra.example.com"]
  }
  assert {
    # Replacing terraform_data.execution makes the execution token unknown in
    # this plan, even though the worker configuration has not changed.
    condition     = startswith(module.gke_loop_bootstrap[0].execution_token, "r")
    error_message = "A bucket-only change must keep the existing, plan-known worker execution token."
  }
}

# enable_loop_runtime = false must be able to delete the worker cluster.
run "disabling_loop_removes_workers_after_drain" {
  command = apply
  variables { enable_loop_runtime = false }
  assert {
    condition     = output.gke_isolated_workers == null && output.loop_runtime == null
    error_message = "A successful drain must permit Terraform to remove isolated Loop workers."
  }
}

run "loop_workers_are_removable" {
  command = plan
  variables { enable_loop_runtime = true }
  assert {
    condition     = !local.isolated_workers.deletion_protection && var.gke_isolated_workers.deletion_protection == null
    error_message = "Loop worker clusters must default to no deletion protection so turning Loop off removes them."
  }
}

run "standalone_workers_keep_deletion_protection" {
  command = plan
  variables {
    gke_isolated_workers = {
      authorized_cidrs   = ["192.0.2.10/32"]
      discovery          = { dns_name = "workers-test.isolated.internal", runtime_source_ranges = ["10.20.0.0/20"] }
      node_cidr          = "10.60.0.0/24"
      pod_cidr           = "10.64.0.0/18"
      service_cidr       = "10.65.0.0/22"
      control_plane_cidr = "10.60.1.0/28"
    }
  }
  assert {
    condition     = local.isolated_workers.deletion_protection && length(module.gke_loop_bootstrap) == 0
    error_message = "Standalone worker clusters must keep deletion protection by default."
  }
}

run "loop_worker_overrides_are_optional" {
  command = plan
  variables {
    enable_loop_runtime = true
    gke_isolated_workers = {
      network_cidr         = "10.96.0.0/16"
      machine_type         = "c3-standard-8-lssd"
      node_locations       = ["us-central1-b"]
      total_max_node_count = 2
    }
  }
  assert {
    condition = (
      local.isolated_workers.machine_type == "c3-standard-8-lssd" &&
      local.isolated_workers.total_max_node_count == 2 &&
      local.isolated_network_config.node_cidr == "10.96.64.0/24" &&
      local.isolated_network_config.discovery.dns_name == "sandbox.braintrust.internal"
    )
    error_message = "Worker tuning must not require explicit discovery or CI IP configuration."
  }
}

run "loop_rejects_an_unsupported_dns_identity" {
  command = plan
  variables {
    enable_loop_runtime = true
    gke_isolated_workers = {
      discovery = {
        dns_name                     = "sandbox.example.internal"
        external_dns_service_account = "custom-dns"
      }
    }
  }
  expect_failures = [var.gke_isolated_workers]
}


run "loop_can_create_a_worker_subnet_in_an_existing_vpc" {
  command = plan
  override_data {
    target = data.google_compute_subnetwork.primary_for_isolation[0]
    values = { ip_cidr_range = "10.0.0.0/24" }
  }
  variables {
    enable_loop_runtime        = true
    create_vpc                 = false
    existing_network_self_link = "https://www.googleapis.com/compute/v1/projects/braintrust-test/global/networks/primary"
    existing_subnet_self_link  = "https://www.googleapis.com/compute/v1/projects/braintrust-test/regions/us-central1/subnetworks/primary"
  }
  assert {
    condition     = length(module.gke_isolated_workers_network) == 1 && local.isolated_network_config.existing_subnet_self_link == null
    error_message = "Loop must create its own worker subnet when the primary deployment uses an existing VPC."
  }
}


run "explicit_null_workers_remain_disabled" {
  command = plan
  variables { gke_isolated_workers = null }
  assert {
    condition     = output.loop_runtime == null && output.gke_isolated_workers == null && length(module.gke_isolated_workers_cluster) == 0
    error_message = "Existing callers passing null must retain disabled workers."
  }
}
