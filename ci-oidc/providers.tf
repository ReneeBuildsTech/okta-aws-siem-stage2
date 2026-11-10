# ============================================================
# providers.tf
# Separate Terraform root for Stage 2's GitHub OIDC provider and
# CI roles. Applied by hand, never by CI — see README.md.
# Pinned to the same AWS provider version as the main root's
# .terraform.lock.hcl (5.100.0), so both roots resolve identical
# provider behavior.
# ============================================================

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.100.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "okta-siem-stage2-ci"
      ManagedBy = "terraform"
    }
  }
}
