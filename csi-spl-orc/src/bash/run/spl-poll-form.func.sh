#!/bin/bash
#------------------------------------------------------------------------------
# @description Build a checkbox poll form from a list of rows, one checkbox and
# @description one clickable link per line (SPL-9224; owner HUM-10, csitea
# @description 4d6d2bf6: "CHECK BOX AND A CLICKABLE LINK"). POLL_ROWS_FILE holds
# @description one row per line, tab-separated: key, title, url (blank lines and
# @description `#` lines are skipped). Prints the finished ```poll block on
# @description stdout, `[KEY] [title](url)` per row, under POLL_QUESTION. It
# @description posts nothing: put the block in a do_spl_desk_reply body.
# @description The form is read back through the WUI's own parsers (poll.mjs,
# @description poll-links.mjs), so what it prints is what the reader gets.
# @description Refused (FATAL per row, nothing on stdout): a missing key, title
# @description or url, a url that is not http(s), a doubled key, a key that is
# @description not 1 to 8 letters or digits, a form past the message limit.
# @description A `[` or `]` in a title shows as `(` `)`; a `(` `)` in a url is
# @description escaped as %28 %29, so the link stays whole.
# @param POLL_ROWS_FILE (required) - the rows file: key<TAB>title<TAB>url per line
# @param POLL_QUESTION (required) - the form's one question line
# @param POLL_FORM_MAX_BYTES (optional) - the form's byte cap, default 65536 (the hub's message body limit, msg.MaxBodyBytes)
# @param POLL_FORM_WUI_UTILS (optional) - the dir of poll.mjs and poll-links.mjs, default <checkout>/csi-spl-wui/src/utils
# @example POLL_ROWS_FILE=gigs.tsv POLL_QUESTION='Which gigs do I apply for?' ./run -a do_spl_poll_form
#------------------------------------------------------------------------------
do_spl_poll_form() {
  do_require_bin node || return 1
  local rows="${POLL_ROWS_FILE:-}" q="${POLL_QUESTION:-}" max="${POLL_FORM_MAX_BYTES:-65536}"
  local utils="${POLL_FORM_WUI_UTILS:-$PROJ_PATH/../csi-spl-wui/src/utils}" out rc=0 line
  [[ -r "$rows" ]] || { do_log "FATAL POLL_ROWS_FILE '$rows' is not a readable file"; return 1; }
  [[ "$max" =~ ^[0-9]+$ ]] || { do_log "FATAL POLL_FORM_MAX_BYTES '$max' is not a number"; return 1; }
  [[ -r "$utils/poll.mjs" && -r "$utils/poll-links.mjs" ]] ||
    { do_log "FATAL no poll.mjs and poll-links.mjs in '$utils' (POLL_FORM_WUI_UTILS)"; return 1; }
  out="$(node "$PROJ_PATH/src/bash/scripts/spl-poll-form.mjs" "$(realpath "$utils")" "$rows" "$q" "$max" 2>&1)" || rc=$?
  if (( rc == 0 )); then printf '%s\n' "$out"; return 0; fi
  while IFS= read -r line; do
    [[ -n "$line" ]] && do_log "FATAL poll form: $line"
  done <<<"$out"
  do_log "FATAL no form printed (node exit $rc): one row per line, key<TAB>title<TAB>url, a key 1 to 8 letters or digits once, an http(s) url (how-to-post.md section 7)"
  return 1
}
