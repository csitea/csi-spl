#!/usr/bin/env bash
# Tree busy markers (SPL-8458): a run that must not have its checkout moved
# under it marks the checkout busy for its whole run, and the 5-minute lane
# rebase tick (csi-spl-orc/src/bash/features/spawn-agents/scripts/
# lane-rebase-tick.sh, busy_why) skips a tree that holds a live marker. The
# writers: the pre-push gate (check-pre-push.func.sh _pp_run_parts, so also the
# gate do_spl_push_master runs before its push) and do_spl_review_ready
# (csi-spl-orc spl-review-ready.func.sh). Before it the tick read only the
# gate's pidfile, in a field order the gate does not write (c-676, its gate
# rebased under it), and nothing of the self-check (c-740).
#
# A marker is <the checkout's own git dir>/spl-busy/<pid>, one line
# "<pid> <start time> <what>": per checkout (a linked worktree has its own git
# dir), the same path whichever user runs the gate or the tick, and nothing
# under a user's ~/.cache. It names a live run only while that pid runs with
# that start time (/proc stat field 22), so a marker a killed run left behind
# never blocks: the next reader removes it.

# tree_busy_file <tree> <pid> -> the marker path of <pid>. The caller passes
# its own $BASHPID: read inside a $(...) it would be the subshell's.
tree_busy_file() {
  local gd
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" && [ -n "$gd" ] || return 1
  printf '%s/spl-busy/%s\n' "$gd" "$2"
}

# _tree_busy_start <pid> -> its start time in clock ticks; rc 1 when it is gone
_tree_busy_start() {
  local s
  s="$(cat "/proc/$1/stat" 2>/dev/null)" && [ -n "$s" ] || return 1
  s="${s##*) }"; awk '{ print $20 }' <<<"$s"
}

# tree_busy_mark <tree> <what>: marks <tree> busy while this shell ($BASHPID)
# runs; written whole (a temp file, then a rename), so a reader never sees a
# half line. rc 1 with a WARN on stderr when it cannot.
tree_busy_mark() {
  local me="$BASHPID" f t
  f="$(tree_busy_file "$1" "$me")" || { echo "WARN tree-busy: $1 is not a git checkout, not marked busy" >&2; return 1; }
  t="${f%/*}/.tmp.$me"
  { mkdir -p "${f%/*}" && printf '%s %s %s\n' "$me" "$(_tree_busy_start "$me")" "$2" >"$t" && mv -f "$t" "$f"; } 2>/dev/null \
    || { rm -f "$t" 2>/dev/null; echo "WARN tree-busy: cannot write $f -- the lane rebase tick may move $1 under this run" >&2; return 1; }
}

# tree_busy_drop <tree>: removes this shell's marker of <tree>.
tree_busy_drop() {
  local me="$BASHPID" f
  f="$(tree_busy_file "$1" "$me")" && rm -f "$f" 2>/dev/null
  return 0
}

# tree_busy_why <tree> -> "its <what> runs (pid <pid>)" for the first live
# marker, rc 0; rc 1 when none. A dead marker is removed when the reader may.
tree_busy_why() {
  local dir f pid start what
  dir="$(tree_busy_file "$1" x)" || return 1
  dir="${dir%/x}"
  [ -d "$dir" ] || return 1
  for f in "$dir"/[0-9]*; do
    [ -f "$f" ] || continue
    pid="" start="" what=""
    read -r pid start what <"$f" 2>/dev/null || true
    if [[ "$pid" =~ ^[0-9]+$ ]] && [ -n "$start" ] && [ "$(_tree_busy_start "$pid")" = "$start" ]; then
      echo "its ${what:-check} runs (pid $pid)"; return 0
    fi
    rm -f "$f" 2>/dev/null || true
  done
  return 1
}
