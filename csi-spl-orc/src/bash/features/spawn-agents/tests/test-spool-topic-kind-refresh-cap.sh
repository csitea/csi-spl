#!/usr/bin/env bash
# SPL-9755: one detached topic-kind refresh run re-asks only the topic the send
# needs; SPOOL_TOPIC_KIND_REFRESH_MAX (default 0, was 20) adds that many other
# stale agent entries, oldest first (SPL-7168; a legacy 3-column line counts as
# epoch 0). Owner and fresh agent entries are never probed. An agent answer
# older than a day is asked again BEFORE the send. Warming leaves out a topic it
# got no owner / agent answer for: a day after "unknown", 15 min after none. A counting FAKE probe, no hub.
# Red control: SPOOL_TOPIC_KIND_REFRESH_SRC=<the parent commit's lib> probes 21.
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
lock_free() { flock -n "$I.lock" true; }
uids() { local i; for i in $(seq "$1" "$2"); do uid "$i"; echo; done; }
# The last list of a run (the warming, off in 1..3) marks that the run holds its lock
# and has listed all it will probe; the lock then drops when it is over.
eval "real_$(declare -f _topic_kind_warm_list)"
_topic_kind_warm_list() { real__topic_kind_warm_list; : >"$T_TMP/listed"; }
run_once() {  # [TASK]: one run, start to end
  rm -f "$T_TMP/listed"
  topic_kind_index_refresh_bg probe "${1:-}"
  wait_event 30 test -e "$T_TMP/listed"
  wait_event 30 lock_free
}

# ---- 1. the default: only the topic the send needs -------------------------
fill; run_once "$NEED"
echo "    one run, N=$N stale entries, default: $(n_calls) probe(s)"
eq "1. one default run probes exactly the needed topic (N=$N stale)" "$NEED" "$(cat "$C")"
check "1. ... which carries a fresh probe time" \
  test "$(( $(date +%s) - $(awk -F'\t' -v t="$NEED" '$1 == t { print $3 }' "$I") ))" -lt 100
fill; run_once "$LEG"
eq "1. a needed legacy 3-column line is still re-asked" "$LEG" "$(cat "$C")"
fill; run_once
eq "1. no needed topic: no probe" 0 "$(n_calls)"
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=junk run_once "$NEED"
eq "1. a non-number falls back to the default" "$NEED" "$(cat "$C")"

# ---- 2. the knob: needed first, then the oldest, never owner or fresh --------
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=5 run_once "$NEED"
eq "2. SPOOL_TOPIC_KIND_REFRESH_MAX=5: needed, legacy, then the oldest" \
  "$NEED"$'\n'"$LEG"$'\n'"$(uids 1 4)" "$(cat "$C")"
eq "2. ... the owner entry stays owner" owner "$(awk -F'\t' -v t="$OWN" '$1 == t { print $2 }' "$I")"
: >"$C"; SPOOL_TOPIC_KIND_REFRESH_MAX=5 run_once
eq "2. ... the next run takes the next oldest" "$(uids 5 9)" "$(cat "$C")"
fill; SPOOL_TOPIC_KIND_REFRESH_MAX=500 run_once
eq "2. ... over the cap: every stale entry" $(( N + 2 )) "$(n_calls)"
hasnt "2. ... never the owner entry" "$OWN" "$(cat "$C")"
hasnt "2. ... nor the fresh agent entry" "$FRESH" "$(cat "$C")"

# ---- 3. the guard on a topic a person joined since the last probe ------------
# The index says agent, the hub now says owner. Red control: SS=<the parent
# commit's spool-send.sh> sends the message on the day-old entry.
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="${SS:-$T_SCRIPTS/spool-send.sh}"
mkdir -p "$SPOOL_ROOT/c-370/inbox" "$SPOOL_ROOT/c-346/inbox"
cat >"$T_TMP/probe" <<SH
#!/usr/bin/env bash
echo "\$1" >>"$C"
[ -z "\$ANS" ] || echo "\$ANS"
exit "\${ANS_RC:-0}"
SH
chmod +x "$T_TMP/probe"
export SPOOL_OWNER_TOPIC_CMD="$T_TMP/probe" ANS=owner
entry() { printf '%s\tagent\t%s\tseen\n' "$NEED" $(( $(date +%s) - $1 )) >"$I"; : >"$C"; }
send() {  # "<rc> <messages in the inbox>", once its detached refresh is over
  local rc
  bash "$SS" --from c-370 --to c-346 --kind note --task "$NEED" --body go --no-poke >/dev/null 2>"$T_TMP/err"; rc=$?
  wait_event 30 env_idle "SPOOL_ROOT=$SPOOL_ROOT"
  echo "$rc $(find "$SPOOL_ROOT/c-346/inbox" -name '*.json' | wc -l)"
}
entry 7200
eq "3. asked 2 h ago: the first send still goes (as before)" "0 1" "$(send)"
eq "3. ... and the second is refused: the refresh found the person" "3 1" "$(send)"
entry 90000
eq "3. asked 25 h ago: the first send is refused already" "3 1" "$(send)"
eq "3. ... after one probe" "$NEED" "$(cat "$C")"
entry 90000
eq "3. asked 25 h ago, no hub answer: sent on the old answer" "0 2" "$(ANS='' ANS_RC=3 send)"
eq "3. ... after one probe" 1 "$(n_calls)"
entry 90000
eq "3. asked 25 h ago, the hub says unknown: sent" "0 3" "$(ANS=unknown ANS_RC=3 send)"
has "3. ... with the WARN" "cannot tell whether" "$(cat "$T_TMP/err")"
hasnt "3. ... and the agent entry is evicted" "$NEED" "$(cat "$I")"

# ---- 4. warming does not ask an unanswered topic again and again -------------
W="$T_TMP/warm"
export SPOOL_ROOT="$W" SPOOL_TOPIC_KIND_WARM_MAX=40
D="$W/dispatch"; I="$D/topic-kind.idx"; K="$D/topic-kind.skip"
mkdir -p "$D" "$W/c-370/inbox"
for i in $(seq 60); do printf '{"task_id":"%s"}\n' "$(uid "$i")" >"$W/c-370/inbox/$i.json"; done
probe() { echo "$1" >>"$C"; [ -z "$ANS" ] || echo "$ANS"; return 3; }
fresh() { rm -f "$K"; : >"$I"; : >"$C"; }
later() { awk -F'\t' -v s="$1" '{ print $1 "\t" $2 - s }' "$K" >"$K.t" && mv "$K.t" "$K"; }  # S seconds pass
asks() { : >"$C"; run_once "${1:-}"; }
ANS=unknown; fresh
asks; eq "4. 60 inbox topics, all unknown: run 1 asks 40" "$(uids 1 40)" "$(cat "$C")"
asks; eq "4. ... run 2 asks the other 20" "$(uids 41 60)" "$(cat "$C")"
later 1000; asks; eq "4. ... 1000 s later: none" 0 "$(n_calls)"
asks "$(uid 1)"; eq "4. ... a topic a send needs is asked all the same" "$(uid 1)" "$(cat "$C")"
later 90000; asks; eq "4. ... a day later: asked again" 40 "$(n_calls)"
later 90000; SPOOL_TOPIC_KIND_WARM_MAX=0 asks
eq "4. ... expired lines leave the file" 0 "$(grep -c . "$K")"
ANS=''; fresh
asks; asks; eq "4. no hub answer: run 2 asks the other 20" "$(uids 41 60)" "$(cat "$C")"
later 1000; asks; eq "4. ... 1000 s later: asked again" "$(uids 1 40)" "$(cat "$C")"

t_done
