terraform {
  backend "s3" {
    key          = "okta-siem/stage2/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}
