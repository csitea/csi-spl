#!/bin/bash
#------------------------------------------------------------------------------
# @description Read-only proof (SPL-8112, the SPL-7909 follow-up): does every
# @description `spool hub-run` process on this box run a build at or past SHA?
# @description For each process named spool with an argument exactly `hub-run`
# @description (or each pid of HUB_RUN_PIDS) it reads the workspace
# @description (SPOOL_TENANT in /proc/<pid>/environ) and the built commit
# @description (go version -m /proc/<pid>/exe: main.commit, else vcs.revision)
# @description and prints one line per process:
# @description   OK|OLD|UNREADABLE pid=<pid> workspace=<tenant|?> sha=<sha|none>
# @description OK: SHA is an ancestor of (or equal to) the built commit. OLD: it
# @description is not. UNREADABLE: no commit could be read (another user's
# @description process, a gone pid, a build with no commit) or the commit is
# @description not in this checkout (fetch first). Then one summary line,
# @description `n=<count> ok=<n> old=<n> unreadable=<n>`. rc 0 only when every
# @description process is OK and there is at least one; rc 1 otherwise. It
# @description changes nothing. Run it as root (or the processes' user) to read
# @description every process.
# @param SHA (required) - the fix commit (any rev this checkout resolves)
# @param HUB_RUN_PIDS (optional) - only these pids, space separated; default every spool hub-run
# @param HUB_RUN_PROC (optional, tests) - the proc root, default /proc
# @param HUB_RUN_BINREV (optional, tests) - a command printing "<commit> ..." of a binary; default spl_host_spool_bin_rev
# @example SHA=1f7b104079e22cc8eb872d19d0e241b2e1a49902 ./run -a do_spl_hub_run_build_check
# @example SHA=origin/master HUB_RUN_PIDS="1234 5678" ./run -a do_spl_hub_run_build_check
#------------------------------------------------------------------------------
do_spl_hub_run_build_check() {
  local want p ws s v n=0 ok=0 old=0 bad=0 proc="${HUB_RUN_PROC:-/proc}"
  local -a pids=()
  : "${SHA:?SHA must be set (the fix commit)}"
  want="$(git -C "$APP_PATH" rev-parse -q --verify "${SHA}^{commit}" 2>/dev/null)" ||
    { do_log "FATAL SHA '$SHA' is not a commit in $APP_PATH (fetch first)"; return 1; }
  if [[ -n "${HUB_RUN_PIDS:-}" ]]; then
    read -r -a pids <<<"$HUB_RUN_PIDS"
  else
    mapfile -t pids < <(spl_hub_run_pids "$proc")
  fi
  for p in "${pids[@]}"; do
    [[ "$p" =~ ^[0-9]+$ ]] || { do_log "FATAL bad pid in HUB_RUN_PIDS: '$p'"; return 1; }
    ws="$(spl_hub_run_tenant "$proc/$p")"
    s=""
    spl_hub_run_is_hub_run "$proc/$p" && s="$(spl_hub_run_built_sha "$proc/$p/exe")"
    v="$(spl_hub_run_verdict "$want" "$s")"
    echo "$v pid=$p workspace=${ws:-?} sha=${s:-none}"
    n=$((n + 1))
    case "$v" in OK) ok=$((ok + 1)) ;; OLD) old=$((old + 1)) ;; *) bad=$((bad + 1)) ;; esac
  done
  echo "n=$n ok=$ok old=$old unreadable=$bad"
  [[ "$n" -gt 0 ]] || { do_log "FAIL no spool hub-run process found: nothing proven"; return 1; }
  [[ "$ok" == "$n" ]]
}

# spl_hub_run_pids <proc> -> the pids whose comm is spool and whose command
# line has " hub-run" (the pgrep -x spool of the hand snippet, over <proc>)
spl_hub_run_pids() {
  local d
  for d in "$1"/[0-9]*; do
    [[ -d "$d" && "$(cat "$d/comm" 2>/dev/null)" == spool ]] || continue
    spl_hub_run_is_hub_run "$d" && echo "${d##*/}"
  done
}

# spl_hub_run_is_hub_run <proc/pid>: an argument after argv[0] is exactly
# "hub-run" (a message body that merely contains " hub-run" is not)
spl_hub_run_is_hub_run() {
  local x
  local -a a=()
  mapfile -d '' -t a 2>/dev/null <"$1/cmdline" || return 1
  for x in "${a[@]:1}"; do [[ "$x" == hub-run ]] && return 0; done
  return 1
}

# spl_hub_run_tenant <proc/pid> -> SPOOL_TENANT of its environment, or nothing
spl_hub_run_tenant() {
  tr '\0' '\n' <"$1/environ" 2>/dev/null | sed -n 's/^SPOOL_TENANT=//p' | sed -n 1p
}

# spl_hub_run_built_sha <exe> -> the 40-hex commit the binary was built from, or nothing
spl_hub_run_built_sha() {
  local s
  s="$(${HUB_RUN_BINREV:-spl_host_spool_bin_rev} "$1" 2>/dev/null | sed -n 1p)"
  s="${s%% *}"
  [[ "$s" =~ ^[0-9a-f]{40}$ ]] && echo "$s"
}

# spl_hub_run_verdict <want sha> <built sha|empty> -> OK|OLD|UNREADABLE
spl_hub_run_verdict() {
  [[ -n "$2" ]] || { echo UNREADABLE; return 0; }
  git -C "$APP_PATH" cat-file -e "$2^{commit}" 2>/dev/null || { echo UNREADABLE; return 0; }
  if git -C "$APP_PATH" merge-base --is-ancestor "$1" "$2" 2>/dev/null; then echo OK; else echo OLD; fi
}
