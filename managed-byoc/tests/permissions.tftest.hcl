mock_provider "time" {}

mock_provider "google-beta" {}

mock_provider "google" {
  override_during = plan

  mock_data "google_project_ancestry" {
    defaults = { org_id = "123456789" }
  }
  mock_data "google_project" {
    defaults = { project_id = "customer-project", number = "123456789012", org_id = "123456789", folder_id = "" }
  }
  mock_resource "google_project_iam_custom_role" {
    defaults = { name = "projects/customer-project/roles/mockRole" }
  }
}

override_resource {
  override_during = plan
  target          = google_service_account.bootstrap["deployment"]
  values = {
    unique_id = "111111111111111111111"
    name      = "projects/customer-project/serviceAccounts/deployment@customer-project.iam.gserviceaccount.com"
    email     = "deployment@customer-project.iam.gserviceaccount.com"
  }
}
override_resource {
  override_during = plan
  target          = google_service_account.bootstrap["observer"]
  values = {
    unique_id = "222222222222222222222"
    name      = "projects/customer-project/serviceAccounts/observer@customer-project.iam.gserviceaccount.com"
    email     = "observer@customer-project.iam.gserviceaccount.com"
  }
}
override_resource {
  override_during = plan
  target          = google_service_account.bootstrap["installer"]
  values = {
    unique_id = "333333333333333333333"
    name      = "projects/customer-project/serviceAccounts/installer@customer-project.iam.gserviceaccount.com"
    email     = "installer@customer-project.iam.gserviceaccount.com"
  }
}

variables {
  project_id                        = "customer-project"
  project_number                    = "123456789012"
  region                            = "us-central1"
  bootstrap_id                      = "bsp_019d1234-8abc-7def-8123-456789abc111"
  braintrust_bridge_service_account = "bootstrap-bridge@bridge-project.iam.gserviceaccount.com"
  organization_id                   = "123456789"
  deployment_name                   = "customer"
}

run "workload_roles_and_grants" {
  command = plan

  # IAM rejects custom role descriptions longer than 256 bytes.
  assert {
    condition = alltrue([for role in concat(
      values(google_project_iam_custom_role.foundation),
      values(google_project_iam_custom_role.deployment),
      values(google_project_iam_custom_role.worker_dns),
      values(google_project_iam_custom_role.license),
      values(google_project_iam_custom_role.key_metadata),
      values(google_project_iam_custom_role.external_metadata),
      [
        google_project_iam_custom_role.diagnostics,
        google_project_iam_custom_role.diagnostics_revoke,
        google_project_iam_custom_role.loop_installer,
      ],
    ) : length(role.description) <= 256])
    error_message = "Every custom role description must be at most 256 characters."
  }

  assert {
    condition = (
      toset(keys(google_project_iam_custom_role.deployment)) == toset([
        "read", "services", "kubernetes", "cloudsql_users", "dns",
        "iam_project", "iam_buckets", "iam_keys", "iam_secrets", "iam_service_accounts", "iam_loop_installer", "service_account_create", "service_account_use", "service_accounts", "service_identity",
        "gke", "network", "psa", "sql", "redis", "kms", "storage", "storage_create", "secrets", "secret_create", "loop_secrets", "loop_storage", "loop_run_cleanup", "firewall"
      ]) &&
      toset(keys(google_project_iam_member.deployment)) == toset(keys(google_project_iam_custom_role.deployment)) &&
      alltrue([for grant in google_project_iam_member.deployment :
        grant.project == "customer-project" && grant.member == "serviceAccount:deployment@customer-project.iam.gserviceaccount.com"
      ]) &&
      google_project_iam_member.observer.member == "serviceAccount:observer@customer-project.iam.gserviceaccount.com"
    )
    error_message = "Only Deployment receives the workload roles, and Observer retains its separate identity."
  }
  assert {
    condition = alltrue([for role in values(google_project_iam_custom_role.deployment) :
      length(role.permissions) > 0 && length(role.permissions) == length(distinct(role.permissions)) &&
      alltrue([for permission in role.permissions : !strcontains(permission, "*")])
    ])
    error_message = "Every workload role must use explicit, nonempty, unique permissions."
  }
  assert {
    condition = (
      contains(google_project_iam_custom_role.deployment["read"].permissions, "compute.networkEndpointGroups.get") &&
      length(google_project_iam_member.deployment["read"].condition) == 0
    )
    error_message = "Deployment must read the network endpoint groups that GKE names for an ingress, so that a destroy can wait until they are gone."
  }
  assert {
    condition = (
      contains(google_project_iam_custom_role.deployment["service_account_create"].permissions, "iam.serviceAccounts.create") &&
      contains(google_project_iam_custom_role.deployment["service_accounts"].permissions, "iam.serviceAccounts.enable") &&
      contains(google_project_iam_custom_role.deployment["service_accounts"].permissions, "iam.serviceAccounts.disable") &&
      contains(google_project_iam_custom_role.deployment["cloudsql_users"].permissions, "cloudsql.users.create") &&
      contains(google_project_iam_custom_role.deployment["redis"].permissions, "redis.instances.updateAuth") &&
      contains(google_project_iam_custom_role.deployment["redis"].permissions, "redis.instances.getAuthString") &&
      contains(google_project_iam_custom_role.deployment["dns"].permissions, "dns.networks.bindPrivateDNSZone") &&
      contains(google_project_iam_custom_role.deployment["network"].permissions, "compute.networks.updatePolicy")
    )
    error_message = "Workload roles must cover the reviewed account recovery, initial SQL, Redis AUTH, private DNS, and network dependencies."
  }
  assert {
    condition = length(setintersection(toset(flatten([for name, role in google_project_iam_custom_role.deployment : tolist(role.permissions) if !startswith(name, "loop_") && !startswith(name, "iam_")])), toset([
      "iam.serviceAccounts.getAccessToken", "iam.serviceAccounts.getOpenIdToken", "iam.serviceAccounts.signBlob", "iam.serviceAccounts.signJwt",
      "iam.serviceAccounts.implicitDelegation", "iam.serviceAccountKeys.create", "iam.serviceAccountKeys.upload",
      "container.clusters.getCredentials", "container.pods.exec", "container.pods.attach", "container.pods.portForward", "container.pods.getLogs",
      "container.pods.proxy", "container.nodes.proxy", "container.serviceAccounts.createToken", "container.clusterRoles.bind", "container.clusterRoles.escalate",
      "container.roles.bind", "container.roles.escalate", "storage.objects.get", "storage.objects.create", "storage.objects.update", "storage.objects.delete",
      "storage.hmacKeys.create", "cloudkms.cryptoKeyVersions.destroy", "cloudkms.cryptoKeyVersions.update", "cloudkms.cryptoKeyVersions.restore",
      "cloudkms.cryptoKeyVersions.useToDecrypt", "cloudkms.cryptoKeyVersions.useToEncrypt", "logging.logEntries.list", "logging.privateLogEntries.list",
      "serviceusage.services.disable", "serviceusage.services.enable", "cloudquotas.quotas.update", "cloudsql.instances.executeSql", "cloudsql.instances.login",
      "cloudsql.users.update", "cloudsql.instances.restoreBackup", "secretmanager.secrets.setIamPolicy", "storage.buckets.setIamPolicy",
      "cloudkms.cryptoKeys.setIamPolicy", "iam.serviceAccounts.setIamPolicy", "resourcemanager.projects.setIamPolicy",
      "iam.roles.create", "iam.roles.update", "iam.roles.delete", "iam.roles.undelete"
    ]))) == 0
    error_message = "Normal workload roles must exclude token minting, sessions, logs, object payloads, destructive keys, quota writes, and unsupported SQL paths."
  }
  assert {
    condition = (
      length(google_project_iam_custom_role.license) == 0 && length(google_secret_manager_secret_iam_member.license) == 0 &&
      !output.bootstrap.issuable && !output.bootstrap.machine_execution_supported
    )
    error_message = "Provisional role definitions must not advertise live execution or unrequested license access."
  }
  assert {
    condition = alltrue([for name, role in google_project_iam_custom_role.deployment :
      alltrue([for permission in role.permissions : !endswith(permission, ".setIamPolicy")]) if !startswith(name, "iam_") && name != "dns"
    ])
    error_message = "Only the IAM management roles, and the unchanged Loop DNS role, can change IAM policies."
  }
  assert {
    condition = alltrue([for name in ["iam_project", "iam_buckets", "iam_keys", "iam_secrets", "iam_service_accounts", "iam_loop_installer"] :
      strcontains(google_project_iam_member.deployment[name].condition[0].expression, "modifiedGrantsByRole")
    ])
    error_message = "Every IAM management grant must limit the roles that the deployer can grant."
  }
  assert {
    condition = (
      strcontains(google_project_iam_member.deployment["iam_service_accounts"].condition[0].expression, "/serviceAccounts/111111111111111111111") &&
      strcontains(google_project_iam_member.deployment["iam_service_accounts"].condition[0].expression, "/serviceAccounts/222222222222222222222") &&
      strcontains(google_project_iam_member.deployment["iam_service_accounts"].condition[0].expression, "/serviceAccounts/333333333333333333333") &&
      strcontains(google_project_iam_member.deployment["service_accounts"].condition[0].expression, "/serviceAccounts/111111111111111111111") &&
      strcontains(google_project_iam_member.deployment["service_accounts"].condition[0].expression, "/serviceAccounts/333333333333333333333") &&
      google_project_iam_custom_role.deployment["service_account_use"].permissions == toset(["iam.serviceAccounts.actAs"]) &&
      !contains(google_project_iam_custom_role.deployment["service_accounts"].permissions, "iam.serviceAccounts.actAs") &&
      alltrue([for id in ["111111111111111111111", "222222222222222222222", "333333333333333333333"] :
        strcontains(google_project_iam_member.deployment["service_account_use"].condition[0].expression, "/serviceAccounts/${id}")
      ]) &&
      !strcontains(google_project_iam_member.deployment["iam_project"].condition[0].expression, "roles/owner") &&
      strcontains(google_project_iam_member.deployment["iam_project"].condition[0].expression, "roles/container.defaultNodeServiceAccount")
    )
    error_message = "IAM management grants and actAs must exclude the bootstrap accounts, and allow only the node roles on the project."
  }
  assert {
    condition = alltrue([for name in ["gke", "network", "psa", "sql", "redis", "kms", "storage", "storage_create", "secrets", "secret_create", "loop_secrets", "loop_storage"] :
      strcontains(google_project_iam_member.deployment[name].condition[0].expression, "customer-") ||
      strcontains(google_project_iam_member.deployment[name].condition[0].expression, "customer-${substr(sha256("customer"), 0, 6)}-")
    ]) && strcontains(google_project_iam_member.deployment["firewall"].condition[0].expression, "global/firewalls/customer-${substr(sha256("customer"), 0, 6)}-")
    error_message = "Data plane grants must have name conditions on deployment_name."
  }
  assert {
    condition = alltrue([for name in ["read", "services", "kubernetes", "cloudsql_users", "dns", "service_account_create", "service_identity"] :
      length(google_project_iam_member.deployment[name].condition) == 0
    ])
    error_message = "Project-wide grants have no conditions."
  }
}

run "gke_dns_and_lifecycle_name_boundaries" {
  command = plan

  assert {
    condition     = google_project_iam_member.deployment["gke"].condition[0].expression == "(resource.name.startsWith(\"projects/customer-project/locations/us-central1/clusters/customer-\") || resource.name.startsWith(\"projects/123456789012/locations/us-central1/clusters/customer-\"))"
    error_message = "GKE grants must match the project ID for lifecycle and the project number for DNS connect, with the same region and cluster prefix."
  }

  assert {
    condition = alltrue([for test in [
      { resource = "projects/customer-project/locations/us-central1/clusters/customer-gke-autopilot", allowed = true },
      { resource = "projects/123456789012/locations/us-central1/clusters/customer-gke-autopilot", allowed = true },
      { resource = "projects/customer-project/locations/us-central1/clusters/customer-gke-isolated-workers", allowed = true },
      { resource = "projects/123456789012/locations/us-central1/clusters/customer-gke-isolated-workers", allowed = true },
      { resource = "projects/other-project/locations/us-central1/clusters/customer-gke-autopilot", allowed = false },
      { resource = "projects/999999999999/locations/us-central1/clusters/customer-gke-autopilot", allowed = false },
      { resource = "projects/123456789012/locations/us-east1/clusters/customer-gke-autopilot", allowed = false },
      { resource = "projects/customer-project/locations/us-central1/clusters/customer2-gke-autopilot", allowed = false },
      { resource = "projects/123456789012/locations/us-central1/clusters/unrelated-gke-autopilot", allowed = false },
      { resource = "projects/123456789012/zones/us-central1-a/clusters/customer-gke-autopilot", allowed = false },
      ] : test.allowed == anytrue([
        for prefix in regexall("resource\\.name\\.startsWith\\(\"([^\"]+)\"\\)", google_project_iam_member.deployment["gke"].condition[0].expression) : startswith(test.resource, prefix[0])
    ])])
    error_message = "Supporting DNS project numbers must preserve the project, region, deployment prefix, and regional-cluster boundaries."
  }
}

run "name_conditions_off" {
  command = plan

  variables {
    deployment_name        = null
    enable_name_conditions = false
  }

  assert {
    condition = alltrue([for name in ["gke", "network", "psa", "sql", "redis", "storage_create", "secret_create"] :
      length(google_project_iam_member.deployment[name].condition) == 0
    ]) && length(google_project_iam_member.deployment["firewall"].condition) == 0
    error_message = "Without name conditions, the data plane grants have no name terms."
  }

  assert {
    condition = (
      strcontains(google_project_iam_member.deployment["iam_project"].condition[0].expression, "modifiedGrantsByRole") &&
      strcontains(google_project_iam_member.deployment["iam_buckets"].condition[0].expression, "modifiedGrantsByRole") &&
      !strcontains(google_project_iam_member.deployment["iam_buckets"].condition[0].expression, "startsWith") &&
      alltrue([for suffix in ["-tls-seed", "-server-tls", "-client-tls"] :
        strcontains(google_project_iam_member.deployment["loop_secrets"].condition[0].expression, suffix)
      ]) &&
      strcontains(google_project_iam_member.deployment["storage"].condition[0].expression, "storage.googleapis.com/Bucket")
    )
    error_message = "Without name conditions, the role limits and the bootstrap exclusions stay."
  }
}

run "reject_name_conditions_without_name" {
  command = plan

  variables {
    deployment_name = null
  }

  expect_failures = [var.enable_name_conditions]
}

run "observer_health_without_workload_configuration" {
  command = plan
  assert {
    condition = (
      alltrue([for permission in google_project_iam_custom_role.foundation["observer"].permissions :
        endswith(permission, ".get") || endswith(permission, ".list")
      ]) &&
      alltrue([for permission in google_project_iam_custom_role.foundation["observer"].permissions :
        !startswith(permission, "container.") || contains(["container.clusters.get", "container.clusters.list", "container.operations.get"], permission)
      ]) &&
      length(setintersection(toset(google_project_iam_custom_role.foundation["observer"].permissions), toset([
        "storage.objects.get", "secretmanager.versions.access", "redis.instances.getAuthString", "cloudsql.users.list", "iam.serviceAccounts.getAccessToken",
        "logging.logEntries.list", "logging.privateLogEntries.list", "logging.views.access", "container.pods.get", "container.pods.getStatus",
        "container.deployments.get", "container.statefulSets.get", "container.replicaSets.get", "container.configMaps.get", "container.secrets.get"
      ]))) == 0 &&
      contains(google_project_iam_custom_role.foundation["observer"].permissions, "monitoring.timeSeries.list") &&
      contains(google_project_iam_custom_role.foundation["observer"].permissions, "compute.backendServices.get") &&
      contains(google_project_iam_custom_role.foundation["observer"].permissions, "cloudsql.instances.get") &&
      contains(google_project_iam_custom_role.foundation["observer"].permissions, "monitoring.alertPolicies.get")
    )
    error_message = "Observer health must use approved cloud APIs and metrics without workload specifications, credentials, payloads, or logs."
  }
}

run "loop_compatibility_without_interactive_access" {
  command = plan
  assert {
    condition = alltrue([for permission in [
      "container.statefulSets.create", "container.jobs.create", "container.daemonSets.create", "container.clusterRoles.create", "container.clusterRoleBindings.create",
      "container.customResourceDefinitions.create", "container.thirdPartyObjects.create", "container.validatingWebhookConfigurations.create",
      "container.mutatingWebhookConfigurations.create", "container.apiServices.create", "container.nodes.update", "container.pods.delete",
      "container.pods.evict", "container.statefulSets.getScale", "container.statefulSets.updateScale", "container.endpointSlices.list", "container.leases.update", "container.persistentVolumeClaims.create"
    ] : contains(google_project_iam_custom_role.deployment["kubernetes"].permissions, permission)])
    error_message = "Loop retains related worker lifecycle capabilities without a blanket cluster-admin or interactive grant."
  }
  assert {
    condition = (
      toset(flatten([for role in google_project_iam_custom_role.deployment : [for permission in role.permissions : permission if startswith(permission, "run.")]])) == toset(["run.jobs.delete", "run.jobs.get", "run.operations.get"]) &&
      length(google_project_iam_member.deployment["loop_run_cleanup"].condition) == 0 &&
      google_project_iam_custom_role.deployment["iam_loop_installer"].permissions == toset(["iam.serviceAccounts.setIamPolicy"]) &&
      strcontains(google_project_iam_member.deployment["iam_loop_installer"].condition[0].expression, "hasOnly([\"roles/iam.workloadIdentityUser\"])") &&
      strcontains(google_project_iam_member.deployment["iam_loop_installer"].condition[0].expression, "resource.name.endsWith(\"/serviceAccounts/333333333333333333333\")") &&
      !strcontains(google_project_iam_member.deployment["iam_loop_installer"].condition[0].expression, "111111111111111111111")
    )
    error_message = "The installer Job replaces Cloud Run. The deployer can only refresh and delete a remaining Cloud Run job, and can grant only Workload Identity on the Loop installer account."
  }
  assert {
    condition = (
      toset(google_project_iam_custom_role.loop_installer.permissions) == setunion(
        toset(google_project_iam_custom_role.deployment["kubernetes"].permissions),
        toset([
          "container.clusters.connect", "container.clusters.get",
          "container.clusterRoles.bind", "container.clusterRoles.escalate", "container.roles.bind", "container.roles.escalate",
        ])
      ) &&
      length(setintersection(toset(google_project_iam_custom_role.loop_installer.permissions), toset([
        "container.pods.exec", "container.pods.attach", "container.serviceAccounts.createToken", "container.clusters.create", "container.clusters.delete"
      ]))) == 0 &&
      google_project_iam_member.loop_installer.member == "serviceAccount:installer@customer-project.iam.gserviceaccount.com" &&
      google_project_iam_member.loop_installer.role == google_project_iam_custom_role.loop_installer.name &&
      length(google_project_iam_member.loop_installer.condition) == 0 &&
      output.bootstrap.loop_installer_service_account == "installer@customer-project.iam.gserviceaccount.com"
    )
    error_message = "The Loop installer account has the deployer Kubernetes permissions, cluster connect, and RBAC escalate and bind on the project, without interactive access, token creation, or cluster lifecycle."
  }
  assert {
    condition = (
      google_project_iam_member.deployment["loop_secrets"].condition[0].title == "module_loop_tls_secrets" &&
      strcontains(google_project_iam_member.deployment["loop_secrets"].condition[0].expression, "projects/123456789012/secrets/customer-${substr(sha256("customer"), 0, 6)}-loop-") &&
      strcontains(google_project_iam_member.deployment["loop_secrets"].condition[0].expression, "projects/123456789012/secrets/customer-loop-client-tls") &&
      !strcontains(google_project_iam_member.deployment["loop_secrets"].condition[0].expression, "postgres") &&
      !contains(google_project_iam_custom_role.deployment["loop_secrets"].permissions, "secretmanager.secrets.setIamPolicy") &&
      contains(google_project_iam_custom_role.deployment["loop_secrets"].permissions, "secretmanager.versions.add")
    )
    error_message = "Loop TLS secret administration must be limited to the Loop TLS secret names. Its IAM grants are in the IAM management group."
  }
  assert {
    condition = (
      toset(google_project_iam_custom_role.deployment["loop_storage"].permissions) == toset(["storage.objects.delete"]) &&
      google_project_iam_member.deployment["loop_storage"].condition[0].title == "module_loop_checkpoint_objects" &&
      strcontains(google_project_iam_member.deployment["loop_storage"].condition[0].expression, "storage.googleapis.com/Object") &&
      strcontains(google_project_iam_member.deployment["loop_storage"].condition[0].expression, ".extract('-sandbox-filesystems-{suffix}') != ''")
    )
    error_message = "Loop checkpoint removal permits object deletion only within the Loop checkpoint bucket, without object reads or writes."
  }
}

run "destination_and_secret_conditions" {
  command = plan
  assert {
    condition = (
      google_project_iam_member.deployment["storage"].condition[0].title == "exclude_bootstrap_buckets" &&
      strcontains(google_project_iam_member.deployment["storage"].condition[0].expression, "projects/_/buckets/${google_storage_bucket.state.name}") &&
      strcontains(google_project_iam_member.deployment["storage"].condition[0].expression, "projects/_/buckets/${google_storage_bucket.evidence.name}") &&
      google_project_iam_member.deployment["kms"].condition[0].title == "exclude_bootstrap_keys" &&
      google_project_iam_member.deployment["secrets"].condition[0].title == "module_postgres_secrets" &&
      strcontains(google_project_iam_member.deployment["secrets"].condition[0].expression, "-postgres-password") &&
      strcontains(google_project_iam_member.deployment["secrets"].condition[0].expression, "SecretVersion") &&
      strcontains(google_project_iam_member.deployment["secret_create"].condition[0].expression, "projects/123456789012/secrets/customer-") &&
      toset(google_project_iam_custom_role.deployment["secret_create"].permissions) == toset(["secretmanager.secrets.create"])
    )
    error_message = "Direct workload grants must exclude bootstrap buckets and keys and scope managed secret access separately from project-level creation."
  }
}

run "existing_key_exclusion_paths" {
  command = plan
  variables {
    state_storage    = { location = "US", kms_key = "projects/key-project/locations/us/keyRings/customer/cryptoKeys/state" }
    evidence_storage = { location = "US", kms_key = "projects/key-project/locations/us/keyRings/customer/cryptoKeys/evidence" }
  }
  override_data {
    target = data.google_kms_crypto_key.existing_storage["projects/key-project/locations/us/keyRings/customer/cryptoKeys/state"]
    values = { purpose = "ENCRYPT_DECRYPT", primary = [{ name = "key-version", state = "ENABLED" }] }
  }
  override_data {
    target = data.google_kms_crypto_key.existing_storage["projects/key-project/locations/us/keyRings/customer/cryptoKeys/evidence"]
    values = { purpose = "ENCRYPT_DECRYPT", primary = [{ name = "key-version", state = "ENABLED" }] }
  }
  assert {
    condition = (
      strcontains(google_project_iam_member.deployment["kms"].condition[0].expression, "/locations/us/keyRings/customer/cryptoKeys/state") &&
      strcontains(google_project_iam_member.deployment["kms"].condition[0].expression, "/locations/us/keyRings/customer/cryptoKeys/evidence")
    )
    error_message = "Bootstrap key exclusions must follow selected existing key paths."
  }
}

run "exact_license_grants" {
  command = plan
  variables {
    license_secrets = [
      "projects/customer-project/secrets/brainstore-license-key",
      "projects/123456789012/secrets/second-license",
    ]
  }
  assert {
    condition = (
      length(google_secret_manager_secret_iam_member.license) == 2 &&
      toset(keys(google_project_iam_custom_role.license)) == toset(["customer-project"]) &&
      alltrue([for role in google_project_iam_custom_role.license :
        toset(role.permissions) == toset(["secretmanager.secrets.get", "secretmanager.secrets.getIamPolicy", "secretmanager.versions.get", "secretmanager.versions.access"])
      ]) &&
      alltrue([for ref, grant in google_secret_manager_secret_iam_member.license :
        grant.secret_id == ref && grant.member == "serviceAccount:deployment@customer-project.iam.gserviceaccount.com"
      ]) &&
      google_secret_manager_secret_iam_member.license["projects/123456789012/secrets/second-license"].project == "123456789012" &&
      google_secret_manager_secret_iam_member.license["projects/customer-project/secrets/brainstore-license-key"].project == "customer-project" &&
      google_secret_manager_secret_iam_member.loop_installer_license["projects/123456789012/secrets/second-license"].project == "123456789012" &&
      !strcontains(google_project_iam_member.deployment["iam_secrets"].condition[0].expression, "brainstore-license-key") &&
      toset(keys(google_secret_manager_secret_iam_member.loop_installer_license)) == toset(keys(google_secret_manager_secret_iam_member.license)) &&
      alltrue([for ref, grant in google_secret_manager_secret_iam_member.loop_installer_license :
        grant.secret_id == ref && grant.role == google_project_iam_custom_role.license["customer-project"].name &&
        grant.member == "serviceAccount:installer@customer-project.iam.gserviceaccount.com"
      ])
    )
    error_message = "License grants must be read-only on exact references, for the deployer and the Loop installer account. Each grant must use the project from its secret path, because the provider reads the project from that path."
  }
}

run "reject_license_version" {
  command = plan
  variables { license_secrets = ["projects/customer-project/secrets/license/versions/latest"] }
  expect_failures = [var.license_secrets]
}

run "reject_license_in_loop_tls_namespace" {
  command = plan
  variables { license_secrets = ["projects/123456789012/secrets/braintrust-server-tls"] }
  expect_failures = [var.license_secrets]
}

run "reject_license_in_managed_secret_namespace" {
  command = plan
  variables { license_secrets = ["projects/123456789012/secrets/braintrust-postgres-password"] }
  expect_failures = [var.license_secrets]
}

run "reject_malformed_license" {
  command = plan
  variables { license_secrets = ["license"] }
  expect_failures = [var.license_secrets]
}

run "worker_dns_roles_for_the_data_plane" {
  command = plan

  assert {
    condition = (
      toset(keys(google_project_iam_custom_role.worker_dns)) == toset(["dns_list", "dns_records"]) &&
      alltrue([for key, role in google_project_iam_custom_role.worker_dns : startswith(role.role_id, "bt_") && endswith(role.role_id, "_${key}")]) &&
      google_project_iam_custom_role.worker_dns["dns_list"].permissions == toset(["dns.managedZones.list"]) &&
      !anytrue([for role in google_project_iam_custom_role.worker_dns : startswith(role.role_id, "braintrustIsolated")])
    )
    error_message = "The bootstrap must define its own bt_ DNS roles and no v1 role IDs."
  }

  assert {
    condition     = contains(google_project_iam_custom_role.deployment["read"].permissions, "iam.roles.list")
    error_message = "The deployer must list custom roles, so the data plane can find DNS roles when isolated_worker_dns_roles is not set."
  }
}

# The isolated workers and the storage module shorten some names of a long deployment_name.
# The Loop egress address uses the 14-character prefix with a hash. The sandbox filesystems bucket uses the first 34 characters.
run "long_deployment_name_matches_shortened_names" {
  command = plan
  variables {
    deployment_name = "customer-europe-west-production-data-plane"
  }
  assert {
    condition = alltrue([for project in ["customer-project", "123456789012"] :
      strcontains(google_project_iam_member.deployment["gke"].condition[0].expression, "projects/${project}/locations/us-central1/clusters/customer-eur-${substr(sha256("customer-europe-west-production-data-plane"), 0, 6)}-gke-isolated-workers") &&
      strcontains(google_project_iam_member.deployment["gke"].condition[0].expression, "projects/${project}/locations/us-central1/clusters/customer-europe-west-production-data-plane-")
    ])
    error_message = "Both project aliases must retain the primary and shortened isolated-worker cluster prefixes."
  }
  assert {
    condition = (
      strcontains(google_project_iam_member.deployment["network"].condition[0].expression, "/addresses/customer-europ-${substr(sha256("customer-europe-west-production-data-plane"), 0, 6)}-") &&
      strcontains(google_project_iam_member.deployment["storage"].condition[0].expression, "projects/_/buckets/customer-europe-west-production-da-") &&
      strcontains(google_project_iam_member.deployment["storage_create"].condition[0].expression, "projects/_/buckets/customer-europe-west-production-da-") &&
      strcontains(google_project_iam_member.deployment["loop_storage"].condition[0].expression, "projects/_/buckets/customer-europe-west-production-da-")
    )
    error_message = "The name conditions must match the Loop egress address and the sandbox filesystems bucket of a long deployment_name."
  }
  assert {
    condition = alltrue([
      for key, member in google_project_iam_member.deployment :
      length(regexall("&&|\\|\\|", try(member.condition[0].expression, ""))) <= 12
    ])
    error_message = "Each deployer condition must stay within the IAM limit of 12 logical operators."
  }
}

run "license_prefix_off_by_default" {
  command = plan
  assert {
    condition = (
      length(google_project_iam_member.license_prefix) == 0 &&
      length(google_project_iam_member.loop_installer_license_prefix) == 0 &&
      output.bootstrap.license_secret_prefix == ""
    )
    error_message = "Without license_secret_prefix, the bootstrap must make no prefix license grant."
  }
}

run "license_prefix_grants" {
  command = plan
  variables { license_secret_prefix = "braintrust-license-" }
  assert {
    condition = (
      toset(keys(google_project_iam_custom_role.license)) == toset(["customer-project"]) &&
      google_project_iam_member.license_prefix[0].member == "serviceAccount:deployment@customer-project.iam.gserviceaccount.com" &&
      google_project_iam_member.loop_installer_license_prefix[0].member == "serviceAccount:installer@customer-project.iam.gserviceaccount.com" &&
      google_project_iam_member.license_prefix[0].role == google_project_iam_custom_role.license["customer-project"].name &&
      google_project_iam_member.loop_installer_license_prefix[0].role == google_project_iam_custom_role.license["customer-project"].name &&
      google_project_iam_member.license_prefix[0].condition[0].title == "bt_license_prefix" &&
      google_project_iam_member.loop_installer_license_prefix[0].condition[0].title == "bt_license_prefix" &&
      google_project_iam_member.license_prefix[0].condition[0].expression == google_project_iam_member.loop_installer_license_prefix[0].condition[0].expression &&
      google_project_iam_member.license_prefix[0].condition[0].expression == "resource.name.startsWith('projects/123456789012/secrets/braintrust-license-') && (${join(" || ", [
        "(resource.type == 'secretmanager.googleapis.com/Secret' && !(resource.name.endsWith('-postgres-password') || resource.name.endsWith('-tls-seed') || resource.name.endsWith('-server-tls') || resource.name.endsWith('-client-tls')))",
        "(resource.type == 'secretmanager.googleapis.com/SecretVersion' && !(resource.name.extract('projects/123456789012/secrets/{secret}/versions/').endsWith('-postgres-password') || resource.name.extract('projects/123456789012/secrets/{secret}/versions/').endsWith('-tls-seed') || resource.name.extract('projects/123456789012/secrets/{secret}/versions/').endsWith('-server-tls') || resource.name.extract('projects/123456789012/secrets/{secret}/versions/').endsWith('-client-tls')))",
      ])})" &&
      length(google_secret_manager_secret_iam_member.license) == 0 &&
      output.bootstrap.license_secret_prefix == "braintrust-license-"
    )
    error_message = "The prefix grant must give Deployment and the Loop installer the license role on secrets under the prefix, in the project number form, without module-owned secrets."
  }
  assert {
    condition     = length(regexall("&&|\\|\\||!", google_project_iam_member.license_prefix[0].condition[0].expression)) <= 12
    error_message = "IAM rejects a license prefix condition with more than 12 logical operators."
  }
}

run "license_prefix_with_exact_secrets" {
  command = plan
  variables {
    license_secret_prefix = "braintrust-license-"
    license_secrets       = ["projects/other-project/secrets/shared-license", "projects/123456789012/secrets/brainstore-license-key"]
  }
  assert {
    condition = (
      toset(keys(google_project_iam_custom_role.license)) == toset(["customer-project", "other-project"]) &&
      length(google_secret_manager_secret_iam_member.license) == 2 &&
      length(google_secret_manager_secret_iam_member.loop_installer_license) == 2 &&
      length(google_project_iam_member.license_prefix) == 1 &&
      length(google_project_iam_member.loop_installer_license_prefix) == 1 &&
      output.bootstrap.license_secrets == tolist(["projects/123456789012/secrets/brainstore-license-key", "projects/other-project/secrets/shared-license"])
    )
    error_message = "The exact license list and the prefix grant must work together."
  }
}

run "reject_license_prefix_with_slash" {
  command = plan
  variables { license_secret_prefix = "projects/123456789012/secrets/license-" }
  expect_failures = [var.license_secret_prefix]
}

run "reject_license_prefix_too_long" {
  command = plan
  variables { license_secret_prefix = "a${join("", [for i in range(200) : "b"])}" }
  expect_failures = [var.license_secret_prefix]
}
