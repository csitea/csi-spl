#!/bin/bash
# shellcheck disable=SC2154 # issue, n, ab, rb, ... are the locals of the caller, _spl_rounds_rewrite
#------------------------------------------------------------------------------
# The bounds and the brief of a rewrite row (SPL-9993, spec 157 section 4.21),
# split from spl-review-go-rounds.func.sh, whose _spl_rounds_rewrite calls them
# with its locals (issue, n, ab, rb, cls, disc, slug, out, tmp, pin, holder).
#------------------------------------------------------------------------------

# _spl_rounds_bounds: pin = the box a hand pin of the author's or the reviewer's
# placement slug names. Two pins, or work bound to a box or a customer whose
# bounds are not sure (no pin, or no author brief): one line, return 1.
_spl_rounds_bounds() {
  local f b p=() why=; local -a i
  for f in "$ab" "$rb"; do b="$(basename "$f" .md)"; spl_spawn_place_pin_r "$b"; [[ "$PIN_SLUG" == "$b" ]] || p+=("$REPLY"); done
  pin="$(printf '%s\n' "${p[@]}" | sed '/^$/d' | sort -u)"
  mapfile -t i < <(grep -lsE "^Issue:[[:space:]]*$issue([^0-9]|\$)" "$RR_B"/*.md)
  if [[ "$pin" == *$'\n'* ]]; then why="its briefs pin two boxes ($(paste -sd' ' <<<"$pin"))"
  elif grep -qsiE '^Box:.*[[:space:]]ONLY|customer' "$ab" "$rb" "${i[@]}"; then
    [[ "$ab" != "$rb" ]] || why="a brief of it binds it to one box or names customer work, and its author brief cannot be read"
    [[ -n "$pin" || -n "$why" ]] || why="a brief of it binds it to one box or names customer work, and no placement slug pins a box"
  fi
  [[ -z "$why" ]] || { _spl_rounds_rec "$issue" "$n" told "$issue has $n FAIL rounds; its rewrite is not queued: $why. Queue it by hand on its box"; return 1; }
}

# _spl_rounds_brief: the brief; quoted, no line of a finding reads as its header
_spl_rounds_brief() {
  local f m kind; kind="$(for f in "$ab" "$rb"; do _spl_lander_field "$f" Kind '(secret|orchestration)'; done | sed -n 1p)"
  [[ -n "$kind" || "$ab" == "$rb" ]] || kind="$(_spl_lander_field "$ab" Kind '[a-z0-9_]+')"
  printf '# Lane brief: REWRITE of %s after %s failed review rounds\n\nIssue: %s\nIssue-Role: own\n' "$issue" "$n" "$issue"
  for f in Epic Spec Priority Topic; do grep -m1 "^$f:" "$ab"; done
  grep -hE '^(Box|Data|Data rule):' "$ab" "$rb" | awk '!s[$0]++'
  printf 'Class: %s\nKind: %s\nDiscussion: %s\nTask: dispatch-%s\n' "$cls" "${kind:-complex_coding}" "$disc" "$slug"
  printf 'Report to: the CURRENT dispatch lease holder (LEASE_CMD=show ./run -a do_spl_dispatch_lease), kind result, on the Task above.\n\n'
  printf '## Do\nWrite the change anew from origin/master on a NEW branch. The old branch and the findings below are input only: never patch, rebase or push the old branch. Spec 208 rules: at most about 200 changed lines, tests included (more: send the holder a split), the 5-line Author-Summary, the red test first.\n\n'
  printf '## Inputs, Outputs, Edge cases, Touched modules, Red test\nThose of the first brief, %s; every finding below is an edge case with its own test.\n\n## The failed rounds\n' "$ab"
  sed -n '2,$p' <<<"$out"
  while read -r m; do printf '\nReview msg %s:\n' "$m"; { _spl_rounds_body "$m" | grep . || echo '(not on this box)'; } | sed 's/^/> /'; done < <(
    awk 'FNR == NR { if ($1 == "round") t[substr($3, 6)]; else if ($1 == "withdrawn:") w[$4]; next } $6 == "FAIL" && ($4 in t) && !($3 in w) && !d[$3]++ { print $3 }' <(printf '%s\n' "$out") "$tmp")
  printf '\n## Hand-over\nPush your review branch only, do_spl_review_ready, READY to the holder, then /exit-clean.\n\n## Do NOT\nPush master; force-push; post in any topic; edit a prompt or a Qto doc.\n'
}
