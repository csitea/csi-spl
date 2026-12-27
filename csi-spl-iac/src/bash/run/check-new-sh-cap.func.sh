#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Refuse a NEW non-test .sh over 100 logic lines (SPL-9759, owner
# @description decision D7 of csi-spl-doc/doc/md/bash-thin-glue-analysis.md).
# @description A logic line is not blank and does not start with # after
# @description whitespace; a heredoc body counts. New = added since the
# @description merge-base and not a rename (git -M); an old script put back
# @description unchanged (a revert) is not new. An edit is never refused.
# @description The pre-push part lint-new-sh-cap reads merge-base..HEAD. CI
# @description (NEW_SH_CAP_BASE=switch) reads each commit after the one that added
# @description this file (keep its path): over the limit there and at HEAD = refused.
# @param NEW_SH_CAP_BASE (optional) - the ref to compare with, default $PRE_PUSH_BASE or origin/master; switch = see above
# @param NEW_SH_CAP_TREE (optional) - checkout root, default $APP_PATH
# @example ./run -a do_check_new_sh_cap
#------------------------------------------------------------------------------
_NSC_MAX=100
_NSC_SELF=csi-spl-iac/src/bash/run/check-new-sh-cap.func.sh

# The test kind of the analysis (section 1): exempt.
_nsc_is_test() { [[ "/$1" == */tests/* || "$1" == *.tst.sh || "${1##*/}" == test-*.sh ]]; }

_nsc_logic() { awk '!/^[[:space:]]*(#|$)/ { n++ } END { print n + 0 }'; }  # stdin -> logic lines

# <commit>'s blob at <path> stood there when the history of <from> last deleted it.
_nsc_restored() {  # <tree> <from> <commit> <path>
  local del old
  del="$(git -C "$1" log -1 --format=%H --no-renames --diff-filter=D "$2" -- "$4")"
  [[ -n "$del" ]] && old="$(git -C "$1" rev-parse -q --verify "$del^:$4")" \
    && [[ "$old" == "$(git -C "$1" rev-parse -q --verify "$3:$4")" ]]
}

# "<history to look back in> <commit> <path>" of each added file, renames left out.
_nsc_added() {  # <tree> <base> -> rc 1 when git cannot tell
  local mb out
  local -a git=(git -C "$1" -c core.quotePath=false)
  if [[ "$2" == switch ]]; then
    mb="$("${git[@]}" log --format=%H --diff-filter=A HEAD -- "$_NSC_SELF" | tail -1)"
    [[ -n "$mb" ]] || return 1
    out="$("${git[@]}" log --format='commit %H %H' --name-only -M --diff-filter=A "$mb..HEAD")" || return 1
  else
    mb="$("${git[@]}" merge-base "$2" HEAD 2>/dev/null)" || return 1
    out="commit $mb HEAD"$'\n'"$("${git[@]}" diff --name-only -M --diff-filter=A "$mb" HEAD)" || return 1
  fi
  awk '/^commit /{ c = $2 " " $3; next } NF { print c, $0 }' <<<"$out"
}

do_check_new_sh_cap() {
  local tree="${NEW_SH_CAP_TREE:-$APP_PATH}" base="${NEW_SH_CAP_BASE:-${PRE_PUSH_BASE:-origin/master}}"
  local added from c f n now rc=0
  added="$(_nsc_added "$tree" "$base")" \
    || { echo "NEW-SH-CAP cannot list the files added since '$base' (unknown ref or a shallow clone)"; return 1; }
  while read -r from c f; do
    [[ "$f" == *.sh ]] && ! _nsc_is_test "$f" || continue
    n="$(git -C "$tree" show "$c:$f" | _nsc_logic)" || { echo "NEW-SH-CAP cannot read $c:$f"; return 1; }
    ((n > _NSC_MAX)) || continue
    now="$(git -C "$tree" show "HEAD:$f" 2>/dev/null | _nsc_logic)" || now=0
    ((now > _NSC_MAX)) && ! _nsc_restored "$tree" "$from" "$c" "$f" || continue
    echo "NEW-SH-CAP $f: $now logic lines in a new script, the limit is $_NSC_MAX"
    rc=1
  done <<<"$added"
  ((rc == 0)) || echo "NEW-SH-CAP split it into smaller files, or write the logic in Perl, the Go spool binary (hub, ask and desk calls) or Rust (stateless guards) behind a short .sh: csi-spl-doc/doc/md/bash-thin-glue-analysis.md sections 3 and 5"
  return "$rc"
}
