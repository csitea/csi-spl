#!/usr/bin/env bash
# review-seat.inc.sh — is the agent of a folder a review seat? It holds the
# fixed commit it judges, so nothing may ask it to rebase (SPL-9915; a-192, a
# seat with a Review-Half brief, got a REBASE-DUE on 2026-12-28).
# Needs SPOOL_ROOT. By its branch (the placement slug ends in -reviewer) or its
# brief: the title starts with R7 / REVIEW, or a Review-* or `Kind: review`
# header. Not by any "R7" in the title: a landing or takeover lane names the
# R7 it follows, and it does rebase (checked on 900 briefs, 2026-12-28).
spl_is_review_seat() {  # ID RUNDIR
  [[ "$(git -C "$2" symbolic-ref -q --short HEAD 2>/dev/null)" != *-reviewer ]] || return 0
  awk 'NR > 30 { exit }
    /^# / && !t { t = 1; if (tolower($0) ~ /^# *((lane|seat) brief: *)?(delta )?(r7|re-review|review)[^a-z0-9]/) { f = 1; exit } }
    /^Review-(Half|Pair|Vendor):/ || tolower($0) ~ /^kind: *(reviews?|code_review) *$/ { f = 1; exit }
    END { exit !f }' "$SPOOL_ROOT/$1/lifetime/brief.md" 2>/dev/null
}
