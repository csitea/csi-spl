#!/usr/bin/env bash
# channel-move-git.inc.sh — spec 167 row B2: the channel move's git and
# uncommitted transfer (4.4), for the S3 step and the S8 re-check of B5.
#
# A checkout is never copied (W1). Per worktree:
#   source  cmg_target_base TO REPO WT  the newest commit of WT's first-parent
#                                       history that the target's clone REPO
#                                       already has (asked over cm_ssh, the
#                                       list on stdin); empty = none;
#                                       rc 3 = no answer (ssh failed).
#           cmg_pack WT BASE OUT        a pack dir: repo.bundle (HEAD's branch
#                                       on top of ^BASE; the whole branch when
#                                       BASE is empty; no bundle when BASE is
#                                       HEAD), staged.patch (index vs HEAD),
#                                       unstaged.patch (tree vs index),
#                                       untracked.tar (+ untracked.z, the NUL
#                                       list), porcelain.z, meta. Prints its
#                                       bytes.
#   target  cmg_apply PACK REPO NEW_WT BRANCH
#                                       verify the bundle (rc 0), fetch it,
#                                       a NEW worktree on BRANCH at the
#                                       source's head sha, the patches with
#                                       the index kept apart, the untracked
#                                       files; then the target's
#                                       `git status --porcelain` must equal
#                                       the source's (C11).
#   S8      cmg_recheck WT LAST NEXT    the source's head sha and work hash
#                                       (porcelain, patches, untracked bytes)
#                                       against the LAST pack: equal = 0;
#                                       changed = one delta pack in NEXT on
#                                       top of LAST's head, rc 10 (ship it,
#                                       cmg_apply_delta, re-check); changed
#                                       again after a delta = rc 3, the switch
#                                       is refused and the source keeps the
#                                       channel (C19).
#   target  cmg_apply_delta PACK LAST NEW_WT
#                                       the target tree must still be LAST's;
#                                       LAST's uncommitted work is dropped, the
#                                       delta bundle fetched, the branch set to
#                                       the source's head, the new work applied.
#   journal cmg_journal_pack JOURNAL STEP PACK START
#                                       one row "step state start end bytes
#                                       sha256" (spec 167 4.1), 0600.
#
# Ship a pack dir with the move's transport (row B3); this file moves no byte
# between boxes. Every pack file is a derived scratch line of the move (4.2).
# Exit codes: 0 ok, 2 bad input, 3 refused (one line on stderr naming why),
# 10 (cmg_recheck only) a delta pack to ship.
# Guard: csi-spl-orc/src/bash/tests/channel-move-git.tst.sh.

CMG_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# cm_ssh and cm_repo_base are channel-move.inc.sh's, their one copy.
# shellcheck source=channel-move.inc.sh
declare -F cm_ssh >/dev/null || . "$CMG_LIB_DIR/channel-move.inc.sh"

# How many first-parent commits of HEAD the target is asked about.
CMG_BASE_DEPTH="${CMG_BASE_DEPTH:-1000}"

# git with the user's diff and status settings that would change a patch or
# the porcelain pinned, and no optional lock on a seat's live index.
cmg_git() {  # WT ARGS...
  local wt="$1"; shift
  GIT_OPTIONAL_LOCKS=0 git -C "$wt" -c core.quotepath=on -c diff.noprefix=false \
    -c diff.mnemonicPrefix=false -c diff.external= -c color.ui=false "$@"
}

cmg_diff() {  # WT [--cached]
  cmg_git "$1" diff --no-color --no-ext-diff --no-textconv --binary "${@:2}"
}

cmg_porcelain() {  # WT: the NUL-separated `git status --porcelain`
  cmg_git "$1" status --porcelain -z --untracked-files=normal
}

# sha256 of a worktree's uncommitted work: the porcelain, both patches and
# the untracked files' bytes. The porcelain alone misses a second edit of a
# file it already lists (" M a" stays " M a"), on the source and the target.
cmg_work_sha() {  # WT
  {
    cmg_porcelain "$1"
    cmg_diff "$1" --cached
    cmg_diff "$1"
    ( cd "$1" && cmg_git . ls-files -oz --exclude-standard | xargs -0r sha256sum -- )
  } | sha256sum | cut -c1-64
}

# "<head sha> <work sha256>" of a worktree: what S1 records and S8 re-reads
# (4.4: the head sha and the hash of the uncommitted work).
cmg_snapshot() {  # WT
  local h
  h="$(cmg_git "$1" rev-parse -q --verify HEAD)" || return 3
  echo "$h $(cmg_work_sha "$1")"
}

# VALUE of KEY in a pack's meta file.
cmg_meta() {  # PACK KEY
  sed -n "s/^$2=//p" "$1/meta" 2>/dev/null | sed -n 1p
}

# 3 when WT is not a worktree or is mid merge, rebase, cherry-pick or revert:
# a half-done operation is not a state the target can rebuild.
cmg_check_wt() {  # WT
  local gd s
  gd="$(cmg_git "$1" rev-parse --absolute-git-dir 2>/dev/null)" ||
    { echo "channel-move-git REFUSED: $1 is not a git worktree" >&2; return 3; }
  for s in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
    [ -e "$gd/$s" ] && { echo "channel-move-git REFUSED: $1 is in the middle of an operation ($s); finish or abort it first" >&2; return 3; }
  done
  return 0
}

# The ref the bundle carries: HEAD's branch, or HEAD when detached.
cmg_ref() {  # WT
  local b
  b="$(cmg_git "$1" symbolic-ref -q HEAD)" && { echo "$b"; return 0; }
  echo HEAD
}

# The commits the target is asked about, newest first: HEAD's first-parent
# history, then the merge-base with the remote's default branch.
cmg_base_candidates() {  # WT [REMOTE]
  cmg_git "$1" rev-list --first-parent -n "$CMG_BASE_DEPTH" HEAD 2>/dev/null
  [ -n "${2:-}" ] && cm_repo_base "$1" "$2"
  return 0
}

# The script run on the target: its clone REPO answers with the first
# candidate it holds as a commit, then the line CMG_DONE (it did answer). The
# list travels on stdin, never on the ssh command line.
cmg_target_base_script() {  # REPO CANDIDATES...
  printf 'git -C %q cat-file --batch-check="%%(objectname) %%(objecttype)" 2>/dev/null <<'\''CMG_EOF'\'' | awk '\''$2 == "commit" { print $1; exit }'\''\n' "$1"
  shift
  printf '%s\n' "$@"
  printf 'CMG_EOF\necho CMG_DONE\n'
}

# The base the bundle is built on (4.4): the newest commit of WT's history the
# target's clone REPO already has. Empty, rc 0: the target answered and has
# none (a full bundle, or the target clones from the remote; the plan says
# which). rc 3: no answer (ssh or the target failed), never read as none.
cmg_target_base() {  # TO REPO WT [REMOTE]
  local -a c
  local out rc
  mapfile -t c < <(cmg_base_candidates "$3" "${4:-}")
  [ "${#c[@]}" -gt 0 ] || return 0
  out="$(cmg_target_base_script "$2" "${c[@]}" | cm_ssh "$1" bash -s 2>/dev/null)"; rc=$?
  [ "$rc" = 0 ] && [ "$(tail -n 1 <<<"$out")" = CMG_DONE ] ||
    { echo "channel-move-git REFUSED: $1 gave no base answer for $2 (ssh rc $rc); the base is unknown, not none" >&2; return 3; }
  sed -n '1{/^[0-9a-f]\{40,64\}$/p}' <<<"$out"
}

# The bundle of WT's ref on top of ^BASE into OUT/repo.bundle; nothing when
# BASE is the head (the target has every commit already).
cmg_pack_bundle() {  # WT BASE OUT REF HEAD
  [ -n "$2" ] && [ "$2" = "$5" ] && return 0
  cmg_git "$1" bundle create -q "$3/repo.bundle" "$4" ${2:+"^$2"} 2>"$3/bundle.err" ||
    { echo "channel-move-git REFUSED: git bundle create failed in $1: $(head -c 300 "$3/bundle.err")" >&2; return 3; }
  rm -f "$3/bundle.err"
}

# The uncommitted work of WT into OUT: staged and unstaged patches apart (so
# the target's porcelain equals the source's, not only its paths), and the
# untracked files as a tar with their NUL list.
cmg_pack_work() {  # WT OUT
  cmg_diff "$1" --cached >"$2/staged.patch" || return 3
  cmg_diff "$1" >"$2/unstaged.patch" || return 3
  cmg_git "$1" ls-files -oz --exclude-standard >"$2/untracked.z" || return 3
  [ -s "$2/untracked.z" ] || return 0
  ( cd "$1" && tar --null -T "$2/untracked.z" -cf "$2/untracked.tar" ) ||
    { echo "channel-move-git REFUSED: tar of the untracked files of $1 failed" >&2; return 3; }
}

# cmg_pack WT BASE OUT [DELTA]: the pack dir of one worktree (see the header).
# OUT must be absolute and must not exist. Every pack file is 0600 in a 0700
# dir (the patches and the tar carry the seat's work). Prints the pack's bytes.
cmg_pack() {  # WT BASE OUT [DELTA]
  local wt="$1" base="$2" out="$3"
  cmg_check_wt "$wt" || return 3
  [ "${out:0:1}" = / ] || { echo "channel-move-git: pack dir $out is not absolute" >&2; return 2; }
  [ -e "$out" ] && { echo "channel-move-git: pack dir $out exists" >&2; return 2; }
  if [ -n "$base" ] && ! cmg_git "$wt" merge-base --is-ancestor "$base" HEAD 2>/dev/null; then
    echo "channel-move-git: base $base is not an ancestor of HEAD in $wt" >&2; return 2
  fi
  ( umask 077; cmg_pack_files "$wt" "$base" "$out" "${4:-0}" )
}

cmg_pack_files() {  # WT BASE OUT DELTA
  local wt="$1" base="$2" out="$3" ref head snap
  mkdir -p "$out" || return 3
  ref="$(cmg_ref "$wt")"; head="$(cmg_git "$wt" rev-parse HEAD)"
  snap="$(cmg_snapshot "$wt")" || return 3
  cmg_pack_bundle "$wt" "$base" "$out" "$ref" "$head" || return 3
  cmg_pack_work "$wt" "$out" || return 3
  cmg_porcelain "$wt" >"$out/porcelain.z"
  printf 'head=%s\nref=%s\nbase=%s\nsnap=%s\ndelta=%s\n' "$head" "$ref" "$base" "$snap" "$4" >"$out/meta"
  cmg_pack_bytes "$out"
}

cmg_pack_bytes() {  # PACK
  find "$1" -maxdepth 1 -type f -printf '%s\n' | awk '{ s += $1 } END { print s + 0 }'
}

# sha256 over the pack's files in name order: the journal's sha256 column.
cmg_pack_sha() {  # PACK
  find "$1" -maxdepth 1 -type f -print0 | sort -z | xargs -0r cat | sha256sum | cut -c1-64
}

# cmg_journal_pack JOURNAL STEP PACK START: one journal row for a shipped
# pack, "step state start end bytes sha256", the file 0600 in a 0700 dir.
cmg_journal_pack() {  # JOURNAL STEP PACK START
  local d; d="$(dirname "$1")"
  ( umask 077; mkdir -p "$d" ) || return 3
  ( umask 077
    printf '%s\tok\t%s\t%s\t%s\t%s\n' "$2" "$4" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      "$(cmg_pack_bytes "$3")" "$(cmg_pack_sha "$3")" >>"$1" )
}

# ---- the target side ------------------------------------------------------

# Verify PACK's bundle in REPO (git bundle verify, rc 0) and fetch it; the
# fetched head must be the source's head sha. No bundle: REPO must hold it.
cmg_fetch_bundle() {  # PACK REPO
  local head got
  head="$(cmg_meta "$1" head)"
  if [ ! -f "$1/repo.bundle" ]; then
    cmg_git "$2" cat-file -e "$head^{commit}" 2>/dev/null && return 0
    echo "channel-move-git REFUSED: no bundle and the target lacks ${head:0:12}" >&2; return 3
  fi
  cmg_git "$2" bundle verify -q "$1/repo.bundle" >/dev/null 2>"$1/verify.err" ||
    { echo "channel-move-git REFUSED: git bundle verify failed in $2: $(head -c 300 "$1/verify.err")" >&2; return 3; }
  cmg_git "$2" fetch -q --no-tags "$1/repo.bundle" "$(cmg_meta "$1" ref)" 2>"$1/fetch.err" ||
    { echo "channel-move-git REFUSED: fetch of the bundle failed in $2: $(head -c 300 "$1/fetch.err")" >&2; return 3; }
  rm -f "$1/verify.err" "$1/fetch.err"
  got="$(cmg_git "$2" rev-parse FETCH_HEAD)"
  [ "$got" = "$head" ] || { echo "channel-move-git REFUSED: the bundle's head ${got:0:12} is not the source's ${head:0:12}" >&2; return 3; }
}

# Apply PACK's uncommitted work onto WT, then prove the porcelain equal.
cmg_apply_work() {  # PACK WT
  if [ -s "$1/staged.patch" ]; then
    cmg_git "$2" apply --index --binary "$1/staged.patch" ||
      { echo "channel-move-git REFUSED: the staged patch does not apply in $2" >&2; return 3; }
  fi
  if [ -s "$1/unstaged.patch" ]; then
    cmg_git "$2" apply --binary "$1/unstaged.patch" ||
      { echo "channel-move-git REFUSED: the unstaged patch does not apply in $2" >&2; return 3; }
  fi
  if [ -f "$1/untracked.tar" ]; then
    tar -C "$2" -xf "$1/untracked.tar" || { echo "channel-move-git REFUSED: the untracked tar did not unpack in $2" >&2; return 3; }
  fi
  cmg_porcelain_equal "$1" "$2"
}

# 0 when WT is the tree PACK recorded on the source: its porcelain (C11),
# then its head and uncommitted bytes (the pack's snapshot).
cmg_porcelain_equal() {  # PACK WT
  local want got
  want="$(sha256sum <"$1/porcelain.z" | cut -c1-64)"
  got="$(cmg_porcelain "$2" | sha256sum | cut -c1-64)"
  if [ "$want" != "$got" ]; then
    echo "channel-move-git REFUSED: git status --porcelain of $2 differs from the source's ($(tr -cd '\0' <"$1/porcelain.z" | wc -c) source entries, $(cmg_porcelain "$2" | tr -cd '\0' | wc -c) here)" >&2
    return 3
  fi
  [ "$(cmg_snapshot "$2")" = "$(cmg_meta "$1" snap)" ] && return 0
  echo "channel-move-git REFUSED: the uncommitted bytes of $2 differ from the source's (same porcelain)" >&2
  return 3
}

# cmg_apply PACK REPO NEW_WT BRANCH: the target's new worktree for the seat
# (4.4). NEW_WT must not exist and BRANCH must be new in REPO.
cmg_apply() {  # PACK REPO NEW_WT BRANCH
  local pack="$1" repo="$2" wt="$3" br="$4" head
  [ -r "$pack/meta" ] || { echo "channel-move-git: $pack is not a pack dir" >&2; return 2; }
  [ -e "$wt" ] && { echo "channel-move-git REFUSED: $wt exists; the seat gets a NEW worktree" >&2; return 3; }
  cmg_git "$repo" check-ref-format --branch "$br" >/dev/null 2>&1 || { echo "channel-move-git: bad branch name '$br'" >&2; return 2; }
  if cmg_git "$repo" rev-parse -q --verify "refs/heads/$br" >/dev/null; then
    echo "channel-move-git REFUSED: branch $br exists in $repo" >&2; return 3
  fi
  cmg_fetch_bundle "$pack" "$repo" || return 3
  head="$(cmg_meta "$pack" head)"
  cmg_git "$repo" worktree add -q -b "$br" "$wt" "$head" 2>"$pack/worktree.err" ||
    { echo "channel-move-git REFUSED: worktree add failed: $(head -c 300 "$pack/worktree.err")" >&2; return 3; }
  rm -f "$pack/worktree.err"
  [ "$(cmg_git "$wt" rev-parse HEAD)" = "$head" ] || { echo "channel-move-git REFUSED: $wt is not at ${head:0:12}" >&2; return 3; }
  cmg_apply_work "$pack" "$wt"
}

# cmg_apply_delta PACK LAST WT: the S8 delta onto the worktree cmg_apply
# (or an earlier delta) built from LAST. The target tree must still be LAST's
# (the target seat did not change it), else 3.
cmg_apply_delta() {  # PACK LAST WT
  local pack="$1" last="$2" wt="$3" head
  [ -r "$pack/meta" ] && [ -r "$last/meta" ] || { echo "channel-move-git: a pack dir is missing its meta" >&2; return 2; }
  if ! cmg_porcelain_equal "$last" "$wt" 2>/dev/null; then
    echo "channel-move-git REFUSED: $wt changed since the last pack was applied; the delta is not applied" >&2; return 3
  fi
  cmg_git "$wt" reset -q --hard HEAD || return 3
  if [ -s "$last/untracked.z" ]; then
    ( cd "$wt" && xargs -0r rm -f -- <"$last/untracked.z" ) || return 3
  fi
  cmg_fetch_bundle "$pack" "$wt" || return 3
  head="$(cmg_meta "$pack" head)"
  cmg_git "$wt" reset -q --hard "$head" || { echo "channel-move-git REFUSED: $wt cannot move to ${head:0:12}" >&2; return 3; }
  cmg_apply_work "$pack" "$wt"
}

# cmg_recheck WT LAST NEXT: the S8 re-check (4.4, C19). 0 = the source is
# still LAST's snapshot, switch. 10 = it changed and LAST was the S3 pack:
# the delta pack is in NEXT (its bytes printed), ship it, cmg_apply_delta it,
# then re-check against NEXT. 3 = it changed again after a delta: the switch
# is refused, the source keeps the channel.
cmg_recheck() {  # WT LAST NEXT
  local now
  now="$(cmg_snapshot "$1")" || return 3
  if [ "$now" = "$(cmg_meta "$2" snap)" ]; then echo same; return 0; fi
  if [ "$(cmg_meta "$2" delta)" = 1 ]; then
    echo "channel-move-git REFUSED: $1 changed again after the delta (head ${now:0:12}); the switch is refused, the source keeps the channel" >&2
    return 3
  fi
  cmg_pack "$1" "$(cmg_meta "$2" head)" "$3" 1 || return 3
  return 10
}
