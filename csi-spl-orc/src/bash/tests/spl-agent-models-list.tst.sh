#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spool_agent_models (spec 184 row A1, contract 7.1.6) reads each
#          CLI's live list from stub CLIs and fixture homes: claude's --help
#          aliases, grok's models cache, vibe's [[models]] names and aliases,
#          column 1 of `agy models` (SPL-7375; a failed or stalled agy read
#          exits 4), the listed slugs of codex's models cache (SPL-7545: a
#          "hide" model is left out). qwen and a vendor with no source exit 4, an unknown
#          vendor exits 2, "cli=<version>" goes to stderr. The read never
#          writes the cnf or the home and never runs `grok models`. A model
#          added to the stub's output is in the list (red control: plant a
#          reader that drops it). The hub report (7.1.5) is off unless its env
#          is set, and is handed to a stub `spool agent-models report` verb
#          (row H3): no curl, no SPOOL_AGENT_MODELS_HUB_TOKEN. No network.
#          AGENT_MODELS_LIB (optional) - the library under test, default the
#          tree's (a planted copy for the red control).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
LIB="${AGENT_MODELS_LIB:-$PROJ_ROOT/src/bash/features/spawn-agents/lib/agent-models.inc.sh}"
FUNC="$PROJ_ROOT/src/bash/run/spl-agent-models-list.func.sh"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: no jq"; exit 1; }

H="$T/home"
mkdir -p "$H/.local/bin" "$H/.grok" "$H/.vibe" "$H/.codex" "$T/empty"
cat >"$H/.local/bin/claude" <<'EOF'
#!/usr/bin/env bash
echo "claude $*" >>"$STUB_LOG"
case "$1" in
  --version) echo "2.1.323 (Claude Code)" ;;
  --help) cat <<'HELP'
Options:
  --mcp-config <configs...>             Load MCP servers from JSON files or
                                        strings (space-separated)
  --model <model>                       Model for the current session. Provide
                                        an alias for the latest model (e.g.
                                        'fable', 'opus', or 'sonnet') or a
                                        model's full name.
  -n, --name <name>                     Set a display name (e.g. 'x')
HELP
  ;;
esac
EOF
cat >"$H/.local/bin/grok" <<'EOF'
#!/usr/bin/env bash
echo "grok $*" >>"$STUB_LOG"
[[ "$1" == --version ]] && echo "grok 1.0.92 (b06756fd6256) [stable]"
exit 0
EOF
cat >"$H/.local/bin/vibe" <<'EOF'
#!/usr/bin/env bash
echo "vibe $*" >>"$STUB_LOG"
[[ "$1" == --version ]] && echo "vibe 2.26.0"
exit 0
EOF
cat >"$H/.local/bin/agy" <<'EOF'
#!/usr/bin/env bash
echo "agy $*" >>"$STUB_LOG"
case "$1" in
  --version) echo "1.5.25" ;;
  models)
    echo "Fetching available models..." >&2
    [[ -n "${STUB_AGY_SLEEP:-}" ]] && sleep "$STUB_AGY_SLEEP"
    [[ -n "${STUB_AGY_RC:-}" ]] && exit "$STUB_AGY_RC"
    printf 'gemini-4-neon-high\tGemini 4 Neon (High)\n'
    printf 'claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n'
    printf 'bad id; rm\tBad\n'
    [[ -n "${STUB_AGY_EXTRA:-}" ]] && printf '%s\tNew\n' "$STUB_AGY_EXTRA"
    printf 'gpt-oss-120b-medium\tGPT-OSS 120B (Medium)\n' ;;
esac
exit 0
EOF
cat >"$H/.local/bin/codex" <<'EOF2'
#!/usr/bin/env bash
echo "codex $*" >>"$STUB_LOG"
[[ "$1" == --version ]] && echo "codex-cli 0.172.0"
exit 0
EOF2
chmod +x "$H/.local/bin/"*
cat >"$H/.codex/models_cache.json" <<'EOF2'
{"client_version": "0.172.0", "etag": "W/x", "fetched_at": "2026-12-09T02:07:00Z",
 "models": [{"slug": "gpt-reserve", "visibility": "hide"}, {"slug": "gpt-6-luna", "visibility": "list"},
            {"slug": "gpt-5.6-terra", "visibility": "hide"}, {"slug": "gpt-5.6-luna", "visibility": "list"},
            {"slug": "bad slug; rm", "visibility": "list"}, {"slug": "codex-auto-review", "visibility": "hide"}]}
EOF2
cat >"$H/.grok/models_cache.json" <<'EOF'
{"fetched_at": "2026-11-21T13:30:13Z", "grok_version": "1.0.92",
 "models": {"grok-4.7": {"info": {}}, "grok-4.7-build-fast": {"info": {}},
            "grok-4.6": {"info": {}}, "grok-4.5": {"info": {}}}}
EOF
cat >"$H/.vibe/config.toml" <<'EOF'
active_model = "mistral-large"

[[models]]
name = "mistral-large-latest"
provider = "mistral"
alias = "mistral-large"

[[models]]
name = "mistral-vibe-cli-latest"
alias = "mistral-medium-3.5"

[[mcp_servers]]
name = "spool-prd"
EOF

# lm VENDOR [ENV=...]... -> $T/out (stdout), $T/err (stderr), $rc
lm() {
  local v="$1"; shift
  : >"$T/calls.log"
  env -u CLAUDE_BIN -u GROK_BIN -u MISTRAL_BIN -u AGY_BIN -u CODEX_BIN -u SPOOL_AGENT_USER \
    SPOOL_AGENT_HOME="$H" STUB_LOG="$T/calls.log" PATH="$T/empty:/usr/bin:/bin" "$@" \
    bash -c 'source "$1"; spool_agent_models "$2"' _ "$LIB" "$v" >"$T/out" 2>"$T/err"
  rc=$?
}
expect() {  # label vendor expected-lines...
  local label="$1" v="$2"; shift 2
  lm "$v" ${LM_ENV:+"$LM_ENV"}
  if [[ $rc -eq 0 && "$(cat "$T/out")" == "$(printf '%s\n' "$@")" ]]; then pass "$label"
  else fail "$label: rc=$rc out=[$(tr '\n' ' ' <"$T/out")] err=[$(cat "$T/err")]"; fi
}

bash -n "$LIB" && bash -n "$FUNC" && pass "0. library and action parse" || fail "0. syntax"
cnf_before="$(sha256sum "$CNF" 2>/dev/null)"
home_before="$(cd "$H" && find . -type f -exec sha256sum {} + | sort)"

# --- 1. the live list per vendor ---------------------------------------------
expect "1. claude: the --help aliases of --model" claude fable opus sonnet
grep -qx 'cli=2.1.323' "$T/err" && pass "1. claude: cli=<version> on stderr" || fail "1. claude cli: $(cat "$T/err")"
expect "1. grok: the keys of the CLI's models cache" grok grok-4.7 grok-4.7-build-fast grok-4.6 grok-4.5
grep -qx 'cli=1.0.92' "$T/err" && pass "1. grok: cli=<version> on stderr" || fail "1. grok cli: $(cat "$T/err")"
expect "1. mistral: [[models]] names and aliases, no mcp server" mistral \
  mistral-large-latest mistral-large mistral-vibe-cli-latest mistral-medium-3.5
grep -qx 'cli=2.26.0' "$T/err" && pass "1. mistral: cli=<version> on stderr" || fail "1. mistral cli: $(cat "$T/err")"
expect "1. agy: column 1 of \`agy models\`, a bad id dropped" agy \
  gemini-4-neon-high claude-sonnet-5-5-high gpt-oss-120b-medium
grep -qx 'cli=1.5.25' "$T/err" && pass "1. agy: cli=<version> on stderr" || fail "1. agy cli: $(cat "$T/err")"
expect "1. codex: the listed slugs of its models cache, hidden and bad ones dropped" codex gpt-6-luna gpt-5.6-luna
grep -qx 'cli=0.172.0' "$T/err" && pass "1. codex: cli=<version> on stderr" || fail "1. codex cli: $(cat "$T/err")"

# --- 2. the done test: a model added to the stub's output is in the list ------
jq '.models["grok-9-new"] = {"info": {}}' "$H/.grok/models_cache.json" >"$T/c.json" && cp "$T/c.json" "$H/.grok/models_cache.json"
expect "2. grok: a model added to the cache is listed" grok grok-4.7 grok-4.7-build-fast grok-4.6 grok-4.5 grok-9-new
printf '\n[[models]]\nname = "devstral-new"\n' >>"$H/.vibe/config.toml"
expect "2. mistral: a model added to config.toml is listed" mistral \
  mistral-large-latest mistral-large mistral-vibe-cli-latest mistral-medium-3.5 devstral-new
sed -i "s/'sonnet')/'sonnet', or 'haiku')/" "$H/.local/bin/claude"
expect "2. claude: an alias added to --help is listed" claude fable opus sonnet haiku
LM_ENV=STUB_AGY_EXTRA=gemini-9-new expect "2. agy: a model added to \`agy models\` is listed" agy \
  gemini-4-neon-high claude-sonnet-5-5-high gemini-9-new gpt-oss-120b-medium
jq '.models += [{"slug": "gpt-7-new", "visibility": "list"}]' "$H/.codex/models_cache.json" >"$T/c.json" && cp "$T/c.json" "$H/.codex/models_cache.json"
expect "2. codex: a listed model added to the cache is listed" codex gpt-6-luna gpt-5.6-luna gpt-7-new
home_before="$(cd "$H" && find . -type f -exec sha256sum {} + | sort)"

# --- 3. no source, unknown vendor ---------------------------------------------
lm qwen; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. qwen: no list source, exit 4" || fail "3. qwen: rc=$rc"
lm agy STUB_AGY_RC=1; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. agy: a failed \`agy models\` exits 4" || fail "3. agy failed read: rc=$rc"
lm agy STUB_AGY_SLEEP=5 SPOOL_AGENT_MODELS_AGY_TIMEOUT_S=1; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. agy: a stalled read ends at the timeout, exit 4" || fail "3. agy stalled: rc=$rc"
lm agy SPOOL_AGENT_HOME="$T/empty"; [[ $rc -eq 4 ]] && pass "3. agy not installed: exit 4" || fail "3. agy absent: rc=$rc"
mkdir -p "$T/h3/.local/bin" && cp "$H/.local/bin/codex" "$T/h3/.local/bin/"
lm codex SPOOL_AGENT_HOME="$T/h3"; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. codex with no cache: exit 4" || fail "3. codex no cache: rc=$rc"
mkdir -p "$T/h3/.codex" && echo '{"models": [' >"$T/h3/.codex/models_cache.json"
lm codex SPOOL_AGENT_HOME="$T/h3"; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. codex with a broken cache: exit 4" || fail "3. codex broken: rc=$rc"
lm codex SPOOL_AGENT_HOME="$T/empty"; [[ $rc -eq 4 ]] && pass "3. codex not installed: exit 4" || fail "3. codex absent: rc=$rc"
lm gemini; [[ $rc -eq 2 && ! -s "$T/out" ]] && pass "3. unknown vendor: exit 2" || fail "3. unknown: rc=$rc"
lm ""; [[ $rc -eq 2 ]] && pass "3. empty vendor: exit 2" || fail "3. empty vendor: rc=$rc"
lm claude SPOOL_AGENT_HOME="$T/empty"; [[ $rc -eq 4 ]] && pass "3. claude not installed: exit 4" || fail "3. claude absent: rc=$rc"
mkdir -p "$T/h2/.local/bin" && cp "$H/.local/bin/grok" "$H/.local/bin/vibe" "$T/h2/.local/bin/"
lm grok SPOOL_AGENT_HOME="$T/h2"; [[ $rc -eq 4 ]] && pass "3. grok with no cache: exit 4" || fail "3. grok no cache: rc=$rc"
mkdir -p "$T/h2/.vibe" && echo 'models = [' >"$T/h2/.vibe/config.toml"
lm mistral SPOOL_AGENT_HOME="$T/h2"; [[ $rc -eq 4 ]] && pass "3. mistral with a broken config: exit 4" || fail "3. mistral broken: rc=$rc"
mkdir -p "$T/h2/.grok" && echo '{"models": {"bad name; rm": {}}}' >"$T/h2/.grok/models_cache.json"
lm grok SPOOL_AGENT_HOME="$T/h2"; [[ $rc -eq 4 && ! -s "$T/out" ]] && pass "3. a model failing the 7.1.2 syntax is dropped" || fail "3. bad syntax: rc=$rc $(cat "$T/out")"

# --- 4. never a paid call, never a write --------------------------------------
lm grok
others="$(grep -E '^grok' "$T/calls.log" | grep -vx 'grok --version')"
[[ -z "$others" ]] && pass "4. grok: only --version run, never \`grok models\`" || fail "4. grok was run with more than --version: $others"
lm agy
others="$(grep -E '^agy' "$T/calls.log" | grep -vxE 'agy (--version|models)')"
[[ -z "$others" ]] && pass "4. agy: only --version and the list command run" || fail "4. agy was run with more: $others"
lm codex
others="$(grep -E '^codex' "$T/calls.log" | grep -vx 'codex --version')"
[[ -z "$others" ]] && pass "4. codex: only --version run" || fail "4. codex was run with more than --version: $others"
[[ "$(sha256sum "$CNF" 2>/dev/null)" == "$cnf_before" ]] && pass "4. the cnf is unchanged" || fail "4. the cnf changed"
[[ "$(cd "$H" && find . -type f -exec sha256sum {} + | sort)" == "$home_before" ]] && pass "4. the agent home is unchanged" || fail "4. the home changed"

# --- 5. the action: a dry print ------------------------------------------------
env SPOOL_AGENT_HOME="$H" STUB_LOG="$T/calls.log" PATH="$T/empty:/usr/bin:/bin" PROJ_PATH="$PROJ_ROOT" \
  bash -c 'source "$1"; do_spl_agent_models_list' _ "$FUNC" >"$T/out" 2>&1; rc=$?
if [[ $rc -eq 0 ]] && grep -qx 'grok cli=1.0.92' "$T/out" && grep -qx '  grok-9-new' "$T/out" \
  && grep -qx 'agy cli=1.5.25' "$T/out" && grep -qx '  gpt-oss-120b-medium' "$T/out" \
  && grep -qx 'codex cli=0.172.0' "$T/out" && grep -qx '  gpt-7-new' "$T/out" \
  && grep -qx 'qwen no list source (exit 4)' "$T/out" && grep -qx '  devstral-new' "$T/out"; then
  pass "5. do_spl_agent_models_list prints every vendor"
else fail "5. action: rc=$rc $(cat "$T/out")"; fi
env AGENT_MODELS_VENDOR=qwen SPOOL_AGENT_HOME="$H" PROJ_PATH="$PROJ_ROOT" \
  bash -c 'source "$1"; do_spl_agent_models_list' _ "$FUNC" >"$T/out" 2>&1; rc=$?
[[ $rc -eq 4 ]] && pass "5. one vendor: the action exits with its code" || fail "5. one vendor: rc=$rc $(cat "$T/out")"

# --- 6. the hub report: off by default, handed to the spool verb (row H3) -----
# A stub spool first on PATH logs its argv and stdin and exits STUB_SPOOL_RC;
# a stub curl logs any call: the report never runs curl.
mkdir -p "$T/bin"
cat >"$T/bin/spool" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_DIR/spool-argv.log"
cat >>"$STUB_DIR/spool-stdin.log"
exit "${STUB_SPOOL_RC:-0}"
EOF
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$STUB_DIR/curl-argv.log"\nexit 0\n' >"$T/bin/curl"
chmod +x "$T/bin/spool" "$T/bin/curl"
rep() {  # vendor [ENV=...]...
  local v="$1"; shift
  rm -f "$T/spool-argv.log" "$T/spool-stdin.log"
  printf 'grok-4.7\nbad name\ngrok-4.6\n' | env -u SPOOL_HUB_URL -u SPOOL_BIN -u SPOOL_AGENT_MODELS_HUB_TOKEN \
    STUB_DIR="$T" PATH="$T/bin:$PATH" "$@" \
    bash -c 'source "$1"; spool_agent_models_report "$2" 1.0.92' _ "$LIB" "$v"
  rc=$?
}
ON=(SPOOL_HUB_URL=http://127.0.0.1:9 SPOOL_BOX_ID=box-a SPOOL_TENANT=t1)
rep grok SPOOL_BOX_ID=box-a SPOOL_TENANT=t1
[[ $rc -eq 3 && ! -e "$T/spool-argv.log" ]] && pass "6. report off with no hub url: exit 3, no call" || fail "6. off: rc=$rc"
for unset_var in SPOOL_BOX_ID SPOOL_TENANT; do
  rep grok "${ON[@]/$unset_var=*/$unset_var=}"
  [[ $rc -eq 3 && ! -e "$T/spool-argv.log" ]] && pass "6. report off with $unset_var empty: exit 3, no call" || fail "6. $unset_var empty: rc=$rc"
done
rep grok "${ON[@]}"
if [[ $rc -eq 0 && "$(cat "$T/spool-argv.log" 2>/dev/null)" == "agent-models report --vendor grok --cli-version 1.0.92" ]] &&
    [[ "$(cat "$T/spool-stdin.log")" == $'grok-4.7\ngrok-4.6' ]]; then
  pass "6. report: the verb gets the vendor, the cli version and the models in order"
else fail "6. report: rc=$rc argv=$(cat "$T/spool-argv.log" 2>/dev/null) stdin=$(cat "$T/spool-stdin.log" 2>/dev/null)"; fi
for code in 3:3 1:1 2:1; do
  rep grok "${ON[@]}" STUB_SPOOL_RC="${code%:*}"
  [[ $rc -eq ${code#*:} ]] && pass "6. the verb's exit ${code%:*} -> exit ${code#*:}" || fail "6. verb exit ${code%:*}: rc=$rc"
done
rep grok "${ON[@]/SPOOL_BOX_ID=box-a/SPOOL_BOX_ID=../x}"
[[ $rc -eq 1 && ! -e "$T/spool-argv.log" ]] && pass "6. a bad box id is refused before any call" || fail "6. bad box: rc=$rc"
[[ ! -e "$T/curl-argv.log" ]] && pass "6. the report never runs curl" || fail "6. curl ran: $(cat "$T/curl-argv.log")"
body="$(sed -n '/^spool_agent_models_report() {/,/^}/p' "$LIB")"
if [[ -n "$body" ]] && ! grep -qE 'curl|SPOOL_AGENT_MODELS_HUB_TOKEN' <<<"$body"; then
  pass "6. the report reads no SPOOL_AGENT_MODELS_HUB_TOKEN and names no curl"
else fail "6. the report still names curl or SPOOL_AGENT_MODELS_HUB_TOKEN"; fi

# --- 7. traditional awk (no {1,80} intervals, e.g. mawk 1.3.4 20200120) ------
mkdir -p "$T/trad-awk"
# The lib must run under an awk with NO {n} intervals (SPL-8290). gawk
# matches intervals in every mode (5.3.2 on the CI runner, --traditional and
# --posix too), so it never stands in; mawk drops them under --traditional
# (1.3.4 20250131, 20260129) or by default (1.3.4 20200120). A candidate must
# match a plain regex (an awk that errors is no pick) and must NOT match {10}.
trad_awk=""
for cand in awk mawk nawk original-awk; do
  bin="$(command -v "$cand" 2>/dev/null)" || continue
  for opt in --traditional ""; do
    [ -n "$(printf 'ab\n' | "$bin" $opt '/^ab$/' 2>/dev/null)" ] || continue
    [ -z "$(printf '0123456789\n' | "$bin" $opt '/^[0-9]{10}$/' 2>/dev/null)" ] || continue
    trad_awk="$bin${opt:+ $opt}"; break 2
  done
done
if [ -z "$trad_awk" ]; then
  echo "SKIP: 7. no interval-free awk here (tried awk mawk nawk original-awk, with and without --traditional): the lib is not exercised without {n}"
else
printf '#!/bin/sh\nexec %s "$@"\n' "$trad_awk" >"$T/trad-awk/awk"
chmod +x "$T/trad-awk/awk"
echo "INFO: 7. interval-free awk: $trad_awk"
if [ -n "$(printf '0123456789\n' | "$T/trad-awk/awk" '/^[0-9]{10}$/' 2>/dev/null)" ]; then
  fail "7. trad-awk wrapper ($trad_awk) still matches {10} intervals"
fi
out="$(env -u CLAUDE_BIN -u GROK_BIN -u MISTRAL_BIN -u AGY_BIN -u CODEX_BIN -u SPOOL_AGENT_USER \
  SPOOL_AGENT_HOME="$H" STUB_LOG="$T/calls.log" PATH="$T/trad-awk:$T/empty:/usr/bin:/bin" \
  bash -c 'source "$1"; spool_agent_models agy' _ "$LIB" 2>"$T/err7")"; rc=$?
if [[ $rc -eq 0 && "$out" == "$(printf '%s\n' gemini-4-neon-high claude-sonnet-5-5-high gpt-oss-120b-medium)" ]]; then
  pass "7. traditional awk keeps valid agy models"
else
  fail "7. traditional awk agy models: rc=$rc out=[$out] err=[$(cat "$T/err7")]"
fi
m80="$(printf 'a%.0s' {1..80})"
m81="$(printf 'a%.0s' {1..81})"
clean_out="$(printf '%s\n%s\n%s\n' "$m80" "$m81" "bad model" | PATH="$T/trad-awk:$T/empty:/usr/bin:/bin" \
  bash -c 'source "$1"; _agent_models_clean' _ "$LIB")"
if [[ "$clean_out" == "$m80" ]]; then
  pass "7. traditional awk keeps 80-char model and drops 81-char and invalid models"
else
  fail "7. traditional awk 80/81 boundary: got=[$clean_out]"
fi
fi

echo
[[ $fails -eq 0 ]] && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
