provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

# The isolated Loop worker cluster. Its DNS endpoint authenticates with a Google access token.
# gke-gcloud-auth-plugin renews the token, because an apply can wait up to 50 minutes for the
# Loop installer Job. It uses Application Default Credentials. Install it with
# `gcloud components install gke-gcloud-auth-plugin`. It runs only with enable_loop_runtime.
provider "kubernetes" {
  alias = "isolated_workers"
  host  = try(module.braintrust-data-plane.loop_installer_kubernetes.host, null)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    args        = ["--use_application_default_credentials"]
  }
}
