#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for rel-06: orphaned process & detached worker advisory (SPL-2445)
# Tests do_fleet_orphan_process_reap against simulated /proc and temp dirs;
# the live box is untouched.
#   1. Clean system (0 orphans) -> exits 0, OK log, no note sent, no stamp
#   2. Planted orphan with retired AGENT_ID in environ, DRY_RUN=1 -> exits 1,
#      PLAN note only, no note sent, no stamp written
#   3. Planted orphan with deleted worktree cwd ((deleted)), DRY_RUN=1 -> exits 1,
#      flagged by provenance deleted-worktree:...
#   4. Planted orphan with BOTH retired AGENT_ID and deleted cwd -> exits 1,
#      both provenances recorded
#   5. Active agent process (AGENT_ID not in retired registry, cwd not deleted) ->
#      exits 0, 0 false alerts, live agent preserved
#   6. Live daemon on never-list: tmux server and clients -> exits 0, ignored
#   7. Live daemon on never-list: systemd and (sd-pam) -> exits 0, ignored
#   8. Live daemon on never-list: do_spl_watchdog -> exits 0, ignored
#   9. Live daemon on never-list: runner listeners (Runner.Listener, Runner.Worker, runsvc.sh) ->
#      exits 0, ignored
#  10. Planted orphan with DRY_RUN=0 -> exits 1, sends structured spool note,
#      creates stamp file
#  11. Throttling by stamp file -> exits 1, duplicate note suppressed within throttle window
#  12. Throttling expired -> exits 1, alert fires again once throttle duration has expired
#  13. Alert unthrottled when orphan count changes -> exits 1, note sent immediately
#  14. System recovery in DRY_RUN=0 -> exits 0, clears existing stamp file
#  15. Failed send does not write stamp file -> exits 1, logs failure, no stamp
#  16. Machine-readable --json output -> parses valid JSON array with quoted arguments
#  17. Both action names (do_fleet_orphan_process_reap and do_orphan_process_reap)
#      work end-to-end through csi-spl-utl ./run
#  18. Default sender resolution -> repo-relative spool-send.sh used from orphan-process-advisory@<box>
#  19. Agent ID reuse guard: id in both registry.retired.tsv and active registry.tsv ->
#      exits 0, 0 false alerts, live lane preserved
#  20. Deleted cwds outside worktree root (/tmp/...) -> exits 0, not falsely flagged
#  21. LIVE GUARD -> every probe used temp proc dir and temp registry; zero host calls leaked
#  22. Red controls -> simulated regressions turn gates red: retired gate flags active lane,
#      dropped never-list flags tmux, external sender triggers LIVE GUARD intercept,
#      and never-list substring argument (tmux-health-guard.tst.sh) does not false-spare.
#  23. Spawn race (SPL-5060): process started after the id's retire -> not flagged
#  24. Process of the same id started before the retire -> still flagged
#  25. Several retires of one id, rows out of time order -> the latest counts
#  26. Retired row with empty pane/worktree columns -> its retire time is still read
#  27. tmux isolation (SPL-5331): the scan's window list comes from the test stub,
#      so a live window named like a planted retired id cannot hide it
#  28. A tmux window named for a retired id marks the id active -> not flagged
#  29. Detached server of a retired lane (SPL-7124): SPOOL_AGENT_ID only (the
#      launcher's variable, no AGENT_ID), cwd in the kept worktree -> flagged
#  30. No id in environ, cwd in a retired id's kept worktree -> flagged
#  31. Live lane: SPOOL_AGENT_ID of an active id, cwd in its worktree -> not flagged
#  32. Kept worktree of a retired id, process started after the retire, and a
#      worktree of an id in neither registry -> not flagged
#  33. Empty ids (SPL-7262): AGENT_ID= / SPOOL_AGENT_ID=@box in environ, an
#      "@box" row in both registries, a cwd of the bare worktree root -> no
#      "bad array subscript", and a real orphan beside them is still flagged
#  34-36. /tmp and /var/tmp clones (SPL-7680): a runner whose cwd is under a
#      clone named by a retired id is flagged (deleted or not); a clone named
#      by a live seat, by both a retired and a live id, by an unknown id, a
#      live seat's environ in a retired clone, and a reused id's new process
#      are not
#  48-50. Test fixtures (SPL-8466): an orphan under a tmux server on a test
#      socket (/tmp/ppf.*/.../tmux.sock), or with SPOOL_TEST=1 in its environ,
#      is tagged kind=test-fixture and counted apart in the note; one under
#      the box's own tmux socket stays a runner
#  37-39. Opt-in kill (SPL-7680): ORPHAN_PROCESS_KILL=1 lists under DRY_RUN=1,
#      signals by pid under DRY_RUN=0 only when the start time still matches,
#      never without the flag, and refuses the real kill on a fixture procfs;
#      38b: a start time that changed between the scan and the kill is skipped
#  40-43. R7 send-back (SPL-7680): an unreadable or missing environ fails
#      closed (W1); an environ naming an active seat is skipped by every
#      provenance and never killed (W2); whole-id tokens with o-/u- prefixes
#      (W3); a root (real or effective uid 0) or unknown-uid process is
#      never signalled (W4)
#  44-46. Owner UI browser (SPL-8455): a Chromium tree whose root runs with
#      --user-data-dir under */.local/mcp-bot/cr-* (and its children, and the
#      crashpad handler's --database there), cwd in a retired worktree, is
#      SPARED (one line per tree) and never killed, also under --json; a plain
#      orphan beside it and look-alike profiles are still listed; red control:
#      the reaper without the spare lists and kills the browser
#  47. Agent headless MCP Chrome (SPL-8455 W1): a --headless root on
#      cr-profile-<id> (mcp-start-chrome.sh) with a child and its crashpad
#      handler, and a --headless root on another cr-* dir with a child, are
#      listed and killed, never SPARED; red controls: each rule removed spares
#      its tree again
#  48-50. Owner UI user (SPL-8509): a process of the owner's UI user (box.env
#      SPOOL_UI_USER, or ORPHAN_UI_USER), a browser on a non-mcp-bot profile in a
#      retired worktree, is SPARED (one user= line) and never listed or killed,
#      also under --json; a plain orphan of another uid beside it still is. The
#      rule is off (one INFO line, the process listed and killed) when the UI
#      user is also the box or the agent user, or root. Red control: the reaper
#      without the user rule lists and kills the owner's browser.
#  51-52. Owner UI crashpad handler (SPL-8509 W1): a re-parented (ppid 1)
#      chrome_crashpad_handler with the default --database, cwd in a retired
#      worktree, which a cr-* browser process names by --crashpad-handler-pid,
#      and its --monitor-self twin (same --database, same start tick), are
#      SPARED in one tree with the rule 5 user rule OFF (51) and ON (52); a
#      crashpad handler no owner browser names is listed and killed. Red
#      control: the reaper without the crashpad link kills both handlers.
#  56-61. The agent user's processes read through sudo (SPL-9487): a box-user
#      run cannot read their cwd or environ; a stub sudo answers from a second
#      proc dir. 56: one in a retired id's kept worktree is listed; one of a
#      live id, one started after the retire and one of the owner's UI user are
#      not. 57: every spare rule holds, and a fact that cannot be read fails
#      closed. 58: the environ (rule 1, tmp clone, SPOOL_TEST=1), no value
#      printed. 59: no sudo right or no such user: rc unchanged, the count of
#      unread cwds per uid, no OK line. 60: --json. 61: red controls.
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/orphan-process-reap.func.sh"

T=$(mktemp -d /tmp/opr.XXXXXX)
chmod 777 "$T"
BIN="$T/bin" STATE="$T/state" PROC="$T/proc" CNF="$T/cnf" LOGS="$T/log"
SENT="$T/sent.log" LIVE_LOG="$T/live-calls.log" SENTINEL_LOG="$T/sentinel.log"
TMUX_CALLS="$T/tmux-calls.log" TMUX_WINDOWS="$T/tmux-windows.txt" TMUX_PANES="$T/tmux-panes.txt"
RETIRED_TSV="$CNF/registry.retired.tsv"
ACTIVE_TSV="$CNF/registry.tsv"
STAMP="$STATE/alert.stamp"

mkdir -p "$BIN" "$STATE" "$PROC" "$CNF" "$LOGS"
chmod -R 777 "$T"
: >"$SENT"; : >"$LIVE_LOG"; : >"$SENTINEL_LOG"; : >"$TMUX_CALLS"; : >"$TMUX_WINDOWS"; : >"$TMUX_PANES"

cleanup() {
  if [[ -n "${T:-}" && -d "$T" ]]; then
    rm -rf "$T"
  fi
}
trap cleanup EXIT

# Export T and LIVE_LOG so all subprocesses and stubs inherit them
export T LIVE_LOG

# Stub binaries
cat >"$BIN/send-stub" <<'SEOF'
#!/bin/bash
printf 'SEND %s\n' "$*" >>"${SENT_LOG_FILE:-/dev/null}"
exit 0
SEOF

cat >"$BIN/kill-stub" <<'SEOF'
#!/bin/bash
printf 'KILL %s\n' "$*" >>"${KILL_LOG_FILE:-/dev/null}"
exit 0
SEOF

cat >"$BIN/send-fail" <<'SEOF'
#!/bin/bash
exit 1
SEOF

cat >"$BIN/bash" <<BEOF
#!/bin/bash
for a in "\$@"; do
  if [[ "\$a" == */spool-send.sh && "\$a" != "$T"/* ]]; then
    printf 'bash %s\n' "\$*" >>"$LIVE_LOG"; exit 97
  fi
done
exec /bin/bash "\$@"
BEOF

cat >"$BIN/spool" <<BEOF
#!/bin/bash
printf 'spool %s\n' "\$*" >>"$LIVE_LOG"; exit 97
BEOF

# The scanner reads the live tmux server's window names as active ids, and a
# box may run a window named like a planted retired id (c-004@<box> on one
# box, SPL-5331): every tmux call answers from this run's window fixture.
cat >"$BIN/tmux" <<BEOF
#!/bin/bash
printf 'tmux %s\n' "\$*" >>"$TMUX_CALLS"
[[ " \$* " == *" list-windows "* && -f "$TMUX_WINDOWS" ]] && cat "$TMUX_WINDOWS"
[[ " \$* " == *" list-panes "* && -f "$TMUX_PANES" ]] && cat "$TMUX_PANES"
exit 0
BEOF

chmod +x "$BIN"/*

export PATH="$BIN:$PATH"
export SENT_LOG_FILE="$SENT"
export SENTINEL_LOG="$SENTINEL_LOG"
export ORPHAN_PROC_DIR="$PROC"
export ORPHAN_ACTIVE_REGISTRY="$ACTIVE_TSV"
export ORPHAN_RETIRED_REGISTRY="$RETIRED_TSV"
export ORPHAN_WT_ROOT="/opt/csi/csi-spl-wt"
export ORPHAN_PROCESS_STATE_DIR="$STATE"
export ORPHAN_PROCESS_SEND_CMD="$BIN/send-stub"
export PROJ_PATH="$UTL_ROOT"
export DEV_BOX="PC"
unset SPOOL_AGENT_ID ORPHAN_PROCESS_ALERT_FROM
# The owner's UI user comes from this run's box.env fixture, never the box's (SPL-8509)
unset SPOOL_UI_USER SPOOL_BOX_USER SPOOL_AGENT_USER ORPHAN_UI_USER
export SPOOL_BOX_ENV="$T/box.env"; : >"$SPOOL_BOX_ENV"

# Helper to plant a mock process in $PROC
plant_proc() {
  local pid="$1" comm="$2" cmdline="$3" agent="$4" cwd="$5" ppid="${6:-1}"
  local pdir="$PROC/$pid"
  mkdir -p "$pdir"
  echo "$comm" > "$pdir/comm"
  printf '%s\0' "$cmdline" > "$pdir/cmdline"
  echo "$pid ($comm) S $ppid 0 0 0 0" > "$pdir/stat"
  printf 'Name:\t%s\nUid:\t1000\t1000\t1000\t1000\n' "$comm" > "$pdir/status"
  if [[ -n "$agent" ]]; then
    printf 'AGENT_ID=%s\0PATH=/bin\0' "$agent" > "$pdir/environ"
  else
    printf 'PATH=/bin\0USER=test\0' > "$pdir/environ"
  fi
  if [[ -n "$cwd" ]]; then
    ln -s "$cwd" "$pdir/cwd"
  fi
  chmod -R 777 "$pdir"
}

# plant_proc with SPOOL_AGENT_ID (what the lane launcher exports) instead of AGENT_ID
plant_spool_proc() {
  local pid="$1" agent="$5"
  plant_proc "$1" "$2" "$3" "" "$4" "${6:-1}"
  [[ -n "$agent" ]] && printf 'SPOOL_AGENT_ID=%s\0PATH=/bin\0' "$agent" >"$PROC/$pid/environ"
  return 0
}

clear_procs() {
  find "$PROC" -mindepth 1 -delete 2>/dev/null || true
}

# Helper to execute check
run_check() {
  local dry="${1:-1}"
  shift || true
  # shellcheck disable=SC1090
  (
    source "$FUNC_SH"
    DRY_RUN="$dry" do_fleet_orphan_process_reap "$@"
  )
}

# Seed retired and active registry TSVs
cat >"$RETIRED_TSV" <<'REOF'
# retired agent registry
c-004	claude	%5	/opt/csi/csi-spl-wt/c-004	20261002T080000Z	20261002T120000Z
a-100@sat	agy	%2	/opt/csi/csi-spl-wt/a-100	20261010T080000Z	20261010T120000Z
m-200	mistral	%3	/opt/csi/csi-spl-wt/m-200	20261012T080000Z	20261012T120000Z
REOF

cat >"$ACTIVE_TSV" <<'AEOF'
# active agent registry
a-779	agy	%1	/opt/csi/csi-spl-wt/a-779	20261018T000000Z
c-500	claude	%4	/opt/csi/csi-spl-wt/c-500	20261018T000000Z
AEOF

chmod -R 777 "$T"

# ---- 1. Clean system (0 orphans) --------------------------------------------
clear_procs
plant_proc 101 "bash" "bash ./run" "test-lane-999" "/opt/csi/csi-spl-wt/a-779" 1
plant_proc 102 "node" "node server.js" "" "/var/tmp/project" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]] && [[ ! -f "$STAMP" && ! -s "$SENT" ]]; then
  pass "1. Clean system: exits 0, OK log, no alert, no stamp"
else
  fail "1. Clean system (rc=$rc out=$out)"
fi

# ---- 2. Planted orphan with retired AGENT_ID in environ (DRY_RUN=1) ----------
clear_procs
plant_proc 201 "node" "node serve-generated.mjs" "c-004" "/tmp/scratch" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan-process ADVISORY: 1 orphan process(es) detected"* ]] \
   && [[ "$out" == *"orphan pid=201"*"provenance=retired-agent:c-004"* ]] \
   && [[ "$out" == *"PLAN note to orchestrator on task orphan-process:"* ]] \
   && [[ ! -f "$STAMP" && ! -s "$SENT" ]]; then
  pass "2. Planted orphan with retired AGENT_ID: DRY_RUN=1 exits 1, PLAN note only, no note sent, no stamp"
else
  fail "2. Retired AGENT_ID dry run (rc=$rc out=$out)"
fi

# ---- 3. Planted orphan with deleted worktree cwd ((deleted)) -----------------
clear_procs
plant_proc 202 "python3" "python3 worker.py" "" "/opt/csi/csi-spl-wt/old-lane (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan-process ADVISORY: 1 orphan process(es) detected"* ]] \
   && [[ "$out" == *"orphan pid=202"*"provenance=deleted-worktree:/opt/csi/csi-spl-wt/old-lane (deleted)"* ]]; then
  pass "3. Planted orphan with deleted worktree cwd: flagged by provenance deleted-worktree"
else
  fail "3. Deleted worktree cwd (rc=$rc out=$out)"
fi

# ---- 4. Planted orphan with BOTH retired AGENT_ID and deleted cwd -----------
clear_procs
plant_proc 203 "tee" "tee pre-push.log" "m-200" "/opt/csi/csi-spl-wt/m-200 (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=203"* ]] \
   && [[ "$out" == *"retired-agent:m-200"* && "$out" == *"deleted-worktree:"* ]]; then
  pass "4. Planted orphan with BOTH retired AGENT_ID and deleted cwd: both provenances recorded"
else
  fail "4. Dual provenance (rc=$rc out=$out)"
fi

# ---- 5. Active agent process preserved ---------------------------------------
clear_procs
plant_proc 204 "bash" "bash ./run -a do_work" "test-lane-999" "/opt/csi/csi-spl-wt/a-779" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "5. Active agent process (not in retired registry, cwd intact): exits 0, 0 false alerts"
else
  fail "5. Active agent preserved (rc=$rc out=$out)"
fi

# ---- 6. Live daemon on never-list: tmux --------------------------------------
clear_procs
plant_proc 301 "tmux: server" "tmux -S /tmp/tmux-1000/default" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
plant_proc 302 "tmux" "tmux list-sessions" "c-004" "/tmp (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "6. Live daemon on never-list (tmux server & client): preserved with 0 false alerts"
else
  fail "6. Tmux never-list (rc=$rc out=$out)"
fi

# ---- 7. Live daemon on never-list: systemd and (sd-pam) ---------------------
clear_procs
plant_proc 303 "systemd" "/usr/lib/systemd/systemd --user" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
plant_proc 304 "systemd-timesyn" "/usr/lib/systemd/systemd-timesyncd" "" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
plant_proc 305 "(sd-pam)" "(sd-pam)" "" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "7. Live daemon on never-list (systemd, timesyncd, sd-pam): preserved with 0 false alerts"
else
  fail "7. Systemd never-list (rc=$rc out=$out)"
fi

# ---- 8. Live daemon on never-list: do_spl_watchdog ---------------------------
clear_procs
plant_proc 306 "spl-watchdog" "bash /opt/csi/csi-spl/run -a do_spl_watchdog" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "8. Live daemon on never-list (do_spl_watchdog): preserved with 0 false alerts"
else
  fail "8. Watchdog never-list (rc=$rc out=$out)"
fi

# ---- 9. Live daemon on never-list: runner listeners --------------------------
clear_procs
plant_proc 307 "Runner.Listener" "./bin/Runner.Listener run" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
plant_proc 308 "Runner.Worker" "./bin/Runner.Worker spawnJob" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
plant_proc 309 "bash" "bash runsvc.sh" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "9. Live daemon on never-list (Runner.Listener, Worker, runsvc.sh): preserved with 0 false alerts"
else
  fail "9. Runner listeners never-list (rc=$rc out=$out)"
fi

# ---- 10. Planted orphan with DRY_RUN=0 ---------------------------------------
clear_procs
plant_proc 201 "node" "node serve-generated.mjs" "c-004" "/tmp/test" 1
rm -f "$STAMP" "$SENT"

out=$(run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ -f "$STAMP" ]] && [[ -s "$SENT" ]] \
   && grep -q -- "--to orchestrator --kind note --task orphan-process --no-poke" "$SENT" \
   && grep -q "orphan-process ADVISORY on PC: 1 orphaned runner process(es) detected" "$SENT" \
   && read -r s_count _ <"$STAMP" && [[ "$s_count" == 1 ]]; then
  pass "10. Planted orphan in DRY_RUN=0: exits 1, sends structured note, creates stamp file"
else
  fail "10. Real alert run (rc=$rc sent=$(cat "$SENT" 2>/dev/null) out=$out)"
fi

# ---- 11. Throttling by stamp file --------------------------------------------
: >"$SENT"
out=$(run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ ! -s "$SENT" ]] && [[ "$out" == *"orphan-process advisory throttled by"* ]]; then
  pass "11. Throttling: duplicate alert suppressed within throttle window"
else
  fail "11. Throttling (rc=$rc sent=$(cat "$SENT" 2>/dev/null) out=$out)"
fi

# ---- 12. Throttling expired --------------------------------------------------
: >"$SENT"
past_time=$(( $(date +%s) - 2500 ))
echo "1 $past_time" > "$STAMP"

out=$(run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ -s "$SENT" ]] && grep -q "orphan-process ADVISORY" "$SENT"; then
  pass "12. Throttling expired: alert sent again after throttle duration"
else
  fail "12. Throttling expired (rc=$rc sent=$(cat "$SENT" 2>/dev/null) out=$out)"
fi

# ---- 13. Alert unthrottled when orphan count changes -------------------------
: >"$SENT"
echo "1 $(date +%s)" > "$STAMP"
# Add a second orphan
plant_proc 202 "tail" "tail -f log" "a-100@sat" "/tmp/scratch" 1

out=$(run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ -s "$SENT" ]] && grep -q "2 orphaned runner process(es) detected" "$SENT" \
   && read -r s_count _ <"$STAMP" && [[ "$s_count" == 2 ]]; then
  pass "13. Count change: alert fires immediately when new orphan is detected"
else
  fail "13. Count change (rc=$rc sent=$(cat "$SENT" 2>/dev/null) out=$out)"
fi

# ---- 14. System recovery in DRY_RUN=0 ----------------------------------------
clear_procs
plant_proc 101 "bash" "bash ./run" "test-lane-999" "/opt/csi/csi-spl-wt/a-779" 1
out=$(run_check 0 2>&1); rc=$?
if ((rc == 0)) && [[ ! -f "$STAMP" ]] && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "14. System recovery in DRY_RUN=0: exits 0 and removes stamp file"
else
  fail "14. System recovery (rc=$rc stamp_exists=$(test -f "$STAMP" && echo 1 || echo 0) out=$out)"
fi

# ---- 15. Failed send does not write stamp file -------------------------------
clear_procs
plant_proc 201 "node" "node serve.js" "c-004" "/tmp/test" 1
rm -f "$STAMP" "$SENT"

out=$(ORPHAN_PROCESS_SEND_CMD="$BIN/send-fail" run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ ! -f "$STAMP" ]] && [[ "$out" == *"the note to orchestrator failed"* ]]; then
  pass "15. Failed send: logs failure and does not write stamp file"
else
  fail "15. Failed send stamp prevention (rc=$rc out=$out)"
fi

# ---- 16. Machine-readable --json output with quoted and escaped arguments ----
clear_procs
plant_proc 201 "node" "node -e 'console.log(\"hello world\")'" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
json_out=$(run_check 1 --json); rc=$?
json_valid=$(python3 -c "import json, sys; d=json.loads(sys.stdin.read()); print(len(d) == 1 and d[0]['pid'] == 201 and d[0]['agent_id'] == 'c-004' and 'hello world' in d[0]['cmdline'])" <<<"$json_out" 2>/dev/null || echo "False")

if ((rc == 1)) && [[ "$json_valid" == "True" ]]; then
  pass "16. Machine-readable --json outputs strictly valid JSON containing escaped quotes and correct types"
else
  fail "16. JSON output (rc=$rc valid=$json_valid out=$json_out)"
fi

# ---- 17. Both action names work via ./run ------------------------------------
clear_procs
plant_proc 101 "bash" "bash ./run" "test-lane-999" "/opt/csi/csi-spl-wt/a-779" 1
chmod -R 777 "$T"
o1=$(cd "$UTL_ROOT" && DRY_RUN=1 ORPHAN_PROC_DIR="$PROC" ORPHAN_ACTIVE_REGISTRY="$ACTIVE_TSV" ORPHAN_RETIRED_REGISTRY="$RETIRED_TSV" ORPHAN_PROCESS_STATE_DIR="$STATE" ./run -a do_fleet_orphan_process_reap 2>&1); r1=$?
o2=$(cd "$UTL_ROOT" && DRY_RUN=1 ORPHAN_PROC_DIR="$PROC" ORPHAN_ACTIVE_REGISTRY="$ACTIVE_TSV" ORPHAN_RETIRED_REGISTRY="$RETIRED_TSV" ORPHAN_PROCESS_STATE_DIR="$STATE" ./run -a do_orphan_process_reap 2>&1); r2=$?
if ((r1 == 0 && r2 == 0)) && [[ "$o1" == *"orphan-process OK: 0 orphan processes found"* ]] \
   && [[ "$o2" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "17. Both do_fleet_orphan_process_reap and do_orphan_process_reap succeed via ./run"
else
  fail "17. Action names via ./run (r1=$r1 r2=$r2 o1=$o1 o2=$o2)"
fi

# ---- 18. Default sender resolution -------------------------------------------
FAKE="$T/fake-repo/csi-spl-utl"
mkdir -p "$FAKE" "$T/fake-repo/csi-spl-orc/src/bash/features/spawn-agents/scripts"
cat >"$T/fake-repo/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh" <<'FEOF'
#!/bin/bash
printf 'SENTINEL %s\n' "$*" >>"${SENTINEL_LOG}"
exit 0
FEOF
chmod +x "$T/fake-repo/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh"
chmod -R 777 "$T"

clear_procs
plant_proc 201 "node" "node serve.js" "c-004" "/tmp/test" 1
rm -f "$STAMP"
: >"$SENTINEL_LOG"

out=$(PROJ_PATH="$FAKE" ORPHAN_PROCESS_SEND_CMD="" run_check 0 2>&1); rc=$?
if ((rc == 1)) && grep -q -- "--from orphan-process-advisory@PC --to orchestrator --kind note --task orphan-process --no-poke" "$SENTINEL_LOG"; then
  pass "18. Default sender: repo-relative spool-send.sh used from orphan-process-advisory@<box>"
else
  fail "18. Default sender (rc=$rc sentinel=$(cat "$SENTINEL_LOG" 2>/dev/null) out=$out)"
fi

# ---- 19. Agent ID reuse guard: id in both registry.retired.tsv and registry.tsv
clear_procs
# Seed c-385 in both retired and active registry (simulating past retirement and current live reuse)
echo -e "c-385\tclaude\t%4\t/opt/csi/csi-spl-wt/c-385\t20261006T080000Z\t20261006T120000Z" >> "$RETIRED_TSV"
echo -e "c-385\tclaude\t%4\t/opt/csi/csi-spl-wt/c-385\t20261017T080000Z" >> "$ACTIVE_TSV"
# Plant running process tree of active c-385
plant_proc 401 "tee" "tee pre-push.log" "c-385" "/opt/csi/csi-spl-wt/c-385" 100
plant_proc 402 "bash" "bash ./run -a do_check_pre_push" "c-385" "/opt/csi/csi-spl-wt/c-385" 401

out=$(run_check 1 2>&1); rc=$?
# Clean up c-385 from registries
sed -i '/^c-385/d' "$RETIRED_TSV"
sed -i '/^c-385/d' "$ACTIVE_TSV"

if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "19. Agent ID reuse guard: reused ID present in both retired and active registry is not flagged"
else
  fail "19. Agent ID reuse guard (rc=$rc out=$out)"
fi

# ---- 20. Deleted cwds outside worktree root (/tmp/...) ----------------------
clear_procs
# Process running in a deleted temporary test directory outside worktree
plant_proc 501 "python3" "python3 test.py" "test-lane-999" "/tmp/csi-spl-pre-push-base.123 (deleted)" 1
plant_proc 502 "cat" "cat scratch.txt" "" "/tmp/scratch (deleted)" 1

out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "20. Deleted non-worktree cwds (/tmp/* (deleted)): preserved with 0 false alerts"
else
  fail "20. Deleted non-worktree cwd (rc=$rc out=$out)"
fi

# ---- 21. LIVE GUARD ----------------------------------------------------------
bad_calls=$(cat "$LIVE_LOG")
if [[ -z "$bad_calls" ]]; then
  pass "21. LIVE GUARD: zero live host calls reached outside temp dir"
else
  fail "21. LIVE GUARD: detected live host calls: $bad_calls"
fi

# ---- 22. Red controls (simulated regressions) --------------------------------
# 22a: Seeding active lane in retired registry (and NOT active) turns case 5 red
echo -e "test-lane-999\tagy\t%1\t/opt/csi/csi-spl-wt/a-779\t20261018T000000Z\t20261018T010000Z" >> "$RETIRED_TSV"
sed -i '/^a-779/d' "$ACTIVE_TSV"
clear_procs
plant_proc 204 "bash" "bash ./run" "test-lane-999" "/tmp/test" 1
out_red_ret=$(run_check 1 2>&1); rc_red_ret=$?; [[ -n "$out_red_ret" ]] || true
# Restore clean registries
sed -i "/^test-lane-999/d" "$RETIRED_TSV"
echo -e "test-lane-999\tagy\t%1\t/opt/csi/csi-spl-wt/a-779\t20261018T000000Z" >> "$ACTIVE_TSV"

# 22b: Dropping never-list flags tmux (turns case 6 red)
# shellcheck disable=SC2034
red_tmux_out=$(
  # shellcheck disable=SC1090
  source "$FUNC_SH"
  # shellcheck disable=SC2317
  orphan_process_is_never_listed() { return 1; }
  clear_procs
  plant_proc 301 "tmux: server" "tmux -S /tmp/tmux-1000/default" "c-004" "/opt/csi/csi-spl-wt/c-004 (deleted)" 1
  do_fleet_orphan_process_reap
)
rc_red_tmux=$?

# 22c: LIVE GUARD red control: external spool-send outside $T triggers exit 97 in $BIN/bash stub
EXT_DIR=$(mktemp -d /tmp/opr-ext.XXXXXX)
mkdir -p "$EXT_DIR/csi-spl-utl" "$EXT_DIR/csi-spl-orc/src/bash/features/spawn-agents/scripts"
cat >"$EXT_DIR/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh" <<'XEOF'
#!/bin/bash
printf 'EXT-UNGUARDED\n' >>"$LIVE_LOG"
exit 0
XEOF
chmod +x "$EXT_DIR/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh"
chmod -R 777 "$EXT_DIR"

clear_procs
plant_proc 201 "node" "node serve.js" "c-004" "/tmp/test" 1
rm -f "$STAMP"
: >"$LIVE_LOG"
# shellcheck disable=SC2034
red_guard_out=$(PROJ_PATH="$EXT_DIR/csi-spl-utl" ORPHAN_PROCESS_SEND_CMD="" run_check 0 2>&1); rc_red_guard=$?
guard_intercepted=0
if [[ "$rc_red_guard" -ne 0 ]] && grep -q "bash .*spool-send.sh" "$LIVE_LOG" && ! grep -q "EXT-UNGUARDED" "$LIVE_LOG"; then
  guard_intercepted=1
fi
rm -rf "$EXT_DIR"
: >"$LIVE_LOG"

# 22d: Never-list substring guard: process running test mentioning *tmux* in arguments is NOT spared
clear_procs
plant_proc 205 "bash" "bash /opt/csi/csi-spl-utl/src/bash/tests/tmux-health-guard.tst.sh" "c-004" "/tmp/test" 1
out_sub=$(run_check 1 2>&1); rc_sub=$?; [[ -n "$out_sub" ]] || true

if ((rc_red_ret == 1 && rc_red_tmux == 1 && guard_intercepted == 1 && rc_sub == 1)); then
  pass "22. Red controls: retired gate flags active lane (exit 1), dropped never-list flags tmux (exit 1), external sender triggers LIVE GUARD intercept (exit 97), and never-list substring in arguments does not spare orphan (exit 1)"
else
  fail "22. Red controls failed (rc_red_ret=$rc_red_ret rc_red_tmux=$rc_red_tmux guard_intercepted=$guard_intercepted rc_sub=$rc_sub)"
fi

# ---- 23-26. Spawn race: start time against the id's latest retire (SPL-5060) --
# Rewrites a planted process's stat with a real starttime (field 22) and plants
# the procfs btime; boot is 2026-10-01T00:00:00Z for every case below.
RACE_BOOT=$(date -u -d '2026-10-01T00:00:00Z' +%s)
RACE_TCK=$(getconf CLK_TCK)
plant_started() {
  local pid="$1" comm="$2" iso="$3" ticks
  ticks=$(( ($(date -u -d "$iso" +%s) - RACE_BOOT) * RACE_TCK ))
  printf '%s (%s) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 %s\n' "$pid" "$comm" "$ticks" >"$PROC/$pid/stat"
  echo "btime $RACE_BOOT" >"$PROC/stat"
}

# 23: c-004 retired 2026-10-02T12:00Z; the id's new launcher started an hour later
clear_procs
plant_proc 601 "tee" "tee /dev/fd/62" "c-004" "/opt/csi/csi-spl-wt/c-004" 1
plant_started 601 "tee" "2026-10-02T13:00:00Z"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "23. Spawn race: a process started after the id's retire is not flagged"
else
  fail "23. Spawn race (rc=$rc out=$out)"
fi

# 24: the same id, a process older than the retire: a true leftover
clear_procs
plant_proc 602 "node" "node serve.js" "c-004" "/tmp/test" 1
plant_started 602 "node" "2026-10-02T11:00:00Z"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=602"*"provenance=retired-agent:c-004"* ]]; then
  pass "24. A process started before the retire is still flagged"
else
  fail "24. True leftover (rc=$rc out=$out)"
fi

# 25: several retires of one id, the file not in time order: the latest wins
printf 'c-004\tclaude\t%%9\t/w\t20261003T080000Z\t20261003T120000Z\n' >>"$RETIRED_TSV"
printf 'c-004\tclaude\t%%8\t/w\t20261001T080000Z\t20261001T120000Z\n' >>"$RETIRED_TSV"
clear_procs
plant_proc 603 "node" "node serve.js" "c-004" "/tmp/test" 1
plant_started 603 "node" "2026-10-02T13:00:00Z"
out=$(run_check 1 2>&1); rc=$?
sed -i -e '/20261003T120000Z/d' -e '/20261001T120000Z/d' "$RETIRED_TSV"
if ((rc == 1)) && [[ "$out" == *"orphan pid=603"* ]]; then
  pass "25. Several retires of one id: the latest counts, whatever the row order"
else
  fail "25. Latest retire (rc=$rc out=$out)"
fi

# 26: a real synthesized row has empty pane and worktree columns
printf 'c-435\tclaude\t\t\t20261002T080000Z\t20261002T120000Z\n' >>"$RETIRED_TSV"
clear_procs
plant_proc 604 "tee" "tee /dev/fd/62" "c-435" "/opt/csi/csi-spl-wt/c-435" 1
plant_started 604 "tee" "2026-10-02T13:00:00Z"
plant_proc 605 "node" "node serve.js" "c-435" "/tmp/test" 1
plant_started 605 "node" "2026-10-02T11:00:00Z"
out=$(run_check 1 2>&1); rc=$?
sed -i '/^c-435/d' "$RETIRED_TSV"
if ((rc == 1)) && [[ "$out" == *"orphan pid=605"* && "$out" != *"orphan pid=604"* ]]; then
  pass "26. A retired row with empty columns: its retire time is still read"
else
  fail "26. Empty columns (rc=$rc out=$out)"
fi

# ---- 27-28. tmux windows come from the fixture, never the live server -------
# 27: a scan asks tmux for the window names and gets the stub (SPL-5331)
: >"$TMUX_CALLS"
clear_procs
plant_proc 701 "node" "node serve.js" "c-004" "/tmp/test" 1
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=701"* ]] && grep -q 'list-windows' "$TMUX_CALLS"; then
  pass "27. The scan's tmux window list is the test stub's, not the live server's"
else
  fail "27. tmux isolation (rc=$rc calls=$(cat "$TMUX_CALLS") out=$out)"
fi

# 28: a live window named for a retired id marks it active: not flagged
echo "c-004@PC ?" >"$TMUX_WINDOWS"
out=$(run_check 1 2>&1); rc=$?
: >"$TMUX_WINDOWS"
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "28. A tmux window named for a retired id keeps its process unflagged"
else
  fail "28. Window marks active (rc=$rc out=$out)"
fi

# ---- 29-32. Detached servers of retired lanes (SPL-7124) ---------------------
# The disk guard keeps a retired lane's worktree 24 h, so its cwd is not
# (deleted); the launcher exports SPOOL_AGENT_ID, not AGENT_ID.
printf 'a-916\tagy\t%%1\t/opt/csi/csi-spl-wt/a-916\t20261202T162711Z\t20261202T220325Z\n' >>"$RETIRED_TSV"
printf 'a-912\tagy\t%%2\t/opt/csi/csi-spl-wt/a-912\t20261202T161713Z\t20261202T225520Z\n' >>"$RETIRED_TSV"

# 29: nuxt dev of a-916, re-homed to init, environ carries SPOOL_AGENT_ID only
clear_procs
plant_spool_proc 801 "node" "node nuxi.mjs dev" "/opt/csi/csi-spl-wt/a-916/csi-spl-wui" "a-916" 1
plant_started 801 "node" "2026-12-02T20:00:00Z"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=801"*"agent=a-916"*"retired-agent:a-916"* ]]; then
  pass "29. Detached server with SPOOL_AGENT_ID of a retired lane, cwd in its kept worktree: flagged"
else
  fail "29. SPOOL_AGENT_ID retired server (rc=$rc out=$out)"
fi

# 30: no id in environ at all, cwd in a-912's kept worktree
clear_procs
plant_spool_proc 802 "node" "node .output/server/index.mjs" "/opt/csi/csi-spl-wt/a-912/csi-spl-wui" "" 1
plant_started 802 "node" "2026-12-02T21:00:00Z"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=802"*"agent=a-912"*"provenance=retired-worktree:/opt/csi/csi-spl-wt/a-912/csi-spl-wui"* ]]; then
  pass "30. No id in environ, cwd in a retired id's kept worktree: flagged by retired-worktree"
else
  fail "30. Retired worktree cwd (rc=$rc out=$out)"
fi

# 31: live lanes' servers: active id, their own worktrees
clear_procs
plant_spool_proc 803 "node" "node nuxi.mjs dev" "/opt/csi/csi-spl-wt/c-500/csi-spl-wui" "c-500" 1
plant_spool_proc 804 "node" "node .output/server/index.mjs" "/opt/csi/csi-spl-wt/a-779/csi-spl-wui" "" 1
out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "31. Live lane servers (active SPOOL_AGENT_ID, live worktree cwd): not flagged"
else
  fail "31. Live lane preserved (rc=$rc out=$out)"
fi

# 32: a reused id's new process in the kept worktree, and an unregistered worktree
clear_procs
plant_spool_proc 805 "node" "node nuxi.mjs dev" "/opt/csi/csi-spl-wt/a-916/csi-spl-wui" "" 1
plant_started 805 "node" "2026-12-02T23:00:00Z"
plant_spool_proc 806 "node" "node serve.js" "/opt/csi/csi-spl-wt/q-123/csi-spl-wui" "" 1
out=$(run_check 1 2>&1); rc=$?
sed -i -e '/^a-916/d' -e '/^a-912/d' "$RETIRED_TSV"
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "32. Started after the retire, or an id in neither registry: not flagged"
else
  fail "32. Reuse and unknown worktree (rc=$rc out=$out)"
fi

# ---- 33. Empty ids never index the id maps (SPL-7262) -----------------------
# An environ AGENT_ID= with no value, or only "@box", cleans to an empty id;
# bash refuses an empty associative key ("bad array subscript", one box 04:41Z).
printf '@sat\tclaude\t%%1\t/w\t20261202T080000Z\t20261202T120000Z\n' >>"$RETIRED_TSV"
printf '@sat\tclaude\t%%1\t/w\t20261202T080000Z\n' >>"$ACTIVE_TSV"
clear_procs
plant_proc 901 "node" "node serve.js" "" "/tmp/test" 1
printf 'AGENT_ID=\0PATH=/bin\0' >"$PROC/901/environ"
plant_spool_proc 902 "node" "node serve.js" "/tmp/test" "@sat" 1
plant_proc 903 "node" "node serve.js" "" "$ORPHAN_WT_ROOT/" 1
plant_proc 904 "node" "node serve.js" "c-004" "/tmp/test" 1
out=$(run_check 1 2>&1); rc=$?
sed -i '/^@sat/d' "$RETIRED_TSV" "$ACTIVE_TSV"
if ((rc == 1)) && [[ "$out" != *"bad array subscript"* && "$out" == *"orphan pid=904"* ]] &&
  [[ "$out" != *"orphan pid=901"* && "$out" != *"orphan pid=902"* && "$out" != *"orphan pid=903"* ]]; then
  pass "33. Empty ids (AGENT_ID=, @box rows, bare worktree root): skipped, the real orphan still flagged"
else
  fail "33. Empty ids (rc=$rc out=$out)"
fi

# ---- 34-36. /tmp and /var/tmp clones of retired agents (SPL-7680) -----------
# A lint gate left in a removed /tmp review tree and a headless Chrome in an
# e2e clone ran for a day on one box: their cwd is no worktree and their
# environ carries no id, so only the clone's name ties them to the lane.

# 34: no id in environ, cwd in /tmp/r7-c-004-review (kept) -> flagged
clear_procs
plant_proc 1001 "bash" "bash ./run -a do_check_pre_push_lint" "" "/tmp/r7-c-004-review/csi-spl-iac" 1
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=1001"*"agent=c-004"*"provenance=retired-tmp-clone:/tmp/r7-c-004-review/csi-spl-iac"* ]]; then
  pass "34. Runner in a /tmp clone named by a retired id: flagged by retired-tmp-clone"
else
  fail "34. /tmp clone of a retired id (rc=$rc out=$out)"
fi

# 35: a removed /var/tmp e2e clone of m-200, process older than the retire -> flagged
clear_procs
plant_proc 1002 "chrome" "/opt/google/chrome/chrome --headless" "" "/var/tmp/m-200-e2e/csi-spl-wui (deleted)" 1
plant_started 1002 "chrome" "2026-10-12T10:00:00Z"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=1002"*"agent=m-200"*"retired-tmp-clone:/var/tmp/m-200-e2e/csi-spl-wui (deleted)"* ]]; then
  pass "35. Runner in a removed /var/tmp clone of a retired id: flagged"
else
  fail "35. /var/tmp removed clone (rc=$rc out=$out)"
fi

# 36: live seats and near misses are left alone
clear_procs
plant_proc 1003 "bash" "bash ./run" "" "/tmp/r7-c-500-review" 1
plant_proc 1004 "bash" "bash ./run" "" "/tmp/c-004-r7-c-500/csi-spl-iac" 1
plant_spool_proc 1005 "node" "node serve.js" "/tmp/r7-c-004-review" "a-779" 1
plant_proc 1006 "node" "node serve.js" "" "/var/tmp/q-123-e2e" 1
plant_proc 1007 "node" "node serve.js" "" "/tmp/xc-0041/csi-spl-wui" 1
plant_proc 1008 "node" "node serve.js" "" "/tmp/c-004-e2e" 1
plant_started 1008 "node" "2026-10-02T13:00:00Z"
plant_proc 1009 "node" "node serve.js" "" "/srv/c-004-e2e" 1
plant_proc 1010 "node" "node serve.js" "test-lane-999" "/tmp/r7-c-004-review" 1
out=$(run_check 1 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "36. Live seat's clone, live id beside a retired one, live environ, unknown id, no id token, reused id, other root, unretired environ id: not flagged"
else
  fail "36. Live and near-miss clones (rc=$rc out=$out)"
fi

# ---- 37-39. Opt-in kill by pid (SPL-7680) -----------------------------------
KILL_LOG="$T/kill.log"; : >"$KILL_LOG"
export KILL_LOG_FILE="$KILL_LOG"

# 37: DRY_RUN=1 with the flag lists the pids, signals none
clear_procs
plant_proc 1101 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
plant_started 1101 "node" "2026-10-02T11:00:00Z"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"PLAN kill -TERM 1101"* && ! -s "$KILL_LOG" ]]; then
  pass "37. ORPHAN_PROCESS_KILL=1 under DRY_RUN=1: lists the pid, signals nothing"
else
  fail "37. Kill dry run (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

# 38: DRY_RUN=0: the flag signals by pid; no start time -> skipped; no flag -> nothing
plant_proc 1102 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
: >"$KILL_LOG"; : >"$SENT"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(cat "$KILL_LOG"); note=$(cat "$SENT")
: >"$KILL_LOG"; : >"$SENT"; rm -f "$STAMP"
out2=$(ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc2=$?
note2=$(cat "$SENT")
if ((rc == 1 && rc2 == 1)) && [[ "$kills" == "KILL 1101" && "$out" == *"skip kill pid=1102"* && ! -s "$KILL_LOG" ]] &&
  [[ "$note" == *"SIGTERM sent to 1 of 2 by pid"* && "$note2" == *"Advisory only"* ]]; then
  pass "38. DRY_RUN=0: signals the pid whose start time matches, skips the unknown one, nothing without the flag"
else
  fail "38. Kill (rc=$rc rc2=$rc2 kills=$kills note=$note note2=$note2 out=$out out2=$out2)"
fi

# 38b: the start time changed between the scan and the kill (a reused pid)
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(
  # shellcheck disable=SC1090
  source "$FUNC_SH"
  eval "orig_$(declare -f orphan_process_report)"
  # shellcheck disable=SC2317  # called by do_fleet_orphan_process_reap
  orphan_process_report() { orig_orphan_process_report "$@"; plant_started 1101 "node" "2026-10-02T11:30:00Z"; }
  ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" DRY_RUN=0 do_fleet_orphan_process_reap 2>&1
); rc=$?
plant_started 1101 "node" "2026-10-02T11:00:00Z"
if ((rc == 1)) && [[ "$out" == *"skip kill pid=1101: no start time, or it changed"* && ! -s "$KILL_LOG" ]]; then
  pass "38b. A start time changed since the scan: the pid is not signalled"
else
  fail "38b. Changed start time (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

# 39: the real kill is refused on a fixture procfs (no ORPHAN_PROCESS_KILL_CMD)
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="" run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"ORPHAN_PROCESS_KILL refused"* && ! -s "$KILL_LOG" ]]; then
  pass "39. The real kill is refused when ORPHAN_PROC_DIR is not /proc"
else
  fail "39. Kill refusal (rc=$rc out=$out)"
fi
rm -f "$STAMP"

# ---- 40. W1: an environ that cannot be read fails closed ---------------------
clear_procs
plant_spool_proc 1201 "node" "node serve.js" "/tmp/r7-c-004-review" "a-779" 1
chmod 000 "$PROC/1201/environ"
plant_proc 1202 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
rm -f "$PROC/1202/environ"
: >"$KILL_LOG"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
chmod 644 "$PROC/1201/environ"
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* && ! -s "$KILL_LOG" ]]; then
  pass "40. Unreadable or missing environ in a retired id's tmp clone: not flagged, not killed"
else
  fail "40. W1 environ fail-closed (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

# ---- 41. W2: an active seat's environ is skipped by every provenance ---------
clear_procs
# c-500 is active here (test 19 rewrote the a-779 row)
plant_spool_proc 1301 "node" "node serve.js" "/tmp/mytest/wt/demo (deleted)" "c-500" 1
plant_spool_proc 1302 "node" "node serve.js" "/opt/csi/csi-spl-wt/c-004" "c-500" 1
plant_spool_proc 1303 "node" "node serve.js" "/opt/csi/csi-spl-wt/m-200 (deleted)" "c-500" 1
plant_proc 1304 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
printf 'AGENT_ID=c-004\0SPOOL_AGENT_ID=c-500\0PATH=/bin\0' >"$PROC/1304/environ"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
if ((rc == 0)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* && ! -s "$KILL_LOG" ]]; then
  pass "41. Environ names an active seat: deleted-worktree, retired-worktree, retired-agent and tmp-clone all skip it, no kill"
else
  fail "41. W2 active environ (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

# ---- 42. W3: whole-id tokens, o-/u- prefixes, no synthetic boundary ----------
printf 'o-123\tcodex\t%%9\t/opt/csi/csi-spl-wt/o-123\t20261018T000000Z\n' >>"$ACTIVE_TSV"
printf 'o-777\tcodex\t%%9\t/opt/csi/csi-spl-wt/o-777\t20261002T080000Z\t20261002T120000Z\n' >>"$RETIRED_TSV"
printf 'u-555\tseat\t%%9\t/opt/csi/csi-spl-wt/u-555\t20261002T080000Z\t20261002T120000Z\n' >>"$RETIRED_TSV"
echo "u-555" >"$TMUX_WINDOWS"
clear_procs
plant_proc 1401 "node" "node serve.js" "" "/tmp/r7-c-004-o-123" 1
plant_proc 1402 "node" "node serve.js" "" "/tmp/FOOc-004-review" 1
plant_proc 1403 "node" "node serve.js" "" "/tmp/r7-c-004x-review" 1
plant_proc 1404 "node" "node serve.js" "" "/tmp/c-999a-100" 1
plant_proc 1405 "node" "node serve.js" "" "/tmp/r7-u-555-review" 1
out=$(run_check 1 2>&1); rc=$?
plant_proc 1406 "node" "node serve.js" "" "/tmp/r7-o-777-review" 1
out2=$(ORPHAN_TMP_ROOTS="/tmp/ /var/tmp/" run_check 1 2>&1); rc2=$?
sed -i -e '/^o-123/d' "$ACTIVE_TSV"; sed -i -e '/^o-777/d' -e '/^u-555/d' "$RETIRED_TSV"; : >"$TMUX_WINDOWS"
if ((rc == 0 && rc2 == 1)) && [[ "$out" == *"orphan-process OK: 0 orphan processes found"* ]] &&
  [[ "$out2" == *"orphan pid=1406"*"agent=o-777"* && "$out2" != *"orphan pid=140"[1-5]* ]]; then
  pass "42. Active o- id beside a retired one, letter-glued ids, a cut-made boundary and an active u- tmux window: not flagged; a retired o- clone (roots with a trailing slash): flagged"
else
  fail "42. W3 id tokens (rc=$rc rc2=$rc2 out=$out out2=$out2)"
fi

# ---- 48-50. Leaked test fixtures are tagged, not lane runners (SPL-8466) -----
# One box, 2026-12-18: the 5 "orphans" of retired c-584 were a test's -bash and
# notice-strip panes under its private tmux server /tmp/ppf.*/tmux.sock.
FX_SOCK="$T/ppf.Khx4MX/tmp.Ab12Cd/tmux.sock"  # the gate's /tmp/ppf.* layout, under this run's dir
clear_procs; rm -f "$STAMP" "$SENT"
plant_proc 1601 "tmux: server" "tmux -S $FX_SOCK -f /dev/null new-session -d -s t -n home" "" "" 1
plant_proc 1602 "bash" "-bash" "" "/opt/csi/csi-spl-wt/c-004/csi-spl-orc" 1601
plant_proc 1603 "tail" "tail -F notices.log" "c-004" "/tmp/scratch" 1602
out=$(run_check 0 2>&1); rc=$?
js=$(run_check 1 --json 2>/dev/null)
if ((rc == 1)) && [[ "$out" == *"orphan pid=1602 ppid=1601 kind=test-fixture"*"provenance=test-fixture:tmux:$FX_SOCK,retired-worktree"* ]] \
   && [[ "$out" == *"orphan pid=1603 ppid=1602 kind=test-fixture"* && "$out" != *"orphan pid=1601"* ]] \
   && grep -q "0 orphaned runner process(es) and 2 leaked test-fixture process(es) detected" "$SENT" \
   && [[ "$(jq -r '[.[].kind] | unique | join(",")' <<<"$js")" == test-fixture ]]; then
  pass "48. Panes of a test tmux server (/tmp/ppf.*/tmux.sock): kind=test-fixture, counted apart in the note and the JSON"
else
  fail "48. test tmux fixture (rc=$rc out=$out sent=$(cat "$SENT") json=$js)"
fi

# 49: a `sleep 600` reparented to 1 once its test server died, SPOOL_TEST=1
clear_procs; rm -f "$STAMP" "$SENT"
plant_proc 1701 "sleep" "sleep 600" "c-004" "/tmp/scratch" 1
printf 'AGENT_ID=c-004\0SPOOL_TEST=1\0SPOOL_ROOT=/tmp/tmp.Zz/spool\0' >"$PROC/1701/environ"
out=$(run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=1701 ppid=1 kind=test-fixture"*"provenance=test-fixture:SPOOL_TEST=1,retired-agent:c-004"* ]]; then
  pass "49. An orphan whose environ holds SPOOL_TEST=1: kind=test-fixture"
else
  fail "49. SPOOL_TEST=1 fixture (rc=$rc out=$out)"
fi

# 50: control - the same pane under the box's own tmux socket stays a runner,
# and the note keeps its runner-only text
clear_procs; rm -f "$STAMP" "$SENT"
plant_proc 1801 "tmux: server" "tmux -S /tmp/tmux-1000/default new-session -d" "" "" 1
plant_proc 1802 "bash" "-bash" "" "/opt/csi/csi-spl-wt/c-004/csi-spl-orc" 1801
printf 'AGENT_ID=c-004\0SPOOL_TEST=0\0' >"$PROC/1802/environ"
out=$(run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ "$out" == *"orphan pid=1802 ppid=1801 kind=runner"* && "$out" != *"test-fixture"* ]] \
   && grep -q "1 orphaned runner process(es) detected: pid 1802" "$SENT"; then
  pass "50. Control: a pane under the box's tmux socket stays a runner"
else
  fail "50. runner control (rc=$rc out=$out sent=$(cat "$SENT"))"
fi
rm -f "$STAMP" "$SENT"

# ---- 43. W4: a root or unknown-uid process is never signalled ----------------
clear_procs
plant_proc 1501 "find" "find /" "" "/tmp/r7-c-004-review" 1
plant_started 1501 "find" "2026-10-02T11:00:00Z"
printf 'Name:\tfind\nUid:\t0\t0\t0\t0\n' >"$PROC/1501/status"
plant_proc 1502 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
plant_started 1502 "node" "2026-10-02T11:00:00Z"
rm -f "$PROC/1502/status"
plant_proc 1503 "node" "node serve.js" "" "/tmp/r7-c-004-review" 1
plant_started 1503 "node" "2026-10-02T11:00:00Z"
plant_proc 1504 "su" "su -c x" "" "/tmp/r7-c-004-review" 1
plant_started 1504 "su" "2026-10-02T11:00:00Z"
printf 'Name:\tsu\nUid:\t1000\t0\t0\t0\n' >"$PROC/1504/status"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
if ((rc == 1)) && [[ "$(cat "$KILL_LOG")" == "KILL 1503" && "$out" == *"skip kill pid=1501: uid '0'"* && "$out" == *"skip kill pid=1502: uid 'unknown'"* && "$out" == *"skip kill pid=1504: uid '0'"* ]]; then
  pass "43. Real or effective Uid 0 and an unreadable status are never signalled; the user process is"
else
  fail "43. W4 root guard (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

# ---- 44-46. Owner UI browser tree is spared (SPL-8455) -----------------------
UI_PROF="/srv/ui-user/.local/mcp-bot/cr-mail-x"
UI_WT="/opt/csi/csi-spl-wt/c-004"
plant_owner_ui() {
  clear_procs
  plant_proc 1601 "chromium" "/usr/lib/chromium/chromium --user-data-dir=$UI_PROF --remote-debugging-port=9341" "" "$UI_WT" 1
  plant_proc 1602 "chromium" "/usr/lib/chromium/chromium --type=zygote" "" "$UI_WT" 1601
  plant_proc 1603 "chromium" "/usr/lib/chromium/chromium --type=renderer" "" "$UI_WT" 1602
  plant_proc 1604 "chrome_crashpad" "/usr/lib/chromium/chrome_crashpad_handler --database=$UI_PROF/Crashpad" "" "$UI_WT" 1
  plant_proc 1605 "node" "node serve.js" "" "$UI_WT" 1
  plant_proc 1606 "chromium" "/usr/lib/chromium/chromium --user-data-dir=/srv/ui-user/.config/chromium" "" "$UI_WT" 1
  plant_proc 1607 "chromium" "/usr/lib/chromium/chromium --xuser-data-dir=$UI_PROF" "" "$UI_WT" 1
  plant_proc 1608 "chromium" "/usr/lib/chromium/chromium --user-data-dir=/srv/ui-user/.local/mcp-bot/cr-" "" "$UI_WT" 1
  owner_ui_started 1601 1602 1603 1604 1605 1606 1607 1608
}
# A start time before c-004's retire (so the kill path may signal), keeping each ppid
owner_ui_started() {
  local pid ppid ticks=$(( ($(date -u -d '2026-10-02T11:00:00Z' +%s) - RACE_BOOT) * RACE_TCK ))
  for pid in "$@"; do
    read -r _ _ _ ppid _ <"$PROC/$pid/stat"
    printf '%s (x) S %s 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 %s\n' "$pid" "$ppid" "$ticks" >"$PROC/$pid/stat"
  done
  echo "btime $RACE_BOOT" >"$PROC/stat"
}
plant_owner_ui
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
if ((rc == 1)) && [[ "$out" == *"SPARED owner-ui tree root=1601 profile=$UI_PROF pids="* &&
  "$out" == *"SPARED owner-ui tree root=1604 profile=$UI_PROF pids=1604"* &&
  "$(grep -c 'SPARED owner-ui' <<<"$out")" == 2 && "$out" != *"orphan pid=160"[1-4]* &&
  "$out" == *"orphan pid=1605"* && "$out" == *"orphan pid=1606"* && "$out" == *"orphan pid=1607"* && "$out" == *"orphan pid=1608"* &&
  "$kills" == "KILL 1605 KILL 1606 KILL 1607 KILL 1608 " ]]; then
  pass "44. Owner UI Chromium tree (root, zygote, renderer) and its crashpad handler: one SPARED line per tree, never listed or killed; the plain orphan and look-alike profiles are"
else
  fail "44. Owner UI spare (rc=$rc kills=$kills out=$out)"
fi
ui_pids=$(grep -o 'root=1601 [^ ]* pids=[0-9,]*' <<<"$out"); ui_pids="${ui_pids##*pids=}"
if [[ "$(tr ',' '\n' <<<"$ui_pids" | sort | tr '\n' ' ')" == "1601 1602 1603 " ]]; then
  pass "45. The root's SPARED line names the whole tree: 1601,1602,1603"
else
  fail "45. SPARED tree pids ($ui_pids)"
fi

rm -f "$STAMP"
json_out=$(run_check 1 --json 2>"$T/json.err"); rc=$?
json_ok=$(python3 -c "import json, sys; d=json.loads(sys.stdin.read()); print(sorted(x['pid'] for x in d) == [1605, 1606, 1607, 1608])" <<<"$json_out" 2>/dev/null || echo "False")
red_func="$T/orphan-process-reap.red.func.sh"
sed 's/if ui_root="\$(orphan_process_owner_ui_root "\$1" "\$2")" ||/if false ||/' "$FUNC_SH" >"$red_func"
: >"$KILL_LOG"; rm -f "$STAMP"
red_out=$( (source "$FUNC_SH"; source "$red_func"; DRY_RUN=0 ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" do_fleet_orphan_process_reap) 2>&1)
if ((rc == 1)) && [[ "$json_ok" == True && "$(cat "$T/json.err")" == *"SPARED owner-ui tree root=1601"* ]] &&
  ! cmp -s "$FUNC_SH" "$red_func" && [[ "$red_out" == *"orphan pid=1601"* ]] && grep -qx 'KILL 1601' "$KILL_LOG"; then
  pass "46. --json keeps stdout a JSON array of the 4 orphans, SPARED on stderr; red control without the spare lists and kills the owner's browser"
else
  fail "46. Owner UI --json / red control (rc=$rc json_ok=$json_ok err=$(cat "$T/json.err") red=$red_out)"
fi

# ---- 47. An agent's headless MCP Chrome is not the owner's UI (SPL-8455 W1) ---
AGENT_PROF="/srv/ui-user/.local/mcp-bot/cr-profile-c-004"
HEADLESS_PROF="/srv/ui-user/.local/mcp-bot/cr-mail-y"
clear_procs
plant_proc 1701 "chrome" "/usr/bin/google-chrome --headless --user-data-dir=$AGENT_PROF --remote-debugging-pipe" "" "$UI_WT" 1
plant_proc 1702 "chrome" "/opt/google/chrome/chrome --type=renderer --user-data-dir=$AGENT_PROF" "" "$UI_WT" 1701
plant_proc 1703 "chrome_crashpad" "/opt/google/chrome/chrome_crashpad_handler --database=$AGENT_PROF/Crashpad" "" "$UI_WT" 1
plant_proc 1704 "chrome" "/usr/bin/google-chrome --headless=new --user-data-dir=$HEADLESS_PROF" "" "$UI_WT" 1
plant_proc 1705 "chrome" "/opt/google/chrome/chrome --type=gpu-process --user-data-dir=$HEADLESS_PROF" "" "$UI_WT" 1704
owner_ui_started 1701 1702 1703 1704 1705
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
red_prof="$T/orphan-process-reap.red-prof.func.sh"
red_hl="$T/orphan-process-reap.red-headless.func.sh"
sed '/\^cr-profile(-|\$) \]\] && return 1$/d' "$FUNC_SH" >"$red_prof"
sed 's/orphan_process_is_headless "\$cmd" && headless=1/:/' "$FUNC_SH" >"$red_hl"
rm -f "$STAMP"
red_prof_out=$( (source "$FUNC_SH"; source "$red_prof"; DRY_RUN=1 do_fleet_orphan_process_reap) 2>&1)
rm -f "$STAMP"
red_hl_out=$( (source "$FUNC_SH"; source "$red_hl"; DRY_RUN=1 do_fleet_orphan_process_reap) 2>&1)
if ((rc == 1)) && [[ "$out" != *"SPARED"* && "$kills" == "KILL 1701 KILL 1702 KILL 1703 KILL 1704 KILL 1705 " ]] &&
  ! cmp -s "$FUNC_SH" "$red_prof" && ! cmp -s "$FUNC_SH" "$red_hl" &&
  [[ "$red_prof_out" == *"SPARED owner-ui tree root=1703 profile=$AGENT_PROF"* && "$red_prof_out" != *"profile=$HEADLESS_PROF"* ]] &&
  [[ "$red_hl_out" == *"SPARED owner-ui tree root=1704 profile=$HEADLESS_PROF"* && "$red_hl_out" != *"profile=$AGENT_PROF"* ]]; then
  pass "47. Agent headless Chrome on cr-profile-c-004 (root, child, crashpad) and a --headless root on cr-mail-y (with child): listed and killed, none SPARED; red controls: without the cr-profile rule its crashpad is SPARED, without the headless rule cr-mail-y is"
else
  fail "47. Headless agent Chrome (rc=$rc kills=$kills out=$out red_prof=$red_prof_out red_hl=$red_hl_out)"
fi

# ---- 48-50. The owner's UI user is spared (SPL-8509) -------------------------
UI_NAME="$(id -un)" UI_UID="$(id -u)"
OTHER_UID=$((UI_UID + 1))
plant_ui_user() {
  clear_procs
  plant_proc 1801 "chromium" "/usr/lib/chromium/chromium --user-data-dir=/srv/ui-user/.config/chromium --ozone-platform=wayland" "" "$UI_WT" 1
  plant_proc 1802 "node" "node serve.js" "" "$UI_WT" 1
  owner_ui_started 1801 1802
  printf 'Name:\tchromium\nUid:\t%s\t%s\t%s\t%s\n' "$UI_UID" "$UI_UID" "$UI_UID" "$UI_UID" >"$PROC/1801/status"
  printf 'Name:\tnode\nUid:\t%s\t%s\t%s\t%s\n' "$OTHER_UID" "$OTHER_UID" "$OTHER_UID" "$OTHER_UID" >"$PROC/1802/status"
}
plant_ui_user
printf 'SPOOL_BOX_USER=box-u\nSPOOL_AGENT_USER=agent-u\nSPOOL_UI_USER=%s\n' "$UI_NAME" >"$SPOOL_BOX_ENV"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
rm -f "$STAMP"
env_out=$(ORPHAN_UI_USER="$UI_UID" SPOOL_BOX_ENV="$T/none.env" run_check 1 2>&1); env_rc=$?
if ((rc == 1 && env_rc == 1)) && [[ "$out" == *"SPARED owner-ui user=$UI_NAME uid=$UI_UID pids=1801"* && "$out" != *"orphan pid=1801"* &&
  "$out" == *"orphan pid=1802"* && "$kills" == "KILL 1802 " &&
  "$env_out" == *"SPARED owner-ui user=$UI_UID uid=$UI_UID pids=1801"* && "$env_out" != *"orphan pid=1801"* ]]; then
  pass "48. A process of the owner's UI user (box.env SPOOL_UI_USER, or ORPHAN_UI_USER as a uid) in a retired worktree: SPARED, never listed or killed; the other uid's orphan is"
else
  fail "48. Owner UI user spare (rc=$rc env_rc=$env_rc kills=$kills out=$out env_out=$env_out)"
fi

rm -f "$STAMP"
json_out=$(run_check 1 --json 2>"$T/json.err"); rc=$?
json_ok=$(python3 -c "import json, sys; d=json.loads(sys.stdin.read()); print([x['pid'] for x in d] == [1802])" <<<"$json_out" 2>/dev/null || echo "False")
red_func="$T/orphan-process-reap.red-user.func.sh"
sed 's/\[\[ -n "\$ui_uid" && "\$(orphan_process_uid "\$1" "\$2")" == "\$ui_uid" \]\] || return 1/return 1/' "$FUNC_SH" >"$red_func"
: >"$KILL_LOG"; rm -f "$STAMP"
red_out=$( (source "$FUNC_SH"; source "$red_func"; DRY_RUN=0 ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" do_fleet_orphan_process_reap) 2>&1)
if ((rc == 1)) && [[ "$json_ok" == True && "$(cat "$T/json.err")" == *"SPARED owner-ui user=$UI_NAME"* ]] &&
  ! cmp -s "$FUNC_SH" "$red_func" && [[ "$red_out" == *"orphan pid=1801"* ]] && grep -qx 'KILL 1801' "$KILL_LOG"; then
  pass "49. --json keeps stdout the one orphan, SPARED user= on stderr; red control without the user rule lists and kills the owner's browser"
else
  fail "49. Owner UI user --json / red control (rc=$rc json_ok=$json_ok err=$(cat "$T/json.err") red=$red_out)"
fi

off_ok=1 off_log=""
for env_case in "SPOOL_BOX_USER=$UI_NAME" "SPOOL_AGENT_USER=$UI_NAME" "SPOOL_AGENT_USER=$UI_UID" "SPOOL_UI_USER=0" "SPOOL_UI_USER=no-such-user-x9"; do
  if [[ "$env_case" == SPOOL_UI_USER=* ]]; then
    printf 'SPOOL_BOX_USER=box-u\n%s\n' "$env_case" >"$SPOOL_BOX_ENV"
  else
    printf 'SPOOL_UI_USER=%s\n%s\n' "$UI_NAME" "$env_case" >"$SPOOL_BOX_ENV"
  fi
  : >"$KILL_LOG"; rm -f "$STAMP"
  out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
  kills=$(sort "$KILL_LOG" | tr '\n' ' ')
  if ! ((rc == 1)) || [[ "$out" != *"INFO owner-ui user rule off:"* || "$out" == *"SPARED"* || "$kills" != "KILL 1801 KILL 1802 " ]]; then
    off_ok=0; off_log+=" [$env_case rc=$rc kills=$kills out=$out]"
  fi
done
: >"$SPOOL_BOX_ENV"
if ((off_ok)); then
  pass "50. UI user rule off (INFO line, the browser listed and killed) when it is the box user, the agent user (by name or uid), root, or no user"
else
  fail "50. UI user rule off cases:$off_log"
fi

# ---- 51-52. The owner UI browser's crashpad handler is spared (SPL-8509 W1) --
CP_DB="/srv/ui-user/.config/chromium/Crash Reports"
plant_ui_crashpad() {
  clear_procs
  plant_proc 1901 "chromium" "/usr/lib/chromium/chromium --user-data-dir=$UI_PROF --remote-debugging-port=9341" "" "$UI_WT" 1
  plant_proc 1903 "chromium" "/usr/lib/chromium/chromium --type=renderer --crashpad-handler-pid=1902 --user-data-dir=$UI_PROF" "" "$UI_WT" 1901
  plant_proc 1902 "chrome_crashpad" "/usr/lib/chromium/chrome_crashpad_handler --monitor-self --database=$CP_DB --annotation=plat=Linux" "" "$UI_WT" 1
  plant_proc 1904 "chrome_crashpad" "/usr/lib/chromium/chrome_crashpad_handler --no-periodic-tasks --database=$CP_DB --annotation=plat=Linux" "" "$UI_WT" 1
  plant_proc 1905 "chrome_crashpad" "/usr/lib/chromium/chrome_crashpad_handler --monitor-self --database=/srv/other/Crash Reports" "" "$UI_WT" 1
  owner_ui_started 1901 1902 1903 1904 1905
  # 1905 starts one tick later: not the twin of 1902, and the kill recheck has its start
  local pid st
  read -ra st <"$PROC/1905/stat"; st[21]=$((st[21] + 1)); echo "${st[*]}" >"$PROC/1905/stat"
  for pid in 1901 1902 1903 1904; do
    printf 'Name:\tx\nUid:\t%s\t%s\t%s\t%s\n' "$UI_UID" "$UI_UID" "$UI_UID" "$UI_UID" >"$PROC/$pid/status"
  done
  printf 'Name:\tx\nUid:\t%s\t%s\t%s\t%s\n' "$OTHER_UID" "$OTHER_UID" "$OTHER_UID" "$OTHER_UID" >"$PROC/1905/status"
}
plant_ui_crashpad
: >"$SPOOL_BOX_ENV"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
red_func="$T/orphan-process-reap.red-crashpad.func.sh"
sed 's/ui_root="\$(orphan_process_owner_ui_crashpad "\$1" "\$2")"; then/false; then/' "$FUNC_SH" >"$red_func"
: >"$KILL_LOG"; rm -f "$STAMP"
red_out=$( (source "$FUNC_SH"; source "$red_func"; DRY_RUN=0 ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" do_fleet_orphan_process_reap) 2>&1)
red_kills=$(sort "$KILL_LOG" | tr '\n' ' ')
if ((rc == 1)) && [[ "$out" == *"SPARED owner-ui tree root=1902 profile=$UI_PROF pids=1902,1904"* && "$out" != *"orphan pid=1902"* &&
  "$out" != *"orphan pid=1904"* && "$out" == *"orphan pid=1905"* && "$kills" == "KILL 1905 " && "$out" != *"SPARED owner-ui user="* ]] &&
  ! cmp -s "$FUNC_SH" "$red_func" && [[ "$red_out" == *"orphan pid=1902"* && "$red_kills" == "KILL 1902 KILL 1904 KILL 1905 " ]]; then
  pass "51. Rule 5 OFF: the owner browser's re-parented crashpad handler (named by --crashpad-handler-pid) and its monitor twin are SPARED, never listed or killed; an unnamed handler is; red control without the link kills both"
else
  fail "51. Owner UI crashpad, rule 5 off (rc=$rc kills=$kills red_kills=$red_kills out=$out red=$red_out)"
fi

printf 'SPOOL_BOX_USER=box-u\nSPOOL_AGENT_USER=agent-u\nSPOOL_UI_USER=%s\n' "$UI_NAME" >"$SPOOL_BOX_ENV"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
: >"$SPOOL_BOX_ENV"
if ((rc == 1)) && [[ "$out" == *"SPARED owner-ui tree root=1902 profile=$UI_PROF pids=1902,1904"* && "$out" != *"orphan pid=1902"* &&
  "$out" != *"orphan pid=1904"* && "$out" == *"orphan pid=1905"* && "$kills" == "KILL 1905 " ]]; then
  pass "52. Rule 5 ON: the owner browser's crashpad handler and twin are still SPARED as its tree; the other uid's unnamed handler is listed and killed"
else
  fail "52. Owner UI crashpad, rule 5 on (rc=$rc kills=$kills out=$out)"
fi

# ---- 53-55. Live seat notice strips, spool-dir args, and tmux panes (SPL-7818)
# 53: notice strips (spool-notice-pane.sh, subshell, tail -F, helper) of live
# seat c-500 with cwd in retired worktree c-004 (both /var/spool-hub and a
# desk sidecar log path) are never orphans or killed; a real leftover (fake
# claude under python hold-pty.py) and a retired seat's strip in c-004 are.
clear_procs
plant_proc 2001 "bash" "bash /opt/csi/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notice-pane.sh --log /var/spool-hub/c-500/.pokes/notices.log --max 50" "" "$UI_WT" 1
plant_proc 2002 "tail" "tail -n +1 -F /var/spool-hub/c-500/.pokes/notices.log" "" "$UI_WT" 2001
plant_proc 2003 "bash" "bash /opt/csi/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notice-pane.sh --log /var/spool-hub/c-500/.pokes/notices.log --max 50" "" "$UI_WT" 2001
plant_proc 2004 "sort" "sort -s -k1,1g" "" "$UI_WT" 2001
plant_proc 2005 "bash" "bash /opt/csi/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notice-pane.sh --log /var/lib/csi-spl/cloud/dev/desk/pc/spool/c-500/.pokes/notices.log --max 50" "" "$UI_WT (deleted)" 1
plant_proc 2006 "tail" "tail -n +1 -F /var/lib/csi-spl/cloud/dev/desk/pc/spool/c-500/.pokes/notices.log" "" "$UI_WT (deleted)" 2005
plant_proc 2007 "python3" "python3 hold-pty.py" "" "$UI_WT" 1
plant_proc 2008 "claude" "claude --dangerously-skip-permissions" "" "$UI_WT" 2007
plant_proc 2009 "bash" "bash /opt/csi/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notice-pane.sh --log /var/spool-hub/c-004/.pokes/notices.log --max 50" "" "$UI_WT" 1
owner_ui_started 2001 2002 2003 2004 2005 2006 2007 2008 2009
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
if ((rc == 1)) && [[ "$out" != *"orphan pid=2001"* && "$out" != *"orphan pid=2002"* &&
  "$out" != *"orphan pid=2003"* && "$out" != *"orphan pid=2004"* &&
  "$out" != *"orphan pid=2005"* && "$out" != *"orphan pid=2006"* &&
  "$out" == *"orphan pid=2007"* && "$out" == *"orphan pid=2008"* && "$out" == *"orphan pid=2009"* &&
  "$kills" == "KILL 2007 KILL 2008 KILL 2009 " ]]; then
  pass "53. Live seat notice strips (spool-hub and desk sidecar, cwd in retired worktree): not flagged or killed; fake claude leftover and retired seat strip are"
else
  fail "53. Live seat notice strips (rc=$rc kills=$kills out=$out)"
fi

# 54: args naming a live agent's spool dir (/var/spool-hub/<live id>/...),
# boundary near-misses, retired spool dir, and test fixture guard.
clear_procs
plant_proc 2101 "cat" "cat /var/spool-hub/c-500/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2102 "cat" "cat --path=/var/spool-hub/c-500/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2103 "cat" "cat /tmp/var/spool-hub/c-500/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2104 "cat" "cat /var/spool-hub/xc-500/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2105 "cat" "cat /var/spool-hub/c-500x/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2106 "cat" "cat /var/spool-hub/c-5001/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2107 "cat" "cat /var/spool-hub/c-004/inbox/msg.json" "" "$UI_WT" 1
plant_proc 2108 "bash" "bash /opt/csi/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notice-pane.sh --log /var/spool-hub/c-500/.pokes/notices.log" "" "$UI_WT" 1
printf 'SPOOL_TEST=1\0PATH=/bin\0' >"$PROC/2108/environ"
owner_ui_started 2101 2102 2103 2104 2105 2106 2107 2108
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
if ((rc == 1)) && [[ "$out" != *"orphan pid=2101"* && "$out" != *"orphan pid=2102"* &&
  "$out" == *"orphan pid=2103"* && "$out" == *"orphan pid=2104"* && "$out" == *"orphan pid=2105"* &&
  "$out" == *"orphan pid=2106"* && "$out" == *"orphan pid=2107"* &&
  "$out" == *"orphan pid=2108"*"kind=test-fixture"* &&
  "$kills" == "KILL 2103 KILL 2104 KILL 2105 KILL 2106 KILL 2107 KILL 2108 " ]]; then
  pass "54. Live spool-dir args spared (exact and =path); boundary near-misses, retired dir, and SPOOL_TEST=1 fixture stay flagged"
else
  fail "54. Spool-dir args and boundaries (rc=$rc kills=$kills out=$out)"
fi

# 55: a process (or its ancestor) whose tmux pane belongs to a live window
# is never an orphan, whatever its cwd; retiring or dead panes stay flagged.
clear_procs
plant_proc 2201 "bash" "bash -c 'sleep 600'" "" "$UI_WT" 1
plant_proc 2202 "tail" "tail -n +1 -F /tmp/some.log" "" "$UI_WT" 2201
plant_proc 2203 "node" "node helper.mjs" "" "$UI_WT" 1
plant_proc 2204 "bash" "bash -c 'sleep 600'" "" "$UI_WT" 1
plant_proc 2205 "bash" "bash -c 'sleep 600'" "" "$UI_WT" 1
owner_ui_started 2201 2202 2203 2204 2205
printf '2201\t0\t=c-500\t=c-500@PC\n2203\t0\t=\t=c-500@PC\n2204\t0\t=\t=c-004-1200Z-retiring\n2205\t1\t=c-500\t=c-500@PC\n' >"$TMUX_PANES"
: >"$KILL_LOG"; rm -f "$STAMP"
out=$(ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
: >"$TMUX_PANES"
kills=$(sort "$KILL_LOG" | tr '\n' ' ')
if ((rc == 1)) && [[ "$out" != *"orphan pid=2201"* && "$out" != *"orphan pid=2202"* &&
  "$out" != *"orphan pid=2203"* && "$out" == *"orphan pid=2204"* && "$out" == *"orphan pid=2205"* &&
  "$kills" == "KILL 2204 KILL 2205 " ]]; then
  pass "55. Live tmux pane and its child spared despite retired cwd; retiring window and dead pane stay flagged"
else
  fail "55. Live tmux pane (rc=$rc kills=$kills out=$out)"
fi

# ---- 56-61. The agent user's processes, read through sudo (SPL-9487) ---------
# $PROC is what the box user sees: a cwd ls prints with no " -> " (a plain file
# here) and no environ. $AGENT_VIEW is what the agent user sees of the same pids.
AGENT_VIEW="$T/agent-view" SUDO_CALLS="$T/sudo-calls.log" SUDO_OK="$T/sudo-ok"
AGENT_USER_NAME=daemon AGENT_USER_UID="$(id -u daemon)" UI2_UID=$(($(id -u) + 7))
export AGENT_VIEW SUDO_CALLS SUDO_OK
cat >"$BIN/sudo" <<'SEOF'
#!/bin/bash
printf '%s\n' "$*" >>"$SUDO_CALLS"
[[ -e "$SUDO_OK" && "$1" == -n && "$2" == -u ]] || exit 1
shift 3
"${@/#$ORPHAN_PROC_DIR\//$AGENT_VIEW/}" | sed -z "s#$AGENT_VIEW/#$ORPHAN_PROC_DIR/#g"
SEOF
chmod 755 "$BIN/sudo"
AGENT_ENV="$T/agent-box.env"
printf 'SPOOL_BOX_USER=box-u\nSPOOL_AGENT_USER=%s\nSPOOL_UI_USER=%s\n' "$AGENT_USER_NAME" "$UI2_UID" >"$AGENT_ENV"

# plant_hidden <pid> <uid> <cwd> <environ, \0 as in printf> [cmdline] [comm] [start]
plant_hidden() {
  local pid="$1" uid="$2"
  plant_proc "$pid" "${6:-chrome}" "${5:-/opt/google/chrome/chrome --headless}" "" "" 1
  plant_started "$pid" "${6:-chrome}" "${7:-2026-10-02T11:00:00Z}"
  printf 'Name:\tx\nUid:\t%s\t%s\t%s\t%s\n' "$uid" "$uid" "$uid" "$uid" >"$PROC/$pid/status"
  rm -f "${PROC:?}/${pid:?}/environ"
  : >"$PROC/$pid/cwd"
  mkdir -p "$AGENT_VIEW/$pid"
  ln -s "$3" "$AGENT_VIEW/$pid/cwd"
  # shellcheck disable=SC2059  # the \0 separators come in the format
  printf "$4" >"$AGENT_VIEW/$pid/environ"
}
clear_hidden() {
  clear_procs
  mkdir -p "$AGENT_VIEW"
  find "${AGENT_VIEW:?}" -mindepth 1 -delete
  : >"$SUDO_CALLS"; : >"$SUDO_OK"; : >"$KILL_LOG"
  rm -f "${STAMP:?}"
}
listed() { grep -o 'orphan pid=[0-9]*' <<<"$1" | cut -d= -f2 | sort -n | tr '\n' ' '; }

plant_agent_basic() {
  clear_hidden
  plant_hidden 2301 "$AGENT_USER_UID" "$UI_WT" 'X=1\0'
  plant_hidden 2302 "$AGENT_USER_UID" "/opt/csi/csi-spl-wt/c-500/x" 'X=1\0'
  plant_hidden 2303 "$AGENT_USER_UID" "$UI_WT" 'X=1\0' "" "" "2026-10-02T13:00:00Z"
  plant_hidden 2304 "$UI2_UID" "$UI_WT" 'X=1\0' "/usr/lib/chromium/chromium"
}
plant_agent_basic
out=$(SPOOL_BOX_ENV="$AGENT_ENV" run_check 1 2>&1); rc=$?
calls=$(wc -l <"$SUDO_CALLS")
if ((rc == 1 && calls == 3)) && [[ "$(listed "$out")" == "2301 " &&
  "$out" == *"orphan pid=2301"*"agent=c-004"*"provenance=retired-worktree:$UI_WT "* &&
  "$out" == *"could not read the cwd of 1 process(es), not checked by cwd: uid $UI2_UID: 1"* ]] &&
  ! grep -vqE "^-n -u $AGENT_USER_NAME (ls -l|grep -s) " "$SUDO_CALLS" && ! grep -q '/2304/' "$SUDO_CALLS"; then
  pass "56. Agent-user process with an unreadable cwd in a retired id's kept worktree: listed; a live id's, one started after the retire and the owner's UI user's are not; 3 read-only sudo calls for all pids"
else
  fail "56. Agent-user cwd (rc=$rc calls=$(cat "$SUDO_CALLS") out=$out)"
fi

# 2407 is a live seat's pane; 2402 has no readable environ, 2403 no start time,
# 2404 a retire row with no time; 2401 names a live id, 2408 another lane's id
plant_agent_closed() {
  clear_hidden
  plant_hidden 2401 "$AGENT_USER_UID" "$UI_WT" 'X=1\0SPOOL_AGENT_ID=c-500@PC\0'
  plant_hidden 2402 "$AGENT_USER_UID" "$UI_WT" 'X=1\0'
  rm -f "${AGENT_VIEW:?}/2402/environ"
  plant_hidden 2403 "$AGENT_USER_UID" "$UI_WT" 'X=1\0'
  echo "2403 (chrome) S 1 0 0" >"$PROC/2403/stat"
  plant_hidden 2404 "$AGENT_USER_UID" "/opt/csi/csi-spl-wt/c-436" 'X=1\0'
  plant_hidden 2405 "$AGENT_USER_UID" "$UI_WT" 'X=1\0' "/usr/lib/chromium/chromium --user-data-dir=$UI_PROF"
  plant_hidden 2406 "$AGENT_USER_UID" "$UI_WT" 'X=1\0' "tmux -S /tmp/tmux-1/default" "tmux: server"
  plant_hidden 2407 "$AGENT_USER_UID" "$UI_WT" 'X=1\0' "bash"
  plant_hidden 2408 "$AGENT_USER_UID" "/tmp/r7-c-004-review" 'AGENT_ID=q-777\0'
}
printf 'c-436\tclaude\t%%1\t/w\t20261002T080000Z\n' >>"$RETIRED_TSV"
printf '2407\t0\t=c-500\t=c-500@PC\n' >"$TMUX_PANES"
plant_agent_closed
out=$(SPOOL_BOX_ENV="$AGENT_ENV" ORPHAN_PROCESS_KILL=1 ORPHAN_PROCESS_KILL_CMD="$BIN/kill-stub" run_check 0 2>&1); rc=$?
if ((rc == 0)) && [[ -z "$(listed "$out")" && ! -s "$KILL_LOG" && "$out" == *"SPARED owner-ui tree root=2405"* &&
  "$out" == *"orphan-process OK: 0 orphan processes found"* ]]; then
  pass "57. Every spare rule holds for an agent-user read, and an unreadable environ, start or retire time fails closed: none listed or killed"
else
  fail "57. Agent-user spare rules (rc=$rc kills=$(cat "$KILL_LOG") out=$out)"
fi

clear_hidden
plant_hidden 2501 "$AGENT_USER_UID" "/srv/x" 'NOTE=planted-value\0AGENT_ID=c-004\0'
plant_hidden 2502 "$AGENT_USER_UID" "/tmp/r7-c-004-review" 'NOTE=planted-value\0'
plant_hidden 2503 "$AGENT_USER_UID" "$UI_WT" 'NOTE=planted-value\0SPOOL_TEST=1\0'
plant_hidden 2504 "$AGENT_USER_UID" "/srv/x" 'NOTE=a\nAGENT_ID=c-004\0'
out=$(SPOOL_BOX_ENV="$AGENT_ENV" run_check 1 2>&1); rc=$?
if ((rc == 1)) && [[ "$(listed "$out")" == "2501 2502 2503 " && "$out" == *"pid=2501"*"provenance=retired-agent:c-004 "* &&
  "$out" == *"pid=2502"*"provenance=retired-tmp-clone:"* && "$out" == *"pid=2503"*"kind=test-fixture"* &&
  "$out" != *planted-value* ]]; then
  pass "58. The agent user's environ: a retired AGENT_ID alone is listed, a tmp clone too, SPOOL_TEST=1 is a test-fixture, an id inside another value is no id, no environ value printed"
else
  fail "58. Agent-user environ (rc=$rc out=$out)"
fi

plant_agent_basic
printf 'Name:\tx\nUid:\t0\t0\t0\t0\n' >"$PROC/2302/status"
rm -f "${SUDO_OK:?}"
deny_ok=1 deny_log=""
want="WARN orphan-process could not read the cwd of 4 process(es), not checked by cwd: uid 0: 1, uid $AGENT_USER_UID: 2, uid $UI2_UID: 1"
for who in "$AGENT_USER_NAME" "" root "$(id -un)" no-such-user-x9; do
  printf 'SPOOL_AGENT_USER=%s\n' "$who" >"$T/deny.env"
  : >"$SUDO_CALLS"
  out=$(SPOOL_BOX_ENV="$T/deny.env" run_check 1 2>&1); rc=$?
  deny_n=$(wc -l <"$SUDO_CALLS")
  [[ "$who" == "$AGENT_USER_NAME" ]] && want_n=1 || want_n=0
  if ((rc != 0 || deny_n != want_n)) || [[ "$out" != *"$want"* || "$out" == *"orphan-process OK"* ||
    "$out" != *"0 orphan processes found, but the cwd of 4 of 4 pids could not be read"* ]]; then
    deny_ok=0; deny_log+=" [user='$who' rc=$rc sudo calls=$deny_n out=$out]"
  fi
done
if ((deny_ok)); then
  pass "59. sudo refused (one try), or the agent user unset, root, the caller or unknown (no try): rc 0, the count per owner uid, and no OK line"
else
  fail "59. No agent-user read:$deny_log"
fi

plant_agent_basic
json_out=$(SPOOL_BOX_ENV="$AGENT_ENV" run_check 1 --json 2>"$T/json.err"); rc=$?
json_ok=$(python3 -c "import json, sys; d=json.loads(sys.stdin.read()); print([x['pid'] for x in d] == [2301])" <<<"$json_out" 2>/dev/null || echo "False")
if ((rc == 1)) && [[ "$json_ok" == True && "$(cat "$T/json.err")" == *"could not read the cwd of 1 process(es)"* ]]; then
  pass "60. --json: the array holds the agent user's orphan, the could-not-read line is on stderr"
else
  fail "60. Agent-user --json (rc=$rc json=$json_out err=$(cat "$T/json.err"))"
fi

# 61: <sed that removes a guard>|<the pids then listed>
red_ok=1 red_log="" red_n=0
while IFS='|' read -r red_sed red_want; do
  red_n=$((red_n + 1))
  red_func="$T/orphan-process-reap.red-agent.func.sh"
  sed "$red_sed" "$FUNC_SH" >"$red_func"
  plant_agent_closed
  red_out=$( (source "$FUNC_SH"; source "$red_func"; SPOOL_BOX_ENV="$AGENT_ENV" DRY_RUN=1 do_fleet_orphan_process_reap) 2>&1)
  if cmp -s "$FUNC_SH" "$red_func" || [[ "$(listed "$red_out")" != "$red_want " ]]; then
    red_ok=0; red_log+=" [$red_sed: listed '$(listed "$red_out")' want '$red_want']"
  fi
done <<'REDS'
s/\[\[ -n "${agent_env_ok\[$cand_pid\]:-}" && /[[ /|2402
s/ && unknown=0$//;s/ && -n "${orphan_start\[$cand_pid\]:-}" \]\]/ ]]/|2403 2404
s/^    ((${#agent_env_lines\[@\]})) && .*$/    :/|2401
s/env_raw="${agent_env_ids\[$c_pid\]:-}"/env_raw=""/|2408
REDS
if ((red_ok && red_n == 4)); then
  pass "61. Red controls: without the environ check, the known-time checks, the active-id environ or the clone's environ id, each lists the process it spares"
else
  fail "61. Red controls ($red_n run):$red_log"
fi
sed -i '/^c-436/d' "$RETIRED_TSV"; : >"$TMUX_PANES"; rm -f "${BIN:?}/sudo"

rm -f "$STAMP"; unset KILL_LOG_FILE

echo "=========================================="
echo "orphan-process-reap: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
