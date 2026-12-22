#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the watchdog's file reads in Go (SPL-8806, spec 206 Go port slice
# 1): `spool watchdog gather` (internal/wdgather), called once a tick by
# spl_wd_go_gather (spl-wd-go-gather.func.sh), writes the same context files
# as the bash spl_wd_gather_files, and the bash path stays the fallback.
# Two sandboxes built alike (the wd-fork-budget agents plus the edge files
# below, every mtime pinned), one tick each:
#   1. parity: every agent's ctx dir is the same file for file, Go vs bash
#      (.go and the two hand-back files aside), and so are the verdict lines
#   2. the Go path ran: every agent's ctx has .go = the tick, and the spool
#      binary was called for gather ONCE for the 9 agents (a counting wrapper)
#   3. no binary (SPOOL_BIN=/bin/false): the bash path, the same verdicts, no .go
#   4. an older binary (its probe answers another protocol): the bash path
#   5. a gather that fails: the bash path for every agent, the same
#      verdicts, and wd.log names the failed call
#   6. red control: a gather that writes one wrong file is caught by the
#      comparison of case 1 (the diff is not blind)
#   7. SPL-9023: run FROM a snapshot tree (wd/code/<sha>/, no csi-spl-api),
#      SPOOL_BIN unset, an old spool on PATH and in ~/.local/bin: the
#      watchdog takes the SOURCE checkout's build (WD_UPD_SRC), the Go path runs
#   8. the same with no build in the source checkout: the bash path, and
#      wd.log has ONE "GO off" line naming the old binary and why (no silent
#      fallback); a second tick, same reason, adds none
#------------------------------------------------------------------------------
# shellcheck disable=SC2016 # the stubs and fakes read $SB when they run
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { echo "FAIL: spool build"; exit 1; }
FX="$TEST_DIR/fixtures/wd-situations"
T0=1800000000
mkdir -p "$T/bin"
cat > "$T/bin/tmux" <<'STUB'
#!/usr/bin/env bash
cmd="$1"; shift; tgt=""
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -F) shift 2 ;; *) shift ;; esac; done
case "$cmd" in
  list-panes) cat "$SB/tmux/panes" ;;
  list-clients) cat "$SB/tmux/clients" 2>/dev/null ;;
  capture-pane) [ -f "$SB/tmux/screen.$tgt" ] || exit 1; cat "$SB/tmux/screen.$tgt" ;;
esac
STUB
printf '#!/usr/bin/env bash\ncat "$SB/ps"\n' > "$T/bin/ps"
printf '#!/usr/bin/env bash\necho "send $*" >> "$SB/sent"\n' > "$T/bin/send"
printf '#!/usr/bin/env bash\necho "takeover $ID" >> "$SB/takeovers"\n' > "$T/bin/takeover"
printf '#!/usr/bin/env bash\ncat "$SB/tr.$1" 2>/dev/null\n' > "$T/bin/tr"
# the binary behind a counting wrapper; the later cases' fakes
printf '#!/bin/sh\n[ "$1 $2" = "watchdog gather" ] && echo x >> "$SB/gathers"\nexec "%s" "$@"\n' "$BIN" > "$T/bin/spool-count"
printf '#!/bin/sh\n[ "$2" = probe ] && echo "wd-gather 0"\nexit 0\n' > "$T/bin/spool-old"
printf '#!/bin/sh\n[ "$2" = probe ] && { echo "wd-gather 1"; exit 0; }\nexit 3\n' > "$T/bin/spool-fail"
printf '#!/bin/sh\n"%s" "$@" || exit\n[ "$2" = gather ] && echo bogus > "$SB/spool/dispatch/wd/ctx/c-907/proc_comm"\nexit 0\n' "$BIN" > "$T/bin/spool-bad"
chmod +x "$T/bin/"*

# sandbox SB: nine agents, every file a gather reads, every mtime pinned
sandbox() {
  local SB="$1" S="$1/spool" n=0 id pid sh scr
  mkdir -p "$SB/proc" "$SB/tmux" "$S/dispatch" "$S/peer/c-903" "$S/.poke-lock"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
  : > "$SB/ps"; : > "$SB/tmux/panes"; : > "$S/registry.tsv"
  for scr in idle working modal-default-mode modal-autocompact modal-mention trust limit-reset s9-unknown-dialog; do
    n=$((n + 1)); id="c-9$(printf %02d "$n")"; pid=$((4000 + n)); sh=$((5000 + n))
    mkdir -p "$S/$id/inbox" "$S/$id/outbox" "$S/$id/lifetime" "$SB/proc/$pid"
    printf '%%%s\t%s\t$%s\t%s@box1 a lane\tclaude\t@%s\n' "$n" "$sh" "$n" "$id" "$n" >> "$SB/tmux/panes"
    printf '%s 1 3600 sh\n%s %s 3600 claude\n' "$sh" "$pid" "$sh" >> "$SB/ps"
    cp "$FX/$scr.pane" "$SB/tmux/screen.%$n"
    printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$SB/proc/$pid/environ"
    printf 'claude\0--resume\0' > "$SB/proc/$pid/cmdline"
    echo '{"type":"assistant","timestamp":"2027-01-15T07:59:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$SB/tr.$pid"
    printf '{"id":"%s","pid":%s,"state":"%s","ts":"2027-01-15T07:59:00Z","progress_ts":"2027-01-15T07:59:00Z"}\n' \
      "$id" "$pid" "$( (( n % 2 )) && echo working || echo idle)" > "$S/$id/heartbeat.json"
    printf '%s\tclaude\t%%%s\t%s\n' "$id" "$n" "$SB" >> "$S/registry.tsv"
    printf '{"v":1,"kind":"result","from":"%s","to":"c-001","task_id":"t-%s"}\n' "$id" "$n" > "$S/$id/outbox/m1.json"
    printf '{"v":1,"kind":"task","from":"c-001","to":"%s","task_id":"t-%s"}\n' "$id" "$n" > "$S/$id/inbox/m0.json"
  done
  # the edges: logs past their tail, a pid not the heartbeat's, a seat with a
  # held job, a gone rundir, done/rebirth and two started forms, odd inbox
  # files, a gate under the harness, a client on the window, a poke stamp
  for n in $(seq 1 250); do echo "{\"n\":$n}"; done > "$S/c-901/heartbeat.log"
  printf 'typed %s\n' $(seq 1 59) > "$S/c-901/lifetime/input.log"; printf 'typed 60' >> "$S/c-901/lifetime/input.log"
  sed -i 's/"pid":4002/"pid":"9999"/' "$S/c-902/heartbeat.json"
  printf 'c-903 seat\nc-909 seat\n' > "$S/peer/seats"; echo "m-held-1" > "$S/peer/c-903/held"
  printf 'c-904\tclaude\t\t/nonexistent/wd-go-gather/c-904\n' >> "$S/registry.tsv"
  touch -d "@$((T0 - 500))" "$S/c-905/lifetime/done"; touch -d "@$((T0 - 400))" "$S/c-905/lifetime/rebirth"
  echo '{"started":"2027-01-15 07:00:00 UTC"}' > "$S/c-905/lifetime/session.json"
  echo '{"started":"2027-01-15T07:00:00.5+02:00"}' > "$S/c-906/lifetime/session.json"
  echo 'not json' > "$S/c-906/inbox/m2.json"
  echo '{"kind":"note","from":"c 001 @box1"}' > "$S/c-906/inbox/m3.json"
  printf '6007 4007 30 bash\n' >> "$SB/ps"; mkdir -p "$SB/proc/6007"
  printf 'bash\0./run\0-a\0do_check_pre_push\0' > "$SB/proc/6007/cmdline"
  printf '$8 %s @8\n$8 %s @9\n' "$((T0 - 40))" "$((T0 - 5))" > "$SB/tmux/clients"
  echo "$((T0 - 90))" > "$S/.poke-lock/pane-_8.last"
  find "$S" -path "$S/c-905/lifetime" -prune -o -exec touch -h -d "@$((T0 - 100))" {} + 2>/dev/null
}

# wd SB NOW SPOOL_BIN [env...]: one tick; its verdict lines
wd() {
  local SB="$1" now="$2" bin="$3"; shift 3
  env SB="$SB" PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$SB/spool" SPOOL_BOX_ENV="$SB/spool/box.env" LEASE_PROC_ROOT="$SB/proc" \
    LOGIN_STATE_DIR="$SB/no-login-check" WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" \
    WD_TAKEOVER_CMD="$T/bin/takeover" LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="$now" WD_TICKS=1 WD_TICK=100 \
    DRY_RUN=1 SPOOL_BIN="$bin" "$@" bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1 | grep -E '^[a-z]-[0-9]{3} '
}
ctx() { echo "$1/spool/dispatch/wd/ctx"; }
same_ctx() { diff -r -x .go -x .rundir_check -x .started "$(ctx "$1")" "$(ctx "$2")"; }
gos() { local d c=0; for d in "$(ctx "$1")"/*/; do [[ "$(cat "$d/.go" 2>/dev/null)" == "$2" ]] && c=$((c + 1)); done; echo "$c"; }

for k in go sh old fail bad; do sandbox "$T/$k"; done
v_go="$(wd "$T/go" "$T0" "$T/bin/spool-count")"
v_sh="$(wd "$T/sh" "$T0" /bin/false)"
nag="$(grep -c . <<<"$v_go")"

# 1. parity
if d="$(same_ctx "$T/go" "$T/sh")" && [[ "$v_go" == "$v_sh" && "$nag" == 9 ]]; then
  pass "1 parity: 9 agents' ctx dirs and verdict lines are the same, Go vs bash"
else
  fail "1 parity: ctx diff: $d | go: $v_go | bash: $v_sh"
fi
grep -qx '/nonexistent/wd-go-gather/c-904' "$(ctx "$T/go")/c-904/rundir_gone" && grep -qx "$((T0 - 500))" "$(ctx "$T/go")/c-905/done" &&
  [[ "$(cat "$(ctx "$T/go")/c-905/session_start")" == "$(date -u -d '2027-01-15 07:00:00 UTC' +%s)" ]] &&
  grep -q '^6007 bash ./run -a do_check_pre_push' "$(ctx "$T/go")/c-907/gate" && grep -qx 40 "$(ctx "$T/go")/c-908/client_age" &&
  [[ "$(wc -l < "$(ctx "$T/go")/c-901/hblog")" == 200 && ! -e "$(ctx "$T/go")/c-902/heartbeat" ]] &&
  pass "1b the edges were read: rundir_gone, done, a date -d start, the gate, a client, hblog's 200, no foreign heartbeat" ||
  fail "1b an edge was not read: $(cd "$(ctx "$T/go")" && head c-904/rundir_gone c-905/done c-905/session_start c-907/gate c-908/client_age 2>&1 | tr '\n' ' '; wc -l < c-901/hblog; ls c-902)"

# 2. the Go path ran, once for the tick
g="$(gos "$T/go" "$T0")"; c="$(grep -c . "$T/go/gathers" 2>/dev/null)"
[[ "$g" == 9 && "$c" == 1 ]] && pass "2 Go path: .go on all 9 agents, ONE gather call for the tick" ||
  fail "2 Go path: .go on $g of 9 agents, $c gather call(s)"

# 3. no binary: the bash path
[[ "$(gos "$T/sh" "$T0")" == 0 ]] && pass "3 SPOOL_BIN=/bin/false: the bash path (no .go), verdicts as case 1" ||
  fail "3 SPOOL_BIN=/bin/false: a .go was written"

# 4. an older binary
v="$(wd "$T/old" "$T0" "$T/bin/spool-old")"
[[ "$v" == "$v_sh" && "$(gos "$T/old" "$T0")" == 0 ]] && pass "4 an older spool (probe 'wd-gather 0'): the bash path, the same verdicts" ||
  fail "4 older spool: $v"

# 5. a gather that fails
v="$(wd "$T/fail" "$T0" "$T/bin/spool-fail")"
if [[ "$v" == "$v_sh" && "$(gos "$T/fail" "$T0")" == 0 ]] && same_ctx "$T/fail" "$T/sh" >/dev/null &&
  grep -q 'GO watchdog gather rc=3' "$T/fail/spool/dispatch/wd.log" 2>/dev/null; then
  pass "5 a failed gather (rc 3): the bash reads for every agent, the same verdicts and ctx, wd.log names it"
else
  fail "5 failed gather: $v | log: $(grep GO "$T/fail/spool/dispatch/wd.log" 2>/dev/null)"
fi

# 6. red control: one wrong file is caught by the case 1 comparison
wd "$T/bad" "$T0" "$T/bin/spool-bad" > /dev/null
if d="$(same_ctx "$T/bad" "$T/sh")"; then fail "6 control: a wrong proc_comm passed the comparison: it is blind"
else grep -q 'c-907/proc_comm' <<<"$d" && pass "6 control: a wrong c-907/proc_comm is caught by the comparison" ||
  fail "6 control: the diff did not name c-907/proc_comm: $d"; fi

# 7 + 8. SPL-9023: the snapshot tree the watchdog really runs from (no
# csi-spl-api), an old spool first on PATH and in HOME, SPOOL_BIN unset
SNAP="$T/wd-code/0123456789abcdef0123456789abcdef01234567"
mkdir -p "$SNAP/csi-spl-orc" "$SNAP/csi-spl-iac/lib" "$SNAP/csi-spl-cnf" "$T/oldpath" "$T/home/.local/bin" \
  "$T/src7/csi-spl-api/src/go/spool-hub-api/bin" "$T/src8"
cp -r "$PROJ_ROOT/src" "$SNAP/csi-spl-orc/"
cp -r "$APP_ROOT/csi-spl-iac/lib/bash" "$SNAP/csi-spl-iac/lib/"
cp -r "$APP_ROOT/csi-spl-cnf/csi-spl" "$SNAP/csi-spl-cnf/"
printf '#!/bin/sh\necho "Error: unknown command \\"$1\\" for \\"spool\\"" >&2\nexit 1\n' > "$T/oldpath/spool"
cp "$T/oldpath/spool" "$T/home/.local/bin/spool"
cp "$T/bin/spool-count" "$T/src7/csi-spl-api/src/go/spool-hub-api/bin/spool"
chmod +x "$T/oldpath/spool" "$T/home/.local/bin/spool" "$T/src7/csi-spl-api/src/go/spool-hub-api/bin/spool"
[[ ! -e "$SNAP/csi-spl-api" ]] || fail "7 setup: the snapshot carries a csi-spl-api"
for k in snap7 snap8; do sandbox "$T/$k"; done
snap() { wd "$1" "$T0" "" PROJ_PATH="$SNAP/csi-spl-orc" PATH="$T/oldpath:$PATH" HOME="$T/home" WD_UPD_SRC="$2" WD_SELF_UPDATE=0 "${@:3}"; }
v="$(snap "$T/snap7" "$T/src7")"
g="$(gos "$T/snap7" "$T0")"; c="$(grep -c . "$T/snap7/gathers" 2>/dev/null)"
[[ "$v" == "$v_sh" && "$g" == 9 && "$c" == 1 ]] &&
  pass "7 from a snapshot (no csi-spl-api), old spool on PATH+HOME: the source checkout's build ran, .go on 9, ONE gather" ||
  fail "7 snapshot: .go on $g of 9, $c gather call(s), log: $(grep GO "$T/snap7/spool/dispatch/wd.log" 2>/dev/null)"
v="$(snap "$T/snap8" "$T/src8" WD_TICKS=2 WD_TICK=1 WD_GO_REPROBE=1)"
l="$(grep -c 'GO off' "$T/snap8/spool/dispatch/wd.log" 2>/dev/null)"
if [[ "$(gos "$T/snap8" "$T0")" == 0 && "$l" == 1 ]] &&
  grep 'GO off' "$T/snap8/spool/dispatch/wd.log" | grep -F "$T/oldpath/spool" | grep -F "no build in the source checkout $T/src8" | grep 'unknown command' >/dev/null; then
  pass "8 no build in the source checkout: the bash path, ONE wd.log line names the old binary, its source and its answer"
else
  fail "8 silent or noisy fallback: $l GO off line(s): $(grep GO "$T/snap8/spool/dispatch/wd.log" 2>/dev/null)"
fi

[[ $fails -eq 0 ]] && echo "PASS: all wd-go-gather.tst.sh assertions" || echo "FAIL: $fails wd-go-gather.tst.sh assertion(s)"
exit $((fails > 0))
