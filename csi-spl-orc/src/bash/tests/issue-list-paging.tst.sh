#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: issue list reads page at most 100 rows so no hub reply crosses the
# CLI's 1 MiB WebSocket frame cap (SPL-9290; internal/hubclient maxFrameBytes).
# On prd t1, 500 open issues reached 1,180,408 bytes (> 1 MiB) and closed the
# socket ("hub unreachable: socket closed"). The stub hub below closes the
# socket on any answer over 1000 rows OR over 1,048,576 bytes (1 MiB).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-issue-list spl-lane-issue spl-reflection-gather spl-desk-up"
fails=0

mkdir -p "$T/state/dev/desk/t1/box-desk/spool/CLE-00"
# fakeissue: `spool issue list --as A [--limit N] [--cursor C] ...` over
# FAKE_ROWS issues SPL-1..SPL-<n>. No --limit is the whole list, as on the hub;
# FAKE_PAD_BYTES pads each issue so 500 rows exceed 1 MiB while 100 fit under it.
cat >"$T/fakeissue" <<'FAKE'
#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ["FAKE_LOG"], "a", encoding="utf-8") as log:
    log.write("|".join(args) + "|\n")
opt = {args[i]: args[i + 1] for i in range(len(args) - 1) if args[i].startswith("--")}
rows = int(os.environ["FAKE_ROWS"])
pad = "x" * int(os.environ.get("FAKE_PAD_BYTES", "0"))
start = int(opt.get("--cursor", "0"))
end = min(rows, start + int(opt["--limit"])) if "--limit" in opt else rows
if end - start > 1000:
    sys.stderr.write("spool: hub unreachable: socket closed\n")
    raise SystemExit(1)
issues = [{"key": "SPL-%d" % n, "number": n, "status": "done", "description": pad} for n in range(start + 1, end + 1)]
payload = json.dumps({"issues": issues, "next_cursor": str(end) if end < rows else "", "total": rows})
if len(payload.encode("utf-8")) > 1048576:
    sys.stderr.write("spool: hub unreachable: socket closed\n")
    raise SystemExit(1)
print(payload)
FAKE
chmod +x "$T/fakeissue"
ISS='spl_host_spool() { SPL_SPOOL="$FAKE"; }; '
base=(FAKE="$T/fakeissue" FAKE_LOG="$T/issue.log" TENANT_ID=t1 DESK_AGENT=CLE-00 ISSUE_ASSIGNEE= ISSUE_STATUS=done)

# count FILE ROWS: "<rows> <unique keys> <in order 0|1> <next_cursor>" of the
# one JSON document do_spl_issue_list printed.
count() {
  python3 - "$1" "$2" <<'PY'
import json, sys
docs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.startswith("{")]
res = docs[-1]["result"] if docs else {}
keys = [i["key"] for i in res.get("issues", [])]
want = ["SPL-%d" % n for n in range(1, int(sys.argv[2]) + 1)]
print(len(keys), len(set(keys)), int(keys == want), res.get("next_cursor", "-") or "empty")
PY
}

# list ROWS LIMIT PAGES [PAD]: the default page (LIMIT '') or ISSUE_LIMIT=LIMIT
# reads all ROWS in PAGES list calls, each carrying --limit <= 100.
list() {
  local rows="$1" lim="$2" pages="$3" pad="${4:-0}" rc got calls
  local -a extra=()
  [[ -n "$lim" ]] && extra=(ISSUE_LIMIT="$lim")
  : >"$T/issue.log"
  SNIPPET="${ISS}do_spl_issue_list" in_orc "${base[@]}" "${extra[@]}" FAKE_ROWS="$rows" FAKE_PAD_BYTES="$pad" DRY_RUN=0 >"$T/o" 2>&1
  rc=$?
  got=$(count "$T/o" "$rows" 2>&1)
  calls=$(grep -c '^issue|list|' "$T/issue.log")
  [[ $rc -eq 0 && "$got" == "$rows $rows 1 empty" && "$calls" -eq "$pages" ]] &&
    [[ "$(grep -c '|--limit|' "$T/issue.log")" -eq "$pages" ]] &&
    pass "$rows issues (pad ${pad}B), page ${lim:-default}: $pages list calls, $rows rows, $rows unique keys, in order" ||
    fail "$rows issues (pad ${pad}B), page ${lim:-default} (rc=$rc, rows/unique/order/cursor '$got', calls $calls): $(tail -3 "$T/o")"
}

list 1205 "" 13
list 1205 500 13
list 125 50 3
list 1001 "" 11
list 1000 "" 10

# 1 MiB frame cap: 550 issues * ~2400 B (~1.2 MiB per 500-row page, < 260 KiB per 100-row page).
list 550 500 6 2400

# spl_issue_list_fetch with --limit 500, --limit=500, and no --limit all cap at 100.
for flag in "--limit 500" "--limit=500" ""; do
  : >"$T/issue.log"
  SNIPPET="${ISS}spl_issue_list_fetch --status done $flag" in_orc "${base[@]}" FAKE_ROWS=550 FAKE_PAD_BYTES=2400 >"$T/o" 2>&1
  rc=$?
  got=$(count "$T/o" 550 2>&1)
  calls=$(grep -c '^issue|list|' "$T/issue.log")
  [[ $rc -eq 0 && "$got" == "550 550 1 empty" && "$calls" -eq 6 ]] &&
    grep -q '|--limit|100|' "$T/issue.log" &&
    pass "spl_issue_list_fetch (${flag:-no --limit}) over 1 MiB list: 6 pages of <=100, all 550 rows" ||
    fail "spl_issue_list_fetch (${flag:-no --limit}) (rc=$rc, got '$got', calls $calls): $(tail -3 "$T/o")"
done

# spl_lane_issue_guard epic lookup on a >1 MiB list stays under 1 MiB.
mkdir -p "$T/specs/repo/csi-spl-doc/specs/077-plain"
printf '# Spec 077\n' >"$T/specs/repo/csi-spl-doc/specs/077-plain/spec.md"
git -C "$T/specs/repo" init -q -b master
git -C "$T/specs/repo" add -A
git -C "$T/specs/repo" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m specs
git -C "$T/specs/repo" update-ref refs/remotes/origin/master HEAD
: >"$T/issue.log"
SNIPPET="${ISS}"'source "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"
SLI_DRY=0 spl_lane_issue_guard csi-spl-doc/specs/077-plain ""' \
  in_orc "${base[@]}" LI_SPEC_REPO="$T/specs/repo" FAKE_ROWS=550 FAKE_PAD_BYTES=2400 >"$T/o" 2>&1
rc=$?
calls=$(grep -c '^issue|list|' "$T/issue.log")
[[ $rc -ne 0 && "$calls" -eq 6 ]] && grep -q 'has no epic titled' "$T/o" &&
  pass "spl_lane_issue_guard paged 550 padded rows across 6 calls under 1 MiB" ||
  fail "spl_lane_issue_guard (rc=$rc, calls $calls): $(tail -3 "$T/o")"

# spl_reflection_ended_read reads every page, each under 1 MiB (its stop: spl-reflection-gather.tst.sh 15c).
: >"$T/issue.log"
SNIPPET="${ISS}"'do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }; spl_reflection_ended_read 2026-01-14T19:30:00Z' \
  in_orc "${base[@]}" FAKE_ROWS=550 FAKE_PAD_BYTES=2400 >"$T/o" 2>&1
rc=$?
got=$(count "$T/o" 550 2>&1)
calls=$(grep -c '^issue|list|' "$T/issue.log")
[[ $rc -eq 0 && "$got" == "550 550 1 empty" && "$calls" -eq 6 ]] &&
  pass "spl_reflection_ended_read: 6 pages of 100 under 1 MiB, all 550 rows" ||
  fail "spl_reflection_ended_read (rc=$rc, got '$got', calls $calls): $(tail -3 "$T/o")"

# Control: the same stub refuses an unpaged read and a 500-row padded page (> 1 MiB).
: >"$T/issue.log"
SNIPPET="${ISS}spl_desk_issue_run list --status done" in_orc "${base[@]}" FAKE_ROWS=1205 >"$T/o" 2>&1
rc=$?
[[ $rc -ne 0 ]] && grep -q 'socket closed' "$T/o" && ! grep -q '|--limit|' "$T/issue.log" &&
  pass "control: one unpaged read of 1205 issues closes the stub socket" ||
  fail "control unpaged (rc=$rc): the stub let an unpaged 1205-row read through: $(tail -3 "$T/o")"

: >"$T/issue.log"
SNIPPET="${ISS}spl_desk_issue_run list --status done --limit 500" in_orc "${base[@]}" FAKE_ROWS=550 FAKE_PAD_BYTES=2400 >"$T/o" 2>&1
rc=$?
[[ $rc -ne 0 ]] && grep -q 'socket closed' "$T/o" &&
  pass "control: one 500-row padded page (> 1 MiB) closes the stub socket" ||
  fail "control 500-row 1 MiB (rc=$rc): $(tail -3 "$T/o")"

echo "issue-list-paging: $fails failure(s)"
(( fails == 0 ))
