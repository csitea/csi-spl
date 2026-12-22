#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Stop the git auto-gc loop on the box's shared main checkout
# @description (SPL-8694, spec 071 section 12). Every lane worktree shares one
# @description .git; lanes leave unreachable objects (rebased, amended, dropped
# @description work) that stay loose for gc.pruneExpire (git default
# @description 2.weeks.ago). Once their count passes gc.auto (6700), every fetch
# @description or commit starts another `gc --auto` that packs nothing and prunes
# @description nothing (5.01% of one box's CPU, c-300 msg be2983fc). This action
# @description sets gc.pruneExpire (default 1.day.ago) in the MAIN checkout's
# @description .git/config, so gc prunes the unreachable loose objects older than
# @description a day. It prints before/after: the value, gc.auto, the loose
# @description object count, how many are older than a day and a gc.log. It sets
# @description nothing else and runs no gc. Idempotent: an equal value is not
# @description written again. Safety (git-gc NOTES): an object newer than the
# @description prune date is kept with everything reachable from it; the index,
# @description reflogs and refs/* (stash) of every worktree stay roots.
# @description Exit: 0 ok, 2 bad input, 3 no git, 4 not a main checkout,
# @description 5 config not writable or the write failed.
# @param GIT_GC_TUNE_REPO (optional) - the main checkout, default spl_main_checkout (run paths)
# @param GIT_GC_TUNE_PRUNE_EXPIRE (optional) - the gc.pruneExpire value, default 1.day.ago
# @param GIT_GC_TUNE_GIT (optional) - the git binary, default git (tests)
# @param DRY_RUN (optional) - 1 (default) prints the plan only; 0 writes gc.pruneExpire
# @example ./run -a do_box_git_gc_tune
# @example DRY_RUN=0 ./run -a do_box_git_gc_tune
#------------------------------------------------------------------------------
declare -F spl_main_checkout >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh"

# bggt_loose <objects dir> <find age args...> -> count of loose object files
bggt_loose() {
  local d="$1"; shift
  find "$d" -mindepth 2 -maxdepth 2 -path "$d/[0-9a-f][0-9a-f]/*" -type f "$@" 2>/dev/null | wc -l
}

# bggt_show <label> <git> <config> <objects dir>: one state line
bggt_show() {
  local label="$1" git="$2" cfg="$3" obj="$4" pe auto gclog="no"
  pe="$("$git" config --file "$cfg" --get gc.pruneExpire 2>/dev/null)" || pe="<unset: git default 2.weeks.ago>"
  auto="$("$git" config --file "$cfg" --get gc.auto 2>/dev/null)" || auto="<unset: git default 6700>"
  [[ -e "${cfg%/config}/gc.log" ]] && gclog="yes"
  echo "$label gc.pruneExpire=$pe gc.auto=$auto loose=$(bggt_loose "$obj") loose_older_1d=$(bggt_loose "$obj" -mmin +1440) gc.log=$gclog"
}

do_box_git_gc_tune() {
  local dry="${DRY_RUN:-1}" git="${GIT_GC_TUNE_GIT:-git}" want="${GIT_GC_TUNE_PRUNE_EXPIRE:-1.day.ago}"
  local repo cfg obj cur
  [[ "$dry" == 0 || "$dry" == 1 ]] || { echo "FAIL box-git-gc-tune: DRY_RUN must be 0 or 1, got '$dry'"; return 2; }
  command -v "$git" >/dev/null 2>&1 || { echo "FAIL box-git-gc-tune: no git binary '$git'"; return 3; }
  [[ "$want" =~ ^[A-Za-z0-9.:_-]+$ ]] &&
    "$git" -c bggt.check="$want" config --type=expiry-date --get bggt.check >/dev/null 2>&1 ||
    { echo "FAIL box-git-gc-tune: GIT_GC_TUNE_PRUNE_EXPIRE '$want' is not a git expiry date"; return 2; }
  repo="${GIT_GC_TUNE_REPO:-$(spl_main_checkout 2>/dev/null)}"
  [[ -n "$repo" ]] || { echo "FAIL box-git-gc-tune: no main checkout (set GIT_GC_TUNE_REPO)"; return 4; }
  # The main checkout holds .git as a directory; a linked worktree holds a
  # .git file. The config is read and written with --file, so git's
  # safe.directory check (another user owns the tree) does not apply.
  cfg="${repo%/}/.git/config"; obj="${repo%/}/.git/objects"
  [[ -d "${repo%/}/.git" && -f "$cfg" && -d "$obj" ]] ||
    { echo "FAIL box-git-gc-tune: $repo is not a main checkout (no .git dir with config and objects)"; return 4; }
  echo "box-git-gc-tune repo=$repo dry_run=$dry want gc.pruneExpire=$want"
  bggt_show "before" "$git" "$cfg" "$obj"
  cur="$("$git" config --file "$cfg" --get gc.pruneExpire 2>/dev/null || true)"
  if [[ "$cur" == "$want" ]]; then echo "OK box-git-gc-tune: gc.pruneExpire is already $want, nothing written"; return 0; fi
  if [[ "$dry" == 1 ]]; then echo "DRY-RUN box-git-gc-tune: would set gc.pruneExpire ${cur:-<unset>} -> $want (DRY_RUN=0 writes it)"; return 0; fi
  [[ -w "$cfg" && -w "${cfg%/config}" ]] || { echo "FAIL box-git-gc-tune: $cfg or its dir is not writable"; return 5; }
  "$git" config --file "$cfg" gc.pruneExpire "$want" ||
    { echo "FAIL box-git-gc-tune: git config could not write $cfg"; return 5; }
  [[ "$("$git" config --file "$cfg" --get gc.pruneExpire 2>/dev/null)" == "$want" ]] ||
    { echo "FAIL box-git-gc-tune: gc.pruneExpire does not read back as $want"; return 5; }
  bggt_show "after" "$git" "$cfg" "$obj"
  echo "OK box-git-gc-tune: gc.pruneExpire ${cur:-<unset>} -> $want; the next gc prunes unreachable loose objects older than that"
}
