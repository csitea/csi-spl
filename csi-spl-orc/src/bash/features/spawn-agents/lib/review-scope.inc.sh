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
# One seat of a two-seat review (SPL-8408, a `Review-Half:` line) also gets
# the split rule, assets/seed-review-split.txt, right after it.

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
_RS_HEAD_RX='^# ((lane|seat|row) brief: *)?((the|cross-vendor|delta|post-land|re-?|r7)[ -]*)*review(er)?( [rv][0-9]+| delta)* *(\([^)]*|of |:)'
# A panel seat reviews a plan, not a lane's change: it has no author's issue.
_RS_PANEL_RX='panel[- ](seat|reviewer)|panelist'
# A heading that labels its own seat, in any of its "(...)": "(PANEL seat,
# rulebook 3.2)", "(agy, panel)". Not "(People panel ...)", a subject.
_RS_PANEL_LABEL_RX='\(([^()]*, *)?(the )?panel([- ](seat|reviewer))? *[,):;]'

# spool_review_brief BRIEF... -> 0 when one of the files is a review seat's
# brief. In this order, per file:
#   1. a slug (file name) with -panel-seat or ending in -panel, or a heading
#      that labels its seat a panel one (_RS_PANEL_LABEL_RX): a panel seat, no
#   2. its first "# " heading opens as a review (_RS_HEAD_RX), its "(...)"
#      names no panel, AND it has an Author: line (the lane under review): yes,
#      also when the change under review is about a panel
#   3. a slug with -panel, or a heading that says panel seat, panel reviewer,
#      panelist or "review (... panel ...)": a panel seat, no
#   4. a slug ending in -reviewer (-reviewer-r2 too) or -r7, or a first Kind:
#      line of review, reviews or code_review: yes
# The slug is lost where a brief travels as <uuid>.md or lifetime/brief.md, so
# the brief's own text decides there; its kind alone misses most seats (R7
# seats carry Kind: specs_and_docs or complex_coding).
spool_review_brief() {
  local f b h q
  for f in "$@"; do
    [ -n "$f" ] || continue
    b="${f##*/}" h="" q=""
    [[ "$b" =~ -panel(-seat.*|\.md)?$ ]] && continue
    [ ! -r "$f" ] || h="$(grep -m1 '^# ' "$f" | tr '[:upper:]' '[:lower:]')" || h=""
    [[ "$h" =~ $_RS_PANEL_LABEL_RX ]] && continue
    if [[ "$h" =~ $_RS_HEAD_RX ]]; then
      q="${BASH_REMATCH[0]}"  # the title up to its ")", "of" or ":"
      [[ "$q" != *panel* ]] && grep -qiE '^[-*_ >]*Author[*_ ]*:' "$f" && return 0
    fi
    [[ "$b" =~ -panel(-|\.|$) || "$h" =~ $_RS_PANEL_RX || "$q" == *panel* ]] && continue
    [[ "$b" =~ -(reviewer(-[rv]?[0-9]+)?|r7)(\.md)?$ ]] && return 0
    [ -r "$f" ] || continue
    grep -m1 -iE '^[-*_ >]*Kind[*_ ]*:' "$f" | grep -qiE ':[*_` ]*(code_review|reviews?)([^A-Za-z0-9_]|$)' && return 0
  done
  return 1
}

# spool_review_split_seed BRIEF... -> for one seat of a two-seat review (the
# first readable brief with a `Review-Half: CODE|TESTS` line, written by
# do_spl_review_split, SPL-8408) the split rule of assets/seed-review-split.txt
# with its half filled in, and one space; nothing for any other brief.
spool_review_split_seed() {
  local f h="" r
  for f in "$@"; do
    [ -n "$f" ] && [ -r "$f" ] || continue
    h="$(sed -nE 's/^Review-Half:[[:space:]]*(CODE|TESTS)([^A-Za-z].*)?$/\1/p' "$f" | sed -n 1p)"
    [ -z "$h" ] || break
  done
  [ -n "$h" ] || return 0
  r="$(cat "${_RS_LIB_DIR}/../assets/seed-review-split.txt" 2>/dev/null)" || true
  [ -n "$r" ] || { echo "WARN review-scope: no assets/seed-review-split.txt: a two-seat review seed lacks its split rule" >&2; return 0; }
  printf '%s ' "${r//<HALF>/$h}"
}

# spool_review_scope_seed BRIEF... -> the rule and one space for a review
# seat's brief, nothing for any other: a seed builder puts it right after the
# truth rule. One seat of a two-seat review gets the split rule after it.
spool_review_scope_seed() {
  local r
  spool_review_brief "$@" || return 0
  r="$(spool_review_scope_rule)" || return 0
  printf '%s ' "$r"
  spool_review_split_seed "$@"
}
