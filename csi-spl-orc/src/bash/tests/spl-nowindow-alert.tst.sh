#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the alert of an agent program outside tmux (SPL-9999, spec 058
#          section 12.8). A fake /proc, stubbed panes and send; no tmux server,
#          no real process, no message. Cases 12 to 15: its timer, the
#          box-crons row nowindow-alert, on a stub action.
# RED CONTROL: before SPL-9999 NOWIN_CMD=alert is refused, no alert is sent.
#------------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # ok evaluates its quoted condition
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
fails=0 rc=0
T=$(mktemp -d) || exit 1
trap 'rm -rf "${T:?}"' EXIT
P="$T/proc" L="$T/spool/dispatch"
mkdir -p "$L/wd"; echo 'LEASE_ORCH=g-001' >"$L/lease.conf"
ok() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1: rc=$rc $(cat "$T/out" "$T/sent")"; fails=$((fails + 1)); fi; }

cat >"$T/send" <<'S'
#!/usr/bin/env bash
[[ -z "${SEND_FAIL:-}" ]] || exit 11
printf '%s\n' "$*" >>"$SENT"
S
# the pane pids; from the second look on GONE_PID has ended
cat >"$T/panes" <<'S'
#!/usr/bin/env bash
echo x >>"$LOOKS"; n="$(wc -l <"$LOOKS")"
[[ "$n" -lt 2 || -z "${GONE_PID:-}" ]] || rm -rf "${LANE_PROC_ROOT:?}/$GONE_PID"
[[ "$n" -lt 2 || -z "${SECOND_FAILS:-}" ]] || exit 1
cat "$PANES"
S
chmod +x "$T/send" "$T/panes"
world() { rm -rf "$P" "$T/spool/.nowindow" "$L"/wd/*; mkdir -p "$P"; echo 'btime 1798500000' >"$P/stat"; echo '3660.50 1.00' >"$P/uptime"; : >"$T/sent"
  echo '500 c-101 lane' >"$T/panes.txt"; proc 500 1 X=1 bash; proc 501 500 SPOOL_AGENT_ID=c-101 claude --name c-101@box-a; }
proc() { local pid="$1" ppid="$2" env="$3"; shift 3; mkdir -p "$P/$pid"; printf 'PPid:\t%s\n' "$ppid" >"$P/$pid/status"
  { printf '%s (x y) S %s' "$pid" "$ppid"; printf ' 0%.0s' {1..17}; echo " $(( ${START_S:-60} * $(getconf CLK_TCK) )) 0"; } >"$P/$pid/stat"
  echo "0::/${CG:-lane.scope}" >"$P/$pid/cgroup"; printf '%s\0' "$env" >"$P/$pid/environ"; printf '%s\0' "$@" >"$P/$pid/cmdline"; }
sw() { printf 'env: {box: {nowindow_alert: {enabled: %s}}}\n' "$1" >"$T/cnf.yaml"; }
run() { : >"$T/looks"
  env SPOOL_ROOT="$T/spool" SPOOL_TEST=1 LEASE_DIR="$L" SPOOL_DESK_BOX=box-a LANE_PANE_PIDS_CMD="$T/panes" PANES="$T/panes.txt" LOOKS="$T/looks" \
    LANE_PROC_ROOT="$P" SENT="$T/sent" NOWIN_SEND_CMD="$T/send" NOWIN_CNF="$T/cnf.yaml" NOWIN_LOOK_GAP_S=0 NOWIN_CMD=alert DRY_RUN=0 "$@" \
    bash -c 'set -uo pipefail; do_log() { echo "$*"; }; PROJ_PATH="$0"; source "$0/src/bash/run/spl-nowindow-check.func.sh"; do_spl_nowindow_check' \
    "$PROJ_ROOT" >"$T/out" 2>&1; rc=$?; }
sent() { grep -c -- "$1" "$T/sent" || true; }
all() { wc -l <"$T/sent"; }

sw true; world; proc 502 1 SPOOL_AGENT_ID=c-102 claude --name c-102@box-a; run
ok "1. one claude outside, one inside: one alert, from and to the orchestrator, for the first" '[[ $rc == 0 && $(all) == 1 && $(sent "--from g-001 --to orchestrator .*OUTSIDE TMUX on box-a: pid 502, claude, agent id c-102, user $(id -un), started 2026-12-28T23:21:00Z") == 1 ]]'
run
ok "1. a second run: none" '[[ $rc == 0 && $(all) == 1 ]]'
rm -rf "$P/502"; run; run
ok "2. gone: closed with one note, once" '[[ $(all) == 2 && $(sent "CLOSED on box-a: pid 502") == 1 ]]'
proc 502 1 X=1 claude; run; START_S=90 proc 502 1 X=1 claude; run
ok "2. the same pid with another start time is a new process: a new alert, the old one closed" '[[ $(sent "OUTSIDE TMUX on box-a: pid 502, claude, no agent id") == 2 && $(sent CLOSED) == 2 ]]'

world; n=600; for v in vibe vibe-rs grok agy codex qwen; do proc $((n++)) 1 X=1 "/opt/bin/$v"; done; proc 610 1 X=1 node /opt/lib/codex; run
ok "3. every vendor, with no id, behind node too" '[[ $(all) == 7 && $(sent ", mistral,") == 2 && $(sent ", codex,") == 2 ]]'
world; proc 510 501 SPOOL_AGENT_ID=c-101 claude -p x; proc 502 1 X=1 claude; proc 503 502 X=1 grok
proc 504 1 SPOOL_TEST=1 /tmp/t.x/claude; proc 505 1 SPOOL_TEST=1 node /var/tmp/t.x/claude; proc 506 1 X=1 bash; run
ok "4. children belong to their agent; a test's stand-in (both signs, 60 minutes old) is named in the log only" '[[ $(all) == 1 && $(sent "pid 502,") == 1 ]] && grep -q "not alerted.*504 505" "$T/out"'
echo '3720.00 1.00' >"$P/uptime"; run
ok "4. both signs, 61 minutes old: alerted, the line says it carries the signs" '[[ $(all) == 3 && $(sent "pid 50[45],.*carries the signs of a test") == 2 ]]'
world; proc 504 1 SPOOL_TEST=1 claude /tmp/x; proc 505 1 X=1 node /tmp/t.x/claude; run
ok "4. one sign alone (the variable, or the path) excuses nothing" '[[ $(all) == 2 && $(sent "pid 504,") == 1 && $(sent "pid 505,") == 1 && $(sent signs) == 0 ]]'
world; proc 507 1 SPOOL_AGENT_ID=c-107 claude 600; proc 508 1 X=1 claude 600; echo sleep | tee "$P/507/comm" >"$P/508/comm"; ln -s /x/sleep "$P/507/exe"; run
ok "4. a sleep named claude is no program of a vendor; one whose exe cannot be read is alerted" '[[ $(all) == 1 && $(sent "pid 508,") == 1 ]]'
world; proc 506 1 SPL_LOGIN_PROBE=1 claude -p x; proc 507 1 SPL_LOGIN_PROBE=1 claude --name c-102@box-a; run
ok "4. the login check's probe is named in the log only; its marker excuses no agent id" '[[ $(all) == 1 && $(sent "pid 507,") == 1 ]] && grep -q "not alerted.* 506" "$T/out"'
echo '3720.00 1.00' >"$P/uptime"; run
ok "4. the marker on a process 61 minutes old: alerted, the line says so" '[[ $(all) == 2 && $(sent "pid 506,.*carries the signs of the login probe") == 1 ]]'
M=/h/lib/node_modules; n=700
while read -r v a; do  # vendor, then the command line
  world; read -r -a c <<<"$a"; proc $((++n)) 1 X=1 "${c[@]}"; run
  ok "11. $a: ${v/none/no alert}" 'if [[ $v == none ]]; then [[ $rc == 0 && $(all) == 0 ]]; else [[ $(all) == 1 && $(sent "pid $n, $v,") == 1 ]]; fi'
done <<E
codex node $M/@openai/codex/bin/codex.js
qwen node $M/@qwen-code/qwen-code/cli-entry.js
claude node --max-old-space-size=4096 --require x.js /opt/bin/claude
mistral python3 -u -W ignore -m vibe
claude env -u B VAR=1 claude -p x
claude /h/.local/share/claude/versions/2.1.357 -p x
grok /h/.grok/downloads/grok-1.0.122-linux-x86_64
none vim claude.md
none node server.js
none node /srv/app/cli-entry.js
none node $M/@qwen-code/qwen-code/node_modules/x/server.js
none grep claude x
none bash -c exec claude -p x
none python3 -m http.server vibe
none node
E
world; proc 502 1 SPOOL_AGENT_ID=c-101 claude -p x; CG=docker-1f.scope proc 503 1 X=1 claude; run
ok "5. started detached by an agent that has a window: alerted, with that id; in a container: said" '[[ $(sent "pid 502, claude, agent id c-101") == 1 && $(sent "pid 503.*in a container") == 1 ]]'

world; proc 502 1 X=1 claude; run GONE_PID=502
ok "6. gone at the second look (a restart, a one-second CLI): nothing sent" '[[ $rc == 0 && $(all) == 0 ]]'
world; proc 502 1 X=1 claude; run SECOND_FAILS=1
ok "7. tmux not read at the second look: rc 2, nothing sent" '[[ $rc == 2 && $(all) == 0 ]] && grep -q "^SKIP" "$T/out"'
run SEND_FAIL=1; a=$rc; run
ok "8. a failed send is rc 1 and is sent by the next run" '[[ $a == 1 && $rc == 0 && $(all) == 1 ]]'
run LANE_PANE_PIDS_CMD=false; a=$rc; : >"$T/panes.txt"; run
ok "7. tmux not read, or no pane at all: said, rc 2, nothing sent or closed" '[[ $a == 2 && $rc == 2 && $(all) == 1 ]] && grep -q "^SKIP" "$T/out"'
world; proc 502 1 SPOOL_AGENT_ID=c-102 claude; : >"$L/wd/c-102.ep.S10.report"; run
ok "9. the watchdog (S10) told the orchestrator already: no second alert" '[[ $rc == 0 && $(all) == 0 ]] && grep -q "TOLD.*pid 502" "$T/out"'
world; proc 502 1 X=1 claude; run DRY_RUN=1
ok "10. a dry run sends and records nothing" '[[ $(all) == 0 && ! -e "$T/spool/.nowindow/alerts.tsv" ]] && grep -q "^WOULD" "$T/out"'
sw false; run; a="$(cat "$T/out")"; run NOWIN_CMD=show
ok "10. switch off: one line says so; show prints the list anyway" '[[ "$a" == SKIP*nowindow_alert.enabled* && $(all) == 0 ]] && grep -q "pid 502, claude" "$T/out"'
# --- the timer (part 2): the cron script on a fixture checkout whose ./run is a stub
O="$T/orc" C="$T/orc/src/bash/scripts/nowindow-alert-cron.sh"
mkdir -p "$O/src/bash/scripts"; ln -s "$PROJ_ROOT/src/bash/features" "$O/src/bash/features"; ln -s "$PROJ_ROOT/lib" "$O/lib"
cp "$PROJ_ROOT/src/bash/scripts/nowindow-alert-cron.sh" "$C"
cat >"$O/run" <<'S'
#!/usr/bin/env bash
echo "$NOWIN_CMD $DRY_RUN $NOWIN_LOOK_GAP_S $*" >>"$CALLS"
echo "$SAYS"; exit "$RC"
S
chmod +x "$O/run"
# one tick: OUT is what this tick wrote to the log
tick() { env SPOOL_ROOT="$T/spool" SPOOL_TEST=1 LEASE_DIR="$L" SPOOL_DESK_BOX=box-a CALLS="$T/calls" SAYS="${SAYS:-OK all in}" RC="${RC:-0}" SENT="$T/sent" \
    NOWIN_SEND_CMD="$T/send" NOWIN_CNF="$T/cnf.yaml" "$@" bash "$C" >"$T/out" 2>&1; rc=$?; OUT="$(cat "$T/out")"; }
fresh() { rm -rf "$T/spool/.nowindow"; : >"$T/sent"; : >"$T/calls"; }
calls() { wc -l <"$T/calls"; }
ROW="$(grep -E '^nowindow-alert ' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" | tr -s ' ')"
ok "12. the manifest row: every 5 minutes, on every box, the cron script" '[[ "$ROW" == "nowindow-alert | "[0-4]"-59/5 * * * * | src/bash/scripts/nowindow-alert-cron.sh | nowindow-alert/cron.log |" && -x "$PROJ_ROOT/src/bash/scripts/nowindow-alert-cron.sh" ]]'
ok "12. the cnf ships the switch, on" '[[ "$(yq ".env.box.nowindow_alert.enabled" "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" == true ]]'

sw false; fresh; tick; a="$OUT"; tick
ok "13. off: the action is not called (no process read), nothing sent, one log line in two runs" '[[ $rc == 0 && $(calls) == 0 && $(all) == 0 && "$a" == *" OFF "* && $(wc -l <<<"$a") == 1 && -z "$OUT" ]]'
echo 'env: {box: {}}' >"$T/cnf.yaml"; fresh; tick
ok "13. a checkout older than the key: off" '[[ $rc == 0 && $(calls) == 0 && "$OUT" == *" OFF "* ]]'

sw true; tick; a="$OUT"; tick
ok "14. on: one call a run, with DRY_RUN=0; the change is one log line, a quiet run none" '[[ $rc == 0 && $(calls) == 2 && "$(sort -u "$T/calls")" == "alert 0 90 -a do_spl_nowindow_check" && "$a" == *" ON "* && -z "$OUT" ]]'
SAYS=$'OPEN pid 7: told already\nSENT OUTSIDE TMUX pid 8' tick
ok "14. what was sent is logged, what was told before is not" '[[ "$OUT" == *"Z SENT OUTSIDE TMUX pid 8" && $(wc -l <<<"$OUT") == 1 ]]'
ok "14. the look gap fits the time limit, the limit the 5 minutes" '(( $(sed -n "s/^GAP_S=\([0-9]*\) .*/\1/p" "$C") + 60 <= $(sed -n "s/^GAP_S.* LIMIT_S=\([0-9]*\) .*/\1/p" "$C") && $(sed -n "s/^GAP_S.* LIMIT_S=\([0-9]*\) .*/\1/p" "$C") + 10 < 300 ))'

RC=2 SAYS="SKIP tmux could not be read" tick; a="$OUT"; b=$rc; RC=2 SAYS="SKIP tmux could not be read" tick
ok "15. tmux not read (rc 2) twice: told once, logged once, exit 1" '[[ $b == 1 && $rc == 1 && $(all) == 1 && $(sent "--from g-001 --to orchestrator .*On box-a the look .*rc 2.*SKIP tmux could not be read") == 1 && "$a" == *" FAILED rc 2"* && -z "$OUT" ]]'
tick; a="$OUT"; RC=124 tick
ok "15. it works again: logged; the next failure, the time limit, is told anew" '[[ "$a" == *" ON "* && $(all) == 2 && $(sent "no end within 240 s") == 1 ]]'
fresh; RC=2 tick SEND_FAIL=1; a="$OUT"; RC=2 tick
ok "15. a failure note that was not sent is sent by the next run" '[[ "$a" == *"not sent"* && $(all) == 1 ]]'
fresh; tick NOWIN_CNF="$T/none.yaml"
ok "15. a cnf that cannot be read is not off: the action runs and says it" '[[ $(calls) == 1 ]]'
echo "RESULT: $fails failure(s)"
(( fails == 0 ))
