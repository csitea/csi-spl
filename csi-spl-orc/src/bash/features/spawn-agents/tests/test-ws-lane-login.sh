#!/usr/bin/env bash
# An agy lane of a customer's workspace works on that workspace's own agy
# sign-in or does not start (spec 159 5.3, SPL-10374; lib/ws-lane-user.inc.sh).
#
# Hermetic: two workspaces (wsa, wsb) hosted on one fixture fleet box, three
# fake OS users (usra, usrb, fleetusr) with their own homes, each with a fake
# agy login file. PATH stubs stand for sudo (`su - <user>`: a clean env and
# that user's HOME, and API keys its profile exports; `-n -H -u <user>`), stat (the owner of a home) and getent. A stub agy prints
# the user, the HOME and the login file it would read. The launch line is the
# launcher's own, run through spool_agent_exec and the real spool-harness.sh.
# No real user, login, agent or hub.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BOX_USER=boxusr SPOOL_RUN_AS_AGENT=su-dash
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "" }\n      by_kind: {}\n' > "$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" FX="$T_TMP/fx" SPL_FLEET_WS_BASE="$T_TMP/fleet" SPL_WS_BASE="$T_TMP/none"
HF="$FX/home-fleet" HA="$SPL_FLEET_WS_BASE/wsa/wsa" HB="$SPL_FLEET_WS_BASE/wsb/wsb"
WD="$T_TMP/plain"; mkdir -p "$FX/bin" "$WD" "$HF" "$HA" "$HB"
printf 'wsa\n' > "$SPL_FLEET_WS_BASE/wsa/claim"; printf 'wsb\n' > "$SPL_FLEET_WS_BASE/wsb/claim"
touch "$SPOOL_ROOT/.mirror-off"
users() { printf 'fleetusr %s\nusra %s\nusrb %s\n' "$HF" "${1:-$HA}" "$HB" > "$FX/users"; }
TOK=.gemini/antigravity-cli/antigravity-oauth-token-unified
sign_in() { mkdir -p "$1/${TOK%/*}"; echo fixture > "$1/$TOK"; : > "$1/.gemini/antigravity-unified-session"; }
fixtures() { users; sign_in "$HF"; sign_in "$HA"; sign_in "$HB"; rm -f "$FX/ran"; }

REAL_STAT="$(command -v stat)" REAL_GETENT="$(command -v getent)"
cat > "$FX/bin/sudo" <<STUB
#!/usr/bin/env bash
# sudo su [--pty] - USER -c CMD: a login shell has a clean env and USER's HOME
[ "\$1 \$2" != "-n -u" ] || { shift; set -- -n -H "\$@"; }
if [ "\$1 \$2 \$3" = "-n -H -u" ]; then
  h="\$(awk -v u="\$4" '\$1 == u { print \$2 }' "$FX/users")"; shift 4
  [ -n "\$h" ] && exec env -i PATH="\$PATH" HOME="\$h" "\$@"; exit 1
fi
[ "\$1" = su ] || exit 1
shift; [ "\$1" = --pty ] && shift
[ "\$1" = - ] && [ "\$3" = -c ] || exit 1
home="\$(awk -v u="\$2" '\$1 == u { print \$2 }' "$FX/users")"
[ -n "\$home" ] || exit 1
exec env -i PATH="\$PATH" USER="\$2" HOME="\$home" GEMINI_API_KEY=fixture GOOGLE_API_KEY=fixture bash -c "\$4"
STUB
cat > "$FX/bin/stat" <<STUB
#!/usr/bin/env bash
if [ "\$1 \$2" = "-c %U" ]; then case "\$3" in "$HA"|"$T_TMP/vm/wsa") echo usra; exit;; "$HB") echo usrb; exit;; esac; fi
exec "$REAL_STAT" "\$@"
STUB
cat > "$FX/bin/getent" <<STUB
#!/usr/bin/env bash
if [ "\$1" = passwd ] && h="\$(awk -v u="\${2:-}" '\$1 == u { print \$2 }' "$FX/users")" && [ -n "\$h" ]; then
  echo "\$2:x:1:1::\$h:/bin/bash"; exit; fi
exec "$REAL_GETENT" "\$@"
STUB
cat > "$FX/bin/agy" <<STUB
#!/usr/bin/env bash
. "$T_FEAT/lib/agy-login.inc.sh"
echo "user=\$USER home=\$HOME login=\$HOME/\$(spool_agy_login_file "\$HOME")" > "$FX/ran"
echo "root=\$SPOOL_ROOT keys=\$(env | grep -oE '^(GEMINI|GOOGLE)_API_KEY' | sort | paste -sd,)" > "$FX/seen"
cat "$FX/ran" "$FX/seen" | paste -sd' ' > "$FX/ran.\$SPOOL_AGENT_ID"
[ ! -e "$FX/stay" ] || exec -a agy bash -c 'while :; do sleep 1; done' agy "\$@"
STUB
chmod +x "$FX/bin/"*
export PATH="$FX/bin:$PATH" AGY_BIN="$FX/bin/agy"
LOGIN_A="user=usra home=$HA login=$HA/$TOK" LOGIN_B="user=usrb home=$HB login=$HB/$TOK" LOGIN_F="user=fleetusr home=$HF login=$HF/$TOK"

brief() { printf '# Lane\n%b\nwork\n' "${1:+Workspace: $1}" > "$T_TMP/brief.md"; }
run_as() { # USER CMD: the launch, as the launcher runs it
  # shellcheck disable=SC2034  # read by spool_agent_exec
  (SPOOL_AGENT_USER="$1"; . "$T_FEAT/lib/spool-env.inc.sh"; spool_agent_exec "$2" </dev/null) >"$T_TMP/run.out" 2>&1
}
# lane USER WORKSPACE [KIND]: start a lane; RC, OUT and what agy saw in RAN.
# It runs as the user the launcher names in its plan, never as USER.
lane() {
  rm -rf "$FX/ran" "$FX/seen" "$T_TMP/plan"; mkdir -p "$T_TMP/plan"; brief "$2"
  local k="${3:-agy}" id=a-077 as; [ "$k" = claude ] && id=c-077
  OUT="$(SPOOL_AGENT_USER="$1" SPAWN_PLAN_DIR="$T_TMP/plan" bash "$T_SCRIPTS/spawn-$k.sh" "$id" "$WD" "$T_TMP/brief.md" x 2>&1)"; RC=$?
  [ "$k" = agy ] && [ -s "$T_TMP/plan/launch.cmd" ] && as="$(sed -n 's/^PLAN run-as .* - \([a-z]*\) (.*/\1/p' <<<"$OUT")" &&
    run_as "$as" "$(cat "$T_TMP/plan/launch.cmd")"
  RAN="$(cat "$FX/ran" 2>/dev/null)"
}
refused() { # LABEL TEXT: refused with TEXT, agy never ran, nothing planned after
  check "$1: refused" [ "$RC" -ne 0 ]
  has "$1: says why" "$2" "$OUT"
  eq "$1: agy did not run on any login" "" "$RAN"
  hasnt "$1: no launch line" "PLAN launch" "$OUT"
}

# ---- 1. two workspaces on one box, each on its own login ----------------------
fixtures
lane usra wsa; eq "1 wsa's lane runs as wsa's user on wsa's login" "$LOGIN_A" "$RAN"
lane usrb wsb; eq "1 wsb's lane runs as wsb's user on wsb's login" "$LOGIN_B" "$RAN"

# the fleet's own start of it: the user is the one the box's claim gives
lane fleetusr wsa; eq "1 the fleet starts wsa's lane as wsa's user on wsa's login" "$LOGIN_A" "$RAN"
eq "1 ... on wsa's own spool root, and it sees no API key" "root=$HA/spool keys=" "$(cat "$FX/seen" 2>/dev/null)"
PR="$(cat "$T_TMP/plan/prompt.txt")"
has "1 ... its seed names the brief in wsa's spool root" "$HA/spool/a-077/lifetime/brief.md" "$PR"
hasnt "1 ... and nothing in the fleet's" "$SPOOL_ROOT/" "$PR"
hasnt "1 ... and no sudo to the box user" "sudo -u boxusr" "$PR"
has "1 ... the launch points at that seed" "$HA/spool/a-077/lifetime/prompt.txt" "$(cat "$T_TMP/plan/launch.cmd")"
lane fleetusr wsb; eq "1 the fleet starts wsb's lane as wsb's user on wsb's login" "$LOGIN_B" "$RAN"

# the WORKDIR the placer names (SPL-10382): wsa's home itself, no git checkout
W0="$WD"; WD="$HA"; lane fleetusr wsa
eq "1 WORKDIR = wsa's home: the lane runs as wsa's user on wsa's login" "$LOGIN_A" "$RAN"
has "1 ... in that directory, with no worktree" "as usra: none, the session runs in $HA" "$OUT"
WD="$HB"; lane fleetusr wsa; eq "1 ... and never on wsb's login, whatever WORKDIR says" "$LOGIN_A" "${RAN:-$LOGIN_A}"
WD="$W0"

# ---- 2. never on another login ------------------------------------------------
lane usrb wsa; refused "2 wsa's lane as wsb's user" "never as 'usrb'"
users "$HF"; lane usra wsa; refused "2 wsa's user with the fleet's HOME" "does not have the home of workspace 'wsa'"
users; lane usra ""; refused "2 a fleet lane as wsa's user" "'usra' is the OS user of workspace 'wsa'"
lane usra wsz; refused "2 a lane of a workspace not hosted here as wsa's user" "a lane of 'wsz' never runs"

# ---- 2b. a Workspace: line that does not read (SPL-10382) ---------------------
for w in Wsa '"wsa"' 'wsa\nWorkspace: wsb'; do
  lane fleetusr "$w"; refused "2b Workspace: ${w:0:3}..." "its Workspace: line cannot be read"; eq "2b ... one line, which prints nothing of the brief" "ERROR: its Workspace: line cannot be read" "$(grep ^ERROR <<<"$OUT")"
done
lane fleetusr Wsa claude; eq "2b CONTROL another kind is not judged" 0 "$RC"
lane fleetusr 'wsz\nthe Workspace: Wsa in a text line\n```\nWorkspace: Wsa\n```'; eq "2b CONTROL the word in a text line or a code block: as before" "$LOGIN_F" "$RAN"

# ---- 3. no login, logged out ----------------------------------------------------
rm -f "$HA/$TOK"
lane usra wsa; refused "3 wsa logged out, wsb and the fleet signed in" "workspace 'wsa' has no agy sign-in on this box"
lane fleetusr wsa; refused "3 ... started by the fleet" "workspace 'wsa' has no agy sign-in on this box"
sign_in "$HA"; rm -f "$HA/.gemini/antigravity-unified-session"
lane usra wsa; refused "3 a token without its companion file is no login" "workspace 'wsa' has no agy sign-in on this box"
lane usrb wsb; eq "3 CONTROL wsb still runs on its own login" "$LOGIN_B" "$RAN"

# ---- 4. a start from the workspace's own spool root ---------------------------
fixtures
printf 'SPOOL_AGENT_USER=usra\nSPOOL_FLEET_TENANT=wsa\n' > "$SPOOL_ROOT/box.env"
lane "" ""; eq "4 its box.env gives wsa's user" 0 "$RC"
run_as usra "$(cat "$T_TMP/plan/launch.cmd")"; eq "4 ... and wsa's login" "$LOGIN_A" "$(cat "$FX/ran" 2>/dev/null)"
lane fleetusr ""; refused "4 an inherited fleet SPOOL_AGENT_USER" "never as 'fleetusr'"
rm -f "$SPOOL_ROOT/box.env"

# ---- 5. a restore after a restart of the box --------------------------------
# restore USER: restore-agy.sh's own line, then run like the launch
restore() {
  rm -f "$FX/ran"
  OUT="$(SPOOL_AGENT_USER="$1" RESTORE_PRINT=1 bash "$T_SCRIPTS/restore-agy.sh" a-077 "$WD" conv-1 2>&1)"; RC=$?
  [ "$RC" -eq 0 ] && run_as "$1" "$OUT"
  RAN="$(cat "$FX/ran" 2>/dev/null)"
}
L="$SPOOL_ROOT/a-077/lifetime"; mkdir -p "$L"
brief wsa; cp "$T_TMP/brief.md" "$L/brief.md"
restore usra; eq "5 wsa's seat comes back on wsa's login" "$LOGIN_A" "$RAN"
has "5 ... and sees no API key" " keys=|" "$(cat "$FX/seen" 2>/dev/null)|"
restore fleetusr; refused "5 wsa's seat restored as the fleet's user" "never as 'fleetusr'"
rm -f "$HA/$TOK"; restore usra; refused "5 wsa's seat after a log-out" "has no agy sign-in"
sign_in "$HA"; rm -f "$L/brief.md"; printf 'wsa\tdev\n' > "$L/issue-tenant"
restore fleetusr; refused "5 no brief left, the issue's workspace counts" "never as 'fleetusr'"
rm -rf "${SPOOL_ROOT:?}/a-077"

# ---- 6. what does not change --------------------------------------------------
lane fleetusr ""; eq "6 a fleet lane runs on the fleet's login" "$LOGIN_F" "$RAN"
eq "6 ... on the fleet's spool root, and it sees no API key" "root=$SPOOL_ROOT keys=" "$(cat "$FX/seen" 2>/dev/null)"
lane fleetusr wsz; eq "6 a workspace not hosted here: as before, the fleet's login (spec 159 T4 is open)" "$LOGIN_F" "$RAN"
lane fleetusr wsa claude; eq "6 another kind is not judged" 0 "$RC"

# ---- 7. a private VM: the claim under workspace_base ------------------------
VM="$T_TMP/vm"; mkdir -p "$VM/wsa"; printf 'wsa\n' > "$VM/claim"; sign_in "$VM/wsa"; users "$VM/wsa"
export SPL_WS_BASE="$VM" SPL_FLEET_WS_BASE="$T_TMP/none"
lane usra wsa; eq "7 a private VM's lane runs on its workspace's login" "user=usra home=$VM/wsa login=$VM/wsa/$TOK" "$RAN"
lane fleetusr wsa; eq "7 ... whoever starts it" "user=usra home=$VM/wsa login=$VM/wsa/$TOK" "$RAN"
lane usrb wsz; eq "7 CONTROL wsb is not hosted here: not judged" 0 "$RC"

# ---- 7b. wsa's brief holds topics of wsa only (SPL-10384) -----------------------
# The launcher's own steps, live, up to the copy into wsa's home; the desks are
# fakes: $FX/desk/<workspace>/<topic>, every read logged.
export SPL_WS_BASE="$T_TMP/none" SPL_FLEET_WS_BASE="$T_TMP/fleet"; fixtures
export SPOOL_FLEET_STATE_ROOT="$FX/state" SPOOL_FLEET_ENV=prd TOPIC_TEXT_READ_CMD="$FX/bin/read-desk" FX
printf '#!/usr/bin/env bash\necho "$1" >>"$FX/asked"\ncat "$FX/desk/$1/$2" 2>/dev/null\n' > "$FX/bin/read-desk"; chmod +x "$FX/bin/read-desk"
n=0; for w in wsa wsb wst; do
  n=$((n + 1)); mkdir -p "$FX/state/prd/desk/$w" "$FX/desk/$w"
  printf '{"v":1,"from":"HUM-%s","ts":"2026-10-01T10:00:00Z","body":"words of %s"}\n' "$n" "$w" > "$FX/desk/$w/$n$n$n$n$n$n$n$n-2222-4333-8444-555555555555"
done
UA=11111111-2222-4333-8444-555555555555 UB=22222222-2222-4333-8444-555555555555 UT=33333333-2222-4333-8444-555555555555
printf 'wsa\trules\t%s\tprd\tc-900\nwsb\trules\t%s\tprd\tc-900\n' "$UA" "$UB" > "$SPOOL_ROOT/channel-rules.tsv"
# topics ID WORKSPACE LINKS [ENV=VAL ...]: BR = the brief (and rules) the session reads
topics() {
  local id="$1" ws="$2" links="$3"; shift 3; rm -f "$FX/asked"
  brief "$ws"; printf '%b' "$links" >> "$T_TMP/brief.md"
  OUT="$(env SPOOL_AGENT_USER=fleetusr SPOOL_FLEET_TENANT=wst SPAWN_DRY_RUN=0 CHANNEL_RULES_EXPORT_CMD='echo "rules of $CR_TENANT"' "$@" bash -c '
    _SP_DIR="$1/scripts" TITLE="$2" BRIEF="$3" SPAWN_KIND=agy SPAWN_BIN_VAR=AGY_BIN MSGDIR="$SPOOL_ROOT/$2"
    . "$1/lib/spool-env.inc.sh"; . "$1/lib/agent-dir.inc.sh"; . "$1/scripts/spawn-core.inc.sh"
    _spawn_ws_user; _spawn_channel_find; _spawn_brief_step; _spawn_channel_rules; PROMPT=seed; _spawn_seed_file' _ "$T_FEAT" "$id" "$T_TMP/brief.md" 2>&1)"
  BR="$(cat "$SPOOL_ROOT/$id/lifetime/"{brief,channel-rules}.md 2>/dev/null)"
  [ "$ws" != wsa ] || BR="$(cat "$HA/spool/$id/lifetime/"{brief,channel-rules}.md 2>/dev/null)"
}
ALL="https://wsa.example.com/t/$UA\nhttps://wst.example.com/t/$UT\nhttps://wsb.example.com/t/$UB\n"
topics a-081 wsa "$ALL"
has "7b wsa's own topic is in its brief" "> words of wsa" "$BR"
hasnt "7b the fleet's topic is not" "words of wst" "$BR"; hasnt "7b a third workspace's topic is not" "words of wsb" "$BR"
hasnt "7b ... nor an author of them" "HUM-3" "$BR"
eq "7b ... one line for each" 2 "$(grep -cE "^Topic ($UT|$UB): cannot be read: " <<<"$BR")"
eq "7b ... and no other desk is asked" wsa "$(sort -u "$FX/asked" 2>/dev/null | paste -sd,)"
topics a-082 wsa "https://wsa.example.com/t/$UB\n"; hasnt "7b wsa's host, wsb's topic: no text" "words of wsb" "$BR"
has "7b ... the line" "Topic $UB: cannot be read" "$BR"
topics a-083 wsa ""; hasnt "7b no link: no section" "Topic text" "$BR"
topics a-084 wsa "$ALL" SPAWN_TOPIC_TEXT=0; hasnt "7b SPAWN_TOPIC_TEXT=0: no section" "Topic text" "$BR"
has "7b ... the brief is still there" "https://wsa.example.com/t/$UA" "$BR"
topics a-081 wsa "$ALL" SPAWN_REUSE_ID=1; eq "7b a respawn keeps its one section" 1 "$(grep -c '^## Topic text' <<<"$BR")"
topics a-085 wsa "Channel: wsb #rules\n"; hasnt "7b another workspace's channel rules are not copied" "rules of wsb" "$BR"
mkdir -p "$SPOOL_ROOT/a-086/lifetime"; echo "rules of wsb" > "$SPOOL_ROOT/a-086/lifetime/channel-rules.md"
topics a-086 wsa ""; hasnt "7b ... nor a file an earlier lane of the id left" "rules of wsb" "$BR"
topics a-087 wsa "Channel: wsa #rules\n"; has "7b its own are" "rules of wsa" "$BR"
topics a-088 "" "$ALL" SPOOL_AGENT_USER=usra SPOOL_FLEET_TENANT=wsa
hasnt "7b a start from wsa's own spool root, no Workspace line: the same" "words of wsb" "$BR"
topics a-089 "" "${ALL}Channel: wsb #rules\n"
eq "7b CONTROL a fleet lane gets every text, as before" "words of wsa,words of wst,words of wsb,rules of wsb" "$(grep -oE '(words|rules) of ws.' <<<"$BR" | paste -sd,)"
eq "7b a name that is no workspace name: usage, nothing read" "2 " "$(O="$(bash "$T_SCRIPTS/topic-text.sh" --workspace 'x y' "$T_TMP/brief.md" 2>/dev/null)"; echo "$? $O")"
unset SPOOL_FLEET_STATE_ROOT SPOOL_FLEET_ENV TOPIC_TEXT_READ_CMD; rm -f "$SPOOL_ROOT/channel-rules.tsv"

# ---- 8. the worktree and the copies, made by wsa's user ------------------------
export SPL_WS_BASE="$T_TMP/none" SPL_FLEET_WS_BASE="$T_TMP/fleet"; fixtures
g() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master "$@"; }
g init -q "$T_TMP/src" && g -C "$T_TMP/src" commit -q --allow-empty -m one
g clone -q "$T_TMP/src" "$HA/repo"; g clone -q "$T_TMP/src" "$T_TMP/fleetrepo"
W0="$WD"; WD="$HA/repo"; lane fleetusr wsa
has "8 a git WORKDIR: a worktree in wsa's home" "as usra: $HA/repo-wt/a-077 -b a-077-x origin/master" "$OUT"
WD="$T_TMP/fleetrepo"; lane fleetusr wsa; refused "8 a checkout outside wsa's home" "is outside the home of the workspace"
WD="$W0"
# shellcheck disable=SC2034  # read by spool_as_agent
lib() { (SPOOL_AGENT_USER=usra; . "$T_FEAT/lib/spool-env.inc.sh"; . "$T_FEAT/lib/agent-dir.inc.sh"; . "$T_FEAT/lib/ws-lane-user.inc.sh"; "$@") 2>&1; }
O="$(lib ws_lane_worktree "$HA/repo" "$HA" a-077 a-077-x 1 0)"
eq "8 live: dir, checkout, branch, trunk, worktree" "$HA/repo-wt/a-077 $HA/repo a-077-x master $HA/repo-wt/a-077" "$(paste -sd' ' <<<"$O")"
eq "8 ... the worktree is on its branch" a-077-x "$(git -C "$HA/repo-wt/a-077" rev-parse --abbrev-ref HEAD 2>&1)"
has "8 ... a new lane never takes over one that is there" "is already there" "$(lib ws_lane_worktree "$HA/repo" "$HA" a-077 b 1 0)"
has "8 ... a respawn does" "a-077-x" "$(lib ws_lane_worktree "$HA/repo" "$HA" a-077 b 1 1)"
mkdir -p "$T_TMP/life"; echo b > "$T_TMP/life/brief.md"; echo p > "$T_TMP/life/prompt.txt"
lib ws_lane_put "$T_TMP/life" "$HA/spool/a-078" prompt.txt brief.md channel-rules.md
eq "8 the seed and the brief are in wsa's spool root" "b p" "$(cat "$HA/spool/a-078/lifetime/"{brief.md,prompt.txt} 2>&1 | paste -sd' ')"
check "8 ... with its inbox" [ -d "$HA/spool/a-078/inbox" ]
lib ws_lane_put "$T_TMP/life" "$HA/repo/.git/HEAD/x" brief.md >/dev/null; check "8 ... a dir it cannot make fails" [ $? -ne 0 ]

# ---- 9. a restart of the box: the boot restore, in a real tmux -----------------
# a-071 wsa, a-072 wsb (signed out), a-073 the fleet's own, a-074 names no
# workspace, a-075 of a workspace whose claim is gone. The boot killed them all.
fixtures; rm -f "$HB/$TOK"; echo "usrz $T_TMP/gone" >> "$FX/users"; : > "$FX/stay"; : > "$FX/told"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
printf '#!/bin/sh\necho "$*" >> "%s/told"\n' "$FX" > "$FX/bin/send"
export PROJ_PATH="$T_REPO/csi-spl-orc" IDENTITY_SOCKET_OWNER=boxusr IDENTITY_RESTORE_PAUSE=0 IDENTITY_RESTORE_SETTLE=0 IDENTITY_RESTORE_SESSION=t
AI_TRANSCRIPT_HOME_MAP="$(id -un):$HA"; export AI_TRANSCRIPT_HOME_MAP IDENTITY_RESTORE_SEND="$FX/bin/send"
t_tmux
seat() { # ID WORKSPACE USER
  mkdir -p "$SPOOL_ROOT/$1/lifetime" "$SPOOL_ROOT/agents" "$T_TMP/w/$1"; brief "$2"; cp "$T_TMP/brief.md" "$SPOOL_ROOT/$1/lifetime/brief.md"
  jq -n --arg i "$1" --arg u "$3" --arg w "$T_TMP/w/$1" '{v: 1, id: $i, kind: "agy", session_id: ("conv-" + $i), worktree: $w, title: "x", user: $u,
    pid: 4000000, proc_start: "1", tmux_session: "t", alive: true, updated_at: "2026-10-01T02:00:00Z"}' --indent 1 -S > "$SPOOL_ROOT/agents/$1.json"
}
act() { # ACTION [VAR=VALUE...]
  env SPOOL_AGENT_USER=fleetusr DRY_RUN=0 "${@:2}" bash -c 'do_log() { echo "$*"; }
    for f in agent-identity-restore agent-login-check ws-vendor-restart; do . "$PROJ_PATH/src/bash/run/spl-$f.func.sh"; done; "$1"' _ "$1" 2>&1
}
windows() { tmux -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' | grep -oE 'a-07[1-5]' | sort | paste -sd' '; }
seat a-071 wsa usra; seat a-072 wsb usrb; seat a-073 "" fleetusr; seat a-074 "" usra; seat a-075 wsz usrz
OUT="$(act do_spl_agent_identity_restore DRY_RUN=1)"
has "9 the dry run plans wsa's lane as wsa's user" "RESTORE a-071: agy session conv-a-071 in $T_TMP/w/a-071, as usra," "$OUT"
eq "9 ... and tells nobody" "" "$(cat "$FX/told")"
OUT="$(act do_spl_agent_identity_restore)"
wait_event 20 test -s "$FX/ran.a-071"; wait_event 20 test -s "$FX/ran.a-073"
eq "9 wsa's lane is back on wsa's login, in wsa's spool root, with no API key" "$LOGIN_A root=$HA/spool keys=" "$(cat "$FX/ran.a-071" 2>/dev/null)"
has "9 ... its restore note is there" "SESSION RESTORED" "$(cat "$HA/spool/a-071/lifetime/kick.txt" 2>/dev/null)"
eq "9 the fleet's own seat comes back as before" "$LOGIN_F root=$SPOOL_ROOT keys=" "$(cat "$FX/ran.a-073" 2>/dev/null)"
eq "9 only those two have a window" "a-071 a-073" "$(windows)"
has "9 no sign-in: it stays down" "REFUSE  a-072: workspace 'wsb' has no agy sign-in on this box" "$OUT"
has "9 no workspace named: never as the fleet's user" "REFUSE  a-074: 'usra' is the OS user of workspace 'wsa'" "$OUT"
has "9 the claim is gone" "REFUSE  a-075: it ran as 'usrz', and workspace 'wsz' is not hosted on this box any more" "$OUT"
eq "9 the holder gets one line for each" "1 1 1" "$(for i in 2 4 5; do grep -c "restore of a-07$i on" "$FX/told"; done | paste -sd' ')"
OUT="$(act do_spl_agent_identity_restore)"
has "9 a second run: wsa's lane is known as running" "SKIP    a-071: already running" "$OUT"
eq "9 ... no second window and no second line" "a-071 a-073 3" "$(windows) $(grep -c . "$FX/told")"
eq "9 the map has it as the lane of its pane" "conv-a-071 true" "$(jq -r '"\(.session_id) \(.alive)"' "$SPOOL_ROOT/agents/a-071.json")"
tmux -S "$SPOOL_TMUX_SOCKET" list-panes -a -F '#{session_name}	#{window_id}	#{pane_id}	#{pane_pid}	#{window_name}' | sed 's/a-071/a-099/' > "$T_TMP/panes"
has "9 ... but not from a pane that is not named for it" "a-071 belongs to spool root $HA/spool" "$(AI_PANES_FILE="$T_TMP/panes" bash -c '. "$1/lib/agent-identity.inc.sh"; ai_record' _ "$T_FEAT" 2>&1)"
sign_in "$HB"
OUT="$(act do_spl_ws_vendor_restart TENANT_ID=wsb VENDOR_KIND=agy WS_VENDOR_USER=usrb WS_VENDOR_LOGIN=ok WS_VENDOR_SEATS_CMD=true WS_VENDOR_HUB_CMD=true)"
wait_event 20 test -s "$FX/ran.a-072"
eq "9 a later sign-in brings wsb's lane back on wsb's login" "$LOGIN_B root=$HB/spool keys=" "$(cat "$FX/ran.a-072" 2>/dev/null)"
has "9 ... and counts it" "stopped=0 restored=1 skipped=none" "$OUT"
check "9 ... its wait mark is gone" [ ! -e "$SPOOL_ROOT/a-072/lifetime/ws-wait" ]

t_done
