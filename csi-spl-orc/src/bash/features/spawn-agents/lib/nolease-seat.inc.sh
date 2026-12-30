# shellcheck shell=bash
# nolease-seat.inc.sh - the ONE seat that answers a person's channel post from
# a hub that has no dispatch lease here (SPL-5029, spec 158 section 10.7).
#
# <fleet root>/dispatch/lease is the lease of ONE hub, lease.conf LEASE_ENV's.
# A post from another hub (a dev workspace, LEASE_ENV=prd) reached all three
# role seats, each read that file, found itself on standby and stayed silent.
# For such a post the notifier picks the seat: 003, then 002, then 001, the
# first that is seated in the workspace and live here. With more than one box
# in the workspace only the lowest box id with a dispatcher seat answers.
#
# The pick is kept per topic in <dispatch dir>/nolease-seat/<topic>, "<seat>
# <msg id>", so every seat's delivery of one post reads the same pick, and
# do_spl_desk_reply and do_spl_take (spl-desk-lease-gate.func.sh) let that
# seat, and not the holder of the other hub's lease, reply first. A live row on the post's own
# hub needs no read here: that hub routes the post to its holder's box alone
# (role_group.go); a stale row it ignores, as this rule does.
#
# Sourced by spool-notify.sh after spool-env, spool-notify and
# spool-poke-queue; the gate sources it for spool_nolease_holder alone.

# spool_nolease_foreign DISPATCH_DIR ENV: 0 when ENV's hub is not the one the
# lease files here are for. No LEASE_ENV (one machine, no fleet): never.
spool_nolease_foreign() {
  local lenv
  lenv="$(sed -n 's/^LEASE_ENV=//p' "$1/lease.conf" 2>/dev/null | tail -n 1)"
  [ -n "$lenv" ] && [ -n "${2:-}" ] && [ "$2" != "$lenv" ]
}

# spool_nolease_holder DISPATCH_DIR ENV TOPIC: print the picked seat of TOPIC;
# 1 when the lease files decide (LEASE_ENV's hub, or no pick for the topic).
spool_nolease_holder() {
  local seat=""
  spool_nolease_foreign "$1" "${2:-}" && [ -r "$1/nolease-seat/${3:-}" ] || return 1
  read -r seat _ <"$1/nolease-seat/$3"
  [ -n "$seat" ] && printf '%s' "$seat"
}

# 0 when SEAT is seated in this desk, not muted, and its pane runs an agent.
_spool_nolease_live() {  # SEAT
  local _nlp=""  # not p: spool_pane_of_var has a local p of its own
  [ -n "${1:-}" ] && [ -d "$SPOOL_ROOT/$1" ] && ! spool_poke_muted "$1" || return 1
  spool_pane_of_var _nlp "$1"
  [ -n "$_nlp" ] && ! spool_notify_pane_dead "$1" "$_nlp" >/dev/null
}

# Print the answering seat: a seat id, or role-seat@<box> when another box of
# the workspace answers. A seat the lease loop calls not able (able.<id>, a
# usage limit) is taken only when no able one is live. 1: nobody, or a roster
# that cannot be read (another box may answer: never two answers).
_spool_nolease_pick() {  # DISPATCH_DIR BOX
  local first n s able any=""
  first="$(jq -r --arg rx "^${SPL_ROLE_SEAT_RX}\$" 'to_entries | map(.value |= map(select(test($rx))) | select(.value != []))
    | sort_by((any(.value[]; endswith("1") | not) | not), .key) | .[0].key // empty' \
    "$SPOOL_ROOT/.hub/roster.json" 2>/dev/null)"
  [ -n "$first" ] || return 1
  [ "$first" = "$2" ] || { printf 'role-seat@%s' "$first"; return 0; }
  for n in 3 2 1; do
    s="$(LEASE_DIR="$1" spl_role_seat "$n")" && _spool_nolease_live "$s" || continue
    able=""; [ -r "$1/able.$s" ] && read -r able <"$1/able.$s"
    case "$able" in ''|able) printf '%s' "$s"; return 0 ;; esac
    any="${any:-$s}"
  done
  [ -n "$any" ] && printf '%s' "$any"
}

# Print the kept pick of TOPIC, or make one. One post, one pick: a pick made
# for MSGID stands; a later post keeps the topic's seat while it is live. No
# seat proven is kept too (role-seat@unproven): nobody replies first then.
_spool_nolease_seat() {  # DISPATCH_DIR BOX TOPIC MSGID
  local dir="$1/nolease-seat" f="$1/nolease-seat/$3"
  mkdir -p "$dir" 2>/dev/null
  ( local seat="" mid=""
    flock -w 10 8 || exit 1
    [ -r "$f" ] && read -r seat mid <"$f"
    if [ "$mid" != "$4" ]; then
      _spool_nolease_live "$seat" || seat="$(_spool_nolease_pick "$1" "$2")" || seat=role-seat@unproven
      printf '%s %s\n' "$seat" "$4" >"$f" || exit 1
      find "$dir" -type f -mtime +7 -delete 2>/dev/null
    fi
    printf '%s' "$seat"
  ) 8>>"$1/nolease-seat.lock" 2>/dev/null
}

# 0 when TO is the seat that answers this post; VAR is then the line put in
# front of the post in its prompt. 1 for everything else: LEASE_ENV's hub, a
# DM, a hub notice, a test workspace, a post that names a person or an agent.
spool_nolease_told() {  # VAR TO FROM TASK MSGID BODY
  local __nv="$1" to="$2" from="$3" task="$4" msgid="$5" d env ws seat
  local uuid='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' test_ws='(^|[-_])(e2e|test|proof)([-_]|$)'
  [[ "$from" =~ ^HUM-[0-9]+$ && "$task" =~ $uuid && -n "$msgid" ]] && spl_is_role_seat "$to" || return 1
  [[ "${SPOOL_ROOT%/}" =~ /([a-z]+)/desk/([^/]+)/([^/]+)/spool$ ]] || return 1
  env="${BASH_REMATCH[1]}" ws="${BASH_REMATCH[2]}"
  local box="${SPOOL_BOX_ID:-${BASH_REMATCH[3]}}"
  spool_notify_dispatch_dir_var d
  spool_nolease_foreign "$d" "$env" && [[ ! "$ws" =~ $test_ws ]] || return 1
  [[ ! "${6:-}" =~ (^|[^A-Za-z0-9_-])@([acgmoqu]-[0-9]{3}|HUM-[0-9]+) ]] || return 1
  spool_notify_direct_state "$to" "$msgid"
  [ "$?" = 1 ] && [[ "$SPOOL_NOTIFY_ENV_TO" = ALL-0 && "$SPOOL_NOTIFY_ENV_HUB" = 0 ]] || return 1
  seat="$(_spool_nolease_seat "$d" "$box" "$task" "$msgid")"
  case "$seat" in
    "$to") ;;
    ''|*@unproven) echo "poke: no lease on the ${env} hub and no answering seat proven for ${task} (roster or role seats): ${to} is not told to answer"; return 1 ;;
    *) return 1 ;;
  esac
  printf -v "$__nv" '%s' "[YOU answer this post, also on standby: the ${env} hub has no dispatch lease and ${to} is its one answering seat (SPL-5029). Take it and answer now, do_spl_take and do_spl_desk_reply with ENV=${env} TENANT_ID=${ws} DESK_TO=${from} DESK_TASK=${task}] "
}
