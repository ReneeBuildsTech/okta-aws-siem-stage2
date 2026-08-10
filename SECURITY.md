# Security Policy

## Supported Versions

| Version | Supported |
|---|---|
| 2.x (Stage 2) | ✅ Active |
| 1.x (Stage 1) | ✅ Active — [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem) |

---

## Reporting a Vulnerability

If you discover a security vulnerability in this project, please follow responsible disclosure practices:

1. **Do not open a public GitHub issue** for security vulnerabilities
2. Email the maintainer directly at the address listed on [ReneeBuildsTech.com](https://reneebuilds.com)
3. Include the following in your report:
   - Description of the vulnerability
   - Steps to reproduce
   - Potential impact assessment
   - Suggested remediation (if known)

You will receive a response within **72 hours**. If the vulnerability is confirmed, a fix will be prioritized and a patched release issued. You will be credited in the CHANGELOG unless you request otherwise.

---

## Security Controls in This Project

| Control | Implementation |
|---|---|
| No secrets in source control | `terraform.tfvars` gitignored; all credentials in GitHub Actions secrets and AWS Secrets Manager |
| IAM least privilege | Roles scoped to a minimal set of actions; most statements target specific resource ARNs, though two `siem_responder` statements currently use a wildcard `Resource` — see Known Limitations |
| IMDSv2 enforced | EC2 instance profile requires `http_tokens = required` |
| Encryption at rest | AES256 on S3, EBS, and Terraform remote state |
| Encryption in transit | TLS enforced on all Okta API and AWS SDK calls |
| Audit trail | CloudTrail multi-region trail with log file validation enabled |
| Access logging | CloudWatch Logs with 30-day retention; permanent cold storage in S3 |
| Drift detection | Daily scheduled Terraform plan surfaces unauthorized infrastructure changes |

---

## Known Limitations

- The Okta API token is injected via systemd `Environment=` directive on EC2 — stored in the service unit file. Rotation requires re-running the Ansible provisioning role or manually updating the unit file and reloading systemd.
- QuickSight dashboard uses a shared service account (`DENYLIST_ENTRY_27`) — not per-user federated access. Acceptable for a single-operator portfolio project; production deployments should use IAM Identity Center federation.
- `okta-siem-responder-role`'s `CloudWatchLogs` statement uses `Resource = "arn:aws:logs:*:*:*"` — this is not AWS-required; the poller role (`main.tf`) shows the properly-scoped pattern (a specific log-group ARN) that this statement should follow. Not yet fixed, since doing so requires a `terraform apply` against the live account. The `BedrockInvoke` statement's wildcard resource is closer to unavoidable given how `bedrock:InvokeModel` resource-level permissions work, but could still be tightened to a specific foundation-model ARN pattern.
