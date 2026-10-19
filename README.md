# P3 — Okta AWS SIEM: Threat Detection & Automated Response

> **Status:** Data was still being delivered to Firehose as of 2026-10-16 — roughly 19,000 records over the trailing 30 days, with the newest object dated 2026-10-16 — via a poller running on the EC2 instance whose code is not in this repo or in any Terraform state. That poller's timer was paused on 2026-10-16 as a precaution. See Known Limitations for what's actually running versus what this repo's Terraform declares.

> **Portfolio context:** This project is part of the [ReneeBuilds Identity & Compliance Platform](https://reneebuilds.com).
> Previous: [P2 — PAM Simulation](https://github.com/ReneeBuildsTech/pam-sim) · Next: [P4 — IAM Auditor AI](https://github.com/ReneeBuildsTech/iam-auditor-ai)
> Stage 1 (ingestion foundation) lives at [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem) — the earlier version of this design. Stage 2's Terraform manages the AWS infrastructure for the ingestion pipeline (Kinesis Firehose, the Glue catalog, the S3 data lake bucket, the DynamoDB cursor table, the heartbeat alarm, SNS, and the EC2 instance and its role), and adds active threat detection and automated response on top, including the shared data lake consumed by P4 and both GRC projects. Stage 1's state is no longer applied. The poller process actually running on the EC2 instance was deployed by hand and is not in this repo or in any Terraform state (see Known Limitations); Stage 1's own poller, by contrast, writes only to a local log file.

---

## Portfolio Summary

Logging Okta authentication failures and CloudTrail activity is a compliance checkbox if nobody looks at the logs until after an incident. I built Stage 2 to make that review active instead of passive. The design routes Okta authentication failure events through Amazon EventBridge to a Lambda responder, which invokes Amazon Bedrock for AI threat triage and publishes enriched alerts to SNS. That path has only run against synthetic test events, and the rule can't receive Okta events as configured (see Known Limitations). Separately, a poller on the EC2 instance wrote Okta events to a shared S3 data lake (see Known Limitations), which fed Athena cross-project correlation; I built a QuickSight SOC dashboard on top of it that is now decommissioned. AWS CloudTrail with Insights anomaly detection ran in parallel, capturing API-plane activity across all regions. A GitHub Actions pipeline on a self-hosted runner runs format, validate, and plan checks on pull requests and a daily drift check.

**Key capabilities:**
- **Event routing** — the EventBridge rule was designed to trigger on Okta `user.session.start` FAILURE events; it can't receive them as configured (see Known Limitations)
- **AI-enriched SOC alerts** — the Lambda was built to invoke Bedrock (Claude Sonnet 4.6) to generate Severity, Summary, and Recommended Action per event, and has only run against synthetic test events
- **Org-level audit trail** — CloudTrail multi-region trail with `ApiCallRateInsight` anomaly detection
- **Long-term log archival** — an S3 lifecycle rule sets a 2,555-day (7-year) expiry, exceeding the 12-month minimum in PCI DSS Req 10.5.1 (I chose 7 years). The 90-day Glacier IR transition is inactive: S3's default behavior since September 2024 skips objects under 128 KB, and these objects are small (about 1.2 KB each in a sampled day-partition older than 90 days) and well under 128 KB.
- **SOC dashboard** — I connected QuickSight to Athena to visualize event types, actors, and outcomes across Okta and CloudTrail streams. I decided not to resubscribe: the fee wasn't justified for this project. As of 2026-10-16, the subscription is unsubscribed and the dashboard isn't reachable.
- **GitOps-style CI/CD** — GitHub Actions runs a push-triggered Terraform plan, a manually confirmed apply, validation checks on same-repo pull requests, and a daily drift check

---

## Threat Model

**Adversary:** An external attacker conducting credential stuffing or password spray against Okta-federated CDE accounts, or an insider making unauthorized API calls that deviate from established usage baselines.

**Attack vectors addressed:**
- Repeated Okta authentication failures indicating credential attack against CDE-scoped identities
- API call rate anomalies in CloudTrail indicating reconnaissance, data exfiltration, or automated exploitation

**Detection boundary:** P3 was designed to detect and enrich authentication failure events and API anomalies in near real-time, and publish AI-classified alerts to SNS. It does not block authentication attempts or terminate sessions. Response actions are recommended by Bedrock and executed by a human operator.

**Out of scope:** IAM policy risk scoring (P4), configuration drift detection (GRC P2), and identity certification (GRC P1). Cross-domain correlation through the shared Athena layer is possible for the projects that export into it (P4 and MIG); GRC P2 has no verified join today (see the note below the architecture diagram).

---

## Simulated Environment Scope

> **CDE Boundary Definition** *(PCI DSS Req 12.5.2)*

| Scope Element | Simulated Value | Production Equivalent |
|---|---|---|
| Identity provider | Okta developer tenant | Okta production org scoped to CDE workforce identities |
| Event source | Okta System Log API — `user.session.start` failures | Full Okta event stream including MFA, admin, and lifecycle events |
| API audit scope | CloudTrail multi-region trail — all API actions | CloudTrail Organization trail scoped to CDE-account SCP boundary |
| Network boundary | EC2 poller (AL2023) + Lambda in us-east-1 | VPC-isolated Lambda with PrivateLink to Okta and CloudTrail endpoints |
| IAM boundary | `okta-siem-responder-role` — Bedrock + SNS + CloudWatch Logs | Production least-privilege role with permission boundary |
| Data lake | Shared `org-siem-logs` S3 bucket — Hive-partitioned | Dedicated SIEM bucket with S3 Object Lock + cross-region replication |

**Mock data:** Stage 1 Okta poller ran against a live Okta developer tenant. For local testing without live Okta events, synthesize test payloads matching the `user.session.start` EventBridge schema and invoke Lambda directly via AWS CLI.

```bash
# Invoke Lambda with synthetic Okta failure event for local testing
aws lambda invoke \
  --function-name okta-siem-responder \
  --payload file://tests/fixtures/okta_failure_event.json \
  --cli-binary-format raw-in-base64-out \
  response.json && cat response.json
```

---

## Operational Architecture

```
[Okta API Plane] ──(HTTPS Poll / 60s systemd service)──► [EC2 Agent: okta_poller.py]
                                                                    │
                                                         (PutRecordBatch)
                                                                    ▼
[S3 Data Lake] ◄──(Hive Partitions)── [Kinesis Firehose] ◄── [DynamoDB Cursor State]
       │
       ├──► [Glue Data Catalog] ──► [Athena Workgroup] ──► [QuickSight SOC Dashboard (decommissioned)]
       │
       └──► [CloudTrail Org Trail] ──(Insights)──► [S3: source=cloudtrail/]
                                                                    │
[EventBridge Rule]* ─(Okta Failed Login)──► [Lambda: okta-siem-responder]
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
                                                     [SOC Operator Email Alert]

* Not connected as configured; see Known Limitations.

Cross-project consumers of shared data lake:
  P4 IAM Auditor ──► iam_audit_logs (Glue)
  MIG (Multicloud Identity Governance) ──► mcig_governance_findings (Glue)
```

> GRC P2 (Compliance Monitor) is on the same shared AWS account but has no verified Athena join against `okta_siem_logs` today. Its own compliance data lives in a local SQLite table (`compliance_findings`), which is not a Glue table.

Compliance controls: PCI DSS v4.0 Req 10.3.4 · Req 10.5.1 · NIST AU-6 · AU-12 · SI-4

---

## Stage 2 Components

- **EventBridge Rule** — routes Okta `user.session.start` FAILURE events to Lambda; pattern-matched on `source: aws.partner/okta.com` and failure outcome. Enabled, but can't receive Okta events as configured (see Known Limitations).
- **Lambda Responder** (`lambda/siem-responder/lambda_function.py`) — Python 3.12 function; invokes Bedrock to generate AI threat assessments (Severity, Summary, Recommended Action); publishes enriched alert to SNS; logs execution to CloudWatch. 10 lifetime invocations and 0 in the last 30 days as of 2026-10-16, consistent with the manual test invokes under Deployment (see Known Limitations).
- **Amazon Bedrock** — Claude Sonnet 4.6 via cross-region inference profile (`us.anthropic.claude-sonnet-4-6`); SOC-grade event triage with structured JSON output.
- **AWS CloudTrail** — multi-region trail with `ApiCallRateInsight` anomaly detection; writes to shared S3 data lake under `source=cloudtrail/`.
- **S3 Lifecycle Policy** — hard expiry at 2,555 days (7 years), exceeding the 12-month minimum in PCI DSS Req 10.5.1 and supporting NIST AU-11. The 90-day Glacier IR transition is declared but inactive (see Known Limitations).
- **S3 Bucket Policy** — consolidated policy permitting Firehose delivery and CloudTrail writes to shared data lake bucket.
- **QuickSight Dashboard** — Athena-connected SOC dashboard (`okta-siem-athena` dataset). Decommissioned as of 2026-10-16; the subscription is unsubscribed and the dashboard isn't reachable (see Known Limitations).
- **GitHub Actions CI/CD** — push-triggered `terraform init → plan` on EC2 self-hosted runner (`okta-siem` label); `apply` requires a manual `workflow_dispatch` run with `confirm_apply` typed `apply`. Docs-only pushes (`.md`, `docs/**`, `LICENSE`) are ignored; PR validation runs only for pull requests from this repo, not forks.
- **EC2 Self-Hosted Runner** — GitHub Actions runner registered as `systemd` service on existing poller EC2 instance.
- **PR Validation Workflow** — format check, validate, and plan on every pull request targeting `main`.
- **Drift Detection Workflow** — scheduled daily `terraform plan` surfaces out-of-band infrastructure changes.

---

## Technology Stack

| Layer | Technology | Justification |
|---|---|---|
| Language | Python 3.12 | Lambda runtime alignment; type hint support for structured event parsing |
| IaC | Terraform >= 1.10.0 | Declarative infrastructure; S3 remote state with native locking (`use_lockfile`) prevents concurrent-apply corruption; state-tracked for drift detection via scheduled plan |
| Compute | AWS EC2 (AL2023) + systemd | Persistent poller process; systemd service provides 60s poll cadence without cron gaps |
| AI / ML | Amazon Bedrock — Claude Sonnet 4.6 | Structured SOC triage with Severity/Summary/Action output; cross-region inference for resilience |
| Event routing | Amazon EventBridge | Native AWS event bus, designed for low-latency routing from Okta failure signal to Lambda responder; not yet exercised on live events (see Known Limitations) |
| Serverless compute | AWS Lambda (Python 3.12) | Stateless responder; scales to event volume without EC2 management overhead |
| Audit trail | AWS CloudTrail (multi-region, Insights) | API-plane coverage across all regions; Insights provides statistical anomaly baseline |
| Analytics | Amazon Athena + AWS Glue | Federated SQL across all platform log sources; shared catalog reused by P4 |
| Alerting | Amazon SNS | Shared topic reused across P4, GRC P1, GRC P2, with a single operator subscription |
| Archival | S3 lifecycle rule (2,555-day expiry) | 7-year compliance window is declared; the 90-day Glacier IR transition is inactive (see Known Limitations) |
| CI/CD | GitHub Actions + EC2 self-hosted runner | Push-triggered plan, manually confirmed apply via `workflow_dispatch`, PR validation (same-repo only), and daily drift checks; review is the intended workflow, not an enforced one (see Known Limitations) |
| Secrets | AWS Secrets Manager + SSM Parameter Store | Runtime secret injection; no credentials in Lambda environment variables or source control |

> **Enterprise equivalent:** This pipeline replicates the detection and enrichment layer of a commercial SIEM (Splunk ES, Microsoft Sentinel): event ingestion, AI-assisted triage, and SOC alerting, built on native AWS services with Bedrock replacing static correlation rules.

---

## Compliance & Security Controls

| Control | Implementation | File | Framework |
|---|---|---|---|
| Anomaly detection | CloudTrail Insights monitors `ApiCallRateInsight` deviations across all regions | `main.tf` | NIST SP 800-53 SI-4 |
| AI-assisted triage | Bedrock is designed to enrich each alert; exercised only on synthetic events | `lambda_function.py` | NIST CSF DE.AE-2 |
| Audit trail integrity | CloudTrail log file validation enabled (digest files can be verified on demand; nothing alerts automatically); S3 versioning retains prior object versions | `main.tf` | PCI DSS Req 10.3.4 (log file validation, partial) |
| Long-term retention | 2,555-day S3 expiry exceeds the 12-month minimum in PCI DSS Req 10.5.1 and supports NIST AU-11; the 90-day Glacier IR transition is declared but inactive (see Known Limitations) | `main.tf` | PCI DSS Req 10.5.1 |
| GitOps workflow | Pull requests run format, validate, and plan checks before merging to `main`; review is the intended workflow, not an enforced one | `.github/workflows/` | — |
| Drift detection | Scheduled daily Terraform plan surfaces unauthorized manual changes | `drift-detection.yml` | — |
| Least privilege (Lambda) | `okta-siem-responder-role` scoped to Bedrock, SNS, and CloudWatch Logs only | `main.tf` | NIST SP 800-53 AC-6 |
| IMDSv2 enforced | Runner EC2 instance retains `http_tokens = required` from Stage 1 | `main.tf` | NIST SP 800-53 SC-18 |
| No secrets in source control | AWS credentials in GitHub Actions secrets; the Okta API token is provisioned on the poller instance and is not handled by this repo's Lambda | `.gitignore` | General hygiene |

---

## Regulatory Framework Alignment

| Framework | Control ID | Control Name | Implementation |
|---|---|---|---|
| **PCI DSS v4.0** | Req 10.3.4 (partial) | Audit log protection | CloudTrail log file validation enabled (digest files can be verified on demand; nothing alerts automatically); S3 versioning retains prior versions of overwritten objects |
| | Req 10.5.1 | Log retention | S3 lifecycle rule sets a 2,555-day (7-year) expiry; the Glacier IR transition is declared but inactive (see Known Limitations) |
| **NIST SP 800-53 r5** | AU-6 | Audit Review | Review is via direct Athena queries; MIG's Grafana dashboard queries the same table, not yet repointed to the new `okta_siem_logs_dedup` view (separate repo, separate phase) |
| | AU-12 | Audit Generation | CloudTrail captures all API-plane actions across all regions with integrity validation |
| | AU-11 | Audit Record Retention | S3 lifecycle policy sets a 7-year expiry; Glacier IR tiering is declared but inactive (see Known Limitations) |
| | SI-4 | System Monitoring | EventBridge + Lambda is designed for automated real-time anomaly response; the path hasn't processed a live event yet (see Known Limitations) |
| | AC-6 | Least Privilege | `okta-siem-responder-role` scoped to Bedrock, SNS, and CloudWatch Logs actions; resources are wildcarded (see Known Limitations) |
| **SOC 2 (TSC)** | CC7.2 | Anomaly Detection | Bedrock is designed to classify severity on every detected failure event; the path hasn't processed a live event yet (see Known Limitations) |
| | CC8.1 | Change Management | PR validation workflow runs checks on every same-repo pull request; peer review is the intended workflow, not an enforced one |

> **QSA Evidence Pointer:** Primary audit artifacts for this project:
> - S3 `source=cloudtrail/` prefix — API-plane audit trail with log file validation hashes
> - S3 `source=okta/` prefix — Hive-partitioned Okta event stream; the DynamoDB cursor tracks poll state but doesn't prove gapless or non-duplicated delivery (see Known Limitations — sampled days show 98-99% duplicate rows)
> - CloudWatch Logs → `okta-siem-responder` log group — Lambda execution record per invocation (10 lifetime, 0 in the last 30 days, as of 2026-10-16; see Known Limitations)
> - Terraform state — infrastructure-as-code proof that all resources match declared configuration
> - GitHub Actions run history — validation and drift-check results for infrastructure changes

---

## Stage 1 → Stage 2 Architectural Hardening

| Vector | Stage 1 (Passive) | Stage 2 (Active) |
|---|---|---|
| Detection posture | Passive ingestion only | EventBridge → Lambda response, designed for real time; not yet exercised on live events (see Known Limitations) |
| Alert enrichment | Raw log storage | Designed to produce AI-classified Severity + Recommended Action per event |
| API audit coverage | Okta events only | CloudTrail multi-region + Okta unified in shared data lake |
| Infrastructure management | Manual AWS console | GitOps CI/CD: pull requests run validation checks, and a daily drift check runs |
| Log retention | No lifecycle policy | 2,555-day S3 expiry declared, exceeding the 12-month minimum in PCI DSS Req 10.5.1; Glacier IR transition declared but inactive (see Known Limitations) |
| Anomaly detection | None | CloudTrail Insights `ApiCallRateInsight` baseline |

---

## Known Limitations & Production Delta

I'd rather be specific about what's advisory, untested, or still manual than let the architecture descriptions above imply more polish than the repo has.

| Limitation | Current State | Production Remediation |
|---|---|---|
| Automated response | Bedrock recommendations are advisory — no automated session termination or account lock | Integrate Okta API to suspend accounts on CRITICAL Bedrock verdict; Lambda Step Functions orchestrate response |
| Alert path can't receive events as configured | The responder Lambda has 10 lifetime invocations and 0 in the last 30 days as of 2026-10-16, consistent with the manual test invokes under Deployment. The rule is on the account's default event bus (`main.tf` doesn't set `event_bus_name`), but its pattern matches `source: aws.partner/okta.com` — events AWS only delivers on a dedicated partner event bus. No partner event source is associated with this account, and none exists for the rule to read from. | Activate the Okta EventBridge partner integration, then move this rule (or add a forwarding rule) onto the resulting partner event bus — placement on `default` won't receive these events even once the integration exists |
| Okta event coverage | `user.session.start` failures only | Full Okta System Log stream — MFA bypass attempts, admin privilege changes, lifecycle events |
| CloudTrail scope | All API actions in lab account | Organization trail scoped to CDE-account SCP boundary; separate trail per account in AWS Organizations |
| Lambda cold start | No provisioned concurrency | Provisioned concurrency on `okta-siem-responder` for sub-second response to authentication attacks |
| S3 Object Lock | Versioning only — no WORM enforcement | S3 Object Lock in Compliance mode on dedicated SIEM bucket for Req 10.3.2 |
| Glacier IR tiering inactive | The lifecycle rule is declared and enabled, but objects over four months old are still in S3 Standard. S3's default behavior since September 2024 skips the Glacier IR transition for objects under 128 KB, and these objects are small (about 1.2 KB each in a sampled day-partition older than 90 days) and well under 128 KB. | Drop the transition (savings are well under a cent a month at this size, and each transition costs a request) or add an object-size filter |
| Automated testing | No automated test suite; verification is manual against a deployed stack. CI workflows run `terraform fmt`, `validate`, `plan`, and `apply` only — no test execution | Add a Lambda unit-test step (pytest) to CI, run against the fixture payload |
| QuickSight dashboard decommissioned | The dashboard was created in the AWS console with no Terraform resource, so it sat outside the GitOps path. I decommissioned it on 2026-10-16: the subscription is unsubscribed and the dashboard isn't reachable. | Decommissioned, not resubscribing |
| Branch protection | `main` has no branch protection (not available on a private repo on the current GitHub plan); PRs are the intended workflow, not an enforced one | Upgrade plan or enable branch protection when available |
| CI compute target | GitHub Actions runs on the EC2 self-hosted runner described above | Planned: move to GitHub-hosted runners with scoped OIDC roles (a read-only plan role for pull requests, an apply role limited to `main`), retiring the self-hosted runner. Not started. |
| IAM wildcard scope | `okta-siem-responder-role`'s `CloudWatchLogs` statement uses `Resource = "arn:aws:logs:*:*:*"`, and its `BedrockInvoke` statement uses `Resource = "*"` — see [SECURITY.md](SECURITY.md) Known Limitations. The poller role's Secrets Manager statement also uses a wildcard path, and the declared `okta_secret_arn` variable is not referenced anywhere in `main.tf`. | Scope `CloudWatchLogs` to the specific log-group ARN; tighten `BedrockInvoke` to a foundation-model ARN pattern |
| Poller not in version control | The process actually running on the EC2 instance and reaching Firehose was deployed by hand; its code isn't in this repo, Stage 1's repo, or either Terraform state | Bring the poller under this repo's version control and Terraform-managed deployment (e.g. via `user_data` or a configuration-management step), so it's reproducible from source |
| Bootstrap Python doesn't match the poller | The EC2 `user_data` installs the system `python3`/`python3-pip` packages, which on Amazon Linux 2023 resolve to Python 3.9 (EOL). The poller script targets Python 3.12, and the bootstrap doesn't install it. | Planned move of the poller to a managed runtime, which removes this bootstrap dependency |
| Poller deployment target | The poller is a hand-deployed script on the EC2 instance, started by a systemd timer that is currently disabled; it is not deployed as a scheduled function | Planned: move the poller to a scheduled AWS Lambda invocation. Not started. |
| Out-of-band inline IAM policy | The EC2 instance's role carries an inline policy not managed by this repo's Terraform, granting direct Firehose and DynamoDB access. This repo's Terraform declares only one inline policy for this role; the second was attached outside of `apply` | Import the out-of-band policy into Terraform state, or replace it with an equivalent declared resource, so every grant on this role is visible in code |
| CloudWatch Agent / log-group path is dead | This repo's Terraform declares a CloudWatch Logs subscription filter forwarding `/okta/siem` to Firehose — the log group has received no events since 2026-06-13. The poller instead reaches Firehose directly via `PutRecordBatch`, bypassing this declared path entirely | Either install and configure the CloudWatch Agent so the declared path is actually used, or remove the unused log group and subscription filter from Terraform |
| Heartbeat alarm has no publisher | `okta-poller-silence` watches a `PollerHeartbeat` metric fed only by the (dead) CloudWatch Logs path above. With nothing publishing it, the alarm has been in `ALARM` continuously since 2026-06-13 | Publish `PollerHeartbeat` from wherever the poller actually runs today, independent of the CloudWatch Agent path, or redesign the alarm around a metric the live mechanism actually produces |
| Firehose transform Lambda not deployed | No Lambda is wired into the Firehose delivery stream's transform step (`processing_configuration` is disabled, 0 processors), and no transform/unwrap Lambda exists in this account for this pipeline | If a transform step becomes necessary (e.g. for a future CloudWatch-Agent-sourced path), deploy one and wire it into the delivery stream's `processing_configuration` |
| Cursor-driven duplicate event matching | The poller derives its next poll's `since` from the last event's `published` timestamp on Okta polling-mode requests. Okta documents polling-mode requests as filtered and ordered by internal persistence time, not `published` ([developer.okta.com/docs/reference/system-log-query/](https://developer.okta.com/docs/reference/system-log-query/)), so the same already-seen events keep matching on later polls — sampled days show 98-99% duplicate rows. Not yet fixed | Change how the next `since` is derived — e.g. Okta's own continuation mechanism, or bounded requests with an explicit `until` — rather than reusing the last event's `published` value |
| Dedup view scans the whole table; one mis-shaped object in the 2026-06-15 partition | As of 2026-10-19: the Glue table has a `uuid` column (string, placed after `published`), and a Terraform-managed, applied view `okta_siem_logs_dedup` exists — it keeps one row per `uuid`, falling back to a key built from `target` and `published` when `uuid` is null. Dedup is global: every query through the view scans the whole table (about 164 MB, about $0.0008 per query at current volume; revisit if it grows), so a per-day count from the view means events *first delivered* that day, not events *dated* that day. The raw S3 objects are kept unchanged as the record. Measured: 73,743 raw rows, 470 distinct events; the view returns 471 rows (470 plus one group of null-uuid rows). That group traces to one object in the `2026-06-15` partition — a CloudWatch Logs subscription-delivery record (gzip content, no `.gz` extension, no `ContentEncoding` header) that Athena's text reader split into 13 null rows from the compressed bytes' own incidental line-terminator bytes (confirmed: 12 terminator bytes in the raw file, matching 13 lines read); the view already collapses those 13 into one. The event it carries is also present in the table through the normal delivery path (verified: 1 of 1). The Firehose stream has no processing step configured (disabled, 0 processors), so nothing unwraps records like this one. | Not fixing the upstream duplicate-delivery issue here: a cursor fix for the poller exists and is not yet deployed. Planned, not started: deploy that fix, and decide whether to filter or re-process the one CloudWatch-envelope object. |

---

## Ideas I Haven't Built

P3 generates two signal streams: structured Okta authentication failure events and CloudTrail API anomaly baselines. Three directions this data could go. None of them exists yet:
- A **per-identity authentication baseline**, flagging deviations in login time, location, device, and failure rate as anomaly scores rather than binary pass/fail
- **Multi-signal correlation** via Athena joins: Okta auth failures surfaced alongside IAM escalation paths (P4) on the same identity within a time window
- **Labeled attack sequence data** (credential stuffing → privilege escalation → config change) as training input for a kill-chain classifier

---

## Prerequisites

- None from Stage 1 — Stage 2 supersedes it and rebuilds the full pipeline independently (see [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem) for the earlier, superseded design)
- Terraform >= 1.10.0 (required for native S3 state locking — see backend.tf)
- AWS CLI configured with scoped IAM credentials
- Amazon Bedrock model access enabled for `us.anthropic.claude-sonnet-4-6`
- GitHub repository with Actions enabled
- EC2 instance running with self-hosted runner registered

---

## Deployment

```bash
# 1. Clone
git clone https://github.com/ReneeBuildsTech/okta-aws-siem-stage2.git
cd okta-aws-siem-stage2

# 2. Copy and populate vars
cp terraform.tfvars.example terraform.tfvars
# Required vars (no usable default in variables.tf): okta_secret_arn, okta_domain,
#                alert_email, key_name, allowed_ssh_cidr (its validation rejects an empty value)

# 3. Initialize and apply: the backend bucket name comes from SSM
#    Parameter Store, not a local file (see Note below)
terraform init -backend-config="bucket=$(aws ssm get-parameter --name /okta-siem/stage2/terraform-backend-bucket --query 'Parameter.Value' --output text)"
terraform plan
terraform apply
```

> **Note:** AWS credentials and the OKTA_SECRET_ARN and OKTA_DOMAIN values must be stored in GitHub Actions secrets. The Okta API token is provisioned on the EC2 poller instance (see SECURITY.md) and is not consumed by this repo's Lambda. Never commit `terraform.tfvars`; it's gitignored. The Terraform backend's S3 bucket name lives in SSM Parameter Store (`/okta-siem/stage2/terraform-backend-bucket`, a plain `String` parameter, not a secret, just a bucket name) rather than a local `backend.hcl` file. CI fetches it via `aws ssm get-parameter` before every `terraform init` (see the workflow files). This replaced an earlier `backend.hcl`-on-the-runner design that silently degraded over 2026-07-10 to 2026-08-10 because `actions/checkout`'s default `clean: true` wipes gitignored files on every single run, so a manually-placed file could never survive past one job. SSM removes the file, and that failure mode, entirely.

---

## Verification

```bash
# Verify Terraform state is clean
terraform plan -detailed-exitcode
# Exit code 0 = no drift

# Verify Lambda deployed and active
aws lambda get-function \
  --function-name okta-siem-responder \
  --query "Configuration.State" --output text

# Verify EventBridge rule enabled
aws events describe-rule \
  --name okta-failed-logins \
  --query "State" --output text

# Verify CloudTrail Insights enabled
aws cloudtrail describe-trails \
  --query "trailList[?HasInsightSelectors==\`true\`].Name"

# Synthetic Lambda invocation test
aws lambda invoke \
  --function-name okta-siem-responder \
  --payload file://tests/fixtures/okta_failure_event.json \
  --cli-binary-format raw-in-base64-out \
  response.json && cat response.json

# Verify SNS alert fired: check operator email for AI-enriched alert
```

---

## Repository Structure

```
okta-aws-siem-stage2/
├── main.tf                          # All Stage 2 AWS resource definitions
├── variables.tf                     # Input variable declarations
├── outputs.tf                       # Stack output values
├── backend.tf                       # S3 remote state with native locking (use_lockfile)
├── providers.tf                     # AWS provider version constraints
├── terraform.tfvars.example         # Safe variable template — no secrets
├── lambda/
│   └── siem-responder/
│       ├── lambda_function.py       # Bedrock + SNS responder
│       └── siem-responder.zip       # Deployment package
├── tests/
│   └── fixtures/
│       └── okta_failure_event.json  # Synthetic EventBridge payload for Lambda testing
└── .github/
    └── workflows/
        ├── deploy.yml               # Push-triggered plan; manually confirmed apply
        ├── pr-validation.yml        # PR-gated format + validate + plan
        └── drift-detection.yml      # Scheduled daily drift detection
```

---

## Related Projects

| Project | Repo | Relationship |
|---|---|---|
| P3 Stage 1 — Ingestion Foundation | [ReneeBuildsTech/okta-aws-siem](https://github.com/ReneeBuildsTech/okta-aws-siem) | Superseded — earlier version of this design; Stage 2's Terraform owns the EC2 instance, Kinesis Firehose, S3 data lake, and DynamoDB cursor table, though the poller process on that instance was deployed by hand and isn't managed by either repo's Terraform (see Known Limitations) |
| P4 — IAM Auditor AI | [ReneeBuildsTech/iam-auditor-ai](https://github.com/ReneeBuildsTech/iam-auditor-ai) | Downstream consumer — ships IAM audit findings into shared S3 data lake and Glue catalog |
| GRC P2 — Compliance Monitor | [ReneeBuildsTech/grc-compliance-monitor](https://github.com/ReneeBuildsTech/grc-compliance-monitor) | Independent project on the same shared AWS account — no verified Athena join against `okta_siem_logs` exists today |
| GRC P1 — Access Certification | [ReneeBuildsTech/grc-access-ai](https://github.com/ReneeBuildsTech/grc-access-ai) | Shares the `okta-siem-alerts` SNS topic |
| Multicloud Identity Governance (MIG) | [ReneeBuildsTech/multicloud-identity-governance](https://github.com/ReneeBuildsTech/multicloud-identity-governance) | Exports its findings into this shared Glue catalog (Okta, AWS, GCP; Azure deferred) |

- **Author:** [ReneeBuilds.com](https://reneebuilds.com)
- **License:** [MIT](LICENSE.md)
