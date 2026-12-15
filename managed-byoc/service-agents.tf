locals {
  # data/permissions/service-agents.json defines the agents and their roles.
  service_agent_definitions = jsondecode(file("${path.module}/data/permissions/service-agents.json"))
  # The primary agents are supported by the legacy identity endpoint.
  primary_service_agents = {
    for name, agent in local.service_agent_definitions.primary.agents : name => merge(agent, {
      email = replace(agent.email, "{project_number}", var.project_number)
    })
  }
  # The KMS grants use this address, not the data source, so that the address is known during the plan.
  storage_service_agent_email = replace(local.service_agent_definitions.storage.email, "{project_number}", var.project_number)
  # Compute and the GKE node agent follow API activation, not the default VM account.
  activation_service_agents = {
    for name, agent in local.service_agent_definitions.activation.agents : name => merge(agent, {
      email = replace(agent.email, "{project_number}", var.project_number)
    })
  }
  platform_service_agents = merge({
    for name, config in local.primary_service_agents : name => {
      service = config.service
      email   = google_project_service_identity.required[name].email
      member  = google_project_service_identity.required[name].member
      role    = config.role
    }
    }, {
    for name, config in local.activation_service_agents : name => {
      service = config.service
      email   = config.email
      member  = "serviceAccount:${config.email}"
      role    = config.role
    }
  })
}

resource "google_project_service_identity" "required" {
  for_each = local.primary_service_agents
  provider = google-beta

  project = data.google_project.customer.project_id
  service = each.value.service

  lifecycle {
    postcondition {
      condition     = self.email == each.value.email && self.member == "serviceAccount:${each.value.email}"
      error_message = "The generated identity must match the selected service agent in the customer project."
    }
  }

  depends_on = [google_project_service.required]
}

resource "google_project_iam_member" "service_agents" {
  for_each = local.platform_service_agents

  project = data.google_project.customer.project_id
  role    = each.value.role
  member  = each.value.member

  # Retained resources and other data planes can still require these platform grants.
  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.required]
}
