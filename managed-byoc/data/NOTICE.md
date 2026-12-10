# Upstream source

`quota-defaults.json` started as a copy of `managed-byoc/quota-config.json` from `braintrustdata/terraform-google-braintrust-data-plane`.
It now requests the same targets for the C4A and C4 machine families.
`source.json` records the exact upstream commit, source paths, and file digests of the copied files.
`services.json` contains the reviewed API catalog for this module.
Terraform consumes the quota defaults directly. The module includes no quota shell helper.
The accompanying `LICENSE` contains the upstream Apache License 2.0 terms.

## Storage location catalog

`storage-locations.json` records the location and placement rules from the [Cloud Storage location catalog](https://docs.cloud.google.com/storage/docs/locations).
The review date is November 13, 2026.
The [Cloud KMS location catalog](https://docs.cloud.google.com/kms/docs/locations) supplies the `eu` to `europe` mapping.
This catalog is separate from the quota defaults.
