#!/usr/bin/env bash
# Parser for do_spl_spec_import_issues: two sample tasks.md files, plus a
# smoke parse of the real spec tree (unique ids, titles, source lines).
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
PY="$PROJ_ROOT/src/bash/scripts/spec-import-issues.py"
FIX="$TEST_DIR/fixtures/spec-import"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

[[ -f "$PY" ]] && pass "parser script is present" || fail "parser script missing"
bash -n "$PROJ_ROOT/src/bash/run/spl-spec-import-issues.func.sh" && pass "action parses" || fail "action syntax"

FIX_TMP=$(mktemp -d)
export FIX_TMP
trap 'rm -rf "$FIX_TMP"' EXIT
out=$(python3 "$PY" parse --specs "$FIX") || { echo "$out"; fail "parse fixtures"; exit 1; }
python3 - "$out" <<'PY'
import json, os, sys
doc = json.loads(sys.argv[1])
items = {(i["dir"], i["id"]): i for i in doc["items"]}

def need(key, status, label, title_has, parent=""):
    it = items.get(key)
    if not it:
        print(f"FAIL: missing {key}")
        return 1
    ok = True
    if it["status"] != status:
        print(f"FAIL: {key} status {it['status']} != {status}"); ok = False
    if it["labels"] != [label]:
        print(f"FAIL: {key} labels {it['labels']} != [{label}]"); ok = False
    if title_has not in it["title"]:
        print(f"FAIL: {key} title {it['title']!r} lacks {title_has!r}"); ok = False
    if not it["title"].startswith("[" + it["spec"] + " " + it["id"] + "]"):
        print(f"FAIL: {key} title prefix {it['title']!r}"); ok = False
    if len(it["title"]) > 255:
        print(f"FAIL: {key} title length"); ok = False
    if it["parent_id"] != parent:
        print(f"FAIL: {key} parent {it['parent_id']!r} != {parent!r}"); ok = False
    if "Source: fixtures/spec-import/" not in it["description"]:
        print(f"FAIL: {key} description has no Source line"); ok = False
    if ok:
        print(f"PASS: {key[1]} {status} {label}")
    return 0 if ok else 1

rc = 0
rc |= need(("001-sample-checklist", "T001"), "done", "task", "Copy the runner from the donor.")
rc |= need(("001-sample-checklist", "T002"), "wip", "task", "The gate is half done.")
rc |= need(("001-sample-checklist", "T003"), "eval", "task", "nothing built yet.")
rc |= need(("001-sample-checklist", "T004"), "done", "bug", "Fix the stale comment")
rc |= need(("001-sample-checklist", "T004.s1"), "eval", "subtask", "Remove the comment itself.", "T004")
rc |= need(("001-sample-checklist", "T004.s2"), "done", "subtask", "Confirm the render is clean.", "T004")
rc |= need(("001-sample-checklist", "T005"), "diss", "task", "the old door is not built.")
rc |= need(("001-sample-checklist", "T040"), "wip", "task", "The box is unticked")
rc |= need(("026-sample-mixed", "T001"), "done", "task", "publish the contract before building")
rc |= need(("026-sample-mixed", "T010"), "diss", "task", "retire the old column")
rc |= need(("026-sample-mixed", "T020"), "done", "task", "phase two switch")
rc |= need(("026-sample-mixed", "P2-1"), "done", "task", "phase 2 hub switch")
rc |= need(("026-sample-mixed", "T030"), "eval", "task", "owner decision on the tier")
prose = [i for i in doc["items"] if "Highlighting" in i["title"] or i["id"].startswith("T004.s") and "Highlighting" in i["description"] and i["kind"] == "subtask"]
# the prose bullet stays in T004's description and is not its own issue
if any(i["kind"] == "subtask" and "Highlighting" in i["title"] for i in doc["items"]):
    print("FAIL: prose bullet became a subtask"); rc |= 1
else:
    print("PASS: prose bullet is not a subtask")
subs = [i for i in doc["items"] if i["dir"] == "001-sample-checklist" and i["kind"] == "subtask"]
if len(subs) != 2:
    print(f"FAIL: expected 2 subtasks, got {len(subs)}"); rc |= 1
else:
    print("PASS: two subtasks under T004")
# idempotent plan: an existing identical issue is not created again
t001 = items[("001-sample-checklist", "T001")]
listed = {"result": {"issues": [
    {"key": "SPL-19", "title": "Spec 001 - sample checklist", "labels": ["epic"], "parent": "", "status": "wip", "description": ""},
    {"key": "SPL-20", "title": "Spec 026 - sample mixed", "labels": ["epic"], "parent": "", "status": "wip", "description": ""},
    {"key": "SPL-90", "title": t001["title"], "labels": ["task"], "parent": "SPL-19", "status": t001["status"], "description": t001["description"]},
    {"key": "SPL-91", "title": items[("001-sample-checklist", "T003")]["title"], "labels": ["task"], "parent": "SPL-19",
     "status": "done", "description": items[("001-sample-checklist", "T003")]["description"]},
], "labels": [{"id": "epic"}, {"id": "bug"}]}}
import pathlib, tempfile, os
sys.path.insert(0, os.path.dirname(os.path.realpath(os.environ.get("PYFILE", ""))))
# call reconcile via the loaded module path passed as argv later — done below if rc else
open(os.environ["FIX_TMP"]+"/plan.json","w").write(json.dumps(doc))
open(os.environ["FIX_TMP"]+"/list.json","w").write(json.dumps(listed))
sys.exit(rc)
PY
rc_py=$?
[[ $rc_py -eq 0 ]] && pass "fixture assertions" || fail "fixture assertions (rc=$rc_py)"

if python3 - <<PY
import importlib.util, json, os
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
plan = json.load(open(os.environ["FIX_TMP"]+"/plan.json"))
listed = json.load(open(os.environ["FIX_TMP"]+"/list.json"))
doc = mod.reconcile(plan, listed, __import__("pathlib").Path(os.environ["FIX_TMP"]+"/desc"))
ops = {(o["spec"], o["id"]): o for o in doc["ops"]}
ok = True
if ops[("001", "T001")]["action"] != "skip":
    print("FAIL: identical T001 should be unchanged, got", ops[("001","T001")]["action"]); ok = False
else:
    print("PASS: identical existing issue is not created again")
if ops[("001", "T003")]["action"] != "update" or "status" not in ops[("001","T003")]["changes"]:
    print("FAIL: T003 status drift should update", ops[("001","T003")]); ok = False
else:
    print("PASS: a drifted status is an update")
if ops[("001", "T002")]["action"] != "create" or ops[("001","T002")]["parent_key"] != "SPL-19":
    print("FAIL: T002 should be created under SPL-19", ops.get(("001","T002"))); ok = False
else:
    print("PASS: a new task is created under the spec epic")
sub = ops[("001", "T004.s1")]
if sub["action"] != "create" or sub["parent_item"] != "001-sample-checklist/T004":
    print("FAIL: subtask parent", sub); ok = False
else:
    print("PASS: subtask points at its task until that task has a key")
# second reconcile once the creates exist: zero creates
for op in list(doc["ops"]):
    if op["action"] != "create":
        continue
    listed["result"]["issues"].append({
        "key": "SPL-200", "title": op["title"], "labels": op["labels"], "parent": op["parent_key"] or "SPL-19",
        "status": op["status"], "description": open(op["description_path"], encoding="utf-8").read(),
    })
doc2 = mod.reconcile(plan, listed, __import__("pathlib").Path(os.environ["FIX_TMP"]+"/desc"))
creates = [o for o in doc2["ops"] if o["action"] == "create"]
if creates:
    print("FAIL: second run created", [(c["spec"], c["id"]) for c in creates]); ok = False
else:
    print("PASS: second run creates 0")
raise SystemExit(0 if ok else 1)
PY
then pass "reconcile idempotence"; else fail "reconcile idempotence"; fi

# real tree: the parser keeps every spec readable. Floor, not an exact count —
# tasks.md grows under other lanes.
if python3 - <<PY
import importlib.util
from pathlib import Path
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
doc = mod.parse_tree(Path("$APP_ROOT/csi-spl-doc/specs"))
items = doc["items"]
ok = True
if len(items) < 700:
    print(f"FAIL: real tree parsed {len(items)} entries, floor is 700"); ok = False
else:
    print(f"PASS: real tree parsed {len(items)} entries")
seen = set()
for it in items:
    key = (it["dir"], it["id"])
    if key in seen:
        print("FAIL: duplicate", key); ok = False
    seen.add(key)
    if it["status"] not in mod.HUB_STATUSES:
        print("FAIL: bad status", key, it["status"]); ok = False
    if not it["title"].startswith("[" + it["spec"] + " "):
        print("FAIL: title", it["title"]); ok = False
    if len(it["title"]) > 255 or len(it["description"]) > 20000:
        print("FAIL: size", key); ok = False
    if "Source: csi-spl-doc/specs/" not in it["description"]:
        print("FAIL: source", key); ok = False
if ok:
    print("PASS: real-tree ids, titles, statuses and source lines")
raise SystemExit(0 if ok else 1)
PY
then pass "real-tree smoke"; else fail "real-tree smoke"; fi

# A foreign spec tree may wrap the id in bold and lead with an [FR-nnn] tag:
# `- [X] **T001** [FR-009] text` (sibling-prj). The id must still be captured and
# the tag dropped from the title; the Source line names that tree's doc repo.
if python3 - <<PY
import importlib.util
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
text = "\n".join([
    "# Tasks: Framework hardening",
    "## Phase 1",
    "- [X] **T001** [FR-009] Fork the runner from the donor.",
    "- [ ] **T006** [n/a] No task here yet.",
    "- [~] **T007a** [FR-001, FR-012] Half-built work in flight.",
])
items = {i.tid: i for i in mod.parse_tasks(text, "007", "sibling-prj-doc/specs/007-x/tasks.md")}
ok = True
for tid, status, has in (("T001", "done", "Fork the runner"), ("T006", "eval", "No task"), ("T007a", "wip", "Half-built work")):
    it = items.get(tid)
    if not it:
        print(f"FAIL: bold id {tid} not parsed"); ok = False; continue
    if it.status != status:
        print(f"FAIL: {tid} status {it.status} != {status}"); ok = False
    if not it.title.startswith(f"[007 {tid}] "):
        print(f"FAIL: {tid} title {it.title!r}"); ok = False
    if "**" in it.title or "[FR" in it.title or "[n/a]" in it.title:
        print(f"FAIL: {tid} title keeps markup/tag {it.title!r}"); ok = False
    if has not in it.title:
        print(f"FAIL: {tid} title lacks {has!r}: {it.title!r}"); ok = False
if ok:
    print("PASS: bold-wrapped ids parse, markup and [tag] stripped from the title")
raise SystemExit(0 if ok else 1)
PY
then pass "bold id parsing"; else fail "bold id parsing"; fi

# SPEC_IMPORT_LABELS tags every issue on top of task/bug/subtask, in the plan,
# so reconcile's needed_labels and the create call both carry it, deduped.
python3 - <<PY
import importlib.util
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
doc = {"specs": [], "items": [
    {"labels": ["task"]}, {"labels": ["bug"]}, {"labels": ["task", "security"]},
]}
mod.add_labels(doc, "security, ")
ok = True
if doc["items"][0]["labels"] != ["task", "security"]:
    print("FAIL: task not tagged", doc["items"][0]["labels"]); ok = False
if doc["items"][1]["labels"] != ["bug", "security"]:
    print("FAIL: bug not tagged", doc["items"][1]["labels"]); ok = False
if doc["items"][2]["labels"] != ["task", "security"]:
    print("FAIL: existing security duplicated", doc["items"][2]["labels"]); ok = False
if mod.add_labels({"items": [{"labels": ["task"]}]}, "")["items"][0]["labels"] != ["task"]:
    print("FAIL: empty SPEC_IMPORT_LABELS changed labels"); ok = False
print("PASS: extra labels tag every issue, deduped, empty is a no-op") if ok else None
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "extra labels" || fail "extra labels"

# needed_labels covers any tag, not just task/bug/subtask, so a live create of a
# SPEC_IMPORT_LABELS-tagged issue can register the label first; missing_epics and
# the report name what to create and how.
python3 - <<PY
import importlib.util
from pathlib import Path
import tempfile
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
ok = True
plan = {"specs": [
    {"spec": "001", "dir": "001-alpha", "heading": "Alpha feature", "parsed": 1, "t_parsed": 1, "subtasks": 0, "pinned": ""},
    {"spec": "002", "dir": "002-beta", "heading": "Beta feature", "parsed": 1, "t_parsed": 1, "subtasks": 0, "pinned": ""},
], "items": [
    {"spec": "001", "dir": "001-alpha", "id": "T001", "key": "001-alpha/T001", "kind": "task",
     "status": "done", "title": "[001 T001] a task", "labels": ["task", "security"],
     "description": "x\n\nSource: sibling-prj-doc/specs/001-alpha/tasks.md", "parent_id": ""},
]}
# only spec 001 has an epic; 002 is missing
listed = {"result": {"epics": [{"key": "SPL-9", "title": "Spec 001 - Alpha feature"}],
    "issues": [{"key": "SPL-9", "title": "Spec 001 - Alpha feature", "labels": ["epic"], "parent": "", "status": "wip"}],
    "labels": [{"id": "epic"}]}}
miss = mod.missing_epics(plan, listed)
if miss != [("002", "Beta feature")]:
    print("FAIL: missing_epics", miss); ok = False
else:
    print("PASS: missing_epics names the spec without an epic + its heading")
with tempfile.TemporaryDirectory() as tmp:
    rec = mod.reconcile(plan, listed, Path(tmp) / "desc")
    if "security" not in rec["needed_labels"]:
        print("FAIL: needed_labels drops the SPEC_IMPORT_LABELS tag", rec["needed_labels"]); ok = False
    else:
        print("PASS: needed_labels carries the extra tag (security)")
    report = mod.report_md(rec)
    if 'ISSUE_KIND=epic ISSUE_TITLE="Spec 002 - Beta feature"' in report and "SPEC_IMPORT_CREATE_EPIC=1" in report:
        print("PASS: report prints the create-epic command + the CREATE_EPIC hint")
    else:
        print("FAIL: report missing the epic-create guidance"); ok = False
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "missing-epic guidance" || fail "missing-epic guidance"

# The epic heading is cleaned of git-spec boilerplate; a spec with no task rows
# is never MISSING and never auto-created (an empty epic helps no one).
python3 - <<PY
import importlib.util, tempfile, os
from pathlib import Path
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
ok = True
with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp) / "001-x"; d.mkdir()
    (d / "spec.md").write_text("# Feature Specification: GCP Infrastructure Bootstrap\n")
    if mod._heading_of(d) != "GCP Infrastructure Bootstrap":
        print("FAIL: heading not cleaned:", mod._heading_of(d)); ok = False
    else:
        print("PASS: heading boilerplate stripped")
    d2 = Path(tmp) / "012-y"; d2.mkdir()
    (d2 / "spec.md").write_text("# Re-platform onto csi-rel (fork-morph)\n")
    if mod._heading_of(d2) != "Re-platform onto csi-rel (fork-morph)":
        print("FAIL: non-boilerplate heading changed:", mod._heading_of(d2)); ok = False
    else:
        print("PASS: a plain heading is left as is")
    d3 = Path(tmp) / "052-social-authentication-google-facebook"; d3.mkdir()
    (d3 / "runbook.md").write_text("# A runbook, not the spec name\n")
    if mod._heading_of(d3) != "Social authentication google facebook":
        print("FAIL: no-spec.md fallback heading:", mod._heading_of(d3)); ok = False
    else:
        print("PASS: a dir with no spec.md is titled from its name")
# a spec with 0 parsed rows is not MISSING and not in the create list
plan = {"specs": [
    {"spec": "002", "dir": "002-empty", "heading": "Empty", "parsed": 0, "t_parsed": 0, "subtasks": 0, "pinned": ""},
], "items": []}
listed = {"result": {"epics": [], "issues": [], "labels": []}}
if mod.missing_epics(plan, listed) != []:
    print("FAIL: an empty spec was queued for an epic", mod.missing_epics(plan, listed)); ok = False
else:
    print("PASS: an empty spec gets no auto-epic")
with tempfile.TemporaryDirectory() as t2:
    rec = mod.reconcile(plan, listed, Path(t2) / "desc")
    if rec["missing_epics"]:
        print("FAIL: empty spec flagged MISSING", rec["missing_epics"]); ok = False
    else:
        print("PASS: empty spec not flagged MISSING")
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "heading clean + empty-spec skip" || fail "heading clean + empty-spec skip"

# Epic-scoped read (SPL-963): the importer must NOT list the whole tenant (a big
# done set closes the hub socket). It reads the epics, scopes the child list to
# THIS plan's epics, and merges. select_epic_refs picks only the wanted specs'
# epics; merge_lists unions the issue rows deduped by key.
python3 - "$FIX_TMP" <<PY
import importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
tmp = sys.argv[1]
plan = json.load(open(tmp + "/plan.json"))  # fixtures: specs 001 and 026
# a KIND=epic reply: epics summary over the whole tenant + the epic rows + labels
epics_reply = {"op": "list", "result": {
    "prefix": "SPL",
    "epics": [
        {"key": "SPL-19", "number": 19, "title": "Spec 001 - sample checklist", "status": "wip"},
        {"key": "SPL-20", "number": 20, "title": "Spec 026 - sample mixed", "status": "wip"},
        {"key": "SPL-77", "number": 77, "title": "Spec 099 - unrelated epic", "status": "done"},
    ],
    "issues": [
        {"key": "SPL-19", "title": "Spec 001 - sample checklist", "labels": ["epic"], "parent": "", "status": "wip"},
        {"key": "SPL-20", "title": "Spec 026 - sample mixed", "labels": ["epic"], "parent": "", "status": "wip"},
        {"key": "SPL-77", "title": "Spec 099 - unrelated epic", "labels": ["epic"], "parent": "", "status": "done"},
    ],
    "labels": [{"id": "epic"}, {"id": "task"}],
}}
ok = True
refs = mod.select_epic_refs(plan, epics_reply)
if sorted(refs) != ["SPL-19", "SPL-20"]:
    print("FAIL: select_epic_refs picked", refs, "(want the plan's epics only, not SPL-77)"); ok = False
else:
    print("PASS: epic scope is only this plan's specs (SPL-77/099 excluded)")
# a narrowed plan (only 026) scopes to only SPL-20
one = {"specs": [s for s in plan["specs"] if s["spec"] == "026"], "items": []}
if mod.select_epic_refs(one, epics_reply) != ["SPL-20"]:
    print("FAIL: narrowed plan scope", mod.select_epic_refs(one, epics_reply)); ok = False
else:
    print("PASS: a narrowed plan scopes to one epic")
# merge_lists: base (epics reply) + a per-epic child reply, deduped by key
child_reply = {"op": "list", "result": {"issues": [
    {"key": "SPL-90", "title": "[001 T001] a task", "labels": ["task"], "parent": "SPL-19", "status": "done"},
    {"key": "SPL-19", "title": "Spec 001 - sample checklist", "labels": ["epic"], "parent": "", "status": "wip"},
]}}
open(tmp + "/mrg-epics.json", "w").write(json.dumps(epics_reply))
open(tmp + "/mrg-child.json", "w").write(json.dumps(child_reply))
merged = mod.merge_lists([tmp + "/mrg-epics.json", tmp + "/mrg-child.json"])
keys = [i["key"] for i in merged["result"]["issues"]]
if keys.count("SPL-19") == 1 and "SPL-90" in keys and "SPL-77" in keys:
    print("PASS: merge unions child rows and dedups the epic row")
else:
    print("FAIL: merge keys", keys); ok = False
if (merged["result"].get("labels") or []) != [{"id": "epic"}, {"id": "task"}]:
    print("FAIL: merge dropped labels", merged["result"].get("labels")); ok = False
else:
    print("PASS: merge keeps the base labels")
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "epic-scoped read" || fail "epic-scoped read"

# offline action prints a report and does not need a hub
# shellcheck disable=SC1091
do_log() { printf '%s\n' "$*"; }
# shellcheck disable=SC1090
source "$PROJ_ROOT/src/bash/run/spl-spec-import-issues.func.sh"
off=$(SPEC_IMPORT_OFFLINE=1 SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" do_spl_spec_import_issues 2>&1) || true
[[ "$off" == *"| 001 |"* && "$off" == *"| 026 |"* && "$off" == *"Sample titles:"* ]] && pass "offline action prints the table" || { fail "offline action"; printf '%s\n' "$off" | sed -n 1,20p; }

# SPEC_IMPORT_SPECS filters the OFFLINE run too (it used to be ignored, planning
# every spec — a "056 only" run would then have created ~1000 issues).
off1=$(SPEC_IMPORT_OFFLINE=1 SPEC_IMPORT_SPECS=026 SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" do_spl_spec_import_issues 2>&1) || true
[[ "$off1" == *"| 026 |"* && "$off1" != *"| 001 |"* ]] && pass "offline honours SPEC_IMPORT_SPECS" || { fail "offline SPEC_IMPORT_SPECS ignored"; printf '%s\n' "$off1" | sed -n 1,20p; }

# The same filter on the LIVE dry-run path (parse --only), where the plan.json
# is built: only the wanted spec's rows survive.
onlyj=$(python3 "$PY" parse --specs "$FIX" --only 026)
python3 - "$onlyj" <<'PY'
import json, sys
doc = json.loads(sys.argv[1])
specs = {s["spec"] for s in doc["specs"]}
items = {i["spec"] for i in doc["items"]}
if specs == {"026"} and items == {"026"} and doc["items"]:
    print("PASS: parse --only 026 keeps only 026")
    sys.exit(0)
print("FAIL: parse --only leaked", specs, items); sys.exit(1)
PY
[[ $? -eq 0 ]] && pass "live filter parse --only" || fail "live filter parse --only"

# SPEC_IMPORT_DOCS (CLE-77860): every other document of a spec dir becomes a
# "doc" issue under its epic (status done, label doc, split in parts when
# long), a doc-only spec gets an epic, the epic's description is the index,
# personal data is scrubbed, and a second reconcile changes nothing.
DOCFIX="$TEST_DIR/fixtures/spec-import-docs"
python3 - "$DOCFIX" <<PY
import importlib.util, json, sys, tempfile
from pathlib import Path
spec = importlib.util.spec_from_file_location("imp", "$PY")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
ok = True
def check(cond, good, bad):
    global ok
    if cond:
        print("PASS:", good)
    else:
        print("FAIL:", bad); ok = False
mod.REDACT[:] = ["devbox-user"]
plan = mod.parse_tree(Path(sys.argv[1]), docs=True)
items = {(i["spec"], i["id"]): i for i in plan["items"]}
docs = [i for i in plan["items"] if i["kind"] == "doc"]
check([i["id"] for i in docs if i["spec"] == "001"] == ["doc-spec.md", "doc-plan.md", "doc-contracts-api.md", "doc-restore.sh"],
      "docs: spec.md and plan.md first, then by path, tasks.md never a doc",
      [i["id"] for i in docs])
check(all(i["status"] == "done" and i["labels"] == ["doc"] for i in docs), "docs are done + label doc", docs)
sp = items[("001", "doc-spec.md")]
check(sp["title"] == "[001 doc-spec.md] spec.md - Feature Specification: Sample feature", "doc title", sp["title"])
check("The sample feature exists" in sp["description"] and "Source: fixtures/spec-import-docs/001-sample-feature/spec.md" in sp["description"],
      "doc description carries the text and its Source line", sp["description"])
check("first.last@" not in sp["description"] and "<EMAIL>" in sp["description"], "a first.last@ address is scrubbed", sp["description"])
check("ops@example.com" in sp["description"] and "sa-run@sample-dev.iam.gserviceaccount.com" in sp["description"],
      "role and service-account addresses are kept", sp["description"])
check("devbox-user" not in sp["description"] and "<REDACTED>" in sp["description"], "a --redact word is scrubbed", sp["description"])
sh = items[("001", "doc-restore.sh")]
check("\`\`\`bash\n#!/usr/bin/env bash" in sh["description"], "a script is filed fenced", sh["description"])
rows = {r["spec"]: r for r in plan["specs"]}
check(rows["002"]["parsed"] == 0 and rows["002"]["docs"] == 1, "doc-only spec counts its doc", rows["002"])
idx = rows["001"]["epic_description"]
check("[001 doc-contracts-api.md]" in idx and "**Tasks** - 2 issue(s)" in idx, "epic index lists docs + task count", idx)
src = "a" * 25 + "\n" + "b\n" * 30
cut = mod.split_parts(src, 20)
check("".join(cut) == src and all(len(c) <= 20 for c in cut) and cut[0] == "a" * 20 and cut[2].startswith("b"),
      "split_parts cuts at line boundaries (a long line hard), loses nothing", cut)
big = mod.split_parts("line\n" * 9000, mod.DOC_PART_MAX)
check(len(big) == 3 and all(len(b) <= mod.DOC_PART_MAX for b in big), "a long doc is split in parts", [len(b) for b in big])
# no tenant epic yet: both specs are MISSING (002 has docs only)
empty = {"result": {"epics": [], "issues": [], "labels": []}}
check(mod.missing_epics(plan, empty) == [("001", "Sample feature"), ("002", "Docs only")],
      "a doc-only spec gets an auto-epic", mod.missing_epics(plan, empty))
listed = {"result": {"issues": [
    {"key": "S-1", "title": "Spec 001 - Sample feature", "labels": ["epic"], "kind": "epic", "parent": "", "status": "wip", "description": ""},
    {"key": "S-2", "title": "Spec 002 - Docs only", "labels": ["epic"], "kind": "epic", "parent": "", "status": "eval", "description": ""},
], "labels": [{"id": "epic"}, {"id": "task"}]}}
with tempfile.TemporaryDirectory() as tmp:
    rec = mod.reconcile(plan, listed, Path(tmp) / "desc")
    ops = {(o["spec"], o["id"]): o for o in rec["ops"]}
    ep = ops[("001", "epic")]
    check(ep["action"] == "update" and ep["ref"] == "S-1" and ep["kind"] == "epic" and not ep["parent_key"],
          "an empty epic description is updated to the index", ep)
    check(ops[("002", "doc-spec.md")]["action"] == "create" and ops[("002", "doc-spec.md")]["parent_key"] == "S-2",
          "a doc is created under its spec epic", ops[("002", "doc-spec.md")])
    check("doc" in rec["needed_labels"], "label doc is registered", rec["needed_labels"])
    n = 100
    for o in rec["ops"]:
        body = open(o["description_path"], encoding="utf-8").read()
        if o["kind"] == "epic":
            next(i for i in listed["result"]["issues"] if i["key"] == o["ref"])["description"] = body
            continue
        n += 1
        listed["result"]["issues"].append({"key": f"S-{n}", "title": o["title"], "labels": o["labels"], "kind": "issue",
            "parent": o["parent_key"], "status": o["status"], "description": body})
    rec2 = mod.reconcile(plan, listed, Path(tmp) / "desc2")
    moved = [(o["spec"], o["id"], o["action"]) for o in rec2["ops"] if o["action"] != "skip"]
    check(not moved, "a second run changes 0 (docs, tasks and epic index)", moved)
    check("| docs |" in mod.report_md(rec2), "report has a docs column", mod.report_md(rec2)[:200])
mod.REDACT[:] = []
plain = mod.parse_tree(Path(sys.argv[1]))
check(not any(i["kind"] == "doc" for i in plain["items"]) and "epic_description" not in plain["specs"][0],
      "without --docs nothing changes", plain["specs"][0])
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "doc import" || fail "doc import"

offd=$(SPEC_IMPORT_OFFLINE=1 SPEC_IMPORT_DOCS=1 SPEC_DIR="$DOCFIX" PROJ_PATH="$PROJ_ROOT" do_spl_spec_import_issues 2>&1) || true
[[ "$offd" == *"| 002 | 0 | 0 | 0 | 1 |"* ]] && pass "offline SPEC_IMPORT_DOCS counts docs" || { fail "offline SPEC_IMPORT_DOCS"; printf '%s\n' "$offd" | sed -n 1,20p; }

# A planted first-set status name must fail the suite: the read-only issue list
# and the create/update calls speak the hub's set (eval|todo|wip|diss|...), so a
# legacy name (backlog/in_progress/in_review/canceled) in the action or emitted
# by the parser is a regression.
if grep -Eq 'ISSUE_STATUS=[^#]*\b(backlog|in_progress|in_review|canceled)\b' \
     "$PROJ_ROOT/src/bash/run/spl-spec-import-issues.func.sh"; then
  fail "action's ISSUE_STATUS carries a legacy status name"
else
  pass "action's ISSUE_STATUS is the hub's current set"
fi

# An empty ref must not shift the columns. Tab would collapse it; the
# action separates fields with a unit separator for that reason.
line=$(python3 -c 'import base64; t=base64.b64encode(b"Hello [001]").decode(); print("\x1f".join(["create","001/T001","","SPL-1","","done","task","/tmp/d.md","task",t]))')
IFS=$'\x1f' read -r action _ ref pkey pitem status _ _ kind title_b64 <<<"$line"
title=$(printf '%s\n' "$title_b64" | base64 -d)
if [[ "$action" == create && -z "$ref" && "$pkey" == SPL-1 && -z "$pitem" && "$status" == 'done' && "$kind" == task && "$title" == "Hello [001]" ]]; then
  pass "empty fields survive the row read"
else
  fail "row read shifted: action=$action ref=$ref pkey=$pkey pitem=$pitem status=$status title=$title"
fi

# The dry-run log names a report, then the function's RETURN trap removes the
# work directory that held it and stays set. After the call the logged path
# must exist, and no RETURN trap may remain. A caller-chosen SPEC_IMPORT_OUT
# is that path (kept as given, not a copy under the work directory).
spl_dry_run() { [[ "${DRY_RUN:-1}" == 1 ]]; }
do_spl_issue_list() {
  if [[ "${ISSUE_KIND:-}" == epic ]]; then
    printf '%s\n' '{"op":"list","result":{"epics":[{"key":"SPL-19","title":"Spec 001 - sample checklist"},{"key":"SPL-20","title":"Spec 026 - sample mixed"}],"issues":[{"key":"SPL-19","title":"Spec 001 - sample checklist","labels":["epic"],"parent":"","status":"wip"},{"key":"SPL-20","title":"Spec 026 - sample mixed","labels":["epic"],"parent":"","status":"wip"}],"labels":[{"id":"epic"},{"id":"task"}]}}'
  else
    printf '%s\n' '{"op":"list","result":{"issues":[],"labels":[]}}'
  fi
}
_b14_dry() {
  local outf="$1" kept="${2:-}" rc path
  trap - RETURN
  if [[ -n "$kept" ]]; then
    SPEC_IMPORT_OUT="$kept" SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" DRY_RUN=1 do_spl_spec_import_issues >"$outf" 2>&1
  else
    unset SPEC_IMPORT_OUT
    SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" DRY_RUN=1 do_spl_spec_import_issues >"$outf" 2>&1
  fi
  rc=$?
  path=$(grep 'Report:' "$outf" | tail -1 | sed 's/.*Report: //')
  printf '%s\n' "$rc"
  printf '%s\n' "$path"
  printf '%s\n' "$(trap -p RETURN)"
}
b14out="$FIX_TMP/b14.out"
{
  read -r b14rc
  read -r b14path
  read -r b14trap
} < <(_b14_dry "$b14out")
b14ok=1
b14why=""
if [[ "$b14rc" -ne 0 || -z "$b14path" || ! -s "$b14path" || -n "$b14trap" ]]; then
  b14ok=0
  b14why="default rc=$b14rc path=$b14path exists=$([[ -n "$b14path" && -f "$b14path" ]] && echo yes || echo no) trap=$b14trap"
fi
rm -f -- "$b14path"
b14kept="$FIX_TMP/kept-report.md"
{
  read -r b14rc
  read -r b14path
  read -r b14trap
} < <(_b14_dry "$b14out" "$b14kept")
if [[ "$b14rc" -ne 0 || "$b14path" != "$b14kept" || ! -s "$b14kept" || -n "$b14trap" ]]; then
  b14ok=0
  b14why="$b14why; SPEC_IMPORT_OUT rc=$b14rc path=$b14path trap=$b14trap"
fi
trap - RETURN
if [[ "$b14ok" -eq 1 ]]; then
  pass "logged report exists after return and the RETURN trap is reset"
else
  fail "logged report exists after return and the RETURN trap is reset ($b14why)"
fi

# SPL-3060: a spec epic the hub auto-closed (SPL-1729) when its spec-writing
# issue landed is archived, no list shows it, and the spec read MISSING before
# any build row was filed (SPL-3028, SPL-3030 on 2026-10-23). A spec that pins
# its epic ('epic SPL-n', any case) gets it reopened (unarchive, wip, comment)
# and the epics are re-listed. RED on master: no reopen, the spec stays MISSING.
PINFIX="$FIX_TMP/pinfix"
cp -r "$FIX" "$PINFIX"
printf '# Feature Specification: sample mixed\n\nIssues: SPL-21 (v0.1) and epic SPL-20.\n' >"$PINFIX/026-sample-mixed/spec.md"
SPEC_CALLS="$FIX_TMP/desk.calls"
do_spl_issue_list() {  # the epics list: SPL-20 only once it is reopened (unarchived)
  local e='{"key":"SPL-19","title":"Spec 001 - sample checklist","labels":["epic"],"parent":"","status":"wip","kind":"epic"}'
  grep -q '^unarchive --ref SPL-20' "$SPEC_CALLS" 2>/dev/null && e="$e"',{"key":"SPL-20","title":"Spec 026 - sample mixed","labels":["epic"],"parent":"","status":"wip","kind":"epic"}'
  printf '{"op":"list","result":{"epics":[%s],"issues":[%s],"labels":[{"id":"epic"}]}}\n' "$e" "$e"
}
spl_desk_issue_run() {  # the hub: SPL-20 is archived, auto_closed=$PIN_AUTO; writes are recorded
  echo "$*" >>"$SPEC_CALLS"
  [[ "$1" == get ]] && printf '{"op":"get","result":{"issue":{"key":"%s","status":"done","archived":true,"auto_closed":%s}}}\n' "$3" "${PIN_AUTO:-true}"
  return 0
}
pin_run() {  # DRY [PIN_AUTO]: the reopen step on the pinfix plan; prints its log, then the pinnedmissing rows after it
  local w="$FIX_TMP/pinwork"
  rm -rf "$w"; mkdir -p "$w"; : >"$SPEC_CALLS"
  python3 "$PY" parse --specs "$PINFIX" --out "$w/plan.json" >/dev/null
  _spl_spec_list_epics "$w" eval,done >/dev/null
  PIN_AUTO="${2:-true}" PROJ_PATH="$PROJ_ROOT" _spl_spec_reopen_auto_closed "$PY" "$w" eval,done "$1" 2>&1
  echo "rc=$?"
  python3 "$PY" pinnedmissing --plan "$w/plan.json" --list "$w/epics.out"
}
pinj=$(python3 "$PY" parse --specs "$PINFIX" --only 026)
[[ "$(jq -r '.specs[0].pinned' <<<"$pinj")" == SPL-20 ]] &&
  pass "a spec.md that names 'epic SPL-20' in lower case pins it" || fail "lower-case pin: $(jq -c '.specs' <<<"$pinj")"
out="$(pin_run 0)"
grep -qx 'unarchive --ref SPL-20' "$SPEC_CALLS" && grep -qx 'update --ref SPL-20 --status wip' "$SPEC_CALLS" &&
  grep -q '^comment --ref SPL-20 --body Reopened by do_spl_spec_import_issues: auto-closed (SPL-1729), and spec 026 pins it' "$SPEC_CALLS" &&
  grep -q 'OK epic SPL-20 of spec 026 reopened' <<<"$out" && grep -qx 'rc=0' <<<"$out" && ! grep -q $'^026\t' <<<"$out" &&
  pass "import: a pinned spec epic the hub auto-closed is reopened (unarchive, wip, comment) and listed again, not MISSING" ||
  fail "import auto-closed reopen: $out | $(cat "$SPEC_CALLS")"
out="$(pin_run 0 false)"
[[ "$(grep -vc '^get ' "$SPEC_CALLS")" == 0 ]] && grep -q $'^026\tSPL-20$' <<<"$out" && grep -qx 'rc=0' <<<"$out" &&
  pass "import control: an epic a person closed (archived, not auto_closed) is left closed, the spec stays MISSING" ||
  fail "import human close: $out | $(cat "$SPEC_CALLS")"
out="$(pin_run 1)"
[[ "$(grep -vc '^get ' "$SPEC_CALLS")" == 0 ]] && grep -q 'INFO DRY_RUN would reopen epic SPL-20 of spec 026' <<<"$out" &&
  pass "import dry run: says it would reopen the auto-closed epic, writes nothing" ||
  fail "import dry run reopen: $out | $(cat "$SPEC_CALLS")"

# Three refusals no case above pins (r38-03): (G) a dry run never creates an
# epic, even with SPEC_IMPORT_CREATE_EPIC=1; (N) bad arguments are refused
# before anything runs; (E) the offline report's exit code is the action's.
GAP_CALLS="$FIX_TMP/gap.calls"
: >"$GAP_CALLS"
do_spl_issue_list() {  # the epics list: only spec 001 has one, so spec 026 is MISSING
  local e='{"key":"SPL-19","title":"Spec 001 - sample checklist","labels":["epic"],"parent":"","status":"wip","kind":"epic"}'
  if [[ "${ISSUE_KIND:-}" == epic ]]; then
    printf '{"op":"list","result":{"epics":[%s],"issues":[%s],"labels":[{"id":"epic"}]}}\n' "$e" "$e"
  else
    printf '%s\n' '{"op":"list","result":{"issues":[],"labels":[]}}'
  fi
}
do_spl_issue_create() { echo "create ${ISSUE_TITLE:-}" >>"$GAP_CALLS"; }
out="$(SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" DRY_RUN=1 SPEC_IMPORT_CREATE_EPIC=1 SPEC_IMPORT_OUT="$FIX_TMP/gap-g.md" do_spl_spec_import_issues 2>&1)"
rc=$?
trap - RETURN
[[ "$rc" == 0 && ! -s "$GAP_CALLS" ]] && grep -q 'Spec 026' <<<"$out" &&
  pass "import dry run with SPEC_IMPORT_CREATE_EPIC=1 creates no epic, the report names the MISSING spec" ||
  fail "import dry run created an epic: rc=$rc calls=$(cat "$GAP_CALLS")"
out="$(SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" SPEC_IMPORT_OFFLINE=1 SPEC_IMPORT_INTERVAL=abc do_spl_spec_import_issues 2>&1)"
rc=$?
[[ "$rc" == 1 ]] && grep -qF "SPEC_IMPORT_INTERVAL must be seconds, got: 'abc'" <<<"$out" &&
  pass "import refuses a bad SPEC_IMPORT_INTERVAL before it runs anything" ||
  fail "import bad interval: rc=$rc out=$(tail -n 2 <<<"$out")"
GAP_PROJ="$FIX_TMP/gap-proj"
mkdir -p "$GAP_PROJ/src/bash/scripts"
printf 'import sys\nsys.exit(3)\n' >"$GAP_PROJ/src/bash/scripts/spec-import-issues.py"
SPEC_DIR="$FIX" PROJ_PATH="$GAP_PROJ" SPEC_IMPORT_OFFLINE=1 do_spl_spec_import_issues >/dev/null 2>&1
rc=$?
[[ "$rc" == 3 ]] &&
  pass "import offline: the report's exit code is the action's" ||
  fail "import offline exit code: rc=$rc, want 3"

# C126 (spec 153 3.22.5, row Q12): SPEC_IMPORT_PLAN files a signed plan's
# table rows as issues. A fixture plan of two rows, one already naming an
# SPL-n: a run files one issue, status eval, under the plan's epic, linking its
# discussion; a second run files none (even after the lane moved it to wip); a
# plan with no 'Epic:' line or no discussion is refused. RED on master: the
# plan's rows are not read (SPEC_IMPORT_PLAN is ignored, the spec tree is filed).
PLANFIX="$FIX_TMP/plan"
mkdir -p "$PLANFIX"
PLAN_TOPIC_ID=11111111-2222-4333-8444-555555555555
cat >"$PLANFIX/round-plan.md" <<EOF
# Sample build round (plan)

Epic: SPL-50
Spec: csi-spl-doc/specs/153-sample-tab
Topic: $PLAN_TOPIC_ID

## 3. The rows

| row | what is left to build | kind |
|---|---|---|
| Q1 | the \`bypass.tsv\` line \\| a pipe | \`simple_coding\`, class bug |
| Q2 | already filed as SPL-77 | \`complex_coding\` |

## 4. Files

| row | files |
|---|---|
| Q9 | not this table |
EOF
grep -v '^Epic:' "$PLANFIX/round-plan.md" >"$PLANFIX/no-epic.md"
grep -v '^Topic:' "$PLANFIX/round-plan.md" >"$PLANFIX/no-topic.md"

plj=$(python3 "$PY" plan --plan-file "$PLANFIX/round-plan.md" --table 'The rows' --root "$FIX_TMP")
python3 - "$plj" "$PY" "$FIX_TMP" <<'PY'
import importlib.util, json, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("imp", sys.argv[2])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
plan = json.loads(sys.argv[1])
ok = True
def check(cond, good, bad):
    global ok
    print("PASS:" if cond else "FAIL:", good if cond else f"{good}: {bad}")
    ok = ok and bool(cond)
items = plan["items"]
row = plan["specs"][0]
check([i["id"] for i in items] == ["Q1"], "C126: one of two rows is filed, the row naming SPL-77 is not", [i["id"] for i in items])
check(row["epic_fixed"] == "SPL-50" and row["already_filed"] == 1, "C126: the plan's epic and the already-filed count", row)
q1 = items[0] if items else {}
check(q1.get("status") == "eval" and q1.get("title", "").startswith("[153 Q1] the bypass.tsv line | a pipe"),
      "C126: status eval, title [NNN row] <what>, an escaped pipe kept in its cell", q1)
check(q1.get("labels") == ["task", "bug"], "C126: label task plus the row's stated class", q1.get("labels"))
d = q1.get("description", "")
check(d.startswith("## Source\n/t/11111111-2222-4333-8444-555555555555") and "Spec: csi-spl-doc/specs/153-sample-tab" in d
      and "plan/round-plan.md, table 'The rows', row Q1" in d and "Q9" not in d,
      "C126: the description links the discussion, names the spec and the row, reads only the named table", d)
listed = {"result": {"epics": [{"key": "SPL-50", "title": "Sample round epic"}],
    "issues": [{"key": "SPL-50", "title": "Sample round epic", "labels": ["epic"], "kind": "epic", "parent": "", "status": "wip"}],
    "labels": [{"id": "epic"}, {"id": "task"}, {"id": "bug"}]}}
check(mod.select_epic_refs(plan, listed) == ["SPL-50"], "C126: the child list is scoped to the plan's epic", mod.select_epic_refs(plan, listed))
rec = mod.reconcile(plan, listed, Path(sys.argv[3]) / "pdesc")
ops = rec["ops"]
check([(o["action"], o["parent_key"]) for o in ops] == [("create", "SPL-50")] and not rec["missing_epics"],
      "C126: the first run creates one, under the plan's epic", [(o["action"], o["parent_key"]) for o in ops])
listed["result"]["issues"].append({"key": "SPL-90", "title": ops[0]["title"], "labels": ["task", "bug"], "kind": "issue",
    "parent": "SPL-50", "status": "wip", "description": "the lane's own card"})
rec2 = mod.reconcile(plan, listed, Path(sys.argv[3]) / "pdesc2")
check([o["action"] for o in rec2["ops"]] == ["skip"], "C126: a second run files none and leaves the lane's wip issue as it is",
      [(o["action"], o["changes"]) for o in rec2["ops"]])
raise SystemExit(0 if ok else 1)
PY
[[ $? -eq 0 ]] && pass "plan import (C126)" || fail "plan import (C126)"

out=$(python3 "$PY" plan --plan-file "$PLANFIX/no-epic.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q "FATAL refused, nothing filed: .*no epic: add an 'Epic: SPL-<n>' line" <<<"$out" &&
  pass "C126: a plan with no Epic: line is refused" || fail "C126 no epic: rc=$rc $out"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/no-topic.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'no discussion' <<<"$out" &&
  pass "C126: a plan with no discussion is refused" || fail "C126 no discussion: rc=$rc $out"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/no-topic.md" --table 'The rows' --discussions "/t/$PLAN_TOPIC_ID" 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q "/t/$PLAN_TOPIC_ID" <<<"$out" &&
  pass "C126: ISSUE_DISCUSSIONS stands in for a plan with no Topic: line" || fail "C126 discussions arg: rc=$rc $out"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/round-plan.md" --table 'No such heading' 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q "no heading holds 'No such heading'" <<<"$out" &&
  pass "C126: a heading the plan lacks is refused" || fail "C126 heading: rc=$rc $out"

# The action end to end, live (DRY_RUN=0) on stubs: run 1 files one issue
# with status eval, parent the plan's epic and the plan's discussion; run 2,
# with that issue listed (moved to wip), files none.
PLAN_CALLS="$FIX_TMP/plan.calls"
PLAN_HUB="$FIX_TMP/plan.hub"
: >"$PLAN_CALLS"
: >"$PLAN_HUB"
spl_dry_run() { [[ "${DRY_RUN:-1}" == 1 ]]; }
spl_desk_issue() { return 0; }
spl_desk_issue_run() { return 0; }
do_spl_issue_list() {
  local e='{"key":"SPL-50","title":"Sample round epic","labels":["epic"],"parent":"","status":"wip","kind":"epic"}'
  if [[ "${ISSUE_KIND:-}" == epic ]]; then
    printf '{"op":"list","result":{"epics":[%s],"issues":[%s],"labels":[{"id":"epic"},{"id":"task"},{"id":"bug"}]}}\n' "$e" "$e"
  else
    printf '{"op":"list","result":{"issues":[%s],"labels":[]}}\n' "$(paste -sd, "$PLAN_HUB")"
  fi
}
do_spl_issue_create() {
  printf 'create|%s|%s|%s|%s\n' "$ISSUE_TITLE" "$ISSUE_STATUS" "$ISSUE_PARENT" "${ISSUE_DISCUSSIONS:-}" >>"$PLAN_CALLS"
  jq -cn --arg t "$ISSUE_TITLE" '{key:"SPL-90",title:$t,labels:["task","bug"],parent:"SPL-50",status:"wip",description:"card"}' >>"$PLAN_HUB"
  printf '{"op":"create","result":{"issue":{"key":"SPL-90"}}}\n'
}
do_spl_issue_update() { echo "update|${ISSUE_REF:-}" >>"$PLAN_CALLS"; }
plan_run() {
  SPEC_IMPORT_PLAN="$PLANFIX/round-plan.md" SPEC_IMPORT_PLAN_TABLE='The rows' SPEC_IMPORT_INTERVAL=0 \
    SPEC_IMPORT_OUT="$FIX_TMP/plan-report.md" SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" APP_PATH="$FIX_TMP" \
    DRY_RUN=0 do_spl_spec_import_issues 2>&1
}
out1=$(plan_run); rc1=$?
trap - RETURN
calls1=$(cat "$PLAN_CALLS")
out2=$(plan_run); rc2=$?
trap - RETURN
calls2=$(cat "$PLAN_CALLS")
[[ $rc1 == 0 && "$calls1" == "create|[153 Q1] the bypass.tsv line | a pipe|eval|SPL-50|$PLAN_TOPIC_ID" ]] &&
  pass "C126 action: run 1 files one issue, status eval, under the plan's epic, linking its discussion" ||
  fail "C126 action run 1: rc=$rc1 calls=$calls1 | $(tail -n 3 <<<"$out1")"
[[ $rc2 == 0 && "$calls2" == "$calls1" ]] && grep -q 'Plan rows that already name an SPL-n, not filed: 1' <<<"$out2" &&
  pass "C126 action: run 2 files none" || fail "C126 action run 2: rc=$rc2 calls=$calls2 | $(tail -n 3 <<<"$out2")"
out=$(SPEC_IMPORT_PLAN="$PLANFIX/no-epic.md" SPEC_IMPORT_PLAN_TABLE='The rows' SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" DRY_RUN=0 do_spl_spec_import_issues 2>&1); rc=$?
trap - RETURN
[[ $rc != 0 && "$(cat "$PLAN_CALLS")" == "$calls1" ]] && grep -q 'no epic' <<<"$out" &&
  pass "C126 action: a plan with no epic is refused, nothing filed" || fail "C126 action no epic: rc=$rc $out"
out=$(SPEC_IMPORT_PLAN="$PLANFIX/round-plan.md" SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" SPEC_IMPORT_OFFLINE=1 do_spl_spec_import_issues 2>&1); rc=$?
[[ $rc == 1 ]] && grep -q 'SPEC_IMPORT_PLAN needs SPEC_IMPORT_PLAN_TABLE' <<<"$out" &&
  pass "C126 action: SPEC_IMPORT_PLAN without a table heading is refused" || fail "C126 action no table: rc=$rc $out"
out=$(SPEC_IMPORT_PLAN="$PLANFIX/round-plan.md" SPEC_IMPORT_PLAN_TABLE='The rows' SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" SPEC_IMPORT_OFFLINE=1 do_spl_spec_import_issues 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q '^| 153 | 1 | 1 | 0 | 0 | 1 |' <<<"$out" && grep -q '\[153 Q1\]' <<<"$out" &&
  pass "C126 action: the offline report reads the plan's table" || fail "C126 action offline: rc=$rc $out"

# C126 follow-up (R7 notes N1, N3 on a1a16ddd7). N1: the spec number comes
# from the plan's 'Spec:' line, not from the first specs/NNN- path in the
# text. N3: a heading with no table under it, a heading that appears twice
# (the first wins, and with no table there it is refused, never a fall-through
# to the second), and an action run with no discussion are all refused,
# nothing filed.
sed 's#^\# Sample build round (plan)#\# Sample build round, after csi-spl-doc/specs/186-other-spec (plan)#' \
  "$PLANFIX/round-plan.md" >"$PLANFIX/spec-line.md"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/spec-line.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 0 ]] && [[ "$(jq -r '.items[0].title' <<<"$out")" == "[153 Q1] "* ]] &&
  pass "C126 N1: the Spec: line names the spec, not an earlier specs/NNN- path" || fail "C126 N1: rc=$rc $out"
# W1 (delta R7 on d3e1345c4): a title that starts with the word Spec is not
# the 'Spec:' line; a specs/NNN- path cited before that line must not win.
printf '# Spec 153 build round (plan)\n\nReuses csi-spl-doc/specs/186-other-spec row M3.\n\nEpic: SPL-50\nSpec: csi-spl-doc/specs/153-sample-tab\nTopic: %s\n\n## The rows\n\n| row | what |\n|---|---|\n| Q1 | x |\n' \
  "$PLAN_TOPIC_ID" >"$PLANFIX/spec-title.md"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/spec-title.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 0 ]] && [[ "$(jq -r '.items[0].title' <<<"$out")" == "[153 Q1] x" ]] &&
  pass "C126 W1: a title starting with Spec does not stand in for the Spec: line" || fail "C126 W1: rc=$rc $out"
printf '# P\n\nEpic: SPL-50\nSpec: csi-spl-doc/specs/153-sample-tab\nTopic: %s\n\n## The rows\n\nno table here\n\n## Later\n\n| row | what |\n|---|---|\n| Q1 | x |\n' \
  "$PLAN_TOPIC_ID" >"$PLANFIX/no-table.md"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/no-table.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q "no table with rows under the heading 'The rows'" <<<"$out" &&
  pass "C126 N3: a heading with no table under it is refused" || fail "C126 N3 no table: rc=$rc $out"
printf '# P\n\nEpic: SPL-50\nSpec: csi-spl-doc/specs/153-sample-tab\nTopic: %s\n\n## The rows\n\nnone yet\n\n## The rows\n\n| row | what |\n|---|---|\n| Q1 | x |\n' \
  "$PLAN_TOPIC_ID" >"$PLANFIX/twice.md"
out=$(python3 "$PY" plan --plan-file "$PLANFIX/twice.md" --table 'The rows' 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'no table with rows' <<<"$out" &&
  pass "C126 N3: a heading twice: the first wins, no table there is refused, no fall-through" || fail "C126 N3 twice: rc=$rc $out"
: >"$PLAN_CALLS"
out=$(unset ISSUE_DISCUSSIONS; SPEC_IMPORT_PLAN="$PLANFIX/no-topic.md" SPEC_IMPORT_PLAN_TABLE='The rows' SPEC_DIR="$FIX" PROJ_PATH="$PROJ_ROOT" DRY_RUN=0 do_spl_spec_import_issues 2>&1); rc=$?
trap - RETURN
[[ $rc != 0 && ! -s "$PLAN_CALLS" ]] && grep -q 'no discussion' <<<"$out" &&
  pass "C126 N3 action: a plan with no discussion is refused, nothing filed" || fail "C126 N3 action no discussion: rc=$rc $out | $(cat "$PLAN_CALLS")"

# SPL-8203: a created task row carries the required Context / Why value
# (ISSUE_CONTEXT, which do_spl_issue_create sends as --context); an update sets none, so
# an issue already filed is not rewritten; an epic needs none. RED with the
# _spl_spec_attrs_env call removed from _spl_spec_apply_row.
ATTR_WORK="$FIX_TMP/attrs"; mkdir -p "$ATTR_WORK"; : >"$ATTR_WORK/keys.tsv"; : >"$ATTR_WORK/desc.md"
do_spl_issue_create() { printf 'create|%s\n' "${ISSUE_CONTEXT:-<none>}" >>"$ATTR_WORK/calls"; printf '{"op":"create","result":{"issue":{"key":"SPL-91"}}}\n'; }
do_spl_issue_update() { printf 'update|%s\n' "${ISSUE_CONTEXT:-<none>}" >>"$ATTR_WORK/calls"; printf '{"op":"update","result":{"issue":{"key":"SPL-91"}}}\n'; }
_spl_spec_reply_key() { echo SPL-91; }
attr_row() { printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s' "$1" 135-work-process/T001 "$2" SPL-50 '' todo task "$ATTR_WORK/desc.md" "$3" "$(printf 't' | base64)"; }
: >"$ATTR_WORK/calls"
_spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)" >/dev/null 2>&1
_spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row update SPL-91 task)" >/dev/null 2>&1
_spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' epic)" >/dev/null 2>&1
[[ "$(sed -n 1p "$ATTR_WORK/calls")" == 'create|a task of spec 135-work-process under epic SPL-50, imported from its tasks.md (do_spl_spec_import_issues); the why is the spec'"'"'s' ]] &&
  pass "SPL-8203: a created task row carries ISSUE_CONTEXT (its Context / Why value)" || fail "attrs create: $(cat "$ATTR_WORK/calls")"
[[ "$(sed -n 2p "$ATTR_WORK/calls")" == 'update|<none>' && "$(sed -n 3p "$ATTR_WORK/calls")" == 'create|<none>' ]] &&
  pass "SPL-8203: an update and an epic carry none (nothing already filed is rewritten)" || fail "attrs update/epic: $(cat "$ATTR_WORK/calls")"
# SPL-8204: the created task row carries ISSUE_SCOPE too. RED without it in _spl_spec_attrs_env.
do_spl_issue_create() { printf 'create|%s\n' "${ISSUE_SCOPE:-<none>}" >>"$ATTR_WORK/scope"; printf '{"op":"create","result":{"issue":{"key":"SPL-91"}}}\n'; }
: >"$ATTR_WORK/scope"
_spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)" >/dev/null 2>&1
[[ "$(sed -n 1p "$ATTR_WORK/scope")" == 'create|in scope: this task'"'"'s line of 135-work-process/tasks.md; out of scope: the spec'"'"'s other tasks, each its own issue' ]] &&
  pass "SPL-8204: a created task row carries ISSUE_SCOPE (its Scope & Non-Goals value)" || fail "scope create: $(cat "$ATTR_WORK/scope")"
# SPL-8205: and ISSUE_ACCEPTANCE. RED without it in _spl_spec_attrs_env.
do_spl_issue_create() { printf 'create|%s\n' "${ISSUE_ACCEPTANCE:-<none>}" >>"$ATTR_WORK/accept"; printf '{"op":"create","result":{"issue":{"key":"SPL-92"}}}\n'; }
: >"$ATTR_WORK/accept"
_spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)" >/dev/null 2>&1
[[ "$(sed -n 1p "$ATTR_WORK/accept")" == 'create|this task'"'"'s line of 135-work-process/tasks.md is done as written there and ticked' ]] &&
  pass "SPL-8205: a created task row carries ISSUE_ACCEPTANCE (its Acceptance Criteria value)" || fail "accept create: $(cat "$ATTR_WORK/accept")"
# SPL-8206: and ISSUE_ANCHOR, with the discussion when the run names one. RED without it in _spl_spec_attrs_env.
do_spl_issue_create() { printf 'create|%s\n' "${ISSUE_ANCHOR:-<none>}" >>"$ATTR_WORK/anchor"; printf '{"op":"create","result":{"issue":{"key":"SPL-93"}}}\n'; }
: >"$ATTR_WORK/anchor"
ISSUE_DISCUSSIONS=/t/5ea2e615 _spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)" >/dev/null 2>&1
ISSUE_DISCUSSIONS='' _spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)" >/dev/null 2>&1
[[ "$(cat "$ATTR_WORK/anchor")" == $'create|epic SPL-50, spec csi-spl-doc/specs/135-work-process, discussion /t/5ea2e615\ncreate|epic SPL-50, spec csi-spl-doc/specs/135-work-process' ]] &&
  pass "SPL-8206: a created task row carries ISSUE_ANCHOR (its Traceability anchor value)" || fail "anchor create: $(cat "$ATTR_WORK/anchor")"
# SPL-8207: and ISSUE_TYPE_PRIO, from the row's labels. RED without it in _spl_spec_attrs_env.
for l in task bug,task refactor debug; do
  (_spl_spec_attrs_env task "$l" SPL-50 135-work-process; printf '%s|%s\n' "$l" "${ISSUE_TYPE_PRIO:-<none>}")
done >"$ATTR_WORK/type"
d='(the default; a priority set on the discussion wins)'
[[ "$(cat "$ATTR_WORK/type")" == "task|Feature, prio 5 $d"$'\n'"bug,task|Bug, prio 2 $d"$'\n'"refactor|Chore, prio 2 $d"$'\n'"debug|Feature, prio 5 $d" ]] &&
  pass "SPL-8207: a created row carries ISSUE_TYPE_PRIO from its labels (its Type & Priority value)" || fail "type create: $(cat "$ATTR_WORK/type")"

# SPL-9355: through the real do_spl_issue_create the five are flags, the
# description is sent as given; an update sends none. RED on the code before
# it: the lines are in the description.
printf 'the task card\n' >"$ATTR_WORK/desc.md"; : >"$ATTR_WORK/sent"; : >"$ATTR_WORK/sent-desc"
(
  # shellcheck source=../../../lib/bash/funcs/spl-desk-issue.func.sh
  . "$PROJ_ROOT/lib/bash/funcs/spl-desk-issue.func.sh"
  . "$PROJ_ROOT/src/bash/run/spl-issue-create.func.sh"
  . "$PROJ_ROOT/src/bash/run/spl-issue-update.func.sh"
  spl_issue_create_epic_spec() { :; }
  spl_desk_issue() {
    local p='' x
    for x in "$@"; do [[ "$p" == --description-file ]] && cat "$x" >>"$ATTR_WORK/sent-desc"; p="$x"; done
    { printf '%s|' "$@"; echo; } >>"$ATTR_WORK/sent"
  }
  export ISSUE_DISCUSSIONS=/t/5ea2e615
  _spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row create '' task)"
  _spl_spec_apply_row "$ATTR_WORK" 0 "$(attr_row update SPL-91 task)"
) >/dev/null 2>&1
grep -qE '^create\|.*\|--context\|a task of spec .*\|--scope\|in scope: .*\|--acceptance\|this task.*\|--anchor\|epic SPL-50, .*\|--type\|Feature\|$' "$ATTR_WORK/sent" &&
  ! grep -qE '^update\|.*--(context|scope|acceptance|anchor|type)\|' "$ATTR_WORK/sent" && [[ "$(grep -c '^update|' "$ATTR_WORK/sent")" == 1 ]] &&
  [[ "$(cat "$ATTR_WORK/sent-desc")" == $'the task card\nthe task card' ]] &&
  pass "SPL-9355: a created row sends the attributes as flags, its description has no line; an update sends none" || fail "attrs flags: $(cat "$ATTR_WORK/sent" "$ATTR_WORK/sent-desc")"

echo "=== $([[ $fails -eq 0 ]] && echo 'spec-import-issues: ALL PASS' || echo "$fails FAILED")"
[[ $fails -eq 0 ]]
