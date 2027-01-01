#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-10195 (spec 175 section 3.5): every alert has a priority.
#     1. cnf env.ops_alarms.priorities: every row is 1..5, and the rendered
#        dev / prd json carry the same rows
#     2. the table of spec 175 section 3.5 and the cnf are the same
#     3. every file that posts into #alerts is a caller in that table, so a new
#        poster fails here until its alert has a row
#     4. every literal DESK_ALERT_KIND=<kind> in the code is a row of the cnf
#     5. every script caller of the table names its row's kind in its code;
#        LEFT is the short list of those that do not yet
#     6. the kind arrives at the post: direct, through do_spl_alerts_note,
#        through an `env -i` hop (as sudo) and through ./run; a stray
#        DESK_ALERT_KIND of an outer call never does
#     7. part 3: the marks (no kind, a kind with no row) leave the alert tick's
#        fingerprint (alert-issue-fold.py norm) as it was, and only the new
#        post (do_spl_desk_post) adds one: no reply, no edit
#   RED CONTROLS: a planted poster with no row, a planted kind with no row, a
#   planted caller with no kind, a mark out of brackets, a planted marker.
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

# 5. LEFT, each with its reason: fleet_tokens.go is part 4, the delivery probe posts as a person through the
# browser socket, which takes no kind (spec 175 section 3.5).
LEFT=' fleet_tokens.go spl-workspace-delivery-probe.func.sh '
callers() {  # < table rows -> "<kind> <file>", one per caller file
  local kind cell f
  while IFS='|' read -r _ kind _ _ _ cell _; do
    for f in $(grep -oE '`[^`]+\.(sh|rs|go)`' <<<"$cell" | tr -d '`'); do echo "$(tr -d '` ' <<<"$kind") $f"; done
  done
}
names_kind() { grep -vE '^[[:space:]]*(#|//)' "$2" | grep -E "(^|:-|[^A-Za-z0-9_-])$1([^A-Za-z0-9_-]|\$)" >/dev/null; }  # KIND FILE
silent() {  # ROOT < "<kind> <file>" -> the callers that do not name their kind
  local kind f p
  while read -r kind f; do
    [[ "$LEFT" != *" $f "* ]] || continue
    p="$(cd "$1" && find "${DIRS[@]}" -path "*/$f" -not -path '*/tests/*' 2>/dev/null | sed -n 1p)"
    [[ -n "$p" ]] && names_kind "$kind" "$1/$p" || echo "$kind $f"
  done
}
callers <"$T/table" >"$T/callers"
bad="$(silent "$REPO" <"$T/callers")"
(( $(wc -l <"$T/callers") >= 30 )) && [[ -z "$bad" ]] && pass "5. every caller names its kind, but:$LEFT" || fail "5. a caller does not name its kind" "$bad"
printf '# box-back\nDESK_CHANNEL=alerts ./run -a do_spl_desk_post\n' >"$T/r/csi-spl-orc/src/quiet.sh"
[[ "$(echo 'box-back quiet.sh' | silent "$T/r")" == "box-back quiet.sh" ]] && pass "5. RED CONTROL: a caller with no kind is found" || fail "5. red control"

# 6. stubbed runs: <kind> <text> of each post, with a stray kind around them
RUN="$REPO/csi-spl-orc/src/bash/run"; export SEEN="$T/seen" DESK_ALERT_KIND=stray
do_log() { :; }
do_spl_desk_post() { echo "${DESK_ALERT_KIND:-none} $DESK_BODY" >>"$SEEN"; }
printf '#!/usr/bin/env bash\necho "${DESK_ALERT_KIND:-none} $DESK_BODY" >>"%s"\n' "$SEEN" >"$T/run"; chmod +x "$T/run"
for f in spl-deploy-lag-alarm spl-alerts-note spl-workspace-offsite-scrub spl-weekly-limit-alert spl-dispatch-lease spl-rotate-lib spl-lane-map spl-wd-takeover; do
  # shellcheck source=/dev/null
  source "$RUN/$f.func.sh"
done
seen() { [[ "$(cat "$SEEN" 2>/dev/null)" == "$2" ]] && pass "6. $1" || fail "6. $1" "$(cat "$SEEN" 2>/dev/null)"; rm -f "$SEEN"; }
spl_ops_alarm_channel() { echo alerts; }
# shellcheck disable=SC2034 # read by the sourced posters
spl_lane_init() { LANE_MODE=hub LANE_ENV=dev LANE_TENANT=t1 LANE_DESK_BOX=box-x LEASE_ORCH=c-001; }
spl_lane_init
for v in lagging current; do ENV=dev OPS_STATE_FILE="$T/lag" OPS_LAG_CMD="echo dev hub $v x" do_spl_deploy_lag_alarm; done
sed -i 's/ .*//' "$SEEN"; seen "direct: a deploy lag, then its recovery" $'deploy-lag\nrecovered'
ENV=dev DRY_RUN=0 SPL_WOS_BAD='- x' _spl_wos_alert
sed -i '2,$d;s/ .*//' "$SEEN"; seen "through do_spl_alerts_note: the off-site scrub" erase-copy-failed
echo x | DESK_ALERT_KIND='' DRY_RUN=0 do_spl_alerts_note; seen "a note with no kind names none" "none x"
# shellcheck disable=SC2034 # read by the lease
spl_fleet_action_as() { LAS=(env -i PATH="$PATH"); }
export ROTATE_BOX=box-x LEASE_DIR="$T" LEASE_ENV=dev LEASE_TENANT=t1 LEASE_DESK_BOX=box-x LEASE_ASKS_RUN="$T/run" ROTATE_RUN="$T/run"
unset LEASE_ALERT_CMD LEASE_HUB_CMD LEASE_OWNER_CMD ASKS_OWNER_CMD LANE_ALERT_CMD LANE_HUB_CMD WEEKLY_ALERT_CMD
spl_lease_log() { :; }; spl_rotate_log() { :; }
spl_fleet_alert_post x box-benched; wait; seen "through an env -i hop: the lease's bench line" "box-benched x"
spl_rotate_role_id() { echo c-902; }; spl_rotate_alert_repeat() { return 1; }; spl_is_agent_id() { return 1; }
rotated() { grep -o '^[a-z-]* \*\*ROTATION' "$SEEN" >"$SEEN.k"; mv "$SEEN.k" "$SEEN"; seen "$1" "$2 **ROTATION"; }
spl_rotate_alert master r1 ACK late; rotated "through ./run: a rotation that failed" rotation-failed
spl_rotate_alert master r1 HEAL x "" seat-down; rotated "through ./run: a seat with no session" seat-down
spl_peer_with_lib() { "$@"; }
WDT_SEAT=1 WDT_PID='' spl_wdt_alert c-902 r1 WD-SPAWN x; rotated "the watchdog: a seat with no session" seat-down
WDT_SEAT=1 WDT_PID=7 spl_wdt_alert c-902 r1 WD-SPAWN x; rotated "the watchdog: the old session goes on" rotation-failed
PROJ_PATH="$T" spl_lane_alert_post_bg "$T/rec" 1 c-001 x lane-count-off; seen "in the background: the lane alert" "lane-count-off x"
spl_box_quota_cnf() { :; }; spl_box_quota_unlimited() { [[ "$2" == grok ]]; }
[[ "$(for v in 'agy 90' 'agy 95' 'agy 99' 'grok 99'; do spl_weekly_alert_kind $v; done | paste -sd' ')" == "weekly-limit weekly-limit weekly-limit-full weekly-limit" ]] &&
  pass "6. a weekly limit is full from 99 % on, never for a vendor without one" || fail "6. the weekly kinds"

# part 2b: the real callers of spl_asks_alert_post, down to the desk post
for f in ../features/spawn-agents/lib/spool-env.inc ../features/spawn-agents/lib/spool-asks.inc spl-spawn-queue.func spl-spawn-place.func spl-asks-tick.func; do
  # shellcheck source=/dev/null
  source "$RUN/$f.sh"
done
export SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks"; mkdir -p "$SPOOL_ROOT/dispatch" "$T/asks"
do_spl_desk_post() { echo "${DESK_ALERT_KIND:-none} $DESK_BODY" >>"$SEEN"; echo post-1; }
do_spl_desk_edit() { echo "${DESK_ALERT_KIND:-none} edit" >>"$T/edits"; }
spl_role_seat() { echo "c-00$1"; }; spl_asks_orch_poster() { echo box-x; }
spl_spawn_place_dispatch() { :; }; spl_spawn_q_send() { :; }
# shellcheck disable=SC2034 # read by the sourced posters
LANE_MODE=hub ASKS_BOX=box-x; unset ASKS_ALERT_CMD ASKS_HUB_CMD ASKS_OWNER
first() { sed -i -nE 's/^([a-z0-9-]+) \*\*.*/\1/p' "$SEEN" 2>/dev/null; seen "$1" "$2"; }
echo "c-002@box-x" >"$SPOOL_ROOT/dispatch/lease"
orch_age() { echo "c-001@box-y $1 $(date +%s)" >"$SPOOL_ROOT/dispatch/fleet.orch.age"; }
ask='[{"ask_id":"aaaaaaaa-1","state":"open","age_s":9000,"from":"c-009@box-x"}]'
orch_age 900; spl_asks_orch_alert; spl_asks_fallback_alert c-001@box-y "$ask" ""
first "asks-tick: both kinds in one tick" $'no-orchestrator\nasks-unanswered'
orch_age 5; spl_asks_orch_alert; spl_asks_fallback_alert c-001@box-y '[]' ""
[[ ! -e "$SEEN" && "$(wc -l <"$T/edits")" == 2 ]] && pass "6. asks-tick: both alerts clear by an edit, no new post" || fail "6. asks-tick clear" "$(cat "$SEEN" "$T/edits" 2>&1)"
for k in p1-row-stuck review-seats-held; do spl_spawn_place_alarm_send c-001@box-y x "**x" "$k"; done
first "spawn-place: the kind of each alarm" $'p1-row-stuck\nreview-seats-held'
# shellcheck disable=SC2016 # expanded by the command itself
printf '#!/usr/bin/env bash\necho "$DESK_ALERT_KIND $(cat)" >>"%s"\n' "$SEEN" >"$T/alert"; chmod +x "$T/alert"
ASKS_ALERT_CMD="$T/alert" spl_asks_alert_post c-001 x asks-unanswered >/dev/null; seen "through ASKS_ALERT_CMD" "asks-unanswered x"
LANE_MODE=journal spl_asks_alert_post c-001 x asks-unanswered >"$T/un"
[[ ! -e "$SEEN" && "$(cat "$T/un")" == unposted ]] && pass "6. a machine with no hub posts nothing" || fail "6. no hub" "$(cat "$T/un")"
spl_asks_alert_post c-001 x >/dev/null; seen "a post with no kind names none, not the stray one" "none x"

# 7. the marks and the fingerprint
FOLD="$REPO/csi-spl-orc/src/bash/scripts/alert-issue-fold.py"
fp() {  # TEXT... -> the fingerprint of each, one per line
  python3 - "$FOLD" "$@" <<'EOF_PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fold", sys.argv[1])
fold = importlib.util.module_from_spec(spec); spec.loader.exec_module(fold)
for t in sys.argv[2:]:
    print(fold.norm(t))
EOF_PY
}
A='**ALERT** box-x lost its seat c-902 at 10:04Z (3 tries)'
for m in "(no kind named, so no priority: set DESK_ALERT_KIND)" "(no priority set for the alert kind box-x)"; do
  f="$(fp "$A" "$A"$'\n\n'"$m")"
  [[ -n "${f%%$'\n'*}" && "${f%%$'\n'*}" == "${f#*$'\n'}" ]] && pass "7. the fingerprint with and without \"${m:1:24}...\" is the same" || fail "7. the mark changes the fingerprint" "$f"
done
f="$(fp "$A" "$A no kind named set DESK_ALERT_KIND")"
[[ "${f%%$'\n'*}" != "${f#*$'\n'}" ]] && pass "7. RED CONTROL: the same words out of brackets change it" || fail "7. red control" "$f"
markers() { ( cd "$1" && grep -rlE --include='*.sh' --exclude-dir=tests '(^|[^_])spl_alert_prio ' csi-spl-orc/src csi-spl-orc/lib 2>/dev/null | grep -v 'spl-alert-prio.func.sh$' ); }
[[ "$(markers "$REPO")" == csi-spl-orc/src/bash/run/spl-desk-post.func.sh ]] &&
  pass "7. only do_spl_desk_post marks an alert: a reply or an edit never does" || fail "7. another caller of spl_alert_prio" "$(markers "$REPO")"
mkdir -p "$T/r/csi-spl-orc/src/bash/run"; cp "$REPO/csi-spl-orc/src/bash/run/spl-desk-post.func.sh" "$T/r/csi-spl-orc/src/bash/run/"
echo '  spl_alert_prio "$channel" body origin' >"$T/r/csi-spl-orc/src/bash/run/spl-desk-reply.func.sh"
[[ "$(markers "$T/r" | wc -l)" == 2 ]] && pass "7. RED CONTROL: a planted marker in the reply is found" || fail "7. red control" "$(markers "$T/r")"

(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
