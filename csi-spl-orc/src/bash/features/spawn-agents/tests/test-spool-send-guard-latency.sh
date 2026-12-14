#!/usr/bin/env bash
# SPL-6512 (latency action 2): the two send guards are off the send path.
# With an expired lane-map cache and a stale owner-topic index entry, a send
# makes 0 lane-map reads and 0 topic probes on the path (both stubs block
# until the test releases them, so a send that waited on one would hang),
# starts at most ONE detached refresh of each, and in n=20 same-box sends
# paired with guard-free controls the median guarded send waits under 500 ms
# beyond its own CPU work, load-corrected by its control (SPL-8008).
# The refusals stay: an owner topic in the index, a wrong
# box (re-read once, on a stale cache only). A FAKE lane map, a FAKE probe,
# no hub. Red control: the parent commit's scripts wait on both stubs.
# Section 6 (SPL-7018): a caller piping `2>&1 | ...` gets EOF in under 10 s
# with a hung probe, on the refresh path and on the bounded probe path.
# Section 7 (SPL-7018, c-553 W1): across the sudo hop the probe's own children
# are bounded too (a fake sudo plays the other uid).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="${SS:-$T_SCRIPTS/spool-send.sh}"
export SPOOL_DESK_BOX=box-a
mkdir -p "$SPOOL_ROOT/c-370/inbox" "$SPOOL_ROOT/c-346/inbox" "$SPOOL_ROOT/dispatch"
D="$SPOOL_ROOT/dispatch"
A=11111111-2222-4333-8444-555555555555   # an agent topic
O=ff3953c1-fe5d-42af-8b3e-1b1c3a459a1c   # an owner topic
cat >"$T_TMP/map.json" <<'EOF'
{"hub":"ok","lanes":[
 {"agent_id":"c-346","agent_box":"box-a","state":"live"},
 {"agent_id":"c-500","agent_box":"box-far","state":"live"}]}
EOF
# Both stubs log the call, then block until $T_TMP/release exists, at most
# GUARD_STUB_WAIT tenths of a second (default 900: past a loaded step 2): a
# fixture playing a slow hub, not a wait of the test. The red control on the
# parent commit runs with a short one, since there every send waits on it.
cat >"$T_TMP/map" <<SH
#!/usr/bin/env bash
echo x >>"$T_TMP/map.calls"
for _ in \$(seq ${GUARD_STUB_WAIT:-900}); do [ -e "$T_TMP/release" ] && break; sleep 0.1; done
cat "$T_TMP/map.json"
SH
cat >"$T_TMP/probe" <<SH
#!/usr/bin/env bash
echo "\$1" >>"$T_TMP/probe.calls"
for _ in \$(seq ${GUARD_STUB_WAIT:-900}); do [ -e "$T_TMP/release" ] && break; sleep 0.1; done
case "\$1" in $O) echo owner ;; *) echo agent ;; esac
SH
chmod +x "$T_TMP/map" "$T_TMP/probe"
export SPOOL_LANE_MAP_CMD="$T_TMP/map" SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe"
# the read timeout outlasts the blocked stub: one refresh, not one per timeout
export SPOOL_LANE_MAP_TTL=120 SPOOL_TOPIC_KIND_TTL=600 SPOOL_TOPIC_KIND_WARM_MAX=0 SPOOL_LANE_MAP_TIMEOUT=600
# ... and the probe's own bound (default 15 s, SPL-7018) outlasts it too: on a
# loaded box sections 1-2 take over 15 s, the first refresh's probe timed out,
# its lock freed and a second refresh probed again ("still one probe" got 2).
# Section 6 unsets it to run under the default.
export SPOOL_TOPIC_KIND_PROBE_TIMEOUT=$(( ${GUARD_STUB_WAIT:-900} / 10 + 30 ))
n_map() { grep -c . "$T_TMP/map.calls" 2>/dev/null || true; }
n_probe() { grep -c . "$T_TMP/probe.calls" 2>/dev/null || true; }
expire() {  # the lane-map cache and the index's agent entry, both stale
  cp "$T_TMP/map.json" "$D/lane-map-send.cache.json"
  touch -d '-200 seconds' "$D/lane-map-send.cache.json"
  printf '%s\tagent\t%s\n%s\towner\t%s\n' "$A" $(( $(date +%s) - 900 )) "$O" $(( $(date +%s) - 900 )) >"$D/topic-kind.idx"
}
ms() { echo $(( $(date +%s%N) / 1000000 )); }

# ---- 1. one send past both TTLs: nothing on the path ------------------------
expire; rm -f "$T_TMP/release"
t0="$(ms)"
bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$A" --body go --no-poke >/dev/null 2>"$T_TMP/err"; rc=$?
dt=$(( $(ms) - t0 ))
released="$(test -e "$T_TMP/release" && echo yes || echo no)"
eq "1. sent, exit 0" 0 "$rc"
eq "1. it returned while both stubs still blocked" no "$released"
# The stubs block 90 s: "still blocked" above is the proof; 3 s only bounds a
# loaded box (2,096 ms seen at load ~46, R7 N1; the parent took 6,233 ms).
check "1. in under 3 s (took ${dt} ms)" test "$dt" -lt 3000
hasnt "1. no WARN (nothing timed out)" "WARN" "$(cat "$T_TMP/err")"
eq "1. one message in the inbox" 1 "$(find "$SPOOL_ROOT/c-346/inbox" -name '*.json' | wc -l)"
wait_event 5 test -s "$T_TMP/map.calls"
eq "1. the lane map is read once, by the detached refresh" 1 "$(n_map)"
wait_event 5 test -s "$T_TMP/probe.calls"
eq "1. the stale agent topic is probed once, by the detached refresh" "$A" "$(cat "$T_TMP/probe.calls" 2>/dev/null)"

# ---- 2. n=20 more sends while the refreshes still run -------------------------
# Each is paired with a send that runs neither guard (a bare id, no --task),
# interleaved, so a loaded box slows both alike. Each send's wall time and its
# CPU time (user + sys, children included; the detached refresh is not waited
# for, so not counted) are taken. The guarded send does more CPU work than the
# bare one, and load stretches CPU work, so any wall-time gap (an additive
# bound, a ratio) grows with the load: SPL-8008, "control p95 + 500 ms" failed
# on unchanged master (2705 ms vs 2610 ms; on one shared CPU, n=20: 2670 vs
# 2108, 2 of 2 red). What does not grow with load is waiting: a stub, a probe
# or a sleep on the path adds its wall time but no CPU. So per pair, the
# guarded send's wait = its wall time - its CPU time x the control's
# wall / CPU (the same moment's load stretch); the bound: the median pair
# waits under 500 ms. A wait on the path is in EVERY guarded send, so it moves
# the median by its full size; the median drops the pairs a load burst hit.
tsend() {  # ARGS...: "<wall ms> <cpu ms>" of one send, its children included
  local TIMEFORMAT='%3R %3U %3S' t
  t="$( { time bash "$SS" "$@" --no-poke >/dev/null 2>&1; } 2>&1 )"
  awk '{ printf "%d %d\n", $1 * 1000, ($2 + $3) * 1000 }' <<<"$t"
}
lat=() base=() held=()
for _ in $(seq 20); do
  read -r gw gc < <(tsend --from c-370 --to c-346@box-a --kind note --task "$A" --body go)
  read -r bw bc < <(tsend --from c-370 --to c-346 --kind note --body go)
  lat+=( "$gw" ) base+=( "$bw" ) held+=( $(( gw - gc * bw / (bc > 0 ? bc : 1) )) )
done
p95() { printf '%s\n' "$@" | sort -n | sed -n 19p; }
p50() { printf '%s\n' "$@" | sort -n | sed -n 10p; }
echo "    n=20 same-box sends, expired cache + stale index: p50 $(p50 "${lat[@]}") ms, p95 $(p95 "${lat[@]}") ms"
echo "    n=20 same-box sends, no guard run (control):     p50 $(p50 "${base[@]}") ms, p95 $(p95 "${base[@]}") ms"
echo "    per pair, guarded wall - CPU x control stretch:   ${held[*]}"
# Measured (SPL-8008, n=20 pairs each): idle box median 7 ms; one CPU shared
# with 2 busy loops (control p50 ~1400 ms) -443, -418, -399 ms. Red: a planted
# `sleep 1.4` on the send path 1404 ms idle, 1024 ms on the shared CPU (there
# the correction undercounts a wait by ~400 ms); the parent's scripts
# (GUARD_STUB_WAIT=30) 3012 ms idle, 2962 ms on the shared CPU.
w50="$(p50 "${held[@]}")"
check "2. the median guarded send waits under 500 ms beyond its own CPU work (${w50} ms)" test "$w50" -lt 500
eq "2. still one lane-map read: one refresh at a time" 1 "$(n_map)"
eq "2. still one probe: one refresh at a time" 1 "$(n_probe)"
eq "2. 41 messages in the inbox" 41 "$(find "$SPOOL_ROOT/c-346/inbox" -name '*.json' | wc -l)"

# ---- 3. the refreshes land once released --------------------------------------
touch "$T_TMP/release"
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"
check "3. the lane-map cache is fresh again" test "$(( $(date +%s) - $(stat -c %Y "$D/lane-map-send.cache.json") ))" -lt 100
check "3. the agent entry carries a fresh probe time" \
  test "$(( $(date +%s) - $(awk -F'\t' -v t="$A" '$1 == t { print $3 }' "$D/topic-kind.idx") ))" -lt 100

# ---- 4. the refusals stay ------------------------------------------------------
expire; : >"$T_TMP/probe.calls"
err="$(bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$O" --body go --no-poke 2>&1 >/dev/null)"; rc=$?
eq "4. an owner topic in the index (stale): refused, exit 3" 3 "$rc"
has "4. ... names the replacement" "--task dispatch-${O:0:8}" "$err"
eq "4. ... with no probe at all (owner is final)" 0 "$(n_probe)"
# that send's own detached refresh must not count as the re-read (R7 W2)
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"
expire; : >"$T_TMP/map.calls"
err="$(bash "$SS" --from c-370 --to c-346@box-far --kind note --body go --no-poke 2>&1 >/dev/null)"; rc=$?
eq "4. a wrong box from a stale cache: refused, exit 8" 8 "$rc"
has "4. ... the corrected --to" "send it with --to c-346." "$err"
eq "4. ... after one re-read on the send path" 1 "$(n_map)"
check "4. ... and the cache is fresh again" test "$(( $(date +%s) - $(stat -c %Y "$D/lane-map-send.cache.json") ))" -lt 100
expire
err="$(SPOOL_LANE_MAP_CMD=false bash "$SS" --from c-370 --to c-346@box-far --kind note --body go --no-poke 2>&1 >/dev/null)"; rc=$?
# past the guard: not refused (8); with no relay stub the cross-box send then
# exits 13 (nothing to place it with), which is not the guard's
check "4. a wrong box from a stale cache that cannot be re-read: not refused, exit ${rc} (R7 W3)" test "$rc" -ne 8
hasnt "4. ... no wrong-box ERROR" "is live on" "$err"
has "4. ... with the WARN" "WARN cannot read the fleet lane map" "$err"
topic_kind_put_owner_then_agent() {
  ( . "$T_FEAT/lib/spool-topic-kind-index.inc.sh"
    topic_kind_index_put "$B" owner && topic_kind_index_put "$B" agent
    topic_kind_index_get "$B" | cut -d' ' -f1 )
}
B=33333333-4444-4555-8666-777777777777
bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$B" --body go --no-poke >/dev/null 2>&1; rc=$?
eq "4. a topic the index does not hold: probed on the path, sent" "0 1" "$rc $(grep -c "$B" "$T_TMP/probe.calls")"
eq "4. ... and its answer is in the index" agent "$(awk -F'\t' -v t="$B" '$1 == t { print $2 }' "$D/topic-kind.idx")"
eq "4. an agent answer never overwrites an owner line (R7 N2)" owner "$(topic_kind_put_owner_then_agent)"
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"

# ---- 5. blind-probe agent entry in topic-kind.idx is evicted (SPL-6527) ----
Z=44444444-5555-4666-8777-888888888888   # blind probe: prints unknown, exits 3
T=55555555-6666-4777-8888-999999999999   # transient outage: empty stdout, exits 3
cat >"$T_TMP/probe-blind" <<SH
#!/usr/bin/env bash
case "\$1" in
  $O) echo owner ;;
  $Z) echo unknown; exit 3 ;;
  $T) exit 3 ;;
  *) echo agent ;;
esac
SH
chmod +x "$T_TMP/probe-blind"
# Plant a FRESH legacy 3-column agent entry for Z (no "seen" tag, age 0 s)
# plus a verified "seen" stale agent entry for T and an owner entry for O.
now_s="$(date +%s)"
printf '%s\tagent\t%s\n%s\tagent\t%s\tseen\n%s\towner\t%s\n' \
  "$Z" "$now_s" "$T" $(( now_s - 900 )) "$O" "$now_s" >"$D/topic-kind.idx"
SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe-blind" \
  bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$Z" --body go --no-poke >/dev/null 2>&1
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"
hasnt "5. fresh legacy agent entry from a blind probe is evicted on refresh" "$Z" "$(cat "$D/topic-kind.idx")"
eq "5. transient hub outage keeps a verified agent entry" agent "$(awk -F'\t' -v t="$T" '$1 == t { print $2 }' "$D/topic-kind.idx")"
eq "5. owner entry stays final" owner "$(awk -F'\t' -v t="$O" '$1 == t { print $2 }' "$D/topic-kind.idx")"
err="$(SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe-blind" \
  bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$Z" --body go --no-poke 2>&1 >/dev/null)"; rc=$?
eq "5. next send on evicted blind topic fails open, exit 0" 0 "$rc"
has "5. ... with the WARN" "cannot tell whether ${Z} is an owner topic" "$err"
hasnt "5. ... and does not re-add it as agent" "$Z" "$(cat "$D/topic-kind.idx")"
eq "5. topic_kind_index_del never removes an owner line" owner "$(
  . "$T_FEAT/lib/spool-topic-kind-index.inc.sh"
  topic_kind_index_del "$O" && topic_kind_index_get "$O" | cut -d' ' -f1
)"
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"

# ---- 6. a caller that pipes 2>&1 is never held by the guard (SPL-7018) -------
unset SPOOL_TOPIC_KIND_PROBE_TIMEOUT
# c-001 on a fleet box, 2026-12-01, n=3: `spool-send.sh ... 2>&1 | tail -1` hit its 120 s
# tool timeout after the message was relayed: the detached refresh kept bash's
# saved stderr (fd 10 of `$(send_topic_kind ... 2>/dev/null)`), the caller's
# pipe. The stub hangs HANG_S s (a fixture playing a hung probe); the caller
# must get EOF in under 10 s with the message delivered. Red control: drop
# spool_close_fds from the refresh (6a) or the timeout from the probe (6b),
# and the caller waits the whole HANG_S.
HANG_S=40
cat >"$T_TMP/probe-hang" <<SH
#!/usr/bin/env bash
echo "\$1" >>"$T_TMP/hang.calls"
echo "\$\$" >>"$T_TMP/hang.pids"
for _ in \$(seq $(( HANG_S * 10 ))); do [ -e "$T_TMP/release-hang" ] && break; sleep 0.1; done
echo agent
SH
chmod +x "$T_TMP/probe-hang"
n_hang() { grep -c . "$T_TMP/hang.calls" 2>/dev/null || true; }
piped_send() {  # TASK: "<rc of spool-send> <ms until the caller's pipe closed>"; output in piped.out
  local t0 rc
  t0="$(ms)"
  rc="$( { bash "$SS" --from c-370 --to c-346@box-a --kind note --task "$1" --body go --no-poke 2>&1; echo "rc=$?"; } |
    tee "$T_TMP/piped.out" | tail -1 | sed -n 's/^rc=//p')"
  echo "$rc $(( $(ms) - t0 ))"
}
inbox_n() { find "$SPOOL_ROOT/c-346/inbox" -name '*.json' | wc -l; }
rm -f "$T_TMP/release-hang" "$T_TMP/hang.calls" "$T_TMP/hang.pids"
before="$(inbox_n)"
printf '%s\tagent\t%s\tseen\n' "$A" $(( $(date +%s) - 900 )) >"$D/topic-kind.idx"
read -r rc dt < <(SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe-hang" piped_send "$A")
eq "6a. stale agent entry, hung refresh probe: sent, exit 0" 0 "$rc"
check "6a. ... the caller's 2>&1 pipe closed in under 10 s (took ${dt} ms, probe hangs ${HANG_S} s)" test "$dt" -lt 10000
eq "6a. ... one message delivered" $(( before + 1 )) "$(inbox_n)"
wait_event 5 test -s "$T_TMP/hang.calls"
eq "6a. ... the topic probed once, by the detached refresh" 1 "$(n_hang)"
check "6a. ... while that probe still hangs" kill -0 "$(head -1 "$T_TMP/hang.pids" 2>/dev/null)"
before="$(inbox_n)"
C=66666666-7777-4888-8999-aaaaaaaaaaaa   # not in the index: probed on the path
read -r rc dt < <(SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe-hang" SPOOL_TOPIC_KIND_PROBE_TIMEOUT=2 piped_send "$C")
eq "6b. absent topic, hung probe on the path: sent, exit 0" 0 "$rc"
check "6b. ... within the 2 s bound plus 5 s for load, under 7 s (took ${dt} ms)" test "$dt" -lt $(( 2 * 1000 + 5000 ))
has "6b. ... with the WARN (no hub answer)" "cannot tell whether ${C} is an owner topic" "$(cat "$T_TMP/piped.out")"
eq "6b. ... one message delivered" $(( before + 1 )) "$(inbox_n)"
hasnt "6b. ... and nothing written to the index" "$C" "$(cat "$D/topic-kind.idx")"
touch "$T_TMP/release-hang"
wait_event 10 env_idle "SPOOL_ROOT=$SPOOL_ROOT"

# ---- 7. the bound holds across the sudo hop (SPL-7018, c-553 W1) -------------
# Agent user != desk user: spool-send.sh runs the probe through `sudo -n -u
# <desk user>`. A timeout outside the hop cannot signal the desk user's
# processes (EPERM) and sudo passes TERM to the probe's bash only, so a probe
# child that holds stdout (spool-topic-kind.sh's `{ ask_desk ...; } &`) kept
# the caller's $() open: c-553, n=1, real sudo, 2 s bound, 20,048 ms. The fake
# sudo below plays exactly that: it starts the command in its own session (out
# of the outer timeout's group kill) and forwards TERM to that pid only. The
# real _send_topic_probe of $SS runs against it. Red control: drop the inner
# timeout and the caller waits the child's whole HOP_HANG_S.
HOP_HANG_S=30
mkdir -p "$T_TMP/hop" "$T_TMP/fakebin"
cat >"$T_TMP/fakebin/sudo" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done; shift
setsid "$@" & c=$!
trap 'kill -TERM "$c" 2>/dev/null' TERM INT
wait "$c"; wait "$c"
SH
cat >"$T_TMP/hop/spool-topic-kind.sh" <<SH
#!/usr/bin/env bash
{ sleep $HOP_HANG_S; echo agent; } &
echo "\$!" >"$T_TMP/hop.child"
wait
SH
chmod +x "$T_TMP/fakebin/sudo" "$T_TMP/hop/spool-topic-kind.sh"
hop_probe() {  # TASK: "<rc> <ms until the caller's \$() returned>"
  (
    # shellcheck disable=SC1090 # the function under test, from the script
    eval "$(sed -n '/^_send_topic_probe() {/,/^}/p' "$SS")"
    spool_desk_user() { echo "desk-not-$(id -un)"; }
    _here="$T_TMP/hop"; PATH="$T_TMP/fakebin:$PATH"; unset SPOOL_OWNER_TOPIC_CMD
    t0="$(ms)"
    # shellcheck disable=SC2034 # k: the caller's $(), the thing that waited
    k="$(SPOOL_TOPIC_KIND_PROBE_TIMEOUT=2 _send_topic_probe "$1")"; rc=$?
    echo "$rc $(( $(ms) - t0 ))"
  )
}
if command -v setsid >/dev/null; then
  read -r rc dt < <(hop_probe "$C")
  eq "7. sudo hop, probe child holds stdout: the probe exits 124" 124 "$rc"
  check "7. ... the caller's \$() returned within the 2 s bound plus 5 s, under 7 s (took ${dt} ms, child sleeps ${HOP_HANG_S} s)" \
    test "$dt" -lt $(( 2 * 1000 + 5000 ))
  kill "$(cat "$T_TMP/hop.child" 2>/dev/null)" 2>/dev/null || true
else
  ok "7. skipped: no setsid on this box"
fi

t_done
