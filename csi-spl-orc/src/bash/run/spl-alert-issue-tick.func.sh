#!/bin/bash
#------------------------------------------------------------------------------
# @description A new alert gets its issue and ONE read-only investigator
# @description lane; its repeats fold into the open issue (SPL-4828, spec 146
# @description "An alert files its issue"; owner HUM-10, t1 6c9aa54b msg 84726fdc "BUILD" on
# @description the c-002 proposal f520f8bb). Code, no model. Each tick reads
# @description three sources since the last tick: the #alerts topics (`spool
# @description topics --channel alerts`, as the orch holder through this
# @description box's desk), do_gcp_list_alert_incidents (csi-spl-iac) and the
# @description disk notes (task disk-headroom of the local spool). An #alerts
# @description topic is an alert only when its opening post, read with `spool
# @description hub-tail`, is an agent's: a member's (HUM-*) post there files
# @description nothing, nor does a topic whose opener was not read (SPL-7365).
# @description The fold
# @description (src/bash/scripts/alert-issue-fold.py) gives each alert a
# @description fingerprint: its text with digits, times, ids and the severity
# @description word stripped, plus the box (a disk note: box + mount + blocks
# @description or inodes; a GCP incident: env + policy), so the WARN and the
# @description CRITICAL of one mount are one fingerprint. Then, per fingerprint:
# @description   - its issue is open: ONE comment with the count, no lane;
# @description     when the alert's priority is higher (a smaller number) than
# @description     the issue's and no person set it (priority_by_member false
# @description     on the hub's list; absent = an old hub, nobody is raised),
# @description     the issue is raised to it, never lowered (SPL-10195 part 6)
# @description   - its issue is dismissed (diss): muted, the same ONE comment,
# @description     never a new issue or a lane (SPL-8128)
# @description   - no issue: file it at the alert's own priority (SPL-10195, spec
# @description     175 section 3.5: an #alerts alert's is the highest set on its
# @description     discussions, which the hub applies at create, else 3; a GCP
# @description     policy's is in the fold; any other source 1) with
# @description     do_spl_issue_create, the epic and spec below, and enqueue ONE
# @description     lane (do_spl_ask_put, then
# @description     do_spl_spawn_enqueue SPAWN_CLASS=bug SPAWN_PLACE=claude:<slug>)
# @description     with a generated read-only brief in <spool root>/dispatch/briefs/
# @description     whose Priority: line is the issue's
# @description   - no issue known and the hub's issue list cut or not read: not
# @description     filed (it may have one), read again on the next tick, rc 1
# @description   - its issue is done: reopened (todo + a comment + a lane) only
# @description     for an alert newer than the fix (the committer time of the
# @description     newest origin/master commit that closes the key, by the
# @description     closer's own rule, issue-close-landed.py --keys), else held
# @description   - at most one lane per fingerprint per 24 h and 3 a day; over
# @description     a cap the issue is still filed, with no lane
# @description   - an enqueue refused because the discussion is archived
# @description     (SPL-5671): the lane is re-raised on a live topic (the
# @description     alert's own #alerts topic when live, else a fresh #alerts
# @description     post, "Alert investigation <KEY>: ...", which the fold never
# @description     reads as an alert) and only then the refused ask is closed;
# @description     the tick sends the orch holder ONE spool note (task
# @description     alert-issue) naming each key re-raised or NOT, and returns 3
# @description     (1 when a write or the note failed) (SPL-6720)
# @description Runs only on the machine whose agent holds the orch role
# @description (<spool root>/dispatch/lease.orch), so the fleet files once; a
# @description live tick reads lease.orch again after its reads and before each
# @description issue it files or reopens, and stops filing when the role moved.
# @description The state is ONE file, <spool root>/dispatch/alert-issue/state.json
# @description (a dry run keeps its own state.dry.json): `jq . <file>` reads it.
# @description A dry run (the default) reads the sources and prints one PLAN
# @description line per action; it files, comments and enqueues nothing.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param ALERT_ISSUE (optional) - 0 turns the tick off, default 1 (also lease.conf)
# @param ALERT_ISSUE_EVERY_S (optional) - at most one tick per this many seconds, default 300
# @param ALERT_ISSUE_LANES_PER_DAY (optional) - lanes in any 24 h, fleet-wide, default 3
# @param ALERT_ISSUE_LANE_GAP_S (optional) - seconds between two lanes of one fingerprint, default 86400
# @param ALERT_ISSUE_FIRST_SINCE_S (optional) - how far a first tick reads back, default 5400
# @param ALERT_ISSUE_EPIC (optional) - the epic of a filed issue, default SPL-2364 (also lease.conf)
# @param ALERT_ISSUE_SPEC (optional) - the spec of a filed issue, default csi-spl-doc/specs/146-reliability-round
# @param ALERT_ISSUE_DISCUSSION (needed when DRY_RUN=0) - the topic (a lowercase UUID) a disk or GCP alert's issue links; an #alerts alert links its own topic (also lease.conf)
# @param ALERT_ISSUE_GCP (optional) - 0 skips the GCP incident read, default 1
# @param ALERT_ISSUE_GCP_ENVS (optional) - the envs the GCP read lists, each by its own project key, default "dev prd"
# @param SPOOL_BIN SPL_SPOOL (optional) - the spool binary of the disk read; default spool-env's, for the user running the tick
# @param ALERT_ISSUE_HOLDER (optional) - the orch holder <ID>@<box> (the asks tick passes it); default lease.orch
# @param ALERT_ISSUE_BOX (optional) - this machine's box id, default spl_desk_box_default
# @param ALERT_ISSUE_ALERTS_CMD ALERT_ISSUE_DISK_CMD ALERT_ISSUE_GCP_CMD (optional, tests) - replace a source read: print its raw output
# @param ALERT_ISSUE_OPENER_CMD (optional, tests) - replaces the read of one #alerts topic's posts: called with the task id, prints hub-tail NDJSON
# @param ALERT_ISSUE_OPENER_MAX (optional) - the #alerts topics whose posts one tick reads, default 20
# @param ALERT_ISSUE_RUN (optional, tests) - replaces ./run for the issue, ask, post and enqueue actions
# @param ALERT_ISSUE_SEND (optional, tests) - replaces spool-send.sh for the archived-discussion note
# @param ALERT_ISSUE_GIT_DIR (optional) - the checkout whose origin/master proves a fix, default the repo of this tree
# @param ALERT_ISSUE_NOW (optional, tests) - epoch seconds
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_alert_issue_tick
# @example ALERT_ISSUE_DISCUSSION=6c9aa54b-f876-4ff5-951a-a74f17166904 DRY_RUN=0 ./run -a do_spl_alert_issue_tick
# @example jq . /var/spool-hub/dispatch/alert-issue/state.json
#------------------------------------------------------------------------------
do_spl_alert_issue_tick() {
  local root dir now st src plan rc=0
  root="${SPOOL_ROOT:-/var/spool-hub}"; dir="$root/dispatch/alert-issue"
  spl_ai_conf "$root"
  [[ "${ALERT_ISSUE:-1}" == 1 ]] || { do_log "INFO alert issue tick off (ALERT_ISSUE=0)"; return 0; }
  AI_DRY="${DRY_RUN:-1}"; AI_ARCHIVED=""; AI_LOST=""
  if [[ "$AI_DRY" == 0 && ! "${ALERT_ISSUE_DISCUSSION:-}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
    do_log "FATAL ALERT_ISSUE_DISCUSSION must be a topic id (a lowercase UUID) for a live run: the issue of a disk or GCP alert links it"
    return 1
  fi
  spl_ai_holder_here || return 0
  spl_ai_moved && return "$AI_HOP_RC"
  mkdir -p "$dir" || return 1
  exec 6>>"$dir/.lock"
  flock -n 6 || { exec 6>&-; return 0; }
  now="${ALERT_ISSUE_NOW:-$(date +%s)}"
  st="$dir/state.json"; [[ "$AI_DRY" == 0 ]] || st="$dir/state.dry.json"
  if ! spl_ai_due "$st" "$now"; then exec 6>&-; return 0; fi
  src="$(mktemp -d)" || return 1
  spl_ai_read_sources "$src" "$st" "$now"
  # the desk the hub reads and writes go through; a dry run reads without one
  AI_DESK=1; spl_ai_desk || AI_DESK=0
  if [[ "$AI_DRY" == 0 && "$AI_DESK" == 0 ]]; then rm -rf "$src"; exec 6>&-; return 1; fi
  spl_ai_issues "$src" "$st" >"$src/issues.json"
  plan="$(python3 "$PROJ_PATH/src/bash/scripts/alert-issue-fold.py" plan "$src" "$st" "$now" "$src/issues.json")" ||
    { do_log "ERROR the alert fold failed: nothing filed"; rm -rf "$src"; exec 6>&-; return 1; }
  jq -c '.state' <<<"$plan" >"$src/state.json"
  # the orch role can move during the reads (minutes: GCP 180 s, each hub
  # read 120 s): re-read lease.orch before any write
  if ! spl_ai_holder_still; then
    do_log "INFO the orch role moved during this tick: nothing filed, the window does not move"
    rm -rf "$src"; exec 6>&-; return 0
  fi
  spl_ai_apply "$src" "$plan" || rc=1
  spl_ai_cut "$plan" || rc=1
  # a failed action's alerts must be read again: the window does not move
  if (( rc != 0 )); then
    jq -c --argjson w "$(( $(cat "$src/since") + 900 ))" '.window_from = $w' "$src/state.json" >"$src/state.json.new" &&
      mv "$src/state.json.new" "$src/state.json"
  fi
  mv "$src/state.json" "$st" || rc=1
  spl_ai_summary "$plan"
  rm -rf "$src"; exec 6>&-
  [[ -z "$AI_ARCHIVED$AI_LOST" ]] || { spl_ai_archived_end "$rc"; rc="$AI_END_RC"; }
  return "$rc"
}

# ALERT_ISSUE* from the lease.conf for the keys not already set. Read, never sourced.
spl_ai_conf() {
  local f="$1/dispatch/lease.conf" k v
  [[ -f "$f" ]] || return 0
  while IFS='=' read -r k v; do
    [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v"
  done < <(grep -E '^ALERT_ISSUE(_DISCUSSION|_EPIC|_DRY_RUN|_LANES_PER_DAY)?=[A-Za-z0-9-]+$' "$f")
  return 0
}

# spl_ai_moved: 0 when the lease's desk moved and the whole tick just re-ran
# as its owner, whose rc is in AI_HOP_RC; 1 when it runs here. The asks tick
# starts this tick from the fleet lease loop, which stays the box user's, and
# spl_ai_desk, the status reads and every filing need the desk (spec 069 8.4,
# R7 W1 of SPL-4985 by c-369). The owner reads the GCP source with its own HOME.
spl_ai_moved() {
  local ENV="${ENV:-}" TENANT_ID="${TENANT_ID:-}" box hop_to v
  local -a vars=(APP_PATH ORG APP)
  spl_lane_issue_where "$root" >/dev/null 2>&1 || return 1
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  hop_to="$(spl_desk_action_hop_to "$TENANT_ID" "$box")" || return 1
  while read -r v; do vars+=("$v"); done < <(compgen -v ALERT_ISSUE)
  AI_HOP_RC=0
  spl_desk_action_hop do_spl_alert_issue_tick "$hop_to" "$TENANT_ID" "$box" "${DESK_AGENT:-}" "${vars[@]}" || AI_HOP_RC=$?
}

# 0 when this machine's agent holds the orch role. AI_HOLDER = <ID>@<box>.
spl_ai_holder_here() {
  local h="${ALERT_ISSUE_HOLDER:-}" box
  [[ -n "$h" || ! -r "$root/dispatch/lease.orch" ]] || read -r h _ <"$root/dispatch/lease.orch"
  box="${ALERT_ISSUE_BOX:-$(spl_desk_box_default 2>/dev/null)}"
  case "$h" in
    ''|none@*|unknown:*) do_log "INFO no orchestrator holds the orch role: no alert is filed"; return 1 ;;
  esac
  if [[ "${h##*@}" != "$box" ]]; then
    do_log "INFO the orch role is held on ${h##*@} ($h): its machine files the alerts"
    return 1
  fi
  AI_HOLDER="$h"
}

# A live run's re-check before a write: lease.orch read again (the holder
# the asks tick passed is the one of the tick's start); with no lease.orch
# the holder it was given. A dry run writes nothing: always 0.
spl_ai_holder_still() {
  [[ "$AI_DRY" == 0 ]] || return 0
  if [[ -r "$root/dispatch/lease.orch" ]]; then ALERT_ISSUE_HOLDER='' spl_ai_holder_here; else spl_ai_holder_here; fi
}

# 0 when ALERT_ISSUE_EVERY_S passed since the state's last tick.
spl_ai_due() {
  local last
  last="$(jq -r '.last_tick // 0' "$1" 2>/dev/null)" || last=0
  (( $2 - ${last:-0} >= ${ALERT_ISSUE_EVERY_S:-300} ))
}

# The three sources, each into its file; a failed read is a WARN, never a stop.
spl_ai_read_sources() {
  local src="$1" last since_m
  last="$(jq -r '.window_from // .last_tick // 0' "$2" 2>/dev/null)" || last=0
  # no state, or a stale one (this box was not the holder): read back
  # ALERT_ISSUE_FIRST_SINCE_S at most; the holder that was filed the rest
  if (( ${last:-0} <= 0 )) || spl_ai_stale "$2" "$3"; then
    (( ${last:-0} >= $3 - ${ALERT_ISSUE_FIRST_SINCE_S:-5400} )) || last=$(( $3 - ${ALERT_ISSUE_FIRST_SINCE_S:-5400} ))
  fi
  since_m=$(( ($3 - last) / 60 + 15 ))
  (( since_m <= 1440 )) || since_m=1440
  # a 15 min overlap for a post the hub synced late; the seen refs dedupe it
  printf '%s\n' "$(( last - 900 ))" >"$src/since"
  spl_ai_src alerts "$src/alerts.json" "${ALERT_ISSUE_ALERTS_CMD:-spl_ai_read_alerts}"
  spl_ai_read_openers "$src" "$2"
  spl_ai_src disk "$src/disk.ndjson" "${ALERT_ISSUE_DISK_CMD:-spl_ai_read_disk}"
  [[ "${ALERT_ISSUE_GCP:-1}" == 1 ]] &&
    AI_SINCE="${since_m}m" spl_ai_src gcp "$src/gcp.txt" "${ALERT_ISSUE_GCP_CMD:-spl_ai_read_gcp}"
  return 0
}

# 0 when the state is missing or its last tick is older than 2 x
# ALERT_ISSUE_EVERY_S: this box was not the holder, the hub knows better.
spl_ai_stale() {
  local last
  last="$(jq -r '.last_tick // 0' "$1" 2>/dev/null)" || last=0
  (( $2 - ${last:-0} > 2 * ${ALERT_ISSUE_EVERY_S:-300} ))
}

spl_ai_src() {  # NAME FILE CMD...
  # shellcheck disable=SC2086 # a command line, split on purpose
  ${3} >"$2" 2>"$2.err" 6>&- || do_log "WARN the $1 source did not answer: $(tr '\n' ' ' <"$2.err" | cut -c1-200)"
}

spl_ai_read_alerts() {
  declare -F spl_asks_init >/dev/null || return 1
  ( spl_asks_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]] &&
      spl_lane_spool topics --as "${AI_HOLDER%@*}" --channel alerts --limit 100 --json )
}

# The posts of each fresh #alerts topic, SRC/opener/<id>.ndjson: the topics
# page carries no sender, and only an agent's post is an alert, never a
# member's (SPL-7365). At most ALERT_ISSUE_OPENER_MAX (20) reads a tick; a
# topic not read is no alert this tick and is read again on the next.
spl_ai_read_openers() {  # SRC STATE
  local id n=0
  mkdir -p "$1/opener" || return 0
  while read -r id; do
    [[ "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || continue
    (( n++ < ${ALERT_ISSUE_OPENER_MAX:-20} )) || break
    spl_ai_src "opener $id" "$1/opener/$id.ndjson" "${ALERT_ISSUE_OPENER_CMD:-spl_ai_read_opener} $id"
  done < <(python3 "$PROJ_PATH/src/bash/scripts/alert-issue-fold.py" topics "$1" "$2" 2>/dev/null)
  return 0
}

spl_ai_read_opener() {  # TASK_ID
  declare -F spl_asks_init >/dev/null || return 1
  ( spl_asks_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]] &&
      spl_lane_spool hub-tail --task "$1" --json )
}

spl_ai_read_disk() {
  local bin
  bin="$(spl_ai_spool_bin)" || return 1
  SPOOL_ROOT="$root" timeout 30 "$bin" tail --task disk-headroom --json
}

# The absolute spool binary of the user running this tick: neither the cron's
# PATH nor sudo's secure_path holds spool (SPL-5164). An executable SPL_SPOOL,
# else what spool-env resolves (SPOOL_BIN, this tree's build, this user's HOME).
spl_ai_spool_bin() {
  local b="${SPL_SPOOL:-}"
  [[ -x "$b" ]] ||
    b="$(export SPOOL_ROOT="$root"; source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1 &&
      spool_env_resolve >/dev/null 2>&1; printf '%s' "${SPOOL_BIN:-}")"
  [[ "$b" == /* && -x "$b" ]] || { echo "no absolute spool binary (got '$b'): set SPOOL_BIN" >&2; return 1; }
  printf '%s\n' "$b"
}

# Every env by its own project key. The lease loop's do_spl_cloud_cnf exports
# SPL_PROJECT, and a pin names ONE project: inherited, it refuses the env list
# (SPL-5164) and would pick its key for the other env too.
spl_ai_read_gcp() {
  ( cd "${APP_PATH:-$PROJ_PATH/..}/csi-spl-iac" && unset GCP_SA_KEY_FILE PROJ_ID SPL_PROJECT GCP_PROJECT &&
      ORG="${ORG:-csi}" APP="${APP:-spl}" SINCE="$AI_SINCE" \
      ENV='' GCP_LIST_ENVS="${ALERT_ISSUE_GCP_ENVS:-dev prd}" timeout 180 ./run -a do_gcp_list_alert_incidents )
}

# {"<key>": {status, fixed_at}, "hub": {hash: key}, "hub_lanes": {hash: epoch},
# "cut": bool} for what the plan needs. The hub's [fp:] issues are read when an alert has
# no key here, and on every tick of a missing or stale state (a lease move).
spl_ai_issues() {
  local src="$1" st="$2" out='{}' k s f hub=0 fps
  spl_ai_stale "$st" "$now" && hub=1
  while read -r what k; do
    case "$what" in
      key)
        s="$(spl_ai_run ISSUE_REF="$k" -- do_spl_issue_status | awk -F'\t' '$1 == "issue-status" { print $3 }' | tail -1)"
        out="$(spl_ai_issue_put "$out" "$k" "$s")" ;;
      hub) hub=1 ;;
    esac
  done < <(python3 "$PROJ_PATH/src/bash/scripts/alert-issue-fold.py" keys "$src" "$st" 2>/dev/null)
  if [[ "$hub" == 1 ]]; then
    fps="$(spl_ai_hub_fps)"
    out="$(jq -c --argjson f "$fps" '.hub = $f.hub | .hub_lanes = $f.lanes | .cut = ($f.cut // false) | .prio = ($f.prio // {})' <<<"$out")"
    while read -r k s; do
      [[ -n "$k" ]] && out="$(spl_ai_issue_put "$out" "$k" "$s")"
    done < <(jq -r '.status | to_entries[] | "\(.key) \(.value)"' <<<"$fps")
  fi
  printf '%s\n' "$out"
}

spl_ai_issue_put() {  # JSON KEY STATUS
  local f=""
  [[ "$3" == "done" ]] && f="$(spl_ai_fixed_at "$2")"
  jq -c --arg k "$2" --arg s "$3" --arg f "$f" '.[$k] = {status: $s, fixed_at: ($f | tonumber? // null)}' <<<"$1"
}

# The committer time of the newest origin/master commit that closes KEY by the
# closer's rule (issue-close-landed.py --keys), or nothing.
spl_ai_fixed_at() {
  local g="${ALERT_ISSUE_GIT_DIR:-$PROJ_PATH/..}" sha ct
  while read -r sha ct; do
    python3 "$PROJ_PATH/src/bash/scripts/issue-close-landed.py" --keys "$g" "$sha" 2>/dev/null | grep -x "$1" >/dev/null &&
      { printf '%s\n' "$ct"; return 0; }
  done < <(git -C "$g" log origin/master -E --grep="\\b$1\\b" --format='%H %ct' -n 20 2>/dev/null)
}

# The hub's issues titled "... [fp:<hash>]", of EVERY priority and status (a
# done or dismissed one too, SPL-10195): {hub: {hash: key}, status: {key: status},
# lanes: {hash: epoch}}. Per hash an open issue wins over a done one, a done
# one over a dismissed one, then the newest; lanes is the newest
# "alert-lane-at: <epoch>" line of its descriptions; prio: {key: {p, m}}, each
# live issue's priority and priority_by_member (null from a hub that does not
# send it; SPL-10195 part 6). cut: the answer is no
# list, has a next page, or holds fewer issues than its total.
spl_ai_hub_fps() {
  local none='{"hub":{},"status":{},"lanes":{}}' raw
  [[ "$AI_DESK" == 1 ]] || { echo "$none"; return 0; }
  raw="$(spl_ai_run ISSUE_ASSIGNEE= ISSUE_STATUS= ISSUE_PRIORITY= ISSUE_LIMIT=500 ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" \
    -- do_spl_issue_list)" || raw=""
  jq -c -R 'fromjson? | objects | .result // . | select(.issues | type == "array")' <<<"$raw" |
    jq -c -s '(length == 0 or any(.[]; (.next_cursor // "") != "" or (.total // 0) > (.issues | length))) as $cut
      | [.[].issues[] | select(.title | test("\\[fp:[0-9a-f]{8}\\]"))
      | {h: (.title | capture("\\[fp:(?<h>[0-9a-f]{8})\\]").h), key, status: (.status // ""), created_at: (.created_at // ""),
         lane: ([(.description // "") | scan("alert-lane-at: ([0-9]+)") | .[0] | tonumber] | max // 0),
         p: (.priority // 0), m: (if has("priority_by_member") then .priority_by_member else null end),
         gone: ((.archived_at // "") != ""),
         rank: (if (.status // "") == "done" then 1 elif (.status // "") == "diss" then 0 else 2 end)}]
      | {hub: (group_by(.h) | map({key: .[0].h, value: (sort_by([.rank, .created_at]) | last | .key)}) | from_entries),
         status: (map({key, value: .status}) | from_entries),
         prio: (map(select(.gone | not) | {key, value: {p, m}}) | from_entries),
         lanes: (group_by(.h) | map({key: .[0].h, value: (map(.lane) | max)}) | map(select(.value > 0)) | from_entries), cut: $cut}' 2>/dev/null |
    grep . || jq -c '.cut = true' <<<"$none"
}

# VAR=value... -- ACTION: one orc action with the lease's desk, its output on
# stdout. A read runs live in a dry run too; a write only with DRY_RUN=0.
spl_ai_run() {
  local -a vars=()
  while [[ $# -gt 0 && "$1" != -- ]]; do vars+=("$1"); shift; done
  shift
  env "${vars[@]}" DRY_RUN=0 SPOOL_ROOT="$root" timeout "${ALERT_ISSUE_TIMEOUT:-120}" \
    "${ALERT_ISSUE_RUN:-$PROJ_PATH/run}" -a "$1" </dev/null 2>&1 6>&- 7>&- 8>&-
}

# Every action of the plan; a failed one is taken out of the state, so the
# next tick sees its alerts again. 1 = one or more failed.
spl_ai_apply() {
  local src="$1" plan="$2" a op rc=0
  while IFS= read -r a; do
    op="$(jq -r '.op' <<<"$a")"
    if [[ "$AI_DRY" != 0 ]]; then
      jq -r '"PLAN \(.op) fp:\(.hash) \(.key // "" | if . == "" then "(new)" else . end) n=\(.n) count=\(.count)"
        + (if .op != "file" then "" elif .prio > 0 then " prio \(.prio)" else " prio of its discussion" end)
        + (if .lane then " +lane" else "" end) + (if .raise then " raise \(.raise.from) -> \(.raise.to)" else "" end)
        + (if (.why | length) > 0 then " (\(.why | join("; ")))" else "" end)
        + ": \(.text[0:160])"' <<<"$a"
      continue
    fi
    case "$op" in
      # a write only while this machine still holds the orch role; a move
      # rolls the action back, its alerts stay unseen for the new holder
      comment) spl_ai_holder_still && spl_ai_comment "$a" && spl_ai_raise "$a" ;;
      file) spl_ai_holder_still && spl_ai_file "$src" "$a" ;;
      reopen) spl_ai_holder_still && spl_ai_reopen "$src" "$a" ;;
      hold) jq -r '"INFO held fp:\(.hash) \(.key): \(.why | join("; "))"' <<<"$a"; true ;;
    esac || { rc=1; spl_ai_rollback "$src/state.json" "$a"; }
  done < <(jq -c '.actions[]' <<<"$plan")
  return "$rc"
}

# 1, with one line, when the plan left alerts unfiled for a cut issue list.
spl_ai_cut() {
  local cut
  cut="$(jq -r '(.cut // []) | map("fp:" + .) | join(" ")' <<<"$1")"
  [[ -n "$cut" ]] || return 0
  do_log "WARN the hub's issue list was cut or not read: not filed, read again on the next tick: $cut"
  return 1
}

# ENV, TENANT_ID and DESK_AGENT of the lease's desk (do_spl_lane_issue's).
spl_ai_desk() {
  declare -F spl_lane_issue_desk >/dev/null || { do_log "FATAL spl_lane_issue_desk is not loaded"; return 1; }
  spl_lane_issue_desk "$root" 0 || { do_log "WARN no seated desk for the alert issues: the hub is not read, nothing is filed"; return 1; }
}

spl_ai_comment() {
  local a="$1" key body
  key="$(jq -r '.key' <<<"$a")"
  body="$(jq -r '"Alert fired again: \(.n) time(s) since the last tick, \(.count) in all (fingerprint `fp:\(.hash)`, source \(.src)). Latest: \(.text[0:300])"' <<<"$a")"
  spl_ai_run ISSUE_REF="$key" ISSUE_BODY="$body" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" -- do_spl_issue_comment >/dev/null ||
    { do_log "WARN the comment on $key did not land"; return 1; }
  do_log "OK commented $key (fp:$(jq -r .hash <<<"$a"), count $(jq -r .count <<<"$a"))"
}

# An open issue whose alert came back worse and whose priority no person set
# is raised to the alert's (SPL-10195 part 6). A refused write is one line and
# the tick goes on; its alerts count as seen, so no later tick tries again by
# itself: the next new alert of this fingerprint raises the issue.
spl_ai_raise() {
  local a="$1" key from to
  [[ "$(jq -r '.raise != null' <<<"$a")" == true ]] || return 0
  key="$(jq -r '.key' <<<"$a")"; from="$(jq -r '.raise.from' <<<"$a")"; to="$(jq -r '.raise.to' <<<"$a")"
  spl_ai_run ISSUE_REF="$key" ISSUE_PRIORITY="$to" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" -- do_spl_issue_update >/dev/null ||
    { do_log "WARN $key was not raised from priority $from to $to (fp:$(jq -r .hash <<<"$a"))"; return 0; }
  do_log "OK raised $key from priority $from to $to: its alert came back worse (fp:$(jq -r .hash <<<"$a"))"
}

spl_ai_file() {
  local src="$1" a="$2" h title out key disc discs prio ctx scope accept anchor epic="${ALERT_ISSUE_EPIC:-SPL-2364}"
  h="$(jq -r '.hash' <<<"$a")"
  title="$(jq -r '"Alert: \(.text | gsub("[*`\n]"; " ") | .[0:100]) [fp:\(.hash)]"' <<<"$a")"
  disc="$(jq -r '.topic' <<<"$a")"; [[ "$disc" =~ ^[0-9a-f-]{36}$ ]] || disc="$ALERT_ISSUE_DISCUSSION"
  # every discussion of the alert is linked (the hub takes 20): a create that
  # names no priority gets the highest one set on them (SPL-10195)
  discs="$(jq -r '.topics[:20] | join(",")' <<<"$a")"
  prio="$(jq -r '.prio | select(. > 0)' <<<"$a")"
  local -a pv=(-u ISSUE_PRIORITY); [[ -z "$prio" ]] || pv=(ISSUE_PRIORITY="$prio")
  spl_ai_description "$a" "$disc" >"$src/desc.$h.md"
  [[ "$(jq -r '.lane' <<<"$a")" == true ]] && printf '\nalert-lane-at: %s\n' "$now" >>"$src/desc.$h.md"
  # SPL-8203..8207: the required Context / Why, Scope & Non-Goals,
  # Acceptance Criteria, Traceability anchor and Type & Priority lines
  # (do_spl_issue_create appends them); an alert is a bug: its reproduction and expected vs actual, done
  # when it stops firing
  ctx="$(jq -r '"alert fp:\(.hash) from \(.src) fired \(.count) time(s); an alert is a fault someone must fix: \(.text | gsub("[`\n]"; " ") | .[0:200])"' <<<"$a")"
  scope="$(jq -r '"a bug: reproduction: \(.src) raises alert fp:\(.hash); expected: no alert, actual: it fired \(.count) time(s); in scope: that fault only, other alerts are their own issues"' <<<"$a")"
  accept="$(jq -r '"alert fp:\(.hash) no longer fires from \(.src) after the fix, and a test that reproduces the fault is green"' <<<"$a")"
  anchor="epic $epic, spec ${ALERT_ISSUE_SPEC:-csi-spl-doc/specs/146-reliability-round}, discussion /t/$disc"
  out="$(spl_ai_run "${pv[@]}" ISSUE_TITLE="$title" ISSUE_DESCRIPTION_FILE="$src/desc.$h.md" ISSUE_CONTEXT="$ctx" ISSUE_SCOPE="$scope" ISSUE_ACCEPTANCE="$accept" ISSUE_ANCHOR="$anchor" ISSUE_TYPE_PRIO="Bug${prio:+, prio $prio}" ISSUE_DISCUSSIONS="${discs:-$disc}" \
    ISSUE_STATUS=todo ISSUE_EPIC="$epic" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" -- do_spl_issue_create)"
  key="$(printf '%s\n' "$out" | jq -R -r 'fromjson? | (.result.issue.key // .result.key // empty)' 2>/dev/null | tail -1)"
  [[ "$key" =~ ^[A-Z]+-[0-9]+$ ]] || { do_log "WARN the issue of fp:$h was not filed: $(tail -3 <<<"$out" | tr '\n' ' ' | cut -c1-300)"; return 1; }
  jq -c --arg h "$h" --arg k "$key" '.fps[$h].key = $k' "$src/state.json" >"$src/state.json.new" && mv "$src/state.json.new" "$src/state.json"
  AI_PRIO="${prio:-$(spl_ai_answer_prio "$out")}"
  [[ -n "$prio" || "$AI_PRIO" =~ ^[1-4]$ ]] || spl_ai_default_prio "$key"
  do_log "OK filed $key prio ${AI_PRIO:-unknown} for fp:$h"
  [[ "$(jq -r '.lane' <<<"$a")" == true ]] && spl_ai_lane "$a" "$key"
  return 0
}

# The priority in the hub's answer to an issue create or update, or nothing.
spl_ai_answer_prio() {
  jq -R -r 'fromjson? | objects | .result.issue.priority // empty' 2>/dev/null <<<"$1" | tail -1
}

# An issue the hub filed at 5: none of its discussions has a priority (the
# hub's own default; the alerts set to 5 are recovery notices, which the fold
# skips), so it gets 3.
spl_ai_default_prio() {  # KEY
  spl_ai_run ISSUE_REF="$1" ISSUE_PRIORITY=3 ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" -- do_spl_issue_update >/dev/null ||
    { do_log "WARN $1 was not set to priority 3, it keeps the hub's default"; return 0; }
  AI_PRIO=3
}

spl_ai_reopen() {
  local src="$1" a="$2" key h disc out
  key="$(jq -r '.key' <<<"$a")"; h="$(jq -r '.hash' <<<"$a")"
  local -a desc=()
  # a reopen with a lane re-writes the description with its alert-lane-at
  # line, so a holder on another box counts the lane (the history is in
  # the comments)
  if [[ "$(jq -r '.lane' <<<"$a")" == true ]]; then
    disc="$(jq -r '.topic' <<<"$a")"; [[ "$disc" =~ ^[0-9a-f-]{36}$ ]] || disc="$ALERT_ISSUE_DISCUSSION"
    { spl_ai_description "$a" "$disc"; printf '\nalert-lane-at: %s\n' "$now"; } >"$src/desc.$h.md"
    desc=(ISSUE_DESCRIPTION_FILE="$src/desc.$h.md")
  fi
  out="$(spl_ai_run ISSUE_REF="$key" ISSUE_STATUS=todo "${desc[@]}" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" -- do_spl_issue_update)" ||
    { do_log "WARN $key was not reopened"; return 1; }
  AI_PRIO="$(spl_ai_answer_prio "$out")"   # kept as it was; its lane takes it
  spl_ai_run ISSUE_REF="$key" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" \
    ISSUE_BODY="$(jq -r '"Reopened: the alert fired again after the fix landed (\(.n) time(s), fingerprint `fp:\(.hash)`). Latest: \(.text[0:300])"' <<<"$a")" \
    -- do_spl_issue_comment >/dev/null || do_log "WARN $key was reopened, its comment did not land"
  do_log "OK reopened $key (fp:$(jq -r .hash <<<"$a"))"
  [[ "$(jq -r '.lane' <<<"$a")" == true ]] && spl_ai_lane "$a" "$key"
  return 0
}

# The issue's description: the source link and the restart card (spec 135 Q4).
spl_ai_description() {
  jq -r --arg d "$2" --arg spec "${ALERT_ISSUE_SPEC:-csi-spl-doc/specs/146-reliability-round}" '
    "Source: /t/\($d)\n\nSpec: \($spec)\n\nFiled by `do_spl_alert_issue_tick` (SPL-4828): a new alert fingerprint.\n\n"
    + "- fingerprint: `fp:\(.hash)` = `\(.fp)`\n- source: \(.src)\n- alerts this tick: \(.n)\n- refs: \(.refs | join(", "))\n\n"
    + "Latest alert:\n\n> \(.text[0:600])\n\nRepeats are comments here; a lane is placed at most once per fingerprint per day."' <<<"$1"
}

# ONE read-only investigator lane: the brief, the ask, the queue row. A failed
# enqueue keeps the issue and the lane counters (no lane storm on a retry).
spl_ai_lane() {
  local a="$1" key="$2" h slug brief id out topic
  h="$(jq -r '.hash' <<<"$a")"
  # the lane's discussion: the #alerts topic, else ALERT_ISSUE_DISCUSSION; a
  # full uuid as the ask topic gives the lane row its link (spec 153 3.4). The
  # ask names the same one, as the brief does: a box with a never_workspaces
  # list fetches the brief only when the hub knows the workspace of the ask's
  # discussion, and ALERT_ISSUE_DISCUSSION's it did not know (SPL-10077)
  topic="$(jq -r '.topic' <<<"$a")"
  [[ "$topic" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || topic="$ALERT_ISSUE_DISCUSSION"
  slug="alert-$h-$(date -u -d "@$now" +%Y%m%d%H%M 2>/dev/null || date -u +%Y%m%d%H%M)"
  brief="${ALERT_ISSUE_BRIEF_DIR:-$root/dispatch/briefs}/$slug.md"
  if ! spl_ai_brief "$a" "$key" "$slug" "$topic" >"$brief" || [[ ! -s "$brief" ]]; then
    do_log "WARN the brief $brief was not written: no lane for $key"; return 0
  fi
  id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
  out="$(spl_ai_run ASK_ID="$id" ASK_KIND=task ASK_FROM="$AI_HOLDER" ASK_TOPIC="$topic" \
    ASK_SUMMARY="alert investigation $key: $(jq -r '.text[0:120]' <<<"$a")" ASK_DISCUSSION="$topic" -- do_spl_ask_put)" ||
    { do_log "WARN the ask for $key was not recorded: no lane ($(tail -1 <<<"$out" | cut -c1-200))"; return 0; }
  out="$(spl_ai_run ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE="claude:$slug" ASK_BY="$AI_HOLDER" \
    ASK_DISCUSSION="$topic" -- do_spl_spawn_enqueue)" || {
    # the SPL-5671 refusal only (spl_spawn_q_enqueue_archived's FATAL line);
    # any other refusal stays the WARN below
    if grep -q 'not queued: its topic .* was archived at ' <<<"$out"; then spl_ai_relane "$a" "$key" "$id" "$slug" "$brief" "$out"; return 0; fi
    do_log "WARN the lane for $key was not enqueued ($(tail -1 <<<"$out" | cut -c1-200))"; return 0
  }
  do_log "OK enqueued lane $slug for $key (ask ${id:0:8})"
}

# SPL-6720: the enqueue refused the lane because its discussion is archived
# (SPL-5671; ALERT_ISSUE_DISCUSSION 7cc26bd2, 2026-11-27: two alert lanes lost
# with a WARN only). As c-001 did by hand (ask 94e1fa5f): re-raise the lane on
# a live topic, the alert's own #alerts topic when that one is live, else a
# fresh #alerts topic posted for it; only then close the refused ask.
# AI_ARCHIVED collects the re-raised keys, AI_LOST the ones that could not be
# (their refused ask stays open in the asks book): the tick tells the holder.
spl_ai_relane() {  # ALERT KEY ASK_ID SLUG BRIEF REFUSAL
  local a="$1" key="$2" old="$3" slug="$4" brief="$5" out topic id arch
  arch="$(sed -n 's/.*its topic \([0-9a-f-]*\) was archived at.*/\1/p' <<<"$6" | sed -n 1p)"
  do_log "ERROR the lane for $key was refused: its discussion ${arch:-?} is archived (ALERT_ISSUE_DISCUSSION=$ALERT_ISSUE_DISCUSSION); re-raising it on a live topic"
  topic="$(jq -r '.topic' <<<"$a")"
  if [[ ! "$topic" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ || "$topic" == "$arch" || "$topic" == "$ALERT_ISSUE_DISCUSSION" ]]; then
    out="$(spl_ai_run ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" DESK_CHANNEL=alerts DESK_KIND=note DESK_ORIGIN="$key" \
      DESK_BODY="$(jq -r --arg k "$key" '"Alert investigation \($k): the lane of this alert runs on this topic, the alert discussion is archived (SPL-6720). Alert: \(.text[0:300])"' <<<"$a")" \
      -- do_spl_desk_post)"
    topic="$(grep '^{' <<<"$out" | tail -1 | jq -r '.send.task_id // .task_id // empty' 2>/dev/null)"
    [[ "$topic" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
      { spl_ai_lost "$key" "no fresh #alerts topic: $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  fi
  { spl_ai_brief "$a" "$key" "$slug" "$topic" >"$brief" && [[ -s "$brief" ]]; } ||
    { spl_ai_lost "$key" "the brief $brief was not rewritten"; return 1; }
  id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
  out="$(spl_ai_run ASK_ID="$id" ASK_KIND=task ASK_FROM="$AI_HOLDER" ASK_TOPIC="$topic" \
    ASK_SUMMARY="alert investigation $key (re-raise of ${old:0:8}, its discussion archived): $(jq -r '.text[0:100]' <<<"$a")" \
    ASK_DISCUSSION="$topic" -- do_spl_ask_put)" ||
    { spl_ai_lost "$key" "the re-raised ask was not recorded: $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  out="$(spl_ai_run ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE="claude:$slug" ASK_BY="$AI_HOLDER" \
    ASK_DISCUSSION="$topic" -- do_spl_spawn_enqueue)" ||
    { spl_ai_lost "$key" "the re-raised lane was not enqueued: $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  AI_ARCHIVED="${AI_ARCHIVED:+$AI_ARCHIVED }$key"
  spl_ai_run ASK_ID="$old" ASK_REASON="not queued, its discussion is archived (SPL-5671): re-raised as ask ${id:0:8} on topic ${topic:0:8}" \
    ASK_BY="$AI_HOLDER" -- do_spl_ask_close >/dev/null || do_log "WARN the refused ask ${old:0:8} of $key was not closed"
  spl_ai_run ISSUE_REF="$key" ENV="$ENV" TENANT_ID="$TENANT_ID" DESK_AGENT="$DESK_AGENT" \
    ISSUE_BODY="The alert discussion is archived: the investigator lane runs on /t/$topic (ask ${id:0:8}, SPL-6720)." \
    -- do_spl_issue_comment >/dev/null || do_log "WARN the topic of $key's re-raised lane was not commented on it"
  do_log "OK enqueued lane $slug for $key on the live topic ${topic:0:8} (ask ${id:0:8})"
}

spl_ai_lost() {  # KEY WHY
  AI_LOST="${AI_LOST:+$AI_LOST }$1"
  do_log "ERROR the lane for $1 was NOT re-raised, no lane ($2); its refused ask stays open"
}

# SPL-6720, after a tick whose enqueue met an archived discussion: the ERROR
# line and ONE spool note to the orch holder, each key as re-raised or NOT.
# Sets AI_END_RC, the tick's rc: 3, or the 1 of a failed write or a failed note.
# ALERT_ISSUE_SEND replaces spool-send.sh (tests).
spl_ai_archived_end() {  # RC
  local send="${ALERT_ISSUE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" rc=0 body what=""
  [[ -n "$AI_ARCHIVED" ]] && what="re-raised on a live topic: $AI_ARCHIVED"
  [[ -n "$AI_LOST" ]] && what="${what:+$what; }NOT re-raised, no lane (raise them by hand): $AI_LOST"
  do_log "ERROR ALERT_ISSUE_DISCUSSION $ALERT_ISSUE_DISCUSSION is archived, the enqueue refused lanes: $what"
  body="alert issue tick on ${AI_HOLDER##*@}: ALERT_ISSUE_DISCUSSION $ALERT_ISSUE_DISCUSSION is archived, so the enqueue refused alert lanes (SPL-5671): $what (see the tick log). Point ALERT_ISSUE_DISCUSSION in $root/dispatch/lease.conf at a live topic; every tick says this again until then (SPL-6720)."
  SPOOL_ROOT="$root" SPOOL_ASKS=0 SPOOL_BIN="${SPL_SPOOL:-${SPOOL_BIN:-}}" bash "$send" --from "${AI_HOLDER%@*}" --to "${AI_HOLDER%@*}" \
    --kind note --task alert-issue --no-ask --body "$body" >/dev/null 2>&1 6>&- 7>&- 8>&- || rc=$?
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  if (( rc >= 10 || rc == 2 )); then
    do_log "ERROR the archived-discussion note did NOT reach $AI_HOLDER (spool-send exit $rc)"; AI_END_RC=1; return 0
  fi
  do_log "OK told $AI_HOLDER: ALERT_ISSUE_DISCUSSION is archived"
  AI_END_RC=3; (( $1 == 0 )) || AI_END_RC="$1"
}

# AI_PRIO is the issue's priority, and so its lane's (SPL-10195).
spl_ai_brief() {
  jq -r --arg prio "${AI_PRIO:-}" --arg key "$2" --arg slug "$3" --arg topic "$4" --arg epic "${ALERT_ISSUE_EPIC:-SPL-2364}" \
    --arg spec "${ALERT_ISSUE_SPEC:-csi-spl-doc/specs/146-reliability-round}" '
"# Lane brief: investigate alert \($key), read-only (one small task, claude)

Origin-Issue: \($key)
Discussion: topic \($topic)
Epic: \($epic)
Spec: \($spec)
Class: bug
Kind: complex_coding\(if $prio == "" then "" else "\nPriority: \($prio)" end)

Placement slug `\($slug)`, filed by do_spl_alert_issue_tick (SPL-4828). The alert issue \($key) is the origin: the placer files this lane its own issue, and \($key) stays open for the fix lane. Report to the CURRENT dispatch lease holder (`cd csi-spl-orc && SPOOL_ROOT=/var/spool-hub LEASE_CMD=show ./run -a do_spl_dispatch_lease`), kind result, and comment your findings on \($key).

## The alert
- text: \(.text[0:600])
- source: \(.src)
- fingerprint: `fp:\(.hash)` = `\(.fp)`
- refs: \(.refs | join(", "))

## Do (READ-ONLY)
1. Find the cause: read the code on origin/master, the logs and the state the alert names. Re-measure; say n and the tree for every number.
2. Comment on \($key): the cause, the evidence (command + output), the file and test a fix needs, and its kind. Stop there.

## Do NOT
Edit any file, commit or push; write anything on prd or dev (no apply, no restart, no issue status change); install anything; spawn agents. A fix is a new lane the holder places.
"' <<<"$1"
}

# Take a failed action back out of the state: its alerts unseen, its count
# and, for a file, the fingerprint itself.
spl_ai_rollback() {
  local f="$1" a="$2"
  jq -c --argjson a "$a" '
    reduce $a.refs[] as $r (.; del(.seen[$r]))
    | if $a.op == "file" then del(.fps[$a.hash]) | (if $a.lane then .lanes |= .[:-1] else . end)
      else .fps[$a.hash].count -= $a.n
        | (if $a.op == "reopen" and $a.lane then .lanes |= .[:-1] | del(.fps[$a.hash].last_lane_at) else . end) end' "$f" >"$f.new" && mv "$f.new" "$f"
}

spl_ai_summary() {
  jq -r --arg dry "$AI_DRY" '"alert issue tick\(if $dry != "0" then " (dry run)" else "" end): \(.actions | length) fingerprint(s): "
    + "\([.actions[] | select(.op == "file")] | length) new, \([.actions[] | select(.op == "comment")] | length) repeat, "
    + "\([.actions[] | select(.op == "reopen")] | length) reopen, \([.actions[] | select(.op == "hold")] | length) held, "
    + "\([.actions[] | select(.lane)] | length) lane(s); \(.state.lanes | length) lane(s) in 24 h"' <<<"$1" |
    while IFS= read -r l; do do_log "INFO $l"; done
  jq -r '(.skipped // [])[] | "#alerts topic \(.topic) skipped: \(.why)"' <<<"$1" |
    while IFS= read -r l; do do_log "INFO $l"; done
}
