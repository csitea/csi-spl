#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7921 (spec 003 OQ-13, contracts/limits.md) -- what the hub of
#          dev and prd keeps, read from the rendered 030 tfvars (the env
#          terraform gives Cloud Run):
#            - #alerts 168h (7 days), every other channel 2160h (90 days);
#            - a committed delivery row lives at least as long as the longest
#              message (store/retention.go), or a reader loses a message that
#              is still there.
#          CONTROLS: 720h channels, 2160h alerts, a 720h or an unset committed
#          window (the hub's default is 720h) are each refused.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
CNF="$PROJ_ROOT/../csi-spl-cnf/csi-spl"

# hours <Nh> -> N; "" for anything else (the cnf writes these three in hours)
hours() { [[ "$1" =~ ^([1-9][0-9]*)h$ ]] && echo "${BASH_REMATCH[1]}" || echo ""; }

# keeps <alerts> <channels> <committed> -> 0 when the three meet the rule
keeps() {
  local a c d
  a="$(hours "$1")" c="$(hours "$2")" d="$(hours "$3")"
  [[ -n "$a" && -n "$c" && -n "$d" ]] || return 1
  (( a == 168 && c == 2160 && d >= c && d >= a ))
}

for env in dev prd; do
  read -r a c d < <(sed -nE 's/^environment_variables[[:space:]]*=[[:space:]]*//p' "$CNF/$env/tf/030-cloud-run-hub.vars.tfvars" |
    python3 -c 'import json,sys
e = json.loads(sys.stdin.read() or "{}")
print(*(e.get("SPOOL_HUB_" + k) or "unset" for k in ("RETENTION_ALERTS", "RETENTION_CHANNELS", "COMMITTED_RETENTION")))')
  if keeps "${a:-}" "${c:-}" "${d:-}"; then pass "$env 030: alerts $a, channels $c, committed deliveries $d"
  else fail "$env 030: alerts '${a:-}' channels '${c:-}' committed '${d:-}': want 168h, 2160h and >= 2160h (ENV=$env ./run -a do_tpl_gen)"; fi
done

keeps 168h 2160h 2160h && pass "CONTROL 168h 2160h 2160h passes" || fail "CONTROL 168h 2160h 2160h refused"
keeps 168h 720h 2160h && fail "CONTROL 720h channels passed" || pass "CONTROL 720h channels is refused"
keeps 2160h 2160h 2160h && fail "CONTROL 2160h alerts passed" || pass "CONTROL 2160h alerts is refused"
keeps 168h 2160h 720h && fail "CONTROL 720h committed passed" || pass "CONTROL 720h committed is refused"
keeps 168h 2160h unset && fail "CONTROL unset committed passed" || pass "CONTROL unset committed is refused"

[[ $fails -eq 0 ]] && echo "PASS: all hub-retention-030.tst.sh assertions" || { echo "FAIL: $fails"; exit 1; }
