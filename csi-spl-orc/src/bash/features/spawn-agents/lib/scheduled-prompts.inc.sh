#!/usr/bin/env bash
# scheduled-prompts.inc.sh — the questions scheduled-prompts.sh asks before it
# sends (SPL-9915): is this agent a role seat, running, in its last test; the
# text with its branch's numbers; is a list line whole, and for this box.
# Each only reads. Sourced by that script alone, after spool-env.inc.sh,
# tree-busy.func.sh and spl-box-config.func.sh; needs its R (the spool root)
# and names (the prompt names read so far).
# shellcheck disable=SC2154
TRUNK=origin/master

is_seat() {  # ID
  spl_is_role_seat "$1" || grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$R/dispatch/lease.conf" 2>/dev/null
}

# running ID RUNDIR -> rc 0: a live pane that is not leaving nor at its shell,
# of a lane its work window did not close (that pane runs a sleep, SPL-10339).
running() {
  local pane w
  [ -d "$2" ] && ! spool_window_held "$1" >/dev/null || return 1
  spool_pane_of_var pane "$1"
  [ -n "$pane" ] && ! spool_tty_at_shell "$SPOOL_PANE_TTY" || return 1
  w="$("${SPOOL_TM[@]}" display-message -p -t "$pane" '#{window_name}' 2>/dev/null)"
  [[ "$w" != *-retiring ]]
}

# testing ID RUNDIR -> why its prompt waits; rc 1 = it does not. The push lock
# is probed only while the worker's status says RUNNING, never taken for long.
testing() {
  local d gd
  tree_busy_why "$2" && return 0
  gd="$(git -C "$2" rev-parse --absolute-git-dir 2>/dev/null)"
  for d in "$R/$1/lifetime/push-master" "${gd:-/nonexistent}/spl-push-master"; do
    [ "$(sed -n 1p "$d/status" 2>/dev/null)" = RUNNING ] && [ -r "$d/lock" ] || continue
    flock -n "$d/lock" true 2>/dev/null || { echo "its push runs"; return 0; }
  done
  return 1
}

# fill RUNDIR TEXT -> the text with the branch's numbers; rc 1: nothing unlanded.
fill() {
  local b a n t="$2"
  b="$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null)" || return 1
  a="$(git -C "$1" rev-list --count --cherry-pick --right-only "$TRUNK...HEAD" 2>/dev/null)" || return 1
  n="$(git -C "$1" rev-list --count "HEAD..$TRUNK" 2>/dev/null)" || return 1
  [ "$a" -gt 0 ] || return 1
  t="${t//'{branch}'/"$b"}"; t="${t//'{ahead}'/"$a"}"; printf '%s' "${t//'{behind}'/"$n"}"
}

# line_why NAME EVERY AUDIENCE BOXES TEXT -> what is broken; rc 1 = nothing.
line_why() {
  if ! [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]]; then echo "bad name"
  elif [[ " $names " == *" $1 "* ]]; then echo "name $1 is there twice"
  elif ! [[ "$2" =~ ^[1-9][0-9]{0,4}$ ]] || [ "$2" -lt 5 ] || [ "$2" -gt 10080 ]; then echo "$1: every must be 5..10080 minutes"
  elif ! [[ "$3" =~ ^(all|unlanded)(\+seats)?$ ]]; then echo "$1: audience must be all or unlanded, with or without +seats"
  elif ! [[ "$4" =~ ^[a-z0-9-]+(,[a-z0-9-]+)*$ ]]; then echo "$1: boxes must be all or roles"
  elif [ -z "$5" ]; then echo "$1: no text"
  elif [[ "$3" == all* && "$5" =~ \{(branch|ahead|behind)\} ]]; then echo "$1: ${BASH_REMATCH[0]} needs the audience unlanded"
  else return 1; fi
}

here() {  # BOXES
  local r
  [ "$1" != all ] || return 0
  for r in $(spl_box_roles 2>/dev/null); do [[ ",$1," != *",$r,"* ]] || return 0; done
  return 1
}
