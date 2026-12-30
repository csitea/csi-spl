#!/bin/bash
#------------------------------------------------------------------------------
# @description Take a human post (SPEC-spool-fleet-roles.md 3): the taker
# @description posts ONE plain line in that topic, to that human, through
# @description do_spl_desk_reply - "Taken by <id>@<box>: <plan>. I post the
# @description result here." - and, in the same call, the optional spool note
# @description to the agents (TAKE_NOTIFY). Before this the take step was a
# @description prompt habit: measured 2026-10-08 (t1 bc1a43e1, n=1) an OD took
# @description a post with a note to the agents only, and the human saw no
# @description reply in the topic until the full answer, much later.
# @description The take line is also the first agent reply in the topic, which
# @description is what makes the taker its owner (spec 3, "The owner record").
# @description It is NOT the answer for the unanswered sweep (SPL-1718): the
# @description sweep holds a take-last topic SWEEP_TAKE_GRACE minutes
# @description (default 30), then lists it again until a real answer.
# @description Idempotent: one take line per human post still unanswered, per
# @description taker (SPL-5141: the rule is per post, SPEC-spool-fleet-roles.md
# @description 3; one line per topic left a follow-up post with no take line).
# @description The post is the topic's newest human post no agent has answered
# @description (do_spl_take_post). The ledger is <spool root>/dispatch/take.log
# @description ("<epoch> <topic> <id>@<box> <plan> <post msg id>", tab-separated);
# @description a second call for the same post posts nothing and exits 0 saying
# @description TAKEN-ALREADY. A row with no post id (older, or taken while the
# @description topic could not be read) covers a post no newer than the row.
# @description A topic that cannot be read, or has nothing unanswered, keeps one
# @description line per (topic, taker). A failed post is not recorded, so a
# @description re-run posts it. Dry run unless DRY_RUN=0.
# @description A take of a post one person addressed to another (to_id HUM-n, or
# @description @-mentions of people only) is refused by do_spl_desk_reply's
# @description human-to-human gate and not recorded (SPL-3967).
# @description One line per POST, whoever takes it (SPL-5514): a ledger row of
# @description another taker that names the same post covers it too (one box,
# @description 2026-11-09: seats c-003 and c-002 each took post 382450e2 of
# @description topic 965283be, 108 s apart; the check was per taker).
# @description Deferred (SPL-5514, owner poll d0c7b716 item 1): the take line
# @description waits until cnf env.box.desk_ack_defer_s seconds after the human
# @description post. A call before then starts itself again in the background
# @description (TAKE-DEFERRED), records it in <spool root>/dispatch/
# @description take-defer.pending ("<due> <topic> <post msg id> <id>@<box>")
# @description and returns at once, with the TAKE_NOTIFY note; a second call
# @description for that post, any taker on this box, starts nothing
# @description (TAKEN-ALREADY). The background run is one sleep until then,
# @description not a loaded ./run; it then reads the topic again for THAT post
# @description (DESK_TAKE_AFTER: a later human post does not hide it) and posts
# @description only when no agent answered it. An agent answer means no take
# @description line at all (TAKE-QUIET), and so does a topic the deferred run
# @description cannot read. A post the first read cannot name is taken at
# @description once, as before.
# @description An ack line already in the topic after the post (a take line or
# @description a poll "noted" line, from any seat on any box) covers the post
# @description too (TAKEN-ALREADY): the take ledger is per box, the topic is
# @description not. Two boxes that read the topic in the same few seconds,
# @description before either line shows in hub-tail, can still both post.
# @description A topic in a channel the box map holds from automatic posts
# @description (channel-rules.tsv column 7 no-auto-post, its row or the
# @description workspace's * row; take-line-by-code.md 3.2, SPL-6068) gets no
# @description take line, now or deferred: TAKE-HELD names the channel and the
# @description map, exit 0, the TAKE_NOTIFY notes still go out. A map that
# @description cannot tell (missing, unreadable, a bad column 7) holds too. The
# @description channels come from the topic read (do_spl_take_post's
# @description TAKE-CHANNELS line); a topic that cannot be read is taken as before.
# @description A paused topic (spec 179 5.2 row 3, spl_topic_paused) gets no take
# @description line, now or deferred: TAKE-PAUSED, exit 0, nothing in take.log
# @description and no TAKE_NOTIFY note. A deferred run that wakes to a pause
# @description stops the same way. A pause that cannot be read takes as before.
# @description Only a seat that holds its role takes (SPL-9992, cnf
# @description env.box.role_holder_gate, spl_role_holder_gate): a role seat
# @description (001-003) that no fresh lease names on this box is refused, one
# @description FATAL line naming the holder, nothing posted. A deferred run was
# @description checked when it was started.
# @param ENV (required) - dev, prd or self (passed on to do_spl_desk_reply)
# @param TENANT_ID (required) - the workspace of the topic
# @param DESK_AGENT (required) - the taker's agent id (its desk)
# @param DESK_TO (required) - the human who wrote the post (HUM-n)
# @param DESK_TASK (required) - the full topic uuid
# @param TAKE_PLAN (required) - the one-line plan, e.g. "I read the hub logs"
# @param TAKE_BOX (optional) - the taker's box; default this machine's desk box id
# @param TAKE_NOTIFY (optional) - space-separated agent ids told by spool note that DESK_AGENT owns the topic
# @param TAKE_REPLY_CMD (optional) - replaces "<proj>/run -a do_spl_desk_reply" (tests)
# @param TAKE_SEND (optional) - replaces spool-send.sh (tests)
# @param TAKE_POST_CMD (optional) - replaces "<proj>/run -a do_spl_take_post" (tests); under SPOOL_TEST=1 with none the topic is not read
# @param TAKE_POST_TIMEOUT (optional) - seconds for that read, default 20
# @param ACK_DEFER_S (optional) - replaces cnf env.box.desk_ack_defer_s (0 = post at once)
# @param TAKE_DEFER_RUN (optional) - replaces "<proj>/run" for the deferred run (tests)
# @param TAKE_DEFER_SLEEP (optional) - replaces "sleep" before the deferred run (tests)
# @param TOPIC_PAUSED_CMD (optional) - replaces the pause read, gets the topic id, prints the hub's `lane --paused --topic` answer (tests)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=csitea DESK_AGENT=c-002 DESK_TO=HUM-10 DESK_TASK=<full topic uuid> TAKE_PLAN='I read the hub logs' DRY_RUN=0 ./run -a do_spl_take
#------------------------------------------------------------------------------
do_spl_take() {
  # spec 165 3.3 (SPL-4344): a watcher seat is read-only, read from the chain
  declare -F spl_watcher_refuse >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_watcher_refuse do_spl_take || return 1
  declare -F spl_role_holder_gate >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-desk-lease-gate.func.sh" || return 1
  declare -F spl_asks_proven_id >/dev/null || source "$PROJ_PATH/src/bash/run/spl-asks-open.func.sh" || return 1
  spl_role_holder_gate do_spl_take "" "${DESK_TASK:-}" || return 1  # SPL-9992
  spl_lease_init || return 1
  local agent="${DESK_AGENT:-}" to="${DESK_TO:-}" task="${DESK_TASK:-}" plan="${TAKE_PLAN:-}"
  local box="${TAKE_BOX:-$(spl_desk_box_default)}" f="$LEASE_DIR/take.log"
  [[ "${ENV:-}" =~ ^(dev|prd|self)$ ]] || { do_log "FATAL ENV must be dev, prd or self, got: '${ENV:-}'"; return 1; }
  [[ "${TENANT_ID:-}" =~ ^[A-Za-z0-9_-]+$ ]] || { do_log "FATAL TENANT_ID is required"; return 1; }
  [[ "$agent" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL DESK_AGENT is not an id: '$agent'"; return 1; }
  [[ "$to" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL DESK_TO must be the human who posted (HUM-n), got: '$to'"; return 1; }
  task="${task,,}"
  [[ "$task" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL DESK_TASK must be the full topic uuid, got: '${DESK_TASK:-}'"; return 1; }
  [[ "$box" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL TAKE_BOX is not a box id: '$box'"; return 1; }
  plan="$(tr '\t\n\r' '   ' <<<"$plan")"; plan="${plan%% }"; plan="${plan%.}"
  [[ -n "${plan// }" ]] || { do_log "FATAL TAKE_PLAN is required: one line on what you do next"; return 1; }
  (( ${#plan} <= 300 )) || { do_log "FATAL TAKE_PLAN is one line, at most 300 characters (got ${#plan})"; return 1; }
  if [[ "${SPOOL_TEST:-}" == 1 && ( -z "${TAKE_REPLY_CMD:-}" || "$(realpath -m "$LEASE_DIR")" == "$(realpath -m /var/spool-hub/dispatch)" ) ]]; then
    do_log "FATAL SPOOL_TEST=1 needs TAKE_REPLY_CMD and a scratch SPOOL_ROOT: a test never posts for real"; return 96
  fi
  local by="$agent@$box" body mark="" post="" post_at=""
  body="Taken by $by: $plan. I post the result here."
  spl_take_defer_wait
  spl_take_paused_stop "$task" && return 0
  local got chans
  got="$(spl_take_post "$task" "${TAKE_DEFER_POST:-}")"
  IFS=$'\t' read -r mark post post_at < <(sed '/^TAKE-CHANNELS/d' <<<"$got") || true
  chans="$(sed -n 's/^TAKE-CHANNELS\( \|$\)/ /p' <<<"$got" | tail -n 1)"
  if [[ -n "${TAKE_DEFER_POST:-}" && "$post" != "$TAKE_DEFER_POST" ]]; then
    echo "TAKE-QUIET $task: post $TAKE_DEFER_POST was answered in time, no take line"; return 0
  fi
  if [[ "$mark" == TAKE-ACKED ]]; then
    echo "TAKEN-ALREADY $task by $by: an ack line already follows post $post in the topic"; return 0
  fi
  if spl_take_seen "$f" "$task" "$by" "$post" "$post_at"; then
    echo "TAKEN-ALREADY $task by $by: no second take line"; return 0
  fi
  # shellcheck disable=SC2086 # the channel names, split on purpose
  [[ -n "$chans" ]] && spl_take_held_stop "$task" "$by" "$to" "$plan" $chans && return 0
  local due
  if due="$(spl_take_defer_due "$post" "$post_at")"; then
    spl_take_defer "$task" "$by" "$plan" "$box" "$post" "$due" "$to"; return
  fi
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    do_log "INFO DRY_RUN would post to $to in topic $task ($TENANT_ID): $body"
    [[ -n "${TAKE_NOTIFY:-}" ]] && do_log "INFO DRY_RUN would tell ${TAKE_NOTIFY} by spool note"
    do_log "OK DRY_RUN nothing was sent. Re-run with DRY_RUN=0 to take it."
    return 0
  fi
  local out rc=0
  out="$( (
    flock -w 30 9 || { echo "FATAL could not lock $f.lock"; exit 1; }
    spl_take_seen "$f" "$task" "$by" "$post" "$post_at" && { echo "TAKEN-ALREADY $task by $by: no second take line"; exit 3; }
    spl_take_reply "$to" "$task" "$body" >&2 || { echo "FATAL the take line was not posted in $task: nothing recorded, re-run to retry"; exit 1; }
    printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$task" "$by" "$plan" "$post" >> "$f" ||
      { echo "FATAL posted, but could not record it in $f"; exit 1; }
    echo "TAKEN $task by $by: $body"
  ) 9> "$f.lock" )" || rc=$?
  echo "$out"
  (( rc == 3 )) && return 0
  (( rc == 0 )) || return 1
  spl_take_notify "$task" "$by" "$to" "$plan"
}

# 0 when the ledger <f> already holds a take of <topic> that covers [post]
# (posted at epoch [post at]): a row naming that post, by any taker, or a row
# of <id>@<box> with no post id no older than it. With no [post], any row of
# the pair.
spl_take_seen() {
  [[ -f "$1" ]] && awk -F'\t' -v t="$2" -v b="$3" -v p="${4:-}" -v at="${5:-0}" '
    $2 == t && p != "" && $5 == p { f = 1 }
    $2 == t && $3 == b && (p == "" || ($5 == "" && $1 + 0 >= at + 0)) { f = 1 }
    END { exit !f }' "$1"
}

# Print why <tenant>'s <channel>... is held from automatic posts and exit 0:
# a channel the box map holds (column 7 no-auto-post, its row or the
# workspace's * row), or one it cannot tell about (no map, an unreadable map,
# a bad column 7, a name that is not a channel's). Exit 1 = none is held, or
# no channel at all (a DM). The one no-auto-post check of a take line
# (take-line-by-code.md 3.2, SPL-5212 / SPL-6068); the caller loads
# channel-rules.inc.sh.
spl_take_held() {
  local tenant="$1" ch rc fault; shift
  for ch in "$@"; do
    [[ "$ch" =~ ^${CR_CHANNEL_RX}$ ]] || { echo "cannot tell whether the box map holds #$ch (not a channel name)"; return 0; }
    rc=0; cr_no_auto_post "$tenant" "$ch" 2>/dev/null || rc=$?
    (( rc == 0 )) && { echo "no-auto-post channel #$ch: the box map holds it from automatic posts"; return 0; }
    (( rc == 1 )) || { fault="$(cr_map_fault)"; echo "cannot tell whether the box map holds #$ch${fault:+ (the map is $fault)}"; return 0; }
  done
  return 1
}

# When a channel of the topic is held (spl_take_held): print TAKE-HELD with
# why and the map, send the TAKE_NOTIFY notes, exit 0; no take line, no
# deferred run, nothing in the ledger. Exit 1 = not held, take it.
spl_take_held_stop() {
  local task="$1" by="$2" to="$3" plan="$4" why; shift 4
  if declare -F cr_no_auto_post >/dev/null ||
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/channel-rules.inc.sh"; then
    why="$(spl_take_held "$TENANT_ID" "$@")" || return 1
  else
    why="the channel rules lib cannot be read"
  fi
  echo "TAKE-HELD $task by $by: $why; no take line (box map $(cr_map 2>/dev/null || echo unknown))"
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    [[ -n "${TAKE_NOTIFY:-}" ]] && do_log "INFO DRY_RUN would tell ${TAKE_NOTIFY} by spool note"
  else
    spl_take_notify "$task" "$by" "$to" "$plan"
  fi
  return 0
}

# Spec 179 5.2 row 3: when <topic> is paused (spl_topic_paused), print
# TAKE-PAUSED and exit 0: no take line, no deferred run, no note, nothing in
# the ledger. Called before the take is deferred and again in the deferred run
# once it wakes (after spl_take_defer_wait). Exit 1 = not paused, or the pause
# cannot be read (the hub still refuses the take line in a paused topic).
spl_take_paused_stop() {
  local p
  declare -F spl_topic_paused >/dev/null || source "$PROJ_PATH/src/bash/run/spl-topic-pause.func.sh" || return 1
  p="$(spl_topic_paused "$1")" || return 1
  echo "TAKE-PAUSED $1: the topic is paused (by ${p% *} since ${p##* }); no take line"
}

# The deferred run (TAKE_DEFER_DUE set): sleep until the due epoch.
spl_take_defer_wait() {
  local left
  [[ "${TAKE_DEFER_DUE:-}" =~ ^[0-9]+$ ]] || return 0
  left=$((TAKE_DEFER_DUE - $(date +%s)))
  (( left > 0 )) && sleep "$left"
  return 0
}

# Print the deferral seconds: ACK_DEFER_S, else cnf env.box.desk_ack_defer_s;
# 0 when neither is a number (no cnf on the box: post at once, as before).
spl_take_defer_s() {
  local s="${ACK_DEFER_S:-}"
  if [[ -z "$s" ]]; then
    declare -F spl_box_ws_cnf >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-workspace.func.sh" 2>/dev/null
    declare -F spl_box_ws_cnf >/dev/null && s="$(spl_box_ws_cnf desk_ack_defer_s)"
  fi
  [[ "$s" =~ ^[0-9]+$ ]] && echo "$s" || echo 0
}

# Print the epoch the take line of [post] (posted at [post at]) is due and
# exit 0 when that is still ahead; exit 1 = post now (no post id, no
# deferral, the window is over, or this is the deferred run itself).
spl_take_defer_due() {
  local post="$1" at="${2:-0}" s
  [[ -n "$post" && -z "${TAKE_DEFER_DUE:-}" && "$at" =~ ^[0-9]+$ ]] || return 1
  s="$(spl_take_defer_s)"
  (( s > 0 && at + s > $(date +%s) )) || return 1
  echo $((at + s))
}

# Start do_spl_take again, detached, to post at <due> unless the post is
# answered by then; return at once. One such run per (topic, post) on this
# box: the pending ledger, under the take ledger's lock. The run is a sleep
# that execs ./run at <due>, with no fd of the caller. Dry: say so, start
# nothing.
spl_take_defer() {
  local task="$1" by="$2" plan="$3" box="$4" post="$5" due="$6" to="$7" when out rc=0
  local run="${TAKE_DEFER_RUN:-$PROJ_PATH/run}" f="$LEASE_DIR/take.log" pend="$LEASE_DIR/take-defer.pending"
  when="$(date -u -d "@$due" +%H:%M:%SZ)"
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    do_log "INFO DRY_RUN would wait until $when, then post the take line in $task unless an agent answers post $post first"
    return 0
  fi
  out="$( (
    flock -w 30 9 || { echo "FATAL could not lock $f.lock"; exit 1; }
    if [[ -f "$pend" ]] && awk -F'\t' -v t="$task" -v p="$post" '$2 == t && $3 == p { f = 1 } END { exit !f }' "$pend"; then
      echo "TAKEN-ALREADY $task by $by: the take line of post $post already waits until $when"; exit 3
    fi
    { [[ -f "$pend" ]] && awk -F'\t' -v old="$(( $(date +%s) - 3600 ))" '$1 + 0 >= old' "$pend"
      printf '%s\t%s\t%s\t%s\n' "$due" "$task" "$post" "$by"; } >"$pend.tmp" && mv "$pend.tmp" "$pend" ||
      { echo "FATAL could not record the deferred take in $pend"; exit 1; }
    # One simple command behind the &: a "cd / && ..." list would background a
    # bash that keeps this lock (fd 9) and the $( ) pipe until the run ends.
    # shellcheck disable=SC2016,SC2086 # sh expands its own args; $run is a command line, split on purpose
    TAKE_DEFER_DUE="$due" TAKE_DEFER_POST="$post" TAKE_PLAN="$plan" TAKE_BOX="$box" TAKE_NOTIFY="" DRY_RUN=0 \
      setsid sh -c 'cd / || exit 1; sl="$1" left="$2"; shift 2; "$sl" "$left"; exec "$@"' sh "${TAKE_DEFER_SLEEP:-sleep}" \
      "$(( due > $(date +%s) ? due - $(date +%s) : 0 ))" $run -a do_spl_take \
      </dev/null >>"$LEASE_DIR/take-defer.out" 2>&1 7>&- 8>&- 9>&- &
    echo "TAKE-DEFERRED $task by $by: the take line waits until $when for post $post; none if an agent answers first"
  ) 9> "$f.lock" )" || rc=$?
  echo "$out"
  (( rc == 3 )) && return 0
  (( rc == 0 )) || return 1
  spl_take_notify "$task" "$by" "$to" "$plan"
}

# Print "<TAKE-POST|TAKE-ACKED>\t<msg id>\t<epoch>" of the post to take in
# <topic> ([post]: that post only, the deferred run); nothing when the topic
# cannot be read or nothing in it is unanswered. Then the read's
# "TAKE-CHANNELS [<channel>...]" line, when it names the topic's channels. Under SPOOL_TEST=1 only
# a test's own TAKE_POST_CMD reads, never a hub. Its output is searched for the
# marked line: ./run prints log lines to stdout around it.
spl_take_post() {
  local cmd="${TAKE_POST_CMD:-}" out
  if [[ -z "$cmd" ]]; then
    [[ "${SPOOL_TEST:-}" == 1 ]] && return 0
    cmd="$PROJ_PATH/run -a do_spl_take_post"
  fi
  # shellcheck disable=SC2086 # a command line, split on purpose
  out="$(DESK_TASK="$1" DESK_TAKE_AFTER="${2:-}" timeout "${TAKE_POST_TIMEOUT:-20}" $cmd 2>/dev/null)" ||
    { do_log "WARN could not read topic $1: one take line per (topic, taker) this time" >&2; return 0; }
  sed -n 's/^\(TAKE-POST\|TAKE-ACKED\) \([A-Za-z0-9-]*\) \([0-9]*\)$/\1\t\2\t\3/p' <<<"$out" | tail -n 1
  sed -n '/^TAKE-CHANNELS\( \|$\)/p' <<<"$out" | tail -n 1
}

# The take line, through do_spl_desk_reply (DESK_TO + full DESK_TASK: post
# THERE, no inbox read). The caller's ENV / TENANT_ID / DESK_AGENT / DESK_BOX
# ride along in the environment.
spl_take_reply() {
  local cmd="${TAKE_REPLY_CMD:-$PROJ_PATH/run -a do_spl_desk_reply}"
  # shellcheck disable=SC2086 # a command line, split on purpose
  DESK_TO="$1" DESK_TASK="$2" DESK_BODY="$3" DESK_BODY_FILE="" DESK_KIND=note DRY_RUN=0 \
    timeout "${TAKE_TIMEOUT:-120}" $cmd 9>&-
}

# The spool note to each TAKE_NOTIFY id: who owns the topic now. A failed
# note is a WARN, never a failure: the human already has the take line.
spl_take_notify() {
  local task="$1" by="$2" to="$3" plan="$4" id
  local send="${TAKE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  for id in ${TAKE_NOTIFY:-}; do
    bash "$send" --from "${by%@*}" --to "$id" --kind note --task "$task" \
      --body "TAKEN by $by: $to's post in topic $task; plan: $plan. Do not reply in the topic." >/dev/null 2>&1 ||
      do_log "WARN could not tell $id that $by took $task"
  done
  return 0
}
