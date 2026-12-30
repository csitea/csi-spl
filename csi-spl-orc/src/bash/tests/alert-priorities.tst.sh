#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-10195 (spec 175 section 3.5): every alert has a priority.
#     1. cnf env.ops_alarms.priorities: every row is 1..5, and the rendered
#        dev / prd json carry the same rows
#     2. the table of spec 175 section 3.5 and the cnf are the same
#     3. every file that posts into #alerts is a caller in that table, so a new
#        poster fails here until its alert has a row
#     4. every literal DESK_ALERT_KIND=<kind> in the code is a row of the cnf
#   RED CONTROLS: a planted poster with no row, a planted kind with no row.
# What the post does with a kind: desk-actions.tst.sh.
#------------------------------------------------------------------------------
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../../../.." && pwd)
CNF="$REPO/csi-spl-cnf/csi-spl"
SPEC="$REPO/csi-spl-doc/specs/175-alert-root-causes-99-9/spec.md"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

rows() { yq -r '.env.ops_alarms.priorities // {} | to_entries | .[] | .key + " " + (.value | tostring)' "$1" | sort; }
rows "$CNF/all.env.yaml" >"$T/cnf"
[[ -s "$T/cnf" ]] && ! grep -qvE '^[a-z0-9]+(-[a-z0-9]+)* [1-5]$' "$T/cnf" &&
  pass "1. every cnf row is a kind and 1..5 ($(wc -l <"$T/cnf") rows)" || fail "1. the cnf rows" "$(cat "$T/cnf")"
for f in dev prd; do
  [[ "$(rows "$CNF/$f.env.json")" == "$(cat "$T/cnf")" ]] && pass "1. $f.env.json has the same rows" || fail "1. $f.env.json differs: run do_tpl_gen"
done

sed -n '/^### 3\.5 /,/^## 4\./p' "$SPEC" | grep -E '^\| `[a-z0-9-]+` \| [1-5] \|' >"$T/table"
sed -E 's/^\| `([a-z0-9-]+)` \| ([1-5]) \|.*/\1 \2/' "$T/table" | sort >"$T/spec"
d="$(diff "$T/cnf" "$T/spec")" && pass "2. spec 175 section 3.5 and the cnf agree" || fail "2. spec 175 and the cnf differ" "$d"

# The shared doors: they post what a caller hands them and have no row.
DOORS='spl-ops-alarm-channel.func.sh spl-alert-prio.func.sh spl-alerts-note.func.sh spl-fleet-notice.func.sh spl-desk-reply.func.sh
  spl-alert-issue-tick.func.sh channel_move_status.go'
POSTS='DESK_CHANNEL="?alerts|"DESK_CHANNEL", "alerts"|do_spl_fleet_notice|do_spl_alerts_note|spl_asks_alert_post|spl_fleet_alert_post|spl_ops_alarm_channel|PROBE_ALERT_CHANNEL|spl_weekly_alert_post|spl_lane_alert_raise|FleetAlertsChannel'
DIRS=(csi-spl-orc/lib csi-spl-orc/src csi-spl-iac/src csi-spl-utl/src csi-spl-api/src)
posters() {  # ROOT -> the files that post into #alerts, no tests
  ( cd "$1" && grep -rlE --include='*.sh' --include='*.py' --include='*.rs' --include='*.go' \
      --exclude='*_test.go' --exclude-dir=tests --exclude-dir=target -- "$POSTS" "${DIRS[@]}" 2>/dev/null )
}
no_row() {  # < files -> those no table row names as a caller
  local f b
  while read -r f; do
    b="${f##*/}"; [[ "$b" != main.rs ]] || b=spl-orch-watch/src/main.rs
    [[ " $(tr '\n' ' ' <<<"$DOORS") " == *" $b "* ]] || grep -qF "\`$b\`" "$T/table" || echo "$f"
  done
}
posters "$REPO" >"$T/posters"
miss="$(no_row <"$T/posters")"
(( $(wc -l <"$T/posters") >= 20 )) && [[ -z "$miss" ]] && pass "3. every one of $(wc -l <"$T/posters") posters is a caller in the table" ||
  fail "3. a file posts into #alerts and no row of spec 175 section 3.5 names it" "$miss"
mkdir -p "$T/r/csi-spl-orc/src"; echo 'X=1 DESK_CHANNEL=alerts ./run -a do_spl_desk_post' >"$T/r/csi-spl-orc/src/new-alarm.sh"
[[ "$(posters "$T/r" | no_row)" == csi-spl-orc/src/new-alarm.sh ]] && pass "3. RED CONTROL: a new poster with no row is found" || fail "3. red control"

kinds() { ( cd "$1" && grep -rhoE --include='*.sh' --include='*.rs' --include='*.py' --include='*.md' --exclude-dir=tests --exclude-dir=target \
  'DESK_ALERT_KIND(=|", ")"?[a-z0-9-]+' "${DIRS[@]}" 2>/dev/null ) | sed -E 's/^DESK_ALERT_KIND(=|", ")"?//' | sort -u; }
unknown() { local k; while read -r k; do grep -q "^$k " "$T/cnf" || echo "$k"; done; }
bad="$(kinds "$REPO" | unknown)"
[[ -z "$bad" ]] && pass "4. every kind named in the code has a row" || fail "4. a kind with no row" "$bad"
echo 'DESK_ALERT_KIND=never-heard ./run -a do_spl_desk_post' >"$T/r/csi-spl-orc/src/k.sh"
[[ "$(kinds "$T/r" | unknown)" == never-heard ]] && pass "4. RED CONTROL: an unknown kind is found" || fail "4. red control"

(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
