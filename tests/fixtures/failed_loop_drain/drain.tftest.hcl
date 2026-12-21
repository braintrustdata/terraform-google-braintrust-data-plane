# Run only through test_loop_drain.py: the destroy provisioner must fail.
# Every provider is mocked; gcloud is replaced by tests/fixtures/bin/gcloud.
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
  mock_resource "google_cloud_run_v2_job" {
    defaults = { id = "projects/braintrust-test/locations/us-central1/jobs/loop-setup" }
  }
  mock_resource "google_container_cluster" {
    defaults = {
      cluster_ipv4_cidr = "10.20.0.0/20"
      node_locations    = ["us-central1-a", "us-central1-b"]
    }
  }
  mock_data "google_client_config" {
    defaults = { region = "us-central1", project = "braintrust-test" }
  }
  mock_data "google_project" {
    defaults = { project_id = "braintrust-test", number = "123456789012" }
  }
  mock_data "google_project_iam_custom_roles" {
    defaults = { roles = [] }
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

run "create_loop" {
  command = apply
  variables { enable_loop_runtime = true }
}

run "disable_loop_with_failed_drain" {
  command = apply
  variables { enable_loop_runtime = false }
}
