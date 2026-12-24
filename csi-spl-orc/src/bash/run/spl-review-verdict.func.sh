#!/bin/bash
#------------------------------------------------------------------------------
# The review verdict rows (SPL-9450): ONE place that says what the newest
# review of a sha is. do_spl_review_go writes a row for every R7 line it reads
# (spl_review_verdict_write), the land queue and the land train read the
# newest one (spl_review_verdict_newest). Before, the queue guessed a FAIL
# from the text of review-go's refusal lines and knew one of their two FAIL
# forms (review round 2, W1). A row, in dispatch/verdicts.log (beside
# automation.log, which keeps the PASS, WAIT and LANDER rows):
#   VERDICT <ts> <review msg> <task> <reviewer>@<box> <PASS|FAIL> <sha> <form>
# <form>: pass; header (the R7 line's verdict is no PASS); read (a PASS header
# whose read: says FAIL); open-w (a PASS that names an open blocking finding).
# A FAIL of any form is a FAIL: the queue refuses a sha whose newest row is one.
# The log is append-only: the last row of a sha is its newest verdict.
#------------------------------------------------------------------------------

# spl_review_verdict_file <automation.log> - its verdicts.log.
spl_review_verdict_file() { echo "${1%/*}/verdicts.log"; }

# spl_review_verdict_write <automation.log> <msg> <task> <reviewer@box> <PASS|FAIL> <sha>
# <form> - appends the row once per review msg (a waiting hold is read again
# on each tick: its row stays the one of its first read). 1 on a malformed
# argument or a failed write, never fatal to the caller.
spl_review_verdict_write() {
  local log mid="$2" task="$3" rev="$4" v="$5" sha="$6" form="$7"
  log="$(spl_review_verdict_file "$1")"
  [[ "$v" =~ ^(PASS|FAIL)$ && "$sha" =~ ^[0-9a-f]{40}$ && "$form" =~ ^(pass|header|read|open-w)$ ]] || return 1
  [[ "$mid" =~ ^[A-Za-z0-9._:-]+$ && "$rev" =~ ^[A-Za-z0-9._@-]+$ ]] || return 1
  [[ "$task" =~ ^[A-Za-z0-9._:-]+$ ]] || task=-
  awk -v m="$mid" '$1 == "VERDICT" && $3 == m { f = 1 } END { exit !f }' "$log" 2>/dev/null && return 0
  printf 'VERDICT %s %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$task" "$rev" "$v" "$sha" "$form" >>"$log"
}

# spl_review_verdict_newest <automation.log> <sha> - prints `<PASS|FAIL> <review msg>
# <reviewer> <form>` of the newest VERDICT row for the sha; nothing (0) when
# the log holds none (a docs-only GO, or a review read before these rows).
spl_review_verdict_newest() {
  awk -v s="$2" '$1 == "VERDICT" && NF == 8 && $7 == s { r = $6 " " $3 " " $5 " " $8 } END { if (r != "") print r }' "$(spl_review_verdict_file "$1")" 2>/dev/null
}
