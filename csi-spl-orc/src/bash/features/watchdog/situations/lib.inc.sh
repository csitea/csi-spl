# shellcheck shell=bash
#------------------------------------------------------------------------------
# The shared reads of the situation scripts (spec 093 section 6). Not a
# situation itself: do_spl_watchdog runs every s<N>.sh (s1..s10).
#
# A situation script is called as `sN.sh ID PID PANE` ("-" for no pid / no
# pane) with WD_CTX naming the agent's context dir, which the watchdog fills
# once per tick (the script reads files only, never acts):
#   now          the tick's epoch
#   pane         the visible screen of its tmux pane (absent: no pane)
#   tree         the comm of every process under the pane, one per line
#   fg           the pane's foreground command
#   input        its input box (spl_rotate_input); input_age: s it held this text
#   spin_age     s since the spinner's "(...)" last changed (absent: no spinner)
#   client_age   s since an attached client of its session was active
#   transcript   the last lines of its transcript (jsonl)
#   heartbeat    a copy of <spool root>/<id>/heartbeat.json (spec 5.2)
#   held         a copy of <spool root>/peer/<id>/held (seats only)
#   seat         present when <id> is a seat of <spool root>/peer/seats
#   inbox        "<mtime epoch> <file> <kind> <from>" per <spool root>/<id>/inbox/*.json
#                (kind, from "-" when unreadable; old two-field lines still read)
#   rundir_gone  the registry workdir of a lane that no longer exists
#   standing     present when an idle <id> is a standing seat (<spool root>/<id>/lifetime/standing)
#   result_wait  "<epoch> <task_id> <to>": an idle lane's newest result to another agent,
#                with no job received after it (spl_wd_idle_wait; SPL-3737)
#   done, rebirth  mtime epoch of <spool root>/<id>/lifetime/done, .../rebirth
#   session_start  epoch of lifetime/session.json's `started` (else its mtime)
#   registry_open  the pane of its open registry.tsv row ("-": none named)
#   proc_age     s since the harness process started; user: its OS user
#   proc_comm    the comm of that pid; proc_pane: the pane it runs under (empty: none)
#   tmux_down    present when the tick's `tmux list-panes` failed (S10 judges no
#                missing pane then; SPL-9090)
#   gate         "<pid> <command line>" of a gate run under that pid (spl_wd_gate_run:
#                the pre-push gate, a module suite, review-ready, a push; SPL-7950)
#   (the ps dump names mistral's vibe `vibe`: it renames itself "Vibe CLI")
#   .go, .rundir_check, .started   the watchdog's own (SPL-8806: the Go gather's
#                tick stamp and its two hand-backs to bash); no script reads them
# It prints one line `HIT <code> <evidence>` or nothing, and exits 0.
#------------------------------------------------------------------------------
# run-situations.sh (SPL-9424) sourced this once for every script of the agent
# and answers the shared reads from memory: nothing to read again
# shellcheck disable=SC2034 # WD_ID is read by the scripts
declare -F wd_primed >/dev/null && return 0
WD_ID="${1:-}" WD_PID="${2:-}" WD_PANE="${3:-}"
[[ "$WD_PID" == - ]] && WD_PID=""
[[ "$WD_PANE" == - ]] && WD_PANE=""
WD_HB_FRESH="${WD_HB_FRESH:-120}"
# agy with no login (spec 132 section 7), agy 1.3.3: its first screen
# "Welcome to the Antigravity CLI. You are currently not signed in." over
# "Select login method:" (n=2, the screen a-971 opened at, 2026-10-11), and
# `agy -p`'s "authentication required. Run 'agy' to log in." (spec 127 B0,
# b0-cli-measure.md 2.6 and 4.2). A stall banner and kind=auth.
WD_AGY_AUTH_RE="you are currently not signed in|authentication required\. run 'agy' to log in"
# agy's own stall banners only: its quota banner (SPL-3022) and its missing
# login (spec 132 section 7). Claude/vibe/grok auth/login/limit regexes are
# skipped for agy because wd_last_turn is unknown for agy (SPL-8380).
WD_AGY_STALL_RE="${WD_AGY_STALL_RE:-${WD_STALL_RE:-individual quota reached|$WD_AGY_AUTH_RE}}"
# The banners of a seat that cannot act (the lease's LEASE_STALL_RE, plus the
# org lock-out of spec 6.1 S2, plus grok's weekly-limit panel of spec 102
# T029: "You hit your weekly limit." Not a bare "weekly limit": grok's normal
# footer reads "Weekly limit left: 1%"), plus vibe's 429 "Rate limits
# exceeded. Please wait a moment before trying again." (spec 110 T013b),
# plus claude's transcript entry on a usage limit, "You've hit your session
# limit · resets 3:20pm (Europe/Helsinki)" (c-817 2026-10-10; any "hit your
# <word> limit", grok's weekly one included), plus agy's quota banner
# "Individual quota reached. Please upgrade your subscription to increase your
# limits. Resets in 13h53m38s." (a-860@sat 2026-10-23, SPL-3022; kind=limit).
WD_STALL_RE="${WD_STALL_RE:-usage limit reached|limit reached[[:space:]]*·|limit resets|(you[^[:space:]]* )?hit your ([a-z]+ )?limit|rate limits exceeded|individual quota reached|please run /login|login expired|invalid api key|oauth token (has )?expired|organization has disabled|$WD_AGY_AUTH_RE}"
# A dead API key (spec 110 2.5, S2 kind=auth): vibe's 401 "Error: Invalid API
# key (from env var MISTRAL_API_KEY). Please check your API key and try
# again." No /login fixes it: the owner re-keys, so no restart either. agy's
# missing login too: only the owner signs it in, a restart shows the same.
WD_AUTH_RE="${WD_AUTH_RE:-invalid api key \(from env var|please check your api key|$WD_AGY_AUTH_RE}"
# The comm of a harness process: mistral's vibe renames itself "Vibe CLI"
# (spec 110 T013b, m-595 on the main box: `pgrep -x vibe` finds nothing on a live lane).
WD_HARNESS_COMM_RE='claude|grok|agy|qwen|vibe|Vibe CLI|node|bun'

wd_f() { cat "$WD_CTX/$1" 2>/dev/null; }
wd_has() { [[ -s "$WD_CTX/$1" ]]; }
# $(wd_f now) with no fork (SPL-7550): the whole file, its trailing newlines cut
WD_NOW=""
{ IFS= read -r -d '' WD_NOW < "$WD_CTX/now"; } 2>/dev/null
WD_NOW="${WD_NOW%"${WD_NOW##*[!$'\n']}"}"
[[ "$WD_NOW" =~ ^[0-9]+$ ]] || WD_NOW="$(date +%s)"

# An ISO time as an epoch; nothing when it is empty or unreadable.
wd_epoch() { [[ -n "$1" && "$1" != null ]] && date -u -d "$1" +%s 2>/dev/null; return 0; }

# One heartbeat field as text; nothing when absent or null.
wd_hb() {
  wd_has heartbeat || return 0
  jq -r --arg k "$1" '.[$k] // empty | if type == "string" then . else tojson end' "$WD_CTX/heartbeat" 2>/dev/null
  return 0
}

# The pane's last non-blank lines (its footer), skipping SPOOL poke lines
# (including wrapped continuation lines, SPL-8380) in pure bash (no fork).
wd_foot() {
  wd_has pane || return 0
  local l rest in_poke=0 n="${WD_PANE_TAIL:-12}" start sq="'"
  local sp=": ${sq}SPOOL "
  local -a out=()
  local blank_re="^[[:space:]]*$"
  local stop_re="^([[:space:]]|│|┃)*(─|━|═|╭|╰|⎿|●|○|◆|✻|⚠|\? for shortcuts)"
  local prompt_re="^([[:space:]]|│|┃)*(❯|›|>)[[:space:]]*(: 'SPOOL |$)"
  local poke_start_re="^([[:space:]]|│|┃)*((❯|›|>)[[:space:]]*)?: 'SPOOL "
  local poke_end_re=":: run: spool recv (--encrypted )?--as [A-Za-z0-9_-]+'([[:space:]]|│|┃)*$"
  [[ "$n" =~ ^[0-9]+$ ]] || n=12
  while IFS= read -r l || [[ -n "$l" ]]; do
    if [[ "$l" =~ $blank_re ]]; then in_poke=0; continue; fi
    if (( in_poke )); then
      if [[ "$l" =~ $stop_re || "$l" =~ $prompt_re ]]; then in_poke=0
      else [[ "$l" == *"$sq"* ]] && in_poke=0; continue; fi
    fi
    if [[ "$l" =~ $poke_start_re ]]; then
      rest="${l#*"$sp"}"
      [[ "$rest" == *"$sq"* ]] || in_poke=1
      continue
    fi
    if [[ "$l" =~ $poke_end_re ]]; then in_poke=0; continue; fi
    out+=("$l")
  done < "$WD_CTX/pane"
  (( n > 0 && ${#out[@]} )) || return 0
  start=$(( ${#out[@]} - n ))
  (( start < 0 )) && start=0
  printf '%s\n' "${out[@]:$start}"
}

# 0 while the spinner's timer moved within WD_SPIN_MOVED s (45).
wd_spin_moving() {
  local a
  a="$(wd_f spin_age)"
  [[ "$a" =~ ^[0-9]+$ ]] && (( a < ${WD_SPIN_MOVED:-45} ))
}

# The epoch of the newest transcript entry that proves the model produced
# something: a reply that is not an API error, or a tool result (the same rule
# as spl_lease_activity, with no fallback). Nothing when there is none. A grok
# seat's transcript is its own session (spl_lease_transcript_tail, SPL-1696).
wd_transcript_progress() {
  wd_has transcript || return 0
  TZ=UTC jq -Rrn '
    def ts: (.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null); # TZ=UTC jq
    [inputs | fromjson? // empty | select(type == "object")
      | select((.type == "assistant" and .isApiErrorMessage != true)
        or (.type == "user" and (.message.content | type) == "array"
            and any(.message.content[]; type == "object" and .type == "tool_result")))
      | ts | select(. != null)] | max // empty | floor' "$WD_CTX/transcript" 2>/dev/null
  return 0
}

# S4's clock (SPL-8956): "<epoch> <tool>" of the OLDEST open claude tool_use
# in the transcript tail (a tool_use with no tool_result yet); "none" when
# every call there has its result; nothing when that is unknown (no
# transcript, none of its entries a claude assistant one, or an open call's
# time unreadable), and the heartbeat's tool_since is then S4's fallback.
# "none": a PreToolUse with no PostToolUse and no tool_use behind it leaves
# an idle session in-tool (spec 6.2 S4, c-486 2026-10-07: one 3 s after a
# Stop, at the prompt). The open call's own time, not tool_since: with every
# hook cancelled the heartbeat froze "in-tool since 22:59:15Z" for 35 min of
# idle, and a fresh foreground Bash at 23:32:32Z was timed from 22:59
# (c-269@sat 2026-12-21, wd.log: heartbeat 2076 s old, progress 79 s ago).
wd_open_tool_since() {
  wd_has transcript || return 0
  TZ=UTC jq -Rrn '
    def ts: (.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null); # TZ=UTC jq
    [inputs | fromjson? // empty | select(type == "object" and (.message.content | type) == "array")] as $e
    | [$e[] | select(.type == "user") | .message.content[] | select(type == "object" and .type == "tool_result") | .tool_use_id] as $done
    | if any($e[]; .type == "assistant") | not then empty
      else [$e[] | select(.type == "assistant") | ts as $t | .message.content[]
             | select(type == "object" and .type == "tool_use")
             | select(.id as $i | $done | index([$i]) | not)
             | {t: $t, n: (.name // "?")}]
           | if length == 0 then "none"
             elif any(.[]; .t == null) then empty
             else min_by(.t) | "\(.t | floor) \(.n)" end end' "$WD_CTX/transcript" 2>/dev/null
  return 0
}

# The last progress epoch: the heartbeat's progress_ts or the transcript's,
# whichever is newer (spec 6.1 S8: a silent hook is backed by the transcript).
# Nothing when neither is known.
wd_progress() {
  local a b
  a="$(wd_epoch "$(wd_hb progress_ts)")"
  b="$(wd_transcript_progress)"
  [[ "$a" =~ ^[0-9]+$ ]] || a=0
  [[ "$b" =~ ^[0-9]+$ ]] || b=0
  (( a > b )) || a="$b"
  (( a > 0 )) && echo "$a"
  return 0
}

# "ok" when the transcript's last assistant entry is a real reply,
# "error<TAB><its text>" for an isApiErrorMessage one, nothing when unknown.
# A grok session's entries (.grok, SPL-1696) carry no API error: unknown.
# "resumed" when that API error is older than the newest SessionStart (its
# hook's attachment, hookEvent SessionStart) and no assistant entry came
# since: a resumed session's OLD error, not this session's (SPL-5617, c-688
# sat 2026-11-14 19:50Z: re-marked limited right after its resume).
wd_last_turn() {
  wd_has transcript || return 0
  jq -Rrn '
    [inputs | fromjson? // empty | select(type == "object")
      | select((.type == "assistant" and .grok == null and .agy == null) or (.type == "attachment" and .attachment.hookEvent? == "SessionStart"))]
    | (map(.type == "assistant") | rindex(true)) as $a
    | (map(.type == "attachment") | rindex(true)) as $s
    | if $a == null then empty
      elif .[$a].isApiErrorMessage == true then
        if $s != null and $s > $a then "resumed"
        else "error\t" + ([.[$a].message.content[]? | select(type == "object") | .text // empty] | join(" ") | .[0:120]) end
      else "ok" end' "$WD_CTX/transcript" 2>/dev/null
  return 0
}

# The S4 cap of <tool> in seconds: WD_TOOL_MAX ("Tool=sec,Tool=sec") first,
# then the spec's defaults (Bash and anything else 15 min; Agent, Monitor,
# Workflow and grok's get_command_or_subagent_output 60 min; WebFetch,
# WebSearch 5 min). grok's wait tool is a bounded wait on a background job,
# like Monitor (g-416 2026-11-29: an 18 min wait on a pre-push hit S4 at 16).
wd_tool_cap() {
  local t="$1" kv
  for kv in ${WD_TOOL_MAX//,/ }; do
    [[ "${kv%%=*}" == "$t" && "${kv#*=}" =~ ^[0-9]+$ ]] && { echo "${kv#*=}"; return 0; }
  done
  case "$t" in
    Agent|Task|Monitor|Workflow|get_command_or_subagent_output) echo 3600 ;;
    WebFetch|WebSearch) echo 300 ;;
    *) echo 900 ;;
  esac
}

# 0 when the agent is FRESH (spec 5.3): no api_error, and progress within
# WD_HB_FRESH, or a tool call within its cap, or a long turn whose spinner
# moves (claude) within 2 x WD_HB_FRESH of the last progress. With no
# heartbeat at all (hooks not installed yet) a moving spinner is fresh: a
# long tool call and a long turn look alike from the pane.
wd_fresh() {
  local p st since
  [[ -n "$(wd_hb api_error)" ]] && return 1
  p="$(wd_progress)"
  [[ -n "$p" ]] && (( WD_NOW - p <= WD_HB_FRESH )) && return 0
  if ! wd_has heartbeat; then
    wd_spin_moving && return 0
    return 1
  fi
  st="$(wd_hb state)"
  if [[ "$st" == in-tool ]]; then
    wd_has gate && return 0
    since="$(wd_epoch "$(wd_hb tool_since)")"
    [[ -n "$since" ]] && (( WD_NOW - since <= $(wd_tool_cap "$(wd_hb tool)") )) && return 0
  fi
  [[ "$st" == working && -n "$p" ]] && wd_spin_moving && (( WD_NOW - p <= 2 * WD_HB_FRESH )) && return 0
  return 1
}

# S1's tool hold: "<tool> <s since tool_since>" and 0 while the heartbeat
# says a tool call runs (state working or in-tool, tool and tool_since set:
# prompts queued behind a long call flip state to working and leave the tool)
# for less than WD_S1_TOOL_CAP s (900), or at any age while a gate runs
# under it (wd_gate, SPL-7950), and the session that wrote it still
# lives: the heartbeat's pid is WD_PID, the harness process the watchdog
# found carrying this id on this tick (a claude/grok/agy/qwen/vibe comm first).
# Not the heartbeat's ts: nothing writes it while a call runs, so a ts window
# shorter than the cap dropped every call past it (c-545 2026-10-08: one
# Bash 7 min in, ts 216 s old, restarted). 1 otherwise: no heartbeat, no
# tool, no live harness, a pid of another session, or a call past the cap
# (c-001 2026-10-07: S1 restarted it mid-Bash twice).
wd_s1_tool_held() {
  local st t since hp
  wd_has heartbeat || return 1
  st="$(wd_hb state)"
  [[ "$st" == working || "$st" == in-tool ]] || return 1
  t="$(wd_hb tool)"
  [[ -n "$t" ]] || return 1
  since="$(wd_epoch "$(wd_hb tool_since)")"
  hp="$(wd_hb pid)"
  [[ "$since" =~ ^[0-9]+$ && "$hp" =~ ^[0-9]+$ && "$hp" == "$WD_PID" ]] || return 1
  (( WD_NOW - since < ${WD_S1_TOOL_CAP:-900} )) || wd_has gate || return 1
  echo "$t $((WD_NOW - since))"
}

# The gate run under the harness (the gathered `gate`): "<pid> <command
# line>", nothing when none. A gate holds every tool cap, S1's, S4's and
# S9's, at any age, as the lane rotation's deadline waits for one
# (ROTATE_LANE_GATE_RE, SPL-4820): the iac suite alone takes up to 1470 s,
# and g-836 (an R7) was cut mid-gate at 900 s and restarted (SPL-7950).
wd_gate() {
  local l=""
  wd_has gate || return 0
  read -r l < "$WD_CTX/gate" || true
  echo "$l"
}

# 0 when the input box is drawn and holds nothing: the `input` file is not
# empty (a box was parsed) and reads as a bare prompt glyph, as an empty agy /
# grok prompt does (agy's ">"; its timer rows below the prompt are skipped by
# spool_screen_input_box). 1 for typed text, and for no box at all (a dialog).
wd_box_empty() {
  wd_has input || return 1
  [[ "$(wd_f input)" =~ ^[[:space:]]*(\>|❯|›)?[[:space:]]*$ ]]
}

# The text cut to one short line for an evidence field.
wd_short() { tr '\n\t' '  ' | cut -c1-"${1:-100}"; }
