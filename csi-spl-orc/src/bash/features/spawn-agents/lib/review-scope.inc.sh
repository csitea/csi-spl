#!/usr/bin/env bash
# review-scope.inc.sh - the review scope rule, in the prompt of every review
# seat (SPL-8346; owner HUM-10, t1 feb11733, msg 534dfb1e: "reviewers must
# review the changes within the scope of the issues", msg 9678eb75: "this must
# be emphasized into their prompts"). The rule's words have one home,
# assets/seed-review-scope.txt; the criterion is rounds-rulebook.md 2.7.7 C0.
# Readers: spawn-core.inc.sh (every vendor's lane seed, a rotation's and a
# restart's too), spawn-chain-core.inc.sh (chain and task prompts) and
# scripts/local-replay.py (its r7-request.md reads the same file).
# Guard: tests/test-seed-review-scope.sh.

_RS_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"

# spool_review_scope_rule: prints the rule, with no trailing newline. A
# missing file is a WARN on stderr and rc 1: a spawn never stops on it.
spool_review_scope_rule() {
  local r=""
  r="$(cat "${_RS_LIB_DIR}/../assets/seed-review-scope.txt" 2>/dev/null)" || true
  [ -n "$r" ] || { echo "WARN review-scope: no assets/seed-review-scope.txt: the review seed lacks its scope rule" >&2; return 1; }
  printf '%s' "$r"
}

# The first heading of a review seat's brief, lower case: the title itself
# opens as a review of something, "R7 REVIEW r2 (claude seat, ...) of SPL-n",
# "DELTA R7 REVIEW of ...", "R7 reviewer of row ...". A word further on never
# counts: "SPL-n follow-ups - the R7 notes N1..N4" and "run ONE review line
# check" are coding or check lanes.
_RS_HEAD_RX='^# ((lane|seat|row) brief: *)?((the|cross-vendor|delta|post-land|re-?|r7)[ -]*)*review(er)?( [rv][0-9]+)? *(\(|of )'
# A panel seat reviews a plan, not a lane's change: it has no author's issue.
_RS_PANEL_RX='panel[- ]seat|panelist|^# ((lane|seat|row) brief: *)?[^(]*review(er)?( [rv][0-9]+)? *\([^)]*panel'

# spool_review_brief BRIEF... -> 0 when one of the files is a review seat's
# brief, by any of:
#   - the file name, the placement slug, ends in -reviewer or -r7
#   - its first "# " heading opens as a review (_RS_HEAD_RX) AND it has an
#     Author: line (the lane under review)
#   - its first Kind: line is review, reviews or code_review
# The last two never for a panel seat: a slug with -panel, or a heading that
# says so. The slug is lost where a brief travels as <uuid>.md or
# lifetime/brief.md, so the brief's own text decides there; its kind alone
# misses most seats (R7 seats carry Kind: specs_and_docs or complex_coding).
spool_review_brief() {
  local f b h
  for f in "$@"; do
    [ -n "$f" ] || continue
    b="${f##*/}"
    [[ "$b" =~ -(reviewer|r7)(\.md)?$ ]] && return 0
    [ -r "$f" ] || continue
    h="$(grep -m1 '^# ' "$f" | tr '[:upper:]' '[:lower:]')" || h=""
    [[ "$b" =~ -panel(-|\.|$) ]] && continue
    if [[ "$h" =~ $_RS_HEAD_RX ]] && grep -qiE '^[-*_ >]*Author[*_ ]*:' "$f"; then
      # "R7 REVIEW (agy seat) of SPL-n: a panel seat ..." is still a review
      [[ "${h%% of *}" =~ $_RS_PANEL_RX ]] || return 0
    fi
    [[ "$h" =~ $_RS_PANEL_RX ]] && continue
    grep -m1 -iE '^[-*_ >]*Kind[*_ ]*:' "$f" | grep -qiE ':[*_` ]*(code_review|reviews?)([^A-Za-z0-9_]|$)' && return 0
  done
  return 1
}

# spool_review_scope_seed BRIEF... -> the rule and one space for a review
# seat's brief, nothing for any other: a seed builder puts it right after the
# truth rule.
spool_review_scope_seed() {
  local r
  spool_review_brief "$@" || return 0
  r="$(spool_review_scope_rule)" || return 0
  printf '%s ' "$r"
}
