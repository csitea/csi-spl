#!/usr/bin/env bash
# test-seat-start-closed-home.sh — SPL-7926: on a box whose box user and agent
# user have closed homes (0700), a seat's takeover, restore and rotation start
# the new session AS THE AGENT USER, in its own dir, and the box user never
# needs to enter or read that dir. 2026-12-13T22:28Z on one box: a takeover
# ended "no claude session carrying c-001 started within 120s": the launcher
# ran `cd <the seat's work dir>` as the box user before its hop and stopped.
#
# The two users: this user is the box user; "agentu-<pid>" is the agent user.
# Its home is really closed to this user (mode 000, which the kernel enforces
# on its owner too); the stub `sudo` is the only way in: it opens the home for
# the one command it runs "as" that user, logs the argv, and closes it again.
# Two shapes of closed: `home` (the home itself) and `dir` (the home may be
# passed through, --x, the work dir in it is 0700: the box of the incident).
# No real sudo, agent CLI, hub or box tmux is used.
#
#   1. the fixture: this user cannot enter the work dir, the stub hop can
#   2. the launcher (spawn-core) starts the session as the agent user in it
#   3. spawn-window --reuse (SPAWN_DRY_RUN): the dir is not refused; a NEW lane
#      on a closed git checkout is (it would run in the shared checkout)
#   4. the takeover / rotation workdir is the seat's own dir, never a fallback,
#      and the agent's home itself is still refused
#   5. the identity restore plans and starts the seat; a gone dir is REFUSEd
#   6. the restore launcher resumes as the agent user in the dir
#   7. trust-workdir writes the entry under the dir's real path
#   8. controls, the same-user box: no sudo at all, the same start; a dir that
#      neither user has still fails
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
if [ "$(id -u)" = 0 ]; then echo "skip - root enters every dir: the closed home cannot be shown"; exit 0; fi
t_sandbox
unset SPOOL_AGENT_USER SPOOL_RUN_AS_AGENT CLAUDE_BIN SPAWN_REUSE_ID ROTATE_AS_AGENT_DIRECT
ME="$(id -un)"; AG="agentu-$$"
# ids of this run only: the restore reads the box's real processes, and a live
# agent with a fixed fixture id was a SKIP "already running" (c-071, 2026-12-15)
I1="CLE-$$71"; I2="CLE-$$72"
H="$T_TMP/home-agent"; W="$H/work"; G="$H/repo"; BIN="$T_TMP/bin"
export H W G AG BIN FX_LOG="$T_TMP/sudo.log" FX_START="$T_TMP/started" FX_HARNESS="$T_TMP/fake-scripts/spool-harness.sh" FX_REAL="$T_SCRIPTS/spool-harness.sh"
mkdir -p "$W" "$H/.claude" "$H/.local/bin" "$BIN" "$T_TMP/fake-scripts" "$T_TMP/boxhome"
echo '{"projects": {}}' >"$H/.claude.json"
printf '#!/usr/bin/env bash\nexit 0\n' >"$H/.local/bin/claude"; chmod +x "$H/.local/bin/claude"
git init -q -b master "$G"
git -C "$G" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$G" remote add origin "$T_TMP/none.git"
# the session: who it runs as and where
cat >"$FX_HARNESS" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "${FX_AS:-$(id -un)}" "$(pwd -P)" "$SPOOL_AGENT_ID" >>"$FX_START"
EOF
cat >"$BIN/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" | tr '\n' ' ' | cut -c1-300 >>"$FX_LOG"
user="" su="" login=""
while [ $# -gt 0 ]; do case "$1" in
  -n|-H|--pty|-) shift ;; -u) user="$2"; shift 2 ;; -i) login=1; shift ;;
  su) su=1; shift ;; *) break ;; esac; done
if [ -n "$su" ]; then user="$1"; shift; set -- bash "$@"; login=1; fi
[ "$user" = "$AG" ] || { echo "sudo stub: not the agent user: '$user'" >&2; exit 97; }
if [ -n "$login" ]; then  # bash -c CMD, maybe the sudo -i base64 form; the fake harness in
  cmd="${*: -1}"
  if [[ "$cmd" =~ printf\ %s\ ([A-Za-z0-9+/=]+)\ \| ]]; then cmd="$(base64 -d <<<"${BASH_REMATCH[1]}")"; fi
  set -- bash -c "${cmd//$FX_REAL/$FX_HARNESS}"
fi
hm="$(stat -c %a "$H")" ; chmod 0700 "$H"; wm="$(stat -c %a "$W" 2>/dev/null)"; gm="$(stat -c %a "$G" 2>/dev/null)"
chmod 0700 "$W" "$G" 2>/dev/null
HOME="$H" FX_AS="$user" "$@"; rc=$?
chmod "${wm:-700}" "$W" 2>/dev/null; chmod "${gm:-700}" "$G" 2>/dev/null; chmod "$hm" "$H"
exit "$rc"
EOF
cat >"$BIN/getent" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = passwd ] && [ "${2:-}" = "$AG" ]; then echo "$AG:x:4242:4242::$H:/bin/bash"; exit 0; fi
exec /usr/bin/getent "$@"
EOF
chmod +x "$BIN/sudo" "$BIN/getent" "$FX_HARNESS"
opened() { chmod 0700 "$H" "$W" "$G"; }
closed() { opened; case "$1" in home) chmod 000 "$H" ;; dir) chmod 000 "$W" "$G"; chmod 0100 "$H" ;; esac; }
trap 'opened 2>/dev/null; t_cleanup' EXIT
export AI_TRANSCRIPT_HOME_MAP="$AG:$H"  # agent-identity.py reads passwd itself, not the stub getent
export PATH="$BIN:$PATH" HOME="$T_TMP/boxhome" TRUST_SETTLE_SECS=0.2
two_users() { t_box_env "SPOOL_AGENT_USER=$AG" "SPOOL_RUN_AS_AGENT=${1:-su-dash}"; }
one_user() { t_box_env "SPOOL_AGENT_USER=$ME"; }
reset() { : >"$FX_LOG"; rm -f "$FX_START"; }
started() { cat "$FX_START" 2>/dev/null || echo none; }

# the launcher's last step, live, on a seat already registered
launch() {  # RUNDIR
  timeout 30 bash -c '
    . "$1/spawn-core.inc.sh"; . "$1/../lib/spool-env.inc.sh"; SPOOL_ENV_NO_BINS=1 spool_env_resolve
    _SP_DIR="$1" SPAWN_SCRIPTS_DIR="$(dirname "$FX_HARNESS")" TITLE=c-001 DISPLAY_NAME=c-001 RUNDIR="$2" WORKTREE_DIR="" PROMPT="" BRIEF=""
    MSGDIR="$SPOOL_ROOT/c-001" SPAWN_KIND=claude SPAWN_BIN=claude SPAWN_RESUME_ID=SESSION_ID SPAWN_RESUME_FLAG=--resume SPAWN_CONTINUE_FLAG=--continue SPAWN_NAME_FLAG=--name
    SPAWN_PERM_FLAGS=--x PANE=%1 SOCK=s _sp_pane_env=CLAUDE SPAWN_MODEL_FLAGS="" _sp_name_args="" _sp_prompt_args=""
    _sp_live() { return 0; }; spawn_launch_session' _ "$T_SCRIPTS" "$1" </dev/null 2>&1
}
export -f launch; export T_SCRIPTS
workdir() {  # ID: what a takeover, restart or rotation starts in
  env PROJ_PATH="$T_REPO/csi-spl-orc" ROTATE_OLD_PID="" ROTATE_AGENT_HOME="$H" bash -c '
    set -E; trap "echo ERRTRAP; exit 9" ERR; do_log() { :; }
    source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"; source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    SPOOL_ENV_NO_BINS=1 spool_env_resolve
    d="$(spl_rotate_workdir "$1")" || { echo REFUSED; exit 0; }; echo "$d"' _ "$1"
}
# spl_peer_restart_spawn, the start of a takeover, a restart and a peer restart,
# with the launcher behind the spawn seam; its pid wait is off (no real CLI).
takeover() {  # ID
  printf '#!/usr/bin/env bash\necho "$3 ${CLAUDE_BIN:-none}" >"%s"\nlaunch "$3" >/dev/null\necho "$2 %%5"\n' "$T_TMP/spawn.args" >"$BIN/spawn-seam"
  env PROJ_PATH="$T_REPO/csi-spl-orc" bash -c '
    do_log() { :; }; R="$PROJ_PATH/src/bash/run"
    source "$R/spl-rotate-lib.func.sh"; source "$R/spl-peer-restart.func.sh"; source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    SPOOL_ENV_NO_BINS=1 spool_env_resolve; spl_peer_pids() { :; }
    ROTATE_SPAWN="$2" ROTATE_OLD_PANE="" ROTATE_OLD_PID="" ROTATE_OLD_NAME="" ROTATE_RID=r ROTATE_POLL=1 PEER_HARNESS=claude PEER_START_WAIT=0 ROTATE_AGENT_HOME="$H"
    spl_peer_restart_spawn "$1" /dev/null; echo "$ROTATE_ERR"' _ "$1" "$BIN/spawn-seam" 2>&1
}
reg() { printf '%s\tclaude\t%%9\t%s\t20261213T210839Z\n' "$1" "$2" >"$SPOOL_ROOT/registry.tsv"; }
window() {  # WORKDIR [ENV...]
  local wd="$1"; shift
  env SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool SPAWN_ASK_CLAIM=0 SPAWN_PICK=0 SPAWN_BOX=local "$@" \
    timeout 60 bash "$T_SCRIPTS/spawn-window.sh" claude "${SW_ID:-c-001}" "$wd" "$T_TMP/seed.md" x 2>&1
}
restore() {  # DRY
  env PROJ_PATH="$T_REPO/csi-spl-orc" DRY_RUN="$1" IDENTITY_RESTORE_IDS="$I1 $I2" IDENTITY_RESTORE_ADAPTER_DIR="$T_TMP/adapters" \
    IDENTITY_RESTORE_PAUSE=0 IDENTITY_RESTORE_SETTLE=0 IDENTITY_RESTORE_SESSION=t bash -c '
    set -uo pipefail; do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-agent-identity-restore.func.sh"; do_spl_agent_identity_restore' 2>&1
}
slug() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
record() {  # ID SID WORKTREE
  mkdir -p "$SPOOL_ROOT/agents"
  jq -n --arg i "$1" --arg s "$2" --arg w "$3" --arg u "$AG" '{v:1,id:$i,kind:"claude",session_id:$s,worktree:$w,title:"seat",user:$u,
    pid:4000000,proc_start:"1",tmux_session:"t",window_id:"@9",pane_id:"%9",alive:true,updated_at:"2026-12-13T22:00:00Z"}' >"$SPOOL_ROOT/agents/$1.json"
  mkdir -p "$H/.claude/projects/$(slug "$3")"; echo '{}' >"$H/.claude/projects/$(slug "$3")/$2.jsonl"
}
trusted() { python3 -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))["projects"]))' "$H/.claude.json"; }

echo "# seed" >"$T_TMP/seed.md"
mkdir -p "$T_TMP/adapters" "$SPOOL_ROOT/c-001/lifetime"
printf '#!/usr/bin/env bash\necho "$1 $2 $3 ${SPOOL_AGENT_USER:-unset}" >>"%s"\nsleep 60\n' "$T_TMP/adapter.log" >"$T_TMP/adapters/restore-claude.sh"
record $I1 s-71 "$W"; record $I2 s-72 "$H/gone"
t_tmux

for shape in home dir; do
  two_users; closed "$shape"
  # --- 1. the fixture -----------------------------------------------------------
  if (cd "$W") 2>/dev/null; then nok "1. $shape: this user cannot enter the work dir"; else ok "1. $shape: this user cannot enter the work dir"; fi
  eq "1. $shape: the hop can" "$W" "$(sudo -n -u "$AG" bash -c 'cd "$1" && pwd -P' _ "$W")"

  # --- 2. the launcher ------------------------------------------------------------
  for mode in su-dash sudo-i; do
    two_users "$mode"; reset; out="$(launch "$W")"
    eq "2. $shape/$mode: the session runs as the agent user in its dir" "$AG|$W|c-001" "$(started)"
    hasnt "2. $shape/$mode: no ERROR" "ERROR:" "$out"
    if [ "$mode" = su-dash ]; then has "2. $shape/$mode: through a login shell" "su - $AG -c" "$(cat "$FX_LOG")"
    else has "2. $shape/$mode: through a login shell" "-u $AG -i bash -c" "$(cat "$FX_LOG")"; fi
  done
  two_users
  reset; out="$(launch "$H/gone")"
  has "2. $shape: a dir neither user has fails" "ERROR: cd '$H/gone' FAILED" "$out"
  eq "2. $shape: ... and starts nothing" none "$(started)"

  # --- 3. spawn-window --------------------------------------------------------------
  out="$(window "$W" SPAWN_REUSE_ID=1)"; rc=$?
  eq "3. $shape: a respawn in the closed dir is not refused" 0 "$rc"
  has "3. $shape: ... the session runs in it" "PLAN worktree   none: $W" "$out"
  has "3. $shape: ... hop" "$AG (SPOOL_RUN_AS_AGENT=su-dash)" "$out"
  out="$(window "$G" SPAWN_REUSE_ID=1)"; rc=$?
  eq "3. $shape: a respawn in the agent's own checkout is not refused" 0 "$rc"
  out="$(SW_ID=auto window "$G")"; rc=$?
  eq "3. $shape: a NEW lane on a closed checkout: exit 18" 18 "$rc"
  has "3. $shape: ... says why" "closed to the box user" "$out"

  # --- 4. the workdir of a takeover or rotation ----------------------------------------
  reg c-001 "$W"; eq "4. $shape: the seat's own dir" "$W" "$(workdir c-001)"
  reg c-777 "$W"; eq "4. $shape: a lane's own dir" "$W" "$(workdir c-777)"
  reg c-777 "$H"; eq "4. $shape: the agent's home itself is refused" REFUSED "$(workdir c-777)"
  reg c-777 "$H/gone"; eq "4. $shape: a gone dir is refused" REFUSED "$(workdir c-777)"

  reset; reg c-001 "$W"; takeover c-001 >/dev/null
  eq "4. $shape: the takeover's session runs as the agent user in its dir" "$AG|$W|c-001" "$(started)"
  eq "4. $shape: ... with the agent user's own claude" "$W $H/.local/bin/claude" "$(cat "$T_TMP/spawn.args" 2>/dev/null)"

  # --- 5. the identity restore ------------------------------------------------------------
  rm -f "$T_TMP/adapter.log"
  out="$(restore 1)"
  has "5. $shape: the dry run plans the seat as the agent user" "RESTORE $I1: claude session s-71 in $W, as $AG," "$out"
  has "5. $shape: a gone dir is refused" "REFUSE  $I2: its worktree $H/gone is gone" "$out"
  out="$(restore 0)"
  has "5. $shape: DRY_RUN=0 starts it" "STARTED $I1: claude session s-71 in $W" "$out"
  for _ in $(seq 100); do [ -s "$T_TMP/adapter.log" ] && break; sleep 0.1; done
  eq "5. $shape: ... its adapter gets the dir, the session, the agent user" "$I1 $W s-71 $AG" "$(cat "$T_TMP/adapter.log" 2>/dev/null)"
  tmux -S "$SPOOL_TMUX_SOCKET" list-windows -t t -F '#{window_id} #{window_name}' | awk -v i="$I1" 'index($0, i) {print $1}' |
    while read -r w; do tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "$w"; done

  # --- 6. the restore launcher ---------------------------------------------------------------
  reset; out="$(timeout 30 bash "$T_SCRIPTS/restore-claude.sh" c-001 "$W" s-71 </dev/null 2>&1)"
  eq "6. $shape: the resumed session runs as the agent user in its dir" "$AG|$W|c-001" "$(started | sed -n 1p)"
  reset; out="$(timeout 30 bash "$T_SCRIPTS/restore-claude.sh" c-001 "$H/gone" s-71 </dev/null 2>&1)"
  has "6. $shape: a dir neither user has is refused" "does not exist" "$out"
  eq "6. $shape: ... and starts nothing" none "$(started)"

  # --- 7. trust ---------------------------------------------------------------------------------
  opened; echo '{"projects": {}}' >"$H/.claude.json"; closed "$shape"
  bash "$T_SCRIPTS/trust-workdir.sh" "$W" "$AG" claude >/dev/null 2>&1
  opened; eq "7. $shape: the trust entry names the dir" "['$W']" "$(trusted)"
done

# --- 8. controls ----------------------------------------------------------------------------------
opened; one_user; reset
out="$(launch "$W")"
eq "8. same user: the session runs in its dir" "$ME|$W|c-001" "$(started)"
reg c-001 "$W"; eq "8. same user: the seat's own dir" "$W" "$(workdir c-001)"
out="$(window "$W" SPAWN_REUSE_ID=1)"; eq "8. same user: spawn-window plans it" 0 "$?"
reset; takeover c-001 >/dev/null; eq "8. same user: the takeover's session runs in its dir" "$ME|$W|c-001" "$(started)"
reg c-777 "$H/gone"; eq "8. same user: a gone dir is refused" REFUSED "$(workdir c-777)"
out="$(launch "$H/gone")"; has "8. same user: a gone dir fails the launch" "ERROR: cd '$H/gone' FAILED" "$out"
eq "8. same user: no sudo was called" "" "$(cat "$FX_LOG")"
two_users; reset; reg c-001 "$W"; workdir c-001 >/dev/null
eq "8. two users, an open dir: no sudo for the workdir" "" "$(cat "$FX_LOG")"

t_done
