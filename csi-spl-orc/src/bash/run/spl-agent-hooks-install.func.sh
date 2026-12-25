#!/bin/bash
#------------------------------------------------------------------------------
# @description Register the agent hook (specs/093 7.2) in the agent user's
# @description claude settings: one entry per event (SessionStart,
# @description UserPromptSubmit, PreToolUse, PostToolUse, Stop, StopFailure: the
# @description turn an API error such as a usage limit ended), each running
# @description `spool-agent-hook.sh <event>` of THIS checkout. The entries sit
# @description beside the existing spool-mirror.py ones, which are never
# @description touched; every other key of the file is kept.
# @description Idempotent: our entries are replaced by the same ones, so a
# @description second run reports "nothing to change". Dry run unless
# @description DRY_RUN=0; a write keeps a copy <file>.bak.<utc> and the file's
# @description mode; a new file is 600 (SPL-9480).
# @description HOOKS_UNINSTALL=1 removes our entries instead (the rollback).
# @description A file that is not a JSON object is refused, never rewritten.
# @description Before it turns the hooks on or off it moves each seat's
# @description <spool root>/<id>/.hook-seen to .hook-seen.old and prints how
# @description many: a marker left from an earlier install would show the whole
# @description backlog since then as new; with none, mail over 1 hour old is one
# @description count line. Hooks on already (an entry of ours in the file): no
# @description marker is touched, an idle seat's unread mail stays unread. agy
# @description (a-) and vibe (m-) seats keep theirs, their hooks are not in this
# @description file. A marker that cannot be moved, or a settings file that
# @description cannot be written: the moved ones go back, rc 1 (SPL-9480).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param HOOKS_SETTINGS (optional) - default $HOME/.claude/settings.json (run it as the agent user)
# @param SPOOL_ROOT (optional) - default /var/spool-hub, where the seats' markers are
# @param HOOKS_UNINSTALL (optional) - 1 removes our entries
# @param HOOKS_ALLOW_WORKTREE (optional) - 1 allows DRY_RUN=0 from a linked worktree (tests only)
# @example ./run -a do_spl_agent_hooks_install
# @example DRY_RUN=0 ./run -a do_spl_agent_hooks_install
# @example DRY_RUN=0 HOOKS_UNINSTALL=1 ./run -a do_spl_agent_hooks_install
#------------------------------------------------------------------------------
do_spl_agent_hooks_install() {
  local dry="${DRY_RUN:-1}" un="${HOOKS_UNINSTALL:-0}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  do_require_bin python3 || return 1
  local f="${HOOKS_SETTINGS:-$HOME/.claude/settings.json}"
  local script="$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-agent-hook.sh"
  [[ -r "$script" ]] || { do_log "FATAL the hook $script is not readable"; return 1; }
  # The entries name THIS checkout's script: from a linked worktree (torn down
  # when its lane closes) they would point at nothing.
  declare -F cron_refuse_linked_worktree >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/cron-tagged-line.func.sh" || return 1
  cron_refuse_linked_worktree "$([[ "$un" == 1 ]] && echo 1 || echo "$dry")" "${HOOKS_ALLOW_WORKTREE:-0}" "run the install" "the paths below" || return 1
  local after rc root="${SPOOL_ROOT:-/var/spool-hub}" moved=()
  after="$(mktemp)"
  spl_agent_hooks_merge "$f" "$script" "$un" >"$after"; rc=$?
  if (( rc != 0 )); then rm -f "$after"; do_log "FATAL $f is not a JSON object - nothing changed"; return 1; fi
  if [[ -f "$f" ]] && cmp -s "$f" "$after"; then
    echo "OK hooks: nothing to change in $f"; rm -f "$after"; return 0
  fi
  if [[ "$dry" == 1 ]]; then echo "PLAN hooks: $f before -> after"; else echo "DO hooks: $f before -> after"; fi
  local src="$f"; [[ -f "$f" ]] || src=/dev/null
  diff -u --label before --label after "$src" "$after" | sed 's/^/  /'
  if [[ "$un" != 1 ]] && spl_agent_hooks_on "$f"; then
    echo "KEEP hooks: on already, no .hook-seen marker is touched"
  else
    spl_agent_hooks_markers_aside "$root" "$dry" || { rm -f "$after"; return 1; }
  fi
  if [[ "$dry" == 0 ]]; then
    mkdir -p "$(dirname "$f")" || { spl_agent_hooks_markers_back; rm -f "$after"; do_log "FATAL cannot create $(dirname "$f")"; return 1; }
    [[ -f "$f" ]] && cp -p "$f" "$f.bak.$(date -u +%Y%m%dT%H%M%SZ)"
    local mode
    mode="$(stat -L -c %a "$f" 2>/dev/null)" || mode=600
    if (umask 077; cat "$after" >"$f.tmp.$$") && chmod "$mode" "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; then
      echo "DONE hooks: $f"
    else
      spl_agent_hooks_markers_back
      rm -f "$f.tmp.$$" "$after"; do_log "FATAL cannot write $f"; return 1
    fi
  fi
  rm -f "$after"
}

# spl_agent_hooks_markers_aside <spool root> <dry>: every claude and grok seat's
# .hook-seen becomes .hook-seen.old, the count is printed; the moved paths go
# into the caller's moved=(). A link to a seat's dir is skipped, the dir itself
# is in the list. One that cannot be moved: the others go back, rc 1.
spl_agent_hooks_markers_aside() {
  local root="$1" dry="$2" m d n=0
  for m in "$root"/*/.hook-seen; do
    d="${m%/*}"
    [[ -e "$m" && ! -L "$d" ]] || continue
    case "${d##*/}" in a-*|m-*|AGY-*) continue ;; esac
    n=$((n + 1))
    [[ "$dry" == 0 ]] || continue
    if ! mv -Tf "$m" "$m.old"; then
      spl_agent_hooks_markers_back
      do_log "FATAL cannot move $m - the settings are unchanged"; return 1
    fi
    moved+=("$m")
  done
  echo "$([[ "$dry" == 0 ]] && echo DO || echo PLAN) hooks: $n old .hook-seen markers moved aside to .hook-seen.old in $root"
}

# spl_agent_hooks_markers_back: undo the move of the caller's moved=().
spl_agent_hooks_markers_back() {
  local m
  for m in "${moved[@]}"; do
    mv -Tf "$m.old" "$m" || do_log "WARN $m.old could not be moved back"
  done
}

# spl_agent_hooks_on <settings>: rc 0 when a hook entry of the file (not any
# other key) names spool-agent-hook.sh.
spl_agent_hooks_on() {
  python3 - "$1" <<'EOF_PY'
import json, sys
try:
    hooks = json.load(open(sys.argv[1])).get("hooks", {})
except FileNotFoundError:
    sys.exit(1)
sys.exit("spool-agent-hook.sh" not in json.dumps(hooks))
EOF_PY
}

# spl_agent_hooks_merge <settings> <hook script> <uninstall 0|1>: prints the
# settings with every entry naming spool-agent-hook.sh removed and, unless
# uninstalling, one fresh entry per event appended. The timeout is short on
# purpose: the hook's budget is 50 ms, and one that hangs must never hold a
# prompt, a tool call or a turn. The command is a no-op when the script is
# gone (a checkout mid-move), as the mirror entries are. Exit 1: not JSON.
spl_agent_hooks_merge() {
  python3 - "$1" "$2" "$3" <<'EOF_PY'
import json, shlex, sys
path, script, uninstall = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
EVENTS = ("SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "StopFailure")
try:
    d = json.load(open(path))
except FileNotFoundError:
    d = {}
except ValueError:
    sys.exit(1)
if not isinstance(d, dict) or not isinstance(d.get("hooks", {}), dict):
    sys.exit(1)
hooks = d.setdefault("hooks", {})
for ev in list(hooks):
    if isinstance(hooks[ev], list):
        hooks[ev] = [e for e in hooks[ev] if "spool-agent-hook.sh" not in json.dumps(e)]
        if not hooks[ev]:
            del hooks[ev]
if not uninstall:
    p = shlex.quote(script)
    for ev in EVENTS:
        cmd = f"[ -r {p} ] && exec bash {p} {ev}; exit 0"
        hooks.setdefault(ev, []).append({"hooks": [{"type": "command", "command": cmd, "timeout": 5}]})
if not hooks:
    del d["hooks"]
print(json.dumps(d, indent=2, ensure_ascii=False))
EOF_PY
}
