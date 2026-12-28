#!/bin/bash
#------------------------------------------------------------------------------
# @description Verify the master/failover dispatchers (the counterpart of
# @description do_spl_dispatch_setup). Prints one markdown table, a row per
# @description fact, then exits 1 when any row is a GAP:
# @description   per dispatcher: its agent process (found by SPOOL_AGENT_ID),
# @description   model, permission mode (claude: --dangerously-skip-permissions,
# @description   owner 2026-10-06: bypass is the only mode; another vendor: its
# @description   own launch flags, spool_claude_perm_flags, SPL-1714), and for a
# @description   claude seat only: desk settings loaded
# @description   (the session started after its settings.local.json's desk
# @description   rules were written - the file's birth time; a rewrite for
# @description   another rule does not unload them) and their
# @description   allow rule matching the desk-reply command its brief teaches
# @description   (one command, no &&/;/|/$()), a desk
# @description   seat in every workspace, unread inbox messages
# @description   the lease: holder is a dispatcher and its age is under LEASE_STALE
# @description   the renew and watch loops: each holds its run lock
# @description   the unanswered sweep: its last delivered run is under
# @description   DISPATCH_SWEEP_STALE s old, with its open count (SPEC 3.2)
# @description   per workspace: inbound - humans posted in the last
# @description   DISPATCH_SILENCE_WINDOW min and the dispatchers' desk received
# @description   files, and no post was stored unsigned (CLE-77876).
# @description   #issues, #tasks and #probe are in neither count (SPL-1648)
# @description   per workspace and channel: every OD seat (orchestrator, master,
# @description   failover) of every fleet box subscribed, where the workspace
# @description   seats it (owner 2026-10-03, SPEC 2.1; the hub delivers a web UI
# @description   post to a channel's subscribed agents; do_spl_dispatch_subscribe
# @description   fixes it); per workspace: every such OD seat seated (rostered),
# @description   counting only the ids a box runs (seats in some workspace read);
# @description   one it does not run is an ok "not run on this box" row (SPL-8507)
# @description Read-only: one read of the hub DB per workspace (as the env SA,
# @description DISPATCH_CHECK_SUBS=0 skips it), no write.
# @param ENV (required) - dev or prd, the hub the desks seat at
# @param DISPATCH_MASTER / DISPATCH_FAILOVER / DISPATCH_ORCH (optional) - as do_spl_dispatch_setup
# @param DISPATCH_TENANTS (optional) - as do_spl_dispatch_setup
# @param DISPATCH_MODEL (optional) - when set, a dispatcher on another model is a GAP
# @param DISPATCH_UNREAD_MAX (optional) - more unread than this is a GAP, default 20; rotation churn is not unread (SPL-5097)
# @param DISPATCH_CHECK_SUBS (optional) - 0 skips the channel rows (no DB read)
# @param DISPATCH_SWEEP (optional) - 0 skips the sweep row
# @param DISPATCH_SWEEP_STALE (optional) - seconds, default 1800 (three missed 10-min ticks)
# @param DISPATCH_DEPLOY_LAG (optional) - 0 skips the deploy-lag rows (CLE-77918:
# @param   a hub / WUI input unserved on dev or prd after DISPATCH_LAG_GRACE min is a GAP)
# @param DISPATCH_ROTATE_STALE (optional) - seconds since the last dispatcher rotation (spec 060 FR-072), default 10800
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ENV=prd ./run -a do_spl_dispatch_check
#------------------------------------------------------------------------------
do_spl_dispatch_check() {
  spl_dispatch_cnf || return 1
  rm -rf "$SPL_DISPATCH_TMP"
  local id pid gaps=0 v t seats miss n model vendor
  local max="${DISPATCH_UNREAD_MAX:-20}"
  echo "| what | value | verdict |"
  echo "|---|---|---|"
  row() { echo "| $1 | $2 | $3 |"; [[ "$3" == GAP* ]] && gaps=$((gaps + 1)); return 0; }
  for id in "$DISPATCH_MASTER" "$DISPATCH_FAILOVER"; do
    pid="$(spl_lease_agent_pid "$id")"
    if [[ -z "$pid" ]]; then
      row "$id process" "none with SPOOL_AGENT_ID=$id" "GAP not running"
    else
      row "$id process" "pid $pid, SPOOL_AGENT_ID=$id" ok
      vendor="$(spl_dispatch_vendor "$pid")"
      spl_dispatch_perm_row "$id" "$pid" "$vendor"
      model="$(spl_dispatch_model "$pid" "$vendor")"
      if [[ -n "${DISPATCH_MODEL:-}" && -n "$model" && "$model" != "$DISPATCH_MODEL"* ]]; then
        row "$id model" "$model" "GAP not $DISPATCH_MODEL"
      else
        row "$id model" "${model:-unknown}" ok
      fi
      spl_dispatch_reply_row "$id" "$pid" "$vendor"
    fi
    seats=0 miss=""
    for t in $DISPATCH_TENANTS; do
      if spl_dispatch_seated "$id" "$t"; then seats=$((seats + 1)); else miss+=" $t"; fi
    done
    [[ -z "$miss" ]] && row "$id desks" "$seats/$(wc -w <<<"$DISPATCH_TENANTS") workspaces" ok ||
      row "$id desks" "$seats/$(wc -w <<<"$DISPATCH_TENANTS"), missing:$miss" "GAP seat it"
    n="$(spl_dispatch_unread "$id")"
    (( n > max )) && row "$id unread" "$n" "GAP over $max" || row "$id unread" "$n" ok
  done
  # the inbound rows judge the desk against the lease holder's box
  spl_lease_read; spl_lease_conf
  if [[ "${DISPATCH_CHECK_SUBS:-1}" != 0 ]]; then
    spl_dispatch_check_tenants ||
      row "channel subscriptions" "could not read them for: $DISPATCH_TENANTS" "GAP see the log"
  fi
  spl_lease_read
  local age=$(( $(spl_lease_now) - LT ))
  spl_lease_conf
  local hid; hid="$(spl_lease_holder_id)"
  if spl_lease_remote && [[ "$LH" != *@unreachable ]] && (( age <= LEASE_STALE )); then
    row lease "$LH, ${age}s old" "ok (fleet: held on another machine, this one stands by)"
  elif [[ "$hid" != "$DISPATCH_MASTER" && "$hid" != "$DISPATCH_FAILOVER" ]]; then
    row lease "$LH" "GAP holder is not a dispatcher"
  elif (( age > LEASE_STALE )); then
    row lease "$LH, ${age}s old" "GAP stale (over ${LEASE_STALE}s)"
  else
    v=ok; [[ "$hid" == "$DISPATCH_FAILOVER" ]] && v="ok (failover active)"
    row lease "$LH, ${age}s old" "$v"
  fi
  local loops=(renew watch)
  spl_lease_conf; [[ -n "${LEASE_FLEET:-}" ]] && loops=(fleet)
  for v in "${loops[@]}"; do
    spl_lease_running "$v" && row "lease $v loop" "pid $(cat "$LEASE_DIR/$v.pid" 2>/dev/null)" ok ||
      row "lease $v loop" "not running" "GAP LEASE_CMD=ensure do_spl_dispatch_lease"
  done
  [[ "${DISPATCH_SWEEP:-1}" != 0 ]] && spl_sweep_check_row
  spl_rotate_check_row
  spl_dispatch_deploy_lag_rows
  echo
  if (( gaps )); then echo "dispatch check: $gaps gap(s)"; return 1; fi
  echo "dispatch check: no gap"
}

# How many messages in seat <id>'s inbox someone must act on (SPL-5097). A
# dispatch-rotate-* message and one the seat sent itself are rotation churn a
# standby seat never archives; a file that is no message counts as unread. The
# from == to match is exact: c-003@sat writing to c-003 is a real message.
# One process reads the whole inbox (SPL-9883): one jq per file was 12.3k
# processes a tick on a 12k inbox, every 3 and 5 min. When it fails, every
# file counts. Nothing is cached: each call reads the inbox as it is.
spl_dispatch_unread() {
  local dir="${SPOOL_ROOT:-/var/spool-hub}/$1/inbox"
  python3 - "$dir" <<'PY' || find "$dir" -maxdepth 1 -type f -printf . 2>/dev/null | wc -c
import json, os, sys

def churn(path):
    try:
        with open(path, encoding="utf-8-sig", errors="replace") as f:
            m = json.load(f)
        task, frm = m.get("task_id") or "", m.get("from")
        return task.startswith("dispatch-rotate-") or (frm is not None and frm == m.get("to"))
    except (OSError, ValueError, AttributeError, RecursionError):
        return False

try:
    files = [e.path for e in os.scandir(sys.argv[1]) if e.is_file(follow_symlinks=False)]
except OSError:
    files = []
print(sum(not churn(p) for p in files))
PY
}

# The permission mode row of seat <id> (process <pid>, <vendor>): a claude
# seat runs --dangerously-skip-permissions and no --permission-mode (owner
# 2026-10-06), another vendor the launch flags its spawn gives it (SPL-1714).
# Needs row().
spl_dispatch_perm_row() {
  local id="$1" pid="$2" vendor="$3" mode flags=""
  mode="$(spl_dispatch_cmd_flag "$pid" --permission-mode)"
  if [[ "$vendor" == claude ]]; then
    if [[ -z "$mode" ]] && spl_dispatch_cmd_has "$pid" --dangerously-skip-permissions; then
      row "$id permission mode" skip-permissions ok
    else
      row "$id permission mode" "${mode:-default}" "GAP not skip-permissions"
    fi
  elif flags="$(spl_dispatch_perm_flags "$vendor")" && spl_dispatch_perm_ok "$pid" "$flags"; then
    row "$id permission mode" "$vendor: $flags" ok
  else
    row "$id permission mode" "$vendor: ${mode:-default}" "GAP not ${flags:-the launch flags of a known vendor}"
  fi
}

# The desk-reply permission row of seat <id> (process <pid>, <vendor>). The
# settings file and its allow rules are Claude's; another vendor's seat runs
# on its own launch flags, judged in the permission mode row (SPL-1714).
# Needs row().
spl_dispatch_reply_row() {
  local id="$1" pid="$2" vendor="$3" wt
  wt="$(spl_dispatch_worktree "$id")"
  if [[ "$vendor" != claude ]]; then
    row "$id desk-reply permission" "$vendor seat, no Claude settings file" "ok (its launch flags allow it)"
  elif [[ ! -f "$wt/.claude/settings.local.json" ]]; then
    row "$id desk-reply permission" "no $wt/.claude/settings.local.json" "GAP run do_spl_dispatch_setup"
  elif ! spl_dispatch_reply_allowed "$id" "$wt/.claude/settings.local.json"; then
    row "$id desk-reply permission" "no allow rule matches the brief's desk-reply command" \
      "GAP the taught command is not one command the rule allows: DRY_RUN=0 do_spl_dispatch_setup, relaunch $id"
  elif spl_dispatch_stale_desk_rules "$pid" "$wt/.claude/settings.local.json"; then
    row "$id desk-reply permission" "desk rules written after the session started" "GAP relaunch $id"
  else
    row "$id desk-reply permission" loaded ok
  fi
}

# The vendor of the agent process <pid>: its comm, else its argv[0] name
# (vibe renames itself "Vibe CLI"). claude, grok, mistral, agy or qwen;
# anything else is printed as it is and has no launch flags.
spl_dispatch_vendor() {
  local root="${LEASE_PROC_ROOT:-/proc}" c="" a=""
  { read -r c < "$root/$1/comm"; } 2>/dev/null
  case "$c" in claude|grok|agy|qwen) echo "$c"; return 0 ;; vibe|"Vibe CLI") echo mistral; return 0 ;; esac
  { IFS= read -r -d '' a < "$root/$1/cmdline"; } 2>/dev/null
  case "${a##*/}" in claude|grok|agy|qwen) echo "${a##*/}" ;; vibe) echo mistral ;; *) echo "${c:-unknown}" ;; esac
}

# The launch flags every <vendor> seat carries: the one helper the spawn
# uses (spool_claude_perm_flags, 060 FR-061), never a copy of its table.
spl_dispatch_perm_flags() {
  # shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
  ( source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1 &&
      spool_claude_perm_flags "$1" 2>/dev/null )
}

# 0 when the command line of <pid> carries every flag of <flags> and its
# --permission-mode is the one <flags> names (none named: no mode at all).
spl_dispatch_perm_ok() {
  local pid="$1" want="" f prev=""
  # shellcheck disable=SC2086  # the flags are words
  set -- $2
  for f in "$@"; do
    [[ "$prev" == --permission-mode ]] && want="$f"
    [[ "$f" == --* ]] && ! spl_dispatch_cmd_has "$pid" "$f" && return 1
    prev="$f"
  done
  [[ "$(spl_dispatch_cmd_flag "$pid" --permission-mode)" == "$want" ]]
}

# The value after <flag> on the process's command line (or "<flag>=v").
spl_dispatch_cmd_flag() {
  local a prev="" root="${LEASE_PROC_ROOT:-/proc}"
  while IFS= read -r -d '' a; do
    [[ "$prev" == "$2" ]] && { echo "$a"; return 0; }
    [[ "$a" == "$2="* ]] && { echo "${a#*=}"; return 0; }
    prev="$a"
  done < "$root/$1/cmdline"
  return 0
}

# 0 when the process's command line carries the bare flag <2>.
spl_dispatch_cmd_has() {
  local a root="${LEASE_PROC_ROOT:-/proc}"
  while IFS= read -r -d '' a; do
    [[ "$a" == "$2" ]] && return 0
  done < "$root/$1/cmdline"
  return 1
}

# --model from the command line, else, for a claude <vendor> (the default),
# the last model the session's transcript recorded
# (<HOME>/.claude/projects/<cwd with / and . as ->/<session>.jsonl).
spl_dispatch_model() {
  local pid="$1" root="${LEASE_PROC_ROOT:-/proc}" m home cwd sid
  m="$(spl_dispatch_cmd_flag "$pid" --model)"
  [[ -n "$m" ]] && { echo "$m"; return 0; }
  [[ "${2:-claude}" == claude ]] || return 0
  if declare -F spool_proc_environ >/dev/null; then
    home="$(spool_proc_environ "$root" "$pid" | tr '\0' '\n' | sed -n 's/^HOME=//p' | sed -n 1p)"
  else
    home="$(tr '\0' '\n' < "$root/$pid/environ" 2>/dev/null | sed -n 's/^HOME=//p' | sed -n 1p)"
  fi
  cwd="$(readlink "$root/$pid/cwd" 2>/dev/null)"
  [[ -z "$cwd" ]] && declare -F spool_proc_as_owner >/dev/null &&
    cwd="$(spool_proc_as_owner "$root" "$pid" readlink "$root/$pid/cwd")"
  [[ -n "$home" && -n "$cwd" ]] || return 0
  local dir
  dir="$home/.claude/projects/$(tr '/.' '--' <<<"$cwd")"
  sid="$(spl_dispatch_cmd_flag "$pid" --resume)"
  # shellcheck disable=SC2016
  local pick='f=""; [ -n "$2" ] && [ -f "$1/$2.jsonl" ] && f="$1/$2.jsonl"
    [ -n "$f" ] || f="$(ls -t "$1"/*.jsonl 2>/dev/null | sed -n 1p)"
    [ -n "$f" ] && grep -o "\"model\":\"[^\"]*\"" "$f" 2>/dev/null | tail -1'
  # The agent user's home is its own: read its transcript through it.
  if [[ -r "$dir" ]] || ! declare -F spool_proc_as_owner >/dev/null; then
    bash -c "$pick" _ "$dir" "$sid"
  else
    spool_proc_as_owner "$root" "$pid" bash -c "$pick" _ "$dir" "$sid"
  fi | cut -d'"' -f4
}

# 0 when the desk-reply command <id>'s brief teaches (the first `...` span
# naming do_spl_desk_reply; no brief: spl_dispatch_reply_cmd) is ONE command
# and an allow rule Bash(<glob>) in <settings> matches it, * matching anything.
# 2026-10-03: the check said "loaded ok" while c-002's prd reply, taught as
# `cd <main checkout> && ... DESK_BODY="$(cat f)" ...`, was refused.
spl_dispatch_reply_allowed() {
  local brief="$DISPATCH_BRIEF_DIR/brief-dispatcher-$1.md" cmd
  cmd="$(spl_dispatch_reply_cmd "$1")"
  if [[ -f "$brief" ]]; then
    cmd="$(python3 - "$brief" <<'PY'
import re, sys
spans = [s for s in re.findall(r"`([^`]*)`", open(sys.argv[1]).read()) if "do_spl_desk_reply" in s]
print(spans[0] if spans else "", end="")
PY
)"
  fi
  spl_dispatch_rule_allows "$2" "$cmd"
}

# 0 when <cmd> is ONE command (no &&/||/;/|/backtick/newline/$(): the harness
# judges each part of a compound line on its own) and an allow rule
# Bash(<glob>) in <settings> matches all of it, * matching anything.
spl_dispatch_rule_allows() {
  python3 - "$1" "$2" <<'PY'
import json, re, sys
settings, cmd = sys.argv[1:3]
if not cmd or re.search(r"&&|\|\||[;|`\n]|\$\(", cmd):
    sys.exit(1)
try:
    rules = json.load(open(settings)).get("permissions", {}).get("allow", [])
except (OSError, ValueError):
    sys.exit(1)
for r in rules:
    m = re.fullmatch(r"Bash\((.*)\)", r, re.S)
    if m and re.fullmatch(".*".join(map(re.escape, m.group(1).split("*"))), cmd, re.S):
        sys.exit(0)
sys.exit(1)
PY
}

# One row per channel of workspace <t>: every seated OD seat of every fleet
# box that serves <t> in it (a missing one is a GAP), and one row for the OD
# seats of those boxes <t> does not seat (the hub refuses their subscription).
# A box with no OD seat in <t> at all is its own desks row's business.
# Another box's OD seat counts under any vendor letter (spl_dispatch_seat_on).
spl_dispatch_check_tenant() {
  local t="$1" data="$2" ch fb a s want have miss unseated="" notrun="" boxes=""
  for fb in $(spl_dispatch_fleet_boxes); do
    for a in $(spl_dispatch_od_ids); do
      spl_dispatch_seat_on "$data" "$fb" "$a" >/dev/null && { boxes+=" $fb"; break; }
    done
  done
  for fb in $boxes; do
    for a in $(spl_dispatch_od_ids); do
      spl_dispatch_seat_on "$data" "$fb" "$a" >/dev/null && continue
      if (( ${SPL_DISPATCH_READ_PARTIAL:-0} )) || spl_dispatch_box_runs "$fb" "$a"; then unseated+=" $a@$fb"; else notrun+=" $a@$fb"; fi
    done
  done
  for ch in $(sed -n 's/^hon|//p' <<<"$data"); do
    row "$t #$ch" "humans-only (SPL-2423): no OD seat by design" ok
  done
  for ch in $(spl_dispatch_chans "$data"); do
    want=0 have=0 miss=""
    for fb in $boxes; do
      for a in $(spl_dispatch_od_ids); do
        s="$(spl_dispatch_seat_on "$data" "$fb" "$a")" || continue
        want=$((want + 1))
        if spl_dispatch_subbed "$data" "$ch" "$fb" "$s"; then have=$((have + 1)); else miss+=" $s@$fb"; fi
      done
    done
    if [[ -z "$miss" ]]; then
      row "$t #$ch" "OD seats $have/$want" ok
    else
      row "$t #$ch" "OD seats $have/$want, missing:$miss" "GAP do_spl_dispatch_subscribe"
    fi
  done
  [[ -z "$unseated" ]] && row "$t OD seats" "every fleet OD seat seated" ok ||
    row "$t OD seats" "unseated:$unseated" "GAP seat it (do_spl_desk_up), then do_spl_dispatch_subscribe"
  for a in $notrun; do row "$t OD seats" "$a not run on this box" ok; done
  local l bad
  bad="$(spl_dispatch_inbound "$t" "$data")"
  # The fleet dispatch lease held on another box (spec fleet-roles 4.1): its
  # desk receives the posts, this box's desk is silent by design - no GAP.
  if spl_lease_remote && [[ "$LH" != *@unreachable ]] && grep -q '^SILENT ' <<<"$bad"; then
    bad="$(grep -v '^SILENT ' <<<"$bad")"
    [[ -z "$bad" ]] && { row "$t inbound" "this box's desk is not the dispatch desk" "ok (held by $LH)"; return 0; }
  fi
  if [[ -z "$bad" ]]; then
    l="$(sed -n 's/^hum|\([^|]*\)|.*/\1/p' <<<"$data" | sed -n 1p)"
    row "$t inbound" "${l:-0} human posts in $(spl_dispatch_silence_win) min" ok
  else
    while IFS= read -r l; do row "$t inbound" "${l#* "$t" }" "GAP ${l%% *}"; done <<<"$bad"
  fi
}

# do_spl_dispatch_check's tenant rows: every workspace's channels and roster
# are read first (the ONE read spl_dispatch_with_subs makes), then each
# workspace is judged in order, so spl_dispatch_box_runs sees every roster.
# A workspace that failed to read (no file) makes the read partial: then no
# missing OD id is judged "not run", it stays unseated, a GAP (SPL-8630; the
# twin of SPL-8597 W1 in subscribe). The flag is local to this call.
spl_dispatch_check_tenants() {
  local t rc=0 dir SPL_DISPATCH_READ_PARTIAL=0
  dir="$(mktemp -d)" || return 1
  SPL_DISPATCH_SEEN_DIR="$dir"
  spl_dispatch_with_subs spl_dispatch_seen_tenant || rc=1
  for t in $DISPATCH_TENANTS; do
    [[ -f "$dir/$t.txt" ]] || SPL_DISPATCH_READ_PARTIAL=1
  done
  for t in $DISPATCH_TENANTS; do
    [[ -f "$dir/$t.txt" ]] || continue
    spl_dispatch_check_tenant "$t" "$(cat "$dir/$t.txt")" || rc=1
  done
  rm -rf "$dir"; unset SPL_DISPATCH_SEEN_DIR
  return $rc
}

# Keep the data of workspace <t> for spl_dispatch_check_tenants.
spl_dispatch_seen_tenant() {
  printf '%s' "$2" > "$SPL_DISPATCH_SEEN_DIR/$1.txt"
}

# 0 when <box> runs OD seat <id> (SPL-8507): the box seats it (under any
# vendor letter, spl_dispatch_seat_on) in at least one workspace this check
# read. A box announces only the agents it runs, so an id seated nowhere is
# one the box does not run: prd 2026-12-18, a box that retired its c-002 and
# kept c-001 + c-003 read "unseated: c-002@<box>" in every workspace, a GAP
# whose advice (do_spl_desk_up) would seat a desk nobody answers. No rosters read (the
# function called alone): 0, every OD id counts, as before.
spl_dispatch_box_runs() {
  local f
  [[ -n "${SPL_DISPATCH_SEEN_DIR:-}" && -d "$SPL_DISPATCH_SEEN_DIR" ]] || return 0
  for f in "$SPL_DISPATCH_SEEN_DIR"/*.txt; do
    [[ -f "$f" ]] || continue
    spl_dispatch_seat_on "$(cat "$f")" "$1" "$2" >/dev/null && return 0
  done
  return 1
}

# The dispatcher's worktree: the identity map's (<spool root>/agents/<id>.json,
# written at spawn), else <main checkout>-wt/<id>. Never the running checkout.
spl_dispatch_worktree() {
  local m="${SPOOL_ROOT:-/var/spool-hub}/agents/$1.json" w=""
  [[ -f "$m" ]] && w="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("worktree") or "")' "$m" 2>/dev/null)"
  [[ -n "$w" && -d "$w" ]] && { echo "$w"; return 0; }
  echo "${DISPATCH_REPO}-wt/$1"
}

# The epoch this machine last took the dispatch lease from ANOTHER machine
# (or from none): the last "FLEET dispatch: <id>@<other> -> <id>@<me>" line of
# lease.log (spl_fleet_apply). A swap between the ids of one box is no
# takeover. Empty when there is none.
spl_rotate_takeover_at() {
  local me="${LEASE_MACHINE:-$(spl_desk_box_default)}" at
  at="$(sed -n "s/^\([^ ]*\) FLEET dispatch: \([^ ]*\) -> [^ ]*@$me\$/\1 \2/p" "${LEASE_LOG:-$LEASE_DIR/lease.log}" 2>/dev/null |
    awk -v me="$me" '$2 !~ ("@" me "$") {t=$1} END {print t}')"
  [[ -n "$at" ]] && date -u -d "$at" +%s 2>/dev/null
}

# The dispatcher rotation (spec 060 FR-072): a GAP when its last DONE is
# older than DISPATCH_ROTATE_STALE s while the switch is on and this machine
# holds the dispatch lease. The age counts from the later of the last DONE
# and the takeover: a box that took the lease from another one rotates at its
# next :15, and its own DONE dates from before the other box held the lease
# (c-330, prd 2026-10-05: sat took it from another box at 08:16:12Z, its tick read
# "last done 187078s ago" until the 09:15Z rotation wrote the stamp).
# Needs the lease read (LH) and row().
spl_rotate_check_row() {
  local last age took stale="${DISPATCH_ROTATE_STALE:-10800}"
  if declare -F spl_dispatch_rotate_on >/dev/null && ! spl_dispatch_rotate_on; then
    row "dispatch rotation" "switched off (rotate.conf)" ok; return 0
  fi
  if spl_lease_remote; then
    row "dispatch rotation" "the lease is held on another machine" "ok (not rotated here)"; return 0
  fi
  last="$(cat "$LEASE_DIR/rotate.dispatch.last" 2>/dev/null)"
  if [[ ! "$last" =~ ^[0-9]+$ ]]; then
    row "dispatch rotation" "never ran" "GAP DRY_RUN=0 do_spl_dispatch_rotate_install_cron, then read $LEASE_DIR/rotate.log"; return 0
  fi
  age=$(( $(spl_lease_now) - last ))
  took="$(spl_rotate_takeover_at)"
  if [[ "$took" =~ ^[0-9]+$ ]] && (( took > last )); then
    age=$(( $(spl_lease_now) - took ))
    if (( age > stale )); then
      row "dispatch rotation" "none since this box took the lease ${age}s ago" "GAP over ${stale}s - read $LEASE_DIR/rotate.log"
    else
      row "dispatch rotation" "this box took the lease ${age}s ago, rotates at the next :15" ok
    fi
    return 0
  fi
  if (( age > stale )); then
    row "dispatch rotation" "last done ${age}s ago" "GAP over ${stale}s - read $LEASE_DIR/rotate.log"
  else
    row "dispatch rotation" "last done ${age}s ago" ok
  fi
}
