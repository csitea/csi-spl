#!/bin/bash
#------------------------------------------------------------------------------
# Shared SQL predicate for hub-written unsigned box-wui topic notices:
# - spec 179 6.2 pause/resume notices (hub/topic_pause.go pauseNoticeText)
# - spec 186 7.1.9 free-up/close-lanes/close/discard notices
#   (hub/topic_free.go freeNoticeText, SPL-7656)
# Each is the acting person's unsigned box-wui note to ALL-0 with no box
# fan-out. Sourced on demand by the unanswered sweep, the dispatch inbound
# guard and the box-wui pin check (SPL-7092) so the wording lives once.
# No action lives here.
#------------------------------------------------------------------------------

# spl_pause_notice_sql <alias>: SQL predicate true for a hub pause/resume or
# free-up/close/discard notice.
spl_pause_notice_sql() {
  local a="$1"
  local free_tail=' (____-__-__ __:__ UTC). Running agents save their work and stop; one still running after 15 minutes is closed. Nothing restarts them.'
  printf "(%s.env_sig = '' AND %s.kind = 'note' AND %s.from_box = 'box-wui' AND %s.to_id = 'ALL-0' AND (" \
    "$a" "$a" "$a" "$a"
  printf "%s.body LIKE 'Agents paused on this discussion by @%% (%% UTC)%%'" "$a"
  printf " OR %s.body LIKE 'Agents resumed on this discussion by @%% (%% UTC).'" "$a"
  printf " OR %s.body LIKE 'Resources of this discussion freed by @' || %s.from_id || '%s'" "$a" "$a" "$free_tail"
  printf " OR %s.body LIKE 'Lanes of this discussion closed by @' || %s.from_id || '%s'" "$a" "$a" "$free_tail"
  printf " OR %s.body LIKE 'Discussion closed (archived) by @' || %s.from_id || '%s'" "$a" "$a" "$free_tail"
  printf " OR %s.body LIKE 'Discussion discarded (its open and queued spawn requests declined, archived) by @' || %s.from_id || '%s'" "$a" "$a" "$free_tail"
  printf "))"
}
