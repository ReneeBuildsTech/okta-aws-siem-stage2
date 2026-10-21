"""Tests for .github/scripts/plan_diag.jq.

All fixtures are synthetic `terraform show -json` plan structures built
in-process -- none is a real plan, no AWS call, no live state is read.
jq is required to exercise the script: if it is missing from PATH these
tests FAIL (not skip), since a missing jq would silently defeat the
whole diagnostic step in CI.
"""
import json
import pathlib
import shutil
import subprocess

JQ_SCRIPT = pathlib.Path(__file__).parent.parent / ".github/scripts/plan_diag.jq"


def run_plan_diag(tmp_path, plan: dict):
    jq_path = shutil.which("jq")
    assert jq_path, "jq is required for this test and was not found on PATH"
    plan_file = tmp_path / "plan.json"
    plan_file.write_text(json.dumps(plan))
    return subprocess.run(
        [jq_path, "-r", "-f", str(JQ_SCRIPT), str(plan_file)],
        capture_output=True,
        text=True,
    )


def test_no_op_resource_excluded(tmp_path):
    plan = {
        "resource_changes": [
            {"address": "aws_s3_bucket.foo", "change": {"actions": ["no-op"]}}
        ],
        "resource_drift": [],
    }
    result = run_plan_diag(tmp_path, plan)
    assert result.returncode == 0
    out = result.stdout
    assert "aws_s3_bucket.foo" not in out
    assert "=== Action combination counts ===" in out
    assert "=== Resource changes ===" in out
    assert "suppressed_resource_change_addresses: 0" in out
    assert "resource_drift_count: 0" in out


def test_add_change_destroy_counts(tmp_path):
    plan = {
        "resource_changes": [
            {"address": "aws_instance.a", "change": {"actions": ["create"]}},
            {"address": "aws_instance.b", "change": {"actions": ["update"]}},
            {"address": "aws_instance.c", "change": {"actions": ["delete"]}},
        ],
        "resource_drift": [],
    }
    result = run_plan_diag(tmp_path, plan)
    assert result.returncode == 0
    out = result.stdout
    assert "create: 1" in out
    assert "update: 1" in out
    assert "delete: 1" in out
    assert "aws_instance.a | actions=create" in out
    assert "aws_instance.b | actions=update" in out
    assert "aws_instance.c | actions=delete" in out


def test_replace_path_allowed_and_suppressed(tmp_path):
    plan = {
        "resource_changes": [
            {
                "address": "aws_instance.replace_me",
                "change": {
                    "actions": ["delete", "create"],
                    "replace_paths": [["ami"], ["tags", "Weird-Key!"]],
                },
            }
        ],
        "resource_drift": [],
    }
    result = run_plan_diag(tmp_path, plan)
    assert result.returncode == 0
    out = result.stdout
    assert "actions=delete+create" in out
    assert "replace_paths=ami" in out
    assert "(+1 suppressed)" in out
    assert "Weird-Key!" not in out


def test_sensitive_and_unknown_values_not_leaked(tmp_path):
    plan = {
        "resource_changes": [
            {
                "address": "aws_db_instance.secret",
                "change": {
                    "actions": ["update"],
                    "before_sensitive": {"password": True},
                    "after_sensitive": {"password": True},
                    "after_unknown": {"endpoint": True},
                    "after": {"password": "super-secret-value-should-not-appear"},
                },
            }
        ],
        "resource_drift": [],
    }
    result = run_plan_diag(tmp_path, plan)
    assert result.returncode == 0
    out = result.stdout
    assert "aws_db_instance.secret | actions=update" in out
    assert "super-secret-value-should-not-appear" not in out


def test_resource_drift_with_no_planned_change(tmp_path):
    """Mirrors the known case noted in this phase's handoff: resource_drift
    entries can appear with no corresponding resource_changes entry."""
    plan = {
        "resource_changes": [],
        "resource_drift": [
            {"address": "aws_glue_catalog_table.a", "change": {"actions": ["update"]}},
            {"address": "aws_glue_catalog_table.b", "actions": ["update"]},
        ],
    }
    result = run_plan_diag(tmp_path, plan)
    assert result.returncode == 0
    out = result.stdout
    assert "aws_glue_catalog_table.a | actions=update" in out
    assert "aws_glue_catalog_table.b | actions=update" in out
    assert "resource_drift_count: 2" in out


def test_malformed_input_fails(tmp_path):
    jq_path = shutil.which("jq")
    assert jq_path, "jq is required for this test and was not found on PATH"
    plan_file = tmp_path / "plan.json"
    plan_file.write_text("{not valid json")
    result = subprocess.run(
        [jq_path, "-r", "-f", str(JQ_SCRIPT), str(plan_file)],
        capture_output=True,
        text=True,
    )
    assert result.returncode != 0
