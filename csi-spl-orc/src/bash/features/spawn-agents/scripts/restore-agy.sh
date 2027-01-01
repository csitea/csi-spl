#!/usr/bin/env bash
# restore-agy.sh — resume an interrupted agy conversation (agy --conversation <ID>; there is no --resume).
# The agy adapter of restore-core.inc.sh (specs/048, SPL-1160); the core
# documents what every restore does.
#
# With no KICK_PROMPT (the boot restore gives none) the seat gets the core's
# composed kick, as a claude lane does: else it resumes and sits idle, waiting
# for background commands that died with the old process (SPL-10376).
#
# Usage: restore-agy.sh <TITLE> <RUNDIR> <SESSION_ID> [KICK_PROMPT]
set -uo pipefail
RESTORE_KIND=agy
RESTORE_ID_PREFIX=AGY
RESTORE_BIN_VAR=AGY_BIN
RESTORE_KICK_FLAG=--prompt-interactive
RESTORE_KICK_MODE=prompt
# shellcheck disable=SC2034  # both read by restore-core.inc.sh
[ -n "${4:-}" ] || {
  RESTORE_KICK_MODE=brief
  RESTORE_NOBRIEF_CLAUSE="Every background command you started before is dead, also one you still wait for: start it again if you need its result. Your task is the first message of this conversation (your seed): re-read it. "
}
restore_args() { printf "%s" "--conversation $1"; }
RESTORE_ARGS=restore_args
# spawn-agy.sh's own line: the API keys a restored lane must not see either
eval "$(sed -n '/^SPAWN_EXEC_PREFIX=/p' "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spawn-agy.sh")"
# shellcheck disable=SC2034  # read by the core
RESTORE_EXEC_PREFIX="${SPAWN_EXEC_PREFIX:?no SPAWN_EXEC_PREFIX line in spawn-agy.sh}"
_rs_core="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/restore-core.inc.sh"
# shellcheck source=restore-core.inc.sh
. "$_rs_core" || { echo "ERROR: cannot load $_rs_core" >&2; exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc; }
# spec 184 section 10 (SPL-6661): a restore decides again, from the quota now
# and the seat's own brief (resolved after the box env); nothing at all while agy_fallback.enabled is not true.
# shellcheck source=../lib/agy-fallback.inc.sh disable=SC2034 # RESTORE_EXTRA_FLAGS is read by the core
. "$_RS_DIR/../lib/agy-fallback.inc.sh" && RESTORE_EXTRA_FLAGS="$(spool_agy_fallback_flags "${1:-}")"
restore_main "$@"
