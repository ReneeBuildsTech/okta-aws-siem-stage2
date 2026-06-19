# Okta AWS SIEM — Stage 2: Threat Detection & Automation

> **This repository is Stage 2 of a multi-stage SIEM pipeline.**
> Stage 1 (ingestion foundation) lives at [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem).
> Stage 2 extends that foundation with real-time threat detection, AI-enriched alerting, compliance audit trails, and a fully automated CI/CD deployment pipeline.

---

## Portfolio Summary

This stage transforms a passive log ingestion pipeline into an active threat detection and automated response system. New capabilities introduced:

- **Real-time event routing** via Amazon EventBridge
- **AI-enriched SOC alerts** via AWS Lambda + Amazon Bedrock (Claude Sonnet 4.6)
- **Org-level audit trail** via AWS CloudTrail with Insights anomaly detection
- **Long-term log archival** via S3 Glacier IR lifecycle (90-day transition, 7-year retention)
- **SOC dashboard** via Amazon QuickSight connected to Athena
- **Full GitOps CI/CD pipeline** via GitHub Actions + EC2 self-hosted runner

---

## Operational Architecture

```
[Okta API Plane] ──(HTTPS Poll / 5min systemd Timer)──> [EC2 Agent: okta_poller.py]
                                                                    │
                                                         (PutRecordBatch)
                                                                    ▼
[S3 Data Lake] <──(Hive Partitions)── [Kinesis Firehose] <── [DynamoDB Cursor State]
       │
       ├──> [Glue Data Catalog] ──> [Athena Workgroup] ──> [QuickSight SOC Dashboard]
       │
       └──> [CloudTrail Org Trail] ──(Insights)──> [S3: source=cloudtrail/]
                                                                    │
[EventBridge Rule] ──(Okta Failed Login)──> [Lambda: okta-siem-responder]
                                                                    │
                                                         (InvokeModel)
                                                                    ▼
                                                     [Amazon Bedrock: Claude Sonnet 4.6]
                                                                    │
                                                            (AI Threat Analysis)
                                                                    ▼
                                                         [SNS: okta-siem-alerts]
                                                                    │
                                                                    ▼
                                                       [SOC Email: [operator-email]]
```

---

## Stage 2 Components

- **EventBridge Rule** — Routes Okta `user.session.start` FAILURE events to Lambda in real time.
- **Lambda Responder** — Python 3.12 function invoking Amazon Bedrock to generate AI threat assessments (Severity, Summary, Recommended Action) and publishing results to SNS.
- **Amazon Bedrock** — Claude Sonnet 4.6 via cross-region inference profile (`us.anthropic.claude-sonnet-4-6`) for SOC-grade event triage.
- **AWS CloudTrail** — Multi-region trail with `ApiCallRateInsight` anomaly detection writing to the existing S3 data lake under `source=cloudtrail/`.
- **S3 Lifecycle Policy** — Automated Glacier IR transition at 90 days; hard expiry at 2,555 days (7 years) for compliance retention.
- **S3 Bucket Policy** — Consolidated policy permitting Firehose delivery and CloudTrail writes to the shared data lake bucket.
- **QuickSight Dashboard** — Athena-connected SOC dashboard (`okta-siem-athena` dataset) visualizing event types, actors, and outcomes.
- **GitHub Actions CI/CD** — Push-triggered pipeline running `terraform init → plan → apply` on the EC2 self-hosted runner (`okta-siem` label).
- **EC2 Self-Hosted Runner** — GitHub Actions runner registered as a `systemd` service on the existing poller EC2 instance.
- **PR Validation Workflow** — Format check, validate, and plan on every pull request targeting `main`.
- **Drift Detection Workflow** — Scheduled daily `terraform plan` to surface out-of-band infrastructure changes.

---

## Technology Stack

| Layer | Technology |
|---|---|
| Language | Python 3.12 |
| IaC | Terraform >= 1.7.0, AWS Provider ~> 5.0 |
| Compute | AWS EC2 (AL2023), systemd, GitHub Actions self-hosted runner |
| AI / ML | Amazon Bedrock — Claude Sonnet 4.6 (`us.anthropic.claude-sonnet-4-6`) |
| Event Routing | Amazon EventBridge |
| Serverless Compute | AWS Lambda (Python 3.12) |
| Audit Trail | AWS CloudTrail (multi-region, Insights enabled) |
| Analytics | Amazon Athena, AWS Glue, Amazon QuickSight |
| Alerting | Amazon SNS (email subscription) |
| Archival | Amazon S3 Glacier IR (90-day lifecycle) |
| CI/CD | GitHub Actions, EC2 self-hosted runner |
| Secrets | AWS Secrets Manager, SSM Parameter Store |
| Source Control | Git, GitHub |

---

## Compliance & Security Controls — Stage 2 Additions

| Control | Implementation |
|---|---|
| Anomaly Detection | CloudTrail Insights monitors `ApiCallRateInsight` deviations across all regions |
| AI-Assisted Triage | Bedrock enriches every alert with severity classification and recommended action |
| Audit Trail Integrity | CloudTrail log file validation enabled; immutable S3 delivery with versioning |
| Long-Term Retention | 7-year S3 lifecycle enforces PCI DSS Requirement 10.7 and NIST AU-11 |
| GitOps Enforcement | All infrastructure changes flow through PR validation before reaching `main` |
| Drift Detection | Scheduled Terraform plan surfaces unauthorized manual changes daily |
| Least Privilege (Lambda) | `okta-siem-responder-role` scoped to Bedrock, SNS, and CloudWatch Logs only |
| IMDSv2 Enforced | Runner EC2 instance retains `http_tokens = required` from Stage 1 |

---

## Regulatory Framework Alignment

| Framework | Control | Stage 2 Mapping |
|---|---|---|
| **NIST SP 800-53 r5** | AU-6 (Audit Review) | QuickSight dashboard enables continuous SOC visibility into Okta event streams |
| | AU-12 (Audit Generation) | CloudTrail captures all API-plane actions across all regions with integrity validation |
| | SI-4 (System Monitoring) | EventBridge + Lambda provides automated real-time anomaly response |
| **PCI DSS v4.0** | Req 10.4.1 | Daily drift detection workflow validates infrastructure hasn't been tampered with |
| | Req 10.7.1 | S3 lifecycle enforces 7-year audit log retention with Glacier IR cost optimization |
| **SOC 2 (TSC)** | CC7.2 (Anomaly Detection) | Bedrock-enriched alerts provide AI-classified severity on every detected failure event |
| | CC8.1 (Change Management) | PR validation workflow enforces peer review before any infrastructure change applies |

---

## Prerequisites

- Stage 1 deployed and operational — [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem)
- Terraform >= 1.7.0
- AWS CLI configured with scoped IAM credentials
- Amazon Bedrock model access enabled for `us.anthropic.claude-sonnet-4-6`
- GitHub repository with Actions enabled
- EC2 instance running with self-hosted runner registered

---

## Deployment

```bash
# 1. Clone the repo
git clone https://github.com/ReneeBuildsTech/project-3-okta-siem-stage2.git
cd project-3-okta-siem-stage2

# 2. Copy and populate the vars file
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your values

# 3. Initialize and apply
terraform init
terraform plan
terraform apply
```

> **Note:** All sensitive values (`OKTA_API_TOKEN`, AWS credentials) must be stored in GitHub Actions secrets and AWS Secrets Manager. Never commit `terraform.tfvars` — it is gitignored.

---

## Repository Structure

```
project-3-okta-siem-stage2/
├── main.tf                          # All Stage 2 AWS resource definitions
├── variables.tf                     # Input variable declarations
├── outputs.tf                       # Stack output values
├── backend.tf                       # S3 remote state configuration
├── providers.tf                     # AWS provider version constraints
├── terraform.tfvars.example         # Safe variable template (no secrets)
├── lambda/
│   └── siem-responder/
│       ├── lambda_function.py       # Bedrock + SNS responder
│       └── siem-responder.zip       # Deployment package
└── .github/
    └── workflows/
        ├── deploy.yml               # Push-triggered Terraform apply
        ├── pr-validation.yml        # PR-gated format + validate + plan
        └── drift-detection.yml      # Scheduled daily drift check
```

---

## Related

- **Stage 1 — Ingestion Foundation:** [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem)
- **Author:** [ReneeBuildsTech.com](https://reneebuilds.com)
- **License:** [MIT](LICENSE.md)
