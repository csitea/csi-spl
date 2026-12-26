#!/bin/bash
#------------------------------------------------------------------------------
# @description Answer, from a desk agent's pane, the human who last wrote to it
# @description in the WUI - the reply leg of do_spl_desk_up. The agent reads its
# @description own inbox, takes the newest message from a human (a HUM-* sender,
# @description the id a signed-in WUI session carries), and sends one message
# @description back into the SAME topic, addressed to box-wui, so the answer
# @description appears in the browser's open DM.
# @description   1. `spool recv --as <agent>` on the desk root (no --ack: the
# @description      message stays in the inbox unless DESK_ACK=1)
# @description   2. the conversation to answer. When DESK_TASK names a topic,
# @description      the answer goes into THAT topic, full stop (owner rule, prd
# @description      t1 topic b280b0e8, 2026-09-29) - no inbox read, so a busy
# @description      desk's undrained inbox cannot block a reply into a named
# @description      topic. Otherwise the picker runs. NOT simply "the newest
# @description      human": two people (or a probe) writing to the same agent
# @description      would then take turns stealing each other's topic, and an
# @description      answer meant for one appears under the other - measured
# @description      2026-09-21, while the owner watched. So: only messages
# @description      NEWER than this desk's last answer count, and
# @description        - exactly one such (sender, topic)  -> answer it
# @description        - several                            -> REFUSE, exit 4,
# @description          and name them; pass DESK_TO / DESK_TASK to choose
# @description        - none                               -> exit 3
# @description      DESK_TO overrides the human; DESK_TASK overrides the topic
# @description      and skips the picker (the recv JSON rides on stdin, never
# @description      argv - an undrained inbox once overran ARG_MAX, 2026-09-29)
# @description   3. `spool send --from <agent> --to <hum> --task <task>
# @description      --to-box box-wui --kind <DESK_KIND>`; the desk's hub-run
# @description      sidecar flushes it to the hub
# @description   4. spec 067 rule 2: when the answered message is a DM about a
# @description      channel topic T (its ref_task_id, else the poke DM's
# @description      "needs you in <wui>/t/<T>" link), the answer goes IN T,
# @description      tagging the person (@HUM-n). It falls back to the DM,
# @description      carrying --ref T, when this desk cannot read T (hub-tail
# @description      returns nothing) or the post into T fails (edge 2). The
# @description      DESK_TO + full DESK_TASK form reads no message: no T.
# @description   5. SPL-2553: an answer to a person in a #lobby WELCOME topic
# @description      (its subject is a desk-welcome-text.py text) goes to a DM
# @description      with that person, carrying --ref <the welcome topic>,
# @description      never into the topic: every #lobby member reads it, and a
# @description      newcomer's support questions there were public (owner
# @description      HUM-10, t1 cd9b0f47 msg 118f32d7). One DM topic per
# @description      welcome topic and person (a uuid5 of tenant, topic and
# @description      person), so every desk's answers there share it. A topic
# @description      list the desk cannot read keeps the answer in the topic.
# @description A body that opens with **Live** is refused (FATAL, nothing sent)
# @description without its proof: a sha on origin/master served by dev and prd
# @description (or `no deploy`), a `checked:` and a `not checked:` line
# @description (spl_desk_live_proof; how-to-post.md rule 16, SPL-2122).
# @description A body that says a lane is placed is refused (FATAL, nothing
# @description sent) unless the fleet lane map shows each lane it names live
# @description (spl_desk_placed_check; how-to-post.md rule 19, SPL-3524).
# @description A body that opens **Planned, not built yet.** is refused (FATAL,
# @description nothing sent) unless it names an ask id the hub ask book shows
# @description queued or placed (spl_desk_planned_ask; how-to-post.md rule 15,
# @description SPL-3525).
# @description A body that says a lane is working now ("is checking", "is
# @description building", "a lane ... now", **In progress**) on an ask the
# @description book shows queued, not placed, is refused (FATAL with its
# @description position and hold reason, nothing sent; spl_desk_running_ask;
# @description how-to-post.md rule 15, SPL-3819).
# @description A body whose first line claims done work (a word of
# @description cnf/desk-reply/done-claim-words.txt: done, live, landed, ...) is
# @description refused (FATAL, nothing sent) without a `checked:` line saying
# @description how it was checked; a blocker and a question are exempt
# @description (_spl_desk_reply_checked_how; how-to-post.md rule 22, SPL-5518).
# @description A body with a commit sha on the same line as "on master" or
# @description "landed" is refused (FATAL, nothing sent) unless, after a fetch,
# @description that sha is an ancestor of origin/master of DESK_SHA_REPO; an
# @description unknown sha and a failed fetch refuse too, "not on master" and
# @description "not landed" are no claim, and a **Live** post is left to rule
# @description 16's proof (_spl_desk_reply_sha_on_master; how-to-post.md rule
# @description 22, SPL-5994).
# @description A body that offers an archive poll of its topic ("(A) Archive
# @description this topic"), says the topic is resolved / nothing waits on the
# @description person, or leads with "Resolved:" is refused (FATAL naming the
# @description non-zero counts, nothing sent) when the topic's card print
# @description (topic-status-card.sh --print --waits-only --topic, seam
# @description DESK_WAITS_CMD) reads a non-zero count of open issues, live
# @description lanes, queued asks or open forms (spl_desk_waits_zero;
# @description runbook-dispatcher.md section 3, SPL-7621). Quoted, fenced,
# @description negated, conditional and question text claims nothing. Checked
# @description in the dispatch lease's tenant and env only; elsewhere, and
# @description when the print gives no Waits line or a "?" count, it is a WARN
# @description and the post is sent. A dry run checks it when DESK_TASK is a
# @description full topic uuid.
# @description A body that says released / deployed with a commit sha but no
# @description /releases/ link for it gets a WARN per sha (spec 065 7.3, L9):
# @description ask the lane to add the line do_release_note_link prints. A
# @description warning only - the answer is still sent, unchanged.
# @description Prints one JSON line (msg_id, task_id, to, kind, the answered
# @description message's id and its first characters, and `permalink`: the
# @description WUI deep link <wui>/m/<msg_id> of the post just sent, on the host
# @description of the topic's workspace: the desk's tenant), then the
# @description permalink on its own OK line. A post that asks the owner a
# @description question (DESK_KIND=blocker at least) keeps that link and cites
# @description it whenever it refers to the question again (owner, t1 48d09034;
# @description csi-spl-doc/doc/help/how-to-post.md rule 9). No secret is read.
# @description The hub refuses two posts to a person (SPL-2584, how-to-post.md
# @description rule 18), and nothing is sent: a DM that is not a blocker and
# @description does not answer a DM that person started or wrote in (exit 6,
# @description dm_not_blocker; any agent may answer a person's post in a DM),
# @description and a body that person already got from an agent in the last
# @description 24 h, in a DM or a channel topic (exit 7, duplicate_to_human).
# @description The FATAL names the rule and where the post belongs instead.
# @description The FIRST agent reply in a topic is refused (exit 8, nothing
# @description sent) unless this seat holds the dispatch or orchestrator lease
# @description right now, is a workspace seat of its own workspace or a channel
# @description seat of it, or the human addressed it (a DM, @<id>); a topic's
# @description owner answering again is never refused (SPL-3520,
# @description lib/bash/funcs/spl-desk-lease-gate.func.sh).
# @description A reply is refused (exit 10, nothing sent) when another seat has
# @description already posted in the topic since its newest human post and this
# @description seat neither holds the dispatch lease right now nor was addressed
# @description by that post (a DM, @<id>): one human post, one seat's answer
# @description (SPL-5932, spl_desk_second_seat_gate in
# @description lib/bash/funcs/spl-desk-lease-gate.func.sh). A seat whose brief's
# @description Topic:/Discussion: line names the topic is never refused there,
# @description and a role seat's take line or relay refuses no lane seat (SPL-7544).
# @description A reply is refused (exit 9, nothing sent) when the topic's newest
# @description human post since the last agent post is addressed to people
# @description only: its to_id is a HUM-*, or it is a channel post that
# @description @-mentions people and no agent (SPL-3967,
# @description lib/bash/funcs/spl-desk-human-gate.func.sh). A later human post
# @description for everyone opens the topic again.
# @description On a half-moved box (no SPOOL_DESK_USER, spec 069 8.3.1) a desk
# @description pinned under another user's root and not under the caller's
# @description re-runs this action once as that user (SPL-4938), so the exit
# @description codes and the output are that run's; do_spl_take gets it too.
# @description A desk nothing serves (the caller's unpinned stub, no live sidecar
# @description and no pinned copy to hop to) is refused, dry run too (FATAL, rc 1,
# @description nothing sent; spl_desk_undelivered_refuse, SPL-5115).
# @description A send the spool CLI reports refused for this desk box's ROSTER
# @description write ("roster not updated", "roster not stored", "subscriptions
# @description not stored", roster_duplicate: an announce's refusal, read as the
# @description send's answer)
# @description is checked against the topic: when its newest post from the
# @description agent in the last 15 min carries this body, the post is stored,
# @description so it is reported as sent (exit 0, its msg_id in the JSON line)
# @description with a WARN naming the refusal, and never re-sent or sent as a
# @description DM (_spl_desk_reply_landed, SPL-5644). Else it stays exit 1.
# @description A reply into a paused topic (spec 179 5.2 row 2) is refused by the
# @description hub (topic_paused) and nothing is sent (exit 10): a DM about the
# @description topic is not answered in a DM instead (no spec 067 edge 2
# @description fallback), and a DM with --ref to it is refused too.
# @description Exit 3 when nothing newer than this desk's last answer is
# @description waiting. Exit 4 when more than one human conversation is, which
# @description is a question for the operator, not a guess for the action.
# @description Dry run unless DRY_RUN=0.
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant the desk is seated in
# @param DESK_AGENT (required) - the answering agent id (the pane's id)
# @param DESK_BODY - needed unless DESK_BODY_FILE: the answer text (markdown renders, no fence needed: csi-spl-doc/doc/help/how-to-post.md)
# @param DESK_BODY_FILE (optional) - read the answer text from this file instead
# @param   (the dispatcher's one-command form: no $(cat ...) for the harness to judge).
# @param   A missing file and a file this run user cannot read are different
# @param   FATALS; the latter names the user and the spool root's dispatch/.
# @param DESK_BOX (optional) - default box-desk, the same value do_spl_desk_up used
# @param DESK_WUI_URL (optional) - the WUI base of the permalink, default the env's WUI (cnf env.dns.fqdn).
# @param   The permalink is on the workspace's host under that base: the base
# @param   itself for the apex tenant (019 wui_default_tenant), else
# @param   https://<tenant>.<base host> when the cnf turns tenant hosts on and
# @param   maps the tenant (SPL-1693: a csitea reply on prd is
# @param   https://csitea.<fqdn>/m/<msg_id>, never the apex)
# @param DESK_KIND (optional) - note (default) | result | reject | blocker | msg, or a kind that
# @param   routes as a note: feature | bug | alert | question | idea | decision | docs (spec 033 K.3 E3)
# @param   (blocker = the agent cannot proceed without the human's input; SPL-952)
# @param DESK_TO (optional) - answer THIS human id instead of the newest sender
# @param DESK_TASK (optional) - answer in THIS topic instead of the newest one.
# @param   A full task UUID, or an 8-hex topic-id prefix resolved against the
# @param   inbox (refused when ambiguous or unknown). When given, the answer
# @param   goes into that topic even when no newer human line is waiting; the
# @param   human is DESK_TO, else the topic's opener, else it refuses naming
# @param   DESK_TO. Given with a full UUID and DESK_TO, no inbox is read.
# @param DESK_FILES (optional) - space-separated paths to attach to the answer
# @param   (each sent with `send --put-file`, so it keeps its own name and
# @param   extension, e.g. shot.png; SPL-1776). A path with no known
# @param   extension is refused (how-to-post.md rule 13)
# @param DESK_SHA_REPO (optional) - the git checkout whose origin/master a sha
# @param   claimed "on master" / "landed" is checked against, default the
# @param   checkout of this ./run (a post about another repo names that repo's)
# @param DESK_ACK (optional) - 1 = archive the answered message, default 0
# @param DESK_HUMAN_TO_HUMAN_OK (optional) - the msg id (or its first 8
# @param   characters) of a post one human addressed to another, to answer it
# @param   anyway: when that human then asks the agents (SPL-3967)
# @param DESK_ANY (optional) - 1 = answer the newest human message even when
# @param   several conversations are waiting (the pre-2026-09-21 behaviour)
# @param DESK_OWNER_GO_ONLY (optional) - 1 = send a ```poll form to the owner in his quiet hours
# @param   (cnf env.owner.quiet_hours, his zone; else refused, exit 12): only a form he alone can
# @param   answer; needs DESK_OWNER_GO_CLASS and DESK_OWNER_GO_REASON, logged (SPL-9687)
# @param DESK_OWNER_GO_CLASS (optional) - with DESK_OWNER_GO_ONLY: signin | cloud | iam | terraform | spend | mail | force-push
# @param DESK_OWNER_GO_REASON (optional) - with DESK_OWNER_GO_ONLY: why only the owner can answer it
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=CLE-00 DESK_BODY='Moi! Olen CLE-00.' DRY_RUN=0 ./run -a do_spl_desk_reply
#------------------------------------------------------------------------------
do_spl_desk_reply() {
  # spec 165 3.3 (SPL-4344): a watcher seat is read-only, read from the chain
  declare -F spl_watcher_refuse >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_watcher_refuse do_spl_desk_reply || return 1
  do_require_bin python3 yq || return 1
  do_spl_desk_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  local body="${DESK_BODY:-}" kind="${DESK_KIND:-note}" to="${DESK_TO:-}" task="${DESK_TASK:-}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  local hop_to
  if hop_to="$(spl_desk_action_hop_to "$tenant" "$box")"; then
    spl_desk_live_hop do_spl_desk_reply "$hop_to" "$tenant" "$box" "$agent"; return $?
  fi
  _spl_desk_reply_body_file || return 1
  spl_post_time_apply body || return 1
  local uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' f files=()
  read -r -a files <<<"${DESK_FILES:-}"
  _spl_desk_reply_check_args "$body" "$kind" "$to" "$task" "${files[@]}" || return 1
  spl_desk_live_proof "$body" || return 1
  spl_desk_poll_check "$body" || return 1
  [[ -z "$to" ]] || _spl_desk_reply_quiet body "$to" || return $?
  spl_desk_issue_link_check "$body" "$tenant" || return 1
  spl_desk_placed_check "$body" || return 1
  spl_desk_planned_ask "$body" || return 1
  spl_desk_running_ask "$body" || return 1
  _spl_desk_reply_checked_how "$body" "$kind" || return 1
  _spl_desk_reply_sha_on_master "$body" || return 1

  local hub d
  hub="$SPL_HUB_URL"
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  spl_desk_undelivered_refuse "$d" "$box" "$tenant" "$agent" && return 1
  if (( dry )); then
    [[ "$task" =~ $uuid_re ]] && { spl_desk_waits_zero "$body" "$task" "$tenant" "${ENV:-}" || return 1; }
    do_log "INFO DRY_RUN would: read $agent's inbox on $box and answer the newest human${to:+ $to}${task:+ in task $task} with a $kind${files[*]:+ and ${#files[@]} file(s)}; a DM about a topic is answered in that topic (spec 067)"
    [[ -d "$d/spool/$agent" ]] || do_log "INFO DRY_RUN there is no desk for $agent on $box in $tenant yet ($d): do_spl_desk_up seats one"
    do_log "OK DRY_RUN nothing was sent. Re-run with DRY_RUN=0 to answer."
    return 0
  fi
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)"; return 1; }
  spl_host_spool || return 1

  local ans_to ans_task ans_msg ans_head ans_ref=""
  _spl_desk_reply_choose || return $?
  [[ -n "$to" ]] || _spl_desk_reply_quiet body "$ans_to" || return $?
  spl_desk_waits_zero "$body" "${ans_ref:-$ans_task}" "$tenant" "${ENV:-}" || return 1
  spl_desk_lease_gate "$d" "$box" "$tenant" "$hub" "$agent" "$ans_task" || return $?
  spl_desk_second_seat_gate "$d" "$box" "$tenant" "$hub" "$agent" "$ans_task" || return $?
  spl_desk_human_gate "$d" "$box" "$tenant" "$hub" "$agent" "$ans_task" || return $?

  local ids=()
  spl_desk_attach_args "${files[@]}"

  local sent route=dm sent_task="$ans_task" src=0
  _spl_desk_reply_send || { src=$?; (( src == 6 || src == 7 || src == 10 )) && return "$src"; return 1; }
  local summary link
  summary="$(SPL_SENT="$sent" SPL_ROUTE="$route" SPL_REF="$ans_ref" SPL_LINK_BASE="$(_spl_desk_reply_link_base "$tenant")" \
    _spl_desk_reply_summary "$ENV" "$tenant" "$box" "$agent" "$kind" "$ans_to" "$sent_task" "$ans_msg" "$ans_head")"
  printf '%s\n' "$summary"
  link="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("permalink",""))' "$summary" 2>/dev/null)"
  [[ -n "$link" ]] && do_log "OK permalink $link - keep it; cite it whenever you refer to this post (how-to-post.md rule 9)"
  # The watermark of this desk's conversation: what "newer than the last
  # answer" means next time. It is a hint, not a record - losing it only makes
  # the next run ask instead of choosing.
  python3 -c 'import json,sys; open(sys.argv[1],"w").write(json.dumps({"to":sys.argv[2],"task":sys.argv[3],"ts":sys.argv[4]}))' \
    "$d/answered" "$ans_to" "$ans_task" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" 2>/dev/null ||
    do_log "WARN could not record which conversation $agent just answered ($d/answered)"
  if [[ "${DESK_ACK:-0}" == 1 ]]; then
    spl_desk_spool "$d" "$box" "$tenant" "$hub" -- recv --as "$agent" --ack >/dev/null 2>&1 ||
      do_log "WARN could not archive $agent's inbox after the answer"
  fi
  do_log "OK $agent answered $ans_to in topic $sent_task ($kind${ans_ref:+, $route}); the sidecar flushes it to $hub"
}

# _spl_desk_reply_quiet <body var name> <human>: the owner's quiet hours
# (spl_desk_quiet_check, SPL-9687): 12 when the body's ```poll form waits on
# him in them. Run once: on DESK_TO before any read, else on the human the
# desk chose.
_spl_desk_reply_quiet() {
  declare -F spl_desk_quiet_check >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-desk-quiet-hours.func.sh" || return 1
  spl_desk_quiet_check "$1" "$2"
}

# The hop above (spl_desk_action_hop_to): a desk pinned under another user's
# root re-runs the reply once as that user. A half-moved box (spec 069 8.3.1)
# holds desks under the box user and the agent user before box.env names
# SPOOL_DESK_USER (SPL-4938: FATAL no desk on sat's csi-rel, every hourly
# rotation). It hops also with SPOOL_DESK_USER set (SPL-4985, R7 W1 by c-340):
# the fleet loop's asks tick pages the owner through this reply as the box
# user, before and after MOVE_CMD=switch, and the agent user's root is 0700.

# _spl_desk_reply_choose: the conversation to answer, into the caller's
# ans_to / ans_task / ans_msg / ans_head / ans_ref (do_spl_desk_reply's locals;
# it reads d, box, tenant, hub, agent, to, task, uuid_re). 3 nothing newer to
# answer, 4 several conversations waiting, 1 with the FATAL on a failure.
_spl_desk_reply_choose() {
  if [[ -n "$to" && "$task" =~ $uuid_re ]]; then
    # Owner rule (prd t1 topic b280b0e8, 2026-09-29): a full topic id plus the
    # human means post THERE, full stop - no inbox read at all, so a busy
    # desk's undrained inbox (which once overran ARG_MAX) cannot block it.
    ans_to="$to"; ans_task="$task"; ans_msg=""; ans_head=""
    return 0
  fi
  local recvf pick prc=0
  recvf="$(mktemp "${TMPDIR:-/tmp}/spl-desk-recv.XXXXXX")" || { do_log "FATAL could not make a temp file for $agent's inbox"; return 1; }
  # The recv JSON lands in a FILE, never a shell word: an inbox is never
  # drained, so a busy desk (CLE-001) whose JSON went on argv overran ARG_MAX
  # and python never ran (measured 2026-09-29: "Argument list too long", the
  # pick empty, a waiting topic lost). spl_desk_pick reads the file by path.
  if ! spl_desk_spool "$d" "$box" "$tenant" "$hub" -- recv --as "$agent" >"$recvf" 2>&1; then
    do_log "FATAL recv --as $agent on $box: $(cat "$recvf")"; rm -f "$recvf"; return 1
  fi
  pick="$(spl_desk_pick "$recvf" "$to" "$task" "$d/answered" "${DESK_ANY:-0}")" || prc=$?
  (( prc == 0 )) && ans_ref="$(_spl_desk_reply_ref "$recvf" "$(cut -f3 <<<"$pick")")"
  rm -f "$recvf"
  if (( prc == 3 )); then
    do_log "INFO $agent has nothing newer than its last answer to reply to (inbox $d/spool/$agent/inbox); name a topic with DESK_TASK to answer in it regardless"; return 3
  elif (( prc == 4 )); then
    do_log "FATAL $agent has more than one conversation waiting; name one with DESK_TO and DESK_TASK (or DESK_ANY=1):"
    do_log "FATAL $pick"
    return 4
  elif (( prc == 5 )); then
    do_log "FATAL $pick"; return 1
  elif (( prc != 0 )); then
    do_log "FATAL cannot choose a conversation to answer: $pick"; return 1
  fi
  IFS=$'\t' read -r ans_to ans_task ans_msg ans_head <<<"$pick"
  [[ -n "$ans_to" && -n "$ans_task" ]] || { do_log "FATAL cannot read a human and a topic out of $agent's inbox"; return 1; }
}

# _spl_desk_reply_send: send the answer into the caller's sent / route /
# sent_task (do_spl_desk_reply's locals). Spec 067 rule 2: a DM about topic T
# (ans_ref) is answered IN T tagging the human; edge 2 falls back to the DM
# with --ref T. 1 with the FATAL when the send fails; 6 / 7 when the hub's
# human post guard refused it (_spl_desk_reply_refusal).
_spl_desk_reply_send() {
  local rc=0 errf g
  errf="$(mktemp "${TMPDIR:-/tmp}/spl-desk-send.XXXXXX")" || { do_log "FATAL could not make a temp file for the send's errors"; return 1; }
  _spl_desk_reply_send_to "$errf"; rc=$?
  cat "$errf" >&2
  if (( rc != 0 )); then
    _spl_desk_reply_refusal "$(cat "$errf")"; g=$?
    (( g != 0 )) && rc=$g
  fi
  rm -f "$errf"
  return "$rc"
}

# _spl_desk_reply_refusal <send stderr>: the hub's human post guard (SPL-2584)
# as a FATAL naming the rule and the place the post belongs: 6 for
# dm_not_blocker, 7 for duplicate_to_human, 10 for topic_paused (spec 179
# 5.2 row 2: the hub's onSend refuses an agent's post a person would read in
# a paused topic, a DM with --ref to it too), 0 for any other error.
_spl_desk_reply_refusal() {
  local ops=""
  [[ -r "${SPL_CNF:-}" ]] && ops="$(yq -r '.env.fleet_notices.channel // ""' "$SPL_CNF" 2>/dev/null)"
  if [[ "$1" == *dm_not_blocker* ]]; then
    do_log "FATAL nothing was sent: a DM to $ans_to must be a blocker or a question (DESK_KIND=blocker or DESK_KIND=question, spec 033 K.3 E1) or answer a DM $ans_to started or wrote in (how-to-post.md rule 18, owner t1 4b49e47d). Post it in the channel topic it belongs to (DESK_TASK=<that topic>), or as a new topic: do_spl_desk_post DESK_CHANNEL=<channel>${ops:+; a fleet notice: do_spl_fleet_notice (#$ops)}"
    return 6
  elif [[ "$1" == *duplicate_to_human* ]]; then
    do_log "FATAL nothing was sent: $ans_to already got this text from an agent in the last 24 h (how-to-post.md rule 18, owner t1 4b49e47d msg 85a20ac7). Say something new, or nothing"
    return 7
  elif [[ "$1" == *topic_paused* ]]; then
    do_log "FATAL nothing was sent: topic ${ans_ref:-$ans_task} is paused (spec 179): agents do not post in it, nor answer it in a DM, until a person resumes it"
    return 10
  fi
  return 0
}

# _spl_desk_reply_send_to <stderr file>: the sends of _spl_desk_reply_send,
# their stderr into the file. A guard refusal in the topic is final: the DM
# fallback (edge 2) would only be refused again, or reach the person as a DM.
# So is a paused topic (spec 179 5.2 row 2b): no DM with --ref T instead.
_spl_desk_reply_send_to() {
  local errf="$1" rc=0 ref_args=()
  if [[ -z "$ans_ref" && "$ans_to" == HUM-* ]] && _spl_desk_reply_is_welcome "$d" "$box" "$tenant" "$hub" "$agent" "$ans_task"; then
    ans_ref="$ans_task" route=welcome-dm
    sent_task="$(_spl_desk_reply_welcome_task "$tenant" "$ans_task" "$ans_to")" || { do_log "FATAL no DM topic id for $ans_to"; return 1; }
    sent="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- send --from "$agent" --to "$ans_to" \
      --task "$sent_task" --to-box box-wui --kind "$kind" --body "$body" "${ids[@]}" --ref "$ans_ref" 2>>"$errf")" || rc=$?
    (( rc == 0 )) || _spl_desk_reply_landed "$errf" "$sent_task" "$body" ||
      { do_log "FATAL send $agent -> $ans_to in the DM about welcome topic $ans_ref: $sent"; return 1; }
    do_log "INFO $ans_task is a #lobby welcome topic: $agent answers $ans_to in DM $sent_task, not in front of every member (SPL-2553)"
    return 0
  fi
  if [[ -n "$ans_ref" ]]; then
    if _spl_desk_reply_can_read "$d" "$box" "$tenant" "$hub" "$ans_ref"; then
      local tagged; tagged="$(_spl_desk_reply_tag "$ans_to" "$body")"
      sent="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- send --from "$agent" --to "$ans_to" \
        --task "$ans_ref" --to-box box-wui --kind "$kind" --body "$tagged" "${ids[@]}" 2>>"$errf")" || rc=$?
      if (( rc == 0 )) || _spl_desk_reply_landed "$errf" "$ans_ref" "$tagged"; then
        route=topic; sent_task="$ans_ref"; rc=0
      elif grep -qE 'duplicate_to_human|topic_paused' "$errf"; then
        return 1
      else
        do_log "WARN could not post in topic $ans_ref ($sent): answering $ans_to in the DM instead (spec 067 edge 2)"
        route=dm-fallback; rc=0
      fi
    else
      do_log "WARN $agent cannot read topic $ans_ref (this box holds none of it): answering $ans_to in the DM instead (spec 067 edge 2)"
      route=dm-fallback
    fi
  fi
  if [[ "$route" != topic ]]; then
    [[ "$route" == dm-fallback ]] && ref_args=(--ref "$ans_ref")
    sent="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- send --from "$agent" --to "$ans_to" \
      --task "$ans_task" --to-box box-wui --kind "$kind" --body "$body" "${ids[@]}" "${ref_args[@]}" 2>>"$errf")" || rc=$?
  fi
  (( rc == 0 )) || _spl_desk_reply_landed "$errf" "$ans_task" "$body" ||
    { do_log "FATAL send $agent -> $ans_to in task $ans_task: $sent"; return 1; }
}

# _spl_desk_reply_landed <send stderr file> <task> <body>: SPL-5644. The hub
# answers a refused announce (this desk box's roster write) with an error
# frame that names no msg_id, and the send in flight on that socket may take
# it as its own answer: prd csitea 2026-11-15, "vendor_cap_exceeded (...:
# roster not updated)" exit 1 while the post was stored (msg 0a7efcb5), so
# the seats retried a landed post. Only on such a roster refusal (those
# details, or the token roster_duplicate), 0 when
# <task>'s newest post from the agent in the last 15 min carries <body>: the
# caller's sent is that post ({"msg_id","delivery":"sent"}) and a WARN names
# the refusal. 1 otherwise, the send stays failed.
_spl_desk_reply_landed() {
  local errf="$1" task="$2" text="$3" why out id
  why="$(grep -m1 -E 'roster not (updated|stored)|subscriptions not stored|roster_duplicate' "$errf")" || return 1
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-tail --task "$task" --json 2>/dev/null)" || return 1
  id="$(SPL_TAIL="$out" python3 - "$agent" "$text" <<'EOF_PY'
import datetime as dt, json, os, sys
agent, text = sys.argv[1:]
since = dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=15)
hit = ""
for line in os.environ.get("SPL_TAIL", "").splitlines():
    try:
        m = json.loads(line)
        ts = dt.datetime.fromisoformat(str(m.get("ts", "")).replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        continue
    if m.get("from") == agent and m.get("body") == text and ts >= since:
        hit = str(m.get("msg_id", ""))
print(hit)
EOF_PY
)" || return 1
  [[ -n "$id" ]] || return 1
  sent="{\"msg_id\":\"$id\",\"delivery\":\"sent\"}"
  do_log "WARN the post IS stored in topic $task as msg $id; only this desk box's roster write was refused, do not post it again: ${why#spool: }"
}

# _spl_desk_reply_is_welcome <state dir> <box> <tenant> <hub> <agent> <task>:
# 0 when <task> is a #lobby topic whose subject (its root's first line) is a
# welcome text of desk-welcome-text.py (SPL-2553). The topic list is the box
# twin of the WUI's, newest activity first; one page of 100 holds a topic a
# person just wrote in. hub-tail cannot answer it: a box holds no root posted
# before it was seated (prd cd9b0f47, 2026-10-19: root a90d620c missing).
_spl_desk_reply_is_welcome() {
  local out subject
  out="$(spl_desk_spool "$1" "$2" "$3" "$4" -- topics --as "$5" --channel lobby --limit 100 --json 2>/dev/null)" || return 1
  subject="$(python3 -c '
import json, sys
try:
    page = json.loads(sys.argv[1])
except ValueError:
    sys.exit(1)
for t in page.get("topics") or []:
    if isinstance(t, dict) and t.get("task_id") == sys.argv[2]:
        print(" ".join(str(t.get("subject", "")).splitlines()[:1]))
        sys.exit(0)
sys.exit(1)' "$out" "$6")" || return 1
  python3 "$PROJ_PATH/src/bash/scripts/desk-welcome-text.py" --match <<<"$subject"
}

# _spl_desk_reply_welcome_task <tenant> <welcome task> <human>: the DM topic
# id a desk answers <human> in about that welcome topic, the same on every box.
_spl_desk_reply_welcome_task() {
  python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool:welcome-dm:" + ":".join(sys.argv[1:4])))' "$1" "$2" "$3"
}

# _spl_desk_reply_link_base <tenant>: the WUI base of the permalink, on the
# host of the workspace the post is in (SPL-1693: a csitea reply printed as
# the apex, which is t1). The base is DESK_WUI_URL, else the env's WUI. The
# apex tenant (019 wui_default_tenant) keeps it; another tenant gets
# https://<tenant>.<base host> when the cnf turns tenant hosts on
# (019 wui_tenant_hosts) and maps it (env.dns.mapped_tenants). A self-hosted
# hub, or a cnf that does not say, keeps the base: no host is guessed. An
# unmapped tenant keeps the base too, with a WARN (its host does not resolve).
_spl_desk_reply_link_base() {
  local tenant="$1" base="${DESK_WUI_URL:-${SPL_WUI_URL:-}}"
  local -a v=()
  base="${base%/}"
  if [[ -n "$base" && "${ENV:-}" != self && -r "${SPL_CNF:-}" ]]; then
    mapfile -t v < <(yq -r '[.env.steps."019-firebase-static-site".wui_default_tenant,
        .env.steps."019-firebase-static-site".wui_tenant_hosts,
        ((.env.dns.mapped_tenants // []) | join(" "))] | .[] | (. // "")' "$SPL_CNF" 2>/dev/null)
    if [[ ${#v[@]} -eq 3 && -n "${v[0]}" && "$tenant" != "${v[0]}" && "${v[1]}" == true ]]; then
      if [[ " ${v[2]} " == *" $tenant "* && "$base" =~ ^(https?://)([^/]+)$ ]]; then
        base="${BASH_REMATCH[1]}$tenant.${BASH_REMATCH[2]}"
      else
        do_log "WARN $tenant has no tenant host (env.dns.mapped_tenants): the permalink uses $base" >&2
      fi
    fi
  fi
  printf '%s' "$base"
}

# _spl_desk_reply_summary <env> <tenant> <box> <agent> <kind> <to> <task>
# <answered msg> <answered head>: the JSON line of an answer, with the send
# result from SPL_SENT. With SPL_REF (spec 067) it adds ref_task_id and route:
# topic (answered in it), dm-fallback (edge 2) or dm. With SPL_LINK_BASE and a
# sent msg_id it adds permalink: <base>/m/<msg_id>, the WUI deep link that
# opens exactly that post (owner, t1 48d09034).
_spl_desk_reply_summary() {
  python3 - "$@" <<'EOF_PY'
import json, os, sys
env, tenant, box, agent, kind, to, task, in_msg, head = sys.argv[1:]
sent = os.environ.get("SPL_SENT", "")
try:
    sent = json.loads(sent)
except ValueError:
    pass
row = {"env": env, "tenant": tenant, "box": box, "agent": agent, "kind": kind,
       "to": to, "task_id": task, "answered_msg_id": in_msg, "answered_head": head,
       "send": sent}
if os.environ.get("SPL_REF"):
    row["ref_task_id"], row["route"] = os.environ["SPL_REF"], os.environ.get("SPL_ROUTE", "")
base = os.environ.get("SPL_LINK_BASE", "").rstrip("/")
sent_id = sent.get("msg_id", "") if isinstance(sent, dict) else ""
if base and sent_id:
    row["permalink"] = base + "/m/" + sent_id
print(json.dumps(row, sort_keys=True))

EOF_PY
}

# _spl_desk_reply_ref <recv file> <msg_id>: the channel topic T the answered
# message is about (spec 067 3.3), or nothing. Only a DM counts (a channel post
# is to ALL-0 and already lives in its topic). T is the message's ref_task_id
# when a box reader carries it, else the poke DM's link: the WUI's poke body
# is "<author> needs you in <wui>/t/<T>: ..." (mention-poke.mjs pokeBody).
_spl_desk_reply_ref() {
  python3 - "${1:-}" "${2:-}" <<'EOF_PY'
import json, re, sys
src, msg_id = sys.argv[1], sys.argv[2]
UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
try:
    with open(src) as f:
        msgs = json.load(f) or []
except (OSError, ValueError):
    sys.exit(0)
m = next((x for x in msgs if isinstance(x, dict) and msg_id and x.get("msg_id") == msg_id), None) if isinstance(msgs, list) else None
if not m or str(m.get("to", "")) in ("", "ALL-0"):
    sys.exit(0)
ref = str(m.get("ref_task_id", "")).lower()
if not re.fullmatch(UUID, ref):
    hit = re.search(r"needs you in \S*/t/(" + UUID + r")\b", str(m.get("body", "")), re.I)
    ref = hit.group(1).lower() if hit else ""
if ref and ref != str(m.get("task_id", "")).lower():
    print(ref)
EOF_PY
}

# _spl_desk_reply_can_read <state dir> <box> <tenant> <hub> <task>: 0 when
# this desk box holds any message of topic <task> on the hub (hub-tail serves
# only what the box holds), i.e. its agent sees the topic. Edge 2: never tag a
# person into a topic the answer cannot be seen in.
_spl_desk_reply_can_read() {
  local out
  out="$(spl_desk_spool "$1" "$2" "$3" "$4" -- hub-tail --task "$5" --json 2>/dev/null)" || return 1
  grep -q '^{' <<<"$out"
}

# _spl_desk_reply_tag <human> <body>: body tagging the human (@HUM-n) once:
# a body that already tags them is left as it is.
_spl_desk_reply_tag() {
  if grep -qE "(^|[^A-Za-z0-9_-])@$1([^A-Za-z0-9_-]|\$)" <<<"$2"; then
    printf '%s' "$2"
  else
    printf '@%s %s' "$1" "$2"
  fi
}

# _spl_desk_reply_body_file: DESK_BODY_FILE's text into the caller's body
# (do_spl_desk_reply's local). The FATALS live in spl_desk_load_body_file:
# missing, and exists-but-not-readable by this run user, are different.
# Unset: body stays DESK_BODY.
_spl_desk_reply_body_file() {
  spl_desk_load_body_file body
}

# _spl_desk_reply_kinds: the |-joined kinds do_spl_desk_reply takes, today's
# plus the ones that route as a note (spec 033 K.3 E3, owner Q4 B). The one
# copy of the set: tests/test-spool-kinds.sh reads it from here.
_spl_desk_reply_kinds() { printf '%s\n' "result|reject|blocker|msg|$SPOOL_NOTE_KINDS"; }

# _spl_desk_reply_check_args <body> <kind> <to> <task> <file>...: 0 when the
# answer's inputs are sane, else the FATAL that names the bad one.
_spl_desk_reply_check_args() {
  local body="$1" kind="$2" to="$3" task="$4" f; shift 4
  local uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' pfx_re='^[0-9a-f]{8}$'
  [[ -n "$body" ]] || { do_log "FATAL DESK_BODY must carry the answer text"; return 1; }
  { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spool_kind_in "$(_spl_desk_reply_kinds)" "$kind" || { do_log "FATAL DESK_KIND must be result, reject, blocker, msg or ${SPOOL_NOTE_KINDS//|/, }, got: '$kind'"; return 1; }
  [[ -z "$to" || "$to" =~ ^HUM-[A-Za-z0-9_-]{1,64}$ ]] || { do_log "FATAL DESK_TO must be a human id (HUM-...), got: '$to'"; return 1; }
  [[ -z "$task" || "$task" =~ $uuid_re || "$task" =~ $pfx_re ]] || { do_log "FATAL DESK_TASK must be a lowercase task UUID or an 8-hex topic prefix, got: '$task'"; return 1; }
  for f in "$@"; do
    [[ -f "$f" && -r "$f" ]] || { do_log "FATAL DESK_FILES entry is not a readable file: '$f'"; return 1; }
  done
  spl_desk_attach_check "$@" || return 1
  _spl_desk_reply_release_warn "$body"
  return 0
}

# _spl_desk_reply_checked_how <body> <kind>: SPL-5518 (how-to-post.md rule
# 22; csitea topic 48d75e5f item 4: 7 Correction posts in a week took back a
# done claim, e.g. 7a49e5cb). A post whose first line claims done work, a word
# of cnf/desk-reply/done-claim-words.txt, carries a `checked:` line (or
# `checked how:`) saying how it was checked; else one FATAL on stderr and 1,
# nothing sent. A blocker and a question (the first line ends with "?") are no
# claim; a word after "not", "never", "will be" or "to be" is none either,
# nor one before ", not" (rule 16's **Landed, not live yet**) or a "?" in
# its clause ("Live now? no: ..."). A quoted "> checked:" line from an
# earlier post is no `checked:` line; one in backticks is.
_spl_desk_reply_checked_how() {
  local body="$1" kind="$2" words="${DESK_DONE_WORDS_FILE:-$PROJ_PATH/cnf/desk-reply/done-claim-words.txt}" hit rc=0
  [[ "$kind" == blocker ]] && return 0
  [[ -r "$words" ]] || { do_log "FATAL nothing was sent: cannot read the done-claim word list $words (SPL-5518)" >&2; return 1; }
  hit="$(python3 -c '
import re, sys
words = [l.strip() for l in open(sys.argv[1]) if l.strip() and not l.lstrip().startswith("#")]
lines = sys.argv[2].splitlines()
first = next((l for l in lines if l.strip()), "")
first = re.sub(r"[*_`]", "", re.sub(r"^\s*(@[A-Za-z0-9_-]+[\s,:]*)*", "", first)).strip()
if first.endswith("?") or any(re.match(r"[\s*_`-]*checked(\s+how)?[*_`]*\s*:[*_`\s]*[^*_`\s]", l, re.I) for l in lines):
    sys.exit(1)
for w in words:
    for m in re.finditer(r"(?<![\w-])" + r"\s+".join(map(re.escape, w.split())) + r"(?![\w-])", first, re.I):
        if not re.search(r"\b(not|never|will be|to be)\s+$", first[:m.start()], re.I) and \
           not re.match(r"\s*,\s*not\b|[^.!:;,]*\?", first[m.end():], re.I):
            print(m.group(0))
            sys.exit(0)
sys.exit(1)' "$words" "$body")" || rc=$?
  (( rc == 1 )) && return 0
  if (( rc == 0 )); then
    do_log "FATAL nothing was sent: the first line claims '$hit' but no 'checked:' line says how it was checked; add 'checked: <what you ran and saw>', or open with what is proven (how-to-post.md rule 22, SPL-5518)" >&2
  else
    do_log "FATAL nothing was sent: the done-claim check failed (rc $rc, SPL-5518)" >&2
  fi
  return 1
}

# _spl_desk_reply_sha_on_master <body>: SPL-5994 (how-to-post.md rule 22;
# t1 7e9986f3 msg 42189c54 told the owner "done, b33f2a306 on master", the
# pre-rebase sha: the landed one was dc3f39027). A sha (7..40 lowercase hex
# with a digit and a letter; topic UUIDs cut out first, and so is the id,
# or the list of ids, after an id word: ask(s), msg(s), message(s), topic(s),
# poll(s), request(s), post(s) (also "<word> id"), /t/, /m/ (SPL-6751: "on
# master as 8ccd408a8 (reviewer ask 5ddf4d3a)" was refused) on a line that says
# "on master" or "landed" must be an ancestor of origin/master after a fetch;
# else one FATAL on stderr and 1, nothing sent. An unknown sha and a failed
# fetch refuse too. "not on master", "not landed" (also "not yet", "never")
# are no claim, and a sha in such a clause (cut at ; . ! ? and ", ") is not
# checked: "X is not on master, the landed one is Y" checks Y only. No claim
# line: no fetch. A **Live** post is left to spl_desk_live_proof (rule 16),
# which proves its shas on trunk already, a LIVE_REPO customer repo's too.
_spl_desk_reply_sha_on_master() {
  local body="$1" repo="${DESK_SHA_REPO:-$PROJ_PATH}" sha shas bad=()
  spl_desk_live_opens "$body" && return 0
  shas="$(python3 -c '
import re, sys
claim = re.compile(r"\b(on\s+(origin/)?master|landed)\b", re.I)
neg = re.compile(r"\b(not|never)(\s+yet)?\s+(on\s+(origin/)?master|landed)\b", re.I)
ids = re.compile(r"(\b(?:asks?|msgs?|messages?|topics?|polls?|requests?|posts?)(?:\s+ids?)?\b:?\s*|/[tm]/)"
                 r"[0-9a-f]{7,40}\b(?:(?:\s*,\s*|\s+(?:and|or)\s+|/)[0-9a-f]{7,40}\b)*", re.I)
seen = []
for line in sys.argv[1].splitlines():
    line = re.sub(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", "", line)
    line = ids.sub(lambda m: m.group(1), line)
    if not claim.search(neg.sub("", line)):
        continue
    for c in re.split(r"[;.!?]|,\s", line):
        if neg.search(c):
            continue
        for s in re.findall(r"\b[0-9a-f]{7,40}\b", c):
            if re.search(r"[0-9]", s) and re.search(r"[a-f]", s) and s not in seen:
                seen.append(s)
print(" ".join(seen))' "$body")" || { do_log "FATAL nothing was sent: the on-master sha check failed (SPL-5994)" >&2; return 1; }
  [[ -n "$shas" ]] || return 0
  timeout 60 git -C "$repo" fetch --quiet origin master >/dev/null 2>&1 ||
    { do_log "FATAL nothing was sent: the post says sha $shas is on master / landed, but 'git fetch origin master' failed in $repo, so it cannot be checked (how-to-post.md rule 22, SPL-5994)" >&2; return 1; }
  for sha in $shas; do
    git -C "$repo" rev-parse --verify --quiet "$sha^{commit}" >/dev/null 2>&1 &&
      git -C "$repo" merge-base --is-ancestor "$sha" origin/master 2>/dev/null || bad+=("$sha")
  done
  (( ${#bad[@]} == 0 )) && return 0
  do_log "FATAL nothing was sent: the post says ${bad[*]} is on master / landed, but it is not an ancestor of origin/master in $repo (unknown, or a pre-rebase sha); name the landed sha ('git log origin/master --grep <issue key>'), say 'not on master', or set DESK_SHA_REPO to the repo it is in (how-to-post.md rule 22, SPL-5994)" >&2
  return 1
}

# _spl_desk_reply_release_warn <body>: spec 065 7.3 (L9). A post that says
# released / deployed and names a commit sha carries that sha's note link
# (`/releases/<sha>`). One WARN per sha without one, naming the command that
# prints the line, so the dispatcher asks the lane for it before the owner
# reads the post. Never refuses: a missing link must not lose a report.
# A sha is 7..40 lowercase hex with a digit AND a letter; topic UUIDs are
# skipped. A link covers a sha when either is a prefix of the other.
_spl_desk_reply_release_warn() {
  local body="$1" sha l covered links=() seen=" "
  grep -qiE '\b(released|deployed)\b' <<<"$body" || return 0
  mapfile -t links < <(grep -oE '/releases/[0-9a-f]{7,40}' <<<"$body" | sed 's#^/releases/##')
  while read -r sha; do
    [[ -n "$sha" && "$sha" =~ [0-9] && "$sha" =~ [a-f] && "$seen" != *" $sha "* ]] || continue
    seen+="$sha "
    covered=0
    for l in "${links[@]}"; do [[ "$l" == "$sha"* || "$sha" == "$l"* ]] && { covered=1; break; }; done
    (( covered )) && continue
    do_log "WARN release-note link missing: the post says released/deployed with sha $sha but no /releases/ link; ask the lane to add it (./run -a do_release_note_link SHA=$sha ENV=<dev|prd>). The post is sent unchanged."
  done < <(sed -E 's/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}//g; s#/releases/[0-9a-f]+##g' <<<"$body" |
    grep -oE '\b[0-9a-f]{7,40}\b')
  return 0
}

# spl_desk_pick_topic <recv file> <to override> <task>: spl_desk_pick's named
# DESK_TASK step - resolve an 8-hex prefix, then answer in THAT topic (exit 0)
# or say why it cannot (exit 5). Never exit 3: a named topic never falls through.
spl_desk_pick_topic() {
  python3 - "${1:-}" "${2:-}" "${3:-}" <<'EOF_PY'
import json, re, sys
src, to, task = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(src) as f:
        msgs = json.load(f) or []
except (OSError, ValueError):
    msgs = []
if not isinstance(msgs, list):
    msgs = []
msgs = [m for m in msgs if isinstance(m, dict)]

UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

# An 8-hex (or otherwise partial) DESK_TASK is a topic-id prefix: resolve it to
# the one full task_id the inbox carries; refuse it ambiguous or unknown.
if task and not UUID.match(task):
    cands = sorted({str(m.get("task_id", "")) for m in msgs
                    if str(m.get("task_id", "")).startswith(task)})
    if len(cands) == 1:
        task = cands[0]
    elif not cands:
        print("no topic in this desk's inbox starts with '%s'; pass the full DESK_TASK uuid" % task)
        sys.exit(5)
    else:
        print("DESK_TASK prefix '%s' is ambiguous, name the full uuid: %s" % (task, ", ".join(cands)))
        sys.exit(5)

hums = [m for m in msgs if str(m.get("from", "")).startswith("HUM-")]

def out(to_, task_, m=None):
    head = " ".join(str((m or {}).get("body", "")).split())[:80]
    print("\t".join([to_, task_, (m or {}).get("msg_id", "") if m else "", head]))
    sys.exit(0)

# Owner rule (prd t1 topic b280b0e8, 2026-09-29): "if the agent gives the topic
# id, post there, full stop. The 'answer the last human' logic is used only when
# no topic is given." So a named DESK_TASK never falls through to exit 3.
in_topic = sorted([m for m in hums if m.get("task_id") == task],
                  key=lambda m: (str(m.get("ts", "")), str(m.get("msg_id", ""))))
if to:
    m = next((x for x in reversed(in_topic) if x.get("from") == to), None)
    out(to, task, m)  # obey the explicit human, with a message or without
if in_topic:
    out(in_topic[-1].get("from", ""), task, in_topic[-1])  # the topic's human opener
print("topic %s has no human message in this desk's inbox; name the human with DESK_TO" % task)
sys.exit(5)
EOF_PY
}

# spl_desk_pick <recv file> <to override> <task override> <answered file> <any>:
# the conversation to answer, as "<to>\t<task>\t<msg_id>\t<head>". The recv JSON
# is read from a FILE, never argv - a desk's inbox is never drained, so a busy
# one (its JSON as an argv word) overran ARG_MAX and python never ran (measured
# 2026-09-29: "Argument list too long", the pick empty, a waiting topic lost).
#
# Humans only (a HUM-* sender): a desk answers the person in the browser, not
# another box. When DESK_TASK names a topic, the answer goes into THAT topic
# full stop (owner rule, prd t1 topic b280b0e8, 2026-09-29) - no "newer than
# the last answer" gate. Otherwise, among the human messages, only ones NEWER
# than this desk's last answer are candidates - an inbox is never drained, so
# "the newest human message" alone would keep re-picking whoever spoke most
# recently ANYWHERE, and an answer meant for one person would land in another's.
#
# An 8-hex DESK_TASK is a topic-id prefix, resolved against the inbox's
# task_ids. Exit 3 nothing to answer; exit 4 more than one conversation is
# waiting; exit 5 a named topic could not be resolved or addressed - each
# listed on stdout, a question for the operator, not a guess.
spl_desk_pick() {
  if [[ -n "${3:-}" ]]; then
    spl_desk_pick_topic "${1:-}" "${2:-}" "${3:-}"
    return
  fi
  python3 - "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-0}" <<'EOF_PY'
import json, sys
src, to, answered, any_one = sys.argv[1], sys.argv[2], sys.argv[4], sys.argv[5] == "1"
try:
    with open(src) as f:
        msgs = json.load(f) or []
except (OSError, ValueError):
    msgs = []
if not isinstance(msgs, list):
    msgs = []
msgs = [m for m in msgs if isinstance(m, dict)]

hums = [m for m in msgs if str(m.get("from", "")).startswith("HUM-")]

def out(to_, task_, m=None):
    head = " ".join(str((m or {}).get("body", "")).split())[:80]
    print("\t".join([to_, task_, (m or {}).get("msg_id", "") if m else "", head]))
    sys.exit(0)

# No DESK_TASK: the "answer the last human" picker.
rows = hums
if to:
    rows = [m for m in rows if m.get("from") == to]
rows.sort(key=lambda m: (str(m.get("ts", "")), str(m.get("msg_id", ""))))
if to:
    if rows:
        out(to, rows[-1].get("task_id", ""), rows[-1])
    sys.exit(3)

since = ""
try:
    with open(answered) as f:
        since = str(json.load(f).get("ts", ""))
except (OSError, ValueError, AttributeError):
    since = ""
fresh = [m for m in rows if not since or str(m.get("ts", "")) > since]
if not fresh:
    sys.exit(3)
topics = {}
for m in fresh:
    topics.setdefault((m.get("from", ""), m.get("task_id", "")), []).append(m)
if len(topics) > 1 and not any_one:
    for (frm, tsk), ms in sorted(topics.items(), key=lambda kv: str(kv[1][-1].get("ts", ""))):
        print("DESK_TO=%s DESK_TASK=%s  (%d waiting, newest: %s)"
              % (frm, tsk, len(ms), " ".join(str(ms[-1].get("body", "")).split())[:60]))
    sys.exit(4)
out(fresh[-1].get("from", ""), fresh[-1].get("task_id", ""), fresh[-1])
EOF_PY
}
