#!/bin/bash
#------------------------------------------------------------------------------
# The review verdict rows (SPL-9450): ONE place that says whether a sha stands
# FAILed. do_spl_review_go writes the rows (spl_review_verdict_write), the land
# queue and the land train read them (spl_review_verdict_newest). Before, the
# queue guessed a FAIL from the text of review-go's refusal lines and knew one
# of their two FAIL forms (review round 2, W1). A row, in dispatch/verdicts.log
# (beside automation.log, which keeps the PASS, WAIT and LANDER rows):
#   VERDICT <ts> <review msg> <task> <reviewer>@<box> <PASS|FAIL> <sha> <form>
# <ts>: when the reviewer sent the message, not when it was read: a PASS that
# waited for a check is written late and must not pass for newer than a FAIL
# the same reviewer sent after it.
# <form>: pass; header (the R7 line's verdict is no PASS); read (a PASS header
# whose read: says FAIL); open-w (a PASS that names an open blocking finding).
# A FAIL is written as soon as it is read; a PASS only once review-go verified
# it (placement, vendor, owner go, line check, C4, branch): a PASS review-go
# refuses has no row.
# Each reviewer's newest row counts: a sha is FAILed while ANY reviewer's
# newest row is a FAIL, so of two seats one FAIL refuses in either order, and
# only the reviewer that sent a FAIL clears it, with a newer PASS.
#------------------------------------------------------------------------------

# spl_review_verdict_file <automation.log> - its verdicts.log.
spl_review_verdict_file() { echo "${1%/*}/verdicts.log"; }

# spl_review_verdict_write <automation.log> <msg> <task> <reviewer@box> <PASS|FAIL> <sha>
# <form> <sent ts> - appends the row once per review msg (a waiting hold is
# read again on each tick). A message with no readable ts (`-`): a FAIL counts
# from now, a PASS gets no row (it cannot be shown to be newer than a FAIL). A
# last line cut short is closed first, so it never swallows this row. 1 on a
# malformed argument or a failed write.
spl_review_verdict_write() {
  local log mid="$2" task="$3" rev="$4" v="$5" sha="$6" form="$7" ts="${8:--}" nl=""
  log="$(spl_review_verdict_file "$1")"
  [[ "$v" =~ ^(PASS|FAIL)$ && "$sha" =~ ^[0-9a-f]{40}$ && "$form" =~ ^(pass|header|read|open-w)$ ]] || return 1
  [[ "$mid" =~ ^[A-Za-z0-9._:-]+$ && "$rev" =~ ^[A-Za-z0-9._@-]+$ ]] || return 1
  [[ "$task" =~ ^[A-Za-z0-9._:-]+$ ]] || task=-
  if [[ ! "$ts" =~ ^[0-9]{4}(-[0-9]{2}){2}T[0-9]{2}(:[0-9]{2}){2}Z$ ]]; then
    [[ "$v" == FAIL ]] || return 1
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  awk -v m="$mid" '$1 == "VERDICT" && NF == 8 && $3 == m { f = 1 } END { exit !f }' "$log" 2>/dev/null && return 0
  [[ -s "$log" && -n "$(tail -c 1 "$log" 2>/dev/null)" ]] && nl=$'\n'
  { printf '%sVERDICT %s %s %s %s %s %s %s\n' "$nl" "$ts" "$mid" "$task" "$rev" "$v" "$sha" "$form" >>"$log"; } 2>/dev/null
}

# spl_review_verdict_newest <automation.log> <sha> [<reviewer>@<box>] - prints
# `<PASS|FAIL> <review msg> <reviewer> <form>`: the newest FAIL that stands
# (its reviewer's own newest row for the sha), else the newest PASS; with a
# reviewer, of that reviewer's rows alone. Two rows of one second: the FAIL.
# Nothing (0) when no row names the sha or there is no log: no FAIL was read
# on this machine since these rows exist (review-go makes the log with its
# first row), and the PASS row in automation.log is still required.
# 2, printing `cannot read ...`, when the log is there and is no readable file
# or holds a line that is no whole row: that line may be a FAIL of any sha. A
# cut row stops counting once a whole row of the same review msg is there
# (review-go reads the message again when its write failed).
spl_review_verdict_newest() {
  local log out
  log="$(spl_review_verdict_file "$1")"
  [[ -e "$log" || -L "$log" ]] || return 0
  [[ -f "$log" && -r "$log" ]] || { echo "cannot read the review verdicts in $log"; return 2; }
  out="$(awk -v s="$2" -v who="${3:-}" '
    NF == 0 { next }
    $1 != "VERDICT" || NF != 8 || length($2) != 20 || $2 !~ /^[0-9-]+T[0-9:]+Z$/ || $6 !~ /^(PASS|FAIL)$/ ||
      length($7) != 40 || $7 ~ /[^0-9a-f]/ || $8 !~ /^(pass|header|read|open-w)$/ || ($6 == "PASS") != ($8 == "pass") { cut[NR] = $3; next }
    { whole[$3] = 1 }
    $7 != s || (who != "" && $5 != who) { next }
    !($5 in ts) || $2 > ts[$5] || ($2 == ts[$5] && !(v[$5] == "FAIL" && $6 == "PASS")) { ts[$5] = $2; v[$5] = $6; row[$5] = $6 " " $3 " " $5 " " $8 }
    END {
      for (n in cut) if (cut[n] == "" || !(cut[n] in whole)) { print "cannot read line " n " of the review verdicts, no whole VERDICT row"; exit 2 }
      for (r in v) if (b == "" || (v[r] == v[b] ? ts[r] > ts[b] : v[r] == "FAIL")) b = r
      if (b != "") print row[b]
    }' "$log" 2>/dev/null)" || { echo "${out:-cannot read the review verdicts} ($log)"; return 2; }
  [[ -z "$out" ]] || echo "$out"
}
