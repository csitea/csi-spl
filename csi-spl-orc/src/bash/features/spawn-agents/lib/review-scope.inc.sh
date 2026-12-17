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

# spool_review_brief BRIEF... -> 0 when one of the files is a review seat's
# brief, by any of:
#   - the file name, the placement slug, ends in -reviewer or -r7
#   - its first Kind: line is review, reviews or code_review
#   - its first "# " heading says R7, review or reviewer AND it has an Author:
#     line (the lane under review). The heading alone also matches a coding
#     lane about reviews, and the kind alone misses most seats: of 262 briefs
#     in one box's remote store (2026-12-17) the R7 seats carry Kind:
#     specs_and_docs or complex_coding, and each has an Author: line.
# The slug is lost where a brief travels as <uuid>.md or lifetime/brief.md, so
# the brief's own text decides there. A panel seat reviews a plan, not a
# lane's change: none.
spool_review_brief() {
  local f
  for f in "$@"; do
    [ -n "$f" ] || continue
    [[ "${f##*/}" =~ -(reviewer|r7)(\.md)?$ ]] && return 0
    [ -r "$f" ] || continue
    grep -m1 -iE '^[-*_ >]*Kind[*_ ]*:' "$f" | grep -qiE ':[*_` ]*(code_review|reviews?)([^A-Za-z0-9_]|$)' && return 0
    grep -qiE '^[-*_ >]*Author[*_ ]*:' "$f" || continue
    grep -m1 '^# ' "$f" | grep -qiE '\b(R7|re-?review(er)?|review(er)?)\b' && return 0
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
