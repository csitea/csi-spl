#!/usr/bin/env bash
# spool-send.sh refuses a --from that is not the caller's own PROVEN identity
# (SPL-7850; SPL-3654 before it refused only a lane sending as a role seat).
# m-857 sent itself ACCEPTED as c-296 and c-001 (2026-10-12); g-538 found that
# a caller with no agent id, or any role seat, still sent as seat 1 (spec 206
# section 5 point 6), which review-go's `review-verified:` would trust (R06).
# The caller is read from a FAKE /proc (SPOOL_FROM_GUARD_PROC) built here, the
# pane leg from a private tmux server; the live fleet is never touched.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
P="$T_TMP/proc"
CRON_CG='0::/system.slice/cron.service'
USER_CG='0::/user.slice/user-2001.slice/session-c7.scope'

# A fake process: PID, its parent, its comm, then NAME=VAL environ entries;
# CG=<line> (first) writes its cgroup file.
mkproc() {  # PID PPID COMM [CG=...] [ENV...]
  local pid="$1" ppid="$2" comm="$3"
  shift 3
  mkdir -p "$P/$pid"
  printf '%s\n' "$comm" >"$P/$pid/comm"
  printf 'Name:\t%s\nPPid:\t%s\n' "$comm" "$ppid" >"$P/$pid/status"
  case "${1:-}" in CG=*) printf '%s\n' "${1#CG=}" >"$P/$pid/cgroup"; shift ;; esac
  if [ "$#" -gt 0 ]; then printf '%s\0' "$@" >"$P/$pid/environ"; else : >"$P/$pid/environ"; fi
}
# spool-send.sh as the fake process PID; stdout+stderr, rc in $rc.
send_as() {  # PID ARGS...
  local pid="$1"
  shift
  out="$(SPOOL_FROM_GUARD_PROC="$P" SPOOL_FROM_GUARD_PID="$pid" bash "$SS" "$@" 2>&1)"; rc=$?
}
jsons() { find "$SPOOL_ROOT" -name '*.json' -newer "$T_TMP/mark" 2>/dev/null | wc -l; }
# A window NAME in the private tmux server; prints its pane's pid, for which
# a fake pane shell (comm sh, parent the fake tmux server 99) is made.
win() {  # NAME
  local pane pp
  pane="$(t_window "$1" 'sleep 600')"
  pp="$(tmux -S "$SPOOL_TMUX_SOCKET" display -p -t "$pane" '#{pane_pid}')"
  mkproc "$pp" 99 sh CG="$CRON_CG"
  printf '%s' "$pp"
}

t_tmux
P78="$(t_window c-778 'sleep 600')"
printf 'c-778\tclaude\t%s\t/x\t20260101T000000Z\n' "$P78" >>"$SPOOL_ROOT/registry.tsv"
mkdir -p "$SPOOL_ROOT/c-778/inbox" "$SPOOL_ROOT/dispatch"

mkproc 99 1 'tmux: server' CG="$CRON_CG"
# a lane in its window: its agent process carries SPOOL_AGENT_ID=c-777
pp77="$(win 'c-777@box')"
mkproc 100 "$pp77" claude CG="$USER_CG" SPOOL_AGENT_ID=c-777 MCP_BOT_AGENT_ID=c-777
mkproc 101 100 bash CG="$USER_CG" SPOOL_AGENT_ID=c-777
mkproc 102 101 bash CG="$USER_CG" SPOOL_AGENT_ID=c-777
mkproc 103 101 bash CG="$USER_CG" SPOOL_AGENT_ID=c-002 MCP_BOT_AGENT_ID=c-002
mkproc 104 101 sudo CG="$USER_CG"
mkproc 105 104 bash CG="$USER_CG"
# role seat 2 in its window: its agent process, Bash tool, a sudo hop, an action
pp02="$(win 'c-002@box rotate')"
mkproc 200 "$pp02" claude CG="$USER_CG" SPOOL_AGENT_ID=c-002
mkproc 201 200 bash CG="$USER_CG" SPOOL_AGENT_ID=c-002
mkproc 202 201 bash CG="$USER_CG" SPOOL_AGENT_ID=c-002
mkproc 203 201 sudo CG="$USER_CG"
mkproc 204 203 bash CG="$USER_CG"
mkproc 205 202 bash CG="$USER_CG" SPOOL_AGENT_ID=c-002 PROJ_PATH=/x
# a cron job (systemd box): detached by cron-no-stack.sh, still in cron's cgroup
mkproc 300 1 cron CG="$CRON_CG"
mkproc 301 300 sh CG="$CRON_CG"
mkproc 302 301 bash CG="$CRON_CG"
mkproc 310 1 bash CG="$CRON_CG" SPOOL_AGENT_ID=c-001
# detached from a lane's session (its parent gone): with and without an id
mkproc 320 1 bash CG="$USER_CG" SPOOL_AGENT_ID=c-001
mkproc 321 1 bash CG="$USER_CG"
# a user unit named cron.service (systemd-run --user --unit=cron.service, R7 W1)
USER_CRON_CG='0::/user.slice/user-1001.slice/user@1001.service/app.slice/cron.service'
mkproc 360 1 bash CG="$USER_CRON_CG" SPOOL_AGENT_ID=c-001
mkproc 361 1 bash CG="$USER_CRON_CG"
# a process the lane named "cron", detached, on a systemd box
mkproc 350 1 cron CG="$USER_CG"
mkproc 351 350 bash CG="$USER_CG"
# a box with no systemd cgroup: a cron parent, and a detached process
mkproc 330 1 cron
mkproc 331 330 bash
mkproc 340 1 bash
# the box GC (a window gc@<box>, no agent id), a window naming no agent, a
# window whose name is another agent's, a rotation's retiring seat window
ppgc="$(win 'gc@box')"
mkproc 400 "$ppgc" claude CG="$USER_CG"
mkproc 401 400 bash CG="$USER_CG"
ppx="$(win 'scratch')"
mkproc 500 "$ppx" bash CG="$CRON_CG" SPOOL_AGENT_ID=c-001
mkproc 501 "$ppx" bash CG="$CRON_CG"
pp79="$(win 'c-779@box')"
mkproc 510 "$pp79" bash CG="$CRON_CG" SPOOL_AGENT_ID=c-001
mkproc 511 "$pp79" bash CG="$CRON_CG"
ppr="$(win 'c-002-1200Z-retiring')"
mkproc 520 "$ppr" claude CG="$USER_CG" SPOOL_AGENT_ID=c-002
mkproc 521 520 bash CG="$USER_CG" SPOOL_AGENT_ID=c-002

# ---- refused: a lane as a role seat (SPL-3654) ------------------------------
: >"$T_TMP/mark"
send_as 102 --from c-002 --to c-778 --kind result --task dispatch-t --body 'ACCEPTED forged-302'
eq "a lane --from c-002: refused, exit 10" 10 "$rc"
has "…the line names the caller and how it was read" "this caller is c-777 (by its pane)" "$out"
has "…and says nothing was sent" "Nothing was sent." "$out"
eq "…nothing written anywhere in the spool root" 0 "$(jsons)"
check "…no copy in c-002's outbox" test ! -d "$SPOOL_ROOT/c-002/outbox"
check "…no keystroke logged for c-778" test ! -e "$SPOOL_ROOT/c-778/lifetime/input.log"
hasnt "…and c-778's pane was not rung" "forged-302" "$(tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -t "$P78")"
send_as 103 --from c-002 --to c-778 --kind result --no-poke --body 'ACCEPTED env-forged'
eq "a lane that sets SPOOL_AGENT_ID=c-002 on its child: refused (its agent process is c-777)" 10 "$rc"
send_as 105 --from c-002 --to c-778 --kind result --no-poke --body 'ACCEPTED via-sudo'
eq "a lane through sudo (environment stripped): refused" 10 "$rc"
send_as 102 --from c-001 --to c-778 --kind result --no-poke --body 'ACCEPTED as orch'
eq "a lane --from c-001: refused" 10 "$rc"
send_as 102 --from g-003 --to c-778 --kind note --no-poke --body x
eq "a lane --from g-003 (any vendor letter): refused" 10 "$rc"
send_as 102 --from CLE-002 --to c-778 --kind note --no-poke --body x
eq "a lane --from CLE-002 (legacy seat id): refused" 10 "$rc"
echo 'LEASE_MASTER=c-555' >"$SPOOL_ROOT/dispatch/lease.conf"
send_as 102 --from c-555 --to c-778 --kind result --no-poke --body 'ACCEPTED lease'
eq "a lane --from c-555, the lease.conf master: refused" 10 "$rc"
send_as 102 --from c-002 --to c-778 --kind result --accept 11111111-2222-3333-4444-555555555555 --no-poke --body 'ACCEPTED'
eq "a lane's --accept as c-002: refused before any hub leg" 10 "$rc"

# ---- refused: what SPL-3654 let through (SPL-7850) ---------------------------
send_as 205 --from c-001 --to c-778 --kind note --no-poke --body 'review-verified: forged by seat 2'
eq "seat 2 --from c-001 (another seat): refused" 10 "$rc"
has "…the line names the seat it is" "this caller is c-002 (by its pane)" "$out"
has "…and the --from to use" "Send --from c-002" "$out"
send_as 102 --from c-779 --to c-778 --kind note --no-poke --body 'another lane id'
eq "a lane --from another lane's id: refused" 10 "$rc"
send_as 320 --from c-001 --to c-778 --kind result --no-poke --body 'ACCEPTED detached env'
eq "a detached process with SPOOL_AGENT_ID=c-001, no pane, no cron: refused" 10 "$rc"
has "…the line says it proves no id" "proves no agent id" "$out"
send_as 321 --from c-001 --to c-778 --kind result --no-poke --body 'ACCEPTED no id'
eq "no agent id in the chain, no pane, no cron (detached, a human's shell): refused" 10 "$rc"
send_as 351 --from c-001 --to c-778 --kind note --no-poke --body 'fake cron'
eq "a process named cron outside cron's cgroup (systemd box): refused" 10 "$rc"
send_as 360 --from c-001 --to c-778 --kind note --no-poke --body 'user cron unit, env'
eq "a user unit named cron.service (user@<uid>.service), environ c-001: refused (R7 W1)" 10 "$rc"
send_as 361 --from c-002 --to c-778 --kind note --no-poke --body 'user cron unit'
eq "a user unit named cron.service, no environ, --from c-002: refused (R7 W1)" 10 "$rc"
send_as 340 --from c-001 --to c-778 --kind note --no-poke --body 'no systemd, detached'
eq "no systemd cgroup, no cron parent: refused" 10 "$rc"
send_as 500 --from c-001 --to c-778 --kind note --no-poke --body 'new window'
eq "a tmux window that names no agent, environ c-001: refused" 10 "$rc"
send_as 501 --from c-001 --to c-778 --kind note --no-poke --body 'scratch window'
eq "a tmux window that names no agent, no environ: refused" 10 "$rc"
send_as 510 --from c-001 --to c-778 --kind note --no-poke --body 'mismatch'
eq "environ c-001 in c-779's window: refused (the window is the id)" 10 "$rc"
has "…the line names the window's id" "this caller is c-779 (by its pane)" "$out"
send_as 401 --from c-002 --to c-778 --kind note --no-poke --body 'gc as seat 2'
eq "the GC window --from c-002 (not seat 1): refused" 10 "$rc"
eq "no refused send wrote a file" 0 "$(jsons)"

# ---- delivered: each sender's own id, and the box's jobs ---------------------
send_as 102 --from c-777 --to c-778 --kind note --no-poke --body 'own id'
eq "a lane --from its own id: delivered" 0 "$rc"
send_as 105 --from c-777 --to c-778 --kind note --no-poke --body 'own id via sudo'
eq "a lane through sudo --from its own id: delivered" 0 "$rc"
send_as 202 --from c-002 --to c-778 --kind result --no-poke --body 'ACCEPTED from the seat'
eq "the seat's own session --from c-002: delivered" 0 "$rc"
check "…it is in c-778's inbox" grep -lqF 'ACCEPTED from the seat' "$SPOOL_ROOT/c-778/inbox/"*.json
send_as 204 --from c-002 --to c-778 --kind note --no-poke --body 'seat via sudo'
eq "the seat through sudo (environment stripped): delivered" 0 "$rc"
send_as 302 --from c-001 --to c-778 --kind note --no-poke --body 'cron note'
eq "a cron job (cron's cgroup) --from c-001: delivered" 0 "$rc"
send_as 302 --from c-778 --to c-778 --kind note --no-poke --body 'cron self note'
eq "a cron job --from a lane's id (desk-reconcile, settings check): delivered" 0 "$rc"
send_as 310 --from c-001 --to c-778 --kind note --no-poke --body 'cron with env'
eq "a cron job that sets SPOOL_AGENT_ID=c-001 itself: delivered" 0 "$rc"
send_as 331 --from c-001 --to c-778 --kind note --no-poke --body 'cron, no systemd'
eq "no systemd cgroup, a cron parent: delivered" 0 "$rc"
send_as 401 --from c-001 --to c-778 --kind note --no-poke --body 'gc note'
eq "the GC window --from seat 1: delivered" 0 "$rc"
send_as 511 --from c-779 --to c-778 --kind note --no-poke --body 'c-779 itself'
eq "c-779's window, no environ, --from c-779: delivered" 0 "$rc"
send_as 521 --from c-002 --to c-778 --kind note --no-poke --body 'retiring seat'
eq "a seat in its rotation's retiring window --from its id: delivered" 0 "$rc"
send_as 205 --poke-only --from c-001 --to c-778
eq "--poke-only sends nothing: not judged" 0 "$rc"

# ---- the real /proc: a process under this run's own chain -------------------
# Above it is this run's own chain: a lane in its window, CI, a cron job, or
# rarely a seat. Only a seat sending as itself, or a cron job, gets through.
own="$(SPOOL_FROM_GUARD_PROC=/proc bash -c '. "$1/../lib/spool-env.inc.sh"; . "$1/../lib/spool-caller.inc.sh"; spool_env_resolve; SPOOL_TEST= send_caller_proof' _ "$T_SCRIPTS" 2>/dev/null)"
if [[ "$own" == c-002\ * || "$own" == job\ * ]]; then
  ok "SKIP the real /proc case: this run proves '${own}'"
else
  out="$(env SPOOL_AGENT_ID=c-777 SPOOL_FROM_GUARD_PROC=/proc bash "$SS" --from c-002 --to c-778 --kind result --no-poke --body 'ACCEPTED real proc' 2>&1)"; rc=$?
  eq "the real /proc ($own): --from c-002 refused" 10 "$rc"
fi

# ---- which roots are judged: the fleet root and a desk's, never a sandbox ----
# send_from_judged_root, read out of spool-send.sh: nothing here writes into
# the live root (test-spool-test-guard.sh refuses it).
judged() {  # ROOT [ENV...]
  local r="$1"; shift
  env -u SPOOL_TEST "$@" SPOOL_ROOT="$r" bash -c "$(sed -n '/^send_desk_root()/,/^}/p; /^send_sandbox_desk()/,/^}/p; /^send_fleet_root()/,/^}/p; /^send_from_judged_root()/,/^}/p' "$SS")"'
    send_from_judged_root >/dev/null && echo judged || echo free'
}
eq "the fleet root /var/spool-hub: judged" judged "$(judged /var/spool-hub)"
eq "…spelled /var/spool-hub/./: judged" judged "$(judged /var/spool-hub/./)"
eq "…with SPOOL_LIVE_ROOT pointed away (no SPOOL_TEST): judged" judged "$(judged /var/spool-hub SPOOL_LIVE_ROOT="$T_TMP/x")"
eq "a desk root: judged" judged "$(judged /x/prd/desk/t1/box-a/spool)"
eq "a private root, no SPOOL_TEST: not judged" free "$(judged "$T_TMP/priv")"
# A test's desk root (spool-send-desk-root.tst.sh) sits in its own mktemp dir,
# <TMPDIR>/tmp.XXXXXXXXXX/...: under SPOOL_TEST=1 that one is a sandbox, read by
# nobody. A real desk (<home>/.local/share/<app>/cloud/<env>/desk/...) has no
# such part, whatever TMPDIR says; the fleet root is never desk-shaped.
SBX="$T_TMP/cloud/prd/desk/acme/box1/spool"
eq "a desk root in this run's mktemp dir, SPOOL_TEST=1: not judged" free "$(judged "$SBX" SPOOL_TEST=1)"
eq "…the same root, no SPOOL_TEST: judged" judged "$(judged "$SBX")"
eq "…SPOOL_TEST=1 but TMPDIR elsewhere: judged" judged "$(judged "$SBX" SPOOL_TEST=1 TMPDIR=/nonexistent-tmp)"
eq "a desk root outside TMPDIR, SPOOL_TEST=1: judged" judged "$(judged /x/prd/desk/t1/box-a/spool SPOOL_TEST=1)"
eq "a desk root under TMPDIR but in no mktemp dir, SPOOL_TEST=1: judged" judged "$(judged "${TMPDIR:-/tmp}/cloud/prd/desk/t1/box-a/spool" SPOOL_TEST=1)"
eq "a real-shaped desk root with TMPDIR set to its home, SPOOL_TEST=1: judged" judged \
  "$(judged /h/u/.local/share/csi-spl/cloud/prd/desk/t1/box-a/spool SPOOL_TEST=1 TMPDIR=/h/u)"
eq "the fleet root with TMPDIR=/var, SPOOL_TEST=1: judged" judged "$(judged /var/spool-hub SPOOL_TEST=1 TMPDIR=/var)"
mkdir -p "$T_TMP/priv/c-778/inbox"
out="$(env -u SPOOL_TEST SPOOL_ROOT="$T_TMP/priv" SPOOL_LIVE_ROOT="$T_TMP/live" bash "$SS" --from c-002 --to c-778 --kind note --no-poke --body 'sandbox' 2>&1)"; rc=$?
eq "…a send there --from c-002, no SPOOL_TEST: delivered" 0 "$rc"

# ---- SPOOL_TEST=1 never relaxes the fleet root (R7 W2) ----------------------
# g-717: SPOOL_TEST=1 with SPOOL_LIVE_ROOT pointed away lets spool-env.inc.sh
# take SPOOL_ROOT=/var/spool-hub, and the empty proof (no fake /proc) sent
# any --from. send_from_guard is called alone (read out of spool-send.sh),
# so even a RED run writes nothing into the live root. The caller is this
# run's real chain: a lane in a pane of the LIVE tmux server, not this test's
# private one, so it proves nothing here; a cron run proves a job: skipped.
fguard() {  # ROOT FROM [ENV...]
  local r="$1" f="$2"; shift 2
  env SPOOL_TEST=1 SPOOL_LIVE_ROOT="$T_TMP/away" "$@" SPOOL_ROOT="$r" bash -c '
    . "$1/../lib/spool-env.inc.sh"; spool_env_resolve >/dev/null 2>&1
    . "$1/../lib/spool-caller.inc.sh"
    eval "$(sed -n "/^send_desk_root()/,/^}/p; /^send_sandbox_desk()/,/^}/p; /^send_fleet_root()/,/^}/p; /^send_from_judged_root()/,/^}/p; /^send_from_guard()/,/^}/p" "$1/spool-send.sh")"
    send_from_guard "$2" 2>&1; echo "rc=$?"' _ "$T_SCRIPTS" "$f"
}
ln -sfn /var/spool-hub "$T_TMP/hub-link"
real="$(bash -c '. "$1/../lib/spool-env.inc.sh"; . "$1/../lib/spool-caller.inc.sh"; send_caller_proof real' _ "$T_SCRIPTS" 2>/dev/null)"
if [[ "$real" == job\ * || "$real" == c-999\ * ]]; then
  ok "SKIP the fleet-root cases: this run proves '${real}'"
else
  for r in /var/spool-hub /var/spool-hub/./ //var/spool-hub "$T_TMP/hub-link"; do
    has "SPOOL_TEST=1, SPOOL_LIVE_ROOT away, SPOOL_ROOT=$r, --from c-999: refused" "rc=1" "$(fguard "$r" c-999)"
  done
  has "…even with a fake /proc whose caller is a cron job (the seam is the sandbox's only)" "rc=1" \
    "$(fguard /var/spool-hub c-999 SPOOL_FROM_GUARD_PROC="$P" SPOOL_FROM_GUARD_PID=302)"
fi
has "SPOOL_TEST=1, a sandbox root, the fake cron job --from c-999: still the seam's (job)" "rc=0" \
  "$(fguard "$SPOOL_ROOT" c-999 SPOOL_FROM_GUARD_PROC="$P" SPOOL_FROM_GUARD_PID=302)"

# Under SPOOL_TEST=1 with no SPOOL_FROM_GUARD_PROC there is no chain to judge:
# every other test that sends as a seat from inside a lane keeps working.
out="$(SPOOL_AGENT_ID=c-777 bash "$SS" --from c-002 --to c-778 --kind note --no-poke --body 'no proc' 2>&1)"; rc=$?
eq "SPOOL_TEST=1 and no SPOOL_FROM_GUARD_PROC: not judged (delivered)" 0 "$rc"

t_cleanup
t_done
