#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box reports its live model lists to the hub (spec 184 7.1.5,
#          SPL-7284). The token burn cron, which runs every minute on every
#          box, calls do_spl_agent_models_report when it is due; the action
#          hands each vendor with a list (claude, grok, mistral, codex) to
#          `spool agent-models report` with the hub settings of push.env, and
#          skips agy and qwen (exit 4) here: no agy stub. SPL-7545: codex's
#          listed slugs are sent, and a codex cache rewrite with the same
#          ids does not make the report due. Due: no stamp, a CLI changed,
#          a day since the last report, an hour since a failed one. Stub
#          CLIs, a stub spool, fixture homes: no network, no paid call.
#          Red controls: AGENT_MODELS_CRON names a copy of the cron with the
#          call removed: section 4 fails; AGENT_MODELS_FUNC names a copy of
#          the action placed beside it, whose user resolver ignores box.env
#          when spl_box_key is not loaded: section 5 fails (the 26ba6a66c
#          action also fails section 1's stamp-before-sending check).
#          SPL-7447: AGENT_MODELS_FUNC=<origin/master 2aa2c392cd's action>
#          fails section 6 (a grok start that rewrites its cache, same ids,
#          made the report due: sent every 2-4 min) and section 7 (a run
#          that cannot read the desk's keys printed "the hub refused").
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="${AGENT_MODELS_FUNC:-$PROJ_ROOT/src/bash/run/spl-agent-models-report.func.sh}"
CRON="${AGENT_MODELS_CRON:-$PROJ_ROOT/src/bash/scripts/token-burn-collect-cron.sh}"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

H="$T/home" S="$T/state"
mkdir -p "$H/.local/bin" "$H/.grok" "$H/.vibe" "$H/.codex" "$S" "$T/bin" "$T/spool" "$T/keys"
cat >"$H/.local/bin/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "2.1.323 (Claude Code)" ;;
  --help) printf '%s\n' "Options:" "  --model <model>   Model for the session (e.g." "                    'fable', 'opus', or 'sonnet')" "  -n, --name <name>  x" ;;
esac
EOF
printf '#!/usr/bin/env bash\n[[ "$1" == --version ]] && echo "grok 1.0.92"\nexit 0\n' >"$H/.local/bin/grok"
printf '#!/usr/bin/env bash\n[[ "$1" == --version ]] && echo "vibe 2.26.0"\nexit 0\n' >"$H/.local/bin/vibe"
printf '#!/usr/bin/env bash\n[[ "$1" == --version ]] && echo "codex-cli 0.172.0"\nexit 0\n' >"$H/.local/bin/codex"
chmod +x "$H/.local/bin/"*
echo '{"models": {"grok-4.7": {}, "grok-4.6": {}}}' >"$H/.grok/models_cache.json"
echo '{"fetched_at": "t0", "models": [{"slug": "gpt-6-luna", "visibility": "list"}, {"slug": "gpt-reserve", "visibility": "hide"}]}' >"$H/.codex/models_cache.json"
printf '[[models]]\nname = "mistral-large-latest"\nalias = "mistral-large"\n' >"$H/.vibe/config.toml"
# the stub spool logs one line per call: its env, argv and stdin
cat >"$T/bin/spool" <<'EOF'
#!/usr/bin/env bash
cut -f2 "$TOKEN_BURN_STATE_DIR/agent-models.stamp" >>"$STUB_DIR/stamp-seen.log" 2>/dev/null
printf '%s|%s|%s|%s|%s\n' "$SPOOL_HUB_URL" "$SPOOL_BOX_ID" "$SPOOL_TENANT" "$*" "$(tr '\n' ' ')" >>"$STUB_DIR/spool.log"
exit "${STUB_SPOOL_RC:-0}"
EOF
chmod +x "$T/bin/spool"
printf 'SPOOL_ROOT=%s\nSPOOL_KEYS_DIR=%s\nSPOOL_BOX_ID=box-a\nSPOOL_HUB_URL=http://127.0.0.1:9\nSPOOL_TENANT=t1\nSPL_SPOOL=%s\n' \
  "$T/spool" "$T/keys" "$T/bin/spool" >"$S/push.env"

# every run reads the fixture home as the running user, never the box's
ENVS=(-u CLAUDE_BIN -u GROK_BIN -u MISTRAL_BIN -u AGY_BIN -u CODEX_BIN -u DRY_RUN -u AGENT_MODELS_REPORT
  SPOOL_AGENT_USER="$(id -un)" SPOOL_AGENT_HOME="$H" SPOOL_BOX_ENV="$T/no-box.env" STUB_DIR="$T"
  TOKEN_BURN_STATE_DIR="$S" PATH="/usr/bin:/bin")
act() {  # [ENV=...]... -> $T/out, $rc
  rm -f "$T/spool.log"
  env "${ENVS[@]}" "$@" bash -c 'do_log() { echo "$*"; }; source "$1"; do_spl_agent_models_report' _ "$FUNC" >"$T/out" 2>&1
  rc=$?
}
due() { env "${ENVS[@]}" bash -c 'source "$1"; spl_agent_models_report_due "$2"' _ "$FUNC" "$S"; }

bash -n "$FUNC" && bash -n "$CRON" && pass "0. action and cron parse" || fail "0. syntax"

# --- 1. the report: each listed vendor, the hub settings of push.env ---------
act DRY_RUN=0
h="http://127.0.0.1:9|box-a|t1|agent-models report --vendor"
want="$(printf '%s\n' "$h claude --cli-version 2.1.323|fable opus sonnet " "$h grok --cli-version 1.0.92|grok-4.7 grok-4.6 " \
  "$h mistral --cli-version 2.26.0|mistral-large-latest mistral-large " "$h codex --cli-version 0.172.0|gpt-6-luna ")"
[[ $rc -eq 0 && "$(cat "$T/spool.log" 2>/dev/null)" == "$want" ]] &&
  pass "1. claude, grok, mistral, codex reported with vendor, cli version, models and the push.env hub" ||
  fail "1. rc=$rc log=[$(cat "$T/spool.log" 2>/dev/null)] out=[$(cat "$T/out")]"
for v in agy qwen; do
  grep -qx "SKIP $v: no list source (exit 4)" "$T/out" && pass "1. $v skipped (exit 4)" || fail "1. $v: $(cat "$T/out")"
done
[[ "$(cut -f2 "$S/agent-models.stamp")" == ok ]] && pass "1. a sent report writes an ok stamp" || fail "1. stamp: $(cat "$S/agent-models.stamp")"

act
[[ $rc -eq 0 && ! -e "$T/spool.log" ]] && grep -q '^PLAN claude cli=2.1.323: 3 model(s)' "$T/out" &&
  pass "1. the default dry run prints the lists and sends nothing" || fail "1. dry: rc=$rc $(cat "$T/out")"
act DRY_RUN=0 STUB_SPOOL_RC=1
[[ $rc -eq 1 && "$(cut -f2 "$S/agent-models.stamp")" == fail ]] && grep -q '^FAIL grok: report exit 1' "$T/out" &&
  pass "1. a refused report fails the run and stamps fail" || fail "1. refused: rc=$rc $(cat "$T/out")"
rm -f "$T/stamp-seen.log" "$S/agent-models.stamp"; act DRY_RUN=0
[[ "$(sort -u "$T/stamp-seen.log" 2>/dev/null)" == fail && "$(cut -f2 "$S/agent-models.stamp")" == ok ]] &&
  pass "1. a fail stamp is down before sending (a killed run backs off), ok at the end" ||
  fail "1. stamp while sending: [$(cat "$T/stamp-seen.log" 2>/dev/null)]"
rm -f "$S/push.env.bak"; mv "$S/push.env" "$S/push.env.bak"; act DRY_RUN=0; mv "$S/push.env.bak" "$S/push.env"
[[ $rc -ne 0 && ! -e "$T/spool.log" ]] && pass "1. no push.env: refused, nothing sent" || fail "1. no push.env: rc=$rc"

# --- 2. when it is due ----------------------------------------------------------
now=$(date +%s)
stamp() { printf '%s\t%s\t%s\n' "$1" "$2" "$(env "${ENVS[@]}" bash -c 'source "$1"; _agent_models_report_fp' _ "$FUNC")" >"$S/agent-models.stamp"; }
rm -f "$S/agent-models.stamp"; due && pass "2. no stamp: due" || fail "2. no stamp: not due"
stamp "$now" ok; due && fail "2. a fresh ok report: due" || pass "2. a fresh ok report: not due"
stamp $((now - 86400)) ok; due && pass "2. a day-old report: due" || fail "2. a day-old report: not due"
stamp $((now - 600)) fail; due && fail "2. a failed report 10 min ago: due" || pass "2. a failed report 10 min ago: not due"
stamp $((now - 3600)) fail; due && pass "2. a failed report an hour ago: due" || fail "2. failed 1 h: not due"
stamp "$now" ok; touch -d '+1 minute' "$H/.local/bin/claude"
due && pass "2. a CLI update (the binary changed): due" || fail "2. CLI update: not due"
stamp "$now" ok; mv "$H/.local/bin/grok" "$H/.local/bin/grok-1.0.93"; ln -s grok-1.0.93 "$H/.local/bin/grok"
due && pass "2. a CLI update (the link moved): due" || fail "2. link moved: not due"

# --- 3. never a paid call: only --version and --help reach a CLI -------------
body="$(sed -n '/^do_spl_agent_models_report() {/,/^}/p' "$FUNC")"
! grep -qE 'curl|grok models|agy models' <<<"$body" && pass "3. the action names no curl and no list command" || fail "3. paid-call risk in the action"

# --- 4. the hook: the token burn cron sends the report when due --------------
rm -f "$S/agent-models.stamp" "$T/spool.log"
cron() {
  env "${ENVS[@]}" TOKEN_BURN_ALLOW_WORKTREE=1 TOKEN_BURN_TICKS=1 TOKEN_BURN_PUSH=0 TOKEN_BURN_HOMES="$T/empty" \
    TOKEN_BURN_LIVE_CMD=true SPOOL_ROOT="$T/spool" "$@" bash "$CRON" 2>&1
}
out="$(cron)"; rc=$?
n="$(grep -c 'agent-models report --vendor' "$T/spool.log" 2>/dev/null)"
[[ $rc -eq 0 && "$n" == 4 ]] && grep -q 'agent-models report rc=0' <<<"$out" &&
  pass "4. the cron reports claude, grok, mistral, codex when due (4 calls)" || fail "4. cron: rc=$rc calls=${n:-0} $out"
rm -f "$T/spool.log"; out="$(cron)"
[[ ! -e "$T/spool.log" ]] && pass "4. the next minute it is not due: no call" || fail "4. reported again: $(cat "$T/spool.log")"
rm -f "$S/agent-models.stamp"; out="$(cron AGENT_MODELS_REPORT=0)"
[[ ! -e "$T/spool.log" ]] && pass "4. AGENT_MODELS_REPORT=0: no call" || fail "4. off still reported"

# --- 5. the cron and ./run name the same agent user (R7 W1) ------------------
# No SPOOL_AGENT_USER, no SPOOL_AGENT_HOME: box.env names another user than the
# running one. ./run has spl_box_key loaded (the stamp side); the cron sources
# only the func file (the due side). Both must read box.env's user.
other=root; [[ "$(id -un)" == root ]] && other=nobody
printf 'SPOOL_AGENT_USER=%s\n' "$other" >"$T/box.env"
E5=(-u SPOOL_AGENT_USER -u SPOOL_AGENT_HOME -u CLAUDE_BIN -u GROK_BIN -u MISTRAL_BIN
  SPOOL_TEST=1 SPOOL_BOX_ENV="$T/box.env" PATH="/usr/bin:/bin")
CNF="$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh"
u="$(env "${E5[@]}" bash -c 'source "$1"; _agent_models_report_user' _ "$FUNC")"
[[ "$u" == "$other" ]] && pass "5. cron context (no spl_box_key loaded): box.env's user $other" ||
  fail "5. cron context read user '$u', box.env says $other"
fp_run="$(env "${E5[@]}" bash -c 'source "$1"; source "$2"; _agent_models_report_fp' _ "$CNF" "$FUNC")"
printf '%s\tok\t%s\n' "$(date +%s)" "$fp_run" >"$S/agent-models.stamp"
env "${E5[@]}" bash -c 'source "$1"; spl_agent_models_report_due "$2"' _ "$FUNC" "$S" &&
  fail "5. a fresh ok stamp written under ./run is due in the cron context (due every minute)" ||
  pass "5. a fresh ok stamp written under ./run is not due in the cron context"

# --- 6. a grok start rewrites its cache: due only when the ids change --------
stamp "$now" ok
echo '{"fetched_at": "2026-12-07T17:23:14Z", "models": {"grok-4.7": {"info": 1}, "grok-4.6": {}}}' >"$H/.grok/models_cache.json"
touch -d '+2 minutes' "$H/.grok/models_cache.json"
due && fail "6. grok rewrote its cache with the same ids (a seat start): due (reported every few minutes)" ||
  pass "6. grok rewrote its cache with the same ids (a seat start): not due"
echo '{"models": {"grok-4.8": {}, "grok-4.7": {}, "grok-4.6": {}}}' >"$H/.grok/models_cache.json"
due && pass "6. grok's cache names a new model: due" || fail "6. a new grok model: not due"
stamp "$now" ok
echo '{"fetched_at": "t1", "etag": "W/new", "models": [{"slug": "gpt-6-luna", "visibility": "list", "priority": 2}, {"slug": "gpt-reserve", "visibility": "hide"}]}' >"$H/.codex/models_cache.json"
touch -d '+2 minutes' "$H/.codex/models_cache.json"
due && fail "6. codex rewrote its cache with the same listed ids: due" || pass "6. codex rewrote its cache with the same listed ids: not due"
echo '{"models": [{"slug": "gpt-7-new", "visibility": "list"}, {"slug": "gpt-6-luna", "visibility": "list"}]}' >"$H/.codex/models_cache.json"
due && pass "6. codex's cache lists a new model: due" || fail "6. a new codex model: not due"

# --- 7. a run that cannot read the desk's keys says so, sends nothing --------
chmod 000 "$T/keys"
if [[ -r "$T/keys" ]]; then
  pass "7. SKIP: the running user reads a 000 dir (root)"
else
  act DRY_RUN=0
  [[ $rc -eq 1 && ! -e "$T/spool.log" ]] && grep -q "^FAIL grok: $(id -un) cannot read the desk's keys or run its spool binary (push.env; owner $(id -un))" "$T/out" &&
    ! grep -q 'hub refused' "$T/out" &&
    pass "7. unreadable desk keys: FAIL names the user and the keys' owner, not \"the hub refused\"; nothing sent" ||
    fail "7. unreadable keys: rc=$rc log=[$(cat "$T/spool.log" 2>/dev/null)] out=[$(cat "$T/out")]"
fi
chmod 700 "$T/keys"

echo
[[ $fails -eq 0 ]] && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
