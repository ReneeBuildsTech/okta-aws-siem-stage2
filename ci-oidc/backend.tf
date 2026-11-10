# ============================================================
# backend.tf
# No bucket, no key here by design — both are supplied at
# `terraform init` time via -backend-config, same convention as
# the main root's backend.tf. The bucket name is never written
# into this repo; read it from the SSM parameter named by
# var.backend_bucket_ssm_parameter_path before running init, the
# same way the CI workflows already do for the main root.
#
# Suggested init (run by hand, from this directory):
#   terraform init \
#     -backend-config="bucket=<value read from SSM, not pasted here>" \
#     -backend-config="key=ci-oidc/terraform.tfstate"
# ============================================================

terraform {
  backend "s3" {
    region       = "us-east-1"
    use_lockfile = true
  }
}
