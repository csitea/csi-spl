#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_brief_header_check (spec 193 4.7 O3, row B7) and its wiring
#          into spl_spawn_q_enqueue, plus spec 193's join.py window start.
#   1. RED CONTROL: a brief with all five header lines passes (rc 0, OK); the
#      same brief with none of them is refused, rc 1, ONE FATAL line naming
#      Issue, Epic, Spec, Kind and Topic
#   2. each field missing alone is refused and named alone
#   3. the kinds come from the cnf, never a fixed list: a fixture cnf with
#      kinds alpha and beta passes Kind: alpha and refuses Kind: tests; a cnf
#      with no agent_split_by_kind fails closed
#   4. the accepted forms: Issue-Note:, "the spawn files it", Discussion:
#      for Topic:, bold **Kind:**, a dispatch-<topic8> topic
#   5. malformed values are named as malformed (Epic: soon, Spec: TBD)
#   6. BRIEF_SLUG finds the brief as the placer does; an unknown slug refuses
#   7. BRIEF_HEADER_QUEUE=1 over a fixture queue: one line per row and the
#      TOTAL (rows, would_refuse, no_brief, ok), rc 0
#   8. the enqueue wiring: spl_spawn_q_enqueue calls spl_spawn_q_enqueue_header
#      inside its SPAWN_PLACE block; warn (default) queues with one WARN,
#      refuse refuses with "ask not queued", off is silent, a bad mode refuses
#   9. join.py: the 2-arg output on a fixture is byte-identical to the
#      9af22344e baseline (a golden sha256); the 3rd arg [window start]
#      keeps only lanes in [S, E)
#      and prints window_start; a start after the end is refused
#  10. Blocker: (SPL-7709): `Blocker: <why>` and bold `**Blocker:** <why>`
#      pass; an empty `Blocker:` is refused and named; a Blocker: line below
#      the first "## " heading is not a header line (passes); a tab-only
#      `Blocker:<TAB>` is empty, tabs around <why> are trimmed (SPL-7716)
#  11. spec 208 1.2 (SPL-9259), the coding contract: Inputs, Outputs, Edge
#      cases, Touched modules, Red test as a section, a bold or list line, a
#      numbered heading; RED CONTROL: refuse names all five on a brief with
#      none; each one missing alone is named alone; empty, TBD, none, n/a, a
#      <placeholder> are missing, "none (<why>)" is not; a docs kind and the
#      exempt slugs are not checked; no cnf brief_contract = no check
#  12. the template's placeholders count as missing, the filled template
#      passes; the real cnf starts in warn for the three coding kinds;
#      the O3 doc and the verdict line point to the template
#  13. a brief written by the auto lander passes under refuse (control: the
#      same text under a hand slug is held); every code-written slug form
#      is exempt in the real cnf
#  14. the enqueue: warn queues with one WARN, refuse refuses the NEW row,
#      SPAWN_HEADER_CHECK=refuse does not flip it, off skips it; the placer
#      never reads it
#  15. BRIEF_HEADER_QUEUE=1 counts no_contract
#  16. spec 157 J7.1 (SPL-9995), the text: RED CONTROL per refusal (short body,
#      no task, credential path, private + push, no NOT-touch, no Done), each
#      named alone; the false alarms pass; exempt slugs; the switch; the enqueue
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1" "no '$2' in: $3"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/briefs"
CNF="$T/all.env.yaml"
cat >"$CNF" <<'EOF'
env:
  box:
    agent_split_by_kind:
      alpha:          { claude: 100, backup: agy }
      beta:           { agy: 100, backup: claude }
EOF
U=7c0de153-0000-4000-8000-000000001930
FULL=$'# Lane brief: x\n\nIssue: SPL-11\nEpic: SPL-2\nSpec: csi-spl-doc/specs/193-skills-per-agent-kind\nKind: alpha\nTopic: '"$U"$'\n\nDo x.'
brief() { printf '%s\n' "$2" >"$T/briefs/$1.md"; }
drop() { grep -v "^$1:" <<<"$FULL"; }

run_chk() {  # extra env...
  (cd "$PROJ_ROOT" && env BRIEF_HEADER_CNF="$CNF" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPOOL_ROOT="$T" \
    RUN_STDOUT_IS_DATA=1 "$@" ./run -a do_spl_brief_header_check 2>&1)
}

# 1. RED CONTROL
brief full "$FULL"
out="$(run_chk BRIEF_FILE="$T/briefs/full.md")"; rc=$?
[[ $rc == 0 ]] && has "1. the full brief passes" "OK brief" "$out" || fail "1. full brief rc $rc" "$out"
brief none $'# Lane brief: none\n\nDo x.'
out="$(run_chk BRIEF_FILE="$T/briefs/none.md")"; rc=$?
n="$(grep -c 'FATAL brief header refused' <<<"$out")"
if [[ $rc == 1 && $n == 1 ]] && grep -q 'FATAL.*Issue: missing.*Epic: missing.*Spec: missing.*Kind: missing.*Topic: missing' <<<"$out"; then
  pass "1. RED CONTROL: a brief with no header lines is refused, one FATAL naming all five"
else fail "1. empty brief: rc $rc, FATAL lines $n" "$out"; fi

# 2. each field alone
for f in Issue Epic Spec Kind Topic; do
  brief "no-$f" "$(drop "$f")"
  out="$(run_chk BRIEF_FILE="$T/briefs/no-$f.md")"; rc=$?
  others="$(grep FATAL <<<"$out" | grep -oE '(Issue|Epic|Spec|Kind|Topic): (missing|malformed)' | cut -d: -f1 | paste -sd,)"
  [[ $rc == 1 && "$others" == "$f" ]] && pass "2. no $f: refused, naming $f only" || fail "2. no $f: rc $rc named '$others'" "$out"
done

# 3. kinds from the cnf
brief kind-tests "$(sed 's/^Kind: alpha$/Kind: tests/' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/kind-tests.md")"; rc=$?
[[ $rc == 1 ]] && has "3. Kind: tests is refused against a cnf of alpha, beta" "Kind: malformed 'tests' (want one of: alpha beta)" "$out" || fail "3. kind tests rc $rc" "$out"
printf 'env:\n  box: {}\n' >"$T/empty.yaml"
out="$(run_chk BRIEF_FILE="$T/briefs/full.md" BRIEF_HEADER_CNF="$T/empty.yaml")"; rc=$?
[[ $rc == 1 ]] && has "3. a cnf with no agent_split_by_kind fails closed" "Kind: cannot be checked" "$out" || fail "3. empty cnf rc $rc" "$out"
out="$(run_chk BRIEF_FILE="$T/briefs/full.md" BRIEF_HEADER_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"; rc=$?
[[ $rc == 1 ]] && has "3. the real cnf has no kind alpha" "Kind: malformed 'alpha'" "$out" || fail "3. real cnf rc $rc" "$out"

# 4. accepted forms
ALT=$'# Lane brief: alt\nIssue-Note: the spawn files this row\'s issue\n**Epic:** SPL-2\n- Spec: `csi-spl-doc/specs/193-skills-per-agent-kind`\n**Kind:** Beta\nDiscussion: topic '"$U"
brief alt "$ALT"
out="$(run_chk BRIEF_FILE="$T/briefs/alt.md")"; rc=$?
[[ $rc == 0 ]] && pass "4. Issue-Note:, bold Epic/Kind, list Spec, Discussion: topic <uuid> pass" || fail "4. alt rc $rc" "$out"
brief alt2 "$(grep -vE '^(Issue|Topic):' <<<"$FULL" | sed '1a The spawn files it.'; printf 'Topic: dispatch-7c0de153\n')"
out="$(run_chk BRIEF_FILE="$T/briefs/alt2.md")"; rc=$?
[[ $rc == 0 ]] && pass "4. 'the spawn files it' and Topic: dispatch-<topic8> pass" || fail "4. alt2 rc $rc" "$out"

# 5. malformed
brief bad "$(sed -e 's/^Epic: SPL-2$/Epic: soon/' -e 's/^Spec: .*/Spec: TBD/' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/bad.md")"; rc=$?
[[ $rc == 1 ]] && has "5. Epic: soon is malformed" "Epic: malformed 'soon'" "$out" && has "5. Spec: TBD is malformed" "Spec: malformed 'TBD'" "$out" || fail "5. rc $rc" "$out"

# 6. BRIEF_SLUG
out="$(run_chk BRIEF_SLUG=full)"; rc=$?
[[ $rc == 0 ]] && pass "6. BRIEF_SLUG=full finds briefs/full.md" || fail "6. slug rc $rc" "$out"
out="$(run_chk BRIEF_SLUG=nope)"; rc=$?
[[ $rc == 1 ]] && has "6. an unknown slug refuses" "no brief for slug 'nope'" "$out" || fail "6. unknown slug rc $rc" "$out"

# 7. queue mode
printf '[{"placement":"claude:full"},{"placement":"claude:none"},{"placement":"agy:gone"},{}]\n' >"$T/rows.json"
out="$(run_chk BRIEF_HEADER_QUEUE=1 BRIEF_HEADER_ROWS_FILE="$T/rows.json")"; rc=$?
[[ $rc == 0 ]] && has "7. queue: the TOTAL" $'TOTAL\trows=4\twould_refuse=1\tno_brief=2\tok=1' "$out" &&
  has "7. queue: the refused row is named" $'REFUSE\tclaude:none' "$out" || fail "7. queue rc $rc" "$out"

# 8. the enqueue wiring
body="$(cd "$PROJ_ROOT" && bash -c 'source src/bash/run/spl-spawn-enqueue.func.sh; declare -f spl_spawn_q_enqueue')"
if awk '/if \[\[ -n "\$place" \]\]/ { inb = 1 } inb && /li_brief_epic_spec/ { e = NR } inb && /spl_spawn_q_enqueue_header/ { h = NR } END { exit !(e && h && h > e) }' <<<"$body"; then
  pass "8. spl_spawn_q_enqueue calls spl_spawn_q_enqueue_header in its SPAWN_PLACE block, after li_brief_epic_spec"
else fail "8. no spl_spawn_q_enqueue_header call in spl_spawn_q_enqueue's SPAWN_PLACE block" "$(grep -n 'header\|epic_spec' <<<"$body")"; fi
hdr() {  # MODE BRIEF
  (cd "$PROJ_ROOT" && PROJ_PATH="$PROJ_ROOT" SPAWN_PLACE_CNF="$CNF" SPAWN_HEADER_CHECK="$1" bash -c '
    [[ -n "$SPAWN_HEADER_CHECK" ]] || unset SPAWN_HEADER_CHECK
    do_log() { printf "%s\n" "$*"; }
    source src/bash/run/spl-spawn-enqueue.func.sh; spl_spawn_q_enqueue_header "$0"' "$2" 2>&1)
}
out="$(hdr "" "$T/briefs/none.md")"; rc=$?
[[ $rc == 0 ]] && has "8. default warn: queued, one WARN" "WARN brief header (spec 193 O3, SPAWN_HEADER_CHECK=warn)" "$out" || fail "8. warn rc $rc" "$out"
out="$(hdr refuse "$T/briefs/none.md")"; rc=$?
[[ $rc == 1 ]] && has "8. refuse: not queued" "FATAL ask not queued, brief header (spec 193 O3)" "$out" || fail "8. refuse rc $rc" "$out"
out="$(hdr refuse "$T/briefs/full.md")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "8. refuse: a full brief queues, silent" || fail "8. refuse full rc $rc" "$out"
out="$(hdr off "$T/briefs/none.md")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "8. off: silent" || fail "8. off rc $rc" "$out"
out="$(hdr maybe "$T/briefs/none.md")"; rc=$?
[[ $rc == 1 ]] && has "8. a bad mode refuses" "SPAWN_HEADER_CHECK must be warn, refuse or off" "$out" || fail "8. bad mode rc $rc" "$out"

# 9. join.py. JOIN_BASE_SHA256 is the 2-arg output of join.py as of
# 9af22344e (the spec's v1.2, before the window start) on this fixture: a
# golden value, so the check needs no git history (a shallow CI clone).
JOIN_BASE_SHA256=eb940638a5a10fc8c922790f947d5b348d19629aafab8125fd7527c945096d4d
J="$APP_ROOT/csi-spl-doc/specs/193-skills-per-agent-kind"
mkdir -p "$T/j" "$T/raw" "$T/spawn/briefs"
cp "$J/join.py" "$J/fails-order.txt" "$T/j/"; : >"$T/j/labels.tsv"
{
  printf '2026-09-20T10:00:00Z\tSPAWNED\tb0\tx\tc-1 %%w claude early\n'
  printf '2026-10-01T10:00:00Z\tSPAWNED\tb1\tx\tc-2 %%w claude one\n'
  printf '2026-11-10T10:00:00Z\tSPAWNED\tb2\tx\ta-3 %%w agy two\n'
  printf '2026-11-20T10:00:00Z\tSPAWNED\tb3\tx\tc-4 %%w claude three\n'
} >"$T/spawn/serve.log"
printf '# one\nKind: tests\nIssue: SPL-1\n' >"$T/spawn/briefs/b1.md"
printf '# two\nKind: i18n\nIssue: SPL-2\n' >"$T/spawn/briefs/b2.md"
printf '# three\nKind: secret\n' >"$T/spawn/briefs/b3.md"
printf '3|three\n' >"$T/raw/titles.txt"
printf 'aaaa\t2026-10-02T10:00:00Z\t2026-10-02T11:00:00Z\tfeat(orc, SPL-1): x\x1e\x1f' >"$T/raw/commits.raw"
: >"$T/raw/tags.tsv"; : >"$T/raw/fails.txt"
printf '1|2026-10-01 09:00:00+00|done||7c0de153-0000-4000-8000-000000000001|\n' >"$T/raw/issues.txt"
printf '7c0de153-0000-4000-8000-000000000001|2026-10-01 08:00:00+00\n' >"$T/raw/owner_msgs.txt"
two="$(SPAWN_DIR="$T/spawn" python3 -I "$T/j/join.py" "$T/raw" 2026-11-24T11:25:00Z 2>&1)"; rc=$?
got="$(printf '%s\n' "$two" | sha256sum | cut -d' ' -f1)"
[[ $rc == 0 && "$got" == "$JOIN_BASE_SHA256" ]] && pass "9. join.py 2-arg output is byte-identical to the 9af22344e baseline (sha256 ${got:0:12})" ||
  fail "9. 2-arg output differs from the baseline (rc $rc, sha256 $got)" "$(head -c 400 <<<"$two")"
[[ "$(jq -c .lanes <<<"$two")" == 3 ]] && pass "9. the 2-arg run keeps START 2026-09-24 (3 lanes of 4)" || fail "9. 2-arg lanes" "$two"
out="$(SPAWN_DIR="$T/spawn" python3 -I "$T/j/join.py" "$T/raw" 2026-11-24T11:25:00Z 2026-11-01T00:00:00Z 2>&1)"; rc=$?
[[ $rc == 0 ]] && [[ "$(jq -c '[.lanes, .window_start, .labels, .lanes_by_kind]' <<<"$out" 2>/dev/null)" == '[2,"2026-11-01T00:00:00Z",[],{"i18n":1,"secret":1}]' ]] &&
  pass "9. join.py [S, E): 2 lanes of 4, window_start printed, labels skipped" || fail "9. 3-arg rc $rc" "$out"
out="$(SPAWN_DIR="$T/spawn" python3 -I "$T/j/join.py" "$T/raw" 2026-11-24T11:25:00Z 2026-12-01 2>&1)"; rc=$?
[[ $rc != 0 ]] && has "9. a start after the end is refused" "window start must be ISO UTC" "$out" || fail "9. bad start rc $rc" "$out"

# 10. Blocker: (SPL-7709)
brief blk "$FULL"$'\nBlocker: SPL-7641 lane cap holds every lane'
out="$(run_chk BRIEF_FILE="$T/briefs/blk.md")"; rc=$?
[[ $rc == 0 ]] && has "10. Blocker: <why> passes" "OK brief" "$out" || fail "10. Blocker: <why> rc $rc" "$out"
brief blkb "$(sed 's/^Kind: alpha$/Kind: alpha\n**Blocker:** throughput/' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/blkb.md")"; rc=$?
[[ $rc == 0 ]] && has "10. bold **Blocker:** <why> passes" "OK brief" "$out" || fail "10. bold Blocker rc $rc" "$out"
brief blke "$(sed 's/^Kind: alpha$/Kind: alpha\nBlocker:  /' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/blke.md")"; rc=$?
[[ $rc == 1 ]] && has "10. an empty Blocker: is refused" "Blocker: empty (want 'Blocker: <why>'" "$out" || fail "10. empty Blocker rc $rc" "$out"
brief blkt "$FULL"$'\nBlocker:\t'
out="$(run_chk BRIEF_FILE="$T/briefs/blkt.md")"; rc=$?
[[ $rc == 1 ]] && has "10. a tab-only Blocker:<TAB> is refused as empty (SPL-7716)" "Blocker: empty (want 'Blocker: <why>'" "$out" || fail "10. tab-only Blocker rc $rc" "$out"
brief blktw "$FULL"$'\nBlocker:\tthroughput\t'
out="$(run_chk BRIEF_FILE="$T/briefs/blktw.md")"; rc=$?
[[ $rc == 0 ]] && has "10. Blocker:<TAB><why><TAB> passes" "OK brief" "$out" || fail "10. tab Blocker why rc $rc" "$out"
r="$(cd "$PROJ_ROOT" && bash -c 'source src/bash/run/spl-work-windows.func.sh; spl_ww_blocker_r "$1"; printf %s "$REPLY"' _ "$T/briefs/blktw.md" 2>&1)"
[[ "$r" == throughput ]] && pass "10. spl_ww_blocker_r trims tabs around <why>" || fail "10. tab trim" "[$r]"
brief blkd "$FULL"$'\n\n## Notes\nBlocker:'
out="$(run_chk BRIEF_FILE="$T/briefs/blkd.md")"; rc=$?
[[ $rc == 0 ]] && has "10. an empty Blocker: below the first ## heading is no header line" "OK brief" "$out" || fail "10. body Blocker rc $rc" "$out"

# 11. the coding contract (spec 208 1.2, SPL-9259) --------------------------
CC="$T/contract.yaml"
cat >"$CC" <<'YAML'
env:
  box:
    agent_split_by_kind:
      alpha:          { claude: 100, backup: agy }
      beta:           { agy: 100, backup: claude }
    brief_contract:
      mode: warn
      kinds: [alpha]
      exempt_slugs: ['-review(er)?$', '-land(-[0-9a-f]{8})?$', '-takeover(-r[0-9]+)?$']
YAML
CON=$'\n## Inputs\nBRIEF_FILE, the cnf\n\n## Outputs\none line, rc 0 or 1\n\n**Edge cases:**\n- an empty brief\n\n- Touched modules: src/bash/run/x.func.sh\n\n### 3. Red test (fails on master)\nx.tst.sh case 1'
brief c-full "$FULL$CON"
brief c-none "$FULL"
cchk() { run_chk BRIEF_HEADER_CNF="$CC" "$@"; }
out="$(cchk BRIEF_FILE="$T/briefs/c-full.md")"; rc=$?
[[ $rc == 0 && "$out" != *"WARN brief contract"* ]] && pass "11. a coding brief with all five contract fields (section, bold + list, list item, numbered heading) passes, no WARN" || fail "11. full contract rc $rc" "$out"
out="$(cchk BRIEF_FILE="$T/briefs/c-none.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
[[ $rc == 1 ]] && has "11. RED CONTROL: refuse: no contract is refused, ONE line naming all five" "FATAL brief contract refused: brief $T/briefs/c-none.md: Contract: missing Inputs, Outputs, Edge cases, Touched modules, Red test" "$out" || fail "11. refuse rc $rc" "$out"
out="$(cchk BRIEF_FILE="$T/briefs/c-none.md")"; rc=$?
[[ $rc == 0 ]] && has "11. warn (the cnf default): passes with ONE WARN" "WARN brief contract (spec 208 1.2, mode warn)" "$out" || fail "11. warn rc $rc" "$out"
for f in Inputs Outputs "Edge cases" "Touched modules" "Red test"; do
  python3 - "$f" "$T/briefs/c-full.md" "$T/briefs/c-drop.md" <<'PY'
import re, sys
f, src, dst = sys.argv[1:]
s = open(src).read()
s = re.sub(r'(?mi)^(#+ (\d+\. )?%s.*\n.*\n|\*\*%s:\*\*\n- .*\n|- %s:.*\n)' % ((re.escape(f),) * 3), '', s)
open(dst, 'w').write(s)
PY
  out="$(cchk BRIEF_FILE="$T/briefs/c-drop.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
  [[ $rc == 1 && "$out" == *"Contract: missing $f (spec 208"* ]] && pass "11. no $f: refused, naming $f only" || fail "11. no $f rc $rc" "$out"
done
for v in "" "TBD" "none" "n/a" "<the paths>"; do
  brief c-blank "$FULL$(sed "s|^- Touched modules: .*|- Touched modules: $v|" <<<"$CON")"
  out="$(cchk BRIEF_FILE="$T/briefs/c-blank.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
  [[ $rc == 1 && "$out" == *"Contract: missing Touched modules (spec 208"* ]] && pass "11. Touched modules: '$v' counts as missing" || fail "11. blank '$v' rc $rc" "$out"
done
brief c-why "$FULL$(sed 's|^- Touched modules: .*|- Touched modules: none (a read-only check, no file changes)|' <<<"$CON")"
out="$(cchk BRIEF_FILE="$T/briefs/c-why.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
[[ $rc == 0 ]] && pass "11. 'none (<why>)' names why: passes" || fail "11. none why rc $rc" "$out"
brief c-beta "$(sed 's/^Kind: alpha$/Kind: beta/' <<<"$FULL")"
out="$(cchk BRIEF_FILE="$T/briefs/c-beta.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
[[ $rc == 0 && "$out" != *Contract* ]] && pass "11. a kind outside brief_contract.kinds (docs) is not checked" || fail "11. beta rc $rc" "$out"
for s in x-reviewer c001-spl12-land-0123abcd c001-x-takeover-r2; do
  brief "$s" "$FULL"
  out="$(cchk BRIEF_FILE="$T/briefs/$s.md" BRIEF_CONTRACT_CHECK=refuse)"; rc=$?
  [[ $rc == 0 && "$out" != *Contract* ]] && pass "11. slug $s is written by code: exempt" || fail "11. exempt $s rc $rc" "$out"
done
out="$(run_chk BRIEF_FILE="$T/briefs/c-none.md")"; rc=$?
[[ $rc == 0 && "$out" != *Contract* ]] && pass "11. a cnf with no brief_contract checks no contract" || fail "11. no brief_contract rc $rc" "$out"
out="$(cchk BRIEF_FILE="$T/briefs/c-none.md" BRIEF_CONTRACT_CHECK=maybe)"; rc=$?
[[ $rc == 1 ]] && has "11. a bad mode refuses" "must be warn, refuse or off, got 'maybe'" "$out" || fail "11. bad mode rc $rc" "$out"

# 12. the template and the real cnf -------------------------------------------
TPL="$PROJ_ROOT/src/bash/run/assets/spl-brief-header-check/coding-brief-template.md"
RC="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
ctr() { (cd "$PROJ_ROOT" && bash -c 'do_log() { echo "$*"; }; source src/bash/run/spl-brief-header-check.func.sh; spl_brief_contract_missing "$@"' _ "$@" 2>&1); }
sed 's/^Kind: .*/Kind: simple_coding/' "$TPL" >"$T/briefs/tpl.md"
out="$(BRIEF_CONTRACT_CHECK=refuse ctr "$T/briefs/tpl.md" "$RC")"; rc=$?; tplout="$out"
[[ $rc == 1 ]] && has "12. the unfilled template: its five <placeholders> are missing" "Contract: missing Inputs, Outputs, Edge cases, Touched modules, Red test" "$out" || fail "12. template rc $rc" "$out"
sed -E 's/^<(what|each|the paths|the test)[^>]*>$/filled/' "$T/briefs/tpl.md" >"$T/briefs/tpl-filled.md"
out="$(BRIEF_CONTRACT_CHECK=refuse ctr "$T/briefs/tpl-filled.md" "$RC")"; rc=$?
[[ $rc == 0 ]] && pass "12. the template filled in passes the real cnf" || fail "12. filled template rc $rc" "$out"
[[ "$(yq -r '.env.box.brief_contract.mode' "$RC")" == warn ]] && pass "12. the real cnf starts in warn (refuse is the holder's switch)" || fail "12. real cnf mode" "$(yq -r '.env.box.brief_contract' "$RC")"
[[ "$(yq -r '.env.box.brief_contract.kinds | join(" ")' "$RC")" == "simple_coding complex_coding tests" ]] && pass "12. the real cnf checks simple_coding, complex_coding and tests" || fail "12. real kinds" "$(yq -r '.env.box.brief_contract.kinds' "$RC")"
# the template names the owner-go line, and a brief that keeps its comment is not held by it (SPL-10218)
grep -q 'Needs-owner-go: <why>' "$TPL" && pass "12. the template names the Needs-owner-go: line" || fail "12. the template does not name Needs-owner-go:"
og() { (cd "$PROJ_ROOT" && bash -c 'source src/bash/run/spl-review-go.func.sh; _spl_review_go_owner_path() { return 1; }; _spl_review_go_owner_go "$1" c-002 . a b' _ "$1" 2>&1); }
out="$(og "$TPL")" && pass "12. RED CONTROL: a brief with the template's comment is not held for the owner" || fail "12. the template's own text holds the GO" "$out"
{ cat "$TPL"; echo 'Needs-owner-go: a sign-in change'; } >"$T/briefs/tpl-og.md"
out="$(og "$T/briefs/tpl-og.md")" && fail "12. a filled Needs-owner-go: line is not held" "$out" || has "12. the line, written in, holds" "says 'Needs-owner-go: a sign-in change'" "$out"
grep -q "csi-spl-orc/src/bash/run/assets/spl-brief-header-check/coding-brief-template.md" \
  "$APP_ROOT/csi-spl-doc/specs/193-skills-per-agent-kind/orchestration-actions.md" &&
  pass "12. the O3 doc (how a brief passes the check) points to the template" || fail "12. orchestration-actions.md has no template pointer"
[[ -f "$APP_ROOT/${TPL#"$APP_ROOT/"}" ]] && grep -qF "${TPL#"$APP_ROOT/"}" <<<"$tplout" &&
  pass "12. the verdict line names the template, a path that exists" || fail "12. verdict template path" "$tplout"

# 13. briefs written by code pass the real cnf --------------------------------
printf 'Epic: SPL-2\nSpec: csi-spl-doc/specs/193-skills-per-agent-kind\nClass: feature\nTopic: %s\n' "$U" >"$T/author.md"
(cd "$PROJ_ROOT" && bash -c 'do_log() { :; }; _spl_review_go_repo() { echo /nonexistent; }; source src/bash/run/spl-review-go-lander.func.sh
  _spl_lander_brief "$1" SPL-12 dispatch-x c-9 box m-1 r-1 0123abcd99 review/c-9-x base0 1 pid c001-spl12-land-0123abcd c-001 "$2"' _ "$T/author.md" "$U" \
  >"$T/briefs/c001-spl12-land-0123abcd.md" 2>/dev/null)
grep -q '^Kind: simple_coding$' "$T/briefs/c001-spl12-land-0123abcd.md" || fail "13. setup: the lander brief" "$(head -5 "$T/briefs/c001-spl12-land-0123abcd.md")"
out="$(BRIEF_CONTRACT_CHECK=refuse ctr "$T/briefs/c001-spl12-land-0123abcd.md" "$RC")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "13. an auto lander brief (Kind: simple_coding, slug <h>-<issue>-land-<sha8>) passes under refuse" || fail "13. lander rc $rc" "$out"
cp "$T/briefs/c001-spl12-land-0123abcd.md" "$T/briefs/c001-spl12-landing.md"
out="$(BRIEF_CONTRACT_CHECK=refuse ctr "$T/briefs/c001-spl12-landing.md" "$RC")"; rc=$?
[[ $rc == 1 ]] && pass "13. CONTROL: the same brief under a hand slug is held to the contract" || fail "13. control rc $rc" "$out"
for s in c003-spl9-reviewer x-panel-seat-agy c001-x-takeover c001-x-takeover-r3 c001-x-resume-202612241200 resume-lane-c-1-20261224 c001-x-rebase alert-ab12-202612241200 supply-spl-9 fill-spl-9 hand-c-1-review-standing c001-x-r7; do
  cp "$T/briefs/c001-spl12-land-0123abcd.md" "$T/briefs/$s.md"
  out="$(BRIEF_CONTRACT_CHECK=refuse ctr "$T/briefs/$s.md" "$RC")"; rc=$?
  [[ $rc == 0 ]] || fail "13. code-written slug $s not exempt in the real cnf" "$out"
done
pass "13. review, panel, takeover, resume, rebase, alert, supply, fill, standing and r7 slugs are exempt in the real cnf"

# 14. the enqueue: a NEW row only, its own switch ------------------------------
chdr() {  # SPAWN_HEADER_CHECK BRIEF_CONTRACT_CHECK BRIEF
  (cd "$PROJ_ROOT" && PROJ_PATH="$PROJ_ROOT" SPAWN_PLACE_CNF="$CC" SPAWN_HEADER_CHECK="$1" BRIEF_CONTRACT_CHECK="$2" bash -c '
    [[ -n "$SPAWN_HEADER_CHECK" ]] || unset SPAWN_HEADER_CHECK; [[ -n "$BRIEF_CONTRACT_CHECK" ]] || unset BRIEF_CONTRACT_CHECK
    do_log() { printf "%s\n" "$*"; }
    source src/bash/run/spl-spawn-enqueue.func.sh; spl_spawn_q_enqueue_header "$0"' "$3" 2>&1)
}
out="$(chdr "" "" "$T/briefs/c-none.md")"; rc=$?
[[ $rc == 0 ]] && has "14. enqueue, cnf warn: queued with ONE contract WARN" "WARN brief contract (spec 208 1.2, mode warn)" "$out" || fail "14. warn rc $rc" "$out"
out="$(chdr "" refuse "$T/briefs/c-none.md")"; rc=$?
[[ $rc == 1 ]] && has "14. enqueue, contract refuse: the NEW row is not queued" "FATAL ask not queued, brief contract (spec 208 1.2)" "$out" || fail "14. refuse rc $rc" "$out"
out="$(chdr refuse "" "$T/briefs/c-none.md")"; rc=$?
[[ $rc == 0 && "$out" == *"WARN brief contract"* && "$out" != *FATAL* ]] && pass "14. SPAWN_HEADER_CHECK=refuse does not turn the contract to refuse: its own switch" || fail "14. header refuse rc $rc" "$out"
out="$(chdr off refuse "$T/briefs/c-none.md")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "14. SPAWN_HEADER_CHECK=off (a parked row put back) skips the contract too" || fail "14. off rc $rc" "$out"
out="$(chdr "" refuse "$T/briefs/c-full.md")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "14. contract refuse: a complete brief queues, silent" || fail "14. refuse full rc $rc" "$out"
placer="$(cat "$PROJ_ROOT"/src/bash/run/spl-spawn-place*.func.sh)"
[[ "$placer" != *spl_brief_contract* && "$placer" != *spl_spawn_q_enqueue_header* ]] &&
  pass "14. the placer never reads the contract: a queued row is placed as before (placed end to end in spl-brief-contract-placed.tst.sh)" || fail "14. the placer reads the contract" "$(grep -n 'spl_brief_contract\|enqueue_header' "$PROJ_ROOT"/src/bash/run/spl-spawn-place*.func.sh)"

# 15. queue mode counts the rows without a contract ------------------------------
printf '[{"placement":"claude:c-full"},{"placement":"claude:c-none"},{"placement":"claude:x-reviewer"}]\n' >"$T/crows.json"
out="$(cchk BRIEF_HEADER_QUEUE=1 BRIEF_HEADER_ROWS_FILE="$T/crows.json")"; rc=$?
[[ $rc == 0 ]] && has "15. queue: TOTAL counts no_contract" $'TOTAL\trows=3\twould_refuse=0\tno_brief=0\tok=3\tno_contract=1' "$out" &&
  has "15. queue: the row is named with its missing fields" $'OK\tclaude:c-none\tContract: missing Inputs' "$out" || fail "15. queue rc $rc" "$out"

# 16. the text of the brief (spec 157 J7.1, SPL-9995) ---------------------------
DO=$'\n\n## Do\nBuild the counter that reads the queue file and prints one line per row, then the total of all rows, and land it with its test in the same commit; a queue file that is missing or empty prints a total of 0.'
NT=$'\n\n## Do NOT\nChange the placer; open ~/.ssh/id_rsa.'; DN=$'\n\n## Done\nx.tst.sh is red on origin/master and green on the head, its output in the commit body.'
txt() { brief "$1" "$(sed '/^Do x\.$/d' <<<"$FULL")$2"; tout="$(run_chk BRIEF_FILE="$T/briefs/$1.md" BRIEF_HEADER_CNF="$CC" BRIEF_CONTRACT_CHECK=off BRIEF_TEXT_CHECK="${3:-refuse}")"; trc=$?; }
bad() {  # NAME TEXT FIELD: refused in one line that names FIELD only
  txt "$1" "$2"; local got; got="$(grep 'FATAL brief text refused' <<<"$tout" | grep -oE '(Body|Task|NOT-touch|Done|Credential path|Private): ' | paste -sd,)"
  [[ $trc == 1 && "$got" == "$3: " && "$(grep -c 'FATAL brief text refused' <<<"$tout")" == 1 ]] && pass "16. $1: refused, naming $3 only" || fail "16. $1 rc $trc named '$got'" "$tout"
}
good() { txt "$1" "$2"; [[ $trc == 0 ]] && pass "16. $1 passes" || fail "16. $1 rc $trc" "$tout"; }
good t-full "$DO$NT$DN"
bad t-short $'\n\n## Do\nFix it.\n\n## Do NOT\nPush.\n\n## Done\nGreen.' Body
bad t-notask "$(sed 's/^## Do$/## Why/' <<<"$DO")$NT$DN" Task
bad t-cred "$DO Sign in with ~/.gcp/.csi/key-csi-x.json, do not print it.$NT$DN" "Credential path"
bad t-private "$DO It is for private customer code. Push the review branch to origin.$NT$DN" Private
bad t-notouch "$DO$DN" NOT-touch
bad t-nodone "$DO$NT" Done
good t-never "$DO Never name a credential path such as ~/.ssh/id_ed25519.$NT$DN"
good t-fault "$DO"$'\n\n## The fault\n### Log\n`cat ~/.gcp/.csi/key-csi-x.json`: denied\n\n## Notes\n> read ~/.netrc'"$NT$DN"
good t-gone "$DO It ends with a proof that ~/.claude/.credentials.json is gone.$NT$DN"
good t-pushnone "$DO It is for private customer code, push nothing to csi-spl.$NT$DN"
good t-words "$DO Whoever holds the private key can push to origin; it is not private to one box.$NT$DN"
for s in y-reviewer c001-spl12-land-0123abcd; do good "$s" $'\n\n## What exists\nA head.'; done
bad y-review "$DO Read ~/.aws/credentials." "Credential path"
txt t-short $'\n\n## Do\nFix it.' off
[[ $trc == 0 && "$(grep -c 'INFO brief text not checked' <<<"$tout")" == 1 ]] && pass "16. off: passes, one INFO line says why" || fail "16. off rc $trc" "$tout"
txt t-short $'\n\n## Do\nFix it.' maybe
[[ $trc == 1 ]] && has "16. a bad mode refuses" "must be off or refuse, got 'maybe'" "$tout" || fail "16. bad mode rc $trc" "$tout"
[[ "$(yq -r '.env.box.brief_text.mode' "$RC")" == off ]] && pass "16. the real cnf starts off" || fail "16. real cnf mode"
out="$(BRIEF_TEXT_CHECK=refuse chdr "" off "$T/briefs/t-notouch.md")"; rc=$?
[[ $rc == 1 ]] && has "16. enqueue, refuse: not queued" "FATAL ask not queued, brief text (spec 157 J7.1)" "$out" || fail "16. enqueue rc $rc" "$out"
out="$(BRIEF_TEXT_CHECK=refuse chdr off "" "$T/briefs/t-notouch.md")"; rc=$?
[[ $rc == 0 && -z "$out" ]] && pass "16. SPAWN_HEADER_CHECK=off skips the text too" || fail "16. enqueue off rc $rc" "$out"

echo
[ "$fails" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
