#!/usr/bin/env bash
# SPL-7168: one detached topic-kind refresh run probes at most
# SPOOL_TOPIC_KIND_REFRESH_MAX (default 20) stale agent entries, oldest first
# (a legacy 3-column line counts as epoch 0), plus the topic the send needs,
# probed first. An index with N=200 stale entries made one uncapped run probe
# all 200 (~2 s each on a fleet box: a refresh that never ends). Owner and
# fresh agent entries are never probed. A counting FAKE probe, no hub.
# Red control: SPOOL_TOPIC_KIND_REFRESH_SRC=<the parent commit's lib> probes
# all 200.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
t_sandbox
# shellcheck source=../lib/spool-env.inc.sh
. "$T_FEAT/lib/spool-env.inc.sh"
# shellcheck source=../lib/spool-topic-kind-index.inc.sh
. "${SPOOL_TOPIC_KIND_REFRESH_SRC:-$T_FEAT/lib/spool-topic-kind-index.inc.sh}"
export SPOOL_TOPIC_KIND_TTL=600 SPOOL_TOPIC_KIND_WARM_MAX=0
D="$SPOOL_ROOT/dispatch"; I="$D/topic-kind.idx"; C="$T_TMP/probe.calls"
mkdir -p "$D"
N=200
NEED=aaaaaaaa-0000-4000-8000-000000000001   # the topic the send needs: fresh enough to sort last
OWN=bbbbbbbb-0000-4000-8000-000000000002    # owner: final, never probed
FRESH=cccccccc-0000-4000-8000-000000000003  # agent within the TTL: never probed
LEG=dddddddd-0000-4000-8000-000000000004    # legacy 3-column agent line: epoch 0, oldest
uid() { printf '%08x-1111-4222-8333-%012x' "$1" "$1"; }
fill() {  # the index: N stale agent entries (entry i is i s older than i+1), plus the four above
  local now i
  now="$(date +%s)"
  {
    for ((i = 1; i <= N; i++)); do printf '%s\tagent\t%s\tseen\n' "$(uid "$i")" $(( now - 5000 + i )); done
    printf '%s\tagent\t%s\tseen\n' "$NEED" $(( now - 700 ))
    printf '%s\towner\t%s\n' "$OWN" $(( now - 9000 ))
    printf '%s\tagent\t%s\tseen\n' "$FRESH" "$now"
    printf '%s\tagent\t%s\n' "$LEG" "$now"
  } >"$I"
  : >"$C"
}
probe() { echo "$1" >>"$C"; echo agent; }
n_calls() { grep -c . "$C" 2>/dev/null || true; }
at_least() { [ "$(n_calls)" -ge "$1" ]; }
lock_free() { flock -n "$I.lock" true; }
uids() { local i; for i in $(seq "$1" "$2"); do uid "$i"; echo; done; }
run_once() {  # EXPECTED [TASK]: start one run, wait for EXPECTED probes, then for its lock to drop
  topic_kind_index_refresh_bg probe "${2:-}"
  wait_event 30 at_least "$1"
  wait_event 30 lock_free
}

# ---- 1. the default cap: 20 stale entries + the needed topic --------------
fill
s=$(date +%s%N); run_once 21 "$NEED"; ms=$(( ($(date +%s%N) - s) / 1000000 ))
echo "    one run, N=$N stale entries, default cap: $(n_calls) probes, ${ms} ms"
eq "1. one run probes the needed topic + at most 20 stale entries (N=$N)" 21 "$(n_calls)"
eq "1. ... the needed topic first" "$NEED" "$(head -1 "$C")"
eq "1. ... then the legacy 3-column line (epoch 0, oldest)" "$LEG" "$(sed -n 2p "$C")"
eq "1. ... then the oldest stale entries, in order" "$(uids 1 19)" "$(sed -n '3,21p' "$C")"
hasnt "1. ... never the owner entry" "$OWN" "$(cat "$C")"
hasnt "1. ... never the fresh agent entry" "$FRESH" "$(cat "$C")"
check "1. ... and the probed entries carry a fresh probe time" \
  test "$(( $(date +%s) - $(awk -F'\t' -v t="$(uid 1)" '$1 == t { print $3 }' "$I") ))" -lt 100
eq "1. ... the owner entry stays owner" owner "$(awk -F'\t' -v t="$OWN" '$1 == t { print $2 }' "$I")"

# ---- 2. the next run takes the next oldest -----------------------------------
: >"$C"; run_once 20
eq "2. the next run probes the next 20 oldest" "$(uids 20 39)" "$(cat "$C")"

# ---- 3. the knob ---------------------------------------------------------------
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=5 run_once 6 "$NEED"
eq "3. SPOOL_TOPIC_KIND_REFRESH_MAX=5: the needed topic + 5" 6 "$(n_calls)"
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=0 run_once 1 "$NEED"
eq "3. SPOOL_TOPIC_KIND_REFRESH_MAX=0: only the needed topic" "$NEED" "$(cat "$C")"
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=junk run_once 20
eq "3. a non-number falls back to the default 20" 20 "$(n_calls)"

t_done
