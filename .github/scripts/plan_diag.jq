def addr_ok: test("^(data\\.)?[a-z0-9_]+\\.[A-Za-z0-9_]+$");
def path_ok: test("^[a-z_]+$");

(.resource_changes // []) as $rc
| ($rc | map(select(.change.actions != ["no-op"]))) as $changes
| (.resource_drift // []) as $drift
| (
    "=== Action combination counts ===",
    ( $changes
      | map(.change.actions | join("+"))
      | group_by(.)
      | map("\(.[0]): \(length)")
      | .[]
    ),
    "=== Resource changes ===",
    ( $changes[]
      | . as $c
      | ($c.address | addr_ok) as $ok
      | ($c.change.actions | join("+")) as $actions
      | ($c.action_reason // "none") as $reason
      | ((($c.change.replace_paths // []) | map(if (type=="array") then (last|tostring) else tostring end))) as $rp_raw
      | ($rp_raw | map(select(path_ok))) as $rp_ok
      | ($rp_raw | map(select(path_ok|not)) | length) as $rp_sup
      | select($ok)
      | ($rp_ok | join(",")) as $rp_str
      | (if $rp_sup > 0 then " (+" + ($rp_sup|tostring) + " suppressed)" else "" end) as $rp_sup_str
      | "\($c.address) | actions=\($actions) | reason=\($reason) | replace_paths=\($rp_str)\($rp_sup_str)"
    ),
    "suppressed_resource_change_addresses: \($changes | map(select((.address|addr_ok)|not)) | length)",
    "=== Resource drift ===",
    ( $drift[]
      | . as $d
      | ($d.address | addr_ok) as $ok
      | ((.actions // .change.actions // []) | join("+")) as $actions
      | select($ok)
      | "\($d.address) | actions=\($actions)"
    ),
    "suppressed_resource_drift_addresses: \($drift | map(select((.address|addr_ok)|not)) | length)",
    "resource_drift_count: \($drift | length)"
  )
