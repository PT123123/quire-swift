"""Cross-check the iOS shell's bridge requests against the Rust `Request` enum.

Swift (src/Bridge.swift) sends JSON objects `{"op": ..., <fields>}`. Rust
(rust/src/session.rs) decodes them with `#[serde(tag = "op", rename_all =
"camelCase")]` and marks most fields `#[serde(default)]`, so a misspelled key
does NOT fail — it silently falls back to the default. That class of bug only
shows up on a device, which is why this check exists.

Reports, per op: keys Swift sends that Rust does not know, and keys Rust
requires that Swift never sends.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(r"C:\Users\ted\Desktop\project\quire\quire-swift")

swift_src = (ROOT / "src" / "Bridge.swift").read_text(encoding="utf-8")
rust_src = (ROOT / "rust" / "src" / "session.rs").read_text(encoding="utf-8")

# ── Swift: op -> {keys} ──────────────────────────────────────────────────────
swift_ops = {}
for m in re.finditer(r'send\("(\w+)"\s*,\s*\[(.*?)\]\)', swift_src, re.S):
    op, body = m.group(1), m.group(2)
    keys = set(re.findall(r'\("(\w+)"\s*,', body))
    swift_ops.setdefault(op, set()).update(keys)
# `open` goes through quire_open, `boot`/`tick`/... travel via send("...")
if "open" not in swift_ops:
    swift_ops["open"] = set()

# ── Rust: variant -> (json op name, {json keys}, {required keys}) ────────────
enum_start = rust_src.index("pub enum Request {")
enum_text = rust_src[enum_start:]
# cut at the matching closing brace at column 0
end = enum_text.index("\n}\n")
enum_text = enum_text[:end]

variants = {}
pos = 0
for m in re.finditer(r'\n    ([A-Z]\w+)(\s*\{|\s*,|\s*\})', enum_text):
    name = m.group(1)
    camel = name[0].lower() + name[1:]
    if m.group(2).strip() == ",":
        variants[camel] = (set(), set())
        continue
    if m.group(2).strip() == "}":
        variants[camel] = (set(), set())
        continue
    # struct variant: take text up to the matching "    },"
    brace_from = m.end() - 1
    depth = 0
    i = brace_from
    while i < len(enum_text):
        if enum_text[i] == "{":
            depth += 1
        elif enum_text[i] == "}":
            depth -= 1
            if depth == 0:
                break
        i += 1
    body = enum_text[brace_from:i]
    fields = set()
    required = set()
    # Inline variants (`OrgCommands { task: bool, json: String },`) carry no
    # attributes and no newlines; handle them by splitting on top-level commas.
    if "\n" not in body:
        for seg in body.strip("{} \n").split(","):
            fm = re.match(r'\s*(\w+)\s*:\s*', seg)
            if fm:
                fields.add(fm.group(1))
                required.add(fm.group(1))
        variants[camel] = (fields, required)
        continue
    # walk field lines, honouring a preceding serde rename
    pending_rename = None
    pending_default = False
    for raw in body.splitlines():
        line = raw.strip()
        if line.startswith("#[serde") and "rename" in line:
            rn = re.search(r'rename\s*=\s*"(\w+)"', line)
            if rn:
                pending_rename = rn.group(1)
            if "default" in line:
                pending_default = True
            continue
        fm = re.match(r'(\w+)\s*:\s*', line)
        if fm:
            field = fm.group(1)
            json_key = pending_rename or (re.sub(r'_(\w)', lambda x: x.group(1).upper(), field))
            fields.add(json_key)
            if not pending_default:
                required.add(json_key)
            pending_rename = None
            pending_default = False
        elif line and not line.startswith("//"):
            if not line.startswith("#[serde"):
                pending_rename, pending_default = None, False
    variants[camel] = (fields, required)

# ── compare ─────────────────────────────────────────────────────────────────
problems = []
missing_ops = sorted(set(swift_ops) - set(variants) - {"open"})
for op in sorted(swift_ops):
    if op not in variants:
        continue
    fields, required = variants[op]
    extra = swift_ops[op] - fields
    absent = required - swift_ops[op]
    if extra or absent:
        problems.append((op, sorted(extra), sorted(absent)))

print(f"Swift ops: {len(swift_ops)}   Rust variants: {len(variants)}")
if missing_ops:
    print("Swift sends ops Rust does not declare:", ", ".join(missing_ops))
if not problems:
    print("OK: every op's keys line up, and every required key is sent.")
else:
    print(f"\n{len(problems)} mismatched op(s):")
    for op, extra, absent in problems:
        bits = []
        if extra:
            bits.append("Swift sends unknown key(s): " + ", ".join(extra))
        if absent:
            bits.append("Swift omits required key(s): " + ", ".join(absent))
        print(f"  {op}: " + "; ".join(bits))

sys.exit(0)
