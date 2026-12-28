#!/bin/bash
#------------------------------------------------------------------------------
# The grok permission prompt the watchdog reads (spec 093 6.1 S4, SPL-8612).
# A grok seat runs --dangerously-skip-permissions --permission-mode
# bypassPermissions, yet grok 1.0.116 still shows a permission card ("A
# permission rule may apply to this action, so always-approve leaves it to
# you.") for a shell command it cannot split into simple segments ($(...), a
# multi-line script) while any Bash rule is loaded: the fleet's force-push
# deny rules in ~/.claude/settings.json, which grok reads too. Nobody answers
# it; ~1000 s later grok denies it ("Failed to request permission from user")
# and the seat sat 16 min until S4's 15 min tool cap (g-927, g-933,
# g-950 on one box, 2026-12-19). Its events.jsonl then ends on a
# permission_requested with no permission_resolved after it.
#
# spl_wd_grok_perm PID: "<epoch> <tool>" of the oldest permission request
# still open in PID's grok session, "none" when the session was read and
# none is open, nothing when PID is no grok or its session cannot be read.
# The session: <HOME>/.grok/sessions/<cwd, url-encoded>/<sid>/events.jsonl,
# sid from <HOME>/.grok/active_sessions.json by pid, else the cwd's newest
# session (the same rule as spl_lease_transcript_tail's updates.jsonl). Open:
# each permission_requested waits for the next permission_resolved of the
# same tool_name (parallel calls queue per tool); a turn_ended closes them
# all. Read through the owner when the agent user's 0700 home is closed.
# LEASE_PROC_ROOT (tests) replaces /proc; WD_GROK_PERM_TAIL (400) lines read.
#
# spl_wd_grok_turn_err PID (S1, SPL-8850): the epoch of the FIRST turn_ended
# with outcome "error" of the trailing run of them (no turn_ended of another
# outcome after it), "none" when the session was read and its last turn did
# not end on an error, nothing when unreadable. grok writes that event when a
# model call fails after its own retries ("Retry failed: resource-exhausted,
# model at capacity", g-745 and g-748 on one box 2026-12-21 ~06:06Z) and then
# sits at its prompt; the first of the run, so a wake whose turn fails again
# does not restart S1's clock. spl_wd_grok_read PID: both in one read,
# "<perm>\t<err>" (the gather writes grok_perm and grok_turn_err from it).
#------------------------------------------------------------------------------

spl_wd_grok_perm() { local r; r="$(spl_wd_grok_read "$1")"; [[ -n "$r" ]] && echo "${r%%$'\t'*}"; return 0; }
spl_wd_grok_turn_err() { local r; r="$(spl_wd_grok_read "$1")"; [[ -n "$r" ]] && echo "${r#*$'\t'}"; return 0; }

spl_wd_grok_read() {
  local pid="$1" root="${LEASE_PROC_ROOT:-/proc}" n="${WD_GROK_PERM_TAIL:-400}" home cwd out=""
  [[ "$pid" =~ ^[0-9]+$ ]] || return 0
  [[ "$(cat "$root/$pid/comm" 2>/dev/null)" == grok ]] || return 0
  [[ "$n" =~ ^[0-9]+$ ]] || n=400
  # shellcheck source=../features/spawn-agents/lib/proc-owner.inc.sh
  declare -F spool_proc_environ >/dev/null ||
    . "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib/proc-owner.inc.sh" 2>/dev/null || return 0
  home="$(spool_proc_environ "$root" "$pid" 2>/dev/null | tr '\0' '\n' | sed -n 's/^HOME=//p' | sed -n 1p)"
  cwd="$(readlink "$root/$pid/cwd" 2>/dev/null)"
  [[ -z "$cwd" ]] && declare -F spool_proc_as_owner >/dev/null && cwd="$(spool_proc_as_owner "$root" "$pid" readlink "$root/$pid/cwd")"
  [[ -n "$home" && -n "$cwd" ]] || return 0
  # shellcheck disable=SC2016 # expanded by the inner shell
  local -a q=(bash -c '
    g="$1/.grok" cwd="$2" sid="" f=""
    if [ -r "$g/active_sessions.json" ]; then
      sid="$(jq -r --argjson p "$3" "[.[]? | select(.pid == \$p)] | last | .session_id // empty" "$g/active_sessions.json" 2>/dev/null)"
      c="$(jq -r --argjson p "$3" "[.[]? | select(.pid == \$p)] | last | .cwd // empty" "$g/active_sessions.json" 2>/dev/null)"
      [ -n "$c" ] && cwd="$c"
    fi
    d="$g/sessions/$(jq -rn --arg c "$cwd" "\$c | @uri")"
    [ -n "$sid" ] && [ -f "$d/$sid/events.jsonl" ] && f="$d/$sid/events.jsonl"
    [ -n "$f" ] || f="$(find "$d" -mindepth 2 -maxdepth 2 -name events.jsonl -printf "%T@ %p\n" 2>/dev/null | sort -n | tail -1 | cut -d" " -f2-)"
    [ -n "$f" ] && [ -r "$f" ] || exit 0
    tail -n "$4" "$f" | TZ=UTC jq -Rrn "
      def ep: (.ts // \"\") | sub(\"\\\\.[0-9]+\"; \"\") | (try fromdateiso8601 catch null); # TZ=UTC jq
      reduce (inputs | fromjson? // empty | select(type == \"object\")) as \$e ({p: [], e: null};
        if \$e.type == \"permission_requested\" then .p += [{t: (\$e | ep), tool: (\$e.tool_name // \"-\")}]
        elif \$e.type == \"permission_resolved\" then
          ((.p | map(.tool) | index(\$e.tool_name // \"-\")) as \$i | if \$i == null then . else del(.p[\$i]) end)
        elif \$e.type == \"turn_ended\" then .p = []
          | if \$e.outcome != \"error\" then .e = null elif .e == null then .e = (\$e | ep) else . end
        else . end)
      | (.p | map(select(.t != null)) | if length == 0 then \"none\" else (.[0] | \"\(.t | floor) \(.tool)\") end)
        + \"\\t\" + (if .e == null then \"none\" else \"\(.e | floor)\" end)" 2>/dev/null' \
    _ "$home" "$cwd" "$pid" "$n")
  out="$("${q[@]}" 2>/dev/null)"
  [[ -n "$out" ]] || { declare -F spool_proc_as_owner >/dev/null && out="$(spool_proc_as_owner "$root" "$pid" "${q[@]}")"; }
  [[ -n "$out" ]] && printf '%s\n' "$out"
  return 0
}

# spl_wd_grok_perm_max: S4's cap in s for an open grok permission prompt:
# WD_GROK_PERM_MAX, else cnf env.box.grok_cli.permission_prompt_max_sec
# (WD_GROK_PERM_CNF, default <checkout>/<app>-cnf/<app>/all.env.yaml, read
# once at the watchdog's start), else 180. Not a whole number: 180, with a
# WARN on stderr.
spl_wd_grok_perm_max() {
  local v="${WD_GROK_PERM_MAX:-}" cnf app p
  if [[ -z "$v" ]]; then
    p="${PROJ_PATH:-./x}"; app="${p%/}"; app="${app##*/}"; app="${app%-orc}"
    cnf="${WD_GROK_PERM_CNF:-${p%/*}/$app-cnf/$app/all.env.yaml}"
    if [[ -r "$cnf" ]] && command -v yq >/dev/null; then
      v="$(yq '.env.box.grok_cli.permission_prompt_max_sec' "$cnf" 2>/dev/null)"
      [[ "$v" == null ]] && v=""
    fi
  fi
  [[ -z "$v" ]] && v=180
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "WARN WD_GROK_PERM_MAX must be a whole number, got: '$v': 180" >&2; v=180; }
  echo "$v"
}
