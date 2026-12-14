#!/usr/bin/env bash
# SPL-7882: spawn-remote.sh --serve says SPAWNED only when an agent runs. On
# 2026-12-13 20:54:56Z a launcher ended in "ERROR: mkdir -p ... FAILED", its
# pane fell to the bare shell a failed launcher leaves, and the receiver wrote
# SPAWNED and answered ok: spawn-window read a live pane with no input box as
# a slow start (one WARN, exit 0), and looked at no kind but claude and codex.
#   1. the launcher fails (a real mkdir error, through spawn-core's own
#      _sp_fail): FAILED with its ERROR line, for claude and for grok (a kind
#      with no input box check); the reply is failed, no "<ID> <PANE>", the
#      window gone, the try journalled fail:F1, a claimed ask back in line;
#   2. the CLI is not there (the harness dies, the pane falls to the shell);
#   3. a launcher that never starts its CLI: FAILED at the bound;
#   4. CONTROL: an agent that runs is SPAWNED as before: claude with its input
#      box, claude with none in time (the WARN stays), grok by its process;
#   5. CONTROL: a CLI whose process is not named after its binary is SPAWNED:
#      mistral's vibe titles itself "Vibe CLI" (R7 g-848: a healthy pane was
#      killed at the bound), qwen runs under a node or python loader. The
#      alias list is one: bash and agent-identity.py agree.
# The serve runs the REAL spawn-window.sh on a PRIVATE tmux server; a tmux shim
# runs a stub in place of spawn-<kind>.sh, so no agent is ever started.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
SR="$T_SCRIPTS/spawn-remote.sh"
WD="$T_TMP/plain"; mkdir -p "$WD" "$T_TMP/bin" "$SPOOL_ROOT/dispatch" "$SPOOL_ROOT/c-001/inbox"
printf 'SPOOL_DESK_BOX=box-a\n' >"$SPOOL_ROOT/box.env"
printf 'LEASE_ORCH=c-001\n' >"$SPOOL_ROOT/dispatch/lease.conf"
printf 'c-001@box-b 1790995313\n' >"$SPOOL_ROOT/dispatch/lease.orch"
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" RETIRE_LANE=0 SPOOL_ID_REAP_H=6 SPOOL_BIN=/opt/x/spool
export SPAWN_BOX=local SPAWN_BOX_PICK=0 SPOOL_SHOW_PANE=0 SPAWN_HUB_DNS_CMD="echo uplink-dns ok stub"
export CLAUDE_BIN="$T_TMP/bin/claude" GROK_BIN="$T_TMP/bin/grok" AGY_BIN="$T_TMP/bin/agy" QWEN_BIN="$T_TMP/bin/qwen" MISTRAL_BIN="$T_TMP/bin/vibe"
unset DRY_RUN SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND SPAWN_ASK_ID SPAWN_ASK_CLAIM LANE_FLEET SPAWN_START_CHECK
t_tmux

# The stub launcher, by $T_TMP/mode. The failed ones leave the pane exactly as
# spawn-core does: _sp_fail is its own function, "ended" its last lines.
: >"$T_TMP/a-file"
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
. "$T_SCRIPTS/spawn-core.inc.sh"
cli="$T_TMP/bin/\$STUB_KIND"; [ "\$STUB_KIND" != mistral ] || cli="$T_TMP/bin/vibe"
case "\$(cat "$T_TMP/mode")" in
  mkdir-fail) mkdir -p "$T_TMP/a-file/wt" || _sp_fail "mkdir -p $T_TMP/a-file/wt FAILED" ;;
  no-cli) echo "spool-harness: agent command '\$STUB_KIND' not found" >&2
          echo " \$STUB_KIND session '\$1' ended. Pane kept open so the window stays"; exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc ;;
  hang) sleep 600 ;;
  box) printf '%s\n' '────────' '❯ ' '────────'; "\$cli" ;;
  no-box) "\$cli" ;;
esac
EOS
printf '#!/usr/bin/env bash\nsleep 600\n' | tee "$T_TMP/bin/claude" >"$T_TMP/bin/grok"
# vibe as measured (2.26.0): python starts it, then setproctitle rewrites the
# cmdline to "Vibe CLI". qwen: a script its loader names in argv[1]. agy: itself.
printf '#!/usr/bin/env bash\nexec -a "Vibe CLI" sleep 600\n' >"$T_TMP/bin/vibe"
printf '#!/usr/bin/env python3\nimport time\ntime.sleep(600)\n' >"$T_TMP/bin/qwen"
printf '#!/usr/bin/env bash\nexec -a agy sleep 600\n' >"$T_TMP/bin/agy"
L="$(readlink -f "$T_SCRIPTS")"
REAL_TMUX="$(command -v tmux)"
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*) c="\${@: -1}"; for k in claude grok agy qwen mistral; do p="$L/spawn-\$k.sh"; c="\${c//"bash \$p"/"STUB_KIND=\$k bash $T_TMP/stub-launch.sh"}"; done; set -- "\${@:1:\$#-1}" "\$c" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
# The reply, as the requester would get it; the claim action of the ask cases.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$T_TMP/replies" >"$T_TMP/bin/send"
cat >"$T_TMP/bin/claim" <<EOS
#!/usr/bin/env bash
if [ "\${CLAIM_RELEASE:-}" = 1 ]; then echo "\$ASK_ID" >>"$T_TMP/released"; echo "claim released \$ASK_ID"; else echo "claim ok \$ASK_ID prior=queued by=\$ASK_BY"; fi
EOS
# serve() puts /usr/bin first in PATH, so the shim's dir goes in front here.
printf '#!/usr/bin/env bash\nPATH="%s:$PATH" exec bash "%s" "$@"\n' "$T_TMP/bin" "$T_SCRIPTS/spawn-window.sh" >"$T_TMP/bin/window"
chmod +x "$T_TMP"/bin/*

N=0
# One request of KIND with the stub in MODE, one serve tick. Sets LOG (its
# serve.log line), REPLY, TOOK.
serve_one() {  # MODE KIND [VAR=value...]
  local mode="$1" kind="$2" id t0=$SECONDS; shift 2
  N=$((N + 1)); id="req-0000-$N"
  echo "$mode" >"$T_TMP/mode"; : >"$T_TMP/replies"; : >"$T_TMP/released"
  jq -n --arg m "$id" --arg b "$(printf 'spawn-request v1\nkind: %s\ntitle: auto\nworkdir: %s\nslug: s%s\n%s---\n' "$kind" "$WD" "$N" "${ASK:+ask: $ASK$'\n'}")" \
    '{v:1, msg_id:$m, task_id:("task-" + $m), ts:"x", from:"c-001@box-b", to:"c-001", kind:"task", body:$b, files:[]}' \
    >"$SPOOL_ROOT/c-001/inbox/$id.json"
  env SPAWN_START_CHECK_WAIT=20 START_CHECK_POLL=0.2 SPAWN_REMOTE_SEND_CMD="$T_TMP/bin/send" \
    SPAWN_REMOTE_WINDOW_CMD="$T_TMP/bin/window" "$@" bash "$SR" --serve >"$T_TMP/serve.out" 2>&1
  LOG="$(awk -F'\t' -v m="$id" '$3 == m' "$SPOOL_ROOT/spawn-remote/serve.log" 2>/dev/null)"
  REPLY="$(cat "$T_TMP/replies")"; TOOK=$((SECONDS - t0))
}
verdict() { cut -f2 <<<"$LOG"; }
lanes() { "$REAL_TMUX" -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' | grep -cE '^[acgmq]-[0-9]{3}'; }
fails() { grep -c 'fail:F1' "$SPOOL_ROOT/dispatch/attempts.tsv" 2>/dev/null; }

# --- 1. the launcher fails -----------------------------------------------------
n=0
for kind in claude grok; do
  serve_one mkdir-fail "$kind"; n=$((n + 1))
  eq "1. $kind, the launcher's mkdir fails: FAILED, not SPAWNED" FAILED "$(verdict)"
  has "...with the launcher's own error line" "ERROR: mkdir -p $T_TMP/a-file/wt FAILED" "$LOG"
  has "...the requester is told failed, with that line" "ERROR: mkdir -p $T_TMP/a-file/wt FAILED" "$(grep -A3 'status: failed' <<<"$REPLY")"
  hasnt "...and never ok" "status: ok" "$REPLY"
  eq "...its window is gone" 0 "$(lanes)"
  eq "...the try is journalled fail:F1" "$n" "$(fails)"
  if [ "$TOOK" -lt 15 ]; then ok "...at once (${TOOK} s), not after the check's full wait"; else nok "...took ${TOOK} s"; fi
done
ASK=0123abcd-0000-4000-8000-000000000000 serve_one mkdir-fail claude LANE_FLEET=main SPAWN_ASK_CLAIM_CMD="$T_TMP/bin/claim"
eq "1. a claimed spawn request: FAILED" FAILED "$(verdict)"
eq "...the ask is back in line, never placed" 0123abcd-0000-4000-8000-000000000000 "$(cat "$T_TMP/released")"
has "...and the reason is still the launcher's error line" "ERROR: mkdir -p" "$LOG"

# --- 2. the CLI never started ----------------------------------------------------
serve_one no-cli grok
eq "2. the harness finds no CLI and the pane falls to a shell: FAILED" FAILED "$(verdict)"
has "...with the harness's line" "spool-harness: agent command 'grok' not found" "$LOG"

# --- 3. the launcher hangs --------------------------------------------------------
serve_one hang grok SPAWN_AGENT_PROC_WAIT=2
eq "3. a launcher that starts no CLI within the bound: FAILED" FAILED "$(verdict)"
has "...and says so" "no grok process within 2s" "$LOG"
eq "...its window is gone" 0 "$(lanes)"

# --- 4. CONTROL: a running agent ---------------------------------------------------
serve_one box claude
eq "4. CONTROL: claude draws its input box: SPAWNED" SPAWNED "$(verdict)"
has "...the reply is ok" "status: ok" "$REPLY"
eq "...its window stays" 1 "$(lanes)"
serve_one no-box claude SPAWN_START_CHECK_WAIT=1
eq "4. CONTROL: claude runs but draws no box in time: SPAWNED" SPAWNED "$(verdict)"
serve_one no-box grok
eq "4. CONTROL: grok, by its process: SPAWNED" SPAWNED "$(verdict)"
eq "...all three windows stay" 3 "$(lanes)"

# --- 5. CONTROL: a process not named after its binary -------------------------------
n=3
for kind in mistral agy qwen; do
  serve_one no-box "$kind" SPAWN_AGENT_PROC_WAIT=5; n=$((n + 1))
  eq "5. CONTROL: a healthy $kind: SPAWNED" SPAWNED "$(verdict)"
  eq "...its window stays" "$n" "$(lanes)"
done
serve_one hang mistral SPAWN_AGENT_PROC_WAIT=2
eq "5. mistral whose CLI never starts is still FAILED" FAILED "$(verdict)"
. "$T_FEAT/lib/proc-owner.inc.sh"
pairs="$(python3 -c 'import ast,sys
for n in ast.parse(open(sys.argv[1]).read()).body:
    if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "BIN_KIND":
        for k, v in ast.literal_eval(n.value).items(): print(k + "\t" + v)' "$T_SCRIPTS/agent-identity.py")"
has "5. agent-identity.py's BIN_KIND is read" "Vibe CLI" "$pairs"
while IFS=$'\t' read -r name kind; do
  spool_cli_kind "$name"; eq "...'$name' is $kind in bash too" "$kind" "$REPLY"
done <<<"$pairs"

t_done
