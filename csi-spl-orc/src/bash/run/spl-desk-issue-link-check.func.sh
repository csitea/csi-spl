#!/bin/bash
#------------------------------------------------------------------------------
# spl_desk_issue_link_check: a post that links an issue as /issues/<KEY> is
# refused before it is sent (SPL-9283; how-to-post.md rule 24). Owner HUM-10,
# t1 3d25fd24: "This is the format for the issues
# https://<workspace host>/issues?view=list&fold=wip,blocked,qas&issue=<KEY>"
# (msg 87fc81b0), "all of the links you have sent do not work" (df26413c).
# do_spl_desk_reply and do_spl_desk_post call it; the FATAL prints the right
# link, on the workspace's own host. Not read: code (``` fences and inline
# `code`, no link) and /issues/ deeper in a path (another tracker's page).
#------------------------------------------------------------------------------

# spl_desk_issue_link_check <body> <tenant>: 0 when no such link is in the
# body; else one FATAL per key with the link to write, and 1.
spl_desk_issue_link_check() {
  local keys key base
  keys="$(awk '/^[[:space:]]*```/ { f = !f; next } !f' <<<"$1" | sed -E 's/`[^`]*`//g' |
    grep -oiE '(https?://[^][:space:]/()<>"]+|(^|[^[:alnum:]_./-]))(/[a-z]{2})?/issues/[a-z][a-z0-9]{0,9}-[0-9]+' |
    sed -E 's#.*/##' | tr '[:lower:]' '[:upper:]' | sort -u)"
  [[ -n "$keys" ]] || return 0
  base="$(_spl_desk_reply_link_base "$2")"
  while IFS= read -r key; do
    do_log "FATAL issue link: /issues/$key is not the format; write ${base:-https://<workspace host>}/issues?view=list&fold=wip,blocked,qas&issue=$key"
  done <<<"$keys"
  do_log "FATAL nothing was sent: an issue is linked in the owner's format (how-to-post.md rule 24, SPL-9283)"
  return 1
}
