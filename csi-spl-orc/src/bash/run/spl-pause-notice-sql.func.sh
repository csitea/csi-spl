#!/bin/bash
#------------------------------------------------------------------------------
# Shared SQL predicate for spec 179 6.2 pause/resume notices
# (hub/topic_pause.go pauseNoticeText): the acting person's unsigned box-wui
# note to ALL-0. Sourced on demand by the unanswered sweep, the dispatch
# inbound guard and the box-wui pin check (SPL-7092) so the wording lives once.
# No action lives here.
#------------------------------------------------------------------------------

# spl_pause_notice_sql <alias>: SQL predicate true for a hub pause/resume notice.
spl_pause_notice_sql() {
  printf "(%s.env_sig = '' AND %s.kind = 'note' AND %s.from_box = 'box-wui' AND %s.to_id = 'ALL-0' AND (%s.body LIKE 'Agents paused on this discussion by @%% (%% UTC)%%' OR %s.body LIKE 'Agents resumed on this discussion by @%% (%% UTC).'))" \
    "$1" "$1" "$1" "$1" "$1" "$1"
}
