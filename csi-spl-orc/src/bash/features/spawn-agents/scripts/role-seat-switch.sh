#!/usr/bin/env bash
# role-seat-switch.sh — move a role seat to the id of the vendor that now runs
# it (SPL-1685, owner t1 ee1e58d5: c-001 run by Grok is g-001), and back.
# Per seat:
#   1. spool dir   the seat's ONE real dir moves to $SPOOL_ROOT/<NEW>; no
#                  other id of the seat (a-/c-/g-/m-/q-00N, spl_role_seat_ids)
#                  keeps an entry: a letter link is removed (SPL-4031, orch
#                  panel plan B2). Mail written to any of them - a queued
#                  message, a script's ${X:-c-001} default, the hub sidecar -
#                  still lands in the live inbox: the spool resolves a role
#                  seat letter with no entry to its live sibling on send, recv
#                  and delivery (liveRoleSeat), the lease reads it the same
#                  way (spl_fleet_seat_id). A legacy alias link into the seat
#                  (CLE-00N) is pointed at <NEW>. When the seat has several
#                  real dirs, the live one is the one that holds the most files
#                  (a tie: OLD's, then NEW's) and every other one is merged into
#                  it first: every file and sub-dir, not only the mail (SPL-8249).
#                  Nothing is deleted but a byte-identical copy; a merged dir is
#                  removed only when it is empty.
#   2. registry    registry.tsv column 1 <OLD>[@box] -> <NEW>[@box]
#   3. identity    agents/<OLD>.json -> agents/<NEW>.json (agent-identity.py)
#   4. desks       each hub desk dir of the seat (<desk-root>/<env>/desk/
#                  <tenant>/<box>/spool/<id>) the same way: the sidecar
#                  announces <NEW> on its next scan (a link is no agent dir). A desk root
#                  of another OS user (0700, it holds keys) is read and moved as that user
#                  (SPL_DESK_AS_CMD, default sudo -n -u); its rights are never changed
# Everything is checked before anything moves: a name in two dirs with other
# content, or a seat or desk folder this user cannot enter, is a FAIL line that
# names it, and nothing has moved. Without --apply each file a merge would move
# is a PLAN line; the last `move` line renames the whole dir.
# Windows are the rotation's: it renames the old one -retiring and spawns the
# new one under <NEW>. lease.conf is the rotation's too.
# The reverse switch (g-001 -> c-001 while c-001 is a link) is the same call.
#
# Usage:
#   role-seat-switch.sh [--apply] [--desk-envs "dev prd"] OLD NEW
#   (--desks-only check|switch: the desk steps alone, its own call as the desk root's user)
# Env: SPOOL_ROOT, SPOOL_DESK_BOX, DESK_STATE_ROOT (default
# spool_desk_root: the desk user's state root, else $HOME's).
# Exit 0 switched (or planned, or already switched), 1 failed, 2 usage.

set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve
# shellcheck source=../lib/desk-root.inc.sh
. "$_here/../lib/desk-root.inc.sh"
# shellcheck source=/dev/null
. "$_here/../../../../../lib/bash/funcs/spl-desk-box.func.sh"

APPLY=0; DESK_ENVS=""; DESKS_ONLY=""; ARGS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --desk-envs) [ "$#" -ge 2 ] || exit 2; DESK_ENVS="$2"; shift 2 ;;
    --desks-only) [[ "${2:-}" =~ ^(check|switch)$ ]] || exit 2; DESKS_ONLY="$2"; shift 2 ;;
    -h|--help) sed -n '/^# Usage:/,/^# Exit/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
    -*) echo "role-seat-switch: unknown argument: $1" >&2; exit 2 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[ "${#ARGS[@]}" -eq 2 ] || { echo "role-seat-switch: want OLD NEW" >&2; exit 2; }
OLD="${ARGS[0]}"; NEW="${ARGS[1]}"
spl_is_role_seat "$OLD" && spl_is_role_seat "$NEW" && [[ "$OLD" != *@* && "$NEW" != *@* ]] ||
  { echo "role-seat-switch: $OLD and $NEW must both be bare role seat ids (${SPL_ROLE_SEAT_RX})" >&2; exit 2; }
[ "$(spl_role_seat_num "$OLD")" = "$(spl_role_seat_num "$NEW")" ] && [ "$OLD" != "$NEW" ] ||
  { echo "role-seat-switch: $OLD -> $NEW is not one seat in another letter" >&2; exit 2; }

R="$SPOOL_ROOT"
BOX="$(spl_desk_box_default)"
DESK_ROOT="${DESK_STATE_ROOT:-$(spool_desk_root "$HOME")}"
VERB=PLAN; [ "$APPLY" = 1 ] && VERB=DO
step() { printf '%s %-9s %s\n' "$VERB" "$1" "$2"; }

# _locked DIR: the first folder on the way to DIR, or DIR itself, that this user
# cannot enter; rc 1 = none.
_locked() {
  case "$1" in / | .) return 1 ;; esac
  _locked "$(dirname "$1")" && return 0
  [ -d "$1" ] && [ ! -x "$1" ] && echo "$1 cannot be entered by $(id -un)"
}

# _same FROM INTO: a byte-identical copy (or a link with the same target).
_same() {
  if [ -L "$1" ] || [ -L "$2" ]; then [ -L "$1" ] && [ -L "$2" ] && [ "$(readlink "$1")" = "$(readlink "$2")" ]
  else [ -f "$1" ] && [ -f "$2" ] && cmp -s "$1" "$2"; fi
}

# _merge check|plan|move FROM INTO: everything in FROM into INTO, a sub-dir in both
# the same way. A copy INTO already has is dropped, a .pokes log or a
# poke ledger (append-only rows, each with its time) appended.
# check names every other name in both, and each folder that cannot be read or
# written (rc 1); plan names every file that moves; move does it and removes
# the empty FROM. A stopped move goes on when it is run again.
_merge() {
  local f t bad=0
  for t in "$2" "$3"; do
    [ -r "$t" ] && [ -w "$t" ] && [ -x "$t" ] || { echo "$t cannot be read and written by $(id -un)"; return 1; }
  done
  for f in "$2"/* "$2"/.[!.]* "$2"/..?*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    t="$3/${f##*/}"
    if [ ! -e "$t" ] && [ ! -L "$t" ]; then
      case "$1" in
        plan) find "$f" \( ! -type d -o -empty \) -printf "PLAN file      %p -> $3/\n" ;;
        move) mv -n "$f" "$3/" || { echo "$f did not move to $3"; return 1; } ;;
      esac
    elif [ -d "$f" ] && [ -d "$t" ] && [ ! -L "$f" ] && [ ! -L "$t" ]; then
      _merge "$1" "$f" "$t" || { bad=1; [ "$1" = check ] || return 1; }
    elif _same "$f" "$t"; then
      [ "$1" != move ] || rm -f "$f" || return 1
    elif [[ "$f" == */.pokes/* || "$f" == */lifetime/poke-ledger.tsv* ]] && [ -f "$f" ] && [ -f "$t" ] && [ ! -L "$f" ] && [ ! -L "$t" ]; then
      case "$1" in
        plan) step append "$f -> $t" ;;
        move) { cat "$f" >>"$t" && rm -f "$f"; } || return 1 ;;
      esac
    else echo "$f is also in $3"; bad=1; fi
  done
  [ "$bad" = 0 ] || return 1
  [ "$1" != move ] || rmdir "$2" 2>/dev/null || { echo "$2 is not empty, it stays"; return 1; }
}

# _seat_dirs ROOT: the seat's real dirs in ROOT by name, the live one (the most
# files; a tie: OLD's, then NEW's) first. None when neither OLD nor NEW is there.
_seat_dirs() {
  local root="$1" id real n i=0 seen=" "
  [ -e "$root/$OLD" ] || [ -e "$root/$NEW" ] || return 0
  for id in "$OLD" "$NEW" $(spl_role_seat_ids "$NEW"); do
    real="$(readlink -f "$root/$id")"
    [ -d "$real" ] && [ "$(dirname "$real")" = "$(readlink -f "$root")" ] || continue
    [[ "$seen" == *" ${real##*/} "* ]] && continue
    seen+="${real##*/} "; i=$((i + 1))
    n="$(find "$real" ! -type d -printf x 2>/dev/null | wc -c || true)"
    printf '%d %d %s\n' "$n" "$i" "${real##*/}"
  done | sort -k1,1nr -k2,2n | cut -d' ' -f3
}

# _seat_preflight ROOT: what would stop the switch in ROOT, each on a line (rc 1).
_seat_preflight() {
  local root="$1" dirs i j bad=0
  _locked "$root" && return 1
  mapfile -t dirs < <(_seat_dirs "$root")
  for ((i = 0; i < ${#dirs[@]}; i++)); do
    [ -r "$root/${dirs[i]}" ] && [ -x "$root/${dirs[i]}" ] || { echo "$root/${dirs[i]} cannot be entered by $(id -un)"; bad=1; continue; }
    for ((j = 0; j < i; j++)); do _merge check "$root/${dirs[i]}" "$root/${dirs[j]}" || bad=1; done
  done
  return "$bad"
}

# _desks ENV: each desk spool dir of this box; rc 1 and the folder when one
# cannot be entered: such a desk was skipped without a word (SPL-8249).
_desks() {
  local base="$DESK_ROOT/$1/desk" d bad=0
  _locked "$base" && return 1
  [ -d "$base" ] || return 0
  [ -r "$base" ] || { echo "$base cannot be read by $(id -un)"; return 1; }
  for d in "$base"/*; do
    if _locked "$d/$BOX/spool"; then bad=1
    elif [ -d "$d/$BOX/spool" ]; then echo "$d/$BOX/spool"; fi
  done
  return "$bad"
}

# _switch ROOT: in ROOT (the spool root or one desk's spool dir) the seat's
# real dir becomes ROOT/NEW and no other id of the seat keeps an entry.
# Nothing of the seat in ROOT = nothing to do.
_switch() {
  local root="$1" live id dirs mode=plan
  [ "$APPLY" = 1 ] && mode=move
  mapfile -t dirs < <(_seat_dirs "$root")
  live="${dirs[0]:-}"
  [ -n "$live" ] || return 0
  for id in "${dirs[@]:1}"; do
    step merge "$root/$id -> $root/$live"
    _merge "$mode" "$root/$id" "$root/$live" || return 1
  done
  if [ "$live" != "$NEW" ]; then
    step move "$root/$live -> $root/$NEW"
    if [ "$APPLY" = 1 ]; then
      [ -L "$root/$NEW" ] && rm -f "$root/$NEW"
      mv -T "$root/$live" "$root/$NEW" || { echo "$root/$live did not move to $root/$NEW"; return 1; }
    fi
  fi
  local seat l t
  seat=" $(spl_role_seat_ids "$NEW" | tr '\n' ' ') "
  for id in $(spl_role_seat_ids "$NEW"); do
    [ "$id" = "$NEW" ] || [ ! -L "$root/$id" ] && continue
    step unlink "$root/$id"
    [ "$APPLY" = 1 ] && rm -f "$root/$id"
  done
  # a legacy alias (CLE-00N -> c-00N) keeps resolving: it points at NEW
  for l in "$root"/*; do
    [ -L "$l" ] || continue
    [[ "$seat" == *" ${l##*/} "* ]] && continue
    t="$(readlink "$l")"
    [[ "$seat" == *" $t "* || "$t" == "$live" ]] && [ "$t" != "$NEW" ] || continue
    step relink "$l -> $NEW"
    [ "$APPLY" = 1 ] && ln -sfn "$NEW" "$l"
  done
  return 0
}

# _desk_user: the owner of the desk root, or of the first folder on the way to it
# that this user cannot enter. Nothing = this user, no desk root, or root's folder.
_desk_user() {
  local d u
  d="$(_locked "$DESK_ROOT")" && d="${d% cannot be entered by *}" || d="$DESK_ROOT"
  u="$(stat -c %U "$d" 2>/dev/null)" || return 0
  case "$u" in root | UNKNOWN | "$(id -un)") ;; *) echo "$u" ;; esac
}

# _desks_as USER check|switch: the desk steps of this same call, as USER.
_desks_as() {
  local as flag=()
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  [ "$APPLY" = 1 ] && flag=(--apply)
  "${as[@]}" "$1" env HOME="$(getent passwd "$1" | cut -d: -f6)" SPOOL_ROOT="$R" SPOOL_TEST="${SPOOL_TEST:-}" \
    DESK_STATE_ROOT="$DESK_ROOT" SPOOL_DESK_BOX="$BOX" \
    bash "$_here/role-seat-switch.sh" "${flag[@]}" --desks-only "$2" --desk-envs "$DESK_ENVS" "$OLD" "$NEW" </dev/null 2>&1
}

# _desks_check: DESKS = the desks to switch; each thing in the way is a FAIL line (rc 1).
_desks_check() {
  local env d why bad=0
  for env in $DESK_ENVS; do
    why="$(_desks "$env")" || { echo "FAIL     desk $env: $why (nothing moved)" >&2; bad=1; continue; }
    while IFS= read -r d; do [ -z "$d" ] || DESKS+=("$d"); done <<<"$why"
  done
  for d in "${DESKS[@]}"; do
    why="$(_seat_preflight "$d")" || { echo "FAIL     $d: $why (nothing moved)" >&2; bad=1; }
  done
  return "$bad"
}

_desks_switch() {
  local d why bad=0
  for d in "${DESKS[@]}"; do
    why="$(_switch "$d")" || { echo "FAIL     desk $d: $why" >&2; bad=1; continue; }
    [ -z "$why" ] || printf '%s\n' "$why"
  done
  return "$bad"
}

rc=0; DESKS=(); DESK_AS=""
for env in $DESK_ENVS; do
  [[ "$env" =~ ^(dev|prd)$ ]] || { echo "role-seat-switch: --desk-envs takes dev / prd, got: $env" >&2; exit 2; }
done
if [ -n "$DESKS_ONLY" ]; then
  _desks_check || exit 1
  [ "$DESKS_ONLY" = check ] || _desks_switch || exit 1
  exit 0
fi
[ -z "$DESK_ENVS" ] || DESK_AS="$(_desk_user)"
if [ -z "$DESK_AS" ]; then _desks_check || rc=1
elif ! why="$(_desks_as "$DESK_AS" check)"; then
  grep '^FAIL' <<<"$why" >&2 || echo "FAIL     desks: $DESK_ROOT is $DESK_AS's and this user cannot act as $DESK_AS: $why (nothing moved)" >&2
  rc=1
fi
why="$(_seat_preflight "$R")" || { echo "FAIL     $R: $why (nothing moved)" >&2; rc=1; }
[ "$rc" = 0 ] || exit 1
why="$(_switch "$R")" || { echo "FAIL     spool: $why" >&2; exit 1; }
[ -n "$why" ] && printf '%s\n' "$why"

if [ -r "$R/registry.tsv" ] && awk -F'\t' -v id="$OLD" '{ k = $1; sub(/@.*/, "", k) } k == id { f = 1 } END { exit !f }' "$R/registry.tsv"; then
  step registry "registry.tsv column 1 $OLD -> $NEW"
  if [ "$APPLY" = 1 ]; then
    (
      flock -w 30 9 || { echo "role-seat-switch: registry.tsv.lock stayed locked" >&2; exit 1; }
      body="$(awk -F'\t' -v OFS='\t' -v id="$OLD" -v nw="$NEW" '{ k = $1; s = ""; if (k ~ /@/) { s = substr(k, index(k, "@")); sub(/@.*/, "", k) } if (k == id) $1 = nw s; print }' "$R/registry.tsv")"
      printf '%s\n' "$body" >"$R/registry.tsv"
    ) 9>>"$R/registry.tsv.lock" || rc=1
  fi
fi

if [ -e "$R/agents/$OLD.json" ] && [ ! -e "$R/agents/$NEW.json" ]; then
  step identity "agents/$OLD.json -> agents/$NEW.json"
  [ "$APPLY" = 1 ] && { python3 "$_here/agent-identity.py" --dir "$R/agents" rename "$OLD" "$NEW" >/dev/null ||
    { echo "WARN     identity record not renamed (agent-identity.py rename)" >&2; rc=1; }; }
fi

if [ -z "$DESK_AS" ]; then _desks_switch || rc=1
else
  why="$(_desks_as "$DESK_AS" switch)" || rc=1
  [ -z "$why" ] || printf '%s\n' "$why"
fi
what=planned; [ "$APPLY" = 1 ] && what=switched
echo "role-seat-switch: $OLD -> $NEW $what (desks: ${DESK_ENVS:-none})"
exit "$rc"
