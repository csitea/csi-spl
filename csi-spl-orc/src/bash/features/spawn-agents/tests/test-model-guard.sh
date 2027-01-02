#!/usr/bin/env bash
# spec 184 section 11 (SPL-7759): a seat must run the cnf model, checked
# against RECORDED session logs (fixtures/model-guard, trimmed from the agy
# 1.5.29 transcripts of 2026-12-11) and stub CLIs: no live agy or claude call.
#   1  agy first-call check: a Hydrogen log is caught with the one line
#      "agy model mismatch: wanted gemini-4-neon-high, got gemini-4-hydrogen-high";
#      CONTROL: a Neon log passes; a log with no model call yet is rc 4; a
#      line cut by a live write is skipped
#   2  claude: a cnf alias (opus) matches its full id, another alias does
#      not; the <synthetic> entry is no model call
#   3  the seat's own log: found by its seed line under the agent home,
#      never another seat's; SINCE drops an older one. claude (SPL-10389): a
#      spawn, restore or lane restart seed typed to THIS seat names it; the
#      same paths in any other text or in a tool's output do not
#   4  the agy live list is read as the AGENT user (spool_agent_exec): the
#      box user's agy is not signed in (2026-12-11, the cause no spawn ever
#      checked an agy model)
#   5  restore refuses a model the live list does not hold (wanted id, the
#      list, the fix) and starts nothing; CONTROL: a listed one starts with it
#   6  model-call-watch.sh: a seat whose first call ran Hydrogen is stopped,
#      the line recorded, one alert; CONTROL: Neon passes, nothing stopped; no
#      call within the bound stops nothing; WANT "-" reads model.txt; a
#      resumed log's calls before SINCE do not count
#   7  the account hash: sha256/8 of the lower-cased address of the NEWEST
#      START's cli log (by name: an older seat's log written later does not
#      count), never the address; the agy model-list cache is thrown away
#      when the hash changes, reused while it holds
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
. "$T_FEAT/lib/model-guard.inc.sh"
FX="$(cd "$(dirname "${BASH_SOURCE[0]}")/fixtures/model-guard" && pwd)"

# --- 1. agy ----------------------------------------------------------------------
out="$(spool_model_call_check agy gemini-4-neon-high "$FX/agy-hydrogen.transcript.jsonl")"; rc=$?
eq "1. a Hydrogen log is caught (rc 3)" 3 "$rc"
eq "...with the one line" "agy model mismatch: wanted gemini-4-neon-high, got gemini-4-hydrogen-high" "$out"
out="$(spool_model_call_check agy gemini-4-neon-high "$FX/agy-neon.transcript.jsonl")"; rc=$?
eq "1. CONTROL: a Neon log passes (rc 0)" 0 "$rc"
eq "...and prints nothing" "" "$out"
spool_model_call_check agy gemini-4-neon-high "$FX/agy-no-call.transcript.jsonl" >/dev/null; rc=$?
eq "1. no model call yet: rc 4" 4 "$rc"
spool_model_call_check agy gemini-4-neon-high "$T_TMP/none.jsonl" >/dev/null; rc=$?
eq "1. no log: rc 4" 4 "$rc"
{ head -c 200 "$FX/agy-neon.transcript.jsonl"; echo; cat "$FX/agy-hydrogen.transcript.jsonl"; } >"$T_TMP/cut.jsonl"
eq "1. a cut line is skipped, the next call counts" gemini-4-hydrogen-high "$(spool_model_log_first agy "$T_TMP/cut.jsonl")"
spool_model_call_check grok grok-4 "$FX/agy-neon.transcript.jsonl" >/dev/null; rc=$?
eq "1. a vendor with no log reader: rc 2" 2 "$rc"

# --- 2. claude -------------------------------------------------------------------
spool_model_call_check claude opus "$FX/claude-opus.session.jsonl" >/dev/null; rc=$?
eq "2. claude: the alias opus matches claude-opus-5-5" 0 "$rc"
eq "...the <synthetic> entry is skipped" claude-opus-5-5 "$(spool_model_log_first claude "$FX/claude-opus.session.jsonl")"
out="$(spool_model_call_check claude sonnet "$FX/claude-opus.session.jsonl")"; rc=$?
eq "2. claude: sonnet wanted, opus ran: rc 3" 3 "$rc"
eq "...named" "claude model mismatch: wanted sonnet, got claude-opus-5-5" "$out"

# --- 3. the seat's own log -------------------------------------------------------
H="$T_TMP/agent-home"; B="$H/.gemini/antigravity-cli/brain"
for c in conv-136 conv-137; do mkdir -p "$B/$c/.system_generated/logs"; done
cp "$FX/agy-hydrogen.transcript.jsonl" "$B/conv-136/.system_generated/logs/transcript.jsonl"
cp "$FX/agy-neon.transcript.jsonl" "$B/conv-137/.system_generated/logs/transcript.jsonl"
touch -d '2026-12-11 20:50:00' "$B/conv-136/.system_generated/logs/transcript.jsonl"
eq "3. a-136's log is its own" "$B/conv-136/.system_generated/logs/transcript.jsonl" "$(SPOOL_AGENT_HOME="$H" spool_model_seat_log agy a-136)"
eq "3. a-137's log is its own" "$B/conv-137/.system_generated/logs/transcript.jsonl" "$(SPOOL_AGENT_HOME="$H" spool_model_seat_log agy a-137)"
SPOOL_AGENT_HOME="$H" spool_model_seat_log agy a-136 "$(date -d '2026-12-11 21:00:00' +%s)" >/dev/null; rc=$?
eq "3. SINCE after a-136's log: none (rc 4)" 4 "$rc"
SPOOL_AGENT_HOME="$H" spool_model_seat_log agy a-999 >/dev/null; rc=$?
eq "3. a seat with no log: rc 4" 4 "$rc"

# claude, by what was typed: the restart seed is made by spl_lane_restart_seed
P="$H/.claude/projects/p"; mkdir -p "$P"
rseed() { ( . "$T_FEAT/../../run/spl-lane-restart.func.sh"; LANE_DISTIL="/h/hold/t-1/$1.md" spl_lane_restart_seed ); }
typed() { jq -nc --arg c "$1" '{type: "user", message: {role: "user", content: $c}}'; }
clog() { SPOOL_AGENT_HOME="$H" spool_model_seat_log claude "$@"; }
typed "$(rseed c-900)" >"$P/restart.jsonl"; touch -d '2026-12-11 20:00' "$P/restart.jsonl"
eq "3. claude: a restarted lane's log is found by its restart seed" "$P/restart.jsonl" "$(clog c-900 0)"
clog c-90 0 >/dev/null; rc=$?
eq "3. ...c-90 does not take the log of c-900 (rc 4)" 4 "$rc"
# a dispatcher, newer: it was sent the seeds of c-900 and its tool read them
{ typed "Read and follow your seed: /s/c-002/lifetime/prompt.txt"; typed "$(printf 'c-900 was told:\n%s\n%s' "$(rseed c-900)" "Read and follow your seed: /s/c-900/lifetime/prompt.txt")"
  jq -nc --arg c "$(rseed c-900)" '{type: "user", message: {role: "user", content: [{type: "tool_result", content: $c}]}}'; } >"$P/dispatcher.jsonl"
eq "3. ...a newer log of another seat that names its paths is not its own" "$P/restart.jsonl" "$(clog c-900 0)"
eq "3. ...and stays that seat's" "$P/dispatcher.jsonl" "$(clog c-002 0)"
typed "Read and follow your seed: /s/c-900/lifetime/prompt.txt" >"$P/spawn.jsonl"; touch -d '2026-12-11 19:00' "$P/spawn.jsonl"
eq "3. ...its older spawn log loses to the restart's" "$P/restart.jsonl" "$(clog c-900 0)"
touch -d '2026-12-11 21:00' "$P/spawn.jsonl"
eq "3. ...CONTROL: the newer one wins, a spawn seed too" "$P/spawn.jsonl" "$(clog c-900 0)"
{ typed "hello"; typed "Read and follow your restore note: /s/c-901/lifetime/kick.txt"; } >"$P/restore.jsonl"
eq "3. ...a session restored with a restore note is found" "$P/restore.jsonl" "$(clog c-901 0)"

# the first inputs model-audit.py is tested on too: the two rules stay equal
. "$FX/first-inputs.inc.sh"
first_inputs >"$T_TMP/inputs"; eq "3. nine shared inputs" 9 "$(wc -l <"$T_TMP/inputs")"
while IFS=$'\t' read -r seat text name; do
  rm -f "$P"/*.jsonl; typed "$text" >"$P/one.jsonl"
  want="$P/one.jsonl"; [ "$seat" != - ] || want=""
  eq "3. shared: $name" "$want" "$(clog "${seat/#-/c-900}" 0)"
done <"$T_TMP/inputs"
grep "two restart seeds" "$T_TMP/inputs" | cut -f2 | { read -r t; typed "$t"; } >"$P/one.jsonl"
eq "3. shared: ...and the second seed's c-901 is not found" "" "$(clog c-901 0)"

# --- 4. the agy list, read as the agent user -------------------------------------
. "$T_FEAT/lib/agent-models.inc.sh"
mkdir -p "$T_TMP/bin"
cat >"$T_TMP/bin/agy" <<'EOS'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo 1.5.29 ;;
  models) [ "${T_AS_AGENT:-0}" = 1 ] || { echo "Error: Please sign in to view available models." >&2; exit 1; }
          printf 'gemini-4-neon-high\tGemini 4 Neon (High)\ngemini-4-hydrogen-high\tGemini 4 Hydrogen (High)\n' ;;
esac
EOS
chmod +x "$T_TMP/bin/agy"
spool_agent_exec() { T_AS_AGENT=1 bash -c "$1"; }
out="$(SPOOL_AGENT_USER=t-agent-user AGY_BIN="$T_TMP/bin/agy" spool_agent_models agy 2>/dev/null)"; rc=$?
eq "4. the box user reads the agent user's list (rc 0)" 0 "$rc"
eq "...the ids" "gemini-4-neon-high gemini-4-hydrogen-high" "$(paste -sd' ' <<<"$out")"
SPOOL_AGENT_USER="$(id -un)" AGY_BIN="$T_TMP/bin/agy" spool_agent_models agy >/dev/null 2>&1; rc=$?
eq "4. CONTROL: run as the agent user itself, no hop (the stub's unsigned read: rc 4)" 4 "$rc"
unset -f spool_agent_exec

# --- 5. restore refuses an unlisted model ----------------------------------------
cat >"$T_TMP/bin/agy" <<'EOS'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo 1.5.29 ;;
  models) printf 'gemini-4-hydrogen-high\tGemini 4 Hydrogen (High)\ngemini-4-hydrogen-low\tGemini 4 Hydrogen (Low)\n' ;;
esac
EOS
printf 'env:\n  box:\n    agent_model:\n      default: { agy: "%s" }\n      by_kind: {}\n' gemini-4-neon-high >"$T_TMP/model.yaml"
WD="$T_TMP/wd"; mkdir -p "$WD"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" RESTORE_PRINT=1 AGY_BIN="$T_TMP/bin/agy" bash "$T_SCRIPTS/restore-agy.sh" a-506 "$WD" c-9 hi 2>&1)"; rc=$?
eq "5. restore of a seat whose model the list lacks: refused (rc 1)" 1 "$rc"
has "...the wanted id and the live list" "agy model refused: wanted gemini-4-neon-high, its live list offers: gemini-4-hydrogen-high gemini-4-hydrogen-low." "$out"
has "...the fix" "Fix: sign the agy CLI of the agent user in to the account that offers gemini-4-neon-high" "$out"
hasnt "...nothing started on the CLI default" "--conversation c-9" "$out"
printf 'env:\n  box:\n    agent_model:\n      default: { agy: "%s" }\n      by_kind: {}\n' gemini-4-hydrogen-low >"$T_TMP/model.yaml"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" RESTORE_PRINT=1 AGY_BIN="$T_TMP/bin/agy" bash "$T_SCRIPTS/restore-agy.sh" a-506 "$WD" c-9 hi 2>&1)"; rc=$?
eq "5. CONTROL: a listed model restores (rc 0)" 0 "$rc"
has "...with it on the line" "--model 'gemini-4-hydrogen-low' --conversation c-9" "$out"

# --- 6. the watcher ----------------------------------------------------------------
W="$T_SCRIPTS/model-call-watch.sh"
printf '#!/usr/bin/env bash\necho "$*" >>"%s"\n' "$T_TMP/stops" >"$T_TMP/bin/stop"
printf '#!/usr/bin/env bash\ncat >>"%s"\n' "$T_TMP/alerts" >"$T_TMP/bin/alert"
chmod +x "$T_TMP/bin/stop" "$T_TMP/bin/alert"
n() { [ -s "$T_TMP/$1" ] && wc -l <"$T_TMP/$1" | tr -d ' ' || echo 0; }
watch() {  # SEAT WANT [ENV...]
  local seat="$1" want="$2"; shift 2
  : >"$T_TMP/stops"; : >"$T_TMP/alerts"
  env SPOOL_AGENT_HOME="$H" MODEL_WATCH_STOP_CMD="$T_TMP/bin/stop" SPOOL_MODEL_ALERT_CMD="$T_TMP/bin/alert" \
    MODEL_WATCH_SINCE=0 MODEL_WATCH_WAIT_S=2 MODEL_WATCH_POLL_S=0.2 "$@" bash "$W" "$seat" agy "$want" %9 task-x 2>&1
}
out="$(watch a-136 gemini-4-neon-high)"; rc=$?
eq "6. a seat whose first call ran Hydrogen: stopped (exit 3)" 3 "$rc"
eq "...the stop got its pane and the line" "%9 agy model mismatch: wanted gemini-4-neon-high, got gemini-4-hydrogen-high" "$(cat "$T_TMP/stops")"
has "...model-check.txt holds the line" "agy model mismatch: wanted gemini-4-neon-high, got gemini-4-hydrogen-high" "$(cat "$SPOOL_ROOT/a-136/lifetime/model-check.txt")"
eq "...one journal line" 1 "$(grep -c 'model-call-watch agy model mismatch' "$SPOOL_ROOT/a-136/lifetime/journal.log")"
eq "...one alert" 1 "$(n alerts)"
out="$(watch a-137 gemini-4-neon-high)"; rc=$?
eq "6. CONTROL: a Neon seat passes (exit 0)" 0 "$rc"
eq "...nothing stopped" 0 "$(n stops)"
eq "...no alert" 0 "$(n alerts)"
has "...recorded ok" "ok gemini-4-neon-high" "$(cat "$SPOOL_ROOT/a-137/lifetime/model-check.txt")"
out="$(watch a-999 gemini-4-neon-high)"; rc=$?
eq "6. no call within the bound: exit 4, nothing stopped" "4 0" "$rc $(n stops)"
mkdir -p "$SPOOL_ROOT/a-136/lifetime"; echo gemini-4-neon-high >"$SPOOL_ROOT/a-136/lifetime/model.txt"
out="$(watch a-136 -)"; rc=$?
eq "6. WANT - reads model.txt: the Hydrogen seat is stopped" "3 1" "$rc $(n stops)"
echo cli-default >"$SPOOL_ROOT/a-136/lifetime/model.txt"
out="$(watch a-136 -)"; rc=$?
eq "6. WANT - and cli-default recorded: nothing to check (exit 0)" "0 0" "$rc $(n stops)"
# a resumed session: its old Hydrogen calls, then the new start's Neon call
R="$B/conv-139/.system_generated/logs"; mkdir -p "$R"
{ sed 's/a-136/a-139/g' "$FX/agy-hydrogen.transcript.jsonl"
  sed -n 2p "$FX/agy-neon.transcript.jsonl" | sed 's/2026-12-11T20:50:33Z/2026-12-11T21:00:01Z/'; } >"$R/transcript.jsonl"
out="$(watch a-139 gemini-4-neon-high MODEL_WATCH_SINCE="$(date -d '2026-12-11T21:00:00Z' +%s)")"; rc=$?
eq "6. a resumed log: only the calls after SINCE count (exit 0)" "0 0" "$rc $(n stops)"
out="$(watch a-139 gemini-4-neon-high)"; rc=$?
eq "6. ...CONTROL: from 0 the old Hydrogen call decides (exit 3)" 3 "$rc"

# --- 7. the account hash and the cache ---------------------------------------------
LG="$H/.gemini/antigravity-cli/log"; mkdir -p "$LG"
hash8() { printf '%s' "$1" | sha256sum | cut -c1-8; }
printf 'x applyAuthResult: email=Old@Example.com, tier=a\n' >"$LG/cli-20261211_100000.log"
printf 'x applyAuthResult: email=new@example.com, tier=a\n' >"$LG/cli-20261211_204300.log"
touch -d '2026-12-11 20:00' "$LG/cli-20261211_204300.log"; touch "$LG/cli-20261211_100000.log"
eq "7. the newest START's account, not the newest written log" "$(hash8 new@example.com)" "$(SPOOL_AGENT_HOME="$H" spool_agent_account_hash agy)"
hasnt "7. ...never the address" "example.com" "$(SPOOL_AGENT_HOME="$H" spool_agent_account_hash agy)"
SPOOL_AGENT_HOME="$T_TMP/nohome" spool_agent_account_hash agy >/dev/null; rc=$?
eq "7. no log: rc 4" 4 "$rc"
. "$T_FEAT/lib/agy-fallback.inc.sh"
P="$T_TMP/probe"; mkdir -p "$P"
printf '#!/usr/bin/env bash\necho x >>"%s"; printf "gemini-4-neon-high\\tN\\n"\n' "$T_TMP/mcalls" >"$T_TMP/bin/models"; chmod +x "$T_TMP/bin/models"
mc() { [ -s "$T_TMP/mcalls" ] && wc -l <"$T_TMP/mcalls" | tr -d ' ' || echo 0; }
rd() { SPOOL_AGENT_HOME="$H" SPOOL_AGY_PROBE_DIR="$P" SPOOL_AGY_MODELS_CMD="$T_TMP/bin/models" spool_agy_model_ids >/dev/null; }
rd; rd
eq "7. the list is read once, then reused under the same account" 1 "$(mc)"
eq "7. ...its account is kept beside it" "$(hash8 new@example.com)" "$(cat "$P/agy-models.tsv.account")"
printf 'x applyAuthResult: email=third@example.com\n' >"$LG/cli-20261211_220000.log"
rd
eq "7. another account: the cached list is thrown away and read again" 2 "$(mc)"

t_done
