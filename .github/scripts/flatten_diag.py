#!/usr/bin/env python3
"""Flatten a Terraform plan error log (dewrap diagnostics, strip the
box-drawing framing) and print only derived counts/tokens -- never the
raw log, never a diagnostic title or message body. Used by
pr-validation.yml/drift-detection.yml/deploy.yml on a failed plan, so
no ARN, account ID, request ID, URL, or error text ever reaches a CI
log, PR comment, or issue.
"""
import sys, re

path = sys.argv[1]
lines = open(path).read().splitlines()
records = []
cur = []
in_block = False
for line in lines:
    if re.match(r'^\s*╷\s*$', line):  # boxed-diagnostic top border
        if cur:  # flush any pending plain-mode record first
            records.append(' '.join(cur))
            cur = []
        in_block = True
        continue
    if re.match(r'^\s*╵\s*$', line):  # boxed-diagnostic bottom border
        in_block = False
        if cur:
            records.append(' '.join(cur))
        cur = []
        continue
    if in_block:
        stripped = re.sub(r'^\s*│\s?', '', line).strip()
        if stripped:
            cur.append(stripped)
        # a blank "│" line inside a box separates a diagnostic's summary
        # from its "with"/detail text -- not a new diagnostic, don't split.
    else:
        # Plain (non-boxed) diagnostics wrap across multiple bare lines,
        # including blank-line-separated "with X," / "on file line N,"
        # paragraphs that belong to the SAME diagnostic -- a blank line
        # is not a boundary here. The only real boundary is the start of
        # the next "Error:"/"Warning:" line.
        if re.match(r'^(Error|Warning):', line.strip()):
            if cur:
                records.append(' '.join(cur))
            cur = [line.strip()]
        elif cur and line.strip():
            # only accumulate once we're already inside a diagnostic --
            # plain progress/refresh lines before the first Error: never
            # start or join a record.
            cur.append(line.strip())
if cur:
    records.append(' '.join(cur))
records = [re.sub(r'\s+', ' ', r) for r in records]
flat = ' '.join(records)

op_re = re.compile(r'operation error [A-Za-z0-9 ]+: [A-Za-z0-9]+')
perform_re = re.compile(r'perform: [a-z0-9-]+:[A-Za-z0-9]+')
api_re = re.compile(r'api error [A-Za-z0-9]+')
with_re = re.compile(r'with ((?:data\.)?[a-z0-9_]+\.[A-Za-z0-9_]+),')
with_present_re = re.compile(r'\bwith \S+,')  # structural: "with <token>," not bare prose "with"
on_line_re = re.compile(r'on ([A-Za-z0-9_./-]+) line (\d+)')
addr_fullmatch_re = re.compile(r'^(?:data\.)?[a-z0-9_]+\.[A-Za-z0-9_]+$')

ALLOWLIST_FLAGS = [
    "couldn't find resource",
    "empty result",
    "Forbidden",
    "AccessDenied",
    "NoSuchBucket",
    "StatusCode: 403",
    "StatusCode: 404",
    "no such host",
    "context deadline exceeded",
    "timeout",
]

op_matches = op_re.findall(flat)
print("operation error occurrences: %d" % len(op_matches))

print("Denied actions:")
for m in sorted(set(x.split('perform: ')[1] for x in perform_re.findall(flat))):
    print(m)

print("API error codes:")
for m in sorted(set(x.split('api error ')[1] for x in api_re.findall(flat))):
    print(m)

print("Operation/service pairs:")
for m in sorted(set(op_matches)):
    print(m)

# Per-record (never cross-diagnostic-boundary) so these two checks can
# never disagree about the same record the way a global-string join could.
addrs = set()
file_lines = set()
for r in records:
    for m in with_re.findall(r):
        if addr_fullmatch_re.fullmatch(m):  # second, explicit full-match check
            addrs.add(m)
    for f, n in on_line_re.findall(r):
        file_lines.add("%s line %s" % (f, n))

print("Resource addresses:")
for m in sorted(addrs):
    print(m)

print("File/line references:")
for m in sorted(file_lines):
    print(m)

err_records = [r for r in records if 'Error:' in r]
unmatched = [r for r in err_records if not (op_re.search(r) or perform_re.search(r) or api_re.search(r))]
no_with = [r for r in err_records if not with_present_re.search(r)]
print("Error diagnostics: %d" % len(err_records))
print("Error diagnostics matching none of the above: %d" % len(unmatched))
print("Error diagnostics with no with-line: %d" % len(no_with))

print("Diagnostic flags:")
for i, r in enumerate(err_records, start=1):
    present = [flag for flag in ALLOWLIST_FLAGS if flag in r]
    print("%d: %s" % (i, ', '.join(present) if present else 'none'))
