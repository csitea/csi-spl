#!/usr/bin/env bash
# SPL-7929: the lease holder brings a dead seat on ANOTHER box back through the
# hub (spawn-remote.sh --restore): the target's receiver, a cron job and not a
# seat, runs its own do_spl_agent_identity_restore and answers id, session, pid.
#
# Two spool roots as in test-spawn-remote.sh: B (box sat) asks, A (box home) is
# the box where every agent is dead - no tmux server runs there at all. The hub
# leg is SPOOL_FLEET_RELAY_CMD, a fake that writes into the other root. The
# action is the real one; only the vendor CLI is a stub: a fake
# restore-claude.sh adapter that becomes a process with argv[0]=claude carrying
# SPOOL_AGENT_ID, in a private tmux server the restore has to start itself.
#
#   1. the orch holder restores a dead seat: its own session, worktree and id;
#      the reply reads back id, session and pid; once only; the started tmux
#      server does not keep the receiver's lock
#   2. the dispatch holder may ask too
#   3. anyone else is refused: another id, the same id on another box, nobody
#      when both leases read none@unreachable
#   4. an unknown id is refused, and so is one that is not an id
#   5. a seat that is running is not started twice; the reason has its pid
#   6. an expired request, or one with no expiry, starts nothing
#   7. a restore that starts nothing, or whose CLI dies, is never an ok
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SR="$T_SCRIPTS/spawn-remote.sh"
A="$T_TMP/machine-a" B="$T_TMP/machine-b" W="$T_TMP/wt" AD="$T_TMP/adapters" H="$T_TMP/home"
for id in c-001 c-002 c-005; do mkdir -p "$A/$id/inbox" "$B/$id/inbox"; done
mkdir -p "$A/dispatch" "$B/dispatch" "$A/agents" "$AD" "$H/.claude/sessions"
printf 'SPOOL_DESK_BOX=home\n' >"$A/box.env"
printf 'SPOOL_DESK_BOX=sat\n' >"$B/box.env"
printf 'LEASE_ORCH=c-001\n' | tee "$A/dispatch/lease.conf" >"$B/dispatch/lease.conf"
leases() { printf '%s 1790995313\n' "$1" >"$A/dispatch/lease.orch"; printf '%s 1790995313\n' "$2" >"$A/dispatch/lease"; }
leases c-001@sat c-002@sat

cat >"$T_TMP/fake-hub" <<EOF
#!/usr/bin/env bash
from="" to="" kind="" body="" task="" tobox=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --from) from="\$2" ;; --to) to="\$2" ;; --kind) kind="\$2" ;;
    --body) body="\$2" ;; --task) task="\$2" ;; --to-box) tobox="\$2" ;;
  esac
  shift 2
done
case "\$tobox" in home) root="$A" ;; sat) root="$B" ;; *) echo "cannot resolve to_box" >&2; exit 3 ;; esac
id="\$(python3 -c 'import uuid; print(uuid.uuid4())')"
jq -n --arg m "\$id" --arg t "\${task:-\$id}" --arg f "\$from@\$FAKE_FROM_BOX" --arg to "\$to" \\
  --arg k "\$kind" --arg b "\$body" '{v:1, msg_id:\$m, task_id:\$t, ts:"x", from:\$f, to:\$to, kind:\$k, body:\$b, files:[]}' \\
  >"\$root/\$to/inbox/\$id.json"
echo '{"delivery":"sent","msg_id":"m","task_id":"t","ts":"x"}'
EOF
# The vendor CLI's stand-in; with $T_TMP/cli-dies it exits at once.
cat >"$AD/restore-claude.sh" <<EOF
#!/usr/bin/env bash
printf '%s|%s|%s|%s\n' "\$1" "\$2" "\$3" "\$(id -un)" >>"$T_TMP/started"
[ ! -e "$T_TMP/cli-dies" ] || exit 1
cd "\$2" || exit 1
export HOME="$H" SPOOL_AGENT_ID="\$1"
st=\$(sed 's/^.*) //' /proc/\$\$/stat | cut -d' ' -f20)
printf '{"pid":%s,"sessionId":"%s","cwd":"%s","procStart":"%s","name":"%s restored"}' \$\$ "\$3" "\$2" "\$st" "\$1" >"$H/.claude/sessions/\$\$.json"
exec -a claude sleep 600
EOF
chmod +x "$T_TMP/fake-hub" "$AD/restore-claude.sh"
seat() {  # ID SID ; a dead seat of box home: its record, worktree and transcript
  local p; mkdir -p "$W/$1"
  p="$H/.claude/projects/$(printf '%s' "$W/$1" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$p"
  printf '{"type":"agent-name","agentName":"x"}\n' >"$p/$2.jsonl"
  jq -n --arg i "$1" --arg s "$2" --arg w "$W/$1" '{v:1, id:$i, kind:"claude", session_id:$s, worktree:$w, title:"lane",
    user:null, pid:4000000, proc_start:"1", tmux_session:"main", window_id:"@9", pane_id:"%9", alive:false,
    updated_at:"2026-10-01T02:00:00Z"}' >"$A/agents/$1.json"
}
# Legacy ids: the action reads the real /proc, where a c-NNN may be a live lane.
for n in 1 2 3 4; do seat "CLE-81$n" "s-81$n"; done
on() {  # ROOT BOX CMD...
  local root="$1" box="$2"; shift 2
  env SPOOL_ROOT="$root" FAKE_FROM_BOX="$box" SPOOL_FLEET_RELAY_CMD="$T_TMP/fake-hub" SPAWN_REMOTE_POLL=1 \
    AI_TRANSCRIPT_HOME="$H" AI_OWNER_HOP=0 IDENTITY_RESTORE_ADAPTER_DIR="$AD" IDENTITY_RESTORE_SETTLE=2 \
    SPAWN_REMOTE_RESTORE_PID_S="${PID_S:-20}" "$@"
}
serve_a() { on "$A" home bash "$SR" --serve 2>>"$T_TMP/serve.err"; }
started() { [ -f "$T_TMP/started" ] && wc -l <"$T_TMP/started" || echo 0; }
log_a() { cat "$A/spawn-remote/serve.log" 2>/dev/null; }
# A request from B in the background; A's receiver ticks until it is answered.
REQ_WAIT="${T_REQ_WAIT:-120}"
req_b() {  # OUT_FILE ARGS...
  local out="$1" _; shift
  ( on "$B" sat bash "$SR" --restore --box home --wait "$REQ_WAIT" "$@" >"$out" 2>"$out.err"; echo $? >"$out.rc" ) &
  for _ in $(seq 1 "$REQ_WAIT"); do serve_a; [ -f "$out.rc" ] && break; sleep 1; done
  wait
}
by_hand() {  # BODY ; a request the request side would not write
  on "$B" sat bash "$T_SCRIPTS/spool-send.sh" --from c-001 --to c-001@home --kind task --no-ask --no-poke --body "$1" >/dev/null 2>&1
  serve_a
}

# ---- 1. the orch holder brings a dead seat back ------------------------------
check "1. CONTROL no tmux server runs on the dead box" bash -c '! tmux -S "$1" ls >/dev/null 2>&1' _ "$SPOOL_TMUX_SOCKET"
req_b "$T_TMP/r1" --from c-001 CLE-811
eq "1. the orch holder's restore: exit 0" 0 "$(cat "$T_TMP/r1.rc")"
pid="$(sed -n 's/.* pid=\([0-9]*\).*/\1/p' "$T_TMP/r1")"
check "1. the read-back: id, resumed session, pid, pane" grep -qxE 'CLE-811@home session=s-811 pid=[0-9]+ pane=%[0-9]+' "$T_TMP/r1"
check "1. ... that pid is a live process carrying the id" bash -c 'tr "\0" "\n" <"/proc/$1/environ" | grep -qx SPOOL_AGENT_ID=CLE-811' _ "${pid:-0}"
eq "1. its own id, worktree and session, as the agent user" "CLE-811|$W/CLE-811|s-811|$SPOOL_AGENT_USER" "$(cat "$T_TMP/started" 2>/dev/null)"
has "1. serve.log says RESTORED" "RESTORED" "$(log_a)"
check "1. the tmux server the restore started does not hold the receiver's lock" flock -n "$A/spawn-remote/serve.lock" true
serve_a
eq "1. a second tick does not start it again" 1 "$(started)"

# ---- 2. the dispatch holder may ask too --------------------------------------
req_b "$T_TMP/r2" --from c-002 CLE-812
eq "2. the dispatch holder's restore: exit 0" 0 "$(cat "$T_TMP/r2.rc")"
has "2. ... the read-back" "CLE-812@home session=s-812 pid=" "$(cat "$T_TMP/r2")"
eq "2. ... started" 2 "$(started)"

# ---- 3. anyone else is refused -----------------------------------------------
req_b "$T_TMP/r3" --from c-005 CLE-813
eq "3. c-005@sat holds no lease: exit 4" 4 "$(cat "$T_TMP/r3.rc")"
has "3. ... the reason names both holders" "c-001@sat, c-002@sat" "$(cat "$T_TMP/r3.err")"
has "3. ... serve.log says REFUSED" "REFUSED" "$(log_a | tail -1)"
leases c-001@box-desk c-002@box-desk
req_b "$T_TMP/r3b" --from c-001 CLE-813
eq "3. c-001@sat while the lease says c-001@box-desk: exit 4" 4 "$(cat "$T_TMP/r3b.rc")"
leases none@unreachable none@unreachable
req_b "$T_TMP/r3c" --from c-001 CLE-813
eq "3. none@unreachable accepts nobody: exit 4" 4 "$(cat "$T_TMP/r3c.rc")"
leases c-001@sat c-002@sat
eq "3. ... nothing was started" 2 "$(started)"

# ---- 4. an unknown id --------------------------------------------------------
req_b "$T_TMP/r4" --from c-001 CLE-899
eq "4. an id with no record on that box: exit 4" 4 "$(cat "$T_TMP/r4.rc")"
has "4. ... the reason says so" "refused by home: unknown id CLE-899: no record on home" "$(cat "$T_TMP/r4.err")"
for bad in '../CLE-813' 'CLE-813 CLE-814' 'CLE-813;id' ''; do
  on "$B" sat bash "$SR" --restore --box home --from c-001 "$bad" >/dev/null 2>&1; rc=$?
  eq "4. '$bad' is no agent id, the request side: exit 2" 2 "$rc"
  by_hand "$(printf 'restore-request v1\nid: %s\nexpires: %s\n---\n' "$bad" "$(( $(date +%s) + 600 ))")"
  has "4. ... by hand, the receiver: REJECTED" "REJECTED" "$(log_a | tail -1)"
done
eq "4. ... nothing was started" 2 "$(started)"

# ---- 5. a running seat -------------------------------------------------------
req_b "$T_TMP/r5" --from c-001 CLE-811
eq "5. a running seat: exit 4" 4 "$(cat "$T_TMP/r5.rc")"
has "5. ... the reason names its pid" "refused by home: already running (pid ${pid:-none})" "$(cat "$T_TMP/r5.err")"
eq "5. ... not started twice" 2 "$(started)"

# ---- 6. a late request -------------------------------------------------------
by_hand "$(printf 'restore-request v1\nid: CLE-813\nexpires: %s\n---\n' "$(( $(date +%s) - 5 ))")"
has "6. served after its expiry: EXPIRED" "EXPIRED" "$(log_a | tail -1)"
by_hand "$(printf 'restore-request v1\nid: CLE-813\n---\n')"
has "6. no expiry at all: REJECTED" "REJECTED" "$(log_a | tail -1)"
eq "6. ... nothing was started" 2 "$(started)"
on "$B" sat bash "$SR" --restore --box home --from c-001 --wait 0 CLE-813 >/dev/null 2>&1; rc=$?
eq "6. --wait 0 would carry no expiry: exit 2" 2 "$rc"

# ---- 7. never an ok without a running seat -----------------------------------
rm -rf "${W:?}/CLE-813"
req_b "$T_TMP/r7" --from c-001 CLE-813
eq "7. its worktree is gone: exit 4" 4 "$(cat "$T_TMP/r7.rc")"
has "7. ... the action's own reason" "its worktree $W/CLE-813 is gone" "$(cat "$T_TMP/r7.err")"
: >"$T_TMP/cli-dies"
PID_S=3 req_b "$T_TMP/r7b" --from c-001 CLE-814
eq "7. the CLI dies at once: exit 4" 4 "$(cat "$T_TMP/r7b.rc")"
has "7. ... said so" "no process carries CLE-814" "$(cat "$T_TMP/r7b.err")"
has "7. ... serve.log says FAILED" "FAILED" "$(log_a | tail -1)"

t_done
