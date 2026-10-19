#!/usr/bin/env python3
"""Build and round-trip-verify the Presto View definition for okta_siem_logs_dedup.

Column names and types are derived live from `aws glue get-table` (never
hand-typed), translated from Hive/Glue type syntax to Presto/Trino type
syntax, and assembled into the base64-encoded "Presto View" JSON blob that
Athena/Glue expects in ViewOriginalText for a VIRTUAL_VIEW table. The blob is
then base64-decoded and JSON-parsed again to prove the round trip reproduces
the exact SQL and column list this script intended, before anything is
pasted into Terraform.

Read-only: one `aws glue get-table` metadata call. No Athena query, no S3
read, no write of any kind.
"""
import base64
import json
import subprocess
import sys

DATABASE = "okta_siem_db"
BASE_TABLE = "okta_siem_logs"
VIEW_NAME = "okta_siem_logs_dedup"
NEW_COLUMN = {"name": "uuid", "type": "string"}

SIMPLE_HIVE_TO_PRESTO = {
    "string": "varchar",
    "int": "integer",
    "bigint": "bigint",
    "double": "double",
    "float": "real",
    "boolean": "boolean",
    "tinyint": "tinyint",
    "smallint": "smallint",
}


def get_table_schema():
    proc = subprocess.run(
        [
            "aws", "glue", "get-table",
            "--database-name", DATABASE,
            "--name", BASE_TABLE,
            "--query",
            "{columns: Table.StorageDescriptor.Columns[].{name:Name,type:Type},"
            " partition_keys: Table.PartitionKeys[].{name:Name,type:Type}}",
            "--output", "json",
        ],
        capture_output=True, text=True, check=True,
    )
    return json.loads(proc.stdout)


def _split_top_level(s: str):
    """Split on commas at nesting depth 0 (depth tracked via < >)."""
    parts, depth, cur = [], 0, ""
    for ch in s:
        if ch == "<":
            depth += 1
            cur += ch
        elif ch == ">":
            depth -= 1
            cur += ch
        elif ch == "," and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    parts.append(cur)
    return parts


def hive_to_presto(hive_type: str) -> str:
    s = hive_type.strip()
    if s in SIMPLE_HIVE_TO_PRESTO:
        return SIMPLE_HIVE_TO_PRESTO[s]
    if s.startswith("array<") and s.endswith(">"):
        inner = s[len("array<"):-1]
        return f"array({hive_to_presto(inner)})"
    if s.startswith("struct<") and s.endswith(">"):
        inner = s[len("struct<"):-1]
        parts = []
        for field in _split_top_level(inner):
            name, ftype = field.split(":", 1)
            parts.append(f"{name} {hive_to_presto(ftype)}")
        return f"row({', '.join(parts)})"
    if s.startswith("map<") and s.endswith(">"):
        inner = s[len("map<"):-1]
        k, v = _split_top_level(inner)
        return f"map({hive_to_presto(k)}, {hive_to_presto(v)})"
    raise ValueError(f"Unrecognized Hive type: {hive_type!r}")


def build_sql(cols, partition_keys):
    all_names = [c["name"] for c in cols] + [p["name"] for p in partition_keys]
    select_list = ", ".join(all_names)

    # Primary dedup key: uuid. Fallback (null uuid only): a type-safe,
    # canonical-JSON rendering of the structured `target` column plus
    # `published` -- never a bare CAST of a struct/array to varchar.
    fallback_key = (
        "CONCAT(json_format(CAST(target AS JSON)), '|', published)"
    )
    partition_expr = f"COALESCE(uuid, {fallback_key})"

    inner = (
        f"SELECT {select_list},\n"
        f"    ROW_NUMBER() OVER (\n"
        f"        PARTITION BY {partition_expr}\n"
        f"        ORDER BY year ASC, month ASC, day ASC, published ASC\n"
        f"    ) AS rn\n"
        f"FROM {DATABASE}.{BASE_TABLE}"
    )
    outer = (
        f"SELECT {select_list}\n"
        f"FROM (\n{inner}\n)\n"
        f"WHERE rn = 1"
    )
    return outer


def build_presto_view_blob(sql, all_cols, schema_name):
    view_cols = [{"name": c["name"], "type": hive_to_presto(c["type"])} for c in all_cols]
    presto_view = {
        "originalSql": sql,
        "catalog": "awsdatacatalog",
        "schema": schema_name,
        "columns": view_cols,
    }
    encoded = json.dumps(presto_view, separators=(",", ":"))
    b64 = base64.b64encode(encoded.encode("utf-8")).decode("ascii")
    return encoded, b64, view_cols


def round_trip_verify(encoded_json, b64, expected_sql, expected_cols):
    decoded = json.loads(base64.b64decode(b64).decode("utf-8"))
    checks = [
        decoded.get("originalSql") == expected_sql,
        decoded.get("columns") == expected_cols,
        decoded.get("catalog") == "awsdatacatalog",
        json.dumps(decoded, separators=(",", ":")) == encoded_json,
    ]
    return all(checks)


def main():
    schema = get_table_schema()
    base_cols = schema["columns"]
    partition_keys = schema["partition_keys"]
    all_cols = base_cols + [NEW_COLUMN] + partition_keys

    sql = build_sql(base_cols + [NEW_COLUMN], partition_keys)
    encoded, b64, view_cols = build_presto_view_blob(sql, all_cols, DATABASE)

    ok = round_trip_verify(encoded, b64, sql, view_cols)
    print(f"ROUND_TRIP_VERIFY: {'PASS' if ok else 'FAIL'}")
    if not ok:
        sys.exit(1)

    print()
    print("---- originalSql ----")
    print(sql)
    print()
    print("---- view_original_text (paste literally into Terraform) ----")
    print(f"/* Presto View: {b64} */")
    print()
    print("---- view_expanded_text (fixed placeholder, per Presto View convention) ----")
    print("/* Presto View */")
    print()
    print("---- storage_descriptor columns, Hive/Glue type syntax, for the view resource ----")
    for c in all_cols:
        print(f'    name = "{c["name"]}", type = "{c["type"]}"')


if __name__ == "__main__":
    main()
