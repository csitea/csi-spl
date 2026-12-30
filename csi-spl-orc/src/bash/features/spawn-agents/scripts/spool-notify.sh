#!/usr/bin/env bash
# spool-notify.sh — make a message that is ALREADY in an agent's inbox visible
# in that agent's terminal pane.
#
# specs/028-spool-terminal-delivery FR-001/FR-002. This is the command the
# spool binary runs (`SPOOL_NOTIFY_CMD`) straight after it writes a v:1 object
# into `$SPOOL_ROOT/<to>/inbox/`, whichever hop wrote it:
#
#   - `spool send` / the `spool_send` MCP tool, same box (002)
#   - `spool hub-run` draining the hub queue: another box (003), or a
#     signed-in human's `box-wui` task from the WUI (014)
#
# It sends nothing and writes nothing. The file is still the record (002); this
# is the second leg, and every failure mode below leaves the message delivered.
#
# Usage:
#   spool-notify.sh --to <ID> [--from <ID>] [--kind <SPOOL_KINDS>]
#                   [--task <uuid>] [--msg-id <uuid>]
#                   (--body <text> | --body-file <path> | --body-stdin)
#
# The rendered line and its bounds: specs/028-.../contracts/poke-line.md.
#
# Exit codes:
#   0   the line was typed into the recipient's pane
#   5   no live window carries <ID> — it reads its inbox on its own
#   6   REFUSED: the pane holds unsent typed text; nothing was typed over it
#   7   the pane runs only bare shells, or sits at a bare shell prompt (the
#       agent has exited)
#   2   usage error
set -uo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
# shellcheck source=../lib/spool-notify.inc.sh
. "$_here/../lib/spool-notify.inc.sh"
# shellcheck source=../lib/spool-poke-queue.inc.sh
. "$_here/../lib/spool-poke-queue.inc.sh"
# shellcheck source=../lib/spool-notify-take.inc.sh
. "$_here/../lib/spool-notify-take.inc.sh"
# shellcheck source=../lib/nolease-seat.inc.sh
. "$_here/../lib/nolease-seat.inc.sh"
# The notifier never launches a CLI, and it is the one caller on a latency
# budget: skip resolving the CLI paths (CLE-3435).
SPOOL_ENV_NO_BINS=1 spool_env_resolve

usage() {
  sed -n '/^# Usage:/,/^# The rendered/p' "${BASH_SOURCE[0]}" | sed "s/^# \{0,1\}//; s/<SPOOL_KINDS>/${SPOOL_KINDS}/" >&2
  exit 2
}

TO=""; FROM=""; KIND=""; TASK=""; MSGID=""; BODY=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --to)        [ "$#" -ge 2 ] || usage; TO="$2"; shift 2 ;;
    --from)      [ "$#" -ge 2 ] || usage; FROM="$2"; shift 2 ;;
    --kind)      [ "$#" -ge 2 ] || usage; KIND="$2"; shift 2 ;;
    --task)      [ "$#" -ge 2 ] || usage; TASK="$2"; shift 2 ;;
    --msg-id)    [ "$#" -ge 2 ] || usage; MSGID="$2"; shift 2 ;;
    --body)      [ "$#" -ge 2 ] || usage; BODY="$2"; shift 2 ;;
    --body-file) [ "$#" -ge 2 ] || usage
                 [ -r "$2" ] || { echo "ERROR: cannot read --body-file $2" >&2; exit 2; }
                 BODY="$(cat "$2")"; shift 2 ;;
    --body-stdin) BODY="$(cat)"; shift ;;
    -h|--help)   usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
done

[ -n "$TO" ] || { echo "ERROR: --to is required" >&2; usage; }
spool_valid_id "$TO" || exit 2

# 1. OFFER it to the prompt first, when poking is on. The body already arrived
#    on the box websocket; the prompt is what the agent reads. The notice file
#    is written after, so it is not on the way to the pane.
#
#    SPOOL_POKE=0 leaves the prompt alone entirely - no poke, and no queue
#    either, so nothing can be re-offered later. That is a real trade, not a
#    tidy-up: the poke line is how an AGENT learns it has mail, its prompt
#    being its only input, so with this off the notice reaches the pane and
#    nobody acts on it until a person reads it. Set it where a person watches
#    the pane and the prompt is theirs - the orchestrator's own seat, where a
#    queue that had waited out a long busy prompt delivered a batch of
#    already-answered notices in one burst (measured 2026-09-21).
#
#    A PROBE line (body starts with [spool-probe], specs/017 FR-SEC-030) is
#    never offered: automated test traffic is shown, and no agent acts on it.
#    Anything else is offered with its provenance in front (FR-SEC-031).
#
#    The orchestrator seat is offered a human's channel post only when the
#    post names it (SPEC-spool-fleet-roles 2.1): the rest stay in its inbox.
#    A topic seat is not offered a channel post of another topic that has a
#    live seat of its own here, unless the post names it (SPL-5261).
#
#    The fallback responder's "unanswered post in ..." line is offered only to
#    the post's own topic seat or the dispatch lease holder; anyone else is
#    shown it, and the holder gets it in its spool inbox (SPL-7141).
#
#    The holder gets ONE held note per post (SPL-7185): every seat it fell
#    back to sends one, from any box, so the holder's notifier drops a note
#    whose post it has seen (held or typed to it) or whose topic was acked
#    no-reply after the post. The drop is logged and archived.
#
#    A post from a hub that has no dispatch lease here is answered by one seat,
#    told so in front of the post; the others are typed it as before (SPL-5029).
rc=0
probe=0
quiet=0
seatq=0
fbq=0
_why=""
_h=""
spool_notify_is_probe "$BODY" && probe=1
if [ "$probe" = 0 ] && spool_notify_held_drop _why "$FROM" "$BODY"; then
  spool_notify_held_dropped "$TO" "$MSGID" "$_why" "$BODY"
  echo "poke: fallback note dropped (${_why}) - ${TO} already has this post, or its topic was acked; logged and archived"
  exit 0
fi
[ "$probe" = 1 ] || ! spool_notify_fallback_held "$TO" "$TASK" "$BODY" || fbq=1
if [ "$probe" = 0 ] && [ "$fbq" = 0 ] && spool_notify_is_fallback "$BODY"; then
  spool_notify_holder_var _h
  ! spool_notify_holder_is "$TO" "$_h" || spool_notify_fallback_seen "$MSGID" || :
fi
_told=""
[ "$probe" = 1 ] || [ "$fbq" = 1 ] || spool_nolease_told _told "$TO" "$FROM" "$TASK" "$MSGID" "$BODY" || :
[ -n "$_told" ] || ! spool_notify_orch_quiet "$TO" "$FROM" "$MSGID" "$BODY" || quiet=1
[ -n "$_told" ] || [ "$quiet" = 1 ] || ! spool_notify_seat_quiet "$TO" "$TASK" "$MSGID" "$BODY" || seatq=1
if [ "$probe" = 0 ] && [ "$fbq" = 0 ] && [ "$quiet" = 0 ] && [ "$seatq" = 0 ] && [ "${SPOOL_POKE:-1}" != 0 ] && ! spool_poke_muted "$TO"; then
  spool_notify_frame _frame "$TO" "$FROM" "$TASK" "$MSGID"
  _frame="${_told}${_frame}"
  spool_notify_render _line "$TO" "$KIND" "$FROM" "$TASK" "$MSGID" "${_frame}${BODY}"
  SPOOL_POKE_VIA=sidecar SPOOL_POKE_MSG_ID="$MSGID" spool_notify_poke "$TO" "$_line" "${_frame}${BODY}" "$FROM"
  rc=$?
fi

# 2. SHOW it. The status line and the notice column still get the message,
#    including when the prompt was left alone. It injects nothing.
spool_poke_show "$TO" "$KIND" "$FROM" "$TASK" "$MSGID" "$BODY"
#    And remember which human DM this was, for the terminal mirror (036).
spool_notify_mark_peer "$TO" "$FROM" "$TASK" "$MSGID"
#    A new human post to this box's dispatch lease holder: the take line is
#    posted by code, in the background (grade fix A, SPL-3517).
spool_notify_take_auto "$TO" "$FROM" "$KIND" "$TASK" "$MSGID" "$BODY"

if [ "$probe" = 1 ]; then
  echo "poke: probe line (${SPOOL_PROBE_MARK}) - ${TO} was SHOWN it; its prompt was not touched"
  exit 0
fi
if [ "$fbq" = 1 ]; then
  spool_notify_fallback_forward "$TO" "$TASK" "$MSGID" "$BODY"
  echo "poke: fallback held - ${TO} is no seat of ${TASK} and not the dispatch holder; it waits in ${SPOOL_ROOT}/${TO}/inbox/ and goes to the holder's inbox"
  exit 0
fi
if [ "$quiet" = 1 ]; then
  echo "poke: orch filter - ${TO} is the orchestrator seat and the channel post does not name it; it waits in ${SPOOL_ROOT}/${TO}/inbox/"
  exit 0
fi
if [ "$seatq" = 1 ]; then
  echo "poke: topic-seat filter - ${TO} is the seat of another topic; ${TASK} has its own live seat and the post does not name ${TO}; it waits in ${SPOOL_ROOT}/${TO}/inbox/"
  exit 0
fi
if [ "${SPOOL_POKE:-1}" = 0 ]; then
  echo "poke: off (SPOOL_POKE=0) - ${TO} was SHOWN the message; its prompt was not touched"
  exit 0
fi
#    The per-AGENT form of the same decision. SPOOL_POKE is the sidecar's
#    environment and one sidecar serves the whole box, so muting one seat used
#    to mean muting every seat - which is how an orchestrator pane that wanted
#    a quiet prompt silenced three working agents (2026-09-22).
if spool_poke_muted "$TO"; then
  echo "poke: off (${SPOOL_ROOT}/${TO}/.no-poke) - ${TO} was SHOWN the message; its prompt was not touched"
  exit 0
fi
# 3. A REFUSED line is queued, not dropped. The rule that a half-written line
#    is never typed over is right; one-shot delivery on top of it is what made
#    a refusal indistinguishable from a swallowed message for an agent whose
#    only input is its prompt. The daemon re-offers it until the prompt frees.
if [ "$rc" = 6 ]; then
  if entry="$(spool_poke_queue_add "$TO" "${SPOOL_POKE_LINE:-$_line}")" && spool_poke_retry_ensure "$TO"; then
    echo "poke: queued for ${TO} (${entry##*/}); a retry daemon offers it again when the prompt is clear"
  else
    echo "poke: could NOT queue the refused line for ${TO}; it waits in ${SPOOL_ROOT}/${TO}/inbox/"
  fi
fi
exit "$rc"
