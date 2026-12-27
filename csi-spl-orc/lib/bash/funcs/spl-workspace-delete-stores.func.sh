#!/bin/bash
#------------------------------------------------------------------------------
# spec 203 row B6: the stores of ONE workspace that live outside Postgres and
# GCS, each as a check or erase step the full deletion (do_spl_workspace_delete,
# row B7) and do_spl_box_workspace_teardown call:
#   desks   <state root>/desk/<WS> on this box, its sidecars stopped first
# Every step refuses a protected workspace, plans only with DRY_RUN=1 (the
# default) and is safe to run again. A thing that cannot be read is refused,
# never taken as absent.
#------------------------------------------------------------------------------

# spl_wdel_refuse_protected <tenant>: rc 0 when the workspace may be deleted.
# The static list has no override (spec 203 3.3); the apex tenant is read from
# the resolved cnf when one is loaded.
spl_wdel_refuse_protected() {
  local apex=""
  spl_require_tenant_slug "${1:-}" || return 1
  [[ -z "${SPL_CNF:-}" || ! -r "${SPL_CNF:-}" ]] ||
    apex="$(yq -r '.env.steps."019-firebase-static-site".wui_default_tenant // ""' "$SPL_CNF")" ||
    { do_log "FATAL cannot read the apex workspace from $SPL_CNF"; return 1; }
  case "$1" in
    t1|csitea|system|"$apex") do_log "FATAL workspace '$1' is protected: it is never deleted"; return 2 ;;
  esac
}

# spl_wdel_as <user> <cmd...>: runs cmd as that user, directly when it is us.
spl_wdel_as() {
  local u="$1"; shift
  if [[ "$u" == "$(id -un)" ]]; then "$@"; else sudo -n -u "$u" -- "$@"; fi
}

# spl_wdel_desk_dirs <tenant> -> "<user>\t<state root>\t<dir>" per desk dir of
# the workspace on this box, over every root of spl_desk_roots; .wdel-<WS> is
# one an earlier run had set aside. rc 1 when a root cannot be read.
spl_wdel_desk_dirs() {
  local t="$1" u r d roots
  roots="$(spl_desk_roots)" || return 1
  while IFS=$'\t' read -r u r; do
    [[ -n "$r" ]] || continue
    spl_wdel_as "$u" true 2>/dev/null </dev/null ||
      { do_log "FATAL cannot read $u's desk root $r (no sudo -n -u $u): its desks of '$t' are unknown" >&2; return 1; }
    for d in "$r/desk/.wdel-$t" "$r/desk/$t"; do
      # shellcheck disable=SC2016 # $1 is the inner shell's
      spl_wdel_as "$u" sh -c '[ -e "$1" ] || [ -L "$1" ]' _ "$d" </dev/null && printf '%s\t%s\t%s\n' "$u" "$r" "$d"
    done
  done <<<"$roots"
  return 0
}

# spl_wdel_desk_left <tenant>: the verify step. rc 0 when no desk dir of the
# workspace is left on this box, else 3 with one line per leftover.
spl_wdel_desk_left() {
  local rows u r d
  rows="$(spl_wdel_desk_dirs "$1")" || return 1
  [[ -n "$rows" ]] || { do_log "OK no desk dir of '$1' on this box (${ENV:-})"; return 0; }
  while IFS=$'\t' read -r u r d; do do_log "FATAL leftover desk dir of '$1': $d (owner $u)"; done <<<"$rows"
  return 3
}

# spl_wdel_desk_boxes <user> <dir> -> the desk box ids under a desk dir.
spl_wdel_desk_boxes() {
  spl_wdel_as "$1" find "$2" -mindepth 2 -maxdepth 2 -type d -name spool </dev/null |
    awk -F/ '{ print $(NF - 1) }' | sort
}

# spl_wdel_desk_live <user> <dir>: rc 0 when a hub-run sidecar whose pid file
# is under the dir still runs.
spl_wdel_desk_live() {
  local p
  # shellcheck disable=SC2016 # expanded by the inner shell
  while read -r p; do
    [[ "$p" =~ ^[0-9]+$ ]] && tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep ' hub-run' >/dev/null && return 0
  done < <(spl_wdel_as "$1" sh -c 'cat "$1"/*/spool/.hub/hub-run.pid 2>/dev/null' _ "$2" </dev/null)
  return 1
}

# spl_wdel_desk_stop <tenant> <user> <root> <dir>: do_spl_desk_down DESK_ALL=1
# for every desk box under the dir, as the user the root belongs to.
spl_wdel_desk_stop() {
  local t="$1" u="$2" r="$3" d="$4" b h rc=0
  h="$(getent passwd "$u" | cut -d: -f6)"
  while read -r b; do
    [[ -n "$b" ]] || continue
    if [[ "$u" == "$(id -un)" ]]; then
      ( SPL_STATE_DIR="$r" TENANT_ID="$t" DESK_BOX="$b" DESK_AGENT="" DESK_ALL=1 DRY_RUN=0 do_spl_desk_down ) </dev/null || rc=1
    else
      ( cd "$PROJ_PATH" && sudo -n -u "$u" env HOME="$h" ENV="$ENV" SPL_STATE_DIR="$r" TENANT_ID="$t" DESK_BOX="$b" \
          DESK_ALL=1 DRY_RUN=0 ./run -a do_spl_desk_down ) </dev/null || rc=1
    fi
  done < <(spl_wdel_desk_boxes "$u" "$d")
  return "$rc"
}

# spl_wdel_desk_down <tenant>: stops the workspace's sidecars on this box and
# removes its desk dirs. The dir is renamed to .wdel-<WS> first, which hides it
# from the reconcile cron's glob; a sidecar the cron restarted in between is
# stopped by a second round.
spl_wdel_desk_down() {
  local t="$1" rows u r d hid i dry=1
  spl_wdel_refuse_protected "$t" || return 1
  if spl_dry_run; then :; else i=$?; [[ $i -eq 1 ]] || return 1; dry=0; fi
  rows="$(spl_wdel_desk_dirs "$t")" || return 1
  [[ -n "$rows" ]] || { do_log "OK no desk dir of '$t' on this box ($ENV)"; return 0; }
  while IFS=$'\t' read -r u r d <&8; do
    spl_wdel_as "$u" test ! -L "$d" </dev/null || { do_log "FATAL $d is a symlink: refusing to follow it"; return 1; }
    if (( dry )); then
      do_log "INFO DRY_RUN would stop the sidecar(s) of $(spl_wdel_desk_boxes "$u" "$d" | paste -sd' ') and remove $d (owner $u)"; continue
    fi
    hid="$r/desk/.wdel-$t"
    for i in 1 2 3; do
      if [[ "$d" != "$hid" ]]; then
        spl_wdel_desk_stop "$t" "$u" "$r" "$d" || { do_log "FATAL a sidecar of '$t' under $d did not stop; nothing removed"; return 1; }
        spl_wdel_as "$u" mv -T -- "$d" "$hid" </dev/null || { do_log "FATAL cannot rename $d"; return 1; }
      fi
      spl_wdel_desk_live "$u" "$hid" || break
      (( i < 3 )) || { do_log "FATAL a sidecar of '$t' keeps running from $hid; not removed"; return 1; }
      d="$r/desk/$t"
      spl_wdel_as "$u" mv -T -- "$hid" "$d" </dev/null || { do_log "FATAL a sidecar of '$t' runs from $hid and $d is taken"; return 1; }
    done
    spl_wdel_as "$u" rm -rf --one-file-system -- "$hid" </dev/null
    do_log "OK removed the desk dir $r/desk/$t (owner $u)"
  done 8<<<"$rows"
  (( dry )) || spl_wdel_desk_left "$t"
}
