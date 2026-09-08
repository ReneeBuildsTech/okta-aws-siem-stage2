# ============================================================
# providers.tf
# Pin the AWS provider version and configure the default region.
# Remote state backend is configured in backend.tf (key/region/native
# S3 locking); the bucket name is sourced from SSM Parameter Store
# (/okta-siem/stage2/terraform-backend-bucket) at init time, not a file.
# ============================================================

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "okta-siem"
      Stage     = "2"
      ManagedBy = "terraform"
    }
  }
}
