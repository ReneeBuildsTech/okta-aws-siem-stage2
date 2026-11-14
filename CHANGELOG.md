# Changelog

All notable changes to this project will be documented in this file.
This project follows [Semantic Versioning](https://semver.org/).

> **Stage 1 changelog:** [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem/blob/main/CHANGELOG.md)

---

## [Unreleased]

### Changed
- Removed the daily schedule from the drift detection workflow (`drift-detection.yml`); drift detection is manual dispatch only

---

## [2.0.0] - 2026-06-16

### Added
- EventBridge rule (`okta-failed-logins`) routing Okta `user.session.start` FAILURE events to Lambda
- Lambda function (`okta-siem-responder`) — Python 3.12, Bedrock + SNS integration
- Amazon Bedrock integration — Claude Sonnet 4.6 via `us.anthropic.claude-sonnet-4-6` cross-region inference profile
- AI-enriched SNS alerts — Severity, Summary, and Recommended Action generated per event
- AWS CloudTrail multi-region org trail with `ApiCallRateInsight` anomaly detection
- S3 bucket policy consolidating Firehose and CloudTrail write permissions
- S3 lifecycle configuration — Glacier IR transition at 90 days, expiry at 2,555 days
- IAM role `okta-siem-responder-role` scoped to Bedrock, SNS, and CloudWatch Logs
- QuickSight account (`okta-siem`) with Athena dataset connected to `okta_siem_db`
- SOC dashboard visualizing `eventtype`, `actor`, `outcome`, and `published` fields
- GitHub Actions CI/CD workflow (`deploy.yml`) — push-triggered Terraform init/plan/apply
- GitHub Actions PR validation workflow (`pr-validation.yml`) — fmt, validate, plan on PRs
- GitHub Actions drift detection workflow (`drift-detection.yml`) — scheduled daily plan
- EC2 self-hosted runner registered as `systemd` service (`actions.runner.*.service`)
- `.gitignore` covering `.terraform/`, `*.tfstate`, `terraform.tfvars`, Lambda zip artifacts
- `terraform.tfvars.example` safe variable template
- `SECURITY.md` responsible disclosure policy
- `LICENSE.md` MIT license

### Changed
- Bedrock model updated from `anthropic.claude-3-sonnet-20240229-v1:0` (EOL July 2026) to `us.anthropic.claude-sonnet-4-6`
- Lambda IAM `BedrockInvoke` resource broadened to `*` to support cross-region inference profile routing
- EC2 security group SSH ingress locked from `0.0.0.0/0` to operator CIDR (`/32`)
- EC2 root volume `delete_on_termination` corrected to `true`
- SNS subscription endpoint corrected to the operator's alert email (camelCase required by email routing)
- QuickSight S3 policy updated to include `s3:PutObject` on Athena results bucket

### Fixed
- Glue catalog `columns {}` single-line HCL syntax rejected by AWS provider — reformatted to multi-line blocks
- Lambda environment variable `AWS_REGION` rejected as reserved key — renamed to `SIEM_AWS_REGION`
- Duplicate `bedrock_model_id` variable declaration in `variables.tf`
- Missing `bedrock_model_id` variable causing Terraform init failure in CI pipeline
- Lambda zip not committed to repo — caused CI `filebase64sha256` function failure
- GitHub Actions PAT missing `workflow` scope — blocking `.github/workflows/` push
- EC2 SSH access lost due to key pair mismatch — recovered via EBS volume swap and `authorized_keys` replacement
- VS Code Remote SSH EPERM error — resolved by stripping Windows CRLF line endings from private key file

### Security
- EC2 serial console enabled temporarily for recovery then disabled (`SerialConsoleAccessEnabled: false`)
- Rescue EC2 instance terminated post-recovery
- Lowercase-variant SNS subscription left to auto-expire (3-day AWS TTL)
- `terraform.tfvars` gitignored — all sensitive vars stored in GitHub Actions secrets
- Bedrock EOL model (`claude-3-sonnet-20240229-v1:0`) decommissioned — replaced with active inference profile

---

## [1.0.0] - 2026-06-13

> Full Stage 1 changelog: [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem/blob/main/CHANGELOG.md)

### Summary
- Okta System Log API poller (`okta_poller.py`) with DynamoDB cursor state
- Terraform IaC — EC2, IAM, S3, DynamoDB, CloudWatch, Firehose, Glue, Athena, SNS
- Kinesis Firehose → S3 data lake with Hive-style partition projection
- CloudWatch heartbeat alarm with 15-minute silence threshold
- Secrets Manager + SSM Parameter Store integration
- Ansible idempotent provisioning role
- S3 remote Terraform backend with DynamoDB state locking
