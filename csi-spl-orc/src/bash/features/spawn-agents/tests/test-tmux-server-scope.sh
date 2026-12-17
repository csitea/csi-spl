#!/usr/bin/env bash
# SPL-8342: the box's fleet tmux server never starts inside a lane's scope
# (lib/tmux-server-scope.inc.sh). Hermetic: tmux, systemd-run, loginctl and
# sudo are stubs on PATH, /proc is a fake tree; no server or scope is made.
# The tmux stub logs each call with the scope it ran in: scoped | bare.
#   S1 no server: the start runs in its own scope, as the socket owner
#   S2 a server answers, or hangs: a plain client call, no scope
#   S3 no scope can be made (no systemd-run, no linger, a refused probe):
#      inside a lane REFUSED, 75, nothing started; outside one, plain + WARN
#   S4 the lane scope pattern: its neighbours are no lane scope
#   S5 every caller, run from inside a lane: sessions-boot.sh, the boot
#      restore, the identity restore and the watchdog's boot pass start the
#      server scoped, and start none when no scope can be made
#   S6 no other file starts a server on the fleet socket
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
BIN="$T_TMP/bin"; LOG="$T_TMP/calls"; P="$T_TMP/proc"; UP="$T_TMP/up"; ME="$(id -un)"; MY_UID="$(id -u)"
mkdir -p "$BIN" "$P/self"; : > "$LOG"
LANE="/user.slice/user-9.slice/user@9.service/spl.slice/spl-lanes.slice/spl-lane-g-167-1240358.scope"
cat > "$BIN/tmux" <<STUB
#!/usr/bin/env bash
case " \$* " in
  *" new-session "*) echo "new-session \${STUB_SCOPED:-bare} via=\${STUB_VIA:-direct} \$*" >> "$LOG"; touch "$UP" ;;
  *" new-window "*) [ -e "$UP" ] && echo %77 ;;
  *" list-sessions "*|*" has-session "*) [ -e "$T_TMP/hang" ] && exec sleep 30; [ -e "$UP" ] ;;
esac
STUB
cat > "$BIN/systemd-run" <<STUB
#!/usr/bin/env bash
echo "systemd-run rt=\$XDG_RUNTIME_DIR via=\${STUB_VIA:-direct} \$*" >> "$LOG"
[ -e "$T_TMP/refuse" ] && exit 1
while [ "\$#" -gt 0 ] && [ "\$1" != -- ]; do shift; done
shift; STUB_SCOPED=scoped exec "\$@"
STUB
cat > "$BIN/loginctl" <<STUB
#!/usr/bin/env bash
[ -e "$T_TMP/nolinger" ] && echo Linger=no || echo Linger=yes
STUB
cat > "$BIN/sudo" <<'STUB'
#!/usr/bin/env bash
[ "$1" = -n ] && shift
[ "$1" = -u ] || exit 1
export STUB_VIA="sudo:$2"; shift 2
exec "$@"
STUB
chmod +x "$BIN"/*
export PATH="$BIN:$PATH" TMUX_SCOPE_PROC="$P" TMUX_SCOPE_TIMEOUT=1
reset() { rm -f "$UP" "$T_TMP/hang" "$T_TMP/refuse" "$T_TMP/nolinger"; : > "$LOG"; echo "0::${1:-$LANE}" > "$P/self/cgroup"; }
starts() { grep '^new-session ' "$LOG" | cut -d' ' -f2 | tr '\n' ' '; }
# shellcheck source=../lib/tmux-server-scope.inc.sh
lib() { . "$T_FEAT/lib/tmux-server-scope.inc.sh"; }
start() {  # [HOP...]
  (lib; tmux_server_new_session "$@" -- tmux -u -S /x/sock -- new-session -d -s main; rc=$?; echo "rc=$rc note=$TMUX_SERVER_NOTE") 2>&1
}

# --- S1 ---------------------------------------------------------------------------
reset
out="$(start)"
eq "S1: from inside a lane: started once, in its own scope" "scoped " "$(starts)"
has "S1: ... rc 0, with a note" "rc=0 note=tmux server started in its own scope spl-tmux-" "$out"
has "S1: ... by the owner's manager" "systemd-run rt=/run/user/$MY_UID via=direct --user --scope --quiet --collect --slice=spl-tmux.slice --unit=spl-tmux-" "$(cat "$LOG")"
hasnt "S1: ... with no lane slice" "spl-lanes.slice" "$(cat "$LOG")"
reset; start sudo -n -u "$ME" >/dev/null
has "S1: the hop runs systemd-run and tmux as the socket owner" "new-session scoped via=sudo:$ME -u -S /x/sock new-session -d -s main" "$(cat "$LOG")"

# --- S2 ---------------------------------------------------------------------------
reset; touch "$UP"; out="$(start)"
eq "S2: a server answers: a plain client" "bare " "$(starts)"
has "S2: ... and no note" "rc=0 note=" "$out"
hasnt "S2: ... and no scope" "systemd-run" "$(cat "$LOG")"
reset; touch "$T_TMP/hang"; start >/dev/null
hasnt "S2: a hung server exists: no scope" "systemd-run" "$(cat "$LOG")"

# --- S3 ---------------------------------------------------------------------------
NOSD="$T_TMP/nosd"; mkdir -p "$NOSD"
for c in bash env id timeout tmux loginctl cut grep sleep touch; do ln -sf "$(command -v "$c")" "$NOSD/$c"; done
for why in refuse nolinger nosystemd; do
  for cg in "$LANE" /system.slice/cron.service; do
    reset "$cg"; path="$PATH"
    if [ "$why" = nosystemd ]; then path="$NOSD"; else touch "$T_TMP/$why"; fi
    out="$(PATH="$path" start)"
    if [ "$cg" = "$LANE" ]; then
      eq "S3: $why inside a lane: nothing started" "" "$(starts)"
      has "S3: ... refused, 75, naming the scope" "rc=75 note=REFUSED: no tmux server started from inside the lane scope $LANE" "$out"
    else
      eq "S3: $why from cron: the plain start" "bare " "$(starts)"
      has "S3: ... with a WARN" "rc=0 note=WARN tmux server started in the caller's cgroup" "$out"
    fi
  done
done

# --- S4 ---------------------------------------------------------------------------
in_lane() { reset "$1"; (lib; tmux_server_lane_scope self >/dev/null) && echo yes || echo no; }
eq "S4: a lane scope" yes "$(in_lane "$LANE")"
eq "S4: a cgroup below a lane scope" yes "$(in_lane "$LANE/sub")"
for cg in /system.slice/cron.service /a/spl-tmux.slice/spl-tmux-1-2.scope /a/spl-lanes.slice /a/spl-lane-x.service \
  /a/xspl-lane-c-1-2.scope /a/spl-lane-c-1-2.scopes /system.slice/spl-tmux-main.scope /; do
  eq "S4: $cg is none" no "$(in_lane "$cg")"
done
rm -f "$P/self/cgroup"
eq "S4: an unreadable cgroup is none" no "$( (lib; tmux_server_lane_scope self) && echo yes || echo no)"

# --- S5 ---------------------------------------------------------------------------
ORC="$T_REPO/csi-spl-orc"; SOCK="$T_TMP/s/default"; mkdir -p "$T_TMP/s" "$T_TMP/home"; chmod 700 "$T_TMP/s"
sessions_boot() {
  env HOME="$T_TMP/home" BOX_SESSIONS_DIR="$T_TMP/bs" BOX_SESSIONS_TMUX_SOCKET="$SOCK" BOX_SESSIONS_SOCKET_WAIT=1 BOX_SESSIONS_LOCK_WAIT=1 \
    BOX_SESSIONS_VERIFY_SEC=0 BOX_SESSIONS_AGENT_RESTORE_CMD="" bash "$ORC/src/bash/features/box-sessions/scripts/sessions-boot.sh" --foreground
}
boot_restore() {
  env PROJ_PATH="$ORC" SPOOL_TMUX_SOCKET="$SOCK" SPOOL_BOX_USER="$ME" SPOOL_AGENT_USER="$ME" DRY_RUN=0 BOOT_RESTORE_WAIT_SEC=0 bash -c '
    do_log() { echo "$*"; }; do_spl_agent_identity_restore() { :; }
    source "$PROJ_PATH/src/bash/run/spl-agent-boot-restore.func.sh"; do_spl_agent_boot_restore'
}
identity_restore() {
  env PROJ_PATH="$ORC" SPOOL_TMUX_SOCKET="$SOCK" bash -c '
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh"
    source "$PROJ_PATH/src/bash/run/spl-agent-identity-restore.func.sh"; _ai_restore_window main w "" true'
}
watchdog_boot() {
  env PROJ_PATH="$ORC" ROTATE_TMUX="$BIN/tmux" DRY_RUN=0 bash -c '
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"; spl_wd_log() { echo "$*"; }; spl_wd_boot_tmux AT'
}
for caller in sessions_boot boot_restore identity_restore watchdog_boot; do
  reset; out="$($caller 2>&1)"
  eq "S5: $caller in a lane: the server starts in its own scope" "scoped " "$(starts)"
  reset; touch "$T_TMP/refuse"; out="$($caller 2>&1)"
  eq "S5: $caller in a lane, no scope to be had: no server" "" "$(starts)"
  has "S5: ... and says why" "REFUSED: no tmux server started from inside the lane scope" "$out"
done

# --- S6 ---------------------------------------------------------------------------
# a direct `tmux ... new-session` outside the library: each one listed here is
# on a private socket of its own (-L / a temp socket), never the fleet's
direct="$(cd "$T_REPO" && grep -rnE '^[^#]*(tmux|TMUX_BIN[^ ]*|SPOOL_TM\[@\][^ ]*) .*(new-session|start-server)' --include=*.sh csi-spl-orc/src csi-spl-utl/src |
  grep -vE '/tests/|:[0-9]+: *(do_log|tmux_unhang_log) |DRY_RUN would' | grep -vE 'tmux_server_new_session|tmux -L "\$SPL_WCS_SOCKET"|spool-strip-resize-proof\.sh' || true)"
eq "S6: no other direct start of a server" "" "$direct"
t_done
