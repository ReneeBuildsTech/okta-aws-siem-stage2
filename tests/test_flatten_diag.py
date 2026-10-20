"""Tests for .github/scripts/flatten_diag.py.

Every fake identifier used below (account number, access key, request ID,
host ID) is generated at runtime with random/uuid -- none is a literal in
this file -- and every test asserts its own generated values never appear
in the script's stdout, on top of the usual shape assertions.
"""
import random
import string
import subprocess
import sys
import uuid
import pathlib

SCRIPT = pathlib.Path(__file__).parent.parent / ".github/scripts/flatten_diag.py"


def rand_account():
    return "".join(random.choices(string.digits, k=12))


def rand_access_key():
    return "AKIA" + "".join(random.choices(string.ascii_uppercase + string.digits, k=16))


def rand_request_id():
    return str(uuid.uuid4()).upper()


def rand_host_id():
    return "".join(random.choices(string.ascii_letters + string.digits, k=24)) + "=="


def run_flatten(tmp_path, content):
    log = tmp_path / "plan.log"
    log.write_text(content)
    result = subprocess.run(
        [sys.executable, str(SCRIPT), str(log)], capture_output=True, text=True
    )
    assert result.returncode == 0
    return result.stdout


def test_boxed_diagnostic_wrapped_lines_no_leak(tmp_path):
    account = rand_account()
    key = rand_access_key()
    reqid = rand_request_id()
    hostid = rand_host_id()
    log = (
        "╷\n"
        "│ Error: error reading CloudWatch Logs Log Group tags\n"
        "│\n"
        "│   with aws_cloudwatch_log_group.example,\n"
        '│   on main.tf line 42, in resource "aws_cloudwatch_log_group" "example":\n'
        '│   42: resource "aws_cloudwatch_log_group" "example" {\n'
        "│\n"
        f"│ User: arn:aws:sts::{account}:assumed-role/example-role/session\n"
        "│ is not authorized to\n"
        "│ perform: logs:ListTagsForResource on resource:\n"
        f"│ arn:aws:logs:us-east-1:{account}:log-group:example because\n"
        "│ no identity-based policy allows the logs:ListTagsForResource action:\n"
        "│ operation error CloudWatch Logs: ListTagsForResource, https response\n"
        f"│ error StatusCode: 403, RequestID: {reqid}, HostID:\n"
        f"│ {hostid}, using access key {key}, api error AccessDeniedException:\n"
        f"│ User: arn:aws:sts::{account}:assumed-role/example-role/session\n"
        "│ is not authorized to perform: logs:ListTagsForResource\n"
        "│\n"
        "╵\n"
    )
    out = run_flatten(tmp_path, log)
    for secret in (account, key, reqid, hostid):
        assert secret not in out
    assert "logs:ListTagsForResource" in out
    assert "AccessDeniedException" in out
    assert "aws_cloudwatch_log_group.example" in out
    assert "main.tf line 42" in out
    assert "Error diagnostics: 1" in out


def test_plain_diagnostic_blank_line_not_boundary(tmp_path):
    """Regression for the boundary-rule bug: in plain (non-boxed) mode a
    blank line between a diagnostic's summary and its "with X," context
    must NOT be treated as a new-record boundary."""
    account = rand_account()
    reqid1 = rand_request_id()
    reqid2 = rand_request_id()
    hostid = rand_host_id()
    log = (
        "Initializing the backend...\n"
        "aws_cloudwatch_log_group.example: Refreshing state...\n"
        "\n"
        "Error: error reading CloudWatch Logs Log Group tags: operation\n"
        "error CloudWatch Logs: ListTagsForResource, https response error\n"
        f"StatusCode: 403, RequestID: {reqid1}, HostID:\n"
        f"{hostid}, api error AccessDeniedException: User:\n"
        f"arn:aws:sts::{account}:assumed-role/example-role/session is not\n"
        "authorized to perform: logs:ListTagsForResource on resource:\n"
        f"arn:aws:logs:us-east-1:{account}:log-group:example because\n"
        "no identity-based policy allows the logs:ListTagsForResource action\n"
        "\n"
        "  with aws_cloudwatch_log_group.example,\n"
        '  on main.tf line 180, in resource "aws_cloudwatch_log_group" "example":\n'
        '  180: resource "aws_cloudwatch_log_group" "example" {\n'
        "\n"
        "Error: error reading S3 Bucket (example-state-bucket): operation error S3: HeadBucket,\n"
        f"https response error StatusCode: 403, RequestID: {reqid2}, api\n"
        "error Forbidden: ListObjectsV2 call also returned an empty result which\n"
        "usually means the bucket couldn't find resource due to permissions\n"
        "\n"
        "  with data.aws_s3_bucket.example,\n"
        '  on main.tf line 719, in data "aws_s3_bucket" "example":\n'
        '  719: data "aws_s3_bucket" "example" {\n'
    )
    out = run_flatten(tmp_path, log)
    for secret in (account, reqid1, reqid2, hostid):
        assert secret not in out
    assert "Error diagnostics: 2" in out
    assert "Error diagnostics with no with-line: 0" in out
    assert "aws_cloudwatch_log_group.example" in out
    assert "data.aws_s3_bucket.example" in out
    assert "main.tf line 180" in out
    assert "main.tf line 719" in out


def test_data_prefixed_address_extracted(tmp_path):
    log = (
        "Error: fake error for address-extraction shape only\n"
        "\n"
        "  with data.aws_s3_bucket.example,\n"
        '  on main.tf line 10, in data "aws_s3_bucket" "example":\n'
        '  10: data "aws_s3_bucket" "example" {\n'
    )
    out = run_flatten(tmp_path, log)
    assert "data.aws_s3_bucket.example" in out


def test_for_each_keyed_address_not_printed(tmp_path):
    """A for_each/index-keyed address is structurally unsafe (it embeds an
    arbitrary key) and must be dropped, not truncated or sanitized."""
    log = (
        "Error: fake error for for_each-key safety only\n"
        "\n"
        '  with aws_cloudwatch_log_metric_filter.example["primary"],\n'
        '  on main.tf line 20, in resource "aws_cloudwatch_log_metric_filter" "example":\n'
        '  20: resource "aws_cloudwatch_log_metric_filter" "example" {\n'
    )
    out = run_flatten(tmp_path, log)
    assert "aws_cloudwatch_log_metric_filter.example" not in out
    assert "primary" not in out
    # the with-line IS present structurally -- it's only the address's
    # fullmatch that must fail, not the with-line-presence check.
    assert "Error diagnostics with no with-line: 0" in out


def test_unrelated_non_sdk_error_no_false_match(tmp_path):
    log = (
        "Error: a totally unrelated failure, phrased differently, with "
        "none of the usual SDK wrapper language present anywhere in it\n"
    )
    out = run_flatten(tmp_path, log)
    assert "Error diagnostics: 1" in out
    assert "Error diagnostics matching none of the above: 1" in out
    assert "Error diagnostics with no with-line: 1" in out


def test_allowlist_flags_true_and_false(tmp_path):
    account = rand_account()
    log = (
        f"Error: access denied reading something. User: "
        f"arn:aws:sts::{account}:assumed-role/example/session is not "
        f"authorized, Forbidden: access denied\n"
        "\n"
        "  with aws_example.example,\n"
        '  on main.tf line 1, in resource "aws_example" "example":\n'
        '  1: resource "aws_example" "example" {\n'
        "\n"
        "Error: a totally different kind of failure with none of the "
        "allowlisted phrases present anywhere in its text\n"
        "\n"
        "  with aws_other.example,\n"
        '  on main.tf line 2, in resource "aws_other" "example":\n'
        '  2: resource "aws_other" "example" {\n'
    )
    out = run_flatten(tmp_path, log)
    assert account not in out
    assert "Diagnostic flags:" in out
    assert "1: Forbidden" in out
    assert "2: none" in out
