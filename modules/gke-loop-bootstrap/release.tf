locals {
  registry      = "https://public.ecr.aws"
  registry_repo = "braintrust/helm/braintrust"

  # These published charts predate the OCI metadata annotation.
  legacy_services_version = lookup(local.versions.legacy_charts, var.options.helm_chart_version, null)
  read_registry           = local.legacy_services_version == null
}

data "http" "registry_token" {
  count              = local.read_registry ? 1 : 0
  url                = "${local.registry}/token/?service=public.ecr.aws&scope=repository:${local.registry_repo}:pull"
  request_timeout_ms = 30000

  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && try(length(jsondecode(self.response_body).token) > 0, false)
      error_message = "Could not obtain an anonymous token from Amazon ECR Public for the Braintrust Helm chart."
    }
  }
}

data "http" "chart_manifest" {
  count              = local.read_registry ? 1 : 0
  url                = "${local.registry}/v2/${local.registry_repo}/manifests/${var.options.helm_chart_version}"
  request_timeout_ms = 30000
  request_headers = {
    Accept        = "application/vnd.oci.image.manifest.v1+json"
    Authorization = "Bearer ${jsondecode(data.http.registry_token[0].response_body).token}"
  }

  lifecycle {
    postcondition {
      condition = self.status_code == 200 && try(
        jsondecode(self.response_body).config.mediaType == "application/vnd.cncf.helm.config.v1+json" &&
        can(regex("^sha256:[0-9a-f]{64}$", jsondecode(self.response_body).config.digest)),
        false
      )
      error_message = "The selected version must be a published Braintrust Helm chart in Amazon ECR Public."
    }
  }
}

data "http" "chart_config" {
  count              = local.read_registry ? 1 : 0
  url                = "${local.registry}/v2/${local.registry_repo}/blobs/${jsondecode(data.http.chart_manifest[0].response_body).config.digest}"
  request_timeout_ms = 30000
  request_headers = {
    Authorization = "Bearer ${jsondecode(data.http.registry_token[0].response_body).token}"
  }

  lifecycle {
    postcondition {
      condition = self.status_code == 200 && try(
        jsondecode(self.response_body).version == var.options.helm_chart_version &&
        sha256(self.response_body) == trimprefix(jsondecode(data.http.chart_manifest[0].response_body).config.digest, "sha256:"),
        false
      )
      error_message = "The published Helm chart metadata does not match the requested version and manifest digest."
    }
  }
}

locals {
  published_version_pattern = "^v?[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$"
  primary_bundle = jsondecode(local.read_registry ? try(
    jsondecode(data.http.chart_config[0].response_body).annotations["braintrust.dev/sandbox-release"], "null"
    ) : jsonencode(merge(local.versions.legacy_bundles[local.legacy_services_version], {
      runtime_tag          = local.legacy_services_version
      worker_node_recovery = false
  })))

  primary_services_version = try(local.primary_bundle.runtime_tag, null)
  services_version         = coalesce(var.options.services_version, local.primary_services_version, "unavailable")
  custom_images            = !can(regex(local.published_version_pattern, local.services_version))
  artifacts_version        = "v${trimprefix(local.services_version, "v")}"
  use_primary_bundle       = local.custom_images || local.services_version == local.primary_services_version || try(local.artifacts_version == "v${trimprefix(local.primary_bundle.services_version, "v")}", false)
  bundle                   = local.use_primary_bundle ? local.primary_bundle : try(local.versions.legacy_bundles[local.artifacts_version], null)

  worker_chart  = try(local.bundle.worker_chart, "")
  worker_image  = try(local.bundle.worker_image, "")
  sandbox_image = try(local.bundle.guest_image, "")

  # Only the checked-in bundles can use the original S3 packages.
  legacy_package = !local.read_registry || !local.use_primary_bundle
  oci_chart      = try("oci://public.ecr.aws/braintrust/helm/sandbox-service:${trimprefix(local.bundle.services_version, "v")}@sha256:", "")
  valid_worker_chart = (
    (local.oci_chart != "" && try(startswith(local.worker_chart, local.oci_chart), false) && can(regex("@sha256:[0-9a-f]{64}$", local.worker_chart))) ||
    (local.legacy_package && can(regex("^https://braintrust-cf-us-east-1[.]s3[.]amazonaws[.]com/sandbox-service/[0-9a-f]{64}/sandbox-service-0[.]1[.]0[.]tgz$", local.worker_chart)))
  )
}
