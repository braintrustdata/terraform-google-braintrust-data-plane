data "http" "primary_helm_values" {
  url                = "https://raw.githubusercontent.com/braintrustdata/helm/${var.options.helm_chart_version}/braintrust/values.yaml"
  request_timeout_ms = 30000

  lifecycle {
    postcondition {
      condition = self.status_code == 200 && try(
        can(yamldecode(self.response_body).loopRuntime.sandbox.clientTlsSecret) &&
        can(regex(local.published_version_pattern, yamldecode(self.response_body).loopRuntime.image.tag)),
        false
      )
      error_message = "The selected primary Helm chart must support Loop client TLS and pin a published Loop Runtime services version."
    }
  }
}

locals {
  published_version_pattern = "^v?[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$"
  primary_loop_values       = try(yamldecode(data.http.primary_helm_values.response_body).loopRuntime, null)
  primary_services_version  = try(local.primary_loop_values.image.tag, null)
  services_version          = coalesce(var.options.services_version, local.primary_services_version)
  custom_images             = !can(regex(local.published_version_pattern, local.services_version))
  artifacts_version         = "v${trimprefix(local.custom_images ? local.primary_services_version : local.services_version, "v")}"
  # Older Helm charts lack the locked worker image. Read their services
  # manifest, and use that manifest for overrides to a different release.
  use_primary_bundle = local.artifacts_version == "v${trimprefix(local.primary_services_version, "v")}" && try(trimspace(local.primary_loop_values.sandboxServiceImage) != "", false)
}

data "http" "sandbox_release" {
  count              = local.use_primary_bundle ? 0 : 1
  url                = "https://braintrust-cf-us-east-1.s3.amazonaws.com/braintrust-${local.artifacts_version}.yaml"
  request_timeout_ms = 30000

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Could not read the Sandbox Service artifacts for ${local.artifacts_version}."
    }
  }
}

locals {
  release_outputs = try(yamldecode(data.http.sandbox_release[0].response_body).Outputs, {})
  bundle_values   = try(local.release_outputs.SandboxServiceHelmValues.Value["Fn::Sub"][0], local.release_outputs.SandboxServiceHelmValues.Value["Fn::Sub"], "")
  # Deployment-specific values include unquoted numeric parameters.
  bundle        = try(jsondecode(replace(local.bundle_values, "/[$][{][^}]+[}]/", "null")), {})
  worker_chart  = local.use_primary_bundle ? try(local.primary_loop_values.sandboxServiceChart, "") : try(local.release_outputs.SandboxServiceChartUrl.Value, "")
  chart_sha256  = try(regex("^https://braintrust-cf-us-east-1[.]s3[.]amazonaws[.]com/sandbox-service/([0-9a-f]{64})/sandbox-service-[A-Za-z0-9._-]+[.]tgz$", local.worker_chart)[0], "")
  worker_image  = local.use_primary_bundle ? local.primary_loop_values.sandboxServiceImage : try(local.bundle.image, "")
  sandbox_image = local.use_primary_bundle ? try(local.primary_loop_values.sandbox.image, "") : try(local.bundle.prewarmTemplates[0].image, "")
}
