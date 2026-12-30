#!/bin/bash
#------------------------------------------------------------------------------
# @description Review-ready (spec 206 F6, row R04, SPL-7814): the reviewer's
# @description checks, run by the lane on its own review head BEFORE it asks
# @description for the review, so a hygiene or module-suite red is found by
# @description the lane, not by the reviewer (SPL-7775, SPL-7654 on 12-12).
# @description Read-only: it runs checks, it writes only its own log and the
# @description gate's usual verdict log and part cache. For the change
# @description <base>...HEAD of a CLEAN tree it runs:
# @description   1. the pre-push gate as a review run (PRE_PUSH_REF=review,
# @description      tier fast): hygiene, stale-tree, owner-orders, commit-links
# @description      and the lint parts on the touched files, plus the module
# @description      parts the change touches (api, api-pg, iac, iac-cross, cnf, wui,
# @description      wui-vendor, wui-lang-review, wui-e2e, orc, orc-features,
# @description      blog); every part is a gate part, so its green verdict
# @description      lands in the part cache the land gate reads (spec 206 F1 3)
# @description   2. (none since SPL-8239: an orc change no longer runs the
# @description      whole orc suite here; the fast tier's orc part runs the
# @description      tests that name a touched file, and CI runs the full tier
# @description      after the land, SPL-7958)
# @description   3. every test the lane's brief names, the C4 list of
# @description      do_spl_review_go check [12] (read-only reuse of
# @description      _spl_review_go_c4_missing): a *.tst.sh / test-*.sh / rc*.sh
# @description      found in the tree runs with bash; a tests/unit *.test.mjs
# @description      with node --test; shellcheck on the touched *.sh;
# @description      do_check_pre_push is step 1, and so are the Postgres tests:
# @description      the gate adds them itself on a store, auth or rdb change
# @description      (api-pg, SPL-9248), so a brief that still names
# @description      PRE_PUSH_TIER=full gets that, never the full tier. ran: says
# @description      pg-tests=run|none. A named test missing from the tree FAILs;
# @description      hub-pg.tst.sh is never started here: it is the gate's api-pg
# @description      part, or NOT RUN when the gate ran none (SPL-10075);
# @description      an e2e file is NOT RUN (the gate's wui-e2e runs the
# @description      mapped ones), said in read:
# @description   4. one line for the ready-for-review result:
# @description      self-check: <sha> PASS|FAIL ran: <a ; b> | read: <...> | log: <path>
# @description   5. after it, the fixed 5-line Author-Summary: block (spec 208
# @description      part 9, SPL-9262), which goes into READY as it is printed.
# @description      The author writes lines 2 (Why), 3 (Blast radius) and 5
# @description      (Risk tier) into REVIEW_READY_SUMMARY; this run fills
# @description      line 1 (the touched files) and line 4 (this self-check
# @description      and its verdict) when the author left them out. Checked
# @description      by do_spl_author_summary_check BEFORE step 1, the tier
# @description      cross-checked by the part 10 classifier when this tree
# @description      has it: a missing, empty or bad line is refused, rc 2,
# @description      nothing run, and the block to fill is printed.
# @description A RE-review (spec 206 F12 (b), SPL-8329; owner HUM-10 msg
# @description 0ef12839): when this lane's last PASS checked a commit that is
# @description still in its change (that sha, or its rebased copy found by
# @description patch-id) and HEAD is past it, the gate and the shellcheck
# @description cover only <that commit>..HEAD, and no part takes a gate slot
# @description (PRE_PUSH_SLOT_PARTS empty); read: says so. The full check
# @description still runs at the land. Switch: cnf
# @description env.box.review_standing.rereview_fix_only, or
# @description REVIEW_READY_FIX_ONLY=on|off; off, no earlier PASS, an amended
# @description last commit or no AGENT_ID: the whole check as before.
# @description After a PASS (SPL-9672) a change whose whole diff is over the diff
# @description cap gets its CI run now, not after the land gate has refused it:
# @description one full run of workflow 10 on the origin review/ branch at HEAD,
# @description unless the diff-cap part passes the change or names a run that is
# @description still going. read: says which run, or why none; never a verdict.
# @description The reviewer still reviews and runs (spec 206 S1): this adds
# @description no waiver. Needs the gate's PRE_PUSH_REF=review (spec 206 R01,
# @description SPL-7810); a gate without it is refused (rc 2), never run
# @description whole in its place.
# @description While it runs the tree is marked busy (csi-spl-iac
# @description lib/bash/funcs/tree-busy.func.sh, SPL-8458): the lane rebase
# @description tick never moves the tree under the self-check.
# @description Another repo's tree (no csi-spl-iac, e.g. a csi-web lane,
# @description SPL-8961) is refused, rc 2, with one line naming the repo and the
# @description gate to run there instead (`<app>-utl`'s `./run -a
# @description do_check_pre_push_lint`); its READY carries that gate's result.
# @description Exit: 0 PASS, 1 FAIL, 2 not run (another repo's tree, dirty
# @description tree, unknown base, no change, a gate with no review ref, no
# @description valid author summary).
# @param REVIEW_READY_TREE (optional) - the lane checkout, default $APP_PATH
# @param REVIEW_READY_BASE (optional) - the diff base, default origin/master
# @param REVIEW_READY_BRIEF (optional) - the lane brief for the C4 list, default ${SPOOL_ROOT:-/var/spool-hub}/$AGENT_ID/lifetime/brief.md
# @param        (none, or not readable: the C4 step is skipped, read: says so and, with AGENT_ID, a WARN line above the self-check line; never a FAIL)
# @param REVIEW_READY_GATE (optional) - the gate command, run in <tree>/csi-spl-iac, default "./run -a do_check_pre_push"
# @param REVIEW_READY_LOG (optional) - the run's full log, default ~/.cache/csi-spl/review-ready/<sha12>.log
# @param REVIEW_READY_PLAN (optional) - 1 = print the steps it would run and exit 0
# @param REVIEW_READY_SUMMARY (optional) - the author's Author-Summary: file, default ${SPOOL_ROOT:-/var/spool-hub}/$AGENT_ID/lifetime/author-summary.md
# @param REVIEW_READY_FIX_ONLY (optional) - on|off: the re-review scope; default cnf env.box.review_standing.rereview_fix_only (off when absent)
# @param REVIEW_READY_CI (optional) - on|off: start the CI run of a change over the diff cap; default cnf env.box.review_standing.ready_starts_ci (on when absent)
# @example AGENT_ID=c-364 ./run -a do_spl_review_ready
# @example REVIEW_READY_PLAN=1 ./run -a do_spl_review_ready
#------------------------------------------------------------------------------

# Functions only at top level, so the ./run loader keeps this file lazy
# (run-eager-files.tst.sh). The C4 parser, _spl_review_go_c4_missing, is
# review-go's: ./run's stub loads it on the first call; a lone source of this
# file sources spl-review-go.func.sh too.

# Step 1's parts: the cheap correctness set R01 keeps on a review ref, plus
# every module part. An exact name keeps a gate-slot part; the gate still
# runs only the parts the change touches.
_spl_review_ready_parts_fast() {
  echo "hygiene stale-tree owner-orders commit-links diff-cap lint-* lint-gosec blog cnf iac iac-cross api api-pg wui-vendor wui-lang-review wui wui-e2e orc orc-features"
}

do_spl_review_ready() {
  local tree="${REVIEW_READY_TREE:-$APP_PATH}" base="${REVIEW_READY_BASE:-origin/master}"
  local sha changed log brief req="" rc=0 gbase fix="" srr_summary=""
  local -a srr_ran=() srr_read=()
  _spl_review_ready_pre "$tree" "$base" || return 2
  sha="$(git -C "$tree" rev-parse HEAD)"
  gbase="$base"; fix="$(_spl_review_ready_fix_base "$tree" "$base")" && gbase="$fix"
  changed="$(git -C "$tree" diff --name-only "$gbase...HEAD")"
  brief="${REVIEW_READY_BRIEF:-$(_spl_review_ready_lifetime brief.md)}"
  [[ -n "$brief" && -r "$brief" ]] && req="$(_spl_review_ready_c4_list "$brief")"
  if [[ "${REVIEW_READY_PLAN:-0}" == 1 ]]; then
    echo "REVIEW_READY_PLAN sha=$sha base=$gbase gate=tier-fast${fix:+ rereview=fix-only,no-slot} c4=${req:-none} brief=$([[ -r "$brief" ]] && echo "$brief" || echo none) summary=$(_spl_review_ready_summary_file)"
    return 0
  fi
  # spec 208 part 9: no valid author summary, no run and no READY (rc 2). Of the
  # whole change, as the R7 enqueue reads it, never of a re-review's fix alone
  _spl_review_ready_summary "$tree" "$base" "$(git -C "$tree" diff --name-only "$base...HEAD")" || return 2
  log="${REVIEW_READY_LOG:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/review-ready/${sha:0:12}.log}"
  { mkdir -p "$(dirname "$log")" && : >"$log"; } 2>/dev/null || { do_log "FATAL review-ready: cannot write $log"; return 2; }
  [[ -z "$fix" ]] || srr_read+=("re-review: the fix only, ${fix:0:12}..${sha:0:12}, no gate slot (spec 206 F12 b; the full check runs at the land)")
  # the lane rebase tick skips the tree while this runs (SPL-8458)
  { declare -F tree_busy_mark >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh"; } \
    && tree_busy_mark "$tree" "review-ready self-check"
  _spl_review_ready_gate "$tree" "$gbase" fast "$(_spl_review_ready_parts_fast)" "$log" "$fix" || rc=1
  [[ -n "$brief" && -r "$brief" ]] || srr_read+=("C4: no brief readable at ${brief:-(no REVIEW_READY_BRIEF or AGENT_ID)}, no brief-named test run")
  if [[ -n "$req" ]]; then _spl_review_ready_c4_run "$tree" "$req" "$changed" "$log" || rc=1; fi
  (( rc != 0 )) || _spl_review_ready_ci "$tree" "$base" "$sha"
  declare -F tree_busy_drop >/dev/null && tree_busy_drop "$tree"
  [[ -z "${AGENT_ID:-}" || -r "$brief" ]] || echo "review-ready: WARN: the brief of $AGENT_ID is not readable at $brief: the tests it names were NOT run. Run them by hand and say so in READY, or run again with REVIEW_READY_BRIEF=<file>"
  _spl_review_ready_line "$sha" "$rc" "$log"
  _spl_review_ready_summary_print "$rc"
  # the last PASS is the next re-review's base: kept only with the switch on (R7 N5)
  (( rc != 0 )) || [[ "$(_spl_review_ready_fix_switch)" != on ]] || _spl_review_ready_last_put "$sha" "$tree"
  (( rc == 0 )) && [[ -n "${AGENT_ID:-}" ]] && { declare -F spl_lane_phase_set >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-phase.func.sh"; } && spl_lane_phase_set "$AGENT_ID" wait-review
  return "$rc"
}

# _spl_review_ready_pre <tree> <base>: rc 0 when the run can start: a git
# checkout, a clean tree (a part's cache key and the reviewed sha need it), a
# known base, a change to check, and a gate that has PRE_PUSH_REF=review.
_spl_review_ready_pre() {
  local tree="$1" base="$2"
  git -C "$tree" rev-parse --git-dir >/dev/null 2>&1 \
    || { do_log "FATAL review-ready: $tree is not a git checkout"; return 2; }
  [[ -d "$tree/csi-spl-iac" ]] || { _spl_review_ready_other_repo "$tree"; return 2; }
  [[ -z "$(git -C "$tree" status --porcelain 2>/dev/null)" ]] \
    || { do_log "FATAL review-ready: $tree has uncommitted changes: commit them, the review is of a sha"; return 2; }
  git -C "$tree" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 \
    || { do_log "FATAL review-ready: unknown base '$base'"; return 2; }
  [[ -n "$(git -C "$tree" diff --name-only "$base...HEAD" 2>/dev/null)" ]] \
    || { do_log "FATAL review-ready: HEAD changes nothing against $base: nothing to review"; return 2; }
  [[ -n "${REVIEW_READY_GATE:-}" ]] && return 0
  grep -q 'PRE_PUSH_REVIEW_PARTS' "$tree/csi-spl-iac/src/bash/run/check-pre-push.func.sh" 2>/dev/null \
    || { do_log "FATAL review-ready: the gate in $tree has no PRE_PUSH_REF=review (spec 206 R01, SPL-7810): rebase onto a master that has it"; return 2; }
}

# _spl_review_ready_other_repo <tree>: the one refusal line for a tree that is
# no csi-spl checkout (SPL-8961: a csi-web lane got rc 2 "the gate has no
# PRE_PUSH_REF=review", which sent it to rebase): the repo, by its origin
# name, and the gate it runs instead, in its sibling <app>-utl.
_spl_review_ready_other_repo() {
  local top repo app
  top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)"; top="${top:-$1}"
  repo="$(git -C "$1" remote get-url origin 2>/dev/null)"; repo="${repo##*/}"; repo="${repo%.git}"
  repo="${repo:-$(basename "$top")}"
  app="$repo"; [[ "$app" =~ ^(.+)-[a-z]{3}$ ]] && app="${BASH_REMATCH[1]}"
  do_log "FATAL review-ready: $1 is repo $repo, not csi-spl (no csi-spl-iac): this self-check runs only the csi-spl gate; run $repo's own gate instead, cd $(dirname "$top")/$app-utl && ./run -a do_check_pre_push_lint, and put its result in READY"
}

# _spl_review_ready_gate <tree> <base> <tier> <parts|all> <log> [fix]: one gate run
# as a review ref. Its whole output goes to <log>; its summary lines to
# stdout. Adds to the caller's srr_ran / srr_read; rc 1 when the gate failed.
_spl_review_ready_gate() {
  local tree="$1" base="$2" tier="$3" parts="$4" log="$5" rc=0 out plan pg left after p
  local gate="${REVIEW_READY_GATE:-./run -a do_check_pre_push}"
  local -a noslot=() scratch=()
  local sdir=""
  if [[ -n "${6:-}" ]]; then
    noslot=(PRE_PUSH_SLOT_PARTS=)  # a re-review: no part takes a gate slot
    # ...and writes no green: its parts ran only the fix's tests, and a part's
    # cache key has no base, so the land's whole-change gate would re-use it
    # (R7 W3 on 0b76412ead). It still reads the box's greens, from a copy.
    sdir="$(_spl_review_ready_scratch_cache)" && scratch=(PRE_PUSH_CACHE="$sdir/parts.green" PRE_PUSH_PASS="$sdir/tree.pass")
  fi
  echo "review-ready: gate tier=$tier parts=${parts// /,}"
  # shellcheck disable=SC2086 # $gate is a command line
  out="$( cd "$tree/csi-spl-iac" && env -u PRE_PUSH_ONLY -u PRE_PUSH_SKIP_PASSED PRE_PUSH_TREE="$tree" \
    PRE_PUSH_BASE="$base" PRE_PUSH_MODE=fast PRE_PUSH_TIER="$tier" PRE_PUSH_REF=review \
    PRE_PUSH_REVIEW_PARTS="$parts" "${noslot[@]}" "${scratch[@]}" $gate </dev/null 2>&1 )" || rc=$?
  [[ -z "$sdir" ]] || rm -rf "$sdir"
  printf '%s\n' "== gate tier=$tier parts=$parts rc=$rc" "$out" >>"$log"
  grep -E '^  (PASS|FAIL|WARN|SKIP|INTR|NRUN) ' <<<"$out"
  plan="$(sed -n 's/^PRE_PUSH_PLAN .* parts=//p' <<<"$out" | tail -n1)"
  pg="$(sed -n 's/^PRE_PUSH_PG \([a-z]*\) .*/\1/p' <<<"$out" | tail -n1)"
  # parts the gate left out after its first FAIL (SPL-9449): never in ran:, and
  # pg-tests= (printed from the plan) goes with api-pg
  read -r left after < <(sed -n 's/^PRE_PUSH_NOT_RUN parts=\([^ ]*\) after=\([^ ]*\)$/\1 \2/p' <<<"$out" | tail -n1)
  for p in ${left//,/ }; do
    plan=" $plan "; plan="${plan/ $p / }"; plan="${plan# }"; plan="${plan% }"
    [[ "$p" != api-pg ]] || pg=""
    srr_read+=("NOT RUN $p: stopped after FAIL $after")
  done
  srr_ran+=("do_check_pre_push PRE_PUSH_TIER=$tier parts=${plan// /,}${pg:+ pg-tests=$pg}")
  if (( rc != 0 )); then
    srr_read+=("FAIL gate tier=$tier rc $rc: $(grep -E '^  FAIL ' <<<"$out" | sed -E 's/^  FAIL +[0-9]+s +//' | paste -sd, -)")
    return 1
  fi
  srr_read+=("gate tier=$tier rc 0")
}

# A throwaway dir holding copies of the gate's part cache and tree-pass
# record (PRE_PUSH_CACHE / PRE_PUSH_PASS, else their defaults): a fix-only
# run reads the box's greens and its own writes are dropped with the dir.
_spl_review_ready_scratch_cache() {
  local d c p
  c="${PRE_PUSH_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/pre-push.parts.green}"
  p="${PRE_PUSH_PASS:-$(dirname "$c")/pre-push.tree.pass}"
  d="$(mktemp -d "${TMPDIR:-/tmp}/review-ready-cache.XXXXXX")" || return 1
  if [[ -f "$c" ]]; then cp "$c" "$d/parts.green"; else : >"$d/parts.green"; fi
  if [[ -f "$p" ]]; then cp "$p" "$d/tree.pass"; else : >"$d/tree.pass"; fi
  printf '%s' "$d"
}

# The re-review switch (spec 206 F12 b): REVIEW_READY_FIX_ONLY, else cnf
# env.box.review_standing.rereview_fix_only (true = on), else off.
_spl_review_ready_fix_switch() {
  local cnf v
  [[ -n "${REVIEW_READY_FIX_ONLY:-}" ]] && { printf '%s' "$REVIEW_READY_FIX_ONLY"; return 0; }
  cnf="${REVIEW_STANDING_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}"
  v="$(yq -r '.env.box.review_standing.rereview_fix_only // false' "$cnf" 2>/dev/null)"
  if [[ "$v" == true ]]; then printf on; else printf off; fi
}

# The CI switch (SPL-9672): REVIEW_READY_CI, else the cnf key; only off turns it off.
_spl_review_ready_ci_on() {
  local v="${REVIEW_READY_CI:-}"
  [[ -n "$v" ]] || v="$(yq -r '.env.box.review_standing.ready_starts_ci' "${REVIEW_STANDING_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}" 2>/dev/null)"
  [[ "$v" != off && "$v" != false ]]
}

# _spl_review_ready_ci <tree> <base> <sha>: the CI run of a change over the diff
# cap (the header). The diff-cap part itself, asked as the land gate asks it,
# gives the count, the limit and whether a run covers the change. One line, in
# the caller's srr_read too; always rc 0; at or under the cap: nothing.
_spl_review_ready_ci() {
  local why say br="" refs cmd
  _spl_review_ready_ci_on || return 0
  declare -F _pp_part_diff_cap >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/src/bash/run/check-pre-push-diff-cap.func.sh" || return 0
  why="$(PRE_PUSH_REF=land PRE_PUSH_BASE="$2" _pp_part_diff_cap "$1" </dev/null 2>/dev/null)"
  why="${why#diff-cap: }"; why="${why%%. Push it to a review branch*}"
  [[ "$why" == *" changed lines, limit "*[:,]* ]] || return 0
  refs="$(timeout 60 git -C "$1" ls-remote origin 'refs/heads/review/*' 2>/dev/null)" || refs=DOWN
  br="$(awk -v s="$3" '$1 == s { sub("refs/heads/", "", $2); print $2; exit }' <<<"$refs")"
  cmd="gh workflow run 10_ci-quality.yml --ref ${br:-review/<branch>} -f runner='\"ubuntu-latest\"'"
  if [[ "$why" != "FAIL "* ]]; then say="none started, ${why#* }"
  elif [[ "$why" =~ run\ ([0-9]+)\ is\ not\ finished ]]; then say="run ${BASH_REMATCH[1]} is on this change already"
  elif [[ ! "$why" =~ ,\ (no\ CI\ run\ on|CI\ run\ [0-9]+(:|\ is|\ skipped)\ ) ]]; then say="none started, ${why#* }; type: $cmd"
  elif [[ "$refs" == DOWN ]]; then say="none started, origin not reached; type: $cmd"
  elif [[ -z "$br" ]]; then say="none started, no origin review/ branch is at ${3:0:12}; push it, then type: $cmd"
  elif ! (cd "$1" && timeout 60 gh workflow run 10_ci-quality.yml --ref "$br" -f runner='"ubuntu-latest"') </dev/null >/dev/null 2>&1; then
    say="none started, GitHub did not take it; type: $cmd"
  else say="started on $br, $(_spl_review_ready_ci_id "$1" "$3")"; fi
  echo "review-ready: CI: $say"; srr_read+=("CI: $say")
}

# The run a dispatch just made (gh 2.23 prints no id): at most 4 reads, 3 s apart.
_spl_review_ready_ci_id() {  # <tree> <sha>
  local i id
  for i in 1 2 3 4; do
    id="$(_ppd_runs "$1" "head_sha=$2" | sort -r | awk '$3 != "completed" && !id { id = $2 } END { print id }')"
    [[ -z "$id" ]] || { echo "run $id"; return 0; }
    (( i == 4 )) || sleep "${REVIEW_READY_CI_NAP:-3}"
  done
  echo "its run id is not listed yet"
}

# Where this lane's last PASS is kept: next to the run logs, per agent, as
# "<sha> <tree>"; a record of another tree (a test's fixture) is never used.
_spl_review_ready_last_file() {
  printf '%s' "${REVIEW_READY_LAST:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/review-ready/last-${AGENT_ID:-}}"
}
_spl_review_ready_last_put() {  # <sha> <tree>
  [[ -n "${AGENT_ID:-}" || -n "${REVIEW_READY_LAST:-}" ]] || return 0
  printf '%s %s\n' "$1" "$2" >"$(_spl_review_ready_last_file)" 2>/dev/null || true
}

# _spl_review_ready_fix_base <tree> <base>: the commit a re-review's fix
# starts at, on stdout; rc 1 = check the whole change. It is the lane's last
# PASS sha when HEAD descends from it and it is not on <base>; else, after a
# rebase, the one commit of <base>..HEAD with that sha's patch-id. HEAD equal
# to it (nothing new) or an amended last commit (no match): rc 1.
_spl_review_ready_fix_base() {
  local tree="$1" base="$2" last at pid c
  [[ "$(_spl_review_ready_fix_switch)" == on && ( -n "${AGENT_ID:-}" || -n "${REVIEW_READY_LAST:-}" ) ]] || return 1
  read -r last at <"$(_spl_review_ready_last_file)" 2>/dev/null || return 1
  [[ "$last" =~ ^[0-9a-f]{40}$ && "$at" == "$tree" ]] && git -C "$tree" cat-file -e "$last^{commit}" 2>/dev/null || return 1
  if git -C "$tree" merge-base --is-ancestor "$last" HEAD && ! git -C "$tree" merge-base --is-ancestor "$last" "$base"; then
    c="$last"
  else
    pid="$(git -C "$tree" show "$last" | git -C "$tree" patch-id --stable | cut -d' ' -f1)"
    [[ -n "$pid" ]] || return 1
    c=""
    while read -r r; do
      [[ "$(git -C "$tree" show "$r" | git -C "$tree" patch-id --stable | cut -d' ' -f1)" == "$pid" ]] && { c="$r"; break; }
    done < <(git -C "$tree" rev-list "$base..HEAD")
  fi
  [[ -n "$c" && "$c" != "$(git -C "$tree" rev-parse HEAD)" ]] || return 1
  echo "$c"
}

# _spl_review_ready_c4_list <brief>: the brief's C4 items, comma-separated,
# as review-go check [12] reads them (a line that ran nothing misses them all).
_spl_review_ready_c4_list() {
  _spl_review_go_c4_missing "$1" "self-check: - ran: none | log: -" | sed 's/, /,/g'
}

# _spl_review_ready_c4_run <tree> <items,> <changed> <log>: runs each brief-
# named test (the header, step 3). Adds to the caller's srr_ran / srr_read.
_spl_review_ready_c4_run() {
  local tree="$1" changed="$3" log="$4" item rc=0 pg=' parts=([^ ]*,)?api-pg(,| |$)'
  local -a items
  IFS=, read -r -a items <<<"$2"
  for item in "${items[@]}"; do
    case "$item" in
      ''|do_check_pre_push|pg-tests) ;;  # step 1 ran the gate
      hub-pg.tst.sh)  # the gate's api-pg part runs it, inside its slot (SPL-10075)
        if [[ "${srr_ran[*]}" =~ $pg ]]; then srr_read+=("$item: left to the gate's api-pg part, its result is the gate's")
        else srr_read+=("NOT RUN $item: the gate ran no api-pg part for this change"); fi ;;
      shellcheck) _spl_review_ready_shellcheck "$tree" "$changed" "$log" || rc=1 ;;
      *) _spl_review_ready_test "$tree" "$item" "$log" || rc=1 ;;
    esac
  done
  return "$rc"
}

# _spl_review_ready_test <tree> <name> <log>: one brief-named test file.
_spl_review_ready_test() {
  local tree="$1" name="$2" log="$3" path rc=0
  path="$(git -C "$tree" ls-files -- "$name" "*/$name")"
  path="${path%%$'\n'*}"
  if [[ -z "$path" ]]; then
    echo "review-ready: FAIL $name: not in the tree"
    srr_read+=("FAIL $name: no such file in the tree (the brief names it)"); return 1
  fi
  case "$path" in
    csi-spl-wui/tests/unit/*)
      ( cd "$tree/csi-spl-wui" && node --test "${path#csi-spl-wui/}" ) >>"$log" 2>&1 || rc=$?
      srr_ran+=("node --test ${path#csi-spl-wui/}") ;;
    *.test.mjs)
      srr_read+=("NOT RUN $name: an e2e file, the gate's wui-e2e part runs the ones the change maps to"); return 0 ;;
    *)
      ( cd "$tree" && bash "$path" ) >>"$log" 2>&1 || rc=$?
      srr_ran+=("bash $path") ;;
  esac
  echo "review-ready: $name rc $rc"
  (( rc == 0 )) && { srr_read+=("$name rc 0"); return 0; }
  srr_read+=("FAIL $name rc $rc"); return 1
}

# _spl_review_ready_shellcheck <tree> <changed> <log>: shellcheck on the
# touched *.sh files that still exist.
_spl_review_ready_shellcheck() {
  local tree="$1" log="$3" f rc=0
  local -a files=()
  while IFS= read -r f; do
    [[ "$f" == *.sh && -f "$tree/$f" ]] && files+=("$f")
  done <<<"$2"
  (( ${#files[@]} )) || { srr_read+=("NOT RUN shellcheck: no touched *.sh"); return 0; }
  command -v shellcheck >/dev/null || { srr_read+=("FAIL shellcheck: not installed"); return 1; }
  ( cd "$tree" && shellcheck "${files[@]}" ) >>"$log" 2>&1 || rc=$?
  srr_ran+=("shellcheck ${files[*]}")
  echo "review-ready: shellcheck rc $rc"
  (( rc == 0 )) && { srr_read+=("shellcheck rc 0"); return 0; }
  srr_read+=("FAIL shellcheck rc $rc"); return 1
}

# _spl_review_ready_line <sha> <rc> <log>: the self-check line (rounds-rulebook
# 2.7.4). The log path is written from the home as ~/, as a commit-body review
# line writes its log:.
_spl_review_ready_line() {
  local v=PASS lp="$3" r rd i
  (( $2 == 0 )) || v=FAIL
  # shellcheck disable=SC2088 # a literal ~/ is meant: the path is printed, never opened
  [[ -n "${HOME:-}" && "$lp" == "$HOME"/* ]] && lp="~/${lp#"$HOME"/}"
  r="${srr_ran[0]:-none}"; for i in "${srr_ran[@]:1}"; do r+=" ; $i"; done
  rd="${srr_read[0]:--}"; for i in "${srr_read[@]:1}"; do rd+="; $i"; done
  echo "self-check: $1 $v ran: $r | read: $rd | log: $lp"
}

# _spl_review_ready_lifetime <name>: that file in the lane's lifetime/ dir under
# SPOOL_ROOT, default the live root, as the seed's own `env AGENT_ID=<id> ./run
# -a do_spl_review_ready` sets no SPOOL_ROOT (SPL-9486; SPOOL_LIVE_ROOT stands
# in for the live root in tests); nothing when no AGENT_ID names the lane.
_spl_review_ready_lifetime() {
  [[ -z "${AGENT_ID:-}" ]] || printf '%s' "${SPOOL_ROOT:-${SPOOL_LIVE_ROOT:-/var/spool-hub}}/$AGENT_ID/lifetime/$1"
}

# The author's summary file (spec 208 part 9): REVIEW_READY_SUMMARY, else the
# lane's lifetime/author-summary.md; "none" when no AGENT_ID names the lane.
_spl_review_ready_summary_file() {
  local f="${REVIEW_READY_SUMMARY:-$(_spl_review_ready_lifetime author-summary.md)}"
  printf '%s' "${f:-none}"
}

# _spl_review_ready_files <changed>: line 1's value, the touched files (the
# first 6, then "+<n> more").
_spl_review_ready_files() {
  local n
  n="$(grep -c . <<<"$1")"
  if (( n > 6 )); then printf '%s, +%s more' "$(head -n 6 <<<"$1" | paste -sd, - | sed 's/,/, /g')" "$((n - 6))"
  else paste -sd, - <<<"$1" | sed 's/,/, /g'; fi
}

# _spl_review_ready_summary <tree> <base> <changed>: rc 0 and the author's
# block, lines 1 and 4 filled where left out (line 4 with @PROOF@ until the
# self-check has run), in the caller's srr_summary;
# rc 1 with the FAIL line, the block to fill and where to write it.
_spl_review_ready_summary() {
  local f text="" v files out shape="" left='^<[^<>]*>$'
  declare -F spl_author_summary_check >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-author-summary-check.func.sh"
  f="$(_spl_review_ready_summary_file)"
  files="$(_spl_review_ready_files "$3")"
  if [[ "$f" != none && -r "$f" ]]; then
    text="$(cat "$f")"
    # read off the whole file: the block alone has lost a second one, and
    # _summary_set would put lines out of order back in order
    shape="$(spl_author_summary_shape "$text" | paste -sd';' - | sed 's/;/; /g')"
    text="$(spl_author_summary_block "$text")"
  fi
  [[ -n "$text" ]] || text="Author-Summary:"
  v="$(spl_author_summary_value "$text" 1)"
  [[ -n "$v" && ! "$v" =~ $left ]] || text="$(_spl_review_ready_summary_set "$text" 1 "$files")"
  v="$(spl_author_summary_value "$text" 4)"
  [[ -n "$v" && ! "$v" =~ $left ]] || text="$(_spl_review_ready_summary_set "$text" 4 "@PROOF@")"
  if [[ -n "$shape" ]]; then out="FAIL author-summary: $shape"
  elif out="$(spl_author_summary_check "$text" "$1" HEAD "$2")"; then
    srr_summary="$text"; echo "review-ready: $out"; return 0
  fi
  do_log "FATAL review-ready: no valid 5-line author summary (spec 208 part 9, SPL-9262), nothing run, no READY: $out"
  echo "Write lines 2, 3 and 5 into ${f/#none/REVIEW_READY_SUMMARY=<file>} (lines 1 and 4 are filled in by this run when left out), one block, the lines in order directly under Author-Summary:, then run again:"
  spl_author_summary_template "$files"
  return 1
}

# _spl_review_ready_summary_set <text> <n> <value>: line <n> of the block
# set to <value> as it is (ENVIRON: awk -v would read its backslashes), the
# block's lines kept in the order 1..5.
_spl_review_ready_summary_set() {
  local label
  label="$(_spl_author_summary_labels | sed -n "${2}p")"
  SRR_VALUE="$3" awk -v l="$label" '
    NR == 1 { print; next }
    { s = $0; sub(/^[[:space:]>*_-]+/, "", s); k = substr(s, 1, 1) }
    index(s, l) == 1 { next }
    { line[k] = $0 }
    END { line[substr(l, 1, 1)] = l " " ENVIRON["SRR_VALUE"]; for (i = 1; i <= 5; i++) if (i in line) print line[i] }
  ' <<<"$1"
}

# _spl_review_ready_summary_print <rc>: the block after the self-check line,
# line 4 the self-check this run made when the author left it out.
_spl_review_ready_summary_print() {
  local v=PASS r i
  [[ -n "$srr_summary" ]] || return 0
  (( $1 == 0 )) || v=FAIL
  r="${srr_ran[0]:-none}"; for i in "${srr_ran[@]:1}"; do r+=" ; $i"; done
  [[ "$(spl_author_summary_value "$srr_summary" 4)" != @PROOF@ ]] ||
    srr_summary="$(_spl_review_ready_summary_set "$srr_summary" 4 "do_spl_review_ready self-check $v: $r")"
  printf '%s\n' "$srr_summary"
}
