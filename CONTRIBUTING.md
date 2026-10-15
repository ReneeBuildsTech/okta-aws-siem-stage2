# Contributing — Okta AWS SIEM: Threat Detection & Automated Response (Stage 2)

This is a portfolio project maintained by a single operator. External contributions are welcome but scope is intentionally narrow.

---

## What's in scope

- Bug fixes in `lambda/siem-responder/lambda_function.py`
- Terraform corrections in `main.tf`, `variables.tf`, `outputs.tf`, `providers.tf`
- GitHub Actions workflow improvements (`.github/workflows/`)
- Documentation corrections

## What's out of scope

- Changes to AWS account identifiers, ARNs, or region configuration
- Dependency upgrades without accompanying test evidence
- New AWS service integrations not aligned with the existing EventBridge → Lambda → Bedrock pipeline
- Changes to the Bedrock inference profile or model ID without documented cost/latency impact
- Modifications to the SNS alert enrichment prompt structure without documented security review

---

## Process

1. Open an issue describing the change before submitting a PR
2. Fork the repo and create a branch from `main`
3. Keep changes minimal and focused — one concern per PR
4. Do not commit `terraform.tfvars`, `*.tfstate`, or any Lambda `.zip` build artifact outside the tracked deployment package
5. Open a pull request against `main` with a clear description of what changed and why

---

## Local Setup

```bash
git clone https://github.com/ReneeBuildsTech/okta-aws-siem-stage2.git
cd okta-aws-siem-stage2
cp terraform.tfvars.example terraform.tfvars
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
```

> This Local Setup is for `fmt`/`validate` only. `terraform init` against the real S3 backend requires reading a bucket name from SSM Parameter Store (see README's Deployment section) and AWS credentials external contributors won't have — use `-backend=false` to validate syntax without that.

---

## Code Style

- Python: follow PEP 8; 4-space indentation; descriptive variable names
- No `print` statements in Lambda handlers — use the `logging` module for CloudWatch visibility
- Terraform: run `terraform fmt` and `terraform validate` before committing; multi-line `columns {}` blocks required for Glue resources
- Any change to the Bedrock prompt template must preserve the structured `Severity` / `Summary` / `Recommended Action` output format the SNS alert parser depends on

---

## Author

[ReneeBuilds.com](https://reneebuilds.com) — [GitHub: ReneeBuildsTech](https://github.com/ReneeBuildsTech)
