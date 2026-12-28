#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: every jq / gh --jq call of csi-spl-orc that parses a time
#          (fromdate, fromdateiso8601, strptime | mktime) runs under TZ=UTC
#          (SPL-7980, spec 207 T03). jq 1.6 shifts such a time by an hour on a
#          summer date when TZ is a zone with summer time; jq 1.7 does not, so
#          a wrong result shows on some boxes only. This test reads the same on
#          every jq: the caller's own zone is Europe/Helsinki.
#   1. no such line lacks the "TZ=UTC jq" mark (the static control of spec 207
#      section 2.1), so a new call site is seen
#   2. the call each such line belongs to does carry the TZ=UTC prefix, so a
#      mark alone does not pass; a line of a helper that only prints jq defs
#      counts for each call that takes the helper in
#   3. a jq stub records the zone real calls were handed: a plain call, one
#      behind xargs, one that takes its defs from a helper, and gh
#   RED CONTROL: a copy without the prefixes: checks 2 and 3 name every site
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
# no \> or \b: mawk knows neither and would skip a plain fromdate
TIME_RX='fromdate|strptime\("'
# the functions that print jq defs with a time parse in them, run no jq
HELPERS='spl_box_room_jq|_dt_jq_keys|spl_spawn_q_p1_jq'

# code_files <root> - the shell files whose calls are checked
code_files() { find "$1/lib" "$1/src/bash/run" "$1/src/bash/features" "$1/src/bash/scripts" -name '*.sh' ! -path '*/tests/*' 2>/dev/null | sort; }

# bare_calls <root> - "<file>:<line>" of each time parse whose own call has no
# TZ=UTC prefix; the last line is "sites <n>"
bare_calls() {
  code_files "$1" | xargs -d '\n' grep -lE "$TIME_RX|$HELPERS" | xargs -d '\n' awk -v rx="$TIME_RX" -v helpers="$HELPERS" '
    FNR == 1 { cmd = 0; inhelper = 0 }
    $0 ~ ("^(" helpers ")\\(\\)") { inhelper = 1 }
    /^}/ { inhelper = 0; cmd = 0 }
    /^[[:space:]]*#/ { next }
    # the newest line that starts a jq or gh --jq call, and its prefix
    /(^|[^[:alnum:]_.\/"$-])(jq -|_rco_gh api )/ { cmd = FNR; ok = ($0 ~ /TZ=UTC (xargs -0 -r )?(jq -|_rco_gh api )/) }
    !inhelper && ($0 ~ rx || $0 ~ ("\\$\\((" helpers ")\\)")) {
      n++; if (!cmd || !ok) print FILENAME ":" FNR
    }
    END { print "sites " n + 0 }'
}

# --- 1. the static control of spec 207 section 2.1 --------------------------
bare=$(code_files "$PROJ_ROOT" | xargs -d '\n' grep -nE "$TIME_RX" | grep -v 'TZ=UTC' | grep -vE ':[0-9]+:[[:space:]]*#')
[[ -z "$bare" ]] && pass "1. no time parse without its TZ=UTC mark" \
  || { fail "1. a time parse with no TZ=UTC: run its jq under TZ=UTC and mark the line"; sed 's/^/    | /' <<<"$bare"; }

# --- 2. the prefix is on the call itself ------------------------------------
got=$(bare_calls "$PROJ_ROOT"); sites=$(sed -n 's/^sites //p' <<<"$got")
[[ "$got" == "sites $sites" && "$sites" -ge 50 ]] && pass "2. all $sites time parses run in a call with the TZ=UTC prefix" \
  || { fail "2. a time parse whose call has no TZ=UTC prefix (of $sites sites, at least 50 expected)"; sed 's/^/    | /' <<<"$got"; }

# --- 3. the zone real calls were handed -------------------------------------
mkdir -p "$T/stub" "$T/msgs" "$T/spool/c-900/inbox"
JQ_REAL=$(command -v jq); export JQ_REAL TZ_LOG="$T/tz.log"
cat >"$T/stub/jq" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == *fromdate* ]] && echo "${TZ:-unset}" >>"$TZ_LOG"
exec "$JQ_REAL" "$@"
STUB
cat >"$T/stub/gh" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == *fromdate* ]] && echo "${TZ:-unset}" >>"$TZ_LOG"
exit 1
STUB
chmod +x "$T/stub/"*
echo '{"ask_id":"a1","state":"done","topic":"t-spl-1","reason":"placed: c-1","created_at":"2026-07-01T00:00:00Z","updated_at":"2026-07-01T00:05:00Z"}' >"$T/msgs/a.json"

echo '{"kind": "result", "msg_id": "m1", "from": "c-900", "ts": "2026-07-01T00:00:00Z"}' >"$T/spool/c-900/inbox/m.json"

# zones <root> - "<call> <zone>" per call, "none" when it never ran
zones() {
  local name file cmd z
  while IFS='|' read -r name file cmd; do
    : >"$TZ_LOG"
    env PATH="$T/stub:$PATH" TZ=Europe/Helsinki bash -c 'do_log() { :; }; source "$1"; T=$2; eval "$3"' \
      _ "$1/src/bash/run/$file.func.sh" "$T" "$cmd" >"$T/out-$name" 2>&1
    z=$(sort -u "$TZ_LOG" | paste -sd,); echo "$name ${z:-none}"
  done <<'CALLS'
plain|report-delivery-throughput|echo '[]' >"$T/runs.json"; DT_CI_RUNS="$T/runs.json" _dt_red "$T" 0 1
helper-defs|report-delivery-throughput|_dt_ask_events 0 9999999999 <"$T/msgs/a.json"
xargs|spl-done-claim-check|spl_done_claim_results "$T/spool" 0 9999999999 b1 /dev/null
gh|route-ci-overflow|_rco_hosted_wait
CALLS
}

# --- 3 runs, then the RED CONTROL: the same checks on a copy, no prefixes ---
zones "$PROJ_ROOT" >"$T/got"
while read -r name zone; do
  if [[ "$zone" == UTC ]]; then pass "3. $name: the call runs under TZ=UTC"
  else fail "3. $name: the call was handed '$zone', not UTC"; sed 's/^/    | /' "$T/out-$name"; fi
done <"$T/got"

mkdir -p "$T/red/src/bash"
cp -r "$PROJ_ROOT/lib" "$T/red/lib"; cp -r "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/src/bash/features" "$PROJ_ROOT/src/bash/scripts" "$T/red/src/bash/"
code_files "$T/red" | xargs -d '\n' sed -i -E 's/TZ=UTC ((xargs -0 -r )?jq -|_rco_gh api )/\1/'
n=$(bare_calls "$T/red" | grep -vc '^sites ')
[[ "$n" == "$sites" ]] && pass "RED CONTROL: without the prefixes check 2 names all $n time parses, the marks still there" \
  || fail "RED CONTROL: check 2 names $n of $sites time parses"
zones "$T/red" >"$T/got-red"
n=$(grep -c ' Europe/Helsinki$' "$T/got-red")
[[ "$n" == 4 && "$(grep -c . "$T/got")" == 4 ]] && pass "RED CONTROL: without the prefixes all 4 calls run under Europe/Helsinki" \
  || { fail "RED CONTROL: $n of 4 calls lost the zone"; sed 's/^/    | /' "$T/got-red"; }

[[ $fails -eq 0 ]] && echo "PASS: all jq-fromdate-utc.tst.sh assertions" || echo "FAIL: $fails assertion(s) in jq-fromdate-utc.tst.sh"
[[ $fails -eq 0 ]]
