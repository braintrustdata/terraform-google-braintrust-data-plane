terraform {
  required_version = ">= 1.9"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.31, < 4.0"
      # The Loop installer Job runs on the isolated worker cluster, never on the primary cluster.
      configuration_aliases = [kubernetes.isolated_workers]
    }
    google = {
      source  = "hashicorp/google"
      version = ">= 8.2.0, < 9.0.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 8.2.0, < 9.0.0"
    }
  }
}
