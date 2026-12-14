#!/usr/bin/env bash
# test-box-sessions.sh — save then restore on a PRIVATE tmux socket and a
# PRIVATE state dir (spec 069 lane Y2). Never touches the box's tmux server,
# its crontab or its state dir. The agent restore is a stub that plays
# do_spl_agent_boot_restore: it opens the seat's window, or (the failing
# control) opens nothing.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$HERE/../scripts" && pwd)"

T_PASS=0; T_FAIL=0
ok()  { T_PASS=$((T_PASS + 1)); echo "ok   - $*"; }
nok() { T_FAIL=$((T_FAIL + 1)); echo "FAIL - $*"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1 (want '$2', got '$3')"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) nok "$1 (missing '$2')" ;; esac; }
hasnt() { case "$3" in *"$2"*) nok "$1 (unexpected '$2')" ;; *) ok "$1" ;; esac; }

command -v tmux >/dev/null || { echo "SKIP - no tmux"; exit 0; }
unset TMUX TMUX_PANE SPOOL_TMUX_SOCKET BOX_SESSIONS_AGENT_RESTORE_CMD
T="$(mktemp -d)"
SOCK_DIR="$T/sock"; SOCK="$SOCK_DIR/default"
export BOX_SESSIONS_DIR="$T/state" BOX_SESSIONS_TMUX_SOCKET="$SOCK" HOME="$T/home"
export SPOOL_ROOT="$T/spool"; mkdir -p "$SPOOL_ROOT"   # the boot reads its registry
export BOX_SESSIONS_SOCKET_WAIT=2 BOX_SESSIONS_LOCK_WAIT=2 BOX_SESSIONS_VERIFY_SEC=0
mkdir -p "$HOME" "$T/notes" "$T/logs" "$SOCK_DIR"; chmod 700 "$SOCK_DIR"
tm() { tmux -u -S "$SOCK" "$@"; }
cleanup() { tm kill-server 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

windows() { tm list-windows -a -F '#{session_name}:#{window_name}' 2>/dev/null | sort | tr '\n' ' '; }
# The stub agent restore: opens a window carrying the seat's id, as the
# identity restore does ("<id>@<tag> <title>"), running something.
STUB_OK="tmux -u -S '$SOCK' new-window -d -t '=main:' -n 'c-901@box lane' \"bash -c 'sleep 300; :'\""

# ── 1. a workspace: two sessions, a live seat, an exited seat, shells ─────
tm new-session -d -s main -n notes -c "$T/notes"
tm new-window -d -t '=main:' -n 'c-901@box lane' "bash -c 'sleep 300; :'"
tm new-window -d -t '=main:' -n 'c-902@box gone' -c "$T/notes"
tm new-session -d -s work -n logs -c "$T/logs"
sleep 1
out="$(BOX_SESSIONS_SAVE_GRACE_SEC=0 bash "$SCRIPTS/save-sessions.sh" --stdout)"; rv=$?
eq "save exits 0" 0 "$rv"
has "save counts the seats" "4 windows (1 agent seats, 1 exited)" "$out"
st="$(cat "$BOX_SESSIONS_DIR/state.tsv")"
has "state: the live seat is an agent row" $'c-901@box lane\t' "$st"
has "state: c-901 kind agent" $'\tagent\tc-901' "$st"
has "state: c-902 at a bare prompt is exited" $'\texited\tc-902' "$st"
has "state: the shell keeps its cwd" $'main\t0\tnotes\t'"$T/notes"$'\t' "$st"
has "state: the second session" $'work\t0\tlogs\t'"$T/logs" "$st"
eq "one archive snapshot" 1 "$(ls "$BOX_SESSIONS_DIR"/archive/state.*.tsv | wc -l)"

# ── 2. it never clobbers a good state ──────────────────────────────────────
tm kill-server; sleep 0.3
before="$(md5sum < "$BOX_SESSIONS_DIR/state.tsv")"
out="$(bash "$SCRIPTS/save-sessions.sh" --stdout)"
has "no server: previous state kept" "previous state kept" "$out"
tm new-session -d -s main -n fresh
out="$(BOX_SESSIONS_SAVE_GRACE_SEC=600 bash "$SCRIPTS/save-sessions.sh" --stdout)"
has "young server, no restore yet: state kept" "younger than 600s" "$out"
eq "state unchanged by both" "$before" "$(md5sum < "$BOX_SESSIONS_DIR/state.tsv")"
flock "$BOX_SESSIONS_DIR/.lock" sleep 1.5 & holder=$!
sleep 0.5
BOX_SESSIONS_SAVE_GRACE_SEC=0 bash "$SCRIPTS/save-sessions.sh" --stdout > "$T/locked.out"
wait "$holder"
has "lock held: save skipped" "holds the lock - skipped" "$(cat "$T/locked.out")"
eq "state unchanged under the lock" "$before" "$(md5sum < "$BOX_SESSIONS_DIR/state.tsv")"

# ── 3. reboot: socket dir gone, no server; boot brings everything back ─────
tm kill-server; sleep 0.3; rm -rf "$SOCK_DIR"
BOX_SESSIONS_VERIFY_SEC=5 BOX_SESSIONS_AGENT_RESTORE_CMD="$STUB_OK" bash "$SCRIPTS/sessions-boot.sh" --foreground > "$T/boot.out" 2>&1; rv=$?
boot="$(cat "$T/boot.out")"
eq "boot exits 0" 0 "$rv"
eq "socket dir recreated 0700" 700 "$(stat -c %a "$SOCK_DIR" 2>/dev/null)"
w="$(windows)"
has "main:notes back" "main:notes " "$w"
has "work:logs back" "work:logs " "$w"
has "the seat is back" "main:c-901@box lane" "$w"
hasnt "the exited seat stays gone" "c-902" "$w"
hasnt "the placeholder is gone" "box-sessions-placeholder" "$w"
eq "notes window in its saved cwd" "$T/notes" "$(tm display -p -t '=main:notes' '#{pane_current_path}')"
has "verify line" "verify: 2 shell windows and 1 agent seats present" "$boot"
[ -e "$BOX_SESSIONS_DIR/boot-FAILED" ] && nok "no failure marker after a good boot" || ok "no failure marker after a good boot"
srv="$(tm display -p '#{pid} #{start_time}')"
[ -e "$BOX_SESSIONS_DIR/.restored.${srv%% *}.${srv##* }" ] && ok "restored stamp for this server" || nok "restored stamp for this server"
out="$(BOX_SESSIONS_SAVE_GRACE_SEC=600 bash "$SCRIPTS/save-sessions.sh" --stdout)"
has "after the boot the save trusts the young server" "3 windows (1 agent seats, 0 exited)" "$out"

# A second boot on a live server creates nothing twice.
BOX_SESSIONS_AGENT_RESTORE_CMD="" bash "$SCRIPTS/sessions-boot.sh" --foreground > "$T/boot2.out" 2>&1; rv=$?
eq "second boot exits 0" 0 "$rv"
eq "second boot: still 3 windows" 3 "$(tm list-windows -a | wc -l)"

# ── 4. FAILING CONTROL: the agent restore brings nothing back ──────────────
tm kill-server; sleep 0.3
cp "$BOX_SESSIONS_DIR/archive/"state.*.tsv "$T/snap.tsv" 2>/dev/null; snap="$(ls "$BOX_SESSIONS_DIR"/archive/state.*.tsv | tail -1)"
BOX_SESSIONS_AGENT_RESTORE_CMD="true" bash "$SCRIPTS/sessions-boot.sh" --foreground --state "$snap" > "$T/boot3.out" 2>&1; rv=$?
boot="$(cat "$T/boot3.out")"
eq "control: boot exits 1 when a seat is missing" 1 "$rv"
has "control: FAILED names the seat" "seat c-901;" "$boot"
has "control: marker names the seat" "seat c-901;" "$(cat "$BOX_SESSIONS_DIR/boot-FAILED" 2>/dev/null)"
has "control: the shells still came back" "main:notes " "$(windows)"

# A good boot afterwards clears the marker.
BOX_SESSIONS_VERIFY_SEC=5 BOX_SESSIONS_AGENT_RESTORE_CMD="$STUB_OK" bash "$SCRIPTS/sessions-boot.sh" --foreground --state "$snap" > /dev/null 2>&1; rv=$?
eq "recovery boot exits 0" 0 "$rv"
[ -e "$BOX_SESSIONS_DIR/boot-FAILED" ] && nok "marker cleared by a good boot" || ok "marker cleared by a good boot"

# ── 5. the boot log goes to the state dir without --foreground ─────────────
BOX_SESSIONS_AGENT_RESTORE_CMD="" bash "$SCRIPTS/sessions-boot.sh" --state "$snap" > "$T/quiet.out" 2>&1
eq "no stdout without --foreground" "" "$(cat "$T/quiet.out")"
has "boot.log written" "=== box-sessions boot done" "$(cat "$BOX_SESSIONS_DIR/boot.log")"

# ── 5b. a rotation's retiring window is not a window to bring back ────────
# box reboot 2026-10-09: state.tsv held c-003-1615Z-retiring (the old window of
# an hourly rotation, a bare shell) as a shell row; the boot made it, the box
# tag renamed it, and verify FAILED on it. The stub plays that rename.
tm kill-server; sleep 0.3
ret="$T/retiring.tsv"; cp "$snap" "$ret"
printf 'main\t9\tc-901-1615Z-retiring\t%s\t0\tshell\t-\n' "$T/notes" >> "$ret"
RENAME="tmux -u -S '$SOCK' rename-window -t 'main:c-901-1615Z-retiring' 'c-901@box ! -1615Z-retiring' 2>/dev/null; $STUB_OK"
BOX_SESSIONS_VERIFY_SEC=2 BOX_SESSIONS_AGENT_RESTORE_CMD="$RENAME" bash "$SCRIPTS/sessions-boot.sh" --foreground --state "$ret" > "$T/boot5.out" 2>&1; rv=$?
boot="$(cat "$T/boot5.out")"
eq "retiring: boot exits 0" 0 "$rv"
hasnt "retiring: the window is not made" "retiring" "$(windows)"
has "retiring: the skip is logged" "a rotation's retiring window" "$boot"
hasnt "retiring: verify does not want it" "retiring;" "$boot"

# ── 5b2. a seat retired between the last save and the reboot is not wanted ─
# box reboot 2026-12-14 01:34Z: g-012 was retired at 01:33:20Z, the last save
# was older, and the boot ended FAILED "not back after 60s: seat g-012;" with
# all 13 wanted seats back (SPL-7936). c-903 plays it, next to the live c-901.
rs="$T/retired.tsv"; cp "$snap" "$rs"
printf 'main\t9\tc-903@box review\t%s\t0\tagent\tc-903\n' "$T/notes" >> "$rs"
row903=$'c-903\tgrok\t%31\t/w/c-903\t20261213T214416Z'
retired_boot() {  # LOG: one boot from that state; sets rv and boot
  tm kill-server 2>/dev/null; sleep 0.3
  BOX_SESSIONS_VERIFY_SEC=2 BOX_SESSIONS_AGENT_RESTORE_CMD="$STUB_OK" bash "$SCRIPTS/sessions-boot.sh" --foreground --state "$rs" > "$T/$1" 2>&1; rv=$?
  boot="$(cat "$T/$1")"
}
printf 'c-901\tclaude\t%%9\t/w/c-901\t20261213T211429Z\n' > "$SPOOL_ROOT/registry.tsv"
printf '%s\t20261214T013320Z\tc-001\n' "$row903" > "$SPOOL_ROOT/registry.retired.tsv"
retired_boot boot7.out
eq "retired seat: boot exits 0" 0 "$rv"
has "retired seat: the skip is an INFO line" "INFO skip seat c-903: retired since the state was saved" "$boot"
has "retired seat: only the live seat is wanted" "and 1 agent seats present" "$boot"
[ -e "$BOX_SESSIONS_DIR/boot-FAILED" ] && nok "retired seat: no failure marker" || ok "retired seat: no failure marker"
# Controls: the same missing seat still fails the boot when it is wanted.
printf '%s\n' "$row903" >> "$SPOOL_ROOT/registry.tsv"
retired_boot boot8.out
eq "control: an id handed out again (both tables) is wanted: exit 1" 1 "$rv"
has "control: ... and named" "seat c-903;" "$boot"
rm -f "$SPOOL_ROOT/registry.tsv"
retired_boot boot9.out
eq "control: no registry.tsv to read proves no retire: exit 1" 1 "$rv"
rm -f "$SPOOL_ROOT/registry.retired.tsv" "$BOX_SESSIONS_DIR/boot-FAILED"

# ── 5c. no override: the state dir is the run lib's spl_var_app_subdir ────
# r77-02 (SPL-6104): BOX_SESSIONS_DIR unset, SPL_VAR_APP_DIR=$T/var (it wins
# in spl_run_paths), so both scripts use $T/var/box-sessions and nothing else.
dflt="$T/var/box-sessions"
out="$(env -u BOX_SESSIONS_DIR SPL_VAR_APP_DIR="$T/var" BOX_SESSIONS_SAVE_GRACE_SEC=0 bash "$SCRIPTS/save-sessions.sh" --stdout)"; rv=$?
eq "derived dir: save exits 0" 0 "$rv"
has "derived dir: save writes its state.tsv" "-> $dflt/state.tsv" "$out"
[ -s "$dflt/state.tsv" ] && ok "derived dir: state.tsv is there" || nok "derived dir: state.tsv is there"
env -u BOX_SESSIONS_DIR SPL_VAR_APP_DIR="$T/var" BOX_SESSIONS_AGENT_RESTORE_CMD="" bash "$SCRIPTS/sessions-boot.sh" --foreground > "$T/boot6.out" 2>&1; rv=$?
eq "derived dir: boot exits 0" 0 "$rv"
has "derived dir: boot reads the derived state" "state $dflt/state.tsv ===" "$(cat "$T/boot6.out")"
srv="$(tm display -p '#{pid} #{start_time}')"
[ -e "$dflt/.restored.${srv%% *}.${srv##* }" ] && ok "derived dir: boot stamp under it" || nok "derived dir: boot stamp under it"
eq "derived dir: nothing else under \$T/var" "box-sessions" "$(ls -A "$T/var")"

# ── 6. hygiene: no engine path, no literal home, no box user ───────────────
src="$(cat "$SCRIPTS"/*.sh)"
hasnt "no engine path" "ysg-box" "$src"
hasnt "no literal /home path" "/home/" "$src"
grep -q '^do_spl_agent_boot_restore()' "$SCRIPTS/../../../run/spl-agent-boot-restore.func.sh" \
  && ok "the default agent restore action exists" || nok "the default agent restore action exists"
for s in "$SCRIPTS"/*.sh; do bash -n "$s" && ok "parses: ${s##*/}" || nok "parses: ${s##*/}"; done

echo "-- $(basename "$0"): ${T_PASS} passed, ${T_FAIL} failed"
[ "$T_FAIL" -eq 0 ]
