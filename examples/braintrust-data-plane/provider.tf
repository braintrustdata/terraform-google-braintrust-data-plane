provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

data "google_client_config" "current" {}

# The isolated Loop worker cluster. Its DNS endpoint authenticates with a Google access token.
provider "kubernetes" {
  alias = "isolated_workers"
  host  = try(module.braintrust-data-plane.loop_installer_kubernetes.host, null)
  token = data.google_client_config.current.access_token
}
