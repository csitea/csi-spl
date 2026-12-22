#!/usr/bin/env bash
# desk-cron-update.sh — move the self-updating <shared checkout>-desk-cron
# checkout to origin/<trunk> under its lock, fetching at most once per interval
# (SPL-8957). It runs EXACTLY the crontab prefix spl_desk_cron_update_pre
# prints (lib/bash/funcs/spl-desk-cron-lock.func.sh, SPL-8698), so a crontab
# line can call it in a few dozen characters instead of inlining ~440: the
# @reboot agent boot restore (boot gate + prefix + job) was 1159 chars, and
# Debian cron refuses a command over 1000.
#
#   desk-cron-update.sh <src> <trunk> [<lock wait s> [<fetch interval s>]]
#
# The prefix replaces this process (exec /bin/sh, the shell cron runs), so the
# checkout it moves can rewrite this file without the running shell reading a
# half-new script. Exit: the prefix's (0 moved; non-zero: the fetch, the lock
# or the checkout failed, as before the line goes on to its job); 2 usage.
set -uo pipefail
[ "$#" -ge 2 ] && [ "$#" -le 4 ] || { echo "usage: desk-cron-update.sh <src> <trunk> [<lock wait s> [<fetch interval s>]]" >&2; exit 2; }
[[ "$1" =~ ^/[A-Za-z0-9._/@-]+$ ]] || { echo "desk-cron-update: <src> must be a plain absolute path, got: '$1'" >&2; exit 2; }
[[ "$2" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "desk-cron-update: <trunk> is not a branch name: '$2'" >&2; exit 2; }
LIB="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs" && pwd)/spl-desk-cron-lock.func.sh"
# shellcheck source=../../../lib/bash/funcs/spl-desk-cron-lock.func.sh
source "$LIB" || { echo "desk-cron-update: cannot read $LIB" >&2; exit 2; }
PRE="$(DESK_CRON_LOCK_WAIT="${3:-}" DESK_CRON_FETCH_MIN_S="${4:-}" spl_desk_cron_update_pre "$1" "$2")"
exec /bin/sh -c "${PRE%; }"
