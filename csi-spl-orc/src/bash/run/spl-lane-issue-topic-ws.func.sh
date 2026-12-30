#!/bin/bash
# do_spl_lane_issue: the workspace of a brief whose discussion lives in another
# workspace (SPL-10083; owner HUM-10, csitea c147d3cc msg b69140b3: "why are
# you using the t1 workspace the save th eissues of the csitea workspace - you
# MUST use the CSI code"). A brief with no `Workspace:` line and no issue key,
# whose `Topic:` or `Discussion:` line names a topic of another workspace,
# files its issue in that workspace, never through the lease's default tenant.
# The rule: csi-spl-doc/doc/md/lane-issue-and-docs.md section 5.
#
# How the topic's workspace is found: the topic is asked for through a desk
# (`spool hub-tail --task <topic>`; the hub scopes the read to the desk's
# workspace, so only the topic's own workspace answers with rows). The lease's
# own workspace is asked first: it answers, and that decides (its lane, today's
# behaviour; no other desk is asked). Else each other workspace with a desk on
# this box (spl_desk_glob '*/<box>/spool', the lease's env) is asked in turn.
# Exactly one answers: the brief gets the line `Workspace: <tenant>` (so the
# placement, the end, the exit gate and the closer read the same workspace
# later), and the issue goes there through the box map's row
# (spl_lane_issue_ws; no row: refused, nothing filed). None answers and none
# failed: the lease's tenant. None answers and one failed (the topic may be
# that workspace's): refused, nothing filed. Two answer: refused. A failed read
# is asked once more. Each read waits at most SPL_TOPIC_WS_TIMEOUT (15) s, so a
# lane of the lease's workspace costs one hub-tail; another workspace's lane
# costs one per workspace asked; a failing desk adds up to two timeouts.
#
# Callers: spl_lane_issue_ws (place, enqueue). Test seams:
# spl_lane_issue_topic_ws_tenants and spl_lane_issue_topic_probe.

# spl_lane_issue_brief_topic BRIEF -> the full topic uuid of the brief's first
# `Topic:` or `Discussion:` header line, lower case; else LANE_ISSUE_TOPIC when
# it is a full uuid; rc 1 for none (an 8-hex short id cannot be asked).
spl_lane_issue_brief_topic() {
  local u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' t
  t="$(grep -m1 -oiE "^[-*_ >]*(Topic|Discussion)[*_ ]*:[*_\` ]*$u" "$1" 2>/dev/null | grep -oiE "$u\$")"
  [[ -n "$t" ]] || { [[ "${LANE_ISSUE_TOPIC:-}" =~ ^$u$ ]] && t="$LANE_ISSUE_TOPIC"; }
  [[ -n "$t" ]] || return 1
  printf '%s\n' "${t,,}"
}

# spl_lane_issue_topic_ws_tenants ENV BOX -> every workspace with a desk on
# BOX in ENV, one per line.
spl_lane_issue_topic_ws_tenants() {
  local p
  while IFS= read -r p; do
    p="${p%/"$2"/spool}"; printf '%s\n' "${p##*/}"
  done < <(spl_desk_glob "*/$2/spool" "$1") | grep -xE "$WR_TENANT_RE" | sort -u
}

# spl_lane_issue_topic_probe ENV TENANT BOX TOPIC -> rc 0: TOPIC has posts in
# TENANT; 1: none (or no desk there to ask); 2: the read failed.
spl_lane_issue_topic_probe() {
  local d out err rc=0
  d="$(spl_desk_dir "$2" "$3" "$1")" || return 1
  [[ -d "$d/spool" ]] || return 1
  [[ -n "${SPL_SPOOL:-}" ]] || spl_host_spool >/dev/null 2>&1 || return 2
  # stdout holds the topic's posts: only stderr may reach the log
  err="$( { out="$(timeout "${SPL_TOPIC_WS_TIMEOUT:-15}" env SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" SPOOL_BOX_ID="$3" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$2" "$SPL_SPOOL" hub-tail --task "$4" --json)" || exit $?; grep -q '^{' <<<"$out" || exit 99; } 2>&1 >/dev/null)" || rc=$?
  (( rc != 99 )) || return 1  # read, no post: not a topic of TENANT
  (( rc != 0 )) || return 0
  do_log "WARN hub-tail of topic $4 in $2: rc $rc: $(tail -1 <<<"$err" | cut -c1-200)" >&2
  return 2
}

# spl_lane_issue_topic_ask ENV TENANT BOX TOPIC: the probe, once more after a
# failed read; its rc.
spl_lane_issue_topic_ask() {
  local rc=0
  spl_lane_issue_topic_probe "$@" || rc=$?
  if (( rc == 2 )); then rc=0; spl_lane_issue_topic_probe "$@" || rc=$?; fi
  return "$rc"
}

# spl_lane_issue_topic_ws ROOT BRIEF -> the other workspace whose topic the
# brief names; rc 1: none (the lease's tenant files it); rc 2: refused, one
# FATAL line said why.
spl_lane_issue_topic_ws() {
  local root="$1" brief="$2" topic conf e lt box t rc cnf=1 hits=() bad=() ts=()
  li_key_from_brief "$brief" >/dev/null && return 1
  [[ -z "${LANE_ISSUE_KEY:-}" ]] || return 1
  topic="$(spl_lane_issue_brief_topic "$brief")" || return 1
  conf="$root/dispatch/lease.conf"
  e="${ENV:-$(sed -n 's/^LEASE_ENV=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)}"
  lt="$(sed -n 's/^LEASE_TENANT=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)"
  [[ -n "$e" ]] || return 1
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  [[ -n "${SPL_HUB_URL:-}" ]] || ENV="$e" do_spl_desk_cnf >/dev/null 2>&1 || cnf=0
  rc=0; spl_lane_issue_topic_ask "$e" "${lt:-t1}" "$box" "$topic" || rc=$?
  (( rc != 0 )) || return 1  # the lease's own workspace holds it: its lane, no other desk asked
  mapfile -t ts < <(spl_lane_issue_topic_ws_tenants "$e" "$box")
  for t in "${ts[@]}"; do
    [[ -n "$t" && "$t" != "${lt:-t1}" && "$t" != t1 ]] || continue
    (( cnf )) || { bad+=("$t"); continue; }
    rc=0; spl_lane_issue_topic_ask "$e" "$t" "$box" "$topic" || rc=$?
    case "$rc" in 0) hits+=("$t") ;; 2) bad+=("$t") ;; esac
  done
  if (( ${#bad[@]} && ! ${#hits[@]} )); then
    do_log "FATAL refused, nothing filed: topic $topic (brief $brief) is not a topic of ${lt:-t1}, and ${bad[*]} could not be read (twice): it may be theirs. Run again, or put a 'Workspace: <tenant>' line in the brief" >&2
    return 2
  fi
  if (( ${#hits[@]} > 1 )); then
    do_log "FATAL refused, nothing filed: topic $topic (brief $brief) answers in ${hits[*]}: put a 'Workspace: <tenant>' line in the brief" >&2
    return 2
  fi
  (( ${#hits[@]} )) || return 1
  printf '%s\t%s\n' "${hits[0]}" "$topic"
}

# spl_lane_issue_ws_stamp BRIEF TENANT TOPIC DRY: the brief records its
# workspace, a `Workspace: <tenant>` line at its end (with the key lines a
# placer adds there, which spl_spawn_brief_same reads past), so every later
# read of the brief (placement, end, exit gate, closer, the queue's desk
# choice) names it. A dry run writes nothing. rc 1: the brief could not be
# written.
spl_lane_issue_ws_stamp() {
  if (( $4 )); then
    do_log "INFO DRY_RUN topic $3 is a topic of workspace $2: would add 'Workspace: $2' to $1 and file the issue there" >&2; return 0
  fi
  { [[ -z "$(tail -c1 "$1")" ]] || printf '\n'; printf 'Workspace: %s\n' "$2"; } >>"$1" 2>/dev/null ||
    { do_log "FATAL refused, nothing filed: cannot write 'Workspace: $2' into $1, the brief of a topic of workspace $2"; return 1; }
  do_log "INFO topic $3 is a topic of workspace $2: $1 now says 'Workspace: $2' (SPL-10083)" >&2
}
