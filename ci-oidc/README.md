# ci-oidc — GitHub OIDC provider + Stage 2 CI roles

## Purpose

A separate Terraform root, with its own state key, that owns exactly two
things: the account's GitHub Actions OIDC identity provider, and two IAM
roles — `gha-stage2-plan` (read-only) and `gha-stage2-apply` (full CRUD
over the main root's resource footprint, with explicit denies). This
replaces the static `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` secrets
currently used by `okta-aws-siem-stage2`'s three workflows.

It is deliberately **not** part of the main root (`../main.tf` etc.).
The main root's own CI — even after it moves to the apply role defined
here — can never modify this root, because the apply role's permissions
(defined in `main.tf` of *this* root) are scoped to the main root's
resource types and its one state object; they explicitly exclude this
root's own two roles, its own OIDC provider resource, and its own state
key. Only a human, applying this root by hand, can change CI's own
permissions.

## Bootstrap order

This root is **applied by hand, with your own AWS credentials — never by
CI.** Nothing in `okta-aws-siem-stage2`'s workflows references this
directory or its resources as something *they* manage.

1. `terraform init` here (see below).
2. `terraform plan`, review by hand.
3. `terraform apply`, by hand.
4. Only after that: wire the main root's workflows to assume
   `gha-stage2-plan`/`gha-stage2-apply` by name (a separate, later commit
   — not this one).

## Init

The state bucket is shared with the main root (same bucket, different
key); the bucket name is never written into this repo. Read it from the
SSM parameter at `var.backend_bucket_ssm_parameter_path`'s value — the
same parameter the existing workflows already read — and pass it at init
time:

```
terraform init \
  -backend-config="bucket=<value read from SSM, not pasted into any file>" \
  -backend-config="key=ci-oidc/terraform.tfstate"
```

## The two OIDC subject variables

- `var.plan_sub_pattern` — a `StringLike` pattern anchored on the repo
  prefix. GitHub's subject claim is not a bare owner/repo name string —
  it embeds the numeric owner and repository IDs:
  `repo:OWNER@OWNERID/REPO@REPOID:*` (placeholders here and below:
  `OWNER`, `OWNERID`, `REPOID` stand in for the real values, never
  committed). Pinning on the numeric IDs rather than the name strings
  means a *recreated* repository — deleted and remade, even under the
  identical owner/repo name — gets fresh IDs and no longer matches this
  pattern. Safe to set immediately: the plan role is read-only, so any
  push/PR/schedule/dispatch across all three Stage 2 workflows being able
  to assume it is an accepted trade-off, not a gap.

- `var.apply_sub` — an **exact** `StringEquals` value. GitHub's *default*
  subject claim is identical for a push to `main`, a schedule on `main`,
  and a `workflow_dispatch` on `main` — it cannot distinguish "this is
  deploy.yml's gated apply job" from any other trigger on the default
  branch. This root's apply-role trust policy therefore depends on the
  repo's **custom** subject claim template (set via
  `PUT /repos/{owner}/{repo}/actions/oidc/customization/sub` with
  `job_workflow_ref` in `include_claim_keys` — a GitHub-side API call,
  not a Terraform resource, and **not made by this commit**), which
  produces a subject of the form
  `repo:OWNER@OWNERID/REPO@REPOID:job_workflow_ref:OWNER/REPO/.github/workflows/FILE@REF`.
  Note the two different encodings in that one string: the
  `OWNER@OWNERID/REPO@REPOID` segment is ID-pinned, but the
  `job_workflow_ref` segment spells the owner/repo back out *by name* (the
  workflow file's path). Because the match is an exact `StringEquals`
  over the whole string, either a rename (the name segment changes) or a
  recreation (the ID segment changes) stops this repository from
  matching — a renamed or recreated repository cannot assume this role
  with the value pinned here.

  **Do not guess this value.** The exact resulting `sub` string —
  including which numeric IDs GitHub assigned to this owner and this
  repository — was obtained with a claims probe: a throwaway workflow
  step that requests an `id-token` and decodes its own JWT's `sub` claim,
  printed only to a log you read yourself — then `apply_sub` was set to
  that exact string. An invalid placeholder ships in
  `terraform.tfvars.example` specifically so an unedited `tfvars` fails
  closed (the trust policy would match nothing) rather than silently
  granting access to the wrong principal.

## IAM action names vs. CloudTrail event names

Several AWS services log a CloudTrail event name that differs from the
IAM action name actually being authorized. Verified against AWS's
machine-readable service-reference JSON
(`https://servicereference.us-east-1.amazonaws.com/v1/<service>/<service>.json`,
linked from the
[Service Authorization Reference](https://docs.aws.amazon.com/service-authorization/latest/reference/service-reference.html)),
not assumed:

| CloudTrail event name | IAM action name actually required |
|---|---|
| `GetBucketLifecycle` | `s3:GetLifecycleConfiguration` |
| `PutBucketLifecycle` (not observed, but same family) | `s3:PutLifecycleConfiguration` |
| `GetBucketEncryption` | `s3:GetEncryptionConfiguration` |
| `PutBucketEncryption` (not observed, but same family) | `s3:PutEncryptionConfiguration` |
| `GetFunction20150331v2` | `lambda:GetFunction` |
| `GetPolicy20150331v2` | `lambda:GetPolicy` |
| `ListVersionsByFunction20150331` | `lambda:ListVersionsByFunction` |

`cloudtrail:GetTrail` is a real, separate IAM action (confirmed via the
same JSON) — it's just not the one the Terraform AWS provider's refresh
actually calls (`DescribeTrails` is), so it isn't granted here.

## Thumbprint

`thumbprint_list` is **not set** on the `aws_iam_openid_connect_provider`
resource. Per the pinned provider version's (5.100.0) own documentation:
thumbprint_list is Optional, and "for certain OIDC identity providers
(e.g., Auth0, GitHub, GitLab, Google, or those using an Amazon
S3-hosted JWKS endpoint), AWS relies on its own library of trusted root
certificate authorities (CAs) for validation instead of using any
configured thumbprints." GitHub is explicitly named in that list.

## RESIDUAL RISK (no permissions boundary this phase)

- **The apply role can write inline policies on the four `okta-siem-*`
  roles it manages** (`iam:PutRolePolicy`, scoped to those four role
  ARNs). Nothing in this commit stops a compromised `deploy.yml` run (or
  a change to it, once merged to `main`) from attaching a broader inline
  policy to, say, `okta-siem-poller-role` than that role has today — this
  would indirectly raise what the EC2 poller can do, not just what CI can
  do. A permissions boundary on those four roles, applied by this same
  root in a later phase, is the intended closure for this gap — it is
  explicitly out of scope for this commit per the approved decision
  (today's boundary draft would have had to omit S3 and Bedrock actions
  the live roles need, which would break Firehose delivery and the
  responder Lambda; getting it right needs its own pass deriving the
  boundary from the union of the four roles' *actual* current policies,
  not drafted alongside this root).
- **The plan role can read the main root's Terraform state** (`s3:GetObject`
  on the one state key). Terraform state contains resource attribute
  values in plain JSON — not secrets by design (no `sensitive` outputs
  are declared in the main root), but still more than a bare
  configuration read would expose. This is accepted because `-lock=false`
  plan runs need it and there's no narrower AWS-side way to let Terraform
  read "its own state" short of this.
- **Branch protection is unavailable on this plan** (confirmed in an
  earlier phase — rulesets return 403, a plan limitation). `main` is
  protected only by who has write access to the repository — currently
  **one collaborator**. Anyone added later inherits the ability to merge
  directly to `main` with no required review, which is also what lets a
  compromised or malicious merge reach the apply role via its
  `job_workflow_ref`-pinned trust condition.

None of the above is new risk introduced by this commit — it's risk this
commit *documents explicitly* rather than leaving implicit, consistent
with this project's verification discipline.
