data "google_client_config" "current" {}
data "google_project" "current" {
  project_id = data.google_client_config.current.project
}

locals {
  name     = "${substr(replace(var.deployment_name, "_", "-"), 0, 14)}-${substr(sha256(var.deployment_name), 0, 6)}-loop"
  versions = jsondecode(file("${path.module}/VERSIONS.json"))
  # lock_versions pins the worker chart to the release in VERSIONS.json by
  # digest. The chart is published as X.Y.Z for release vX.Y.Z, and
  # options.services_version changes only the images, not the chart.
  chart                     = "oci://public.ecr.aws/braintrust/helm/sandbox-service:${trimprefix(local.versions.services_version, "v")}@${local.versions.chart_digest}"
  installer_service_account = var.deploy_service_account_email != null ? var.deploy_service_account_email : google_service_account.installer[0].email
  secret_ids = {
    seed   = "${local.name}-tls-seed"
    server = "${local.name}-server-tls"
    client = "${split("@", var.runtime_service_account)[0]}-client-tls"
  }
  config = {
    project          = data.google_project.current.project_id
    endpoint         = var.endpoint
    namespace        = var.workers.discovery.external_dns_namespace
    hostname         = var.workers.discovery.hostname
    checkpoint_store = var.workers.checkpoint_store
    dns_args         = var.workers.discovery.external_dns_extra_args
    services_version = coalesce(var.options.services_version, local.versions.services_version)
    replicas         = var.options.worker_replicas
    overrides        = jsondecode(var.options.worker_helm_values == "" ? "{}" : jsonencode(yamldecode(var.options.worker_helm_values)))
    license_secret   = var.options.brainstore_license_secret_name
    telemetry        = var.options.control_plane_telemetry
    secrets          = { for kind, secret in google_secret_manager_secret.tls : kind => secret.id }
    helm_url         = local.versions.helm_url
    helm_sha256      = local.versions.helm_sha256
    chart            = local.chart
  }
  command  = ["python3"]
  revision = substr(sha256(jsonencode({ config = local.config, script = filesha256("${path.module}/bootstrap.py"), image = local.versions.image, command = local.command, service_account = local.installer_service_account })), 0, 20)

  installer_namespace                = "braintrust-loop-installer"
  installer_kubernetes_account       = "loop-installer"
  installer_workload_identity_member = "serviceAccount:${data.google_project.current.project_id}.svc.id.goog[${local.installer_namespace}/${local.installer_kubernetes_account}]"
  # Stable until the worker configuration changes or the execution is replaced for a retry.
  execution_token = substr(sha256(terraform_data.execution.id), 0, 8)
}

resource "google_project_service" "bootstrap" {
  for_each           = toset(["secretmanager.googleapis.com"])
  project            = data.google_project.current.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_service_account" "installer" {
  count        = var.deploy_service_account_email == null ? 1 : 0
  account_id   = local.name
  display_name = "Loop worker installer"
}

resource "google_project_iam_member" "installer_cluster" {
  count   = var.deploy_service_account_email == null ? 1 : 0
  project = data.google_project.current.project_id
  role    = "roles/container.admin"
  member  = "serviceAccount:${local.installer_service_account}"
}

resource "google_secret_manager_secret" "tls" {
  for_each  = local.secret_ids
  secret_id = each.value
  replication {
    auto {}
  }
  depends_on = [google_project_service.bootstrap]
}

resource "google_secret_manager_secret_iam_member" "installer_read" {
  for_each  = local.secret_ids
  secret_id = google_secret_manager_secret.tls[each.key].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${local.installer_service_account}"
}

resource "google_secret_manager_secret_iam_member" "installer_write" {
  for_each  = local.secret_ids
  secret_id = google_secret_manager_secret.tls[each.key].id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${local.installer_service_account}"
}

resource "google_secret_manager_secret_iam_member" "runtime" {
  secret_id = google_secret_manager_secret.tls["client"].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.runtime_service_account}"
}

resource "google_project_iam_member" "license" {
  count   = var.options.brainstore_license_secret_name == "" ? 0 : 1
  project = data.google_project.current.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${local.installer_service_account}"
  condition {
    title      = "loop-worker-telemetry-license"
    expression = "resource.name == 'projects/${data.google_project.current.number}/secrets/${var.options.brainstore_license_secret_name}' || resource.name.startsWith('projects/${data.google_project.current.number}/secrets/${var.options.brainstore_license_secret_name}/versions/')"
  }
}

resource "terraform_data" "execution" {
  triggers_replace = local.revision
  lifecycle {
    precondition {
      condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", local.versions.services_version)) && can(regex("^sha256:[0-9a-f]{64}$", local.versions.chart_digest))
      error_message = "modules/gke-loop-bootstrap/VERSIONS.json must pin services_version to vX.Y.Z and chart_digest to a sha256 digest; run ./lock_versions for the release."
    }
  }
}

# The installer runs as a Kubernetes Job on the worker cluster's services pool.
# Before a change that replaces the worker cluster, destroy the installer namespace with -target.
# The provider cannot reach the old cluster during the replacement, so Terraform cannot move these
# objects to the new cluster in the same apply.
# Workload Identity gives the Job the installer service account, which installs the chart
# through the IAM-authenticated DNS endpoint, as the Terraform caller would.
resource "kubernetes_namespace_v1" "installer" {
  metadata {
    name   = local.installer_namespace
    labels = { "app.kubernetes.io/managed-by" = "terraform" }
  }
}

resource "kubernetes_service_account_v1" "installer" {
  metadata {
    name        = local.installer_kubernetes_account
    namespace   = kubernetes_namespace_v1.installer.metadata[0].name
    annotations = { "iam.gke.io/gcp-service-account" = local.installer_service_account }
  }
  automount_service_account_token = false
}

# The project workload identity pool exists only after a GKE cluster with Workload Identity exists.
# The namespace dependency orders this grant after the worker cluster.
# The installer account can belong to another project. IAM resolves the project from the email.
resource "google_service_account_iam_member" "installer_workload_identity" {
  count              = var.options.grant_installer_workload_identity ? 1 : 0
  service_account_id = "projects/-/serviceAccounts/${local.installer_service_account}"
  role               = "roles/iam.workloadIdentityUser"
  member             = local.installer_workload_identity_member
  depends_on         = [kubernetes_namespace_v1.installer]
}

resource "kubernetes_job_v1" "install" {
  metadata {
    name      = "${local.name}-setup-${local.execution_token}"
    namespace = kubernetes_namespace_v1.installer.metadata[0].name
    labels    = { "app.kubernetes.io/name" = "loop-installer" }
  }
  spec {
    backoff_limit           = 0
    active_deadline_seconds = 3000
    template {
      metadata {
        labels = { "app.kubernetes.io/name" = "loop-installer" }
      }
      spec {
        service_account_name            = kubernetes_service_account_v1.installer.metadata[0].name
        automount_service_account_token = false
        restart_policy                  = "Never"
        # The services pool runs the worker controller and DNS. The Helm binary is amd64.
        node_selector = {
          "braintrust.io/workload" = "sandbox-system"
          "kubernetes.io/arch"     = "amd64"
        }
        security_context {
          seccomp_profile { type = "RuntimeDefault" }
        }
        container {
          name    = "install"
          image   = local.versions.image
          command = local.command
          args    = ["-c", file("${path.module}/bootstrap.py")]
          env {
            name  = "LOOP_BOOTSTRAP_CONFIG"
            value = jsonencode(local.config)
          }
          resources {
            requests = { cpu = "250m", memory = "512Mi" }
            limits   = { cpu = "1", memory = "1Gi" }
          }
          security_context {
            allow_privilege_escalation = false
            capabilities { drop = ["ALL"] }
          }
        }
      }
    }
  }
  wait_for_completion = true
  timeouts {
    create = "60m"
    update = "60m"
  }
  lifecycle {
    replace_triggered_by = [terraform_data.execution]
  }
  depends_on = [
    google_project_service.bootstrap,
    google_project_iam_member.installer_cluster,
    google_project_iam_member.license,
    google_service_account_iam_member.installer_workload_identity,
    google_secret_manager_secret_iam_member.installer_read,
    google_secret_manager_secret_iam_member.installer_write,
    google_secret_manager_secret_iam_member.runtime,
  ]
}
