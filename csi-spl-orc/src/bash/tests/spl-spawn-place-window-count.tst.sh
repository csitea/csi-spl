#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9983: the placer counts the agent windows on the box's one tmux
#          server (SPOOL_TMUX_SOCKET, as the box user), also when its own user
#          is another one. tmux and sudo are stubs: the server answers only the
#          box user on its own socket, as tmux does.
#   1. another user, 3 agent windows (one box-tagged) and 2 others -> 3
#   2. SPOOL_TMUX_SOCKET unset -> the box user's default socket, never the caller's
#   3. the box user itself -> 3, no sudo
#   4. CONTROL a missing server, or a refused sudo: still a hold, never 0
#      windows; the line names the socket and both users
#   5. a server with no agent window -> 0; 40 windows -> the ceiling holds
# RED control: on origin/master 1, 2, 3, 5 say "could not be counted" and 4
# names no socket.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
me="$(id -un)"; other=nobody
mkdir -p "$T/spool" "$T/bin"
cat >"$T/bin/tmux" <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case "$1" in -S) sock="$2"; shift 2 ;; -u) shift ;; *) break ;; esac; done
[ "$sock" = "$SRV_SOCK" ] && [ "${AS_USER:-$(id -un)}" = "$SRV_USER" ] || { echo "error connecting to $sock" >&2; exit 1; }
[ "$1" = list-windows ] && cat "$T/names"
STUB
cat >"$T/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$T/sudo.log"
[ -z "${SUDO_REFUSED:-}" ] && [ "$1 $2" = "-n -u" ] || exit 1
export AS_USER="$3"; shift 3; exec "$@"
STUB
chmod +x "$T/bin/tmux" "$T/bin/sudo"
printf '%s\n' c-101 'box-a: a-102 a title' CLE-77 bash 'notes c-103' >"$T/names"

# room BOX_USER SRV_SOCK [env...]: what the room check says (env -i: a lane's
# seat variables name the live server)
room() {
  local u="$1" srv="$2"; shift 2; : >"$T/sudo.log"
  env -i HOME="$T" SPOOL_TEST=1 PATH="$T/bin:$PATH" T="$T" SPOOL_ROOT="$T/spool" SPOOL_BOX_USER="$u" SRV_USER="$u" SRV_SOCK="$srv" \
    PROJ_PATH="$PROJ_ROOT" ASKS_BOX=box-a "$@" bash -c '
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_gap_hold() { return 1; }
    spl_spawn_place_pick() { echo "box-a reason=idle"; }
    spl_spawn_place_no_room && echo " HOLD" || echo "ROOM $SPAWN_PLACE_ROOM"' _ "$PROJ_ROOT" 2>&1
}
is() {  # NAME WANT GOT
  if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1: got '$3', want '$2'"; fi
}
S="$T/box.sock"
three="ROOM windows 3/40, load pick box-a reason=idle"

is "1 the placer's user is not the box user: 3 windows" "$three" "$(room "$other" "$S" SPOOL_TMUX_SOCKET="$S")"
is "2 no SPOOL_TMUX_SOCKET: the box user's default socket" "$three" \
  "$(room "$other" "/tmp/tmux-$(id -u "$other")/default" SPOOL_TEST=0)"
is "3 the box user itself: 3 windows" "$three" "$(room "$me" "$S" SPOOL_TMUX_SOCKET="$S")"
is "3 the box user itself: no sudo" "" "$(cat "$T/sudo.log")"
held="the agent windows could not be counted (tmux server $S of $other, asked by $me) HOLD"
is "4 CONTROL a missing server holds and is named" "$held" "$(room "$other" "$T/none.sock" SPOOL_TMUX_SOCKET="$S")"
is "4 CONTROL a refused sudo holds and is named" "$held" "$(room "$other" "$S" SPOOL_TMUX_SOCKET="$S" SUDO_REFUSED=1)"
echo bash >"$T/names"
is "5 no agent window: 0" "ROOM windows 0/40, load pick box-a reason=idle" "$(room "$other" "$S" SPOOL_TMUX_SOCKET="$S")"
printf 'c-%s\n' {101..140} >"$T/names"
is "5 40 windows: the ceiling holds" "agent windows 40 >= the ceiling 40 HOLD" "$(room "$other" "$S" SPOOL_TMUX_SOCKET="$S")"

echo "fails=$fails"
[[ $fails -eq 0 ]]
