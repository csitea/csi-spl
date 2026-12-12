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
#      the first "## " heading is not a header line (passes)
#  11. Why: (owner HUM-10, csitea 50e26cfe msg 5df9edad): a brief without
#      a Why: line, or with one under 8 words, is refused and named; a Why:
#      that goes on over two lines passes; bold **Why:** passes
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
FULL=$'# Lane brief: x\n\nIssue: SPL-11\nEpic: SPL-2\nSpec: csi-spl-doc/specs/193-skills-per-agent-kind\nKind: alpha\nTopic: '"$U"$'\nWhy: Lanes file issues nobody can read, so the owner cannot tell what each one fixes; now each says why.\n\nDo x.'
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
if [[ $rc == 1 && $n == 1 ]] && grep -q 'FATAL.*Issue: missing.*Epic: missing.*Spec: missing.*Kind: missing.*Topic: missing.*Why: missing' <<<"$out"; then
  pass "1. RED CONTROL: a brief with no header lines is refused, one FATAL naming all six"
else fail "1. empty brief: rc $rc, FATAL lines $n" "$out"; fi

# 2. each field alone
for f in Issue Epic Spec Kind Topic Why; do
  brief "no-$f" "$(drop "$f")"
  out="$(run_chk BRIEF_FILE="$T/briefs/no-$f.md")"; rc=$?
  others="$(grep FATAL <<<"$out" | grep -oE '(Issue|Epic|Spec|Kind|Topic|Why): (missing|malformed)' | cut -d: -f1 | paste -sd,)"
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
ALT=$'# Lane brief: alt\nIssue-Note: the spawn files this row\'s issue\n**Epic:** SPL-2\n- Spec: `csi-spl-doc/specs/193-skills-per-agent-kind`\n**Kind:** Beta\nDiscussion: topic '"$U"$'\n- Why: a list item Why line with enough plain words to pass'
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
brief blkd "$FULL"$'\n\n## Notes\nBlocker:'
out="$(run_chk BRIEF_FILE="$T/briefs/blkd.md")"; rc=$?
[[ $rc == 0 ]] && has "10. an empty Blocker: below the first ## heading is no header line" "OK brief" "$out" || fail "10. body Blocker rc $rc" "$out"

# 11. Why: (owner HUM-10, csitea 50e26cfe msg 5df9edad)
brief why-short "$(sed 's/^Why: .*$/Why: fix the gate/' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/why-short.md")"; rc=$?
[[ $rc == 1 ]] && has "11. a Why: under 8 words is refused and named" "Why: too short, 3 word(s)" "$out" || fail "11. short Why rc $rc" "$out"
brief why-two "$(sed 's/^Why: .*$/Why: the owner cannot tell what an issue is about\nfrom its description, so each new one says why./' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/why-two.md")"; rc=$?
[[ $rc == 0 ]] && has "11. a Why: over two lines passes" "OK brief" "$out" || fail "11. two-line Why rc $rc" "$out"
brief why-bold "$(sed 's/^Why: /**Why:** /' <<<"$FULL")"
out="$(run_chk BRIEF_FILE="$T/briefs/why-bold.md")"; rc=$?
[[ $rc == 0 ]] && has "11. bold **Why:** passes" "OK brief" "$out" || fail "11. bold Why rc $rc" "$out"

echo
[ "$fails" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
