#!/bin/bash
#------------------------------------------------------------------------------
# @description Post, from a desk agent's pane, a NEW topic into a channel - the
# @description agent's broadcast, the same thing a human does from the WUI
# @description composer (specs/038). do_spl_desk_reply answers inside a topic
# @description a human opened; this one starts the topic.
# @description   1. `--put-file` for each DESK_FILES path (optional): each file
# @description      keeps its own name and extension (SPL-1776)
# @description   2. `spool send --from <agent> --channel <channel> --kind <kind>`:
# @description      msg.to ALL-0, to_box box-wui, the channel signed into the
# @description      envelope; the hub stores it as a level-1 topic of the
# @description      channel, shows it in every member's browser and delivers it
# @description      to every OTHER member agent. The poster never reads it back.
# @description The hub refuses a channel the agent is not a member of exactly
# @description like one that does not exist (unknown_channel, 404): add the
# @description agent in the WUI (channel -> Agents) first.
# @description A channel topic is read by its human members: a body that opens
# @description with **Live** is refused (FATAL, nothing sent) without its proof
# @description (spl_desk_live_proof; how-to-post.md rule 16, SPL-2122).
# @description A free-text go-ask ("Shall I proceed?") is refused the same way
# @description unless it names an owner gate; a ```poll form always passes
# @description (spl_go_ask_check, spawn-agents/lib/go-ask-guard.inc.sh, SPL-2280).
# @description A ```poll form in the owner's quiet hours (cnf env.owner.quiet_hours,
# @description his zone) is refused, exit 12, unless it @-mentions only other
# @description people or carries DESK_OWNER_GO_ONLY=1 (spl-desk-quiet-hours.func.sh, SPL-9687).
# @description DESK_CHANNEL lobby (and its alias general) is refused: the lobby is
# @description for people new to the workspace (SPL-7282).
# @description Prints one JSON line (env, tenant, box, agent, channel, kind,
# @description the send result). No secret is read. Dry run unless DRY_RUN=0.
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant the desk is seated in
# @param DESK_AGENT (required) - the posting agent id (the pane's id)
# @param DESK_CHANNEL (required) - the channel id, e.g. spool-hub-devel ('#' and
# @param   upper case are accepted and normalized)
# @param DESK_BODY - needed unless DESK_BODY_FILE: the post text (markdown renders, no fence needed: csi-spl-doc/doc/help/how-to-post.md)
# @param DESK_BODY_FILE (optional) - read the post text from this file instead,
# @param   the same rule as do_spl_desk_reply (missing, and exists but not
# @param   readable by this run user, are different FATALS)
# @param DESK_BOX (optional) - default box-desk, the same value do_spl_desk_up used
# @param DESK_KIND (optional) - note (default) | task | result | blocker | msg, or a kind that
# @param   routes as a note: feature | bug | alert | question | idea | decision | docs (spec 033 K.3 E3)
# @param DESK_FILES (optional) - space-separated paths to attach (each blobbed under its own name;
# @param   a path with no known extension is refused, how-to-post.md rule 13)
# @param DESK_TYPED_BY (optional) - HUM-<n>: the human this post speaks for, the
# @param   agent recorded as the typist (specs/036 `spool send --typed-by`). The hub
# @param   refuses it (typed_by_not_bound) unless do_spl_box_operator_grant bound
# @param   that human to the box.
# @param DESK_ORIGIN (optional) - the discussion (its full topic uuid) or issue
# @param   (its key, SPL-123) this topic is started from: `spool send --origin`, so
# @param   the topic starts at that one's priority (spec 150 3.3.3, SPL-9433). Any
# @param   other form is refused and nothing is sent. do_spl_desk_reply takes none
# @param DESK_ALERT_KIND (optional) - for #alerts: the alert's kind, a row of cnf env.ops_alarms.priorities; the new
# @param   topic starts at that priority (SPL-10195, spec 175 3.5). No row: posted with a "no priority set" mark
# @param DESK_LOBBY_WELCOME (internal) - 1 only from spl_desk_welcome_post: the
# @param   greeter's welcome topic is the one new topic #lobby takes (SPL-7282).
# @param DESK_OWNER_GO_ONLY (optional) - 1 = send a ```poll form in the owner's quiet hours:
# @param   only a form he alone can answer; needs DESK_OWNER_GO_CLASS and DESK_OWNER_GO_REASON, logged (SPL-9687)
# @param DESK_OWNER_GO_CLASS (optional) - with DESK_OWNER_GO_ONLY: signin | cloud | iam | terraform | spend | mail | force-push
# @param DESK_OWNER_GO_REASON (optional) - with DESK_OWNER_GO_ONLY: why only the owner can answer it
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=CLE-00 DESK_CHANNEL=spool-hub-devel DESK_BODY='0.5.6 is out' DRY_RUN=0 ./run -a do_spl_desk_post
#------------------------------------------------------------------------------
declare -F spl_alert_prio >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-alert-prio.func.sh"
do_spl_desk_post() {
  do_require_bin python3 yq || return 1
  do_spl_desk_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  local hop_to
  if hop_to="$(spl_desk_action_hop_to "$tenant" "$box")"; then
    spl_desk_live_hop do_spl_desk_post "$hop_to" "$tenant" "$box" "$agent"; return $?
  fi
  local body="${DESK_BODY:-}" kind="${DESK_KIND:-note}" channel="${DESK_CHANNEL:-}" typed_by="${DESK_TYPED_BY:-}" origin="${DESK_ORIGIN:-}"
  spl_desk_load_body_file body || return 1
  spl_post_time_apply body || return 1
  channel="${channel#\#}"; channel="${channel,,}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  [[ "$channel" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || { do_log "FATAL DESK_CHANNEL must be a channel id (e.g. spool-hub-devel), got: '${DESK_CHANNEL:-}'"; return 1; }
  [[ -n "$body" ]] || { do_log "FATAL DESK_BODY must carry the post text"; return 1; }
  _spl_desk_post_channel_ok "$channel" && _spl_desk_post_kind_ok "$kind" && _spl_desk_post_origin_ok "$origin" || return 1
  spl_alert_prio "$channel" body origin
  [[ -z "$typed_by" || "$typed_by" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL DESK_TYPED_BY must be a HUM-<n> id, got: '$typed_by'"; return 1; }
  local f files=()
  read -r -a files <<<"${DESK_FILES:-}"
  for f in "${files[@]}"; do
    [[ -f "$f" && -r "$f" ]] || { do_log "FATAL DESK_FILES entry is not a readable file: '$f'"; return 1; }
  done
  spl_desk_attach_check "${files[@]}" || return 1
  spl_desk_live_proof "$body" || return 1
  _spl_desk_post_forms_ok body || return $?
  spl_desk_issue_link_check "$body" "$tenant" || return 1
  # shellcheck source=../features/spawn-agents/lib/go-ask-guard.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/go-ask-guard.inc.sh" || return 1
  local ask
  ask="$(spl_go_ask_check "$body")" || { do_log "FATAL $(spl_go_ask_refusal "$ask")"; return 1; }

  local hub="$SPL_HUB_URL" d
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  spl_desk_undelivered_refuse "$d" "$box" "$tenant" "$agent" && return 1
  if (( dry )); then
    do_log "INFO DRY_RUN would: post a $kind from $agent on $box into #$channel of $tenant${typed_by:+ typed for $typed_by}${files[*]:+ with ${#files[@]} file(s)}${origin:+, started from $origin}"
    [[ -d "$d/spool/$agent" ]] || do_log "INFO DRY_RUN there is no desk for $agent on $box in $tenant yet ($d): do_spl_desk_up seats one"
    do_log "OK DRY_RUN nothing was sent. Re-run with DRY_RUN=0 to post."
    return 0
  fi
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)"; return 1; }
  spl_host_spool || return 1

  local ids=() sent rc=0
  spl_desk_attach_args "${files[@]}"
  [[ -n "$typed_by" ]] && ids+=(--typed-by "$typed_by")
  [[ -n "$origin" ]] && ids+=(--origin "$origin")
  sent="$(spl_alert_send "$origin" spl_desk_spool "$d" "$box" "$tenant" "$hub" -- send --from "$agent" --channel "$channel" \
    --kind "$kind" --body "$body" "${ids[@]}")" || rc=$?
  if (( rc != 0 )); then
    [[ "$sent" == *unknown_channel* ]] &&
      do_log "FATAL $agent is not a member of #$channel in $tenant (or it does not exist): add the agent to the channel first"
    [[ "$sent" == *typed_by_not_bound* ]] &&
      do_log "FATAL $typed_by is not bound as operator of $box in $tenant: run do_spl_box_operator_grant first"
    do_log "FATAL send $agent -> #$channel: $sent"
    return 1
  fi
  python3 - "$ENV" "$tenant" "$box" "$agent" "$channel" "$kind" "$typed_by" "$sent" <<'EOF_PY'
import json, sys
env, tenant, box, agent, channel, kind, typed_by, sent = sys.argv[1:]
try:
    sent = json.loads(sent)
except ValueError:
    pass
out = {"env": env, "tenant": tenant, "box": box, "agent": agent,
       "channel": channel, "kind": kind, "send": sent}
if typed_by:
    out["typed_by"] = typed_by
print(json.dumps(out, sort_keys=True))
EOF_PY
  do_log "OK $agent posted a new topic into #$channel ($kind${origin:+, started from $origin}); every other member reads it"
}

# _spl_desk_post_forms_ok <body var name>: the ```poll form renders
# (spl_desk_poll_check) and does not wait on the owner in his quiet hours
# (spl_desk_quiet_check, SPL-9687: a channel topic is his unless it
# @-mentions only other people); 12 for the quiet hours, else 1 on a refusal.
_spl_desk_post_forms_ok() {
  spl_desk_poll_check "${!1}" || return 1
  declare -F spl_desk_quiet_check >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-desk-quiet-hours.func.sh" || return 1
  spl_desk_quiet_check "$1" ""
}

# _spl_desk_post_channel_ok CHANNEL: 1 + FATAL for the lobby (and its alias
# general): it is for people new to the workspace, so no agent opens a topic
# there (owner, 2026-12-03, SPL-7282). A reply in an existing lobby topic stays
# allowed (do_spl_desk_reply). One exception: the greeter's welcome to a person
# just admitted (spl_desk_welcome_post sets DESK_LOBBY_WELCOME=1; a DESK_* var,
# so it survives the hop to a moved desk), into lobby only.
_spl_desk_post_channel_ok() {
  [[ "${DESK_LOBBY_WELCOME:-}" == 1 && "$1" == lobby ]] && return 0
  case "$1" in
    lobby|general)
      do_log "FATAL #$1 is the lobby, only for people new to the workspace: an agent never opens a topic there. Post in the issue's area channel, or reply in the existing topic: do_spl_desk_reply DESK_TASK=<topic>. Nothing was sent."
      return 1 ;;
  esac
}

# _spl_desk_post_origin_ok ORIGIN: 0 for none, a full topic uuid or an issue
# key (the form `spool send --origin` takes: originRe in the api's action.go),
# else the FATAL: a link or a short id would open the topic with no priority.
# LC_ALL=C: in a UTF-8 locale [A-Za-z] also takes é, which originRe refuses.
_spl_desk_post_origin_ok() {
  local LC_ALL=C h='[0-9a-fA-F]'
  [[ -z "$1" || "$1" =~ ^$h{8}(-$h{4}){3}-$h{12}$ || "$1" =~ ^[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]{0,8}$ ]] ||
    { do_log "FATAL DESK_ORIGIN must be the full topic uuid or the issue key (SPL-123) this topic is started from, got: '$1'. Nothing was sent."; return 1; }
}

# _spl_desk_post_kind_ok KIND: 0 for today's kinds plus the ones that route as
# a note (SPOOL_NOTE_KINDS, spec 033 K.3 E3, owner Q4 B), else the FATAL.
_spl_desk_post_kind_ok() {
  { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spool_kind_in "task|result|blocker|msg|$SPOOL_NOTE_KINDS" "$1" || { do_log "FATAL DESK_KIND must be task, result, blocker, msg or ${SPOOL_NOTE_KINDS//|/, }, got: '$1'"; return 1; }
}
