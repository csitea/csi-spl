# shellcheck shell=bash
# model-guard.inc.sh: did a seat's session really run the model its start
# asked for? (SPL-7759, spec 184 section 11). Sourced, not executed.
#
#   spool_model_log_first VENDOR LOG [SINCE]
#       the model id of the first model call recorded in LOG (at or after
#       SINCE, an epoch: a resumed session's log holds its old calls too);
#       exit 4 when none yet (or LOG is unreadable), 2 no reader for VENDOR.
#   spool_model_call_check VENDOR WANT LOG [SINCE]
#       exit 0 the first call ran WANT; 3 it ran another model, the line
#       "<vendor> model mismatch: wanted <WANT>, got <id>" on stdout; 4 no
#       call yet; 2 no reader for VENDOR.
#   spool_model_seat_log VENDOR SEAT [SINCE]
#       the session log of SEAT (the newest one whose head holds a seed
#       typed to SEAT, _mg_seeded, changed at or after SINCE, an epoch);
#       exit 4 when none, 2 when VENDOR has no reader.
#   spool_model_refusal VENDOR WANT LIST
#       the one line a start prints when the CLI's live list (LIST, one id
#       per line) does not offer WANT: the wanted id, the list, what to do.
#   spool_model_alert LINE FROM [TASK]
#       one alert line (a blocker to the orchestrator), best effort.
#   spool_agent_account_hash VENDOR
#       the CLI login's account as sha256/8 of its address; exit 4 unread.
#
# Why: on 2026-12-11 one box's agy was signed in to an account that offers no
# Neon; agy failed to resolve `--model gemini-4-neon-high` and ran its saved
# settings.json alias, remapped to gemini-4-hydrogen-high, on every call of
# three seats, without a word ("Failed to resolve model flag", cli log). The
# launch line and model.txt said Neon; only the session log said what ran.
#
# The logs, measured on agy 1.5.29 and claude 2.1.3xx (2026-12-11):
#   agy     <agent home>/.gemini/antigravity-cli/brain/<conversation>/
#           .system_generated/logs/transcript.jsonl, one JSON object per
#           step; a model call is a step with "source":"MODEL" and a "model"
#           id; the first step is the USER_INPUT holding the seed line
#   claude  <agent home>/.claude/projects/<slug>/<session>.jsonl; a model
#           call is "type":"assistant" with .message.model; cnf may name an
#           alias (opus), which matches any id that holds it
#   grok, mistral, qwen, codex: no reader yet (exit 2): the start-time list
#           check is their only guard
#
# Env: SPOOL_AGENT_HOME (default the home of SPOOL_AGENT_USER, else $HOME).
# Test: tests/test-model-guard.sh

_mg_home() {
  if [ -n "${SPOOL_AGENT_HOME:-}" ]; then printf '%s' "$SPOOL_AGENT_HOME"; return 0; fi
  local h=""
  [ -n "${SPOOL_AGENT_USER:-}" ] && h="$(getent passwd "$SPOOL_AGENT_USER" 2>/dev/null | cut -d: -f6)"
  printf '%s' "${h:-$HOME}"
}

spool_model_log_first() {  # VENDOR LOG [SINCE]
  local q s
  case "${1:-}" in
    agy)    q='select(.source == "MODEL" and (.model | type) == "string" and .model != "" and ((.created_at // "") >= $s)) | .model' ;;
    claude) q='select(.type == "assistant" and (.message.model | type) == "string" and ((.timestamp // "") >= $s)) | .message.model | select(. != "<synthetic>")' ;;
    *) return 2 ;;
  esac
  [ -r "${2:-}" ] || return 4
  s="$(date -u -d "@${3:-0}" +%Y-%m-%dT%H:%M:%S 2>/dev/null)" || s=""
  [ "${3:-0}" != 0 ] || s=""
  # a line cut by a live write is skipped, never fatal (-R + fromjson?)
  jq -R -r --arg s "$s" "fromjson? | $q" "$2" 2>/dev/null | awk 'NF && !f { print; f = 1 } END { exit !f }' || return 4
}

# 0 when GOT is the model WANT names: the same id, or for claude an alias
# (no dash) that the id holds.
_mg_same() {  # VENDOR WANT GOT
  [ "$2" = "$3" ] && return 0
  [ "$1" = claude ] && [[ "$2" != *-* ]] && [[ "$3" == *"$2"* ]]
}

spool_model_call_check() {  # VENDOR WANT LOG [SINCE]
  local got rc
  got="$(spool_model_log_first "$1" "$3" "${4:-0}")"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  _mg_same "$1" "$2" "$got" && return 0
  printf '%s model mismatch: wanted %s, got %s\n' "$1" "$2" "$got"
  return 3
}

# 0 when a user input in the head of LOG STARTS with a seed of SEAT: a spawn's
# or a restore's (.../<SEAT>/lifetime/...) or a lane restart's
# (spl_lane_restart_seed: .../<SEAT>.md). The same paths later in a text or in
# a tool's output are another seat reading about SEAT (SPL-10389). The grep
# spares a jq per foreign log.
_mg_seeded() {  # SEAT LOG
  head -c 65536 "$2" 2>/dev/null | grep -qF -e "/$1/lifetime/" -e "/$1.md, then continue the task" || return 1
  head -c 65536 "$2" 2>/dev/null | jq -R -r --arg s "$1" 'fromjson? | select(.type == "user" or .type == "USER_INPUT")
    | (.message.content? // .content) | if type == "array" then map(.text? // "") | join("\n") else . end | strings
    | select(test("^(<USER_REQUEST>\\s*)?Read (and follow your (seed|restore note): \\S*/\($s)/lifetime/|(?:(?!\\.md, then continue)[^\\n])*/\($s)\\.md, then continue the task)"))
    | "seeded"' 2>/dev/null | grep -c seeded >/dev/null
}

spool_model_seat_log() {  # VENDOR SEAT [SINCE]
  local home pat f t since="${3:-0}" best="" bt=0
  home="$(_mg_home)"
  case "${1:-}" in
    agy)    pat="$home/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl" ;;
    claude) pat="$home/.claude/projects/*/*.jsonl" ;;
    *) return 2 ;;
  esac
  for f in $pat; do
    [ -r "$f" ] || continue
    t="$(stat -c %Y "$f" 2>/dev/null)" || continue
    (( t >= since && t >= bt )) || continue
    _mg_seeded "$2" "$f" || continue
    best="$f" bt="$t"
  done
  [ -n "$best" ] || return 4
  printf '%s\n' "$best"
}

spool_model_refusal() {  # VENDOR WANT LIST
  local l
  l="$(printf '%s\n' "${3:-}" | awk 'NF' | paste -sd' ' -)"
  printf '%s model refused: wanted %s, its live list offers: %s. The start is refused, not run on the CLI default (owner 5d24fb2f, SPL-7759). Fix: sign the %s CLI of the agent user in to the account that offers %s, or set cnf env.box.agent_model to a listed id.\n' \
    "$1" "$2" "${l:-nothing}" "$1" "$2"
}

# spool_model_watch_start SEAT VENDOR WANT PANE [TASK]: spec 184 section 11
# (SPL-7759), the one starter of model-call-watch.sh after a restore or a
# lane restart: detached, its output in <spool root>/<SEAT>/lifetime/
# model-watch.log, MODEL_WATCH_SINCE the caller's, else now - 5 s. agy
# and claude only; SPAWN_MODEL_WATCH=0, no WANT or no PANE: nothing. The watcher an earlier
# start of SEAT left running (lifetime/model-watch.pid, still that script
# for SEAT) is stopped first, so it never stops this session (SPL-10389).
# MODEL_WATCH_CMD (tests) stands in for the script.
spool_model_watch_start() {  # SEAT VENDOR WANT PANE [TASK]
  case "${2:-}" in agy|claude) ;; *) return 0 ;; esac
  [ "${SPAWN_MODEL_WATCH:-1}" != 0 ] && [ -n "${3:-}" ] && [ -n "${4:-}" ] || return 0
  local life="$SPOOL_ROOT/$1/lifetime" w old
  w="${MODEL_WATCH_CMD:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../scripts/model-call-watch.sh}"
  mkdir -p "$life" 2>/dev/null || true
  old="$(cat "$life/model-watch.pid" 2>/dev/null)"
  if [[ "$old" =~ ^[0-9]+$ ]] && tr '\0' ' ' <"/proc/$old/cmdline" 2>/dev/null | grep -qF -- "model-call-watch.sh $1 "; then
    kill -TERM "$old" 2>/dev/null || true
  fi
  # exec setsid in a non-leader subshell keeps its pid: $! is the watcher
  ( MODEL_WATCH_SINCE="${MODEL_WATCH_SINCE:-$(( $(date +%s) - 5 ))}" exec setsid bash "$w" "$1" "$2" "$3" "$4" ${5:+"$5"} ) \
    </dev/null >>"$life/model-watch.log" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
  printf '%s\n' "$!" >"$life/model-watch.pid" 2>/dev/null || true
}

# One alert for a refused start or a mismatch (c-003 msg 662833b8: "raise one
# alert, so a lane does not just vanish"): SPOOL_MODEL_ALERT_CMD (tests: the
# line on stdin), else a blocker to the orchestrator from FROM. Best effort.
spool_model_alert() {  # LINE FROM [TASK]
  if [ -n "${SPOOL_MODEL_ALERT_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPOOL_MODEL_ALERT_CMD <<<"$1" >/dev/null 2>&1
    return 0
  fi
  local send
  send="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../scripts/spool-send.sh"
  bash "$send" --from "$2" --to orchestrator --kind blocker ${3:+--task "$3"} --body "$1" >/dev/null 2>&1 || true
}

# The signed-in account of VENDOR's CLI for the agent user, as the first 8
# hex of the sha256 of its address (lower case, no newline): never the
# address itself. agy: the "applyAuthResult: email=" line of its newest
# started cli log that has one (the line c-001 hashed, msg 6123a7c7); claude:
# .oauthAccount.emailAddress of <agent home>/.claude.json, read as the agent
# user when the caller is not (the file is 0600). Exit 4: no reading (no
# log line, no file, another vendor).
spool_agent_account_hash() {  # VENDOR
  local home a="" f
  home="$(_mg_home)"
  case "${1:-}" in
    agy)
      # newest START first, by name (cli-<yyyymmdd_hhmmss>.log): a seat
      # started before a re-login still writes its old log, so mtime misleads
      f="$(printf '%s\n' "$home/.gemini/antigravity-cli/log"/cli-*.log | sort -r | while read -r f; do
             grep -q 'applyAuthResult: email=' "$f" 2>/dev/null && { echo "$f"; break; }; done)"
      [ -n "$f" ] && a="$(grep -o 'applyAuthResult: email=[^ ,"]*' "$f" | tail -n1 | sed 's/.*email=//')" ;;
    claude)
      if [ -n "${SPOOL_AGENT_USER:-}" ] && [ "$SPOOL_AGENT_USER" != "$(id -un)" ] && declare -F spool_agent_exec >/dev/null; then
        a="$(spool_agent_exec "jq -r '.oauthAccount.emailAddress // empty' $(printf '%q' "$home/.claude.json") 2>/dev/null")"
      else
        a="$(jq -r '.oauthAccount.emailAddress // empty' "$home/.claude.json" 2>/dev/null)"
      fi ;;
    *) return 4 ;;
  esac
  [ -n "$a" ] || return 4
  printf '%s' "${a,,}" | sha256sum | cut -c1-8
}
