output "braintrust_api_bucket_name" {
  value = module.braintrust-data-plane.braintrust_api_bucket_name
}

output "brainstore_bucket_name" {
  value = module.braintrust-data-plane.brainstore_bucket_name
}

output "access_log_bucket_name" {
  value = module.braintrust-data-plane.access_log_bucket_name
}

output "braintrust_service_account" {
  value = module.braintrust-data-plane.braintrust_service_account
}

output "braintrust_hmac_access_id" {
  value     = module.braintrust-data-plane.braintrust_hmac_access_id
  sensitive = true
}

output "braintrust_hmac_secret" {
  value     = module.braintrust-data-plane.braintrust_hmac_secret
  sensitive = true
}

output "brainstore_service_account" {
  value = module.braintrust-data-plane.brainstore_service_account
}

output "loop_runtime_service_account" {
  value = module.braintrust-data-plane.loop_runtime_service_account
}

output "loop_runtime_ca_key_id" {
  value = try(module.braintrust-data-plane.loop_runtime_ca_key_id, null)
}


output "gke_cluster_name" {
  value = module.braintrust-data-plane.gke_cluster_name
}

output "gke_cluster_mode" {
  value = module.braintrust-data-plane.gke_cluster_mode
}

output "postgres_instance_name" {
  value = module.braintrust-data-plane.postgres_instance_name
}

output "postgres_instance_ip" {
  value = module.braintrust-data-plane.postgres_instance_ip
}

output "postgres_username" {
  value = module.braintrust-data-plane.postgres_username
}

output "postgres_password" {
  value     = module.braintrust-data-plane.postgres_password
  sensitive = true
}

output "pg_url" {
  value     = "postgres://${module.braintrust-data-plane.postgres_username}:${module.braintrust-data-plane.postgres_password}@${module.braintrust-data-plane.postgres_instance_ip}:5432/postgres?sslmode=require"
  sensitive = true
}

output "redis_instance_port" {
  value = module.braintrust-data-plane.redis_instance_port
}

output "redis_instance_host" {
  value = module.braintrust-data-plane.redis_instance_host
}

output "redis_url" {
  value     = "redis://:${module.braintrust-data-plane.redis_auth_string}@${module.braintrust-data-plane.redis_instance_host}:${module.braintrust-data-plane.redis_instance_port}"
  sensitive = true
}

output "loop_runtime" {
  value = module.braintrust-data-plane.loop_runtime
}

output "loop_runtime_helm_values_yaml" {
  value = module.braintrust-data-plane.loop_runtime_helm_values_yaml
}
