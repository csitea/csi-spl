#!/usr/bin/env bash
# start-check.inc.sh — did a freshly started claude session reach its input
# box, or is it parked on a dialog nobody will answer? (sourced, not executed)
#
#   spool_start_dialog            stdin: a screen; prints the name of a known
#                                 blocking dialog, nothing otherwise
#   spool_screen_input_box        stdin: a screen captured WITH -e; the text in
#                                 the CLI's input box, exit 1 when none is drawn
#   spool_start_check PANE WAIT CAPTURE [GONE]
#                                 polls CAPTURE PANE (a command that prints
#                                 `capture-pane -p -e` of PANE) every
#                                 START_CHECK_POLL s (default 1) up to WAIT s:
#                                 0 = the input box is drawn; 3 = a known dialog,
#                                 its name on stdout; 4 = neither within WAIT,
#                                 "no input box within <WAIT>s" on stdout;
#                                 5 = GONE PANE (a command) says the pane's
#                                 process ended first, "the pane ended ..." 
#                                 START_CHECK_READY_RE (optional, extended
#                                 regex): a screen it matches also counts as
#                                 started, for a CLI that draws no claude box
#   spool_pane_agent_pid ROOT CLI prints the pid of the process CLI (a path or a
#                                 name) at or below the pid ROOT, exit 1 for none
#   spool_pane_fell_to_shell ROOT 0 = ROOT is the bare shell a launcher leaves
#                                 behind (spawn-core: `exec ... bash --norc`)
#   spool_launch_error            stdin: a screen; its last launcher error line
#
# Why: a start that sits on Claude's "Settings Warning" (an allow rule it
# rejects, 2026-10-07 17:29Z) never acks, and the rotation found out only
# after its 600 s ack wait (ROTATION FAILED failover ACK). Seen on the screen
# seconds after the start, the caller fails at once and names it. Nothing here
# answers a dialog: "Continue" on a Settings Warning drops a rule someone
# wrote, and "Yes" on the auto-mode offer writes defaultMode=auto.
#
# The texts, measured on claude 2.1.292 in a throwaway HOME (2026-10-07):
#   Settings Warning   "  Settings Warning" / "❯ 1. Continue"
#   trust prompt       "Quick safety check: Is this a project you created or one you trust?"
#                      / "❯ No, exit" / "Yes, I trust this folder"
#   auto-mode offer    " Make auto mode your default permission mode?"
#   not logged in      the input box IS drawn, its footer "Not logged in · Run /login"
# and, from the lease's stall pattern (LEASE_STALL_RE_DEFAULT), the usage
# limit and the login / API key failures.
# Settings Error (claude 2.1.292, 2026-10-20, n=7 rotations 00:05Z..06:05Z
# and a throwaway probe): a settings file Claude cannot read or parse, e.g. the
# box user's 0600 ~/.claude/settings.json read as PROJECT settings by an agent
# user session started in the box user's home:
#   "  Settings Error" / "  /home/<u>/.claude/settings.json"
#   "  └ Settings file could not be read: EACCES: permission denied, open '...'"
#   "❯ 1. Fix with Claude" / "2. Exit and fix manually" / "3. Continue without these settings"
# Its menu shares "Exit and fix manually" with a Settings Warning, so it
# comes after that one. Matched on its menu's own words, never a bare
# "settings"; never answered:
# "Continue" drops the whole file, "Fix with Claude" edits it.
# grok's weekly limit (SPL-1820, sat 2026-10-14 0807Z, n=1): a menu, no input
# box, "Buy more credits" / "Try Again" over "↑/↓ navigate · y copy"; the
# watchdog's text for it is "You hit your weekly limit" (spec 102 T029).
# Never a bare "weekly limit": grok's normal footer reads "Weekly limit left: 1%".
# grok's trust prompt (SPL-4065, 2026-10-28, grok 1.0.70, g-563 %1830,
# n=1): "Do you trust the contents of this directory?" / "<dir>" / "Yes,
# proceed  y" / "No, quit  n". Unmatched, the agent restart logged RS-SPAWN OK
# over it. For a linked worktree <dir> is the MAIN checkout: grok keys trust
# there (trust-workdir.sh writes that key too).
# codex's trust prompt (SPL-5300, 2026-11-11, codex 0.166.0, o-629, n=1):
# "Folder access" / "<dir>" / "Trust this folder? Codex can read, edit, and
# run files here, ..." / "1. Trust and continue" / "2. Quit". Like grok's,
# <dir> is the MAIN checkout of a linked worktree.
# claude's usage-limit menu (SPL-4507; box 1 2026-10-24 16:08Z failover
# 20261024T1601Z-failover, box 2 15:19Z master 20261024T1515Z-master, n=2):
# "What do you want to do?" / "❯ 1. Stop and wait for limit to reset" /
# "2. Wait here, then continue automatically at Oct 28, 6pm" / "3. Switch to
# usage credits". Its banner ("You've hit your weekly limit · resets Oct 28,
# 6pm") matches none of the texts below, so both rotations logged SPAWN OK
# over it and failed "no ack within 600s" ten minutes later. Matched on the
# menu's own words; never answered ("Switch to usage credits" spends money).
# Only as the menu's numbered option line (SPL-4728): a screen that merely
# quotes those words (a rotate.log line, a grep) is no dialog.
# claude's autocompact offer (SPL-5427, Claude Code 2.1.311, c-001@sat
# 2026-11-13 ~08:57Z, n=1): "We recommend compacting earlier" over "❯ Keep
# auto (1m tokens)" / "Autocompact at ‹ 400k › tokens". Matched only as its
# own title line; a pane in a vertical split ends each line in "│" (c-660@sat
# ~10:00Z, n=2), so a │ may close or open it. Never answered here; the watchdog's S7 sends Escape ("not
# now"), never Enter (the option order is random, see spl_lease_modal_res).

# The known dialogs, "<name>|<extended regex>"; the first match wins.
SPOOL_START_DIALOGS=(
  'Settings Warning|^[[:space:]]*Settings Warning[[:space:]]*$'
  'Settings Error|Continue without these settings|Exit and fix manually'
  'trust prompt|Is this a project you created or one you trust|Yes, I trust this folder|Do you trust the files|Do you trust the contents of this directory|Trust this folder\?|Trust and continue'
  'auto-mode offer|Make auto mode your default permission mode'
  'autocompact offer|(^|│)[[:space:]]*We recommend compacting earlier[[:space:]]*(│|$)'
  'bypass-permissions confirm|Yes, I accept'
  'auth/login|Not logged in|Select login method|[Pp]lease run /login|Invalid API key|OAuth token (has )?expired'
  'usage limit|[Uu]sage limit reached|limit reached[[:space:]]*·|limit resets|^[[:space:]]*(❯[[:space:]]*)?[0-9]\.[[:space:]]+(Stop and wait for limit to reset|Switch to usage credits)'
  'grok weekly limit|[Yy]ou hit your weekly limit|Buy more credits'
  'session ended|session .+ ended\. Pane kept open'
)

# spool_start_hint NAME: where to look for that dialog's cause, ", <hint>" or nothing.
spool_start_hint() {
  case "$1" in
    'Settings Warning') printf ', the allow rules in the agent user'"'"'s and the box user'"'"'s ~/.claude/settings.json' ;;
    'Settings Error') printf ', a settings file the session cannot read or parse (its path is on the screen): the agent user'"'"'s and the box user'"'"'s ~/.claude/settings.json and the .claude/settings*.json of its working dir, their file modes included' ;;
    'auto-mode offer') printf ', permissions.disableAutoMode in ~/.claude/settings.json' ;;
    'autocompact offer') printf ', claude'"'"'s offer to compact at 400k: Escape ("not now") answers it and changes nothing (the watchdog'"'"'s S7 sends it); no settings key turns it off' ;;
    'trust prompt') printf ', the agent user'"'"'s trust store for its working dir (trust-workdir.sh); grok and codex key a linked worktree on its main checkout, the dir the prompt names' ;;
    'auth/login') printf ', the agent user'"'"'s claude login' ;;
    'usage limit') printf ', its vendor'"'"'s login (claude'"'"'s for a claude seat) has no quota until its limit resets (the screen names when): the successor must be another vendor' ;;
    'grok weekly limit') printf ', grok has no quota until its weekly reset: the successor must be claude' ;;
  esac
}

spool_start_dialog() {
  local scr d esc=$'\033'
  scr="$(sed -E "s/${esc}\[[0-9;?]*[A-Za-z]//g")"
  for d in "${SPOOL_START_DIALOGS[@]}"; do
    if grep -qE -- "${d#*|}" <<<"$scr"; then printf '%s\n' "${d%%|*}"; return 0; fi
  done
  return 0
}

# The rows between the last two ─ rules, with the ❯ marker, the indent and the
# DIM ghost suggestion cut away. An empty box is "❯<NBSP>ESC[2mTry ...", three
# typed rows are "❯ a" / "  b" / "  c", and the slash menu draws ABOVE it
# (measured on a throwaway claude 2026-10-02).
# agy draws its running timers in a box of their own BELOW the prompt, one
# "● [17:34:10] Wait for c-844 running" row each (a-849 2026-10-10, n=1):
# those rows are skipped, and a box they alone filled is no box, so the
# prompt box above it is read. Every other row still counts.
spool_screen_input_box() {
  local esc=$'\033' nbsp=$'\302\240'
  sed -E "s/${esc}\[7m.*//; s/${esc}\[([0-9;]*;)?2m.*//; s/${esc}\[[0-9;]*[A-Za-z]//g; s/${nbsp}/ /g" |
    awk '/^ *● \[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] .* running *$/ { t = 1; next }
      /^─/ && t && n > 0 && r[n] == k { t = 0; next }
      { t = 0; l[++k] = $0 } /^─/ { r[++n] = k }
      END { if (n < 2) exit 1
        for (i = r[n - 1] + 1; i < r[n]; i++) {
          s = l[i]; sub(/^ */, "", s); sub(/^❯/, "", s); sub(/^ +/, "", s); sub(/ +$/, "", s)
          if (s != "") print s } }'
}

spool_start_check() {
  local pane="$1" wait="$2" cap="$3" gone="${4:-}" scr name t0=$SECONDS esc=$'\033'
  [[ "$wait" =~ ^[0-9]+$ ]] || { echo "the start check wait must be whole seconds, got '$wait'"; return 4; }
  while :; do
    scr="$("$cap" "$pane" 2>/dev/null || true)"
    if [[ -n "$scr" ]]; then
      # the dialog first: the not-logged-in footer shares a screen with a drawn box
      name="$(spool_start_dialog <<<"$scr")"
      [[ -n "$name" ]] && { printf '%s\n' "$name"; return 3; }
      spool_screen_input_box <<<"$scr" >/dev/null && return 0
      [[ -n "${START_CHECK_READY_RE:-}" ]] &&
        sed -E "s/${esc}\[[0-9;?]*[A-Za-z]//g" <<<"$scr" | grep -qE -- "$START_CHECK_READY_RE" && return 0
    fi
    if [[ -n "$gone" ]] && "$gone" "$pane"; then echo "the pane ended before an input box was drawn"; return 5; fi
    (( SECONDS - t0 < wait )) || break
    sleep "${START_CHECK_POLL:-1}"
  done
  echo "no input box within ${wait}s"
  return 4
}

# Did the launcher start its agent (SPL-7882)? A launcher that failed, or whose
# CLI ended, execs `bash --norc` so a human can read the window: the pane lives
# on with no agent in it, and no screen text says that for every kind. So the
# process tree under the pane is read, never the window title. /proc, because a
# run-as hop (sudo, su) puts the CLI under another user.
spool_pane_fell_to_shell() {  # ROOT_PID
  local argv=()
  { mapfile -d '' -t argv <"/proc/$1/cmdline"; } 2>/dev/null || return 1
  [[ "${#argv[@]}" -eq 2 && "${argv[0]##*/}" == bash && "${argv[1]}" == --norc ]]
}

# The program PID runs, as a bare name: argv[0], or the script an interpreter
# was given (node .../bin/qwen, python .../bin/vibe). A `-c` string is no
# script. A title the process set itself comes whole ("Vibe CLI").
_spool_pid_program() {  # PID
  local argv=() a
  { mapfile -d '' -t argv <"/proc/$1/cmdline"; } 2>/dev/null || return 1
  a="${argv[0]:-}"; a="${a##*/}"; a="${a%"${a##*[! ]}"}"
  case "$a" in
    sh|bash|dash|node|nodejs|bun|python|python[0-9]*)
      for a in "${argv[@]:1}"; do
        case "$a" in -c) return 1 ;; -*) ;; *) break ;; esac
      done
      a="${a##*/}" ;;
  esac
  printf '%s' "$a"
}

# The pid under ROOT_PID that is KIND's agent: its program or its comm names
# the kind (spool_cli_kind, the alias list the identity map reads too), or its
# program is the CLI binary a *_BIN names.
spool_pane_agent_pid() {  # ROOT_PID KIND [CLI]
  local pid prog comm want="${3:-$2}" REPLY
  declare -F spool_cli_kind >/dev/null || . "${BASH_SOURCE[0]%/*}/proc-owner.inc.sh" || return 1
  want="${want##*/}"
  while read -r pid; do
    prog="$(_spool_pid_program "$pid")"; comm=""
    { IFS= read -r comm <"/proc/$pid/comm"; } 2>/dev/null
    [[ -n "$prog" && "$prog" == "$want" ]] && { printf '%s\n' "$pid"; return 0; }
    for prog in "$prog" "$comm"; do
      spool_cli_kind "$prog"
      [[ "$REPLY" == "$2" ]] && { printf '%s\n' "$pid"; return 0; }
    done
  done < <(ps -eo pid=,ppid= | awk -v r="$1" '{ k[$2] = k[$2] " " $1 }
    END { q[n = 1] = r; for (i = 1; i <= n; i++) { print q[i]; m = split(k[q[i]], c, " "); for (j = 1; j <= m; j++) q[++n] = c[j] } }')
  return 1
}

spool_launch_error() {
  local esc=$'\033'
  sed -E "s/${esc}\[[0-9;?]*[A-Za-z]//g; s/[[:space:]]+$//" | grep -E '^(ERROR|FATAL|spool-harness): ?' | tail -1 | cut -c1-400
}
