#!/bin/bash
# do_spl_lane_issue: the workspace of a brief's topic (SPL-10083; owner HUM-10,
# csitea msg b69140b3: "you MUST use the CSI code"). A brief with no
# `Workspace:` line and no issue key whose `Topic:` / `Discussion:` line names
# a topic of another workspace files its issue there, never in the lease's
# tenant. The rule: csi-spl-doc/doc/md/lane-issue-and-docs.md 5.1b.
#
# A topic is asked through a desk (`spool hub-tail --task`): the hub answers
# rows only in the topic's own workspace. The lease's workspace is asked
# first; a hit there decides and no other desk is asked. Else every other
# workspace with a desk on this box is asked. Each read waits at most
# SPL_TOPIC_WS_TIMEOUT (15) s and a failed read is asked once more.
# Callers: spl_lane_issue_ws. Test seams: spl_lane_issue_topic_ws_tenants,
# spl_lane_issue_topic_probe.

# spl_lane_issue_brief_topic BRIEF -> the full topic uuid of the brief's first
# `Topic:` or `Discussion:` line, lower case; rc 1: none.
spl_lane_issue_brief_topic() {
  local u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' t
  t="$(grep -m1 -oiE "^[-*_ >]*(Topic|Discussion)[*_ ]*:[*_\` ]*$u" "$1" 2>/dev/null | grep -oiE "$u\$")"
  [[ -n "$t" ]] || return 1
  printf '%s\n' "${t,,}"
}

# spl_lane_issue_topic_ws_tenants ENV BOX -> every workspace with a desk on BOX.
spl_lane_issue_topic_ws_tenants() {
  local p
  while IFS= read -r p; do
    p="${p%/"$2"/spool}"; printf '%s\n' "${p##*/}"
  done < <(spl_desk_glob "*/$2/spool" "$1") | grep -xE "$WR_TENANT_RE" | sort -u
}

# spl_lane_issue_topic_probe ENV TENANT BOX TOPIC -> rc 0: TOPIC has posts in
# TENANT; 1: none, or no desk there; 2: the read failed or timed out. The
# posts stay in this function: only the last stderr line reaches the log.
spl_lane_issue_topic_probe() {
  local d out err rc=0
  d="$(spl_desk_dir "$2" "$3" "$1")" || return 1
  [[ -d "$d/spool" ]] || return 1
  [[ -n "${SPL_HUB_URL:-}" ]] || return 2
  [[ -n "${SPL_SPOOL:-}" ]] || spl_host_spool >/dev/null 2>&1 || return 2
  err="$( { out="$(timeout "${SPL_TOPIC_WS_TIMEOUT:-15}" env SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" SPOOL_BOX_ID="$3" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$2" "$SPL_SPOOL" hub-tail --task "$4" --json)" || exit $?; grep -q '^{' <<<"$out" || exit 99; } 2>&1 >/dev/null)" || rc=$?
  (( rc != 99 )) || return 1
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

# spl_lane_issue_topic_ws ROOT BRIEF -> "<tenant>\t<topic>" of the other
# workspace that holds the brief's topic; rc 1: the lease's tenant files it
# (a hit there, no topic, or no answer elsewhere and no failed read there: a
# failed read of the lease's own workspace alone never refuses); rc 2:
# refused, one FATAL line names the workspace and the map file.
spl_lane_issue_topic_ws() {
  local root="$1" brief="$2" topic conf e lt box t rc why hits=() bad=()
  li_key_from_brief "$brief" >/dev/null && return 1
  [[ -z "${LANE_ISSUE_KEY:-}" ]] || return 1
  topic="$(spl_lane_issue_brief_topic "$brief")" || return 1
  conf="$root/dispatch/lease.conf"
  e="${ENV:-$(sed -n 's/^LEASE_ENV=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)}"
  lt="$(sed -n 's/^LEASE_TENANT=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)"; lt="${lt:-t1}"
  [[ -n "$e" ]] || return 1
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  [[ -n "${SPL_HUB_URL:-}" ]] || ENV="$e" do_spl_desk_cnf >/dev/null 2>&1 || true
  spl_lane_issue_topic_ask "$e" "$lt" "$box" "$topic" && return 1
  while IFS= read -r t; do
    [[ -n "$t" && "$t" != "$lt" ]] || continue
    rc=0; spl_lane_issue_topic_ask "$e" "$t" "$box" "$topic" || rc=$?
    case "$rc" in 0) hits+=("$t") ;; 2) bad+=("$t") ;; esac
  done < <(spl_lane_issue_topic_ws_tenants "$e" "$box")
  if (( ${#hits[@]} > 1 )); then why="it answers in ${hits[*]}"
  elif (( ${#bad[@]} && ! ${#hits[@]} )); then why="workspace ${bad[*]} could not be read (twice)"
  else (( ${#hits[@]} )) || return 1; printf '%s\t%s\n' "${hits[0]}" "$topic"; return 0
  fi
  do_log "FATAL refused, nothing filed: topic $topic of brief $brief is not a topic of $lt, and $why: put a 'Workspace: <tenant>' line in the brief (that workspace needs its row in the box map $(wr_map)), or run again" >&2
  return 2
}

# spl_lane_issue_ws_stamp BRIEF TENANT TOPIC DRY: the brief ends with
# `Workspace: <tenant>` (a placer's line, spl_spawn_brief_same), so every later
# read of it names the workspace. A dry run writes nothing; rc 1: not written.
spl_lane_issue_ws_stamp() {
  if (( $4 )); then
    do_log "INFO DRY_RUN topic $3 is a topic of workspace $2: would add 'Workspace: $2' to $1 and file the issue there" >&2; return 0
  fi
  { [[ -z "$(tail -c1 "$1")" ]] || printf '\n'; printf 'Workspace: %s\n' "$2"; } >>"$1" 2>/dev/null ||
    { do_log "FATAL refused, nothing filed: cannot write 'Workspace: $2' into $1"; return 1; }
  do_log "INFO topic $3 is a topic of workspace $2: $1 now says 'Workspace: $2' (SPL-10083)" >&2
}
