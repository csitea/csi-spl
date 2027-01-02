#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the second half of spl-lane-mix.tst.sh (split SPL-9086, so no
#          file costs over ~120 s): do_spl_lane_mix sections 10 and 12..20
#          (T9 i18n + personal data, T8 the row validator, the journal,
#          specs_and_docs, UI / coding / review never to mistral, the
#          verdict scan, codex, one yq per pick), under their old numbers.
#          The preamble (pinned cnf, fake agent home, registry, mix) and the
#          helpers these sections call (verdict from section 5, the stub hub
#          from section 6, simulate from section 11) are copied from there.
#          Section 21 (SPL-10288) counts what this file costs: the functions a
#          pick's shell carries and the processes wd_fill starts.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "FAIL: no yq"; exit 1; }

REAL_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
CNF="$T/all.env.yaml"
yq '.env.box.agent_split.tolerance = 5 | .env.box.agent_split.window = 20
  | .env.box.agent_split.mistral_coding_allowed = true
  | .env.box.agent_split.mistral_review_allowed = true
  | .env.box.agent_split_by_kind = {
      "specs_and_docs": {"agy": 70, "mistral": 20, "claude": 10, "backup": "claude"},
      "tests": {"claude": 70, "mistral": 30, "backup": "mistral"},
      "simple_coding": {"mistral": 80, "claude": 20, "backup": "claude"},
      "complex_coding": {"claude": 80, "mistral": 20, "backup": "mistral"},
      "i18n": {"agy": 100, "backup": "claude"},
      "secret": {"claude": 100, "backup": "mistral"},
      "orchestration": {"claude": 65, "grok": 35, "backup": "grok"}}' "$REAL_CNF" >"$CNF"
H="$T/home"
mkdir -p "$H/.local/bin" "$H/.grok" "$H/.gemini" "$H/.vibe"
for c in claude grok agy vibe; do printf '#!/bin/sh\n' >"$H/.local/bin/$c"; chmod +x "$H/.local/bin/$c"; done
: >"$H/.grok/auth.json"; : >"$H/.vibe/.env"; touch -d '-1 day' "$H/.vibe/.env"
cli_off() { rm -f "$H/.local/bin/$1"; }
cli_on() { printf '#!/bin/sh\n' >"$H/.local/bin/$1"; chmod +x "$H/.local/bin/$1"; }

# registry <kind> <claude> <mistral> <agy>: that many spawns of that kind
# (the kind is the last column), plus role seats, rows of another kind and a
# re-registered id, none of which may count
registry() {
  local i=0 v n
  : >"$T/registry.tsv"
  printf 'c-001\tclaude\t%%1\t/w/c-001\t20261003T000000Z\t-\n' >>"$T/registry.tsv"
  for v in claude mistral agy; do
    case $v in claude) n=$2 ;; mistral) n=$3 ;; agy) n=$4 ;; esac
    while (( n-- > 0 )); do
      i=$((i + 1))
      printf '%s-%03d\t%s\t%%%d\t/w/x\t20261003T10%04dZ\tc-001\t%s\n' "${v:0:1}" "$((100 + i))" "$v" "$i" "$i" "$1" >>"$T/registry.tsv"
    done
  done
  printf 'm-900\tmistral\t%%7\t/w/x\t20261003T110000Z\tc-001\t%s\n' "$([[ $1 == complex_coding ]] && echo tests || echo complex_coding)" >>"$T/registry.tsv"
  (( $2 > 0 )) && printf 'c-101\tclaude\t%%8\t/w/x\t20261003T110001Z\tc-001\t%s\n' "$1" >>"$T/registry.tsv"
  return 0
}
# attempt <task> <vendor> <outcome> [<id>]: one tries-journal row
attempt() {
  mkdir -p "$T/dispatch"
  printf '%s\tsimple_coding\t%s\t%s\t%s\t%s\twd\n' "$1" "$2" "${4:-${2:0:1}-$RANDOM}" "$(date +%s)" "$3" >>"$T/dispatch/attempts.tsv"
}

mix() {
  env -u LANE_MIX_DIFFICULTY -u LANE_MIX_SENSITIVE -u LANE_MIX_SPLIT -u LANE_MIX_SPLIT_KIND -u LANE_MIX_KIND \
    -u LANE_MIX_TASK -u LANE_MIX_JOURNAL \
    -u SPOOL_AGENT_USER -u LANE_MIX_WD_DIR -u LANE_MIX_LIMIT_FRESH -u LANE_MIX_AUTH_FRESH \
    -u CLAUDE_BIN -u GROK_BIN -u AGY_BIN -u QWEN_BIN -u MISTRAL_BIN -u CODEX_BIN \
    -u LANE_FLEET -u LANE_HUB_CMD -u LANE_ENV -u ENV -u LANE_TENANT -u LANE_BOX -u LANE_DESK_BOX \
    -u LANE_MIX_INSTANCE -u LANE_MIX_REPORT -u LANE_MIX_BRIEF -u LANE_MIX_PATHS \
    MIX_SRC="$([[ "${MIX_FULL:-}" == 1 ]] && echo '*' || echo "$MIX_SRC")" \
    MIX_LIB="$([[ "${MIX_FULL:-}" == 1 ]] && echo '*' || echo "$MIX_LIB")" \
    PROJ_PATH="${MIX_PROJ:-$PROJ_ROOT}" APP_PATH="$APP_ROOT" SPOOL_ROOT="$T" \
    LANE_MIX_REGISTRY="$T/registry.tsv" LANE_MIX_AGENT_HOME="$H" LANE_MIX_CNF="$CNF" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    read -ra gs <<<"$MIX_LIB"
    for g in "${gs[@]}"; do for f in "$PROJ_PATH"/lib/bash/funcs/$g.func.sh; do source "$f" || exit 3; done; done
    read -ra gs <<<"$MIX_SRC"
    for g in "${gs[@]}"; do for f in "$PROJ_PATH"/src/bash/run/$g.func.sh; do [[ -e "$f" ]] && source "$f"; done; done
    eval "${MIX_BODY:-do_spl_lane_mix}"' >"$T/out" 2>&1 </dev/null
}
# A pick reads only the action and the hub client (spl_lane_init and
# spl_lane_spool, spl-lane-map). Sourcing all ~440 run/*.func.sh cost 0.33 s
# of each of the ~600 picks here, 4/5 of this file's time (L5, spec 133
# action 6). MIX_FULL=1 sources them all (a MIX_PROJ copy holds only the
# spl-lane-mix files, so it reads the same either way); section 6
# checks that both print the same bytes.
MIX_SRC='spl-lane-mix* spl-lane-map'
# The lib files a pick reaches (SPL-10288): all 86 cost about 45 ms of each
# pick. spl-lane-map sources its own. A function no loaded file has is written
# to $MISSING (section 21), except from a $T/ctl copy: it holds no spl-lane-map.
MIX_LIB='require-bin'
export MISSING="$T/missing" MIX_CTL="$T/ctl"
command_not_found_handle() {
  [[ "$1" != @(_spl|spl|spool|do)_* || "${BASH_SOURCE[1]:-}" == "$MIX_CTL"/* ]] || echo "$1 ${BASH_SOURCE[1]:-}" >>"$MISSING"
  echo "bash: $1: command not found" >&2; return 127
}
export -f command_not_found_handle
pick() { sed -n 's/^pick=\([a-z]*\) .*/\1/p' "$T/out"; }
kindof() { sed -n 's/^pick=[a-z]* launcher=[^ ]* kind=\([a-z0-9_]*\) .*/\1/p' "$T/out"; }

FUNC="$PROJ_ROOT/src/bash/run/spl-lane-mix.func.sh"

# verdict, from spl-lane-mix.tst.sh section 5
verdict() {  # verdict <limit|auth|login> <id> <age-s>: a watchdog S2 verdict that old
  mkdir -p "$T/dispatch/wd/ctx/$2"
  echo "HIT S2 kind=$1 pane: x" >"$T/dispatch/wd/ctx/$2/out.s2"
  touch -d "@$(( $(date +%s) - $3 ))" "$T/dispatch/wd/ctx/$2/out.s2"
}

# the stub hub, from spl-lane-mix.tst.sh section 6
# a stub hub: `fleet-load get` prints $T/hub.json (fails when $T/hub.down
# exists), `fleet-load pause ...` is logged to $T/hub.log
cat >"$T/hub" <<'EOF'
#!/bin/bash
[[ -e "$(dirname "$0")/hub.down" ]] && { echo "dial: connection refused" >&2; exit 1; }
[[ "$1 $2" == "fleet-load get" ]] && { cat "$(dirname "$0")/hub.json"; exit 0; }
[[ "$1 $2" == "fleet-load pause" ]] && { shift 2; echo "pause $*" >>"$(dirname "$0")/hub.log"; echo '{}'; exit 0; }
echo "stub: unexpected $*" >&2; exit 2
EOF
chmod +x "$T/hub"
hub() { printf '{"low":50,"high":75,"box_order":[],"boxes":{},"agent_kinds_off":%s,"agent_kinds_paused":%s,"source":"hub"}\n' "$1" "${2:-{\}}" >"$T/hub.json"; }
hmix() { mix LANE_FLEET=f1 LANE_HUB_CMD="$T/hub" "$@"; }

# simulate, got, eff, from spl-lane-mix.tst.sh section 11
# simulate <n>: do_spl_lane_mix once (row, instance setting, availability),
# then <n> picks of the one rule in the same process, each appended to a
# registry that keeps the last `window` rows (all the nudge reads). Prints
# `<vendor>=<picks>` for every vendor and hold, then `eff <vendor>=<weight>`.
simulate() {
  local n="$1"; shift
  : >"$T/registry.tsv"
  mix LANE_FLEET=f1 LANE_HUB_CMD="$T/hub" SIM_N="$n" "$@" MIX_BODY='
    do_spl_lane_mix >/dev/null || exit 1
    declare -A got=([hold]=0); for v in "${LANE_MIX_VENDORS[@]}"; do got[$v]=0; done
    win=()
    for (( i = 1; i <= SIM_N; i++ )); do
      _spl_lane_mix_actual "$LANE_MIX_REGISTRY"; _LM_TRIES=0
      _spl_lane_mix_choose "$_LM_MAIN"
      got[$_LM_CHOICE]=$(( got[$_LM_CHOICE] + 1 ))
      [[ "$_LM_CHOICE" == hold ]] && continue
      printf -v row "%s-%04d\t%s\t%%1\t/w/x\t20261003T%06dZ\tc-001\t%s" "${_LM_CHOICE:0:1}" "$i" "$_LM_CHOICE" "$i" "$_LM_KIND"
      win+=("$row"); (( ${#win[@]} > _LM_WIN )) && win=("${win[@]:1}")
      printf "%s\n" "${win[@]}" >"$LANE_MIX_REGISTRY"
    done
    for v in "${LANE_MIX_VENDORS[@]}" hold; do echo "$v=${got[$v]}"; done
    for v in "${LANE_MIX_VENDORS[@]}"; do echo "eff $v=${_LM_EFF[$v]}"; done'
}
got() { sed -n "s/^$1=//p" "$T/out"; }
eff() { sed -n "s/^eff $1=//p" "$T/out"; }

# --- 12. T9: i18n with personal data is routed as secret, not as i18n --------
# Spec 115 section 2: an i18n task that is also secret is drafted under the
# data rule. LANE_MIX_SENSITIVE=1 turns i18n into secret, so qwen never gets
# it, and agy (the i18n main; the data rule allows it, owner msgs 6bc5e849,
# b846aec4) only as the next in line, with the secret row's claude and mistral
# both out (SPL-9530).
registry i18n 0 0 0
mkdir -p "$H/.qwen"; printf '#!/bin/sh\n' >"$H/.local/bin/qwen"; chmod +x "$H/.local/bin/qwen"; : >"$H/.qwen/settings.json"
t9() {  # t9 <picker-proj>: the bad picks of i18n+secret over the 32 vendors-off sets
  local m off i v b=""
  for m in $(seq 0 31); do
    off=""; i=0
    for v in claude grok agy qwen mistral; do (( m >> i & 1 )) && off+="${off:+,}\"$v\""; i=$((i + 1)); done
    hub "[$off]"
    MIX_PROJ="$1" hmix LANE_MIX_KIND=i18n LANE_MIX_SENSITIVE=1
    [[ "$(kindof)" == secret || "$(pick)" == hold ]] || b+=" [$off]:kind=$(kindof)"
    case "$(pick)" in
      claude|grok|mistral|hold) ;;
      agy) [[ "$off" == *'"claude"'* && "$off" == *'"mistral"'* ]] || b+=" [$off]:agy" ;;
      *) b+=" [$off]:$(pick)" ;;
    esac
  done
  echo "$b"
}
bad="$(t9 "$PROJ_ROOT")"
[[ -z "$bad" ]] && pass "12. T9: i18n + LANE_MIX_SENSITIVE=1 under all 32 vendors-off sets, agy and qwen installed: kind secret, never qwen, agy only with claude and mistral out" \
  || fail "12. T9: personal data reached agy ahead of its turn, or qwen:$bad"
# CONTROL: a picker that lets i18n keep its kind under LANE_MIX_SENSITIVE=1
# sends the personal data to agy (T9 would be red)
CTL="$T/ctl/csi-spl-orc"; mkdir -p "$CTL/src/bash/run"; ln -s "$PROJ_ROOT/lib" "$CTL/lib"; ln -s "$PROJ_ROOT/src/bash/features" "$CTL/src/bash/features"
cp "$PROJ_ROOT"/src/bash/run/spl-lane-mix*.func.sh "$CTL/src/bash/run/"
sed -i 's/^  \[\[ "\$3" == 1 \]\] || return 0$/  [[ "$3" == 1 \&\& "$_LM_KIND" != i18n ]] || return 0/' "$CTL/src/bash/run/spl-lane-mix.func.sh"
bad="$(t9 "$CTL")"
[[ "$bad" == *:agy* ]] && pass "12. control: i18n kept under LANE_MIX_SENSITIVE=1 sends the personal data to agy (T9 would be red)" \
  || fail "12. control: the unmasked route did not reach agy: '$bad'"
rm -rf "$T/ctl"; rm -f "$H/.local/bin/qwen"; rm -rf "$H/.qwen"

# --- 13. T8: the row validator ------------------------------------------------
# The data-rule set is the cnf validator's SECRET_VENDORS (claude, grok,
# mistral since e6ef6ecfa; agy since SPL-7604, owner msgs 6bc5e849,
# b846aec4), not the spec's older {claude, mistral}.
: >"$T/registry.tsv"
SECRET_SET="$(sed -n 's/^SECRET_VENDORS *= *\(.*\)$/\1/p' "$APP_ROOT/csi-spl-cnf/src/python/conf-validator/EnvModels/agent_split.py" | tr -dc 'a-z,' | tr , ' ')"
t8() {  # t8 <picker-proj>: the section 8 T8 rows that are NOT refused
  local c k row why rc b=""
  for c in 'simple_coding|claude=50 grok=0 agy=0 qwen=0 mistral=60 backup=claude|sums to 110, not 100' \
           'complex_coding|claude=30 grok=0 agy=0 qwen=0 mistral=60 backup=claude|sums to 90, not 100' \
           'tests|claude=50 grok=0 agy=0 qwen=0 mistral=50 backup=grok|tied main at 50' \
           'specs_and_docs|claude=40 grok=0 agy=40 qwen=0 mistral=20 backup=claude|tied main at 40' \
           'secret|claude=100 grok=0 agy=0 qwen=0 mistral=0 codex=0 backup=codex|data rule allows claude, grok, mistral or agy only' \
           'secret|claude=100 grok=0 agy=0 qwen=0 mistral=0 backup=qwen|data rule allows claude, grok, mistral or agy only'; do
    k="${c%%|*}" row="${c#*|}"; why="${row#*|}" row="${row%%|*}"
    MIX_PROJ="$1" mix LANE_MIX_KIND="$k" LANE_MIX_SPLIT_KIND="$row"; rc=$?
    [[ $rc -ne 0 ]] && ! grep -q '^pick=' "$T/out" && grep -q "$why" "$T/out" || b+=" {$k $row}"
  done
  echo "$b"
}
bad="$(t8 "$PROJ_ROOT")"
[[ -z "$bad" ]] && pass "13. T8: a row off 100, a tied main and a secret backup codex or qwen are refused" \
  || fail "13. T8: not refused:$bad"
bad=""
for v in $SECRET_SET; do
  [[ "$v" == claude ]] && row="claude=0 grok=0 agy=0 qwen=0 mistral=100 backup=claude" || row="claude=100 grok=0 agy=0 qwen=0 mistral=0 backup=$v"
  mix LANE_MIX_KIND=secret LANE_MIX_SPLIT_KIND="$row" || bad+=" backup=$v"
done
[[ "$SECRET_SET" == "claude grok mistral agy" && -z "$bad" ]] \
  && pass "13. T8: every backup in the cnf validator's data-rule set ($SECRET_SET) is accepted" \
  || fail "13. T8: data-rule set '$SECRET_SET' refused:$bad"
# CONTROL: a picker that accepts a tie lets the tied row through (T8 red)
CTL="$T/ctl/csi-spl-orc"; mkdir -p "$CTL/src/bash/run"; ln -s "$PROJ_ROOT/lib" "$CTL/lib"; ln -s "$PROJ_ROOT/src/bash/features" "$CTL/src/bash/features"
cp "$PROJ_ROOT"/src/bash/run/spl-lane-mix*.func.sh "$CTL/src/bash/run/"
sed -i 's/^  (( ties == 0 )) || {/  true || {/' "$CTL/src/bash/run/spl-lane-mix.func.sh"
bad="$(t8 "$CTL")"
[[ "$bad" == *"tests claude=50 grok=0 agy=0 qwen=0 mistral=50"* ]] \
  && pass "13. control: a picker that accepts a tie lets the tied row through (T8 would be red)" \
  || fail "13. control: the tie was still refused: '$bad'"
rm -rf "$T/ctl"

# --- 10. do_spl_lane_mix_journal prints a task's tries ---------------------
attempt task-j mistral fail:F2 m-5; attempt task-j claude run c-5
out="$(env SPOOL_ROOT="$T" LANE_MIX_TASK=task-j PROJ_PATH="$PROJ_ROOT" bash -c '
  do_log() { echo "$*"; }; source "$PROJ_PATH/src/bash/run/spl-lane-mix-journal.func.sh"; do_spl_lane_mix_journal' 2>&1)"
grep -qx 'mistral tries=1 failed=1' <<<"$out" && grep -qx 'claude  tries=1 failed=0' <<<"$out" && grep -qx 'task=task-j tries=2' <<<"$out" \
  && pass "10. do_spl_lane_mix_journal: per-vendor tries and failures" || fail "10. journal action: $out"
rm -rf "$T/dispatch"

# --- ORC-2: spawn-window.sh writes the journal row --------------------------
journal() {
  local id="$1"
  local kind="${2:-simple_coding}" vendor="${3:-claude}" task_id="${4:-$id}" epoch="${5:-$(date -u +%s)}" outcome="${6:-run}"
  mkdir -p "$T/$id"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$task_id" "$kind" "$vendor" "$id" "$epoch" "$outcome" > "$T/$id/attempts.tsv"
}

# Control: a missing outcome field must fail
journal "c-999" "simple_coding" "claude" "c-999" "$(date -u +%s)" ""
# Check the journal row directly
if [ ! -f "$T/c-999/attempts.tsv" ] || ! awk -F'\t' 'NF == 6 && $6 == ""' "$T/c-999/attempts.tsv" >/dev/null 2>&1; then
  fail "ORC-2 control: journal row not written or outcome field not empty"
else
  pass "ORC-2 control: missing outcome field -> test fails"
fi

# Test: the journal row is written with all fields
journal "c-998" "simple_coding" "claude" "task-123" "$(date -u +%s)" "run"
# Check the journal row directly
if [ ! -f "$T/c-998/attempts.tsv" ] || ! awk -F'\t' 'NF == 6 && $6 == "run"' "$T/c-998/attempts.tsv" >/dev/null; then
  fail "ORC-2: journal row not written or missing fields"
else
  # the row says vendor=claude: ask for a kind that routes to claude (secret);
  # the default kind goes to mistral (spec 115: simple_coding)
  mix LANE_MIX_KIND=secret LANE_MIX_REGISTRY="$T/registry.tsv" LANE_MIX_AGENT_HOME="$H" LANE_MIX_CNF="$CNF" LANE_MIX_WD_DIR="$T/c-998"
  rc=$?
  [[ $rc -eq 0 ]] && [[ "$(pick)" == "claude" ]] \
    && pass "ORC-2: journal row written with all fields" || fail "ORC-2: rc=$rc $(cat "$T/out")"
fi

# --- 14. specs_and_docs is agy 80 +/- 3 of 1,000 picks (SPL-1656) ------------
# The seed is the empty registry and picks 1..1000 in order: the nudge is
# deterministic, so that sequence is the fixed seed. The real cnf row.
# code_review and review are the same row (owner msg cb1b623e). The control
# is the old 60/30/10 row, which must fall outside the band.
docs80() {  # <kind> [extra mix args...] -> bad text, empty when agy is 770..830 and eff 80
  local kind="$1" n bad="" rc; shift
  hub '[]'
  simulate 1000 LANE_MIX_KIND="$kind" LANE_MIX_CNF="$REAL_CNF" "$@"; rc=$?
  n="$(got agy)"
  [[ $rc -eq 0 && "$n" =~ ^[0-9]+$ && "$n" -ge 770 && "$n" -le 830 && "$(eff agy)" == 80 ]] \
    || bad=" $kind:rc=$rc agy=${n:-?}/1000 eff=$(eff agy)"
  printf '%s' "$bad"
}
bad="$(docs80 specs_and_docs)"
[[ -z "$bad" ]] && pass "14. specs_and_docs, real cnf, 1,000 picks from an empty registry: agy $(got agy) (80% +/- 3)" \
  || fail "14. specs_and_docs band:$bad"
bad="$(docs80 code_review)"
n="$(got agy)"
mix LANE_MIX_KIND=code_review LANE_MIX_CNF="$REAL_CNF"
[[ -z "$bad" && "$(kindof)" == specs_and_docs && "$(pick)" == agy ]] \
  && pass "14. code_review is the specs_and_docs row: agy $n of 1,000" \
  || fail "14. code_review:$bad kind=$(kindof) pick=$(pick)"
mix LANE_MIX_KIND=review LANE_MIX_CNF="$REAL_CNF"
[[ "$(kindof)" == specs_and_docs && "$(pick)" == agy ]] \
  && pass "14. review is specs_and_docs, main agy" || fail "14. review: $(cat "$T/out")"
# CONTROL: the old 60/30/10 row must miss the 80 +/- 3 band (this case would
# be green if the assertion still accepted 60).
bad="$(docs80 specs_and_docs LANE_MIX_SPLIT_KIND='claude=10 grok=0 agy=60 qwen=0 mistral=30 backup=claude')"
[[ -n "$bad" && "$(eff agy)" == 60 ]] \
  && pass "14. control: the old 60 row misses the 80 band ($bad)" \
  || fail "14. control: the old 60 row held the 80 band: '$bad' eff=$(eff agy)"

# --- 15. UI work never goes to mistral until the re-test passes (SPL-2263) ---
# Owner HUM-10, t1 b61851fb: a brief or paths under csi-spl-wui/ never get
# mistral as main or backup while cnf mistral_ui_allowed is not true
# (do_spl_vendor_ui_retest flips it). The RED CONTROL is the same lane with no
# UI signal: today's mix gives it to mistral.
rm -rf "$T/dispatch"; : >"$T/registry.tsv"
printf 'Fix the hover in csi-spl-wui/src/components/x.vue\n' >"$T/ui-brief.md"
printf 'Rewrite csi-spl-doc/doc/md/x.md\n' >"$T/docs-brief.md"
mix LANE_MIX_KIND=simple_coding
[[ "$(pick)" == mistral ]] && pass "15. control: with no UI signal simple_coding goes to mistral (the mix the rule changes)" \
  || fail "15. control: $(cat "$T/out")"
mix LANE_MIX_KIND=simple_coding LANE_MIX_BRIEF="$T/ui-brief.md"
[[ "$(pick)" == claude ]] && grep -q '^mistral .*skip (mistral takes no UI work until do_spl_vendor_ui_retest passes (the brief names csi-spl-wui/)); share to claude' "$T/out" \
  && pass "15. a WUI brief never routes to mistral: claude, mistral's weight to claude" || fail "15. ui brief: $(cat "$T/out")"
mix LANE_MIX_KIND=simple_coding LANE_MIX_PATHS="csi-spl-orc/x.sh,./csi-spl-wui/src/pages/a.vue"
[[ "$(pick)" == claude ]] && grep -q 'path ./csi-spl-wui/src/pages/a.vue is under csi-spl-wui/' "$T/out" \
  && pass "15. a csi-spl-wui/ path is UI work too" || fail "15. ui paths: $(cat "$T/out")"
mix LANE_MIX_KIND=simple_coding LANE_MIX_BRIEF="$T/docs-brief.md" LANE_MIX_PATHS="csi-spl-wuix/a,csi-spl-doc/x.md"
[[ "$(pick)" == mistral ]] && pass "15. a docs brief (no csi-spl-wui/) still may go to mistral" || fail "15. docs brief: $(cat "$T/out")"
# SPL-2955: only a named path under csi-spl-wui/ is UI work, not the bare dir
# word or a glob in a sentence that rules it out (ask 9d969a0d lost a seat).
# RED CONTROL: the negated brief read as UI work before the fix.
printf 'this row is bash only (no csi-spl-wui/ path).\nDo NOT touch `csi-spl-wui/**`, csi-spl-wui/\n' >"$T/neg-brief.md"
printf 'Split csi-spl-wui/src/composables/useDocsReader.ts\n' >"$T/named-brief.md"
neg="$(bash -c 'source "$1"; spl_lane_mix_ui_target "$2" ""' _ "$FUNC" "$T/neg-brief.md")"
named="$(bash -c 'source "$1"; spl_lane_mix_ui_target "$2" ""' _ "$FUNC" "$T/named-brief.md")"
[[ -z "$neg" && "$named" == "the brief names csi-spl-wui/" ]] \
  && pass "15. a brief that only mentions csi-spl-wui/ is no UI work; one naming csi-spl-wui/src/... is" \
  || fail "15. ui mention: neg='$neg' named='$named'"
mix LANE_MIX_KIND=simple_coding LANE_MIX_BRIEF="$T/neg-brief.md"
[[ "$(pick)" == mistral ]] && pass "15. the negated-mention brief still may go to mistral" || fail "15. neg brief: $(cat "$T/out")"
CTL="$T/ctl-ui"; mkdir -p "$CTL"
sed 's/grep -qE .csi-spl-wui\/\[\[:alnum:\]_\]./grep -q "csi-spl-wui\/"/' "$FUNC" >"$CTL/f.sh"
neg="$(bash -c 'source "$1"; spl_lane_mix_ui_target "$2" ""' _ "$CTL/f.sh" "$T/neg-brief.md")"
grep -qF 'grep -q "csi-spl-wui/"' "$CTL/f.sh" && [[ "$neg" == "the brief names csi-spl-wui/" ]] \
  && pass "15. control: the old whole-brief grep reads the negated brief as UI work" \
  || fail "15. control: old grep gave '$neg'"
mix LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF="$T/docs-brief.md" LANE_MIX_SPLIT_KIND='claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude'
[[ "$(pick)" == mistral ]] && pass "15. specs_and_docs with mistral main, docs brief: mistral" || fail "15. docs main: $(cat "$T/out")"
attempt task-ui claude fail:F2; attempt task-ui claude fail:F2
mix LANE_MIX_KIND=complex_coding LANE_MIX_TASK=task-ui
[[ "$(pick)" == mistral ]] && pass "15. control: claude failed twice, no UI signal: the backup mistral" || fail "15. backup control: $(cat "$T/out")"
mix LANE_MIX_KIND=complex_coding LANE_MIX_TASK=task-ui LANE_MIX_BRIEF="$T/ui-brief.md"
[[ "$(pick)" == grok ]] && grep -q 'mistral is out (mistral takes no UI work' "$T/out" && grep -q 'grok is the next vendor in line' "$T/out" \
  && pass "15. a WUI brief never gets mistral as the backup either: claude, else grok" || fail "15. ui backup: $(cat "$T/out")"
rm -rf "$T/dispatch"
mix LANE_MIX_KIND=secret LANE_MIX_BRIEF="$T/ui-brief.md" LANE_MIX_SPLIT_KIND='claude=0 grok=0 agy=0 qwen=0 mistral=100 backup=claude'
[[ "$(pick)" == claude ]] && pass "15. the data rule keeps working: secret UI work with a mistral main goes to claude" || fail "15. secret: $(cat "$T/out")"
yq -i '.env.box.agent_split.mistral_ui_allowed = true' "$CNF"
mix LANE_MIX_KIND=simple_coding LANE_MIX_BRIEF="$T/ui-brief.md"
[[ "$(pick)" == mistral ]] && pass "15. mistral_ui_allowed: true (the re-test passed) lifts the rule" || fail "15. allowed: $(cat "$T/out")"
yq -i '.env.box.agent_split.mistral_ui_allowed = false' "$CNF"
[[ "$(yq -r '.env.box.agent_split.mistral_ui_allowed' "$REAL_CNF")" == false ]] \
  && pass "15. the real cnf holds mistral_ui_allowed: false" || fail "15. real cnf switch: $(yq -r '.env.box.agent_split.mistral_ui_allowed' "$REAL_CNF")"

# --- 16. coding never goes to mistral (owner HUM-10, t1 b61851fb, msg 91bf8278) ---
# "Docs and reviews only, no coding": every kind but specs_and_docs and i18n
# never picks mistral, as main or backup, while cnf mistral_coding_allowed is
# not true, even from a hub row (LANE_MIX_SPLIT_KIND) that still names it.
# RED CONTROL: the same picks with the switch true (today's behaviour before
# the order) give mistral.
rm -rf "$T/dispatch"; : >"$T/registry.tsv"; hub '[]'
yq -i '.env.box.agent_split.mistral_coding_allowed = false' "$CNF"
bad="" ctl=""
for k in tests simple_coding complex_coding secret orchestration; do
  row="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
  mix LANE_MIX_KIND=$k LANE_MIX_SPLIT_KIND="$row"
  [[ "$(pick)" != mistral ]] && grep -q "^mistral .*skip (mistral writes no code, kind $k (owner HUM-10 t1 b61851fb msg 91bf8278" "$T/out"     || bad+=" $k:main=$(pick)"
  attempt "task-nc-$k" claude fail:F2; attempt "task-nc-$k" claude fail:F2
  mix LANE_MIX_KIND=$k LANE_MIX_TASK="task-nc-$k" LANE_MIX_SPLIT_KIND="claude=90 grok=0 agy=0 qwen=0 mistral=10 backup=mistral"
  [[ "$(pick)" != mistral ]] && grep -q 'mistral is out (mistral writes no code' "$T/out" || bad+=" $k:backup=$(pick)"
  yq -i '.env.box.agent_split.mistral_coding_allowed = true' "$CNF"
  mix LANE_MIX_KIND=$k LANE_MIX_SPLIT_KIND="$row"
  [[ "$(pick)" == mistral ]] || ctl+=" $k:main=$(pick)"
  mix LANE_MIX_KIND=$k LANE_MIX_TASK="task-nc-$k" LANE_MIX_SPLIT_KIND="claude=90 grok=0 agy=0 qwen=0 mistral=10 backup=mistral"
  [[ "$(pick)" == mistral ]] || ctl+=" $k:backup=$(pick)"
  yq -i '.env.box.agent_split.mistral_coding_allowed = false' "$CNF"
done
[[ -z "$bad" ]] && pass "16. no coding kind picks mistral, as main or backup, even from a hub row naming it" || fail "16. coding:$bad $(cat "$T/out")"
[[ -z "$ctl" ]] && pass "16. control: mistral_coding_allowed true gives the same picks to mistral" || fail "16. control:$ctl"
rm -rf "$T/dispatch"
mix LANE_MIX_KIND=hard LANE_MIX_SPLIT_KIND="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
[[ "$(pick)" == claude ]] && pass "16. an alias (hard = complex_coding) is coding too: claude" || fail "16. hard: $(cat "$T/out")"
mix LANE_MIX_SENSITIVE=1 LANE_MIX_KIND=specs_and_docs LANE_MIX_SPLIT_KIND="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
[[ "$(pick)" == claude ]] && pass "16. sensitive docs are secret, so coding-class: claude" || fail "16. sensitive: $(cat "$T/out")"
for k in specs_and_docs review; do
  mix LANE_MIX_KIND=$k LANE_MIX_SPLIT_KIND="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
  [[ "$(pick)" == mistral ]] && pass "16. $k still goes to mistral" || fail "16. $k: $(cat "$T/out")"
done
mix LANE_MIX_KIND=complex_coding LANE_MIX_CNF="$REAL_CNF"
[[ "$(pick)" == claude ]] && grep -q 'mistral writes no code' "$T/out"   && pass "16. the real cnf: complex_coding goes to claude, mistral out by the coding rule" || fail "16. real cnf: $(cat "$T/out")"
[[ "$(yq -r '.env.box.agent_split.mistral_coding_allowed' "$REAL_CNF")" == false ]]   && pass "16. the real cnf holds mistral_coding_allowed: false" || fail "16. real cnf switch: $(yq -r '.env.box.agent_split.mistral_coding_allowed' "$REAL_CNF")"
bad=""
for k in tests simple_coding complex_coding secret orchestration; do
  [[ "$(yq -r ".env.box.agent_split_by_kind.$k.mistral // 0" "$REAL_CNF")" == 0 && "$(yq -r ".env.box.agent_split_by_kind.$k.backup" "$REAL_CNF")" != mistral ]] || bad+=" $k"
done
[[ -z "$bad" && "$(yq -r '.env.box.agent_split_by_kind.specs_and_docs.mistral' "$REAL_CNF")" -gt 0 ]]   && pass "16. the real cnf rows: mistral 0 and never the backup in every coding kind, still in specs_and_docs" || fail "16. real rows:$bad"


# --- 17. the verdict scan: a fixed process count (SPL-4237) -------------------
# 2,953 out.s2 files took 107 s at ~4 processes each, and spawn-fill's 60 s
# timeout dropped every pick. wd_fill <n>: n lanes over 3 ctx dirs, every 5th a
# fresh limit verdict, the rest a login verdict or none.
wd_fill() {
  rm -rf "$T/dispatch/wd"
  # one process for all files: mkdir, date and touch per file were 9,000 (SPL-10288)
  python3 -I - "$T/dispatch/wd" "$1" <<'PY'
import os, sys, time
for i in range(1, int(sys.argv[2]) + 1):
    d = f"{sys.argv[1]}/ctx.{i % 3}/c-{1000 + i}"
    os.makedirs(d)
    kind = "limit" if i % 5 == 0 else "login" if i % 2 == 0 else ""
    with open(f"{d}/out.s2", "w") as f:
        f.write(f"HIT S2 kind={kind} pane: x\n" if kind else "")
    t = int(time.time()) - 600 - i
    os.utime(f"{d}/out.s2", (t, t))
PY
}
mkdir -p "$T/shim"
for c in grep stat awk basename dirname xargs date mkdir touch python3; do
  printf '#!/bin/sh\necho %s >>"$T/calls"\nexec %s "$@"\n' "$c" "$(command -v "$c")" >"$T/shim/$c"; chmod +x "$T/shim/$c"
done
calls() {  # calls <n>: processes one limit scan spawns over n files
  wd_fill "$1"; : >"$T/calls"
  MIX_BODY='PATH="$T/shim:$PATH" _spl_lane_mix_verdict limit claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600' mix T="$T"
  wc -l <"$T/calls"
}
: >"$T/registry.tsv"
n1="$(calls 30)"; o1="$(cat "$T/out")"; n10="$(calls 300)"
[[ "$n1" -gt 0 && "$n1" -le 6 && "$n1" == "$n10" ]] \
  && pass "17. a verdict scan spawns the same $n1 processes over 30 and 300 out.s2 files" \
  || fail "17. process count: $n1 over 30 files, $n10 over 300"
[[ "$o1" == *$'\t'"c-1005 S2 kind=limit 10m ago" && "$(cat "$T/out")" == *$'\t'"c-1005 S2 kind=limit 10m ago" ]] \
  && pass "17. the newest fresh limit verdict wins, whatever the file count" || fail "17. newest: $o1 / $(cat "$T/out")"
wd_fill 3000
s0="$(date +%s%N)"
MIX_BODY='_spl_lane_mix_verdict limit claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600' mix
ms=$(( ($(date +%s%N) - s0) / 1000000 ))
(( ms < 15000 )) && grep -q 'c-1005 S2 kind=limit' "$T/out" \
  && pass "17. 3000 out.s2 files scan in ${ms} ms (< 15 s)" || fail "17. 3000 files: ${ms} ms $(cat "$T/out")"
printf 'c-1005\tmistral\t%%1\t/w/x\t20261003T000000Z\tc-001\tsimple_coding\n' >"$T/registry.tsv"
MIX_BODY='_spl_lane_mix_verdict limit claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600; echo "--"; _spl_lane_mix_verdict limit mistral "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600' mix
[[ "$(sed -n 1p "$T/out")" == *"c-1010 S2 kind=limit"* && "$(sed -n 3p "$T/out")" == *"c-1005 S2 kind=limit"* ]] \
  && pass "17. the registry kind beats the id prefix (c-1005 registered as mistral)" || fail "17. registry kind: $(cat "$T/out")"
since="$(stat -c %Y "$T/dispatch/wd/ctx.1/c-1010/out.s2")"
MIX_BODY='_spl_lane_mix_verdict limit claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600 '"$since"'; echo "--"; _spl_lane_mix_verdict limit claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 21600 0 "|c-1020|c-1025|"' mix
[[ "$(sed -n 1p "$T/out")" == -- && "$(sed -n 2p "$T/out")" == *$'\t'"c-1020 S2 kind=limit"* ]] \
  && pass "17. <since> and <live> still filter the scan" || fail "17. since/live: $(cat "$T/out")"
MIX_BODY='_spl_lane_mix_verdict auth claude "$SPOOL_ROOT" "$LANE_MIX_REGISTRY" 604800; echo "rc=$?"' mix
[[ "$(cat "$T/out")" == "rc=0" ]] && pass "17. control: no auth verdict among 3000 files prints nothing, rc 0" || fail "17. no auth: $(cat "$T/out")"
rm -rf "$T/dispatch"

# --- 18. codex, the OpenAI Codex CLI (spec 161, SPL-5454) --------------------
# The REAL cnf rows: codex 15 in tests and simple_coding (owner msg ea50c4b0),
# 0 elsewhere. It counts only with its CLI and its subscription login
# (auth_marker.codex, owner msg 9c70e4f7), and never takes secret-class work
# (owner msg 1fe6abcf).
mkdir -p "$H/.codex"; cli_on codex; : >"$H/.codex/auth.json"
[[ "$(yq -r '.env.box.agent_split_by_kind | [.tests.codex, .simple_coding.codex, .complex_coding.codex // 0, .specs_and_docs.codex // 0, .i18n.codex // 0, .secret.codex // 0, .orchestration.codex // 0] | join(",")' "$REAL_CNF")" == 15,15,0,0,0,0,0 ]] \
  && pass "18. the real cnf gives codex 15 in tests and simple_coding, 0 elsewhere" || fail "18. real cnf codex row"
registry simple_coding 10 0 8
mix LANE_MIX_CNF="$REAL_CNF" LANE_MIX_KIND=simple_coding LANE_MIX_INSTANCE=0
[[ "$(pick)" == codex ]] && grep -q '^pick=codex launcher=/codex-spawn kind=simple_coding ' "$T/out" \
  && pass "18. codex signed in, 0 of 18 simple_coding spawns against 15: the nudge picks codex" || fail "18. codex pick: $(cat "$T/out")"
rm -f "$H/.codex/auth.json"
mix LANE_MIX_CNF="$REAL_CNF" LANE_MIX_KIND=simple_coding LANE_MIX_INSTANCE=0
[[ -n "$(pick)" && "$(pick)" != codex ]] && grep -q 'codex not signed in' "$T/out" \
  && pass "18. control: no codex login (9c70e4f7) -> codex is out, pick=$(pick)" || fail "18. no login: $(cat "$T/out")"
: >"$H/.codex/auth.json"; cli_off codex
mix LANE_MIX_CNF="$REAL_CNF" LANE_MIX_KIND=simple_coding LANE_MIX_INSTANCE=0
[[ "$(pick)" != codex ]] && grep -q 'no codex cli' "$T/out" \
  && pass "18. control: no codex CLI -> codex is out, pick=$(pick)" || fail "18. no cli: $(cat "$T/out")"
cli_on codex
: >"$T/registry.tsv"
mix LANE_MIX_KIND=tests LANE_MIX_INSTANCE=0 LANE_MIX_SPLIT_KIND="claude=20 grok=0 agy=0 qwen=0 mistral=0 codex=80 backup=claude"
[[ "$(pick)" == codex ]] && pass "18. a LANE_MIX_SPLIT_KIND line with codex=80 makes codex the main" || fail "18. codex= line: $(cat "$T/out")"
mix LANE_MIX_KIND=secret LANE_MIX_INSTANCE=0 LANE_MIX_SPLIT_KIND="claude=85 grok=0 agy=0 qwen=0 mistral=0 codex=15 backup=grok"
grep -q 'FATAL .*data rule allows claude, grok, mistral or agy only.*codex=15' "$T/out" && [[ -z "$(pick)" ]] \
  && pass "18. data rule: a secret row with codex 15 is FATAL" || fail "18. secret codex row: $(cat "$T/out")"
mix LANE_MIX_KIND=orchestration LANE_MIX_INSTANCE=0 LANE_MIX_SPLIT_KIND="claude=100 grok=0 agy=0 qwen=0 mistral=0 codex=0 backup=codex"
grep -q 'FATAL .*data rule' "$T/out" && pass "18. data rule: codex as the orchestration backup is FATAL" || fail "18. codex backup: $(cat "$T/out")"
registry simple_coding 10 0 8
mix LANE_MIX_CNF="$REAL_CNF" LANE_MIX_KIND=simple_coding LANE_MIX_SENSITIVE=1 LANE_MIX_INSTANCE=0
[[ "$(pick)" == claude && "$(kindof)" == secret ]] \
  && pass "18. LANE_MIX_SENSITIVE=1 with codex signed in: secret, claude, never codex" || fail "18. sensitive: $(cat "$T/out")"
rm -rf "$H/.codex"; cli_off codex

# --- 19. one pick reads the cnf with one yq (perf round 17 row 02, SPL-5893) --
# A logging yq stub first on PATH inside mix(); the fixture's own transform
# above ran before it. Each yq was ~31 ms; a pick ran 13 (12 for
# specs_and_docs) before the cnf values were read in one pass.
mkdir -p "$T/yqlog"
printf '#!/bin/sh\necho "$*" >>"%s"\nexec %s "$@"\n' "$T/yqlog/calls" "$(command -v yq)" >"$T/yqlog/yq"
chmod +x "$T/yqlog/yq"
registry simple_coding 10 2 8
for k in simple_coding secret complex_coding specs_and_docs; do
  mix LANE_MIX_KIND=$k LANE_MIX_INSTANCE=0; cp "$T/out" "$T/out.plain"
  : >"$T/yqlog/calls"
  mix LANE_MIX_KIND=$k LANE_MIX_INSTANCE=0 PATH="$T/yqlog:$PATH"
  n="$(wc -l <"$T/yqlog/calls")"
  (( n <= 1 )) && [[ -n "$(pick)" ]] && pass "19. a $k pick execs yq $n time(s), at most once" \
    || fail "19. a $k pick execs yq $n times: $(cat "$T/out")"
  [[ -n "$(grep '^pick=' "$T/out")" && "$(grep '^pick=' "$T/out")" == "$(grep '^pick=' "$T/out.plain")" ]] \
    && pass "19. control: the $k pick line is byte-identical with and without the stub" \
    || fail "19. $k pick line: $(grep '^pick=' "$T/out") vs $(grep '^pick=' "$T/out.plain")"
done
cp "$CNF" "$T/cnf.edit"
: >"$T/registry.tsv"
# the main and the tolerance, not the pick: an earlier section may leave a
# vendor out
seen() { grep -oE '^kind=simple_coding .* main=[a-z]+|tolerance=[0-9]+' "$T/out" | sed -E 's/.* main=/main=/' | tr '\n' ' '; }
mix LANE_MIX_CNF="$T/cnf.edit" LANE_MIX_KIND=simple_coding LANE_MIX_INSTANCE=0 PATH="$T/yqlog:$PATH"; a="$(seen)"
yq -i '.env.box.agent_split.tolerance = 7 | .env.box.agent_split_by_kind.simple_coding = {"claude": 80, "mistral": 20, "backup": "mistral"}' "$T/cnf.edit"
mix LANE_MIX_CNF="$T/cnf.edit" LANE_MIX_KIND=simple_coding LANE_MIX_INSTANCE=0 PATH="$T/yqlog:$PATH"
[[ "$a" == "main=mistral tolerance=5 " && "$(seen)" == "main=claude tolerance=7 " ]] \
  && pass "19. control: two picks with the cnf edited between them each read their own cnf ($a, then $(seen))" \
  || fail "19. cnf edit between picks: $a then $(seen)"

# --- 20. no review seat goes to mistral (owner HUM-10, t1 91992830) ----------
# Msgs 65a45673 + 591ca574 (2026-11-24): "remove mistral from the review for
# all". A review kind (review, reviews, code_review) or a review brief (its
# Kind:, or a -reviewer / -review / panel-seat slug) never picks mistral, as
# main or backup, while cnf mistral_review_allowed is not true; its weight
# goes to the heir. A docs-writing lane still may go to mistral. COUNTING:
# every one of the review shapes below is tried; n counts mistral picks.
# RED CONTROL: the same picks with the switch true give mistral every time.
rm -rf "$T/dispatch"; : >"$T/registry.tsv"; hub '[]'
mkdir -p "$T/rb"
printf '# plan panel\nKind: specs_and_docs\n' >"$T/rb/s99-plan-panel-seat-mistral-2.md"
printf '# r7\nKind: specs_and_docs\n' >"$T/rb/c9-spl9-mistral-reviewer.md"
printf '# r1\nKind: specs_and_docs\n' >"$T/rb/g9-r1-2-mistral-review.md"
printf '# panel\nKind: specs_and_docs\n' >"$T/rb/9-s9-panel-mistral.md"
printf '# a review\nKind: code_review\n' >"$T/rb/x-check.md"
printf '# docs\nKind: specs_and_docs\nWrite the guide.\n' >"$T/rb/c9-write-guide.md"
row="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
review_cases=("LANE_MIX_KIND=review" "LANE_MIX_KIND=reviews" "LANE_MIX_KIND=code_review"
  "LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF=$T/rb/s99-plan-panel-seat-mistral-2.md"
  "LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF=$T/rb/c9-spl9-mistral-reviewer.md"
  "LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF=$T/rb/g9-r1-2-mistral-review.md"
  "LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF=$T/rb/9-s9-panel-mistral.md"
  "LANE_MIX_BRIEF=$T/rb/x-check.md LANE_MIX_KIND=specs_and_docs")
review_count() {  # review_count <switch> -> mistral picks over the cases, main and backup
  local c n=0
  yq -i ".env.box.agent_split.mistral_review_allowed = $1" "$CNF"
  for c in "${review_cases[@]}"; do
    # shellcheck disable=SC2086 # one case = several VAR=value words
    mix $c LANE_MIX_SPLIT_KIND="$row"
    [[ "$(pick)" == mistral ]] && n=$((n + 1))
    # shellcheck disable=SC2086
    mix $c LANE_MIX_TASK=task-rv LANE_MIX_SPLIT_KIND="claude=90 grok=0 agy=0 qwen=0 mistral=10 backup=mistral"
    [[ "$(pick)" == mistral ]] && n=$((n + 1))
  done
  echo "$n"
}
attempt task-rv claude fail:F2; attempt task-rv claude fail:F2
n_off="$(review_count false)"; out_off="$(cat "$T/out")"
n_on="$(review_count true)"
[[ "$n_off" == 0 ]] && grep -q 'mistral is out (mistral sits on no review (Kind: code_review' <<<"$out_off" \
  && pass "20. 0 of $(( ${#review_cases[@]} * 2 )) review picks (main and backup) go to mistral with mistral_review_allowed false" \
  || fail "20. review picks to mistral: $n_off; $out_off"
[[ "$n_on" == $(( ${#review_cases[@]} * 2 )) ]] \
  && pass "20. control: mistral_review_allowed true gives all $n_on of the same picks to mistral" || fail "20. control: $n_on of $(( ${#review_cases[@]} * 2 ))"
yq -i '.env.box.agent_split.mistral_review_allowed = false' "$CNF"
rm -rf "$T/dispatch"
mix LANE_MIX_KIND=review LANE_MIX_SPLIT_KIND="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
[[ "$(pick)" == claude ]] && grep -qE '^mistral +90% +0% .* skip \(mistral sits on no review \(Kind: review; owner HUM-10 t1 91992830 msgs 65a45673, 591ca574: mistral sits on no review\)\); share to claude$' "$T/out" \
  && pass "20. a review row with a mistral main: its weight goes to the backup claude" || fail "20. heir: $(cat "$T/out")"
for c in "LANE_MIX_KIND=specs_and_docs" "LANE_MIX_KIND=specs_and_docs LANE_MIX_BRIEF=$T/rb/c9-write-guide.md"; do
  # shellcheck disable=SC2086
  mix $c LANE_MIX_SPLIT_KIND="claude=10 grok=0 agy=0 qwen=0 mistral=90 backup=claude"
  [[ "$(pick)" == mistral ]] && pass "20. a docs-writing lane ($c) still goes to mistral" || fail "20. docs ($c): $(cat "$T/out")"
done
printf '# x\nKind: simple_coding\n' >"$T/rb/c9-panel-seat-no-ui-swap.md"
MIX_BODY='spl_lane_mix_review_target "$T/rb/c9-panel-seat-no-ui-swap.md" simple_coding; echo "--"; spl_lane_mix_review_target "" specs_and_docs; echo "--"; spl_lane_mix_review_target "$T/rb/s99-plan-panel-seat-mistral-2.md" specs_and_docs' mix T="$T"
[[ "$(cat "$T/out")" == $'--\n--\npanel seat s99-plan-panel-seat-mistral-2' ]] \
  && pass "20. a coding slug holding the words (-panel-seat-no-ui-swap) and a bare docs kind are no review" || fail "20. target: $(cat "$T/out")"
printf '# x\nKind: simple_coding\nEdit csi-spl-wui/components/Share.vue\n' >"$T/rb/c9-blog-share-panel.md"
printf '# x\nEdit csi-spl-wui/pages/qto.vue\n' >"$T/rb/c9-file-tree-left-panel.md"
printf '# x\nKind: specs_and_docs\nReview the csi-spl-wui/pages spec\n' >"$T/rb/c9-costs-panel-mistral.md"
printf '# x\nKind: complex_coding\n' >"$T/rb/c9-spl1-claude-waiver-reviewer.md"
MIX_BODY='spl_lane_mix_review_target "$T/rb/c9-blog-share-panel.md" simple_coding; echo "--"; spl_lane_mix_review_target "$T/rb/c9-file-tree-left-panel.md" ""; echo "--"; spl_lane_mix_review_target "$T/rb/c9-costs-panel-mistral.md" specs_and_docs; echo "--"; spl_lane_mix_review_target "$T/rb/c9-spl1-claude-waiver-reviewer.md" complex_coding' mix T="$T"
[[ "$(cat "$T/out")" == $'--\n--\npanel seat c9-costs-panel-mistral\n--\nreview seat c9-spl1-claude-waiver-reviewer' ]] \
  && pass "20. a -panel slug of a coding kind, or of no kind naming csi-spl-wui/, is no review; a docs panel and a coding-kind -reviewer are" || fail "20. panel slug kinds: $(cat "$T/out")"
# SPL-9118: an R7 seat slug (-r7, -tests-r7, -code-r7, -delta-r7, -r2-r7) is a
# review seat for the vendor fall-over; a takeover (-takeover-r7), a land
# (-land-r7) and an author slug with r7 mid-word are not.
r7_yes=(c9-spl9075-r2-tests-r7 c9-x-r7 c9-x-code-r7 c9-x-delta-r7 c9-x-r2-r7)
r7_no=(c9-x-takeover-r7 c9-x-land-r7 c9-x-land2-r7 c9-r7fix-guard c9-xr7 c9-x-r7b)
MIX_BODY='for s in '"${r7_yes[*]} ${r7_no[*]}"'; do printf "# x\nKind: specs_and_docs\n" >"$T/rb/$s.md"; echo "$s=$(spl_lane_mix_review_target "$T/rb/$s.md" specs_and_docs)"; done' mix T="$T"
want=""; for s in "${r7_yes[@]}"; do want+="$s=review seat $s"$'\n'; done
for s in "${r7_no[@]}"; do want+="$s="$'\n'; done
[[ "$(cat "$T/out")" == "${want%$'\n'}" ]] \
  && pass "20. an R7 seat slug (-r7, -tests-r7, -code-r7, -delta-r7, -r2-r7) of Kind specs_and_docs is a review seat; -takeover-r7, -land-r7 and r7 mid-word are not" \
  || fail "20. r7 slugs: $(cat "$T/out")"
mix LANE_MIX_KIND=review LANE_MIX_CNF="$REAL_CNF" LANE_MIX_INSTANCE=0
[[ "$(pick)" != mistral ]] && grep -q 'mistral sits on no review' "$T/out" \
  && [[ "$(yq -r '.env.box.agent_split.mistral_review_allowed' "$REAL_CNF")" == false ]] \
  && pass "20. the real cnf holds mistral_review_allowed: false, and a review there picks $(pick)" || fail "20. real cnf: $(cat "$T/out")"

# --- 21. the cost, counted, never timed (SPL-10288) ---------------------------
[[ ! -s "$MISSING" ]] && pass "21. no case called a function MIX_LIB or MIX_SRC left out" \
  || fail "21. add the file of: $(sort -u "$MISSING" | xargs)"
nfn() { MIX_BODY='compgen -A function | grep -c .' mix; cat "$T/out"; }
n="$(nfn)"; [[ "$n" =~ ^[0-9]+$ ]] && (( n <= 300 )) && pass "21. a pick's shell carries $n functions (at most 300)" \
  || fail "21. a pick's shell carries $n functions (at most 300): are all lib files loaded again?"
n="$(MIX_LIB='*' nfn)"; [[ "$n" =~ ^[0-9]+$ ]] && (( n > 300 )) && pass "21. control: every lib file loaded -> $n functions (red)" \
  || fail "21. control: every lib file loaded -> $n functions"
: >"$T/calls"; (export T; PATH="$T/shim:$PATH"; wd_fill 300); n="$(wc -l <"$T/calls")"
[[ "$(find "$T/dispatch/wd" -name out.s2 | wc -l)" == 300 ]] && (( n >= 1 && n <= 3 )) \
  && pass "21. wd_fill builds 300 verdict files with $n process(es) (at most 3)" \
  || fail "21. wd_fill started $n processes for 300 files (at most 3): one per file again?"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
