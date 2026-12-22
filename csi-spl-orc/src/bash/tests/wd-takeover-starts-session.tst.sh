#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 093 section 8, condition 3 of a box's watchdog leaving
#          observe-only (SPL-8962): a takeover of a DEAD seat (no window, no
#          process) ends with a new session that is started, in its own tmux
#          window, as the agent user, in bypass mode, and that reads its inbox.
#          wd-takeover.tst.sh stubs spawn-window.sh whole; here the takeover
#          drives the REAL launch chain (spawn-window.sh -> spawn-claude.sh ->
#          spawn-core.inc.sh -> spool-harness.sh) on a PRIVATE tmux server.
#          Stubbed, nothing real is started:
#            claude - first on PATH: the agent user's home in passwd has no
#                     ~/.local/bin/claude, so the launcher runs the bare name
#                     (the test refuses to start unless it resolves here);
#                     it records what it was started with, plays the model's
#                     first step (reads its prompt, then the brief the prompt
#                     names, runs the inbox command found there), then idles
#            sudo   - records each call and runs it as the test user, with
#                     HOME = the target user's temp home: the hop is proven
#                     as the command, not as a uid change
#            spool  - `recv --as <id>` lists that id's inbox files
#          The box config is a seat box's: the agent user (nobody) is not the
#          box user, run-as su-dash, a box tag, its tmux socket.
#          The watchdog's own view (ps, its tmux list, /proc, the identity
#          map, ./run, spool-send) stays the fake world of wd-takeover.tst.sh;
#          the bridge (ROTATE_SPAWN) runs the real spawn-window.sh and then
#          publishes the started CLI's real pid, comm, environ and window into
#          that view. The one simulated fact is the uid: the bridge writes the
#          uid of the user the hop asked for (a stub sudo cannot switch).
#   1. the takeover: exit 0, rotate.log DONE OK, one investigation blocker
#   2. started: the CLI process lives, carries SPOOL_AGENT_ID, runs in the
#      seat's workdir, and is the pid the takeover reports
#   3. own window: a new tmux window named <id>@<tag>, not the home window
#   4. agent user: launched through `sudo su - <agent user> -c` with the
#      harness and the CLI in it; the CLI's HOME is the agent user's
#   5. bypass: --dangerously-skip-permissions on the CLI, no other mode, no
#      --resume / --continue (a fresh start, its brief the seat seed)
#   6. reads its inbox: the brief the prompt names tells it to drain its
#      inbox with its own id, and that command lists the waiting message
#   RED CONTROLS, one break each, in a mirror tree (a gate ships with its
#   red control): no bypass flag -> 5 red; no hop to the agent user -> 4 red
#   and the takeover itself fails (DONE FAIL); the seed without its inbox
#   line -> 6 red; a split into the home window -> 3 red.
#   Not proven here (only a live drill on the box): a real uid switch, the
#   real CLI reaching its input box and obeying the seed.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
for c in jq tmux getent; do command -v "$c" >/dev/null || { echo "FAIL: $c is required"; exit 1; }; done
AU=nobody
getent passwd "$AU" >/dev/null || { echo "FAIL: the agent user '$AU' is not in passwd"; exit 1; }
unset TMUX TMUX_PANE SPOOL_AGENT_ID MCP_BOT_AGENT_ID REQ_FROM WD_EVIDENCE CLAUDE_BIN DRY_RUN SPAWN_TEST_SANDBOX \
  SPAWN_BOX SPAWN_ASK_ID SPAWN_DRY_RUN SPAWN_ISSUE SPAWN_LANE_TOPIC SPOOL_SESSION
T0=1800000000   # 2027-01-15T08:00:00Z
TS=20270115T0800Z
ID=c-361 TAG=box9
FEAT="$PROJ_ROOT/src/bash/features/spawn-agents"
S="$T/spool"; D="$S/dispatch"; SOCK="$T/tmux.sock"
mkdir -p "$T/bin" "$T/fake" "$T/proc" "$T/tmux" "$T/hold" "$T/mem" "$T/wt" "$T/home/$AU" "$T/home/me"
echo "100000.00 0.00" > "$T/proc/uptime"

# --- the real launch chain's stubs (on PATH) ---------------------------------------
cat > "$T/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo' >> "$STUB_T/sudo.log"; printf ' %s' "$@" >> "$STUB_T/sudo.log"; echo >> "$STUB_T/sudo.log"
u=""
while [ $# -gt 0 ]; do
  case "$1" in
    -n|-H|-i|-E) shift ;;
    -u) u="$2"; shift 2 ;;
    su) shift; [ "${1:-}" = --pty ] && shift; [ "${1:-}" = - ] && shift; u="$1"; shift
      export STUB_HOP_USER="$u" HOME="$STUB_T/home/$u"; exec bash "$@" ;;
    *) break ;;
  esac
done
[ -n "$u" ] && export STUB_HOP_USER="$u" HOME="$STUB_T/home/$u"
exec "$@"
EOF
cat > "$T/bin/spool" <<'EOF'
#!/usr/bin/env bash
echo "spool $*" >> "$STUB_T/spool.log"
[ "${1:-}" = recv ] && [ "${2:-}" = --as ] && ls "$SPOOL_ROOT/$3/inbox"
exit 0
EOF
# claude: record, play the first step of the seed, idle
cat > "$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
# the name a real CLI process carries (a script's own is its interpreter's)
printf claude > "/proc/$$/comm"
r="$STUB_T/claude.rec.tmp"
{ echo "pid=$$"; echo "exe=$0"; echo "comm=$(cat /proc/$$/comm)"; echo "hop=${STUB_HOP_USER:-}"; echo "home=$HOME"
  echo "id=${SPOOL_AGENT_ID:-}"; echo "cwd=$PWD"; printf 'arg=%s\n' "$@"; } > "$r"
p="${*: -1}"; p="${p#Read and follow your seed: }"
b="$(grep -m1 -oE 'read your full task brief at [^ ]+' "$p" 2>/dev/null | sed 's/^read your full task brief at //; s/\.$//')"
cmd="$(grep -m1 -E 'drain your inbox: ' "$b" 2>/dev/null | sed 's/^.*drain your inbox: //')"
{ echo "prompt=$p"; echo "brief=$b"; echo "recv=$cmd"; } >> "$r"
if [ -n "$cmd" ]; then eval "$cmd" > "$STUB_T/recv.out" 2>&1; fi
mv "$r" "$STUB_T/claude.rec"
printf '%s\n' '────────' '❯ ' '────────'
while :; do sleep 600; done
EOF
chmod +x "$T/bin/"*

# --- the watchdog's fake view (as wd-takeover.tst.sh) ----------------------------------
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/fake/ps"
cat > "$T/fake/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; cmd="$1"; shift; tgt="" fmt="" a=""
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -F) fmt="$2"; shift 2 ;; -a|-p|-J|-l|-e) shift ;; -S) shift 2 ;; *) a="$1"; shift ;; esac; done
field() { awk -F'\t' -v p="$tgt" -v f="$1" '$1 == p {print $f}' "$P"; }
case "$cmd" in
  list-panes) if [ "$fmt" = '#{pane_pid} #{pane_id}' ]; then awk -F'\t' '{print $2" "$1}' "$P"; else cat "$P"; fi ;;
  list-clients) : ;;
  display-message) grep -q "^$tgt	" "$P" || exit 1
    case "$a" in *window_name*) field 4 ;; *session_id*) field 3 ;; esac ;;
  capture-pane) grep -q "^$tgt	" "$P" || exit 1; printf '❯ \n' ;;
  *) : ;;
esac
EOF
cat > "$T/fake/run" <<'EOF'
#!/usr/bin/env bash
echo "$2" >> "$T/run.log"
case "$2" in
  do_spl_asks_open) echo '{"asks":[]}' ;;
  do_spl_lane_map) echo '{"lanes":[]}' ;;
  do_spl_ask_put|do_spl_desk_reply|do_spl_fleet_notice|do_spl_peer_poll) exit 0 ;;
  *) exit 1 ;;
esac
EOF
printf '#!/usr/bin/env bash\necho "kill $*" >> "%s/kill.log"\n' "$T" > "$T/fake/kill"
cat > "$T/fake/ai" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  adopt) echo "$3" > "$T/ai.$2" ;;
  pane-of) p="$(cat "$T/ai.$2" 2>/dev/null)"; [ -n "$p" ] && [ -d "$T/proc/$p" ] || exit 1
    awk -F'\t' -v p="$p" '$2 == p {print $1; exit}' "$T/tmux/panes" ;;
esac
EOF
printf '#!/usr/bin/env bash\necho "send $*" >> "%s/sent"\n' "$T" > "$T/fake/send"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/fake/tr"
# the bridge: the real spawn-window.sh (SW_SCRIPTS, a mirror for a control),
# then the started CLI published into the fake view. SPAWN_TEST_SANDBOX=1 on
# this call only: its requester walk would find the lane running this suite
# (a box watchdog has no agent id); the private tmux server never had it, so
# the launcher in the pane does not refuse.
cat > "$T/fake/spawn" <<'EOF'
#!/usr/bin/env bash
out="$(SPAWN_TEST_SANDBOX=1 timeout 180 bash "$SW_SCRIPTS/spawn-window.sh" "$@" 2>"$T/sw.err")"; rc=$?
printf '%s\n' "$out" > "$T/sw.out"
pane="$(grep -m1 -oE "^$2 %[0-9]+" <<<"$out" | cut -d' ' -f2)"
if [ -n "$pane" ] && [ -s "$T/claude.rec" ]; then
  pid="$(sed -n 's/^pid=//p' "$T/claude.rec")"; hop="$(sed -n 's/^hop=//p' "$T/claude.rec")"
  name="$(tmux -S "$SOCK" display-message -p -t "$pane" '#{window_name}')"
  uid="$(id -u)"; [ -n "$hop" ] && uid="$(getent passwd "$hop" | cut -d: -f3)"
  mkdir -p "$T/proc/$pid"
  cp "/proc/$pid/comm" "$T/proc/$pid/comm"; cp "/proc/$pid/environ" "$T/proc/$pid/environ"
  printf 'Uid:\t%s\t%s\n' "$uid" "$uid" > "$T/proc/$pid/status"
  printf '%s\t%s\t$1\t%s\tclaude\n' "$pane" "$pid" "$name" >> "$T/tmux/panes"
fi
printf '%s\n' "$out"
exit "$rc"
EOF
cat > "$T/fake/act" <<'EOF'
#!/usr/bin/env bash
do_log() { echo "$*"; }
source "$ACT_RUN/spl-wd-takeover.func.sh"
do_spl_wd_takeover
EOF
chmod +x "$T/fake/"*

export T S SOCK STUB_T="$T" PATH="$T/bin:$PATH" PROJ_PATH="$PROJ_ROOT" ACT_RUN="$PROJ_ROOT/src/bash/run" SW_SCRIPTS="$FEAT/scripts" \
  SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" WD_PS_CMD="$T/fake/ps" ROTATE_TMUX="$T/fake/tmux" \
  WD_SEND="$T/fake/send" LEASE_TRANSCRIPT_CMD="$T/fake/tr" ROTATE_SPAWN="$T/fake/spawn" ROTATE_RUN="$T/fake/run" PEER_RUN="$T/fake/run" \
  ROTATE_KILL="$T/fake/kill" ROTATE_AI="$T/fake/ai" ROTATE_HOLD_DIR="$T/hold" ROTATE_MEMORY_DIR="$T/mem" \
  ROTATE_AS_AGENT_DIRECT=1 ROTATE_POLL=1 ROTATE_TERM_WAIT=2 WD_START_WAIT=30 LEASE_NOW="$T0" ROTATE_TRANSCRIPT="$T/none.jsonl" \
  SPOOL_TEST=1 SPAWN_MODEL_WATCH=0 SPOOL_LANE_MEM=off SPOOL_AGENT_PTY=0 SPAWN_BOX_PICK=0 SPAWN_ASK_CLAIM=0 RETIRE_LANE=0 \
  SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" SPOOL_AGY_FALLBACK_CNF="$T/none.yaml" SPOOL_FIXED_ID_CNF="$T/none.yaml" \
  SPOOL_AGENT_MODEL_CNF="$T/model.yaml" HOME="$T/home/me"
# never a real CLI: every claude the launch chain can name is the stub
[[ "$(command -v claude)" == "$T/bin/claude" ]] || { echo "FAIL: claude resolves to $(command -v claude), not the stub"; exit 1; }
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' > "$T/model.yaml"

# the private tmux server: its panes get the stubs on PATH and never the
# sandbox flag; stopped with every process it started, by pid
tmux -S "$SOCK" -f /dev/null new-session -d -s t -n home -x 200 -y 50 "while :; do sleep 600; done"
tmux -S "$SOCK" set-option -g remain-on-exit on >/dev/null
HOME_WIN="$(tmux -S "$SOCK" display-message -p -t t:home '#{window_id}')"
# shellcheck source=../features/spawn-agents/lib/tmux-server-reap.inc.sh
source "$FEAT/lib/tmux-server-reap.inc.sh"
trap 'tmux_server_reap "$SOCK" >/dev/null 2>&1; tmux -S "$SOCK" kill-server 2>/dev/null; rm -rf "$T"' EXIT

# world: a seat box with the dead seat <ID> (registry row, inbox with one
# message waiting, named in peer/seats; no window, no process)
world() {
  local w
  for w in $(tmux -S "$SOCK" list-windows -t t -F '#{window_id}'); do [[ "$w" == "$HOME_WIN" ]] || tmux -S "$SOCK" kill-window -t "$w"; done
  rm -rf "$T/proc/"[0-9]* "$T/tmux/"* "$T"/*.log "$T/sent" "$T/ai."* "$T/claude.rec" "$T/recv.out" "$T/sw.out" "$T/sw.err" "$S"
  mkdir -p "$D" "$S/peer" "$S/$ID/inbox" "$S/$ID/outbox"
  : > "$T/ps"; : > "$T/tmux/panes"
  printf 'SPOOL_BOX_USER=%s\nSPOOL_AGENT_USER=%s\nSPOOL_RUN_AS_AGENT=su-dash\nSPOOL_BOX_TAG=%s\nSPOOL_DESK_BOX=%s\nSPOOL_TMUX_SOCKET=%s\n' \
    "$(id -un)" "$AU" "$TAG" "$TAG" "$SOCK" > "$S/box.env"
  printf 'LEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10\n' > "$D/lease.conf"
  echo "$ID claude" > "$S/peer/seats"
  printf '%s\tclaude\t%%71\t%s\t20270115T0600Z\n' "$ID" "$T/wt" >> "$S/registry.tsv"
  echo '{"v":1,"from":"c-001","to":"c-361","kind":"task","body":"waiting"}' > "$S/$ID/inbox/m1-waiting.json"
}
take() { env "$@" "$T/fake/act" > "$T/o" 2>&1; echo $?; }
rec() { sed -n "s/^$1=//p" "$T/claude.rec" 2>/dev/null; }
newpane() { grep -m1 -oE "^$ID %[0-9]+" "$T/sw.out" 2>/dev/null | cut -d' ' -f2; }

# The checks; each prints nothing when it holds, else why not.
chk_started() {
  local pid; pid="$(rec pid)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null || { echo "no live CLI process (rec: $(tr '\n' ' ' < "$T/claude.rec" 2>/dev/null))"; return; }
  [[ "$(rec comm)" == claude ]] || echo "comm=$(rec comm)"
  [[ "$(rec id)" == "$ID" ]] || echo "SPOOL_AGENT_ID=$(rec id)"
  grep -qzx "SPOOL_AGENT_ID=$ID" "/proc/$pid/environ" || echo "environ lacks SPOOL_AGENT_ID=$ID"
  [[ "$(rec cwd)" == "$T/wt" ]] || echo "cwd=$(rec cwd)"
  grep -q "taken over (S3): pid $pid in $(newpane)" "$D/rotate.log" 2>/dev/null || echo "rotate.log names another pid: $(tail -1 "$D/rotate.log" 2>/dev/null)"
}
chk_window() {
  local p; p="$(newpane)"
  [[ -n "$p" ]] || { echo "spawn printed no pane: $(tail -3 "$T/sw.err" 2>/dev/null)"; return; }
  [[ "$(tmux -S "$SOCK" display-message -p -t "$p" '#{window_name}')" == "$ID@$TAG" ]] || echo "window name $(tmux -S "$SOCK" display-message -p -t "$p" '#{window_name}')"
  [[ "$(tmux -S "$SOCK" display-message -p -t "$p" '#{window_id}')" != "$HOME_WIN" ]] || echo "it is the home window"
}
chk_user() {
  grep -qE "^sudo su - $AU -c export .*SPOOL_AGENT_ID='$ID'.*spool-harness\.sh' --as '$ID'.* -- '(claude|$T/bin/claude)' " "$T/sudo.log" 2>/dev/null ||
    echo "no launch through 'sudo su - $AU -c': $(grep -c . "$T/sudo.log" 2>/dev/null) sudo calls"
  [[ "$(rec exe)" == "$T/bin/claude" ]] || echo "the CLI run was $(rec exe), not the stub"
  [[ "$(rec hop)" == "$AU" ]] || echo "hop user '$(rec hop)'"
  [[ "$(rec home)" == "$T/home/$AU" ]] || echo "HOME=$(rec home)"
}
chk_bypass() {
  local args; args="$(sed -n 's/^arg=//p' "$T/claude.rec" 2>/dev/null)"
  grep -qx -- '--dangerously-skip-permissions' <<<"$args" || echo "no --dangerously-skip-permissions in: $(tr '\n' ' ' <<<"$args")"
  grep -qxE -- '--permission-mode|--resume|--continue|-c|-r' <<<"$args" && echo "a mode, resume or continue flag: $(tr '\n' ' ' <<<"$args")"
  grep -q 'FRESH start of the seat' "$(rec brief)" 2>/dev/null || echo "the brief is not the seat seed: $(rec brief)"
}
chk_inbox() {
  [[ "$(rec prompt)" == "$S/$ID/lifetime/prompt.txt" ]] || echo "prompt $(rec prompt)"
  [[ "$(rec recv)" =~ ^SPOOL_ROOT=$S\ .*spool\ recv\ --as\ $ID$ ]] || echo "no inbox command for $ID in the brief: '$(rec recv)'"
  grep -qx "spool recv --as $ID" "$T/spool.log" 2>/dev/null || echo "spool recv not run"
  grep -qx 'm1-waiting.json' "$T/recv.out" 2>/dev/null || echo "the waiting message was not listed"
}
# verdict DESC CHECK: pass when CHECK is silent
verdict() { local w; w="$($2)"; if [[ -z "$w" ]]; then pass "$1"; else fail "$1: $(tr '\n' ';' <<<"$w")"; fi; }
# red DESC CHECK: pass when CHECK reports (the control is red)
red() { local w; w="$($2)"; if [[ -n "$w" ]]; then pass "$1 ($(head -1 <<<"$w" | cut -c1-120))"; else fail "$1: the check stayed green"; fi; }

# mirror NAME DIR: a copy of the orc tree under $T/m/NAME with DIR (relative
# to it) copied and every other entry on its path symlinked; prints its root
mirror() {
  local m="$T/m/$1" d="$2" cur="$PROJ_ROOT" rel="" part e
  mkdir -p "$m"
  for part in ${d//\// }; do
    for e in "$cur"/* "$cur"/.[!.]*; do
      [[ -e "$e" && "${e##*/}" != "$part" ]] && ln -s "$e" "$m/$rel${e##*/}"
    done
    cur="$cur/$part" rel="$rel$part/"
    mkdir -p "$m/$rel"
  done
  cp -r "$cur/." "$m/$d/"
  echo "$m"
}

# --- 1..6 the takeover of a dead seat ----------------------------------------------
world
rc="$(take ID="$ID" REASON=S3 DRY_RUN=0)"
[[ "$rc" == 0 && "$(tail -1 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3,4)" == "DONE OK" ]] &&
  pass "1. a dead seat ($ID: no window, no process) taken over: exit 0, DONE OK" || fail "1. rc=$rc: $(tail -5 "$T/o") | $(tail -3 "$T/sw.err" 2>/dev/null)"
[[ "$(grep -c -- "--to orchestrator --kind note --ask blocker --task wd-$ID-$TS " "$T/sent" 2>/dev/null)" == 1 ]] &&
  pass "1. one investigation blocker on task wd-$ID-$TS" || fail "1. blocker: $(cat "$T/sent" 2>/dev/null)"
verdict "2. started: the CLI lives, carries SPOOL_AGENT_ID=$ID, runs in the seat's workdir, is the pid reported" chk_started
verdict "3. in its own tmux window $ID@$TAG (not the home window)" chk_window
verdict "4. as the agent user: sudo su - $AU -c <harness + claude>, HOME its home" chk_user
verdict "5. bypass: --dangerously-skip-permissions, no other mode, no resume; the brief is the fresh seat seed" chk_bypass
verdict "6. reads its inbox: the brief's drain command for $ID lists the waiting message" chk_inbox

# --- red controls: break one step, the matching check goes red ----------------------------
SA=src/bash/features/spawn-agents
M="$(mirror noperm "$SA")"
sed -i "s/claude|agy) printf '%s' '--dangerously-skip-permissions' ;;/claude|agy) printf '%s' '' ;;/" "$M/$SA/lib/spool-env.inc.sh"
grep -q "claude|agy) printf '%s' '' ;;" "$M/$SA/lib/spool-env.inc.sh" || fail "C1. the plant did not apply"
world; take ID="$ID" REASON=S3 DRY_RUN=0 SW_SCRIPTS="$M/$SA/scripts" >/dev/null
red "C1. control: no bypass flag in the launch -> check 5 red" chk_bypass

M="$(mirror nohop "$SA")"
# the box user's own shell (no login shell: it would reset PATH past the stub)
sed -i 's/^  if \[ "\$(id -un)" = "\$SPOOL_AGENT_USER" \]; then SPOOL_AGENT_ARGV=(bash -l); return 0; fi$/  SPOOL_AGENT_ARGV=(bash); return 0/' "$M/$SA/lib/spool-env.inc.sh"
grep -q '^  SPOOL_AGENT_ARGV=(bash); return 0$' "$M/$SA/lib/spool-env.inc.sh" || fail "C2. the plant did not apply"
world; rc="$(take ID="$ID" REASON=S3 DRY_RUN=0 SW_SCRIPTS="$M/$SA/scripts")"
red "C2. control: no hop to the agent user -> check 4 red" chk_user
[[ "$rc" == 1 && "$(tail -1 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3,4)" == "DONE FAIL" ]] && grep -q "runs as '$(id -un)', not the agent user $AU" "$D/rotate.log" &&
  pass "C2. ... and the takeover itself fails it (exit 1, DONE FAIL, 'not the agent user')" || fail "C2. takeover rc=$rc: $(tail -3 "$D/rotate.log" 2>/dev/null)"

M="$(mirror noinbox src/bash/run)"
sed -i '/Then drain your inbox: /d' "$M/src/bash/run/spl-wd-takeover.func.sh"
grep -q 'drain your inbox' "$M/src/bash/run/spl-wd-takeover.func.sh" && fail "C3. the plant did not apply"
world; take ID="$ID" REASON=S3 DRY_RUN=0 ACT_RUN="$M/src/bash/run" PROJ_PATH="$M" >/dev/null
red "C3. control: the takeover seed without its inbox line -> check 6 red" chk_inbox

M="$(mirror split "$SA")"
sed -i 's/new-window -d -t "\${sess}:" -n "\$(spool_decorate "\$TITLE")" -P -F/split-window -d -t "${sess}:" -P -F/' "$M/$SA/scripts/spawn-window.sh"
grep -q 'split-window -d -t "${sess}:" -P -F' "$M/$SA/scripts/spawn-window.sh" || fail "C4. the plant did not apply"
world; take ID="$ID" REASON=S3 DRY_RUN=0 SW_SCRIPTS="$M/$SA/scripts" >/dev/null
red "C4. control: the session split into the home window -> check 3 red" chk_window

echo "wd-takeover-starts-session: $fails failure(s)"
exit $(( fails > 0 ))
