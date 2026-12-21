moved {
  from = module.gke-cluster[0].google_kms_crypto_key_iam_member.gke_cluster_cmek
  to   = module.kms.google_kms_crypto_key_iam_member.gke_cluster_cmek[0]
}

moved {
  from = module.gke-cluster[0].google_kms_crypto_key_iam_member.gke_compute_cmek
  to   = module.kms.google_kms_crypto_key_iam_member.gke_compute_cmek[0]
}

moved {
  from = module.kms.random_id.key_ring_suffix
  to   = module.kms[0].random_id.key_ring_suffix
}

moved {
  from = module.kms.google_kms_key_ring.kms
  to   = module.kms[0].google_kms_key_ring.kms
}

moved {
  from = module.kms.google_kms_crypto_key.kms
  to   = module.kms[0].google_kms_crypto_key.kms
}

moved {
  from = module.kms.google_kms_crypto_key_iam_member.gke_cluster_cmek[0]
  to   = module.kms[0].google_kms_crypto_key_iam_member.gke_cluster_cmek[0]
}

moved {
  from = module.kms.google_kms_crypto_key_iam_member.gke_compute_cmek[0]
  to   = module.kms[0].google_kms_crypto_key_iam_member.gke_compute_cmek[0]
}

moved {
  from = terraform_data.drain_loop_workers[0]
  to   = module.gke_loop_bootstrap[0].terraform_data.drain_loop_workers[0]
}

moved {
  from = module.gke_loop_bootstrap[0].google_project_iam_member.worker_node_reader[0]
  to   = module.gke-iam.google_project_iam_member.worker_node_reader[0]
}
