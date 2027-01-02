#!/usr/bin/env bash
# specs/058 N1: sends and reports across two simulated machines.
# Section 8 (spec 068 L4): --to orchestrator -> peers behind the seats switch.
#
# Two spool roots stand for the box machine (A) and the satellite (B). The hub
# leg is SPOOL_FLEET_RELAY_CMD: a fake hub that looks the recipient up in a
# shared roster file and writes it into the OTHER machine's root, which is
# what the real hub + the receiving sidecar's SPOOL_FLEET_ROOT copy do
# (proven in Go: internal/hub/fleet_send_test.go). The real box-side relay
# script is then driven against a fake /proc and a stub spool binary.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
AS="$T_SCRIPTS/agent-send.sh"
A="$T_TMP/machine-a" B="$T_TMP/machine-b"
# the role id CLE-001 exists on BOTH machines (the active one and its standby)
for id in CLE-001 CLE-77913; do mkdir -p "$A/$id/inbox"; done
for id in CLE-001 CLE-100004; do mkdir -p "$B/$id/inbox"; done
mkdir -p "$A/dispatch" "$B/dispatch"
printf 'SPOOL_DESK_BOX=box-desk\n' >"$A/box.env"
printf 'SPOOL_DESK_BOX=sat\n' >"$B/box.env"
ROSTER="$T_TMP/roster"
printf 'CLE-001 box-desk %s\nCLE-77913 box-desk %s\nCLE-001 sat %s\nCLE-100004 sat %s\n' "$A" "$A" "$B" "$B" >"$ROSTER"

cat >"$T_TMP/fake-hub" <<EOF
#!/usr/bin/env bash
# fake hub: --from F --to T --kind K --body B [--task X] [--to-box B]
to="" tobox="" args=()
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --to-box) tobox="\$2"; shift 2 ;;
    --to) to="\$2"; args+=("\$1" "\$2"); shift 2 ;;
    *) args+=("\$1"); shift ;;
  esac
done
rows="\$(awk -v id="\$to" -v b="\$tobox" '\$1 == id && (b == "" || \$2 == b) {print \$3}' "$ROSTER")"
[ -n "\$rows" ] || { echo "cannot resolve to_box for \$to: no box announces it" >&2; exit 3; }
[ "\$(printf '%s\n' "\$rows" | wc -l)" = 1 ] || { echo "ambiguous_to_box: \$to is on several boxes" >&2; exit 3; }
root="\$rows"
echo "\$to\$tobox" >>"$T_TMP/hub.log"
# the receiving side writes the inbox only (no sender outbox on that machine)
tmp="\$(mktemp -d)"; mkdir -p "\$tmp/\$to"
SPOOL_ROOT="\$tmp" SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send "\${args[@]}" >/dev/null || exit 1
mv "\$tmp/\$to/inbox/"*.json "\$root/\$to/inbox/" && rm -rf "\$tmp"
echo '{"delivery":"sent","msg_id":"m","task_id":"t","ts":"x"}'
EOF
chmod +x "$T_TMP/fake-hub"
on() { local root="$1"; shift; env SPOOL_ROOT="$root" SPOOL_FLEET_RELAY_CMD="$T_TMP/fake-hub" "$@"; }
n_in() { compgen -G "$1/*.json" | wc -l; }

# ---- 1. both ways ----------------------------------------------------------------
out="$(on "$B" bash "$SS" --from CLE-100004 --to CLE-77913 --kind note --body 'sat -> home' 2>&1)"; rc=$?
eq "1. B -> an agent of A: relayed, exit 0" 0 "$rc"
has "1. delivery is the hub's, not local" '"delivery":"sent"' "$out"
has "1. no local poke: the other machine rings it" "poke: remote" "$out"
eq "1. it is in A's inbox" 1 "$(n_in "$A/CLE-77913/inbox")"
check "1. no orphan inbox on B" test ! -e "$B/CLE-77913"
on "$A" bash "$SS" --from CLE-77913 --to CLE-100004 --kind note --body 'home -> sat' >/dev/null 2>&1
eq "1. A -> an agent of B: in B's inbox" 1 "$(n_in "$B/CLE-100004/inbox")"
check "1. no orphan inbox on A" test ! -e "$A/CLE-100004"
on "$A" bash "$SS" --from CLE-77913 --to CLE-001 --kind note --body 'local' --no-poke >/dev/null 2>&1
eq "1. a local agent still goes local (no hub call)" 2 "$(wc -l <"$T_TMP/hub.log")"

# ---- 2. refusals: nothing written -----------------------------------------------------
on "$A" bash "$SS" --from CLE-77913 --to CLE-555 --kind note --body x >/dev/null 2>&1; rc=$?
eq "2. an id neither machine holds: exit 13" 13 "$rc"
check "2. ... and no orphan inbox" test ! -e "$A/CLE-555"
SPOOL_ROOT="$A" SPOOL_FLEET_RELAY=0 bash "$SS" --from CLE-77913 --to CLE-100004 --kind note --body x >/dev/null 2>&1; rc=$?
eq "2. relay off: refused, exit 13" 13 "$rc"
echo hi >"$T_TMP/f.txt"
on "$A" bash "$SS" --from CLE-77913 --to CLE-100004 --kind note --body x --file-ref "$T_TMP/f.txt" >/dev/null 2>&1; rc=$?
eq "2. attachments do not cross machines: exit 2" 2 "$rc"
SPOOL_ROOT="$A" SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send --from CLE-77913 --to CLE-100004 --kind note --body x >/dev/null 2>&1; rc=$?
eq "2. the bare binary refuses an unknown local id: exit 3" 3 "$rc"
check "2. ... and writes nothing" test ! -e "$A/CLE-100004"

# ---- 3. reports follow the fleet lease (orch role, holder <ID>@<box>) -------------------
printf 'LEASE_ORCH=CLE-001\n' >"$A/dispatch/lease.conf"
printf 'LEASE_ORCH=CLE-001\n' >"$B/dispatch/lease.conf"
on "$B" bash "$SS" --from CLE-100004 --to CLE-001 --kind note --body 'bare id' --no-poke >/dev/null 2>&1
eq "3. no lease mirror: a bare role id is THIS machine's (B's CLE-001; SPL-8894 routes it once a lease names a holder)" 1 "$(n_in "$B/CLE-001/inbox")"
printf 'CLE-001@box-desk 100\n' | tee "$A/dispatch/lease.orch" >"$B/dispatch/lease.orch"
on "$B" bash "$SS" --from CLE-100004 --to orchestrator --kind result --body 'report 1' >/dev/null 2>&1
eq "3. lease on A: B's report reaches A's CLE-001 (after 1.'s local one)" 2 "$(n_in "$A/CLE-001/inbox")"
eq "3. ... not B's standby CLE-001" 1 "$(n_in "$B/CLE-001/inbox")"
has "3. ... relayed with the box named (no ambiguity on the hub)" "CLE-001box-desk" "$(cat "$T_TMP/hub.log")"
# the lease flips to the satellite
printf 'CLE-001@sat 200\n' | tee "$A/dispatch/lease.orch" >"$B/dispatch/lease.orch"
on "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind result --body 'report 2' >/dev/null 2>&1
on "$B" bash "$SS" --from CLE-100004 --to orchestrator --kind result --body 'report 3' --no-poke >/dev/null 2>&1
eq "3. lease on B: A's report crosses, B's own stays local: 3 at B's CLE-001" 3 "$(n_in "$B/CLE-001/inbox")"
eq "3. ... and only A's report went through the hub" 1 "$(grep -c 'CLE-001sat' "$T_TMP/hub.log")"
eq "3. A's old orchestrator got nothing new" 2 "$(n_in "$A/CLE-001/inbox")"
on "$A" bash "$SS" --from CLE-77913 --to CLE-001@sat --kind note --body 'named' --no-poke >/dev/null 2>&1
eq "3. --to <ID>@<other box> relays to that box" 4 "$(n_in "$B/CLE-001/inbox")"
on "$A" bash "$SS" --from CLE-77913 --to CLE-001@box-desk --kind note --body 'own box' --no-poke >/dev/null 2>&1
eq "3. --to <ID>@<own box> is local" 3 "$(n_in "$A/CLE-001/inbox")"
printf 'none@unreachable 300\n' >"$A/dispatch/lease.orch"
on "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind note --body 'hub down' --no-poke >/dev/null 2>&1
eq "3. hub unreachable: falls back to the local LEASE_ORCH" 4 "$(n_in "$A/CLE-001/inbox")"
rm -f "$A/dispatch/lease.orch" "$A/dispatch/lease.conf"
got="$(SPOOL_ROOT="$A" SPOOL_ORCHESTRATOR_ID=CLE-77913 bash -c '. "'"$T_FEAT"'/lib/spool-env.inc.sh"; . "'"$T_FEAT"'/lib/spool-fleet.inc.sh"; spool_env_resolve; spool_fleet_orchestrator')"
eq "3. not in fleet mode: SPOOL_ORCHESTRATOR_ID" CLE-77913 "$got"

# ---- 4. agent-send routes an id of the other machine to the spool leg ------------------
out="$(on "$A" bash "$AS" --from CLE-77913 CLE-100004 'via agent-send' 2>&1)"; rc=$?
eq "4. agent-send relays it, exit 0" 0 "$rc"
has "4. ... and says why" "not on this machine" "$out"
SPOOL_ROOT="$A" SPOOL_FLEET_RELAY=0 bash "$AS" --from CLE-77913 CLE-100004 'x' >/dev/null 2>&1; rc=$?
eq "4. no relay: agent-send still exit 3" 3 "$rc"
printf 'CLE-001@sat 400\n' >"$A/dispatch/lease.orch"
on "$A" bash "$AS" --from CLE-77913 orchestrator 'via agent-send to the lease' >/dev/null 2>&1; rc=$?
eq "4. agent-send orchestrator follows the lease to the other box" "0 5" "$rc $(n_in "$B/CLE-001/inbox")"

# ---- 5. the box-side relay script --------------------------------------------------------
R="$T_SCRIPTS/spool-fleet-relay.sh"
ST="$T_TMP/state" D="$T_TMP/state/dev/desk/t1/box-desk-sat"
mkdir -p "$D/spool/.hub" "$D/spool/CLE-100004" "$T_TMP/proc/4242" "$T_TMP/bin"
echo 4242 >"$D/spool/.hub/hub-run.pid"
printf '/x/spool\0hub-run\0' >"$T_TMP/proc/4242/cmdline"
printf 'SPOOL_ROOT=%s\0SPOOL_KEYS_DIR=/k\0SPOOL_BOX_ID=box-desk-sat\0SPOOL_HUB_URL=http://hub\0SPOOL_TENANT=t1\0SPOOL_NOTIFY_CMD=/x\0' "$D/spool" >"$T_TMP/proc/4242/environ"
cat >"$T_TMP/bin/spool" <<EOF
#!/usr/bin/env bash
env | grep -E '^SPOOL_(ROOT|BOX_ID|TENANT|NOTIFY_CMD)=' | sort >"$T_TMP/stub.env"
printf '%s\n' "\$*" >"$T_TMP/stub.args"
case "\$*" in *CLE-555*) echo "cannot resolve to_box for CLE-555: no box announces it" >&2; exit 1 ;; esac
echo '{"delivery":"sent"}'
EOF
chmod +x "$T_TMP/bin/spool"
printf 'SPOOL_DESK_BOX=box-desk-sat\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$B/box.env"
rl() { SPOOL_ROOT="$B" SPOOL_FLEET_STATE_ROOT="$ST" SPOOL_FLEET_PROC_ROOT="$T_TMP/proc" SPOOL_FLEET_BIN="$T_TMP/bin/spool" bash "$R" "$@"; }
out="$(rl --from CLE-100004 --to CLE-001 --kind result --body hi --task tk --to-box box-desk 2>&1)"; rc=$?
eq "5. relay: exit 0" 0 "$rc"
has "5. relay prints the hub's delivery" '"delivery":"sent"' "$out"
has "5. it signs as this machine's desk box" "SPOOL_BOX_ID=box-desk-sat" "$(cat "$T_TMP/stub.env")"
has "5. it runs in the desk root, not the harness root" "SPOOL_ROOT=$D/spool" "$(cat "$T_TMP/stub.env")"
has "5. its own notify hook is off" "SPOOL_NOTIFY_CMD=off" "$(cat "$T_TMP/stub.env")"
want="$(python3 -c 'import uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:tk"))')"
has "5. a task NAME travels as its one uuid (the hub keys topics on a uuid)" "--task $want" "$(cat "$T_TMP/stub.args")"
rl --from CLE-100004 --to CLE-001 --kind result --body hi --task 07af027a-4174-4709-b7f0-3a382553fb00 --to-box box-desk >/dev/null 2>&1
has "5. a uuid task travels as it is" "--task 07af027a-4174-4709-b7f0-3a382553fb00" "$(cat "$T_TMP/stub.args")"
has "5. the box travels as to_box" "--to-box box-desk" "$(cat "$T_TMP/stub.args")"
# b07-01: an 8-hex topic prefix is a short topic id, not a task name; hashed,
# it landed in a new empty topic (c-002 msg 4592d4c0). The relay refuses it.
rm -f "$T_TMP/stub.args"; out="$(rl --from CLE-100004 --to CLE-001 --kind result --body hi --task 9e1e51f3 --to-box box-desk 2>&1)"; rc=$?
check "b07-01. an 8-hex topic prefix is refused (exit != 0)" test "$rc" -ne 0
check "b07-01. ... and nothing reaches the hub" test ! -e "$T_TMP/stub.args"
# spec 130 L3: an acceptance carries accepts; --to-this-box is the sidecar's own box
ACC=0e1f2a3b-4c5d-4e6f-8a7b-9c0d1e2f3a4b
rl --from CLE-100004 --to CLE-001 --kind result --body ok --accept "$ACC" --to-this-box >/dev/null 2>&1; rc=$?
eq "5. accept to this box: exit 0" 0 "$rc"
has "5. ... the sidecar's own box travels as to_box, with accepts" "--to-box box-desk-sat --accept $ACC" "$(cat "$T_TMP/stub.args")"
rl --from CLE-100004 --to CLE-001 --kind result --body ok --accept "$ACC" --to-box box-desk >/dev/null 2>&1
has "5. accept to another box keeps that box" "--to-box box-desk --accept $ACC" "$(cat "$T_TMP/stub.args")"
rl --from CLE-100004 --to CLE-001 --kind result --body ok --accept NOPE >/dev/null 2>&1; eq "5. a bad --accept: exit 2" 2 "$?"
rl --from CLE-100004 --to CLE-001 --kind result --body ok --to-this-box --to-box box-desk >/dev/null 2>&1; eq "5. --to-this-box with --to-box: exit 2" 2 "$?"
rl --from CLE-100099 --to CLE-001 --kind note --body x >/dev/null 2>&1; eq "5. sender not seated on the desk: exit 3" 3 "$?"
rl --from CLE-100004 --to CLE-555 --kind note --body x >/dev/null 2>&1; eq "5. hub knows no box for it: exit 3" 3 "$?"
printf '/x/spool\0recv\0' >"$T_TMP/proc/4242/cmdline"
rl --from CLE-100004 --to CLE-001 --kind note --body x >/dev/null 2>&1; eq "5. no live sidecar: exit 3" 3 "$?"
rm -f "$B/box.env"
rl --from CLE-100004 --to CLE-001 --kind note --body x >/dev/null 2>&1; eq "5. no fleet desk configured: exit 3" 3 "$?"
printf 'LEASE_ENV=dev\nLEASE_TENANT=t1\nLEASE_DESK_BOX=box-desk-sat\n' >>"$B/dispatch/lease.conf"
printf '/x/spool\0hub-run\0' >"$T_TMP/proc/4242/cmdline"
rl --from CLE-100004 --to CLE-001 --kind note --body x >/dev/null 2>&1; eq "5. lease.conf names the desk too: exit 0" 0 "$?"
# SPL-4880: --tenant picks the workspace desk for this one send, ahead of
# box.env and lease.conf (both name t1 here).
printf 'SPOOL_DESK_BOX=box-desk-sat\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$B/box.env"
out="$(rl --from CLE-100004 --to CLE-001 --kind note --body x --tenant csitea 2>&1)"; rc=$?
eq "5. --tenant csitea with no csitea desk: exit 3" 3 "$rc"
has "5. ... it looked for the csitea desk, not t1's" "in csitea (dev" "$out"
DC="$ST/dev/desk/csitea/box-desk-sat"; mkdir -p "$DC/spool/.hub" "$DC/spool/CLE-100004" "$T_TMP/proc/4243"
echo 4243 >"$DC/spool/.hub/hub-run.pid"; printf '/x/spool\0hub-run\0' >"$T_TMP/proc/4243/cmdline"
printf 'SPOOL_ROOT=%s\0SPOOL_KEYS_DIR=/k\0SPOOL_BOX_ID=box-desk-sat\0SPOOL_HUB_URL=http://hub\0SPOOL_TENANT=csitea\0' "$DC/spool" >"$T_TMP/proc/4243/environ"
rl --from CLE-100004 --to CLE-001 --kind note --body x --tenant csitea >/dev/null 2>&1; rc=$?
eq "5. --tenant csitea with its desk: exit 0" 0 "$rc"
has "5. ... the send runs in the csitea desk" "SPOOL_TENANT=csitea" "$(cat "$T_TMP/stub.env")"
rl --from CLE-100004 --to CLE-001 --kind note --body x >/dev/null 2>&1
has "5. no --tenant: box.env's t1 as before" "SPOOL_TENANT=t1" "$(cat "$T_TMP/stub.env")"
rl --from CLE-100004 --to CLE-001 --kind note --body x --tenant 'Bad/ws' >/dev/null 2>&1; eq "5. a bad --tenant: exit 2" 2 "$?"
rm -f "$B/box.env"

# ---- 6. lane agents: the box is the trust unit, not the seat (HOWTO-satellite-work §4 gaps 1-3)
# CLE-100005 is a lane of machine B: a registry.tsv row, no seat on B's desk.
printf 'CLE-100005\tclaude\t%%9\t/w\t20261002T000000Z\n' >"$B/registry.tsv"
mkdir -p "$B/CLE-100005/inbox"
out="$(rl --from CLE-100005 --to CLE-77913 --kind note --body 'lane -> home' --to-box box-desk 2>&1)"; rc=$?
eq "6. an unseated registered lane relays: exit 0" 0 "$rc"
has "6. ... under a seated id of the desk" "send --from CLE-100004 --to CLE-77913" "$(cat "$T_TMP/stub.args")"
has "6. ... naming the real sender and the signing box" "from_agent: CLE-100005@box-desk-sat lane -> home" "$(tr '\n' ' ' <"$T_TMP/stub.args")"
rl --from CLE-100004 --to CLE-001 --kind note --body 'seated' >/dev/null 2>&1
has "6. a seated sender keeps its own id" "send --from CLE-100004 --to CLE-001" "$(cat "$T_TMP/stub.args")"
has "6. ... and names its box too" "from_agent: CLE-100004@box-desk-sat" "$(cat "$T_TMP/stub.args")"
printf 'SPOOL_FLEET_PROXY=CLE-100006\n' >>"$B/box.env"; mkdir -p "$D/spool/CLE-100006"
rl --from CLE-100005 --to CLE-001 --kind note --body x >/dev/null 2>&1
has "6. box.env SPOOL_FLEET_PROXY picks the proxy" "send --from CLE-100006 " "$(cat "$T_TMP/stub.args")"
rm -f "$T_TMP/stub.args"
rl --from CLE-100099 --to CLE-77913 --kind note --body x >/dev/null 2>&1; eq "6. an id not in the registry: still exit 3" 3 "$?"
check "6. ... and nothing was sent" test ! -e "$T_TMP/stub.args"
SPOOL_ROOT="$B" SPOOL_FLEET_STATE_ROOT="$ST" SPOOL_FLEET_PROC_ROOT="$T_TMP/proc" SPOOL_FLEET_BIN="$T_TMP/bin/spool" \
  SPOOL_FLEET_RELAY_CMD="bash $R" bash "$SS" --from CLE-100099 --to CLE-77913@box-desk --kind note --body x >/dev/null 2>&1
eq "6. ... through spool-send: exit 13" 13 "$?"
SPOOL_ROOT="$B" SPOOL_FLEET_STATE_ROOT="$ST" SPOOL_FLEET_PROC_ROOT="$T_TMP/proc" SPOOL_FLEET_BIN="$T_TMP/bin/spool" \
  SPOOL_FLEET_RELAY_CMD="bash $R" bash "$SS" --from CLE-100005 --to CLE-77913@box-desk --kind note --body x >/dev/null 2>&1
eq "6. a registered lane through spool-send: exit 0" 0 "$?"
# the reply: the receiving box writes from as <ID>@<box> (internal/spool
# WithFromAgent, Go tests); the harness `spool recv` must read that file back.
r="$(SPOOL_ROOT="$B" SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send --from CLE-100004 --to CLE-100005 --kind result --body 'the reply' 2>/dev/null)"
f="$(ls "$B/CLE-100005/inbox/"*.json | sed -n 1p)"
python3 -c 'import json,sys; p=sys.argv[1]; m=json.load(open(p)); m["from"]="CLE-77913@box-desk"; json.dump(m,open(p,"w"),sort_keys=True,separators=(",",":"))' "$f"
got="$(SPOOL_ROOT="$B" "$SPOOL_BIN" recv --as CLE-100005 --ack 2>&1)"
has "6. the reply comes back to the lane's own inbox" '"the reply"' "$got"
has "6. ... its from carries @box" '"from":"CLE-77913@box-desk"' "$(printf '%s' "$got" | tr -d ' \n')"
[ -n "$r" ] || nok "6. the local reply send printed nothing"

# ---- 6b. SPL-3865: the proxy is an id THIS box announces ---------------------------------
# The orch lease moved to the other box: LEASE_ORCH (CLE-001) is still seated
# on this desk, but the hub ties it to box-desk and refused every relay under
# it with from_not_announced. The sidecar's roster cache (.hub/roster.json,
# box -> ids) says what this box announces.
cp "$B/box.env" "$T_TMP/box.env.6"
printf 'SPOOL_DESK_BOX=box-desk-sat\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$B/box.env"
mkdir -p "$D/spool/CLE-001"
printf '{"box-desk":["CLE-001","CLE-77913"],"box-desk-sat":["CLE-100006"]}' >"$D/spool/.hub/roster.json"
rl --from CLE-100005 --to CLE-77913 --kind note --body x --to-box box-desk >/dev/null 2>&1; rc=$?
eq "6b. LEASE_ORCH seated here but announced by another box: exit 0" 0 "$rc"
has "6b. ... the proxy is the id this box announces, not LEASE_ORCH" "send --from CLE-100006 " "$(cat "$T_TMP/stub.args")"
printf 'CLE-001\tclaude\t%%8\t/w\t20261002T000000Z\n' >>"$B/registry.tsv"
rl --from CLE-001 --to CLE-77913 --kind note --body 'old holder' --to-box box-desk >/dev/null 2>&1
has "6b. a seated sender this box no longer announces goes under the proxy" "send --from CLE-100006 " "$(cat "$T_TMP/stub.args")"
has "6b. ... naming itself as the real sender" "from_agent: CLE-001@box-desk-sat old holder" "$(tr '\n' ' ' <"$T_TMP/stub.args")"
printf 'SPOOL_FLEET_PROXY=CLE-001\n' >>"$B/box.env"
rl --from CLE-100005 --to CLE-77913 --kind note --body x --to-box box-desk >/dev/null 2>&1
has "6b. a SPOOL_FLEET_PROXY this box does not announce is passed over" "send --from CLE-100006 " "$(cat "$T_TMP/stub.args")"
printf '{"box-desk-sat":["CLE-100099"]}' >"$D/spool/.hub/roster.json"
rm -f "$T_TMP/stub.args"
rl --from CLE-100005 --to CLE-77913 --kind note --body x --to-box box-desk >/dev/null 2>&1; rc=$?
eq "6b. no seated id is announced by this box: exit 3" 3 "$rc"
check "6b. ... and nothing was sent" test ! -e "$T_TMP/stub.args"
# No roster cache yet (a fresh sidecar): the lease mirror decides for a role id.
rm -f "$D/spool/.hub/roster.json"
printf 'SPOOL_DESK_BOX=box-desk-sat\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$B/box.env"
printf 'CLE-001@box-desk 500\n' >"$B/dispatch/lease.orch"
rl --from CLE-100005 --to CLE-77913 --kind note --body x --to-box box-desk >/dev/null 2>&1
has "6b. no roster cache, the orch lease on the other box: LEASE_ORCH is passed over" "send --from CLE-100004 " "$(cat "$T_TMP/stub.args")"
printf 'CLE-001@box-desk-sat 500\n' >"$B/dispatch/lease.orch"
rl --from CLE-100005 --to CLE-77913 --kind note --body x --to-box box-desk >/dev/null 2>&1
has "6b. control: the orch lease on this box: LEASE_ORCH is the proxy" "send --from CLE-001 " "$(cat "$T_TMP/stub.args")"
rm -rf "$D/spool/CLE-001" "$B/dispatch/lease.orch"; mv "$T_TMP/box.env.6" "$B/box.env"
sed -i '/^CLE-001\t/d' "$B/registry.tsv"

# ---- 7. specs/061 3.6: a retired id inside its quarantine bounces, never relays ---------
rows() { printf 'c-009\tclaude\t%%5\t/x\t20261002T080000Z\t%s\n' "$(date -u -d "$1" +%Y%m%dT%H%M%SZ)" >"$B/registry.retired.tsv"; }
rows '-1 hour'
n0="$(wc -l <"$T_TMP/hub.log")"
out="$(on "$B" bash "$SS" --from CLE-100004 --to c-009 --kind task --body 'to the old holder' 2>&1)"; rc=$?
eq "7. a retired id inside the quarantine: exit 14 (the binary's 4)" 14 "$rc"
has "7. ... and says so" "c-009 was retired on this machine" "$out"
eq "7. ... not relayed to the hub" "$n0" "$(wc -l <"$T_TMP/hub.log")"
check "7. ... no mailbox minted for c-009" test ! -e "$B/c-009"
rej="$(SPOOL_ROOT="$B" "$SPOOL_BIN" recv --as CLE-100004 2>/dev/null | tr -d ' \n')"
has "7. the sender holds a reject from c-009" '"from":"c-009","kind":"reject"' "$(printf '%s' "$rej" | python3 -c 'import json,sys; m=[x for x in json.load(sys.stdin) if x["kind"]=="reject"]; print(json.dumps({"from":m[0]["from"],"kind":m[0]["kind"]},separators=(",",":")) if m else "")')"
rows '-25 hours'
on "$B" bash "$SS" --from CLE-100004 --to c-009 --kind task --body x >/dev/null 2>&1; rc=$?
eq "7. past the quarantine it is relayed as before (the fake hub knows no c-009: 13)" 13 "$rc"

# ---- 8. spec 068 L4: --to orchestrator -> peers, behind the seats switch --------------
# The peers hub stub: the contract of 068 4.1 under a flock. A send to `peers`
# is one row (needs_peer); `claim --poll` locks free rows for one seat (SKIP
# LOCKED); `--check` is the fence; `--done` is refused for a seat that is not
# responsible. PEERS_DOWN=<file> present = the hub leg fails (hub down).
PH="$T_TMP/peers-db"; mkdir -p "$PH"
cat >"$T_TMP/peers-hub.py" <<'PY'
import fcntl, json, os, sys, uuid
st = os.environ["PEERS_HUB"]; a = sys.argv[1:]
if os.path.exists(os.path.join(st, "down")): print("dial: connection refused", file=sys.stderr); sys.exit(1)
lk = open(os.path.join(st, "lock"), "w"); fcntl.flock(lk, fcntl.LOCK_EX)
p = os.path.join(st, "db.json"); db = json.load(open(p)) if os.path.exists(p) else []
def save(): json.dump(db, open(p, "w"))
if a[0] != "claim":
    o = dict(zip(a[0::2], a[1::2]))
    if o.get("--to") != "peers": print("stub: only to peers", file=sys.stderr); sys.exit(3)
    m = {"msg_id": str(uuid.uuid4()), "task_id": o.get("--task", str(uuid.uuid4())), "ts": "2026-10-03T12:00:00Z", "from": o["--from"],
         "to": "peers", "kind": o["--kind"], "body": o["--body"], "files": [], "needs_peer": True, "responsible": None, "responsible_gen": 0, "handled": ""}
    db.append(m); save(); print(json.dumps({"delivery": "sent", "msg_id": m["msg_id"], "task_id": m["task_id"], "ts": m["ts"]}, separators=(",", ":"))); sys.exit(0)
op = a[1].lstrip("-"); o = dict(zip(a[2::2], a[3::2]))
if op == "done": o = dict(zip(a[3::2], a[4::2])); o["--msg"] = a[2]
seat = o.get("--seat", ""); m = next((r for r in db if r["msg_id"] == o.get("--msg")), None)
if op == "poll":
    out = []
    for r in db:
        if len(out) >= int(o["--max"]): break
        if r["needs_peer"] and not r["handled"] and r["responsible"] is None:
            r["responsible"] = seat; r["responsible_gen"] += 1; out.append({k: r[k] for k in ("msg_id", "responsible_gen", "task_id", "ts", "from", "to", "kind", "body", "files")})
    save(); print(json.dumps(out)); sys.exit(0)
if op == "check": sys.exit(0 if m and m["responsible"] == seat and m["responsible_gen"] == int(o["--gen"]) else 1)
if op == "done":
    if not m or m["responsible"] != seat:
        print("hub refused: not_responsible (409): %s holds it" % (m and m["responsible"]), file=sys.stderr); sys.exit(1)
    if "--gen" in o and int(o["--gen"]) != m["responsible_gen"]: print("hub refused: gen moved", file=sys.stderr); sys.exit(1)
    m["handled"] = o.get("--how", "answered"); save(); print(json.dumps({"seat": seat, "msgs": 1})); sys.exit(0)
sys.exit(2)
PY
printf '#!/usr/bin/env bash\nexec python3 "%s/peers-hub.py" "$@"\n' "$T_TMP" >"$T_TMP/peers-hub"; chmod +x "$T_TMP/peers-hub"
pdb() { jq -r "$1" "$PH/db.json" 2>/dev/null; }
onp() { local root="$1"; shift; env SPOOL_ROOT="$root" PEERS_HUB="$PH" SPOOL_FLEET_RELAY_CMD="$T_TMP/peers-hub" "$@"; }
SEATS="c-001 c-002 g-003 g-004"

# CONTROL: no seat file = today's routing, the lease holder (order A)
nA="$(n_in "$A/CLE-001/inbox")"; nB="$(n_in "$B/CLE-001/inbox")"
out="$(on "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind result --body 'report, no seats' --no-poke 2>&1)"; rc=$?
eq "8. CONTROL no peer/seats: the report goes to the lease holder (CLE-001@sat), exit 0" "0 $((nB + 1))" "$rc $(n_in "$B/CLE-001/inbox")"
has "8. ... and says so" "to: orchestrator = CLE-001@sat" "$out"
check "8. ... the peers hub got nothing" test ! -e "$PH/db.json"
out="$(onp "$A" bash "$SS" --from CLE-77913 --to peers --kind result --body x 2>&1)"; rc=$?
eq "8. --to peers without a seat: refused, exit 2" 2 "$rc"
has "8. ... naming the switch" "peer/seats" "$out"
mkdir -p "$A/peer"; printf '# comment only\n' >"$A/peer/seats"
on "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind result --body x --no-poke >/dev/null 2>&1
eq "8. a seats file with no seat line keeps the switch off" "$((nB + 2))" "$(n_in "$B/CLE-001/inbox")"

# the switch on: 4 seats, ONE report, exactly ONE responsible
printf 'c-001 claude\nc-002 claude\ng-003 grok\ng-004 grok\n' >"$A/peer/seats"
out="$(onp "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind result --task 0c0ffee0-0000-4000-8000-000000000068 --body 'one report' 2>&1)"; rc=$?
eq "8. seats on: --to orchestrator, exit 0" 0 "$rc"
has "8. ... resolves to the peers" "to: orchestrator = peers" "$out"
has "8. ... the hub's delivery" '"delivery":"sent"' "$out"
has "8. ... no pane is rung by the sender" "poke: peers" "$out"
eq "8. ONE message on the hub, to peers, needs_peer" "1 peers true" "$(pdb 'length') $(pdb '.[0].to') $(pdb '.[0].needs_peer')"
eq "8. ... on the sender's topic" 0c0ffee0-0000-4000-8000-000000000068 "$(pdb '.[0].task_id')"
eq "8. ... no copy to the lease holder" "$((nB + 2)) $nA" "$(n_in "$B/CLE-001/inbox") $(n_in "$A/CLE-001/inbox")"
for s in $SEATS; do ( PEERS_HUB="$PH" "$T_TMP/peers-hub" claim --poll --seat "$s@box-desk" --max 3 --ttl 120 >"$T_TMP/poll.$s" ) & done; wait
got="$(for s in $SEATS; do jq -r --arg s "$s" '.[] | $s' "$T_TMP/poll.$s"; done)"
eq "8. 4 seats poll at once: exactly 1 responsible (n=4 pollers, 1 report)" 1 "$(grep -c . <<<"$got")"
eq "8. ... the hub row names that seat" "${got}@box-desk" "$(pdb '.[0].responsible')"
out="$(SPOOL_TO_PEERS=0 onp "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind note --body 'forced off' --no-poke 2>&1)"
has "8. SPOOL_TO_PEERS=0 forces the old routing with seats present" "to: orchestrator = CLE-001@sat" "$out"
echo hi >"$T_TMP/f8.txt"
onp "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind note --body x --file-ref "$T_TMP/f8.txt" >/dev/null 2>&1
eq "8. an attachment to the peers: exit 2, nothing on the hub" "2 1" "$? $(pdb length)"

# hub down: ONE file in the local peers inbox; this machine's seats take it by
# L3's local lock (the real spl_peer_hub_down), exactly one of them
touch "$PH/down"
out="$(onp "$A" bash "$SS" --from CLE-77913 --to orchestrator --kind blocker --body 'report, hub down' 2>&1)"; rc=$?
eq "8. hub down: still delivered, exit 0" 0 "$rc"
has "8. ... to the local peers inbox" '"delivery":"peers-local"' "$out"
eq "8. ... one file there, nothing on the hub" "1 1" "$(n_in "$A/peers/inbox") $(pdb length)"
eq "8. ... the sender keeps its outbox copy" 1 "$(grep -l 'report, hub down' "$A/CLE-77913/outbox/"*.json 2>/dev/null | wc -l)"
mid="$(jq -r .msg_id "$A"/peers/inbox/*.json)"
for s in $SEATS; do
  ( do_log() { :; }; export SPOOL_ROOT="$A" PEER_BOX=box-desk PEER_POKE_CMD=true LEASE_DIR="$T_TMP/lease"
    . "$T_REPO/csi-spl-orc/src/bash/run/spl-peer-poll.func.sh"
    spl_peer_init ro && mkdir -p "$PEER_DIR/$s/seen" && spl_peer_hub_down "$s" ) >/dev/null 2>&1 &
done; wait
eq "8. 4 seats, hub down: exactly 1 local lock on the report" 1 "$(grep -c . "$A/claims/$mid" 2>/dev/null)"
eq "8. ... delivered into exactly 1 seat's inbox" 1 "$(grep -l "\"$mid\"" "$A"/[cg]-00[1-4]/inbox/*.json 2>/dev/null | wc -l)"

# r96-01: the peers switch has ONE copy, spool_fleet_peers_on in spool-fleet.inc.sh
pon() { env -u SPOOL_TO_PEERS SPOOL_ROOT="$1" "${@:2}" bash -c '. "$0"; spool_fleet_peers_on' "$T_SCRIPTS/../lib/spool-fleet.inc.sh"; echo $?; }
eq "8. spool_fleet_peers_on: SPOOL_TO_PEERS=1 -> on (0)" 0 "$(pon "$B" SPOOL_TO_PEERS=1)"
eq "8. spool_fleet_peers_on: SPOOL_TO_PEERS=0 -> off (1), seats present" 1 "$(pon "$A" SPOOL_TO_PEERS=0)"
eq "8. spool_fleet_peers_on: unset, a seat line in peer/seats -> on (0)" 0 "$(pon "$A")"
eq "8. spool_fleet_peers_on: unset, no peer/seats -> off (1)" 1 "$(pon "$B")"
own="$(grep -hvE '^[[:space:]]*#' "$T_SCRIPTS/asks.sh" "$SS" | grep -E 'asks_peers_on|send_to_peers_on|awk.*\[acgmq\]')"
eq "8. one copy: asks.sh and spool-send.sh keep no own peers switch" "" "$own"
check "8. one copy: asks.sh calls spool_fleet_peers_on" grep -qE '^[^#]*spool_fleet_peers_on' "$T_SCRIPTS/asks.sh"
check "8. one copy: spool-send.sh calls spool_fleet_peers_on" grep -qE '^[^#]*spool_fleet_peers_on' "$SS"
# r97-01: the seat-line parser has ONE copy, spool_fleet_has_seats [root]
hs() { env -u SPOOL_TO_PEERS SPOOL_ROOT="$1" bash -c '. "$0"; spool_fleet_has_seats "$1"' "$T_SCRIPTS/../lib/spool-fleet.inc.sh" "$2"; echo $?; }
eq "8. spool_fleet_has_seats: a seat line in <root>/peer/seats -> 0" 0 "$(hs "$A" "$A")"
eq "8. spool_fleet_has_seats: no <root>/peer/seats -> 1" 1 "$(hs "$B" "$B")"
eq "8. spool_fleet_has_seats: the root arg beats SPOOL_ROOT (on)" 0 "$(hs "$B" "$A")"
eq "8. spool_fleet_has_seats: the root arg beats SPOOL_ROOT (off)" 1 "$(hs "$A" "$B")"
eq "8. one copy: spool-fleet.inc.sh parses peer/seats once" 1 "$(grep -cE 'awk.*\[acgmq\]' "$T_SCRIPTS/../lib/spool-fleet.inc.sh")"
check "8. one copy: spool_fleet_peers_on calls spool_fleet_has_seats" bash -c "sed -n '/^spool_fleet_peers_on()/,/^}/p' \"\$0\" | grep -qE '^[^#]*spool_fleet_has_seats'" "$T_SCRIPTS/../lib/spool-fleet.inc.sh"

# ---- 9. SPL-7304 (a): the relay names the OS user that may not read the desk folder ------
# The desk folder is 0700 under its own user; here the folder itself is shut.
rs() { SPOOL_ROOT="$B" SPOOL_BOX_ENV="$T_TMP/nine.env" SPOOL_FLEET_STATE_ROOT="$ST" SPOOL_FLEET_PROC_ROOT="$T_TMP/proc" SPOOL_FLEET_BIN="$T_TMP/bin/spool" "$@" 2>&1; }
printf 'SPOOL_DESK_BOX=box-desk-sat\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$T_TMP/nine.env"
me="$(id -un)"
if [ "$(id -u)" -eq 0 ]; then echo "skip - 9. root reads every folder"; else
  for shut in "$D" "$D/spool/.hub/hub-run.pid"; do
    m="$(stat -c %a "$shut")"; chmod 000 "$shut"; rm -f "$T_TMP/stub.args"
    out="$(rs bash "$R" --from CLE-100004 --to CLE-001 --kind note --body x)"; rc=$?
    chmod "$m" "$shut"
    eq "9. ${shut##*/} may not be read: exit 3" 3 "$rc"
    has "9. ... names the user it runs as, the path and its owner" "runs as $me, which may not read $shut (owner $me)" "$out"
    hasnt "9. ... and not do_spl_desk_up" "do_spl_desk_up" "$out"
    check "9. ... nothing was sent" test ! -e "$T_TMP/stub.args"
  done
fi
out="$(rs bash "$R" --from CLE-100004 --to CLE-001 --kind note --body x --tenant nodesk)"; rc=$?
eq "9. no desk folder under this user: exit 3" 3 "$rc"
has "9. ... names the user it looked as" "Looked up as OS user $me" "$out"
rs bash "$R" --from CLE-100004 --to CLE-001 --kind note --body x >/dev/null; eq "9. CONTROL the folder reads: exit 0" 0 "$?"

# ---- 10. SPL-7304 (b): a message stays in its sender's workspace, --tenant names another -
# box.env names t1 (the fleet's); the csitea desk of section 5 seats CLE-100004.
DK="$DC/spool"; mkdir -p "$DK/c-001" "$D/spool/c-001"  # c-001 sits on both desks
cat >"$T_TMP/relay-log" <<EOF2
#!/usr/bin/env bash
printf '%s|' "\$@" >"$T_TMP/relay.args"
exec bash "$R" "\$@"
EOF2
sw() {  # ROOT spool-send args...: prints "<rc> <workspace it reached>", output in $T_TMP/sw.out
  local root="$1" rc; shift; rm -f "$T_TMP/stub.env" "$T_TMP/stub.args" "$T_TMP/relay.args"
  rs env SPOOL_ROOT="$root" SPOOL_FLEET_RELAY_CMD="bash $T_TMP/relay-log" bash "$SS" --kind note --body x --no-poke "$@" >"$T_TMP/sw.out"; rc=$?
  echo "$rc $(sed -n 's/^SPOOL_TENANT=//p' "$T_TMP/stub.env" 2>/dev/null)"
}
nL="$(n_in "$B/CLE-001/inbox")"
eq "10. a fleet seat, no --tenant: the fleet's workspace" "0 t1" "$(sw "$B" --from CLE-100004 --to c-099 --task tk)"
eq "10. ... the relay's arguments are today's, byte for byte" "--from|CLE-100004|--to|c-099|--kind|note|--body|x|--task|tk|" "$(cat "$T_TMP/relay.args")"
eq "10. ... --tenant with its own workspace: the same arguments" "0 t1 --from|CLE-100004|--to|c-099|--kind|note|--body|x|" "$(sw "$B" --from CLE-100004 --to c-099 --tenant t1) $(cat "$T_TMP/relay.args")"
eq "10. an unseated lane without --tenant still goes under the proxy" "0 t1" "$(sw "$B" --from CLE-100005 --to c-099)"
eq "10. a seat on the csitea desk root reaches csitea, not the fleet" "0 csitea" "$(sw "$DK" --from c-001 --to c-099)"
eq "10. a desk root of a workspace with no desk here: refused, not the fleet" "13 " "$(sw "$ST/dev/desk/nodesk/box-desk-sat/spool" --from c-001 --to c-099)"
has "10. ... by name" "in nodesk (dev" "$(cat "$T_TMP/sw.out")"
eq "10. --tenant csitea from a fleet seat seated there" "0 csitea" "$(sw "$B" --from CLE-100004 --to c-099 --tenant csitea)"
eq "10. ... to an id that is also local: through the hub, no local inbox" "0 csitea $nL" "$(sw "$B" --from CLE-100004 --to CLE-001 --tenant csitea) $(n_in "$B/CLE-001/inbox")"
eq "10. <id>@<this box> --tenant csitea keeps the box" "0 csitea" "$(sw "$B" --from CLE-100004 --to c-001@box-desk-sat --tenant csitea)"
has "10. ... as to_box" "--to c-001 --kind note" "$(cat "$T_TMP/stub.args")"
has "10. ... box-desk-sat" "--to-box box-desk-sat" "$(tr '\n' ' ' <"$T_TMP/stub.args")"
eq "10. --tenant csitea from a lane with no seat there: refused" "13 " "$(sw "$B" --from CLE-100005 --to c-099 --tenant csitea)"
has "10. ... and says so" "CLE-100005 has no seat on box-desk-sat in csitea" "$(cat "$T_TMP/sw.out")"
eq "10. --tenant with a wrong name: refused" "13 " "$(sw "$B" --from CLE-100004 --to c-099 --tenant csitae)"
has "10. ... by name" "in csitae (dev" "$(cat "$T_TMP/sw.out")"
eq "10. a malformed --tenant: exit 2" "2 " "$(sw "$B" --from CLE-100004 --to c-099 --tenant 'Bad/ws')"
eq "10. --to orchestrator with another workspace: exit 2" "2 " "$(sw "$B" --from CLE-100004 --to orchestrator --tenant csitea)"
: >"$T_TMP/nine.env"; mv "$B/dispatch/lease.conf" "$T_TMP/lc"
eq "10. no workspace known: refused as today" "13 " "$(sw "$B" --from CLE-100004 --to c-099)"
mv "$T_TMP/lc" "$B/dispatch/lease.conf"

t_done
