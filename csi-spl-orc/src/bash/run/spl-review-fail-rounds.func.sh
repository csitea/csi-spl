#!/bin/bash
#------------------------------------------------------------------------------
# @description The FAIL rounds of one issue (SPL-9993, spec 157 J3.1, rows C27
# @description and C28: a fresh rewrite after 2 FAIL rounds, the owner after
# @description more than 3). It reads the review verdict rows
# @description (dispatch/verdicts.log, spl-review-verdict.func.sh) and maps each
# @description row's task to an issue by the briefs (dispatch/briefs/*.md: a
# @description brief's `Task:` line and its last `Issue: <KEY>` line). One round
# @description is one review task: the CODE and the TESTS half of a round share
# @description it, so their FAILs count once, as do two shas FAILed in one
# @description round; a rewrite on a new branch is a new task of the same issue
# @description and counts on. A FAIL its own reviewer cleared with a newer PASS
# @description of the same sha is withdrawn and not counted (one line says so).
# @description Prints the number, then one line per round, oldest first:
# @description `round <n> task=<t> first=<ts> fails=<k> shas=<12-hex,...>
# @description reviewers=<id@box,...>`; then one line per FAIL whose task no
# @description brief maps to an issue (it may be this issue's). It reads only,
# @description writes and sends nothing. No verdicts file: 0 and why. rc 1 on a
# @description malformed key; rc 2 when the rows or the briefs cannot be read,
# @description or a line is no whole row (it may be a FAIL): a count is never
# @description printed short.
# @param REVIEW_ISSUE (optional) - the issue key, e.g. SPL-123; a first argument that is no --flag wins
# @param SPOOL_ROOT (optional) - holds dispatch/verdicts.log and dispatch/briefs, default /var/spool-hub
# @param REVIEW_VERDICTS_LOG (optional) - the verdict rows, default <spool root>/dispatch/verdicts.log
# @param REVIEW_BRIEFS_DIR (optional) - the briefs, default <spool root>/dispatch/briefs
# @example REVIEW_ISSUE=SPL-9993 ./run -a do_spl_review_fail_rounds
#------------------------------------------------------------------------------
do_spl_review_fail_rounds() {
  local issue="${REVIEW_ISSUE:-}" root="${SPOOL_ROOT:-/var/spool-hub}" log dir map out n skip
  [[ $# -eq 0 || "$1" == -* ]] || issue="$1"
  [[ "$issue" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { echo "FATAL REVIEW_ISSUE '$issue' is no issue key (e.g. SPL-123)" >&2; return 1; }
  log="${REVIEW_VERDICTS_LOG:-$root/dispatch/verdicts.log}"
  dir="${REVIEW_BRIEFS_DIR:-$root/dispatch/briefs}"
  if [[ ! -e "$log" && ! -L "$log" ]]; then
    printf '0\nno FAIL round of %s counted: no review verdicts at %s\n' "$issue" "$log"
    return 0
  fi
  [[ -f "$log" && -r "$log" ]] || { echo "FATAL cannot read the review verdicts $log" >&2; return 2; }
  [[ -d "$dir" && -r "$dir" && -x "$dir" ]] || { echo "FATAL cannot read the briefs dir $dir" >&2; return 2; }
  map="$(_spl_review_fail_rounds_map "$dir")" || { echo "FATAL cannot read the briefs in $dir" >&2; return 2; }
  out="$(_spl_review_fail_rounds_rows "$issue" "$log" <<<"$map")" || { echo "FATAL ${out:-cannot read the review verdicts} ($log)" >&2; return 2; }
  n="$(awk '$1 == "R"' <<<"$out" | wc -l)"
  skip="$(find "$dir" -maxdepth 1 -type f -name '*.md' ! -readable 2>/dev/null | wc -l)"
  echo "$n"
  awk '$1 == "R"' <<<"$out" | sort -k2,2 -k3,3 | awk '{ printf "round %d task=%s first=%s fails=%s shas=%s reviewers=%s\n", NR, $3, $2, $4, $5, $6 }'
  awk '$1 == "W" { sub(/^W /, ""); print }' <<<"$out"
  [[ "$skip" -eq 0 ]] || echo "skipped $skip unreadable brief(s) in $dir: a FAIL of their task is not mapped to its issue"
  if [[ "$n" -eq 0 ]] && ! grep -q '^W ' <<<"$out"; then
    echo "no FAIL round of $issue: no FAIL row of a task its briefs name"
  fi
  return 0
}

# _spl_review_fail_rounds_map <briefs dir> - prints `<task> <issue>` per brief
# that has both lines; an unreadable brief is skipped (the caller counts
# them); 1 when find or awk fails.
_spl_review_fail_rounds_map() {
  find "$1" -maxdepth 1 -type f -name '*.md' -readable -exec awk '
    function flush() { if (t != "" && i != "") print t, i; t = ""; i = "" }
    FNR == 1 { flush() }
    t == "" && /^Task:[ \t]*[^ \t]/ { t = $2 }
    match($0, /^Issue:[ \t]*[A-Z][A-Z0-9]*-[0-9]+/) && substr($0, RLENGTH + 1) !~ /^[0-9]/ { i = substr($0, RSTART, RLENGTH); sub(/^Issue:[ \t]*/, "", i) }
    END { flush() }' {} +
}

# _spl_review_fail_rounds_rows <issue> <verdicts.log>, the task map on stdin -
# prints `R <first ts> <task> <fails> <shas> <reviewers>` per counted round
# and `W <text>` per withdrawn or unmapped FAIL; rc 2 and the reason on a line
# that is no whole VERDICT row (unless a whole row of its review msg is there).
_spl_review_fail_rounds_rows() {
  awk -v want="$1" '
    FNR == NR { if (NF == 2) iss[$1] = iss[$1] " " $2; next }
    NF == 0 { next }
    $1 != "VERDICT" || NF != 8 || length($2) != 20 || $2 !~ /^[0-9-]+T[0-9:]+Z$/ || $6 !~ /^(PASS|FAIL)$/ ||
      length($7) != 40 || $7 ~ /[^0-9a-f]/ || $8 !~ /^(pass|header|read|open-w)$/ || ($6 == "PASS") != ($8 == "pass") { cut[FNR] = $3; next }
    { whole[$3] = 1; k = $5 SUBSEP $7 }
    $6 == "PASS" { if ($2 > pass[k]) pass[k] = $2; next }
    !($3 in seen) { seen[$3] = 1; nf++; fts[nf] = $2; fmsg[nf] = $3; ftask[nf] = $4; frev[nf] = $5; fsha[nf] = $7 }
    END {
      for (c in cut) if (cut[c] == "" || !(cut[c] in whole)) { print "cannot read line " c " of the review verdicts, no whole VERDICT row"; exit 2 }
      for (j = 1; j <= nf; j++) {
        t = ftask[j]; s12 = substr(fsha[j], 1, 12)
        if (!(t in iss)) { print "W FAIL msg " fmsg[j] " of " frev[j] " on " s12 ": task " t " is in no brief, its issue unknown"; continue }
        if ((iss[t] " ") !~ (" " want " ")) continue
        if (pass[frev[j] SUBSEP fsha[j]] > fts[j]) { print "W withdrawn: FAIL msg " fmsg[j] " of " frev[j] " on " s12 ", a newer PASS of the sha by the same reviewer"; continue }
        if (!(t in first) || fts[j] < first[t]) first[t] = fts[j]
        cnt[t]++
        if (index("," shas[t] ",", "," s12 ",") == 0) shas[t] = shas[t] (shas[t] == "" ? "" : ",") s12
        if (index("," revs[t] ",", "," frev[j] ",") == 0) revs[t] = revs[t] (revs[t] == "" ? "" : ",") frev[j]
      }
      for (t in cnt) print "R", first[t], t, cnt[t], shas[t], revs[t]
    }' - "$2" 2>/dev/null
}
