#!/usr/bin/env bash
# agent-models.inc.sh — the live list of models each agent CLI offers, read at
# call time (spec 184 row A1, contract 7.1.6; owner Q3 "liv"). Sourced, not
# executed.
#
#   spool_agent_models VENDOR
#       prints the models the installed CLI offers, one per line; the CLI
#       version on stderr as "cli=<version>". Exit 0 with a list, 4 when the
#       vendor has no list source or the read failed (the caller then skips
#       the live check), 2 for an unknown vendor. Never a paid call, never
#       writes the cnf or the agent's home: it reads files, --help and agy's
#       free list command only.
#   spool_agent_models_report VENDOR CLI_VERSION   (models on stdin)
#       hands the reading to `spool agent-models report --vendor V
#       --cli-version X` (spec 184 row H3), which sends the PUT of contract
#       7.1.5 on the box's own upload token: no other bearer is read here.
#       OFF unless SPOOL_HUB_URL, SPOOL_BOX_ID and SPOOL_TENANT are all set.
#       Exit 0 sent, 3 off (unset, or the hub has no such route: 404 / 405),
#       1 the hub refused or did not answer: the verb's own codes, passed
#       through. SPOOL_BIN names the spool binary (default `spool` on PATH).
#
# Sources, measured on this box 2026-11-21 (no list command run):
#   claude  the aliases its --help names for --model, "(e.g. 'fable', 'opus',
#           or 'sonnet')" on 2.1.323; a full model name is not listable and
#           passes on syntax alone (G8)
#   grok    the CLI's own cache <agent home>/.grok/models_cache.json, the keys
#           of "models" (1.0.92); `grok models` is not run until row M0 proves
#           it makes no paid call
#   mistral the [[models]] name and alias of <agent home>/.vibe/config.toml
#           (vibe 2.26.0); [[mcp_servers]] names are not models
#   agy     column 1 (the id `--model` takes) of `agy models`, which prints
#           "<id> TAB <display name>" (spec 184 10.1 item 1; re-measured on
#           1.5.25, 2026-12-06, SPL-7375: n=3 runs, rc 0, ~1.9 s each, stdin
#           /dev/null, no prompt; agy's quota read before and after was the
#           same in both pools: a list call, not a model call). Bounded by
#           SPOOL_AGENT_MODELS_AGY_TIMEOUT_S (default 20): a stalled read
#           ends as exit 4 and never holds a spawn
#   codex   the CLI's own cache <agent home>/.codex/models_cache.json: the
#           "slug" (the id --model takes) of each model whose "visibility"
#           is "list", the ones codex's own /model picker offers; "hide"
#           ones (internal reviewers, reserves) are left out (codex 0.172.0,
#           2026-12-09, SPL-7545: 5 models, 2 listed). No codex command but
#           --version is run
#   qwen    no free list source (row M0): exit 4
#
# Env: SPOOL_AGENT_HOME (default the home of SPOOL_AGENT_USER, else $HOME);
# CLAUDE_BIN GROK_BIN MISTRAL_BIN AGY_BIN CODEX_BIN (default <agent home>/.local/bin/<cli> when
# it exists, else the bare name), as spool_resolve_bins in spool-env.inc.sh.

# A model as contract 7.1.2 allows it on a command line,
# ^[A-Za-z0-9._:/-]{1,80}$; anything else a CLI prints is dropped, never
# passed on (_agent_models_clean).

_agent_models_home() {
  if [ -n "${SPOOL_AGENT_HOME:-}" ]; then printf '%s' "$SPOOL_AGENT_HOME"; return 0; fi
  local h=""
  [ -n "${SPOOL_AGENT_USER:-}" ] && h="$(getent passwd "$SPOOL_AGENT_USER" 2>/dev/null | cut -d: -f6)"
  printf '%s' "${h:-$HOME}"
}

# _agent_models_bin VAR CLI -> the CLI's path: $VAR, else <home>/.local/bin/CLI
# when executable, else the bare name; exit 4 when it does not resolve.
_agent_models_bin() {
  local var="$1" cli="$2" home b
  home="$(_agent_models_home)"
  b="${!var:-}"
  if [ -z "$b" ]; then
    if [ -x "$home/.local/bin/$cli" ]; then b="$home/.local/bin/$cli"; else b="$cli"; fi
  fi
  command -v "$b" >/dev/null 2>&1 || return 4
  printf '%s' "$b"
}

# _agent_models_version BIN -> the first x.y.z its --version prints.
_agent_models_version() {
  "$1" --version 2>/dev/null </dev/null | awk 'match($0, /[0-9]+\.[0-9]+\.[0-9]+/) { print substr($0, RSTART, RLENGTH); exit }'
}

# _agent_models_clean: stdin lines -> the syntax-valid ones, first seen first.
# Contract 7.1.2's regex is spelled without its {1,80}: an old mawk (1.3.4
# 20200120) has no regex intervals and matched no model at all (SPL-8000).
_agent_models_clean() {
  awk '{ sub(/\r$/, "") } length($0) <= 80 && $0 ~ /^[A-Za-z0-9._:\/-]+$/ && !seen[$0]++'
}

_agent_models_claude() {
  local bin
  bin="$(_agent_models_bin CLAUDE_BIN claude)" || return 4
  "$bin" --help 2>/dev/null </dev/null | awk '
    /^ +--model[ ,]/ { on = 1; text = $0; next }
    on && /^ +-/ { on = 0 }
    on { text = text " " $0 }
    END {
      if (!match(text, /\(e\.g\.[^)]*\)/)) exit
      s = substr(text, RSTART, RLENGTH)
      while (match(s, /\047[^\047]+\047/)) { print substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) }
    }'
  echo "cli=$(_agent_models_version "$bin")" >&2
}

_agent_models_grok() {
  local bin cache
  bin="$(_agent_models_bin GROK_BIN grok)" || return 4
  cache="$(_agent_models_home)/.grok/models_cache.json"
  [ -r "$cache" ] || return 4
  jq -r '.models | if type == "object" then keys_unsorted[] else empty end' "$cache" 2>/dev/null || return 4
  echo "cli=$(_agent_models_version "$bin")" >&2
}

_agent_models_mistral() {
  local bin conf
  bin="$(_agent_models_bin MISTRAL_BIN vibe)" || return 4
  conf="$(_agent_models_home)/.vibe/config.toml"
  [ -r "$conf" ] || return 4
  python3 -I -c '
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    models = tomllib.load(f).get("models", [])
for m in models if isinstance(models, list) else []:
    for k in ("name", "alias"):
        if isinstance(m, dict) and isinstance(m.get(k), str):
            print(m[k])
' "$conf" 2>/dev/null || return 4
  echo "cli=$(_agent_models_version "$bin")" >&2
}

_agent_models_agy() {
  local bin t="${SPOOL_AGENT_MODELS_AGY_TIMEOUT_S:-20}" out
  bin="$(_agent_models_bin AGY_BIN agy)" || return 4
  [[ "$t" =~ ^[0-9]+$ ]] && ((t >= 1)) || t=20
  # The list is the signed-in account's (SPL-7759): read it as the agent
  # user, whose login the seats use. The box user's agy is not signed in
  # ("Please sign in", rc 1), so a read as the caller was always unread and
  # every spawn skipped the check.
  if [ -n "${SPOOL_AGENT_USER:-}" ] && [ "$SPOOL_AGENT_USER" != "$(id -un)" ] && declare -F spool_agent_exec >/dev/null; then
    out="$(spool_agent_exec "timeout -k 5 $t $(printf '%q' "$bin") models </dev/null 2>/dev/null")" || return 4
  else
    out="$(timeout -k 5 "$t" "$bin" models </dev/null 2>/dev/null)" || return 4
  fi
  awk -F'\t' 'NF >= 2 { print $1 }' <<<"$out"
  echo "cli=$(_agent_models_version "$bin")" >&2
}

_agent_models_codex() {
  local bin cache
  bin="$(_agent_models_bin CODEX_BIN codex)" || return 4
  cache="$(_agent_models_home)/.codex/models_cache.json"
  [ -r "$cache" ] || return 4
  jq -r '.models | if type == "array" then .[] | select(type == "object" and .visibility == "list") | .slug | strings else empty end' \
    "$cache" 2>/dev/null || return 4
  echo "cli=$(_agent_models_version "$bin")" >&2
}

spool_agent_models() {
  local vendor="${1:-}" out
  case "$vendor" in
    claude | grok | mistral | agy | codex) ;;
    qwen) return 4 ;;
    *) echo "spool_agent_models: unknown vendor '$vendor'" >&2; return 2 ;;
  esac
  out="$("_agent_models_$vendor")" || return 4
  out="$(printf '%s\n' "$out" | _agent_models_clean)"
  [ -n "$out" ] || return 4
  printf '%s\n' "$out"
}

spool_agent_models_report() {
  local vendor="${1:-}" cli="${2:-}" rc
  [ -n "${SPOOL_HUB_URL:-}" ] && [ -n "${SPOOL_BOX_ID:-}" ] && [ -n "${SPOOL_TENANT:-}" ] || return 3
  case "$vendor" in claude | grok | mistral | agy | qwen | codex) ;; *) return 1 ;; esac
  [[ "$SPOOL_BOX_ID" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$ ]] || return 1
  _agent_models_clean | "${SPOOL_BIN:-spool}" agent-models report --vendor "$vendor" --cli-version "$cli" >/dev/null 2>&1
  rc=${PIPESTATUS[1]}
  case "$rc" in 0 | 3) return "$rc" ;; *) return 1 ;; esac
}
