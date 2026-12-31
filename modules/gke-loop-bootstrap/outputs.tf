locals {
  helm_values_yaml = yamlencode({
    loopRuntime = {
      enabled        = true
      image          = { tag = local.config.services_version }
      serviceAccount = { googleServiceAccount = var.runtime_service_account }
      sandbox = merge({
        dnsUrl = var.workers.discovery.endpoint
        egressGateway = {
          address      = var.workers.loop_egress.address
          url          = var.workers.loop_egress.url
          sourceRanges = var.workers.loop_egress.source_ranges
        }
        clientTlsSecret = "${google_secret_manager_secret.tls["client"].id}/versions/latest"
        # Empty values clear settings retained by Helm on upgrade.
        kubernetesApiUrl = var.options.worker_node_recovery ? var.endpoint : ""
        kubernetesAuth   = var.options.worker_node_recovery ? "gke" : ""
        caKmsKey         = var.sandbox_ca_kms_key == null ? "" : var.sandbox_ca_kms_key.id
      }, local.config.sandbox_image == null ? {} : { image = local.config.sandbox_image })
    }
  })
}

output "helm_values_yaml" {
  description = "Ready Loop values for an existing primary Helm release; contains references, not credentials."
  value       = local.helm_values_yaml
  depends_on  = [data.http.ready]
}

output "loop_runtime" {
  description = "Applied Loop configuration for the GKE app module."
  value = {
    helm_values_yaml        = local.helm_values_yaml
    helm_chart_version      = var.options.helm_chart_version
    services_version_pinned = var.options.services_version != null && var.options.services_version != ""
  }
  depends_on = [data.http.ready]
}

output "client_tls_secret" {
  description = "Runtime-readable client bundle reference, after worker bootstrap succeeds."
  value       = "${google_secret_manager_secret.tls["client"].id}/versions/latest"
  depends_on  = [data.http.ready]
}
output "services_version" {
  value      = local.services_version
  depends_on = [data.http.ready]
}
output "revision" {
  value      = local.revision
  depends_on = [data.http.ready]
}

output "execution_token" {
  description = "Installer execution suffix, stable until the worker configuration changes."
  value       = google_cloud_run_v2_job.install.run_execution_token
}
