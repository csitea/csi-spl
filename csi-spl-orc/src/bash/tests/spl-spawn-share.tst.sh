#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_spawn_share_lanes (do_spl_spawn_share's input) keeps only the
#          lanes the lane map itself calls recent (SPL-2836, bug round 3 row
#          01): the share was computed over hub rows nobody refreshed for days
#          and over leftover local worktrees. The lane map is a stub
#          (SPAWN_SHARE_LANES_CMD).
#   1. a live row 600 s old stays, one 330000 s old goes (red before the fix)
#   2. the hub answered: a local row with no age goes (red before the fix)
#   3. the hub did not answer (or the input has no .hub): a row with no age
#      stays, as the old stubs of spl-spawn-queue / spl-spawn-fill build them
#   4. a live role seat stays at any age; a done row never counts
#   5. LANE_RECENT_S moves the cut; an age of exactly the cut goes
#   Bands by phase (spec 166 row B2, SPL-4499), spl_spawn_share_jq at
#   RHYTHM_NOW, 10 lanes: refactor 3, bug 2, feature 5:
#   6. day 12:00Z: bands refactor 10-20, bug 15-20, phase day; night 22:00Z:
#      refactor 40-60, bug 30-40, phase night (red on the one band set)
#   7. the 24 h share: the samples of the last 24 h only, against the owner's
#      20-30% bands; no samples -> no data, never capped
#   8. capped only at night and only refactor or bug at their 24 h top
#   9. spl_spawn_share_sample: a sample is written, a second within
#      SPAWN_SHARE_SAMPLE_MIN is not, samples over 24 h old are dropped
#  10. the line and the markdown report print the phase, the 24 h share and
#      a capped class
#  11. SPAWN_SHARE_BANDS: one band set for every phase
#  12. a phase that cannot be read: phase unknown, the day bands, a WARN, and
#      the report says so (never a plain day)
#  13. a sample's trim drops lines whose time is not a number
#  14. spl_spawn_share_briefs reads every brief in one pass (perf round 16 row
#      02, SPL-5867): 30 lanes on the box (the Class: edge cases, an empty and
#      a missing brief) and 1 on another box, logging PATH stubs for grep, jq,
#      sed and tr: (a) one call execs at most 3 of them (red before the fix:
#      about 4 per lane); (b) CONTROL the map is the expected JSON; (c)
#      CONTROL no lane on the box -> {}, without a grep
#  15. an R7 review seat (queued feature + bypass on the review-seat GO,
#      SPL-5638) has its brief's class in the lane list and counts in no share
#      (SPL-9837) (bug round 36 row 01, SPL-6221;
#      the cases of red control rc01): seat, a bug seat on this box -> bug;
#      xbox, a refactor seat on the other box -> the queued brief's refactor
#      (both red before the fix: feature); CONTROL an owner bypass stays
#      feature and a plain bug ask bug; a seat brief with no Class: line stays
#      feature; a seat slug with a / or .. is never read, the lane stays
#      feature (R7 W1: it read a brief outside dispatch/briefs)
#  16. spl_spawn_share_seats builds the review seats' map in one pass (perf
#      round 23 row 01, SPL-6910): 300 asks on the review-seat GO (292
#      -reviewer seats: by slug, by c001-<slug>, hand pins, a .., a /, no
#      brief, no Class:, an empty brief, one id placed twice; 6 -panel-seat
#      seats: 2 with Kind:, 2 without, 2 with no brief; 2 neither), logging
#      PATH stubs for grep, jq, sed, tr, tail and basename: (a) one call execs
#      at most 4 + 6 x 6 = 40 of them (red before the fix: about 5 per
#      -reviewer seat); (b) CONTROL the map is the pinned JSON (jq -S), a
#      repeated id keeps its last class; (c) CONTROL no seat -> {}
#  17. spl_spawn_share_jq's bypasses look a log line's ask up in an index
#      built once (perf round 23 row 02, SPL-6935): (a) CONTROL the pinned
#      list: a done ask (its lane), an ask the hub does not have (logged), an
#      ask flagged bypass on the hub (only its hub entry), a duplicate id (the
#      first row wins), a null hub ask_id taken by a log line with no ask;
#      (b) the program holds no scan of the asks inside the $log[] iteration
#      and builds its index once (red before the fix)
#  18. a reused agent id (SPL-6993, spec 166 row B9): c-234@boxb, a hand-placed
#      feature seat, read as the refactor row that placed an earlier c-234@boxb
#      3 days before -> unknown; on this box its own brief's feature; CONTROL
#      a row whose queued brief title is the lane's scope, no scope, no queued
#      brief here, a long title, a hand pin: the row counts; the newest of two
#      rows wins; RED CONTROL the titles not read -> refactor (today's bug)
#  19. the bypass list holds the last 24 h (SPL-9911): of a 23 h and a 25 h old
#      row only the first is printed (md, json), both with
#      SPAWN_SHARE_BYPASS_HOURS=48; the total (first md line, the line) counts
#      both; a row with no time stays; a window with no row says so; a window
#      that is no whole number of hours is refused
#  20. the refactor work window (SPL-9911): inside the hold the refactor row
#      of the line and the md names it, from the placer's own table (a cnf
#      with other hours moves it); outside it, and for bug and feature, the
#      text is as before
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1

# ids LANES_JSON [VAR=value...]: the ids spl_spawn_share_lanes keeps.
ids() {
  local json="$1"; shift
  printf '%s\n' "$json" >"$T/lanes.json"
  env "$@" SPAWN_SHARE_LANES_CMD="cat $T/lanes.json" bash -c '
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_share_lanes' _ "$PROJ_ROOT" | jq -r '[.[] | .agent_id + "@" + .agent_box] | join(",")'
}
check() {  # NAME WANT GOT
  if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1: want '$2', got '$3'"; fi
}

# 1. a stale hub row goes
got="$(ids '{"lanes":[{"agent_id":"c-101","agent_box":"sat","state":"live","age_s":600},{"agent_id":"a-313","agent_box":"sat","state":"live","age_s":330000}]}')"
check "1 a 330000 s old live row is left out" "c-101@sat" "$got"

# 2. the hub answered: a local leftover with no age goes
got="$(ids '{"hub":"ok","lanes":[{"agent_id":"c-101","agent_box":"sat","state":"live","age_s":600,"src":"hub"},{"agent_id":"c-102","agent_box":"sat","state":"live","age_s":-1,"src":"local"}]}')"
check "2 hub ok: a local row with no age is left out" "c-101@sat" "$got"

# 3. the hub did not answer, or no .hub: rows with no age are the whole map
got="$(ids '{"hub":"unreachable","lanes":[{"agent_id":"c-102","agent_box":"sat","state":"live","age_s":-1,"src":"local"}]}')"
check "3 hub unreachable: a row with no age stays" "c-102@sat" "$got"
got="$(ids '{"lanes":[{"agent_id":"c-201","agent_box":"box2","state":"live"},{"agent_id":"c-202","agent_box":"sat","state":"live"}]}')"
check "3 no .hub, no age_s (the old stubs): both rows stay" "c-201@box2,c-202@sat" "$got"

# 4. role seats stay at any age; done rows never count
got="$(ids '{"hub":"ok","lanes":[{"agent_id":"c-001","agent_box":"sat","state":"live","age_s":330000},{"agent_id":"g-002","agent_box":"box2","state":"live","age_s":-1},{"agent_id":"c-103","agent_box":"sat","state":"done","age_s":60},{"agent_id":"c-004","agent_box":"sat","state":"live","age_s":330000}]}')"
check "4 live role seats stay, a done row and a stale c-004 go" "c-001@sat,g-002@box2" "$got"

# 5. LANE_RECENT_S moves the cut
lanes='{"hub":"ok","lanes":[{"agent_id":"c-101","agent_box":"sat","state":"live","age_s":0},{"agent_id":"c-102","agent_box":"sat","state":"live","age_s":7199},{"agent_id":"c-103","agent_box":"sat","state":"live","age_s":7200}]}'
check "5 default cut 7200 s: 0 and 7199 stay, 7200 goes" "c-101@sat,c-102@sat" "$(ids "$lanes")"
check "5 LANE_RECENT_S=100: only the 0 s row stays" "c-101@sat" "$(ids "$lanes" LANE_RECENT_S=100)"

# 6-11. bands by phase -----------------------------------------------------------
NIGHT=2026-01-15T22:00Z DAY=2026-01-15T12:00Z
mkdir -p "$T/fx" "$T/asks"
jq -n -c '[range(10) | {agent_id: "c-\(100 + .)", agent_box: "sat"}]' >"$T/fx/lanes.json"
jq -c '[.[] | .agent_id + "@sat"] | to_entries
  | map({key: .value, value: (if .key < 3 then "refactor" elif .key < 5 then "bug" else "feature" end)}) | from_entries' "$T/fx/lanes.json" >"$T/fx/briefs.json"
printf '{"asks": []}' >"$T/fx/asks.json"; printf '[]' >"$T/fx/log.json"
# shr NOW CODE [VAR=value...]: CODE run with the share functions at NOW; $SHARE
# is the share of the fixture (and the samples in $T/asks).
shr() {
  local now="$1" code="$2"; shift 2
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" APP_PATH="$T" RHYTHM_NOW="$now" FX="$T/fx" "$@" bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    d="$(mktemp -d)"; cp "$FX"/*.json "$d/"; SHARE="$(spl_spawn_share_jq "$d")"; rm -rf "$d"
    eval "$2"' _ "$PROJ_ROOT" "$code" 2>"$T/err"
}
bands='[.phase, .by.refactor.lo, .by.refactor.hi, .by.bug.lo, .by.bug.hi, .by.feature.lo] | map(tostring) | join(" ")'
check "6 day: refactor 10-20, bug 15-20, feature 60-" "day 10 20 15 20 60" "$(shr "$DAY" 'jq -r "$B" <<<"$SHARE"' B="$bands")"
check "6 night: refactor 40-60, bug 30-40, feature 0-" "night 40 60 30 40 0" "$(shr "$NIGHT" 'jq -r "$B" <<<"$SHARE"' B="$bands")"
check "6 night verdicts: refactor 30% UNDER, bug 20% UNDER" "UNDER UNDER" "$(shr "$NIGHT" 'jq -r "[.by.refactor.verdict, .by.bug.verdict] | join(\" \")" <<<"$SHARE"')"

h24='[.h24.samples, .h24.by.refactor.pct, .h24.by.bug.pct, .h24.by.refactor.lo, .h24.by.refactor.hi, .h24.by.refactor.verdict] | map(tostring) | join(" ")'
rm -f "$T/asks/share.24h.tsv"
check "7 no samples: no data" "0 null null 20 30 no data" "$(shr "$NIGHT" 'jq -r "$B" <<<"$SHARE"' B="$h24")"
check "7 no samples: never capped" "false false" "$(shr "$NIGHT" 'jq -r "[.by.refactor.capped, .by.bug.capped] | map(tostring) | join(\" \")" <<<"$SHARE"')"
n=$(date -d "$NIGHT" +%s)
printf '%s\tday\t10\t3\t1\t6\n%s\tday\t10\t9\t0\t1\n%s\tnight\t10\t3\t3\t4\n' "$((n - 3600))" "$((n - 90000))" "$((n - 600))" >"$T/asks/share.24h.tsv"
check "7 two samples in 24 h (the 25 h old one left out): refactor 30%, bug 20%" "2 30 20 20 30 ok" "$(shr "$NIGHT" 'jq -r "$B" <<<"$SHARE"' B="$h24")"
check "8 night, 24 h refactor 30% (top 30): refactor capped, bug 20% not, feature never" "true false false" \
  "$(shr "$NIGHT" 'jq -r "[.by.refactor.capped, .by.bug.capped, .by.feature.capped] | map(tostring) | join(\" \")" <<<"$SHARE"')"
check "8 day, the same samples: nothing capped" "false false" "$(shr "$DAY" 'jq -r "[.by.refactor.capped, .by.bug.capped] | map(tostring) | join(\" \")" <<<"$SHARE"')"

rm -f "$T/asks/share.24h.tsv"
printf '%s\tday\t10\t1\t1\t8\n' "$((n - 90000))" >"$T/asks/share.24h.tsv"
shr "$NIGHT" 'printf "%s" "$SHARE" >"$T/s.json"; spl_spawn_share_sample "$T/s.json"' T="$T"
check "9 a sample is written, the 25 h old one dropped" "$n night 10 3 2 5" "$(tr '\t' ' ' <"$T/asks/share.24h.tsv")"
shr "$(date -u -d "@$((n + 300))" +%FT%TZ)" 'spl_spawn_share_sample "$T/s.json"' T="$T"
check "9 a second sample 5 min later is not written (SPAWN_SHARE_SAMPLE_MIN 10)" "1" "$(wc -l <"$T/asks/share.24h.tsv")"
shr "$(date -u -d "@$((n + 600))" +%FT%TZ)" 'spl_spawn_share_sample "$T/s.json"' T="$T"
check "9 one 10 min later is" "2" "$(wc -l <"$T/asks/share.24h.tsv")"

line="$(shr "$NIGHT" 'spl_spawn_share_line "$SHARE"')"
[[ "$line" == "share of 10 known live lanes (0 unknown, left out): refactor 3 30% (band 40-60%: UNDER, 24 h top reached), "* &&
   "$line" == *"; phase night; last 24 h (1 sample(s)): refactor 30% (band 20-30%: ok)"* ]] &&
  pass "10 the line: today's start, then the phase and the 24 h share" || fail "10 line: $line"
md="$(shr "$NIGHT" 'spl_spawn_share_md "$SHARE"')"
grep -q "phase \*\*night\*\*" <<<"$md" && grep -qE "^\| refactor \| 3 \| 30% \| 40-60% \| UNDER, 24 h top reached: not preferred tonight \|" <<<"$md" &&
  grep -qE "^\| refactor \| 30% \| 20-30% \| ok \|" <<<"$md" &&
  pass "10 the markdown report: the phase, its bands and the last 24 h table" || fail "10 md: $md"

check "11 SPAWN_SHARE_BANDS: the owner's set at night" "night 20 30 20 30 40" \
  "$(shr "$NIGHT" 'jq -r "$B" <<<"$SHARE"' B="$bands" SPAWN_SHARE_BANDS='{"refactor": [20, 30], "bug": [20, 30], "feature": [40, 100]}')"

check "12 unreadable phase: unknown, the day bands" "unknown 10 20 15 20 60" "$(shr not-a-date 'jq -r "$B" <<<"$SHARE"' B="$bands")"
grep -q "WARN the rhythm phase could not be read: the day bands" "$T/err" && pass "12 unreadable phase: a WARN" || fail "12 WARN: $(cat "$T/err")"
md="$(shr not-a-date 'spl_spawn_share_md "$SHARE"')"
grep -q "phase \*\*unknown\*\* (unread: the day bands)" <<<"$md" && pass "12 the report says unknown (the day bands)" || fail "12 md: $md"

printf 'garbage line\nzzz\tx\n' >>"$T/asks/share.24h.tsv"
shr "$(date -u -d "@$((n + 1200))" +%FT%TZ)" 'spl_spawn_share_sample "$T/s.json"' T="$T"
check "13 the trim drops the lines whose time is not a number" "3 0" \
  "$(wc -l <"$T/asks/share.24h.tsv") $(grep -cvE '^[0-9]+'$'\t' "$T/asks/share.24h.tsv")"

# 14. the briefs map in one pass ---------------------------------------------------
B14="$T/b14"; mkdir -p "$B14/spool" "$B14/stub"
for c in grep jq sed tr; do
  printf '#!/bin/bash\necho %s >>"%s"\nexec %s "$@"\n' "$c" "$B14/execs.log" "$(command -v "$c")" >"$B14/stub/$c"
  chmod +x "$B14/stub/$c"
done
brief() { mkdir -p "$B14/spool/$1/lifetime"; printf '%b' "$2" >"$B14/spool/$1/lifetime/brief.md"; }
brief c-500 'Kind: x\nClass: BUG\n'
brief c-501 'Class: feature\nClass: bug\n'
brief c-502 'Class: chore\nClass: bug\n'
brief c-503 'Class: ci.\n'
brief c-504 'class: Refactor\n'
brief c-505 'Class: chore\n'
brief c-506 ''
mkdir -p "$B14/spool/c-507"
brief c-508 ' Class: bug\nClass: bugfix\n'
cls=(refactor bug feature)
for i in $(seq 509 529); do brief "c-$i" "# brief\nClass: ${cls[i % 3]}\n"; done
brief c-600 'Class: bug\n'
lanes14="$(jq -n -c '[range(500; 530) | {agent_id: "c-\(.)", agent_box: "box1"}] + [{agent_id: "c-600", agent_box: "box2"}]')"
want14="$(jq -n -c -j '{"c-500@box1": "bug", "c-501@box1": "feature", "c-502@box1": "bug", "c-503@box1": "ci", "c-504@box1": "refactor"}
  + ([range(509; 530) | {key: "c-\(.)@box1", value: (["refactor", "bug", "feature"][. % 3])}] | from_entries)')"
# b14 LANES: the map of one call, its execs counted in execs.log.
b14() {
  : >"$B14/execs.log"
  SPOOL_ROOT="$B14/spool" ASKS_BOX=box1 STUB="$B14/stub" bash -c '
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    PATH="$STUB:$PATH" spl_spawn_share_briefs "$2"' _ "$PROJ_ROOT" "$1"
}
got14="$(b14 "$lanes14")"
n14="$(wc -l <"$B14/execs.log")"
((n14 <= 3)) && pass "14a one call execs $n14 of grep/jq/sed/tr (at most 3)" ||
  fail "14a one call execs $n14 of grep/jq/sed/tr, want at most 3: $(sort "$B14/execs.log" | uniq -c | tr -s ' \n' ' ')"
check "14b CONTROL the map: the Class: edge cases, the other box left out" "$want14" "$got14"
check "14c CONTROL no lane on the box -> {}" "{}" "$(b14 '[{"agent_id":"c-600","agent_box":"box2"}]')"
check "14c no lane on the box: no grep" "0" "$(grep -c '^grep$' "$B14/execs.log")"

# 15. an R7 review seat counts as its brief's class -----------------------------
S15="$T/s15"; mkdir -p "$S15/spool/dispatch/briefs" "$S15/asks"
b15() { mkdir -p "$(dirname "$S15/spool/$1")"; printf 'Lane brief\n%b' "$2" >"$S15/spool/$1"; }
b15 c-901/lifetime/brief.md 'Class: bug\n'
b15 dispatch/briefs/c002-b99-01-claude-waiver-reviewer.md 'Class: bug\n'
b15 dispatch/briefs/c002-r99-01-grok-reviewer.md 'Class: refactor\n'
b15 c-903/lifetime/brief.md 'Class: feature\n'
b15 c-904/lifetime/brief.md 'Class: bug\n'
b15 dispatch/briefs/c002-b99-03-grok-reviewer.md 'Kind: specs_and_docs\n'
b15 outside/evil-reviewer.md 'Class: refactor\n'
jq -n -c '{lanes: [{agent_id: "c-901", agent_box: "boxa"}, {agent_id: "g-902", agent_box: "boxb"},
  {agent_id: "c-903", agent_box: "boxa"}, {agent_id: "c-904", agent_box: "boxa"}, {agent_id: "g-905", agent_box: "boxb"},
  {agent_id: "g-906", agent_box: "boxb"}]
  | map(. + {state: "live", age_s: 60})}' >"$S15/lanes.json"
jq -n -c --arg go 994f2257-8ad1-4010-88c8-4f0a16230937 --arg own 11111111-2222-4333-8444-555555555555 '{asks: [
 {ask_id: "a1", state: "done", reason: "placed: c-901@boxa", class: "feature", flag: "bypass", flag_msg: $go, placement: "claude:c002-b99-01-claude-waiver-reviewer"},
 {ask_id: "a2", state: "done", reason: "placed: g-902@boxb", class: "feature", flag: "bypass", flag_msg: $go, placement: "grok:c002-r99-01-grok-reviewer"},
 {ask_id: "a3", state: "done", reason: "placed: c-903@boxa", class: "feature", flag: "bypass", flag_msg: $own, placement: "claude:c002-owner-feature"},
 {ask_id: "a4", state: "done", reason: "placed: c-904@boxa", class: "bug", placement: "claude:c002-b99-02-fix"},
 {ask_id: "a5", state: "done", reason: "placed: g-905@boxb", class: "feature", flag: "bypass", flag_msg: $go, placement: "grok:c002-b99-03-grok-reviewer"},
 {ask_id: "a6", state: "done", reason: "placed: g-906@boxb", class: "feature", flag: "bypass", flag_msg: $go, placement: "grok:../../outside/evil-reviewer"}]}' >"$S15/asks.json"
printf '#!/usr/bin/env bash\ncat %q\n' "$S15/asks.json" >"$S15/hub.sh"; chmod +x "$S15/hub.sh"
share15="$(env SPOOL_ROOT="$S15/spool" SPOOL_ASKS_DIR="$S15/asks" ASKS_BOX=boxa LANE_FLEET=fx APP_PATH="$T" PROJ_PATH="$PROJ_ROOT" \
  SPAWN_SHARE_LANES_CMD="cat $S15/lanes.json" ASKS_HUB_CMD="$S15/hub.sh" RHYTHM_NOW=2026-01-15T12:00Z bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-asks-open.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_share' _ "$PROJ_ROOT" 2>"$T/err15")"
c15() { jq -r --arg i "$1" '.lanes[] | select(.id == $i) | .class' <<<"$share15" 2>/dev/null; }
check "15 seat: a bug R7 seat on this box, queued feature + bypass on the review-seat GO -> bug" "bug" "$(c15 c-901@boxa)"
check "15 xbox: a refactor R7 seat on the other box -> its queued brief's refactor" "refactor" "$(c15 g-902@boxb)"
check "15 ctrl: an owner bypass stays feature, a plain bug ask stays bug" "feature/bug" "$(c15 c-903@boxa)/$(c15 c-904@boxa)"
check "15 a seat whose brief has no Class: line stays feature" "feature" "$(c15 g-905@boxb)"
check "15 a seat slug with .. is never read (R7 W1): the brief outside dispatch/briefs says refactor, the lane stays feature" "feature" "$(c15 g-906@boxb)"
check "15 the four review seats are in no share (SPL-9837): refactor 0, bug 1, feature 1, 4 finishing" '{"refactor":0,"bug":1,"feature":1} 4' "$(jq -r '"\(.by | map_values(.n) | tojson) \(.finishing)"' <<<"$share15" 2>/dev/null)"

# 16. the review seats' map in one pass ----------------------------------------
S16="$T/s16"; D16="$S16/spool/dispatch/briefs"; mkdir -p "$D16" "$S16/spool/outside" "$S16/stub"
for c in grep jq sed tr tail basename; do
  printf '#!/bin/bash\necho %s >>"%s"\nexec %s "$@"\n' "$c" "$S16/execs.log" "$(command -v "$c")" >"$S16/stub/$c"
  chmod +x "$S16/stub/$c"
done
b16() { printf '%b' "$2" >"$D16/$1.md"; }
b16 c002-s1-reviewer 'Lane brief\nClass: BUG\n'
b16 c001-c002-s2-reviewer 'Class: refactor\n'
b16 c002-s3-reviewer 'Class: ci\n'
b16 c001-c002-s4-reviewer 'Class: feature\n'
b16 'a..b-reviewer' 'Class: refactor\n'
printf 'Class: refactor\n' >"$S16/spool/outside/evil-reviewer.md"
b16 c002-s8-reviewer 'Kind: specs_and_docs\n'
b16 c002-s9a-reviewer 'Class: bug\n'
b16 c002-s9b-reviewer 'Class: refactor\n'
: >"$D16/c002-s10-reviewer.md"
b16 c002-s11-reviewer 'Class: bug\n'
b16 c002-p1-panel-seat 'Kind: specs_and_docs\nClass: refactor\n'
b16 c002-p2-panel-seat-3 'Kind: specs_and_docs\nClass: bug\n'
b16 c002-p3-panel-seat 'Class: feature\n'
b16 c002-p4-panel-seat-2 'Class: ci\n'
b16 c002-n1-fix 'Class: bug\n'
cls16=(ci refactor bug feature)
for i in $(seq 0 278); do b16 "c002-g$i-reviewer" "# brief\nKind: x\nClass: ${cls16[i % 4]}\n"; done
GO16="$(sed -n 's/^SPL_SPAWN_REVIEW_SEAT_GO=//p' "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh")"
# 292 -reviewer seats: 13 named (by slug, by c001-<slug>, two hand pins, a .., a /, no brief, no Class:, one id
# placed twice (bug, then refactor), an empty brief, two seats on one brief) and 279 by slug; 6 -panel-seat
# seats (2 with Kind:, 2 without, 2 with no brief); 2 asks that are neither.
jq -n -c --arg go "$GO16" '[["c-1001", "claude:c002-s1-reviewer"], ["c-1002", "grok:c002-s2-reviewer"],
    ["c-1003", "claude:hand-boxa-c002-s3-reviewer"], ["c-1004", "grok:boxbhand-c002-s4-reviewer"],
    ["c-1005", "claude:a..b-reviewer"], ["c-1006", "claude:../outside/evil-reviewer"],
    ["c-1007", "claude:c002-s7-reviewer"], ["c-1008", "grok:c002-s8-reviewer"],
    ["c-1009", "claude:c002-s9a-reviewer"], ["c-1009", "claude:c002-s9b-reviewer"],
    ["c-1010", "claude:c002-s10-reviewer"], ["c-1011", "claude:c002-s11-reviewer"], ["g-1011", "grok:c002-s11-reviewer"]]
  + [range(0; 279) | ["c-\(2000 + .)", "claude:c002-g\(.)-reviewer"]]
  + [["c-3001", "claude:c002-p1-panel-seat"], ["c-3002", "grok:c002-p2-panel-seat-3"], ["c-3003", "claude:c002-p3-panel-seat"],
     ["c-3004", "grok:c002-p4-panel-seat-2"], ["c-3005", "claude:c002-p5-panel-seat"], ["c-3006", "grok:c002-p6-panel-seat-4"],
     ["c-4001", "claude:c002-n1-fix"], ["c-4002", "claude:c002-n2-other"]]
  | {asks: [to_entries[] | {ask_id: "a\(.key)", state: "done", class: "feature", flag: "bypass", flag_msg: $go,
      reason: "placed: \(.value[0])@boxa", placement: .value[1]}]}' >"$S16/asks.json"
want16="$(jq -n -S -c '{"c-1001@boxa": "bug", "c-1002@boxa": "refactor", "c-1003@boxa": "ci", "c-1004@boxa": "feature",
    "c-1005@boxa": null, "c-1006@boxa": null, "c-1007@boxa": null, "c-1008@boxa": null, "c-1009@boxa": "refactor",
    "c-1010@boxa": null, "c-1011@boxa": "bug", "g-1011@boxa": "bug",
    "c-3001@boxa": "refactor", "c-3002@boxa": "bug", "c-3003@boxa": "feature", "c-3004@boxa": "ci",
    "c-3005@boxa": null, "c-3006@boxa": null}
  + ([range(0; 279) | {key: "c-\(2000 + .)@boxa", value: (["ci", "refactor", "bug", "feature"][. % 4])}] | from_entries)')"
: >"$S16/execs.log"
got16="$(SPOOL_ROOT="$S16/spool" STUB="$S16/stub" bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    PATH="$STUB:$PATH" spl_spawn_share_seats "$2"' _ "$PROJ_ROOT" "$S16/asks.json" 2>"$T/err16")"
n16="$(wc -l <"$S16/execs.log")"
check "16 the input: 300 asks on the review-seat GO" "300" "$(jq '.asks | length' "$S16/asks.json")"
((n16 <= 40)) && pass "16a one call execs $n16 of grep/jq/sed/tr/tail/basename (at most 4 + 6 x 6 = 40)" ||
  fail "16a one call execs $n16 of grep/jq/sed/tr/tail/basename, want at most 40: $(sort "$S16/execs.log" | uniq -c | tr -s ' \n' ' ')"
check "16b CONTROL the map (jq -S): the slug edge cases, last wins on a repeated id, the neither asks left out" \
  "$want16" "$(jq -S -c . <<<"$got16" 2>/dev/null)"
check "16c CONTROL no review seat in the asks -> {}" "{}" "$(SPOOL_ROOT="$S16/spool" bash -c '
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_share_seats <(printf "{\"asks\": []}")' _ "$PROJ_ROOT")"

# 17. the bypass list looks the log's asks up in an index --------------------------
mkdir -p "$T/fx17"
cp "$T/fx/lanes.json" "$T/fx/briefs.json" "$T/fx17/"
jq -n -c '{asks: [
 {ask_id: "h1", state: "done", reason: "placed: c-701@boxa", class: "bug"},
 {ask_id: "h3", state: "queued", class: "feature", flag: "bypass", flag_msg: "m3", flag_by: "c-001@boxa", flag_at: "2026-01-15T10:03:00Z", summary: "s3"},
 {ask_id: "h4", state: "queued", class: "bug"},
 {ask_id: "h4", state: "done", reason: "placed: c-704@boxa", class: "bug"},
 {ask_id: null, state: "dead", class: "bug"}]}' >"$T/fx17/asks.json"
jq -n -c '[
 {at: "2026-01-15T10:01:00Z", ask: "h1", msg: "m1", by: "c-001@boxa", state: "logged", lane: "", summary: "s1"},
 {at: "2026-01-15T10:02:00Z", ask: "gone", msg: "m2", by: "c-001@boxa", state: "logged", lane: "", summary: "s2"},
 {at: "2026-01-15T10:03:30Z", ask: "h3", msg: "m3", by: "c-001@boxa", state: "logged", lane: "", summary: "s3"},
 {at: "2026-01-15T10:04:00Z", ask: "h4", msg: "m4", by: "c-001@boxa", state: "logged", lane: "", summary: "s4"},
 {at: "2026-01-15T10:05:00Z", msg: "m5", by: "c-001@boxa", state: "logged", lane: "", summary: "s5"}]' >"$T/fx17/log.json"
want17="$(jq -n -S -c '[
 {at: "2026-01-15T10:01:00Z", ask: "h1", msg: "m1", by: "c-001@boxa", state: "done", lane: "c-701@boxa", summary: "s1"},
 {at: "2026-01-15T10:02:00Z", ask: "gone", msg: "m2", by: "c-001@boxa", state: "logged", lane: "", summary: "s2"},
 {at: "2026-01-15T10:03:00Z", ask: "h3", msg: "m3", by: "c-001@boxa", state: "queued", lane: "", summary: "s3"},
 {at: "2026-01-15T10:04:00Z", ask: "h4", msg: "m4", by: "c-001@boxa", state: "queued", lane: "", summary: "s4"},
 {at: "2026-01-15T10:05:00Z", msg: "m5", by: "c-001@boxa", state: "dead", lane: "", summary: "s5"}]')"
check "17a CONTROL the bypasses (jq -S): a done ask's lane, a missing ask logged, a hub bypass once, the first of a duplicate id, a null id" \
  "$want17" "$(shr "$DAY" 'jq -S -c .bypasses <<<"$SHARE"' FX="$T/fx17")"
prog17="$(sed -n '/^spl_spawn_share_jq() {/,/^}/p' "$PROJ_ROOT/src/bash/run/spl-spawn-share.func.sh")"
loop17="$(sed -n '/\[\$log\[\]/,/sort_by(\.at)/p' <<<"$prog17")"
if [[ -n "$loop17" ]] && ! grep -qF '$asks.asks' <<<"$loop17" &&
  [[ "$(grep -cF 'reduce $asks.asks[] as $r' <<<"$prog17")" == 1 ]]; then
  pass "17b the \$log[] iteration holds no scan of the asks; the index is built once"
else
  fail "17b the \$log[] iteration scans the asks per line, or the index is not built once: $(grep -nF '$asks.asks' <<<"$loop17" | tr -s ' \n' ' ')"
fi

# 18. a reused agent id: an old "placed:" row is not the live lane's class --------
# SPL-6993, spec 166 row B9: on 2026-12-01 the refactor workday hold paused
# c-234@boxb, a hand-placed feature seat, because the share read the refactor
# row dfbc8309 that had placed an EARLIER c-234@boxb on 11-28 (ids are reused,
# the hub keeps a week of "placed:" rows). A row counts only while the title of
# the queued brief it names equals the lane's hub scope (first 80 chars).
S18="$T/s18"; D18="$S18/spool/dispatch/briefs"; mkdir -p "$D18" "$S18/asks" "$S18/spool/c-235/lifetime"
printf '# Lane brief: refactor round 13 row 01, r13-01 (claude, simple_coding)\nClass: refactor\n' >"$D18/c002-r13-01-utl-ext.md"
printf '# Lane brief: refactor round 13 row 02\nClass: refactor\n' >"$D18/c002-r13-02.md"
printf '# Lane brief: bug - an old fix\nClass: bug\n' >"$D18/c002-old-bug.md"
printf '# Lane brief: refactor round 13 row 03\nClass: refactor\n' >"$D18/c002-r13-03.md"
printf '# Lane brief: %s\nClass: refactor\n' "$(printf 'x%.0s' $(seq 1 120))" >"$D18/c002-long.md"
printf '# Seat brief: a hand pin\nClass: feature\n' >"$D18/c002-pinned-seat.md"
printf '# Seat brief: a channel topic 75c946e0, a feature seat\nClass: feature\n' >"$S18/spool/c-235/lifetime/brief.md"
jq -n -c --arg long "Lane brief: $(printf 'x%.0s' $(seq 1 75))" '{hub: "ok", lanes: ([
  {agent_id: "c-234", agent_box: "boxb", scope: "Seat brief: a channel topic 75c946e0 - a long seat title"},
  {agent_id: "c-235", agent_box: "boxa", scope: "Seat brief: a channel topic 75c946e0, a feature seat"},
  {agent_id: "c-236", agent_box: "boxb", scope: "Lane brief: refactor round 13 row 02"},
  {agent_id: "c-237", agent_box: "boxb", scope: ""},
  {agent_id: "c-238", agent_box: "boxb", scope: "Lane brief: anything"},
  {agent_id: "c-239", agent_box: "boxb", scope: "Lane brief: refactor round 13 row 03"},
  {agent_id: "c-240", agent_box: "boxb", scope: $long},
  {agent_id: "c-241", agent_box: "boxb", scope: "Seat brief: a hand pin"}]
  | map(. + {state: "live", age_s: 60}))}' >"$S18/lanes.json"
jq -n -c '{asks: [
 {ask_id: "dfbc8309", state: "done", reason: "placed: c-234@boxb", class: "refactor", placement: "claude:c002-r13-01-utl-ext", updated_at: "2026-11-28T02:05:28Z"},
 {ask_id: "e1", state: "done", reason: "placed: c-235@boxa", class: "refactor", placement: "claude:c002-r13-01-utl-ext", updated_at: "2026-11-28T03:00:00Z"},
 {ask_id: "e2", state: "done", reason: "placed: c-236@boxb", class: "refactor", placement: "claude:c002-r13-02", updated_at: "2026-12-01T10:00:00Z"},
 {ask_id: "e3", state: "done", reason: "placed: c-237@boxb", class: "refactor", placement: "claude:c002-r13-01-utl-ext", updated_at: "2026-11-28T04:00:00Z"},
 {ask_id: "e4", state: "done", reason: "placed: c-238@boxb", class: "refactor", placement: "claude:c002-no-brief-here", updated_at: "2026-11-28T05:00:00Z"},
 {ask_id: "e6", state: "done", reason: "placed: c-239@boxb", class: "refactor", placement: "claude:c002-r13-03", updated_at: "2026-12-01T11:00:00Z"},
 {ask_id: "e5", state: "done", reason: "placed: c-239@boxb", class: "bug", placement: "claude:c002-old-bug", updated_at: "2026-11-27T11:00:00Z"},
 {ask_id: "e7", state: "done", reason: "placed: c-240@boxb", class: "refactor", placement: "claude:c002-long", updated_at: "2026-12-01T11:00:00Z"},
 {ask_id: "e8", state: "done", reason: "placed: c-241@boxb", class: "feature", placement: "claude:hand-boxb-c002-pinned-seat", updated_at: "2026-12-01T11:00:00Z"},
 {ask_id: "e9", state: "done", reason: "placed: c-999@boxb", class: "bug", placement: "claude:c002-old-bug", updated_at: "2026-12-01T11:00:00Z"}]}' >"$S18/asks.json"
printf '#!/usr/bin/env bash\ncat %q\n' "$S18/asks.json" >"$S18/hub.sh"; chmod +x "$S18/hub.sh"
# s18 [CODE]: the share of the fixture, CODE run after the functions are sourced (a red control's variant).
s18() {
  env SPOOL_ROOT="$S18/spool" SPOOL_ASKS_DIR="$S18/asks" ASKS_BOX=boxa LANE_FLEET=fx APP_PATH="$T" PROJ_PATH="$PROJ_ROOT" \
    SPAWN_SHARE_LANES_CMD="cat $S18/lanes.json" ASKS_HUB_CMD="$S18/hub.sh" RHYTHM_NOW=2026-01-15T12:00Z bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-asks-open.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    eval "${2:-}"
    spl_spawn_share' _ "$PROJ_ROOT" "${1:-}" 2>"$T/err18"
}
share18="$(s18)"
c18() { jq -r --arg i "$1" '.lanes[] | select(.id == $i) | .class' <<<"$2" 2>/dev/null; }
check "18 today: c-234@boxb, a feature seat on a reused id, the old refactor row's queued brief is another lane -> unknown (was refactor)" "unknown" "$(c18 c-234@boxb "$share18")"
check "18 the same on this box: the stale refactor row is dropped, the lane's own brief says feature" "feature" "$(c18 c-235@boxa "$share18")"
check "18 CONTROL the scope is the queued brief's title: the row counts" "refactor" "$(c18 c-236@boxb "$share18")"
check "18 CONTROL no scope on the lane row, or no queued brief on this box: the row counts as before" "refactor/refactor" "$(c18 c-237@boxb "$share18")/$(c18 c-238@boxb "$share18")"
check "18 two rows of one id: the newest (refactor, listed first) wins, not the older bug" "refactor" "$(c18 c-239@boxb "$share18")"
check "18 a title longer than 80 chars: the first 80 match the scope, the row counts" "refactor" "$(c18 c-240@boxb "$share18")"
check "18 a hand-pinned slug (hand-<box>-) finds its queued brief" "feature" "$(c18 c-241@boxb "$share18")"
check "18 the share: refactor 5, bug 0, feature 2, unknown 1" '{"refactor":5,"bug":0,"feature":2} 1' \
  "$(jq -c '.by | map_values(.n)' <<<"$share18" 2>/dev/null) $(jq -r .unknown <<<"$share18" 2>/dev/null)"
check "18 RED CONTROL the titles not read (the old code): c-234@boxb reads the old refactor row" "refactor" \
  "$(c18 c-234@boxb "$(s18 'spl_spawn_share_titles() { printf "{}"; }')")"
check "18 the titles map: the newest row of each live lane with a queued brief here, keyed by ask id" \
  '{"dfbc8309":"Lane brief: refactor round 13 row 01, r13-01 (claude, simple_coding)","e1":"Lane brief: refactor round 13 row 01, r13-01 (claude, simple_coding)","e2":"Lane brief: refactor round 13 row 02","e3":"Lane brief: refactor round 13 row 01, r13-01 (claude, simple_coding)","e6":"Lane brief: refactor round 13 row 03","e7":"Lane brief: '"$(printf 'x%.0s' $(seq 1 120))"'","e8":"Seat brief: a hand pin"}' \
  "$(SPOOL_ROOT="$S18/spool" bash -c 'source "$1/src/bash/run/spl-spawn-share.func.sh"
     spl_spawn_share_titles "$2" <(jq -c "[.lanes[] | {agent_id, agent_box}]" "$3")' _ "$PROJ_ROOT" "$S18/asks.json" "$S18/lanes.json" | jq -S -c .)"

# 19. the bypass list: the last 24 h, the total of all time -----------------------
mkdir -p "$T/fx19"
cp "$T/fx/lanes.json" "$T/fx/briefs.json" "$T/fx/asks.json" "$T/fx19/"
# DAY is 2026-01-15T12:00Z: h23 is 23 h old, h25 is 25 h old.
jq -n -c '[{at: "2026-01-14T11:00:00Z", ask: "h25-old", msg: "m25", by: "c-001@boxa", state: "logged", lane: "", summary: "s"},
 {at: "2026-01-14T13:00:00Z", ask: "h23-new", msg: "m23", by: "c-001@boxa", state: "logged", lane: "", summary: "s"}]' >"$T/fx19/log.json"
asks19='.bypasses | map(.ask) | join(",")'
rows19='spl_spawn_share_md "$SHARE" | grep -oE "^\| m2[35] " | tr -d "| \n"'
check "19 json: the 23 h old row only" "h23-new" "$(shr "$DAY" 'jq -r "$Q" <<<"$SHARE"' FX="$T/fx19" Q="$asks19")"
check "19 md: the 23 h old row only" "m23" "$(shr "$DAY" "$rows19" FX="$T/fx19")"
check "19 a 48 h window: both rows (json)" "h25-old,h23-new" "$(shr "$DAY" 'jq -r "$Q" <<<"$SHARE"' FX="$T/fx19" Q="$asks19" SPAWN_SHARE_BYPASS_HOURS=48)"
check "19 a 48 h window: both rows (md)" "m25m23" "$(shr "$DAY" "$rows19" FX="$T/fx19" SPAWN_SHARE_BYPASS_HOURS=48)"
for h in 24 48; do
  check "19 window $h h: the first md line and the line count both rows" "1 1" \
    "$(shr "$DAY" 'printf "%s %s" "$(spl_spawn_share_md "$SHARE" | head -1 | grep -c "; 2 bypass(es) of all time")" "$(spl_spawn_share_line "$SHARE" | grep -c "; 2 bypass(es);")"' FX="$T/fx19" SPAWN_SHARE_BYPASS_HOURS="$h")"
done
check "19 no row in the window: the md says so, with the total" "**Bypasses:** none in the last 1 h (2 of all time; more: SPAWN_SHARE_BYPASS_HOURS=<hours>)." \
  "$(shr "$DAY" 'spl_spawn_share_md "$SHARE" | grep "^\*\*Bypasses"' FX="$T/fx19" SPAWN_SHARE_BYPASS_HOURS=1)"
check "19 CONTROL no bypass at all: as before" "**Bypasses:** none recorded." "$(shr "$DAY" 'spl_spawn_share_md "$SHARE" | grep "^\*\*Bypasses"')"
jq -c '. + [{at: null, ask: "h-none", msg: "m0", by: "", state: "logged", lane: "", summary: ""}]' "$T/fx19/log.json" >"$T/fx19/l" && mv "$T/fx19/l" "$T/fx19/log.json"
check "19 a row with no time is not hidden" "h-none,h23-new" "$(shr "$DAY" 'jq -r "$Q" <<<"$SHARE"' FX="$T/fx19" Q="$asks19")"
for h in 0 1.5 x -3 '24 '; do
  check "19 SPAWN_SHARE_BYPASS_HOURS='$h' is refused" "1 1" \
    "$(shr "$DAY" 'spl_spawn_q_init() { :; }; spl_spawn_share() { printf "%s" "$SHARE"; }; o="$(do_spl_spawn_share 2>&1)"; printf "%s %s" "$?" "$(grep -c "FATAL SPAWN_SHARE_BYPASS_HOURS" <<<"$o")"' SPAWN_SHARE_BYPASS_HOURS="$h")"
done

# 20. the refactor work window --------------------------------------------------------
# No cnf under APP_PATH: the default table, Mon-Fri 08-20 Europe/Berlin. DAY is a
# Thursday 13:00 there; SAT the Saturday after, same hour (day phase, no hold).
SAT=2026-01-17T12:00Z
W20='held: work window refactor (08-20 Mon-Fri Europe/Berlin)'
ref20='spl_spawn_share_line "$SHARE" | grep -oE "refactor 3 30% \(band.*bug 2 20% \([^)]*\)"'
md20='spl_spawn_share_md "$SHARE" | grep -E "^\| (refactor \| 3|bug \| 2|feature \| 5) " | cut -d"|" -f6 | tr -d "\n"'
check "20 the line inside the hold: refactor names it, bug does not" "refactor 3 30% (band 10-20%: OVER, $W20), bug 2 20% (band 15-20%: ok)" "$(shr "$DAY" "$ref20")"
check "20 the line on Saturday: as before" "refactor 3 30% (band 10-20%: OVER), bug 2 20% (band 15-20%: ok)" "$(shr "$SAT" "$ref20")"
check "20 the md inside the hold" " OVER, $W20  ok  UNDER " "$(shr "$DAY" "$md20")"
check "20 the md on Saturday: as before" " OVER  ok  UNDER " "$(shr "$SAT" "$md20")"
check "20 UNDER inside the hold is not only UNDER" "refactor 3 30% (band 40-50%: UNDER, $W20), bug 2 20% (band 15-20%: ok)" \
  "$(shr "$DAY" "$ref20" SPAWN_SHARE_BANDS='{"refactor": [40, 50], "bug": [15, 20], "feature": [60, 100]}')"
if command -v yq >/dev/null; then
  printf 'env:\n  rhythm:\n    timezone: Europe/Berlin\n    work_windows:\n      refactor: {enabled: true, start: 14, end: 16, days: [1, 2, 3, 4, 5]}\n' >"$T/ww.yaml"
  check "20 the hours are the cnf table's: 13:00 is outside 14-16" "OVER)" "$(shr "$DAY" 'spl_spawn_share_line "$SHARE" | grep -oE "OVER[^b]*\)"' RHYTHM_CNF="$T/ww.yaml" | cut -d')' -f1))"
  check "20 14:30 is inside 14-16" "1" "$(shr 2026-01-15T13:30Z 'spl_spawn_share_line "$SHARE" | grep -cF "held: work window refactor (14-16 Mon-Fri Europe/Berlin)"' RHYTHM_CNF="$T/ww.yaml")"
else fail "20 yq is required to read the work window table"; fi

echo "$fails failure(s)"
((fails == 0))
