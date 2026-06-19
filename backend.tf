terraform {
  backend "s3" {
    bucket = "okta-siem-terraform-state-123456789012"
    key    = "okta-siem/stage2/terraform.tfstate"
    region = "us-east-1"
  }
}
