terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "= 8.4.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "= 8.4.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

module "bootstrap" {
  source = "../.."

  project_id     = var.project_id
  project_number = var.project_number
  region         = var.region
  bootstrap_id   = var.bootstrap_id

  braintrust_bridge_service_account = var.braintrust_bridge_service_account

  organization_id                 = var.organization_id
  deployment_name                 = var.deployment_name
  enable_name_conditions          = var.enable_name_conditions
  diagnostics_approval            = var.diagnostics_approval
  diagnostics_approvers           = var.diagnostics_approvers
  diagnostics_notification_emails = var.diagnostics_notification_emails
  remove_default_compute_editor   = var.remove_default_compute_editor

  labels              = var.labels
  request_quotas      = var.request_quotas
  quota_contact_email = var.quota_contact_email
  quota_preferences   = var.quota_preferences
  state_storage       = var.state_storage
  evidence_storage    = var.evidence_storage
  license_secrets     = var.license_secrets

  license_secret_prefix = var.license_secret_prefix
}

output "bootstrap" {
  description = "Bootstrap metadata for later registration."
  value       = module.bootstrap.bootstrap
}

output "quota_preferences" {
  description = "Requested and granted quota values with pending approval status."
  value       = module.bootstrap.quota_preferences
}
