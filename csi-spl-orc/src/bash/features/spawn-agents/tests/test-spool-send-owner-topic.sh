#!/usr/bin/env bash
# spool-send.sh refuses an OWNER topic uuid as --task to an agent (exit 3,
# nothing written, the replacement --task dispatch-<8 hex> named); a
# dispatch-<8> name and an agent topic uuid send; no hub answer WARNs and
# sends (fail open); a human --to takes the owner topic. A red control: the
# same script without the guard sends the owner-topic message. Then
# spool-topic-kind.sh against a fake desk sidecar: owner, agent, timeout;
# and (SPL-3538) an owner topic of another workspace the box has a desk in,
# refused end to end, with its control: the fleet desk alone reads agent.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
for id in CLE-81 CLE-82 CLE-83 CLE-84 HUM-10; do
  printf '%s\tclaude\t%%0\t/x\t20260101T000000Z\n' "$id" >> "$SPOOL_ROOT/registry.tsv"
done
n_json() { find "$1" -maxdepth 1 -name '*.json' 2>/dev/null | wc -l; }

O=ff3953c1-fe5d-42af-8b3e-1b1c3a459a1c   # an owner topic
A=11111111-2222-4333-8444-555555555555   # an agent topic
U=22222222-3333-4444-8555-666666666666   # the hub cannot tell
stub="$T_TMP/topic-kind"
cat >"$stub" <<STUB
#!/usr/bin/env bash
case "\$1" in $O) echo owner ;; $A) echo agent ;; *) exit 3 ;; esac
STUB
chmod +x "$stub"
export SPOOL_OWNER_TOPIC_CMD="$stub"

# ---- an owner topic uuid to an agent: refused, nothing written --------------
err="$(bash "$SS" --from CLE-80 --to CLE-81 --kind note --task "$O" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "an owner topic to an agent: refused, exit 3" 3 "$rc"
has "…names the replacement" "--task dispatch-${O:0:8}" "$err"
has "…says nothing was sent" "Nothing was sent" "$err"
eq "…the inbox is empty" 0 "$(n_json "$SPOOL_ROOT/CLE-81/inbox")"
eq "…the outbox is empty" 0 "$(n_json "$SPOOL_ROOT/CLE-80/outbox")"
bash "$SS" --from CLE-80 --to CLE-81 --kind task --task "$O" --body x --no-poke >/dev/null 2>&1
eq "…a task on it too: exit 3" 3 "$?"

# ---- the replacement, an agent topic, and a human seat send -----------------
bash "$SS" --from CLE-80 --to CLE-81 --kind note --task "dispatch-${O:0:8}" --body x --no-poke >/dev/null 2>&1
eq "--task dispatch-<8 hex>: sent, exit 0" 0 "$?"
bash "$SS" --from CLE-80 --to CLE-81 --kind note --task "$A" --body x --no-poke >/dev/null 2>&1
eq "an agent topic uuid: sent, exit 0" 0 "$?"
eq "…both are in the inbox" 2 "$(n_json "$SPOOL_ROOT/CLE-81/inbox")"
err="$(bash "$SS" --from CLE-80 --to CLE-81 --kind note --task "$U" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "no hub answer: fails open, exit 0" 0 "$rc"
has "…with a WARN" "cannot tell whether ${U} is an owner topic" "$err"
bash "$SS" --from CLE-80 --to HUM-10 --kind note --task "$O" --body x --no-poke >/dev/null 2>&1
eq "an owner topic to a human seat: sent, exit 0" 0 "$?"

# ---- red control: the same script without the guard sends it ---------------
mkdir -p "$T_TMP/old/scripts"; ln -s "$T_FEAT/lib" "$T_TMP/old/lib"
sed '/---- an owner topic is the owner/,/^  fi$/d' "$SS" >"$T_TMP/old/scripts/spool-send.sh"
hasnt "the control has no guard" "is an owner topic" "$(cat "$T_TMP/old/scripts/spool-send.sh")"
bash "$T_TMP/old/scripts/spool-send.sh" --from CLE-80 --to CLE-82 --kind note --task "$O" --body x --no-poke >/dev/null 2>&1
eq "RED control: no guard sends the owner topic, exit 0" 0 "$?"
eq "…into the inbox" 1 "$(n_json "$SPOOL_ROOT/CLE-82/inbox")"
unset SPOOL_OWNER_TOPIC_CMD

# ---- under SPOOL_TEST with no stub: no lookup, no WARN ----------------------
err="$(bash "$SS" --from CLE-80 --to CLE-83 --kind note --task "$O" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "no stub under SPOOL_TEST: sent, exit 0" 0 "$rc"
hasnt "…without a WARN" "cannot tell" "$err"

# ---- spool-topic-kind.sh against a fake desk sidecar ------------------------
K="$T_SCRIPTS/spool-topic-kind.sh"
st="$T_TMP/state"; d="$st/prd/desk/t9/box-x/spool"; mkdir -p "$d/.hub"
fake="$T_TMP/fake-spool"
cat >"$fake" <<FAKE
#!/usr/bin/env bash
case "\$3" in
  $O) echo '{"from":"c-001","to":"c-002","body":"a"}'; echo '{"from":"HUM-10","to":"ALL-0","body":"b"}' ;;
  $A) echo '{"from":"c-001","to":"c-002","body":"a"}' ;;
  *) sleep 5 ;;
esac
FAKE
chmod +x "$fake"
env SPOOL_ROOT=/x SPOOL_KEYS_DIR=/x SPOOL_PINS_DIR=/x SPOOL_BOX_ID=box-x SPOOL_HUB_URL=http://127.0.0.1:9 SPOOL_TENANT=t9 \
  bash -c 'exec -a "spool hub-run" sleep 60' & sc=$!
sleep 0.2; echo "$sc" >"$d/.hub/hub-run.pid"
kenv=(SPOOL_FLEET_ENV=prd SPOOL_FLEET_TENANT=t9 SPOOL_DESK_BOX=box-x SPOOL_FLEET_STATE_ROOT="$st" SPOOL_FLEET_BIN="$fake")
eq "kind: a HUM/ALL-0 post -> owner" owner "$(env "${kenv[@]}" bash "$K" "$O")"
eq "kind: agent rows only -> agent" agent "$(env "${kenv[@]}" bash "$K" "$A")"
s=$SECONDS; env "${kenv[@]}" SPOOL_TOPIC_KIND_TIMEOUT=1 bash "$K" "$U" >/dev/null; rc=$?
eq "kind: no hub answer -> exit 3" 3 "$rc"
check "…within the timeout" test $((SECONDS - s)) -le 3
kill "$sc" 2>/dev/null
env "${kenv[@]}" bash "$K" "$O" >/dev/null
eq "kind: no live sidecar -> exit 3" 3 "$?"
bash "$K" dispatch-ff3953c1 >/dev/null
eq "kind: not a uuid -> exit 2" 2 "$?"

# ---- SPL-3538: an owner topic of ANOTHER workspace this box has a desk in ---
# The fleet desk (t9) holds only agent relays on W; its owner posts are in
# workspace w2, which the fleet desk cannot read. Two live sidecars, one each.
W=44444444-5555-4666-8777-888888888888   # owner in w2, agent rows in t9
S=55555555-6666-4777-8888-999999999999   # w2 is slow, t9 answers agent
L=66666666-7777-4888-8999-aaaaaaaaaaaa   # w2 answers owner, but only after 2 s
E=77777777-8888-4999-8aaa-bbbbbbbbbbbb   # 0 rows rc 0 on every desk (blind probe)
P=88888888-9999-4aaa-8bbb-cccccccccccc   # agent rows in t9, 0 rows in w2
H=99999999-aaaa-4bbb-8ccc-dddddddddddd   # e3b16fea-like owner topic in t9, 0 rows in w2
D=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee   # agent -> HUM-10 DM only in t9, 0 rows in w2
cat >"$fake" <<FAKE
#!/usr/bin/env bash
case "\$SPOOL_TENANT:\$3" in
  t9:$O) echo '{"from":"HUM-10","to":"ALL-0","body":"b"}' ;;
  t9:$W) echo '{"from":"c-001","to":"c-002","body":"a"}' ;;
  w2:$W) echo '{"from":"HUM-9","to":"c-001","body":"b"}' ;;
  w2:$S) sleep 5 ;;
  w2:$L) sleep 2; echo '{"from":"HUM-9","to":"c-001","body":"b"}' ;;
  *:$E)  exit 0 ;;
  t9:$P) echo '{"from":"c-001","to":"c-002","body":"a"}' ;;
  w2:$P) exit 0 ;;
  t9:$H) echo '{"from":"HUM-10","to":"ALL-0","kind":"note","body":"owner"}'; echo '{"from":"c-002","to":"HUM-10","kind":"note","body":"reply"}' ;;
  w2:$H) exit 0 ;;
  t9:$D) echo '{"from":"c-002","to":"HUM-10","kind":"note","body":"dm"}' ;;
  w2:$D) exit 0 ;;
  *) echo '{"from":"c-001","to":"c-002","body":"a"}' ;;
esac
FAKE
side() {  # TENANT: a live fake sidecar seated in TENANT, its pid in $sc
  mkdir -p "$st/prd/desk/$1/box-x/spool/.hub"
  env SPOOL_ROOT=/x SPOOL_KEYS_DIR=/x SPOOL_PINS_DIR=/x SPOOL_BOX_ID=box-x SPOOL_HUB_URL=http://127.0.0.1:9 SPOOL_TENANT="$1" \
    bash -c 'exec -a "spool hub-run" sleep 60' & sc=$!
  sleep 0.2; echo "$sc" >"$st/prd/desk/$1/box-x/spool/.hub/hub-run.pid"
}
side t9; sc9=$sc
eq "CONTROL: the fleet desk alone reads the w2 owner topic as agent" agent "$(env "${kenv[@]}" bash "$K" "$W")"
side w2; scw=$sc
mkdir -p "$st/prd/desk/w3/box-x"   # a workspace with no live sidecar: skipped
eq "kind: a HUM post in another workspace's desk -> owner" owner "$(env "${kenv[@]}" bash "$K" "$W")"
eq "kind: agent rows in every desk -> agent" agent "$(env "${kenv[@]}" bash "$K" "$A")"
# --workspaces (SPL-9384): the workspace that holds the owner posts, not the
# one whose desk only saw agent relays on the same uuid
eq "workspaces: a w2 owner topic with agent relays in t9 -> w2 only" w2 "$(env "${kenv[@]}" bash "$K" --workspaces "$W")"
eq "workspaces: an owner topic of the fleet desk -> t9" t9 "$(env "${kenv[@]}" bash "$K" --workspaces "$H")"
out="$(env "${kenv[@]}" bash "$K" --workspaces "$A")"; rc=$?
eq "workspaces: agent rows only name none: exit 3, no output" "3 " "$rc $out"
out="$(env "${kenv[@]}" bash "$K" --workspaces "$E")"; rc=$?
eq "workspaces: 0 rows on every desk: exit 3, no output" "3 " "$rc $out"
# the lib call every placer makes, with no stub (a stub hid an empty desk user)
LIM="$T_SCRIPTS/../../../../../lib/bash/funcs/spl-box-limits.func.sh"
eq "workspaces: spl_topic_workspaces reads it through the real script" w2 \
  "$(env -u SPL_TOPIC_WS_CMD "${kenv[@]}" bash -c '. "$1"; spl_topic_workspaces "$2"' _ "$LIM" "$W")"
env "${kenv[@]}" bash -c '. "$1"; spl_topic_workspaces "$2"' _ "$LIM" "${W:0:8}" >/dev/null; rc=$?
eq "workspaces: 8 hex is no full id: exit 3" 3 "$rc"
s=$SECONDS; env "${kenv[@]}" SPOOL_TOPIC_KIND_TIMEOUT=1 bash "$K" "$S" >/dev/null; rc=$?
eq "kind: another desk gives no hub answer -> exit 3" 3 "$rc"
check "…the desks are asked in parallel, within the timeout" test $((SECONDS - s)) -le 3
export SPOOL_OWNER_TOPIC_CMD="bash $K"
err="$(env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$W" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "send: the other workspace's owner topic to an agent: refused, exit 3" 3 "$rc"
has "…names the replacement" "--task dispatch-${W:0:8}" "$err"
eq "…nothing in the inbox" 0 "$(n_json "$SPOOL_ROOT/CLE-84/inbox")"
env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$A" --body x --no-poke >/dev/null 2>&1
eq "send: an agent topic still goes, exit 0" 0 "$?"
env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$O" --body x --no-poke >/dev/null 2>&1
eq "send: the fleet workspace's owner topic still refused, exit 3" 3 "$?"
err="$(env "${kenv[@]}" SPOOL_TOPIC_KIND_TIMEOUT=1 bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$S" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "send: no hub answer from a desk keeps WARN-and-send, exit 0" 0 "$rc"
has "…with the WARN" "cannot tell whether ${S} is an owner topic" "$err"
# ---- a slow hub that answers is still an owner topic (the default timeout) --
# 2026-10-26, a fleet box: answering desks took up to 9.3 s; the old 1 s default failed
# open in 7 of 12 runs. The default (12 s) waits for the 2 s answer here.
eq "kind: slow but answering (2 s), default timeout -> owner" owner "$(env "${kenv[@]}" bash "$K" "$L")"
n0="$(n_json "$SPOOL_ROOT/CLE-84/inbox")"
err="$(env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$L" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "send: slow but answering owner topic: refused, exit 3" 3 "$rc"
has "…names the replacement" "--task dispatch-${L:0:8}" "$err"
eq "…nothing new in the inbox" "$n0" "$(n_json "$SPOOL_ROOT/CLE-84/inbox")"
env "${kenv[@]}" SPOOL_TOPIC_KIND_TIMEOUT=1 bash "$K" "$L" >/dev/null
eq "CONTROL: the old 1 s timeout cannot tell -> exit 3" 3 "$?"
# (the index already holds L as owner from the refused send: probe-only here)
err="$(env "${kenv[@]}" SPOOL_TOPIC_KIND_INDEX=0 SPOOL_TOPIC_KIND_TIMEOUT=1 bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$L" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "CONTROL: …so that send fails open, exit 0" 0 "$rc"
has "…with the WARN" "cannot tell whether ${L} is an owner topic" "$err"
# ---- SPL-6527: blind hub-tail (0 rows, rc 0) is unknown, never agent -------
out="$(env "${kenv[@]}" bash "$K" "$E")"; rc=$?
eq "kind: 0 rows on every desk (rc 0) -> unknown" unknown "$out"
eq "…and exits 3 (cannot tell)" 3 "$rc"
err="$(env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$E" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "send: blind 0-row probe keeps fail-open, exit 0" 0 "$rc"
has "…with the WARN" "cannot tell whether ${E} is an owner topic" "$err"
hasnt "…and writes no agent line into topic-kind.idx" "$E" "$(cat "$SPOOL_ROOT/dispatch/topic-kind.idx" 2>/dev/null || true)"
out="$(env "${kenv[@]}" bash "$K" "$P")"; rc=$?
eq "kind: agent rows in one desk, 0 rows in another -> agent" agent "$out"
eq "…exits 0" 0 "$rc"
eq "kind: e3b16fea-like owner topic (HUM-10/ALL-0 in t9, 0 rows in w2) -> owner" owner "$(env "${kenv[@]}" bash "$K" "$H")"
n0="$(n_json "$SPOOL_ROOT/CLE-84/inbox")"
err="$(env "${kenv[@]}" bash "$SS" --from CLE-80 --to CLE-84 --kind note --task "$H" --body x --no-poke 2>&1 >/dev/null)"; rc=$?
eq "send: e3b16fea-like owner topic to an agent: refused, exit 3" 3 "$rc"
has "…names the replacement" "--task dispatch-${H:0:8}" "$err"
eq "…nothing new in the inbox" "$n0" "$(n_json "$SPOOL_ROOT/CLE-84/inbox")"
eq "kind: agent-to-HUM DM only (to HUM-*) -> owner" owner "$(env "${kenv[@]}" bash "$K" "$D")"
unset SPOOL_OWNER_TOPIC_CMD
kill "$sc9" "$scw" 2>/dev/null

t_done
