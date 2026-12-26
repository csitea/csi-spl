#!/bin/bash
#------------------------------------------------------------------------------
# @description The risk tier of a change, high, medium or low, from the paths
# @description it touches (spec 208 section 3.3, SPL-9257; owner HUM-10, poll
# @description 42aec5b5 answer C: "Risk tiers: docs/tests land on CI green +
# @description agent review; auth, billing, schema, infra keep a full R7 +
# @description your sign-off"; the sign-off only at serious availability
# @description risk since msg 27d4deff, SPL-9655). The one path list is
# @description csi-spl-cnf/csi-spl/risk-tiers.yaml; do_spl_review_go and
# @description do_spl_review_standing read it through this file:
# @description   high    any touched file matches a `high` glob
# @description   low     every touched file matches a `low` glob
# @description   medium  the rest, a path no glob names included
# @description A renamed file counts with its old and its new path. The change
# @description is merge-base(origin/master, sha)..sha.
# @description It prints `tier=<t> pair=<yes|no> files=<n>`, then one
# @description `<tier> <path>` line per file. pair=yes: the change gets two
# @description parallel reviewers (high, or a `pair` glob). A table or a change
# @description that cannot be read is rc 1 and no tier: a caller never takes
# @description it for a lower one. Read only.
# @param RISK_SHA (optional) - the head commit of the change, default HEAD
# @param RISK_REPO (optional) - the repo that holds it, default this checkout
# @param RISK_TIERS_CNF (optional, tests) - the table, default csi-spl-cnf/csi-spl/risk-tiers.yaml of this checkout
# @example ./run -a do_spl_risk_tier
# @example RISK_SHA=<sha> ./run -a do_spl_risk_tier
#------------------------------------------------------------------------------
do_spl_risk_tier() {
  local repo="${RISK_REPO:-$(git -C "${BASH_SOURCE[0]%/*}" rev-parse --show-toplevel 2>/dev/null)}" files tier pair=no f high low
  local -x LC_ALL=C
  files="$(spl_risk_files "$repo" "${RISK_SHA:-HEAD}")" ||
    { do_log "FATAL the change of '${RISK_SHA:-HEAD}' cannot be read in '$repo'"; return 1; }
  tier="$(spl_risk_tier <<<"$files")" && high="$(spl_risk_rx high)" && low="$(spl_risk_rx low)" || return 1
  spl_risk_pair <<<"$files" && pair=yes
  printf 'tier=%s pair=%s files=%s\n' "$tier" "$pair" "$(grep -ac . <<<"$files")"
  while IFS= read -r f; do
    if [[ -z "$f" ]]; then continue
    elif [[ "$f" =~ $high ]]; then printf 'high %s\n' "$f"
    elif [[ "$f" =~ $low ]]; then printf 'low %s\n' "$f"
    else printf 'medium %s\n' "$f"; fi
  done <<<"$files"
}

# spl_risk_files <repo> <sha>: the paths of merge-base(origin/master, sha)..sha,
# one per line, as they are (-z: git quotes none); rc 1 when it cannot be read.
spl_risk_files() {
  git -C "$1" rev-parse -q --verify "$2^{commit}" >/dev/null 2>&1 || return 1
  (set -o pipefail; git -C "$1" diff --name-only --no-renames -z "origin/master...$2" 2>/dev/null | tr '\0' '\n')
}

# spl_risk_rx <high|low|pair>: the table's globs of that list as one anchored
# ERE. rc 1, a FATAL line on stderr that says which, when yq is not installed,
# the table is missing, the list is empty or a glob holds a character outside
# letters, digits and . _ / * -
spl_risk_rx() {
  local cnf="${RISK_TIERS_CNF:-${BASH_SOURCE[0]%/*}/../../../../csi-spl-cnf/csi-spl/risk-tiers.yaml}" globs rc=0
  globs="$(yq -r ".$1[]" "$cnf" 2>/dev/null)" || rc=$?
  (( rc != 127 )) || { do_log "FATAL risk tiers: yq is not installed here, $cnf cannot be read" >&2; return 1; }
  [[ -n "$globs" ]] && ! grep -qvE '^[A-Za-z0-9._/*-]+$' <<<"$globs" ||
    { do_log "FATAL risk tiers: no readable '$1' list of path globs in $cnf" >&2; return 1; }
  # @ and % are no glob characters: they hold `**/` and `**` while `*` is read
  sed -e 's/\./\\./g' -e 's,\*\*/,@,g' -e 's/\*\*/%/g' -e 's,\*,[^/]*,g' -e 's,@,(.*/)?,g' -e 's/%/.*/g' <<<"$globs" |
    paste -sd'|' | sed -e 's/^/^(/' -e 's/$/)$/'
}

# spl_risk_tier: the tier of the paths on stdin (one per line); no path is
# medium. rc 1 and no tier when the table cannot be read. LC_ALL=C here and
# below: `.` then matches any byte, so a path that is no UTF-8 is still read.
spl_risk_tier() {
  local files high low; local -x LC_ALL=C
  files="$(grep -a .)"
  high="$(spl_risk_rx high)" && low="$(spl_risk_rx low)" || return 1
  if [[ -z "$files" ]]; then echo medium
  elif grep -qaE "$high" <<<"$files"; then echo high
  elif grep -qavE "$low" <<<"$files"; then echo medium
  else echo low; fi
}

# spl_risk_pair: 0 when a path on stdin is high or on the `pair` list. A table
# that cannot be read is 0 too: two reviewers, never one by accident.
spl_risk_pair() {
  local files high pair; local -x LC_ALL=C
  files="$(grep -a .)" || return 1
  high="$(spl_risk_rx high)" && pair="$(spl_risk_rx pair)" || return 0
  grep -qaE "$high|$pair" <<<"$files"
}
