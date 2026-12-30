# shellcheck shell=bash
# nowindow-procs.inc.sh - the vendor programs of the process table, also behind
# env, node, bun, deno or python (SPL-9999, spec 058 section 12.8). Sourced by
# nowindow-alert.inc.sh; needs LANE_VENDOR_CLIS and _lane_standin of
# spl-lane-map.func.sh (a sleep named claude is no vendor program, SPL-10141).

# The program ARGV runs, behind env, node, bun, deno or python: "<vendor cli>
# <its file, - for a module>" in NWA_CLI; 1 = no vendor's. A script is known by
# its package too: codex.js and cli-entry.js are names any program may have.
nwa_cli() {  # ARGV...
  local b="${1##*/}" by=""
  if [[ "$b" == env ]]; then
    shift
    while [[ "${1:-}" == -* || "${1:-}" == *=* ]]; do case "$1" in -u | -C | --unset | --chdir) shift ;; esac; shift || return 1; done
    b="${1:-}" b="${b##*/}"
  fi
  case "$b" in node | nodejs | bun | deno | python | python[0-9]*)
    by="$b"; shift
    while [[ "${1:-}" == -* || "$by ${1:-}" == @(bun|deno)\ run ]]; do
      case "$by $1" in
        python*\ -m | python*\ -[A-Za-z]*m) NWA_CLI="vibe -"; [[ "${2:-}" == vibe || "${2:-}" == vibe.* ]]; return ;;
        python*\ -c | *\ -e | *\ -p | *\ -pe | *\ --eval | *\ --print) return 1 ;;
        python*\ -[WX] | node*\ -[rC] | *\ --require | *\ --import | *\ --loader | *\ --experimental-loader | *\ --conditions) shift ;;
      esac
      shift || return 1
    done
    b="${1:-}" b="${b##*/}"
    case "${b:+${1##*/node_modules/}}" in
      @anthropic-ai/claude-code/*) b=claude ;; @openai/codex/*) b=codex ;;
      @qwen-code/qwen-code/*) b=qwen ;; @google/gemini-cli/*) b=gemini ;;
    esac ;;
  esac
  case "${1:-}" in */claude/versions/*) b=claude ;; */.grok/downloads/grok-*) b=grok ;; esac
  b="${b// /-}" NWA_CLI="${b// /-} ${1:-}"
  [[ -n "$b" && " $LANE_VENDOR_CLIS vibe-rs " == *" $b "* ]]
}

# "<pid> <cli> <its --name, - for none> <its file>" per vendor program. Wider
# than _lane_vendor_procs, which the lane map and the agent count read.
nwa_procs() {  # ROOT
  local f pid i name seen=0 NWA_CLI
  local -a argv=()
  for f in "$1"/[0-9]*/cmdline; do
    [[ -r "$f" ]] || continue
    seen=1 pid="${f%/cmdline}" name=-
    mapfile -d '' -t argv 2>/dev/null <"$f" && (( ${#argv[@]} )) && nwa_cli "${argv[@]}" && ! _lane_standin "$1" "${pid##*/}" || continue
    for (( i = 1; i + 1 < ${#argv[@]}; i++ )); do
      [[ "${argv[i]}" != --name ]] || { name="${argv[i + 1]//[^A-Za-z0-9@._-]/-}"; break; }
    done
    printf '%s %s %s %s\n' "${pid##*/}" "${NWA_CLI%% *}" "${name:--}" "${NWA_CLI#* }"
  done
  (( seen ))
}
