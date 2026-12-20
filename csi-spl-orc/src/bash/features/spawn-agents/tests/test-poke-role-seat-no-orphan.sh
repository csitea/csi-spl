#!/usr/bin/env bash
# SPL-8643: after a seat switch (a-001 -> c-001: c-001 is the one real dir,
# a-001 has no entry) the notice record of a send to a-001 ran `mkdir -p
# <root>/a-001/.pokes`. A real a-001 dir came back, and the spool binary's
# liveRoleSeat then kept every later mail to a-001 in that orphan, unread.
# The record and the retry queue of a switched-away letter now go to the
# live seat's .pokes, and mail to a-001 keeps landing in c-001's inbox.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
R="$SPOOL_ROOT"

gone() { test ! -e "$R/$1" -a ! -L "$R/$1"; }
inbox() { find "$R/$1/inbox" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
send() { SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send --from c-045 --to "$1" --kind note --body "$2" >/dev/null 2>&1; }

mkdir -p "$R/c-001"/{inbox,outbox,archive} "$R/c-045"/{inbox,outbox,archive}

. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
. "$T_FEAT/lib/spool-poke-queue.inc.sh"
spool_env_resolve

# 1. the queue dir of a switched-away letter is the live seat's
eq "1. a-001's queue dir is c-001's" "$R/c-001/.pokes" "$(spool_poke_queue_dir a-001)"
eq "1. c-001's queue dir is its own" "$R/c-001/.pokes" "$(spool_poke_queue_dir c-001)"
eq "1. a lane keeps its own" "$R/c-045/.pokes" "$(spool_poke_queue_dir c-045)"
eq "1. a seat with no live letter keeps its id" "$R/a-002/.pokes" "$(spool_poke_queue_dir a-002)"

# 2. the writers: spool-send.sh's notice record and the retry queue
spool_notice_record a-001 'SPOOL a-001: note from c-045' 'first after the switch'
check "2. the notice record made no a-001 entry" gone a-001
check "2. its line is in c-001's strip log" grep -q 'first after the switch' "$R/c-001/.pokes/notices.log"
e="$(spool_poke_queue_add a-001 'queued line')"
check "2. the retry queue made no a-001 entry" gone a-001
eq "2. the queued line is under c-001" "$R/c-001/.pokes" "${e%/*}"

# 3. mail to a-001 still lands in the live inbox (no orphan for liveRoleSeat)
send a-001 'after the record'
check "3. no a-001 entry after the send" gone a-001
eq "3. the send is in c-001's inbox" 1 "$(inbox c-001)"

# 4. an id with its own entry, or two live letters, keeps its id
mkdir -p "$R/a-003/inbox" "$R/c-003/inbox"
eq "4. a letter with its own dir keeps it" "$R/a-003/.pokes" "$(spool_poke_queue_dir a-003)"
mkdir -p "$R/g-002" "$R/c-002"
eq "4. two live letters: the id is kept" "$R/a-002/.pokes" "$(spool_poke_queue_dir a-002)"

t_done
