#!/usr/bin/env bash
# pre-push-migration.inc.sh (SPL-10057) -- the pre-push hook's migration order
# part, sourced by hooks/pre-push from the PUSHING tree. lint-migration checks
# the number inside the gate only; a push on a carried gate PASS (SPL-9020)
# runs no gate, so 0446 landed after 0447 (8cec2358e1). This runs at every push
# to master, on the two shas git names: no fetch, no gate.
#
#   ppm_check <log fn>     git's ref lines on stdin
#       rc 0 every migration the push ADDS is numbered above the highest one
#       on master, each number once; 1 refused, the one line on stderr.
# An edit of an old migration and a file's name are lint-migration's business.

ppm_check() {
  local dir=csi-spl-rdb/src/sql/postgres/spool-hub log="${1:-:}" lsha rref rsha new top f n prev why
  while read -r _ lsha rref rsha; do
    case "${rref:-}" in refs/heads/master|refs/heads/main) ;; *) continue ;; esac
    [[ "$lsha" == *[!0]* && "$rsha" == *[!0]* ]] || continue
    new="$(git diff --name-only --no-renames --diff-filter=A "$rsha" "$lsha" -- ":(top,glob)$dir/[0-9][0-9][0-9][0-9]_*.sql")" ||
      { echo "pre-push: REFUSED -- migration order: cannot read ${rsha:0:12}..${lsha:0:12}; fetch and push again (SPL-10057)" >&2; return 1; }
    [[ -n "$new" ]] || continue
    top="$(git ls-tree --full-tree --name-only "$rsha" "$dir/" | sed -nE 's#.*/([0-9]{4})_[^/]*\.sql$#\1#p' | sort -n | tail -n 1)"
    top="${top:-0000}" prev=""
    while IFS= read -r f; do
      n="${f##*/}"; n="${n:0:4}"; why=""
      if (( 10#$n <= 10#$top )); then why="is not above $top, the highest on master"
      elif [[ "$n" == "$prev" ]]; then why="stands twice in this push (the highest on master is $top)"; fi
      prev="$n"
      [[ -n "$why" ]] || continue
      echo "pre-push: REFUSED -- migration $f: number $n $why. Take a new number (cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next), rename the file, run the tests again, push again (SPL-10057)" >&2
      "$log" "REFUSE migration-order $rref ${lsha:0:12} -- $f: number $n $why"
      return 1
    done <<<"$new"
  done
  return 0
}
