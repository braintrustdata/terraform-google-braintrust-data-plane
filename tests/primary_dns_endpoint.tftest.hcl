mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}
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
}
mock_provider "google-beta" {}
mock_provider "random" {}

variables { deployment_name = "braintrust" }

run "dns_endpoint_unchanged_by_default" {
  command = apply
  assert {
    condition     = module.gke-cluster[0].gke_cluster_access.dns == null && output.gke_cluster_dns_endpoint == null
    error_message = "Existing deployments must keep their control plane endpoint configuration."
  }
}

run "dns_endpoint_allows_external_iam_access" {
  command = apply
  variables { gke_dns_endpoint_enabled = true }
  assert {
    condition = (
      module.gke-cluster[0].gke_cluster_access.dns.allow_external_traffic &&
      !module.gke-cluster[0].gke_cluster_access.dns.enable_k8s_tokens_via_dns &&
      !module.gke-cluster[0].gke_cluster_access.dns.enable_k8s_certs_via_dns
    )
    error_message = "The primary cluster must expose an IAM-authenticated DNS endpoint with Kubernetes tokens and client certificates disabled."
  }
}

# The mock provider does not generate the endpoint name inside the configured block, so this run replaces
# the cluster module outputs.
run "dns_endpoint_output_comes_from_the_primary_cluster" {
  command = plan
  variables { gke_dns_endpoint_enabled = true }
  override_module {
    target = module.gke-cluster
    outputs = {
      gke_cluster_name               = "braintrust-gke"
      gke_cluster_endpoint           = "10.0.0.2"
      gke_cluster_dns_endpoint       = "gke-0123456789abcdef.us-central1.gke.goog"
      gke_cluster_master_version     = "1.33.0"
      gke_cluster_id                 = "projects/braintrust-test/locations/us-central1/clusters/braintrust-gke"
      gke_node_locations             = ["us-central1-a", "us-central1-b", "us-central1-c"]
      gke_cluster_location           = "us-central1"
      gke_node_service_account_email = "braintrust-gke-cluster@braintrust-test.iam.gserviceaccount.com"
      workload_identity_pool         = "braintrust-test.svc.id.goog"
    }
  }
  assert {
    condition     = output.gke_cluster_dns_endpoint == "gke-0123456789abcdef.us-central1.gke.goog"
    error_message = "The DNS endpoint output must come from the primary cluster."
  }
}

run "dns_endpoint_internal_only" {
  command = apply
  variables { gke_dns_endpoint_enabled = false }
  assert {
    condition     = !module.gke-cluster[0].gke_cluster_access.dns.allow_external_traffic
    error_message = "false must keep the DNS endpoint closed to traffic from outside Google Cloud."
  }
}
