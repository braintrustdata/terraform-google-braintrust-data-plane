# Deployment permissions and grants.

# The deployer grants have three groups. data/permissions/deployment.json defines each role
# and its group, so that a customer can review the exact permissions.
# - project_wide: grants that cannot have a name condition. Both modes.
# - iam_management: IAM administration with role limits. Normal mode only.
# - data_plane: infrastructure roles with name conditions on deployment_name. Both modes.
locals {
  deployment_role_definitions = jsondecode(file("${path.module}/data/permissions/deployment.json")).roles
  deployment_roles = {
    for name, role in local.deployment_role_definitions : name => {
      group       = role.group
      description = role.description
      permissions = role.permissions
    }
  }
  bootstrap_role_definitions = jsondecode(file("${path.module}/data/permissions/deployment-bootstrap.json")).roles
  deployment_role_limits     = jsondecode(file("${path.module}/data/permissions/deployment-role-limits.json"))
  deployment_group_titles = {
    project_wide   = "Project-wide"
    iam_management = "IAM management"
    data_plane     = "Data plane"
  }
}

locals {
  loop_secret_suffixes      = ["-tls-seed", "-server-tls", "-client-tls"]
  loop_checkpoint_bucket_id = "-sandbox-filesystems-"
  license_secret_pattern    = "^projects/([a-z][a-z0-9-]{4,28}[a-z0-9]|[1-9][0-9]*)/secrets/[A-Za-z0-9_-]{1,255}$"
  bootstrap_storage_key_paths = [
    for name, config in local.storage : config.kms_key == null ? (
      "/locations/${config.kms_location}/keyRings/bt-${local.suffix}-${name}/cryptoKeys/storage"
    ) : "/${join("/", slice(split("/", config.kms_key), 2, 8))}"
  ]
  # Exclusions for the bootstrap resources. They stay as a second check when name conditions are on.
  exclude_bootstrap_buckets = "resource.type != 'storage.googleapis.com/Bucket' || !(resource.name in ${jsonencode([
    "projects/_/buckets/${google_storage_bucket.state.name}",
    "projects/_/buckets/${google_storage_bucket.evidence.name}",
  ])})"
  exclude_bootstrap_keys = "resource.type != 'cloudkms.googleapis.com/CryptoKey' || !(${join(" || ", [
    for path in local.bootstrap_storage_key_paths : "resource.name.endsWith(${jsonencode(path)})"
  ])})"
  # Conditions see service accounts as projects/-/serviceAccounts/<unique_id>, not as the email.
  exclude_bootstrap_accounts = "!(${join(" || ", [
    for name in sort(keys(local.service_accounts)) :
    "resource.name.endsWith(${jsonencode("/serviceAccounts/${google_service_account.bootstrap[name].unique_id}")})"
  ])})"
  # The deployer can grant only Workload Identity on the Loop installer account, for the installer Job.
  loop_installer_account = "resource.name.endsWith(${jsonencode("/serviceAccounts/${google_service_account.bootstrap["installer"].unique_id}")})"

  # Name prefixes of the data plane. The isolated worker and Loop resources use a short prefix with a hash.
  name_conditions = var.enable_name_conditions
  # Without deployment_name, the name terms are not used. The placeholder keeps the expressions valid.
  condition_name          = coalesce(var.deployment_name, "unset")
  name_prefix             = "${local.condition_name}-"
  short_prefix            = "${substr(replace(local.condition_name, "_", "-"), 0, 14)}-${substr(sha256(local.condition_name), 0, 6)}-"
  isolated_cluster_prefix = length(local.condition_name) <= 19 ? replace(local.condition_name, "_", "-") : "${substr(replace(local.condition_name, "_", "-"), 0, 12)}-${substr(sha256(local.condition_name), 0, 6)}"
  # The storage module truncates the name of the sandbox filesystems bucket to 34 characters.
  sandbox_bucket_prefix = "${substr(local.condition_name, 0, 34)}-"
  name_terms = {
    buckets = [
      "projects/_/buckets/${local.name_prefix}",
      "projects/_/buckets/${local.sandbox_bucket_prefix}",
    ]
    secrets = [
      "projects/${var.project_number}/secrets/${local.name_prefix}",
      "projects/${var.project_number}/secrets/${local.short_prefix}",
    ]
    keys  = ["projects/${var.project_id}/locations/${var.region}/keyRings/${local.name_prefix}"]
    sql   = ["projects/${var.project_id}/instances/${local.name_prefix}"]
    redis = ["projects/${var.project_id}/locations/${var.region}/instances/${local.name_prefix}"]
    # Cluster lifecycle requests use the project ID. The IAM-authenticated DNS
    # endpoint checks container.clusters.connect with the numeric project path.
    gke = flatten([for project in [var.project_id, var.project_number] : [
      "projects/${project}/locations/${var.region}/clusters/${local.name_prefix}",
      "projects/${project}/locations/${var.region}/clusters/${local.isolated_cluster_prefix}-gke-isolated-workers",
    ]])
    network = flatten([for prefix in distinct([local.name_prefix, local.short_prefix]) : [
      "projects/${var.project_id}/global/networks/${prefix}",
      "projects/${var.project_id}/regions/${var.region}/subnetworks/${prefix}",
      "projects/${var.project_id}/regions/${var.region}/routers/${prefix}",
    ]])
    # The Loop egress address of the isolated workers uses the short prefix.
    addresses = [
      "projects/${var.project_id}/global/addresses/${local.name_prefix}",
      "projects/${var.project_id}/regions/${var.region}/addresses/${local.name_prefix}",
      "projects/${var.project_id}/regions/${var.region}/addresses/${local.short_prefix}",
      "projects/${var.project_id}/regions/${var.region}/forwardingRules/${local.name_prefix}",
    ]
    firewalls = [
      "projects/${var.project_id}/global/firewalls/${local.short_prefix}",
      "projects/${var.project_id}/global/networks/${local.short_prefix}",
    ]
  }
  # A term that starts with another term of the same family adds nothing. Drop it to save condition operators.
  name_condition = {
    for family, terms in local.name_terms : family => join(" || ", [
      for term in distinct(terms) : "resource.name.startsWith(${jsonencode(term)})"
      if !anytrue([for other in distinct(terms) : other != term && startswith(term, other)])
    ])
  }
  # Peering create is checked on the network. The operation poll is checked on projects/<number>.
  psa_condition = "resource.name.extract('/global/networks/{name}').startsWith(${jsonencode(local.name_prefix)}) || resource.name == ${jsonencode("projects/${var.project_number}")}"

  # IAM management role limits. The roles are the grants that the data-plane module makes.
  # Custom role entries use the prefix custom: and name a role that the bootstrap defines.
  allowed_roles = {
    for kind, roles in local.deployment_role_limits : kind => [
      for role in roles : startswith(role, "custom:") ? google_project_iam_custom_role.worker_dns[trimprefix(role, "custom:")].name : role
    ] if kind != "description"
  }
  allowed_project_roles        = local.allowed_roles.project
  allowed_bucket_roles         = local.allowed_roles.buckets
  allowed_key_roles            = local.allowed_roles.keys
  allowed_secret_roles         = local.allowed_roles.secrets
  allowed_account_roles        = local.allowed_roles.service_accounts
  allowed_loop_installer_roles = local.allowed_roles.loop_installer_account
  role_limit                   = "api.getAttribute('iam.googleapis.com/modifiedGrantsByRole', [])"

  loop_secret_condition = join(" || ", flatten([for suffix in local.loop_secret_suffixes : [
    "(resource.type == 'secretmanager.googleapis.com/Secret' && resource.name.endsWith('${suffix}'))",
    "(resource.type == 'secretmanager.googleapis.com/SecretVersion' && resource.name.extract('projects/${var.project_number}/secrets/{secret}/versions/').endsWith('${suffix}'))",
  ]]))

  loop_secret_name_condition = join(" || ", [
    "resource.name.startsWith(${jsonencode("projects/${var.project_number}/secrets/${local.short_prefix}loop-")})",
    "resource.name.startsWith(${jsonencode("projects/${var.project_number}/secrets/${local.name_prefix}loop-client-tls")})",
  ])

  # Each entry lists the parts of one grant condition. The parts are joined with &&.
  # The name parts apply only if enable_name_conditions is true.
  deployment_condition_parts = {
    iam_project          = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_project_roles)})" }]
    iam_buckets          = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_bucket_roles)})" }, { always = local.exclude_bootstrap_buckets }, { name = local.name_condition.buckets }]
    iam_keys             = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_key_roles)})" }, { always = local.exclude_bootstrap_keys }, { name = local.name_condition.keys }]
    iam_secrets          = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_secret_roles)})" }, { name = local.name_condition.secrets }]
    iam_service_accounts = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_account_roles)})" }, { always = local.exclude_bootstrap_accounts }]
    service_accounts     = [{ always = local.exclude_bootstrap_accounts }]
    iam_loop_installer   = [{ always = "${local.role_limit}.hasOnly(${jsonencode(local.allowed_loop_installer_roles)})" }, { always = local.loop_installer_account }]
    service_account_use  = [{ always = local.exclude_bootstrap_accounts }]
    gke                  = [{ name = local.name_condition.gke }]
    network              = [{ name = "${local.name_condition.network} || ${local.name_condition.addresses}" }]
    psa                  = [{ name = local.psa_condition }]
    sql                  = [{ name = local.name_condition.sql }]
    redis                = [{ name = local.name_condition.redis }]
    kms                  = [{ always = local.exclude_bootstrap_keys }, { name = local.name_condition.keys }]
    storage              = [{ always = local.exclude_bootstrap_buckets }, { name = local.name_condition.buckets }]
    storage_create       = [{ name = local.name_condition.buckets }]
    secrets = [{ always = <<-EOT
      (resource.type == 'secretmanager.googleapis.com/Secret' && resource.name.endsWith('-postgres-password')) ||
      (resource.type == 'secretmanager.googleapis.com/SecretVersion' && resource.name.extract('projects/${var.project_number}/secrets/{secret}/versions/').endsWith('-postgres-password'))
    EOT
    }, { name = local.name_condition.secrets }]
    secret_create = [{ name = local.name_condition.secrets }]
    # The suffix terms and the name terms together pass the IAM limit of 12 logical operators.
    # With name conditions, the exact Loop secret prefixes replace the suffix terms.
    loop_secrets = [{ always = local.name_conditions ? local.loop_secret_name_condition : local.loop_secret_condition }]
    firewall     = [{ name = local.name_condition.firewalls }]
    loop_storage = [{ always = "resource.type == 'storage.googleapis.com/Object' && resource.name.extract('projects/_/buckets/{bucket}/objects/').extract('${local.loop_checkpoint_bucket_id}{suffix}') != ''" }, { name = local.name_condition.buckets }]
  }
  deployment_condition_titles = {
    storage      = "exclude_bootstrap_buckets"
    kms          = "exclude_bootstrap_keys"
    secrets      = "module_postgres_secrets"
    loop_secrets = "module_loop_tls_secrets"
    loop_storage = "module_loop_checkpoint_objects"
  }
  deployment_conditions = {
    for key, parts in local.deployment_condition_parts : key => join(" && ", [
      for part in parts : "(${trimspace(coalesce(lookup(part, "always", null), lookup(part, "name", null)))})"
      if lookup(part, "always", null) != null || local.name_conditions
    ])
  }
  license_secret_projects = {
    for secret in var.license_secrets : secret => (
      split("/", secret)[1] == var.project_number ? var.project_id : split("/", secret)[1]
    ) if can(regex(local.license_secret_pattern, secret))
  }

  # Per-deployment license secrets: one project grant for each secret ID under the prefix.
  # Module-owned secrets (the Postgres password and the Loop TLS secrets) stay out, even if a
  # deployment name starts with the prefix. Version resources use the secret ID from their path.
  license_prefix_enabled = var.license_secret_prefix != ""
  license_prefix_path    = "projects/${var.project_number}/secrets/${var.license_secret_prefix}"
  license_owned_suffixes = concat(["-postgres-password"], local.loop_secret_suffixes)
  license_version_secret = "resource.name.extract('projects/${var.project_number}/secrets/{secret}/versions/')"
  # IAM permits at most 12 logical operators in one condition. Factoring the
  # shared prefix check out of the two resource-type branches uses 12, not 13.
  license_prefix_condition = "resource.name.startsWith('${local.license_prefix_path}') && (${join(" || ", [
    "(resource.type == 'secretmanager.googleapis.com/Secret' && !(${join(" || ", [for suffix in local.license_owned_suffixes : "resource.name.endsWith('${suffix}')"])}))",
    "(resource.type == 'secretmanager.googleapis.com/SecretVersion' && !(${join(" || ", [for suffix in local.license_owned_suffixes : "${local.license_version_secret}.endsWith('${suffix}')"])}))",
  ])})"
  license_role_projects = toset(concat(values(local.license_secret_projects), local.license_prefix_enabled ? [var.project_id] : []))
}

resource "google_project_iam_custom_role" "deployment" {
  for_each = local.deployment_roles

  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_deploy_${each.key}"
  title       = "Braintrust Deployment ${each.key}"
  description = "${local.deployment_group_titles[each.value.group]}. ${each.value.description}"
  permissions = each.value.permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_member" "deployment" {
  for_each = local.deployment_roles

  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.deployment[each.key].name
  member  = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"

  dynamic "condition" {
    for_each = lookup(local.deployment_conditions, each.key, "") == "" ? [] : [local.deployment_conditions[each.key]]
    content {
      title      = lookup(local.deployment_condition_titles, each.key, "bt_deploy_${each.key}")
      expression = condition.value
    }
  }
}

# Roles that the deployer grants to the external-dns principal of the isolated workers.
# The deployer cannot create custom roles. The data plane receives the names in isolated_worker_dns_roles.
locals {
  worker_dns_roles = jsondecode(file("${path.module}/data/permissions/worker-dns.json")).roles
}

resource "google_project_iam_custom_role" "worker_dns" {
  for_each = local.worker_dns_roles

  project     = data.google_project.customer.project_id
  role_id     = "bt_${local.suffix}_${each.key}"
  title       = "Braintrust isolated worker ${replace(each.key, "_", " ")}"
  description = each.value.description
  permissions = each.value.permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_custom_role" "license" {
  for_each = local.license_role_projects

  project     = each.value
  role_id     = "bt_${local.suffix}_license"
  title       = "Braintrust license reads"
  description = "Read metadata, policy, and existing version payloads on license secrets."
  permissions = local.bootstrap_role_definitions.license.permissions
  depends_on  = [google_project_service.required]
}

# The provider reads the project of a secret grant from secret_id. The grant
# uses the project from the same path, so a project number does not change to
# the project ID on each plan and replace the grant. The custom role stays in
# the project ID form.
resource "google_secret_manager_secret_iam_member" "license" {
  for_each = local.license_secret_projects

  project   = split("/", each.key)[1]
  secret_id = each.key
  role      = google_project_iam_custom_role.license[each.value].name
  member    = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"
}

# Read access on each license secret under license_secret_prefix in the bootstrap project.
resource "google_project_iam_member" "license_prefix" {
  count = local.license_prefix_enabled ? 1 : 0

  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.license[var.project_id].name
  member  = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"

  condition {
    title      = "bt_license_prefix"
    expression = local.license_prefix_condition
  }
}

resource "google_service_account_iam_member" "deployment_bridge" {
  service_account_id = google_service_account.bootstrap["deployment"].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${var.braintrust_bridge_service_account}"
}

# Cloud Storage can reject a new role after IAM reports successful creation.
# The Google provider does not retry the role hierarchy error.
resource "time_sleep" "storage_role_propagation" {
  create_duration = "60s"

  triggers = {
    state_role    = google_project_iam_custom_role.foundation["state"].name
    evidence_role = google_project_iam_custom_role.foundation["evidence"].name
  }

  lifecycle {
    replace_triggered_by = [
      google_project_iam_custom_role.foundation["state"],
      google_project_iam_custom_role.foundation["evidence"],
    ]
  }
}

resource "google_storage_bucket_iam_member" "state" {
  bucket = google_storage_bucket.state.name
  role   = google_project_iam_custom_role.foundation["state"].name
  member = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"

  depends_on = [time_sleep.storage_role_propagation]
}

resource "google_storage_bucket_iam_member" "evidence" {
  bucket = google_storage_bucket.evidence.name
  role   = google_project_iam_custom_role.foundation["evidence"].name
  member = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"

  depends_on = [time_sleep.storage_role_propagation]
}

# Readiness reads reuse Deployment. No key cryptographic use or policy mutation applies.
locals {
  # Keys for for_each depend only on reviewed inputs, not newly created key IDs.
  key_metadata_projects = {
    for group, names in local.storage_key_groups : group => (
      local.storage[names[0]].kms_key == null ? var.project_id : (
        try(split("/", local.storage[names[0]].kms_key)[1], "invalid") == var.project_number ? var.project_id : try(split("/", local.storage[names[0]].kms_key)[1], "invalid")
      )
    )
  }
  external_metadata_projects = toset([
    for project in concat(values(local.key_metadata_projects), values(local.license_secret_projects)) : project
    if project != var.project_id && project != var.project_number
  ])
}

# A distinct role per key group avoids role-name collisions across project aliases.
resource "google_project_iam_custom_role" "key_metadata" {
  for_each = local.storage_key_groups

  project     = local.key_metadata_projects[each.key]
  role_id     = "bt_${local.suffix}_key_metadata_${substr(sha256(each.key), 0, 12)}"
  title       = "Braintrust bootstrap key metadata"
  description = "Read selected key metadata and policy without cryptographic use or mutation."
  permissions = local.bootstrap_role_definitions.key_metadata.permissions
  depends_on  = [google_project_service.required]
}

resource "google_kms_crypto_key_iam_member" "deployment_metadata" {
  for_each = local.storage_key_groups

  crypto_key_id = local.storage_keys[each.value[0]]
  role          = google_project_iam_custom_role.key_metadata[each.key].name
  member        = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"
  depends_on    = [data.google_kms_crypto_key.existing_storage]
}

# These two metadata permissions need a project grant. They include no inventory or IAM writes.
resource "google_project_iam_custom_role" "external_metadata" {
  for_each = local.external_metadata_projects

  project     = each.value
  role_id     = "bt_${local.suffix}_external_metadata_${substr(sha256(each.value), 0, 12)}"
  title       = "Braintrust external resource metadata"
  description = "Read known role definitions and project identity for selected external keys and license secrets."
  permissions = local.bootstrap_role_definitions.external_metadata.permissions
  depends_on  = [google_project_service.required]
}

resource "google_project_iam_member" "external_metadata" {
  for_each = local.external_metadata_projects

  project = each.value
  role    = google_project_iam_custom_role.external_metadata[each.key].name
  member  = "serviceAccount:${google_service_account.bootstrap["deployment"].email}"
}
