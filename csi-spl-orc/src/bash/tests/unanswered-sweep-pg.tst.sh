#!/usr/bin/env bash
# do_spl_unanswered_sweep's hub query (_spl_sweep_rows_read) against a REAL
# throwaway Postgres carrying the real rdb migrations, as a NON-owner login so
# rdb 0014 row-level security binds and the operator scope is what lets it read
# every workspace. The fixture test (unanswered-sweep.tst.sh) proves the rules
# on hand-written rows; this one proves the SQL runs on the real schema and
# hands the classifier the rows it expects. Written after the first prd run
# failed on "column t.disabled_at does not exist" (2026-10-01): a column the
# fixtures assumed and no migration has.
#   1. the query runs on the migrated schema, one row per topic, two workspaces
#   2. the last message decides: human-last -> human, agent-last -> agent
#   3. an archived card -> archived; an archived channel -> archived channel
#   4. a DM carries no channel and its to_id; a body's tab/newline collapse
#   4b. a null channel after an agent post is thread; one with no agent stays dm
#   2b. a terminal-typed line (typed_by) is 'terminal', not a human post
#   5. CONTROL: the classifier lists exactly the open topic of each workspace
#   8. (and SPL-2423, rdb 0206: a humans-only channel is ai_off too)
#      SPL-1684 (rdb 0189): a channel whose AI agents switch is off (the
#      workspace default, or its own) is cstate ai_off and not listed; an
#      @agent dispatch in it and a channel switched on stay open
#   9. SPL-1718: a take line (do_spl_take) last is 'take' with the human post
#      before it as its anchor; a take is no reply, so a human post after
#      one keeps the oldest anchor; a real answer after a take is 'agent'.
#      CONTROL: an agent line that only starts "Taken by" is 'agent'
#  10. spec 042 (rdb 0278): a note to self (note_to_self) last is 'self' and
#      never the anchor: alone it has none and is not listed; after a still
#      unanswered real ask it is anchored on that ask, which is listed
#  11. spec 182 (5.2, 7.1.3): a loop prompt message (messages.loop_id set) is
#      never a topic's last line nor its anchor: after an agent answer the
#      topic stays 'agent', a lone loop prompt has no row, a human post after
#      one is anchored on itself; the classifier lists none of the loop
#      prompts. CONTROL: a planted copy without the loop_id filters lists
#      the loop prompt as unanswered
#  12. the loop_id guard: with messages.loop_id the read filters (11); with
#      the column dropped (a hub before rdb 0301) the same read runs, says so
#      once and lists the former loop prompt as a plain post. CONTROL: the
#      read with its schema probe skipped fails on the missing column
#  13. spec 179 (5.2 row 7): a paused topic (topic_pauses) is paused in
#      column 10 and the classifier never lists, re-sends or escalates it
#      (its stage-2 state entry is dropped, orch.md stays empty); the hub
#      pause / resume notice is never a last line nor an anchor, so after a
#      resume an answered topic lists nothing and a post written during the
#      pause is listed; a v=2 row cache is replaced (meta v=3) and a pause
#      and a resume each move their topic into the delta read. CONTROL: a
#      classifier reading paused as open escalates it to orch.md; a
#      signed post with the notice text is a post
#  14. spec 177 4.2 / 7.1 (SPL-7103): column 16 is the topic's priority
#      (topic_priorities, 3 unset); the report lists P1 first, then the
#      oldest, and is the same lines as before apart from the order; a
#      priority set moves its topic into the delta read. SWEEP_FORMAT=
#      metadata-json prints JSON with ids, seats, ages and priorities and no
#      body, even a non-spool_enc workspace's; it refuses DELIVER=1.
#      CONTROL: a classifier copy whose JSON keeps the text leaks the
#      planted SECRET-CUSTOMER-LINE
#   7. M3: columns 14/15 are the OLDEST human post after the last agent reply
#      (a burst after a reply: its first post; no reply: the topic's first;
#      agent last: empty), and the classifier ages the burst from it
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

grep -q 'disabled_at' "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" &&
  fail "the sweep SQL names disabled_at, which no tenants migration has" || pass "no disabled_at in the sweep SQL"

PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1 || ! command -v psql >/dev/null; then
  echo "SKIP: no cached $PG_IMAGE image or no psql; the SQL part is not run"
  (( fails == 0 )) && exit 0; exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-unanswered-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
psql_owner() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
# Spec 182 7.1.3: messages.loop_id is the L1 migration's (rdb 0301)
[[ "$(psql_owner -c "SELECT count(*) FROM information_schema.columns WHERE table_name = 'messages' AND column_name = 'loop_id'")" == 1 ]] ||
  { fail "the migrations carry no messages.loop_id"; exit 1; }
psql_owner -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
psql_owner -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }

# m <tenant> <task n> <msg n> <channel|''> <from> <to> <minutes ago> <body>
m() {
  local ch="NULL"; [[ -n "$4" ]] && ch="'$4'"
  psql_owner -c "INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
    VALUES ('$1', '10000000-0000-4000-8000-00000000000$3', '00000000-0000-4000-8000-00000000000$2', $ch, now(),
            CASE WHEN '$5' LIKE 'HUM-%' THEN 'box-wui' ELSE 'box-desk' END, '$5', 'box-desk', '$6', 'note', \$b\$$8\$b\$,
            '{}'::jsonb, 'sig', '\\x00', now() - interval '$7 minutes', now() + interval '30 days')" >/dev/null ||
    fail "seed $1 task $2 msg $3"
}
psql_owner <<'PSQL' >/dev/null || fail "seed tenants/channels"
INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('t1', decode(repeat('ab', 32), 'hex')), ('csi-rel', decode(repeat('ac', 32), 'hex'));
INSERT INTO channels (tenant_id, channel_id, name, created_by) VALUES ('t1', 'dev', 'dev', 'HUM-1'), ('t1', 'old', 'old', 'HUM-1'), ('csi-rel', 'development', 'development', 'HUM-27');
UPDATE channels SET archived_at = now(), archived_by = 'HUM-1' WHERE tenant_id = 't1' AND channel_id = 'old';
PSQL
m t1 1 1 dev HUM-2 box-desk 120 "agent first?"
m t1 1 2 dev CLE-5 HUM-2 110 "agent reply"
m t1 1 3 dev HUM-2 box-desk 100 "still broken"             # topic 1: human last
m t1 2 4 dev HUM-2 box-desk 100 "question"
m t1 2 5 dev CLE-5 HUM-2 90 "answer"                        # topic 2: agent last
m t1 3 6 dev HUM-2 box-desk 100 "archived card"             # topic 3: archived
m t1 4 7 old HUM-2 box-desk 100 "in an archived channel"    # topic 4: archived channel
m csi-rel 5 8 development HUM-27 box-desk 4000 "bug one"    # topic 5: the csi-rel shape, 3 days old
m csi-rel 6 9 "" HUM-27 CLE-7 60 "dm with	a tab
and a newline"                                              # topic 6: a DM to an agent
m t1 8 b "" c-003 HUM-10 50 "outage note with no channel"   # topic 8: agent, null channel
m t1 8 c "" HUM-10 ALL-0 40 "please fix this class of miss" # topic 8: human last, thread
m t1 9 d "" HUM-3 ALL-0 40 "two humans, no agent"           # topic 9: dm, reached nobody
m t1 e e dev CLE-5 HUM-2 20 "agent reply"                   # topic e: a burst after a reply
m t1 e 0 dev HUM-2 box-desk 6 "burst one"                    # topic e: the oldest unanswered
m t1 e f dev HUM-2 box-desk 2 "burst two"                    # topic e: human last, 2 min old
psql_owner -c "UPDATE messages SET archived_at = now(), archived_by = 'HUM-1' WHERE msg_id = '10000000-0000-4000-8000-000000000006'" >/dev/null
m t1 7 a dev CLE-5 box-desk 80 "typed in the terminal"     # topic 7: a terminal-typed line (specs/036)
psql_owner -c "UPDATE messages SET typed_by = 'HUM-2' WHERE msg_id = '10000000-0000-4000-8000-00000000000a'" >/dev/null || fail "seed typed_by"

env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$T/rows" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  _spl_sweep_rows_read "$OUT"' >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/rows")" == 10 ]] && [[ "$(cut -f1 "$T/rows" | sort -u | tr '\n' ' ')" == "csi-rel t1 " ]] &&
  pass "1. the query runs on the migrated schema as the runtime role: 10 topics, both workspaces" ||
  fail "1. rc=$rc rows=$(wc -l <"$T/rows" 2>/dev/null) $(cat "$T/o") $(cat "$T/rows" 2>/dev/null)"
col() { awk -F'\t' -v t="$1" -v c="$2" '$4 == "00000000-0000-4000-8000-00000000000" t { print $c }' "$T/rows"; }
[[ "$(col 1 9) $(col 1 5) $(col 1 13)" == "human 10000000-0000-4000-8000-000000000003 still broken" && "$(col 2 9)" == agent && -z "$(col 2 13)" ]] &&
  pass "2. the last message decides; an agent's body is not read"
[[ "$(col 7 9) $(col 7 7)" == "terminal HUM-2" && -z "$(col 7 13)" ]] && pass "2. a typed_by line is 'terminal', shown as its human" || fail "2. typed_by: $(col 7 9) $(col 7 7) $(col 7 13)" || fail "2. $(col 1 9) $(col 1 5) $(col 1 13) / $(col 2 9) $(col 2 13)"
[[ "$(col 3 10)" == archived && "$(col 4 11)" == archived && "$(col 1 10) $(col 1 11)" == "open live" ]] &&
  pass "3. archived card and archived channel are flagged; a live topic is open/live" || fail "3. $(col 3 10) $(col 4 11) $(col 1 10) $(col 1 11)"
[[ -z "$(col 6 3)" && "$(col 6 8)" == CLE-7 && "$(col 6 11)" == dm && "$(col 6 13)" == "dm with a tab and a newline" ]] &&
  pass "4. a DM: no channel, its to_id, whitespace collapsed to one line" || fail "4. '$(col 6 3)' $(col 6 8) $(col 6 11) '$(col 6 13)'"
[[ "$(col 8 11) $(col 8 9) $(col 8 8)" == "thread human ALL-0" && -z "$(col 8 3)" ]] &&
  pass "4b. a null channel after an agent post is thread, not dm" || fail "4b. thread: $(col 8 3) $(col 8 8) $(col 8 9) $(col 8 11)"
[[ "$(col 9 11) $(col 9 8)" == "dm ALL-0" && -z "$(col 9 3)" ]] &&
  pass "4b. a null channel with no agent stays dm" || fail "4b. dm: $(col 9 3) $(col 9 8) $(col 9 11)"

now_s="$(psql_owner -c "SELECT extract(epoch FROM now())::bigint")"
burst_first="$(psql_owner -c "SELECT extract(epoch FROM received_at)::bigint FROM messages WHERE msg_id = '10000000-0000-4000-8000-000000000000'")"
topic1_first="$(psql_owner -c "SELECT extract(epoch FROM received_at)::bigint FROM messages WHERE msg_id = '10000000-0000-4000-8000-000000000003'")"
[[ "$(col e 5) $(col e 15)" == "10000000-0000-4000-8000-00000000000f 10000000-0000-4000-8000-000000000000" && "$(col e 14)" == "$burst_first" ]] &&
  pass "7. a burst after an agent reply: the last row carries the burst's FIRST post (time and id)" ||
  fail "7. burst: last $(col e 5) first $(col e 14) $(col e 15) (want $burst_first ..000)"
[[ "$(col 1 15) $(col 1 14)" == "10000000-0000-4000-8000-000000000003 $topic1_first" && -z "$(col 2 14)$(col 2 15)$(col 7 14)" ]] &&
  [[ "$(col 5 15)" == 10000000-0000-4000-8000-000000000008 ]] &&
  pass "7. one human post after the reply is its own anchor; an agent-last or terminal-last row carries none" ||
  fail "7. anchors: t1 '$(col 1 14) $(col 1 15)' agent '$(col 2 14)$(col 2 15)' terminal '$(col 7 14)' csi-rel '$(col 5 15)'"
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" ENV=prd SWEEP_ROWS_FILE="$T/rows" SWEEP_TO=CLE-002 SWEEP_MIN_AGE=3 SWEEP_NOW="$now_s" HOME="$T/home" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  do_spl_unanswered_sweep' >"$T/o3" 2>&1
grep -q '^| open | t1 | #dev | 00000000-0000-4000-8000-00000000000e | .* | 6m | HUM-2 | burst two |' "$T/o3" &&
  pass "7. SWEEP_MIN_AGE=3: the burst (newest post 2 min old) is listed, aged 6m from its first" || fail "7. burst not listed: $(grep 0000000e "$T/o3")"
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" ENV=prd SWEEP_ROWS_FILE="$T/rows" SWEEP_TO=CLE-002 HOME="$T/home" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  do_spl_unanswered_sweep' >"$T/o" 2>&1
[[ "$(grep -c '^| open |' "$T/o")" == 4 ]] && grep -q '^| open | t1 | #dev | 00000000-0000-4000-8000-000000000001 |' "$T/o" &&
  grep -q '^| open | csi-rel | #development | 00000000-0000-4000-8000-000000000005 | .* | 2d18h | HUM-27 | bug one |' "$T/o" &&
  grep -q '^| open | csi-rel | dm CLE-7 |' "$T/o" &&
  grep -q '^| open | t1 | dm ALL-0 | 00000000-0000-4000-8000-000000000008 |' "$T/o" &&
  ! grep -q '^| open | .*00000000-0000-4000-8000-000000000009 |' "$T/o" &&
  pass "5. CONTROL: the classifier lists the open topics, including the null-channel follow-up, not the human-only DM" || fail "5. $(cat "$T/o")"
nb="$(sed -n '/^### Reached nobody/,/^###/p' "$T/o")"
grep -q '^| t1 | 00000000-0000-4000-8000-000000000009 | 10000000-0000-4000-8000-00000000000d | .* | HUM-3 |$' <<<"$nb" &&
  ! grep -q 'two humans, no agent' "$T/o" &&
  pass "6. the writer-only row (topic 9) is in the reached-nobody table, ids and seat only" || fail "6. reached nobody: $(cat "$T/o")"

# --- 8. SPL-1684: the AI agents switch -------------------------------------------
psql_owner <<'PSQL' >/dev/null || fail "8. seed the off workspace"
INSERT INTO tenants (tenant_id, root_pubkey, settings) VALUES ('mtx', decode(repeat('ad', 32), 'hex'), '{"channel_ai_agents": false}');
INSERT INTO channels (tenant_id, channel_id, name, created_by, ai_agents) VALUES ('mtx', 'rides', 'rides', 'HUM-5', NULL), ('mtx', 'ops', 'ops', 'HUM-5', true);
INSERT INTO channels (tenant_id, channel_id, name, created_by, ai_agents, humans_only_at) VALUES ('mtx', 'quiet', 'quiet', 'HUM-5', true, now());
PSQL
# m8 <task n> <msg n> <channel> <to>: a human post in mtx, 100 minutes old
m8() {
  psql_owner -c "INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
    VALUES ('mtx', '30000000-0000-4000-8000-00000000000$2', '20000000-0000-4000-8000-00000000000$1', '$3', now(), 'box-wui', 'HUM-5', 'box-desk', '$4',
            'note', 'car $1 is late', '{}'::jsonb, 'sig', '\\x00', now() - interval '100 minutes', now() + interval '30 days')" >/dev/null || fail "8. seed task $1"
}
m8 1 1 rides ALL-0   # the workspace default: off
m8 2 2 ops ALL-0     # the channel's own switch: on
m8 3 3 rides c-007   # an @agent dispatch in the off channel
m8 4 4 quiet ALL-0   # SPL-2423: a humans-only channel, its switch on
m8 5 5 quiet c-007   # ... an @agent there is no dispatch either
env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$T/rows8" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  _spl_sweep_rows_read "$OUT"' >"$T/o8" 2>&1 || fail "8. read: $(cat "$T/o8")"
c8() { awk -F'\t' -v t="20000000-0000-4000-8000-00000000000$1" '$4 == t { print $11 }' "$T/rows8"; }
[[ "$(c8 1) $(c8 2) $(c8 3) $(col 1 11)" == "ai_off live live live" ]] &&
  pass "8. off by the workspace default -> ai_off; own switch on, an @agent dispatch, another workspace -> live" ||
  fail "8. cstate: $(c8 1) $(c8 2) $(c8 3) t1 $(col 1 11)"
[[ "$(c8 4) $(c8 5)" == "ai_off ai_off" ]] &&
  pass "8. SPL-2423: a humans-only channel is ai_off, its @agent line too, whatever its switch" || fail "8. humans-only cstate: $(c8 4) $(c8 5)"
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" ENV=prd SWEEP_ROWS_FILE="$T/rows8" SWEEP_TO=CLE-002 HOME="$T/home" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  do_spl_unanswered_sweep' >"$T/o9" 2>&1
! grep -q '^| open | mtx | #rides | 20000000-0000-4000-8000-000000000001 |' "$T/o9" &&
  grep -q '^| open | mtx | #ops | 20000000-0000-4000-8000-000000000002 |' "$T/o9" &&
  grep -q '^| open | mtx | #rides | 20000000-0000-4000-8000-000000000003 |' "$T/o9" &&
  ! grep -q '^| open | mtx | #quiet |' "$T/o9" &&
  pass "8. the off channel's post is not listed; CONTROL: the on channel and the dispatch are" || fail "8. classify: $(cat "$T/o9")"

# --- 9. SPL-1718: a take is not the answer ------------------------------------
# m9 <task n> <msg n> <from> <to> <minutes ago> <body>: a line in t1 #dev
m9() {
  psql_owner -c "INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
    VALUES ('t1', '50000000-0000-4000-8000-0000000000$2', '40000000-0000-4000-8000-00000000000$1', 'dev', now(),
            CASE WHEN '$3' LIKE 'HUM-%' THEN 'box-wui' ELSE 'box-desk' END, '$3', 'box-desk', '$4', 'note', \$b\$$6\$b\$,
            '{}'::jsonb, 'sig', '\\x00', now() - interval '$5 minutes', now() + interval '30 days')" >/dev/null || fail "9. seed task $1 msg $2"
}
TAKE='Taken by c-002@box-a: I read the hub logs. I post the result here.'
m9 1 11 HUM-2 box-desk 30 "why is the deploy red"; m9 1 12 c-002 HUM-2 20 "$TAKE"
m9 2 21 HUM-2 box-desk 30 "question"; m9 2 22 c-002 HUM-2 25 "$TAKE"; m9 2 23 c-002 HUM-2 20 "the answer"
m9 3 31 HUM-2 box-desk 30 "question"; m9 3 32 c-002 HUM-2 20 "Taken by surprise: the cause is the cache"
m9 4 41 HUM-2 box-desk 40 "first ask"; m9 4 42 c-002 HUM-2 30 "$TAKE"; m9 4 43 HUM-2 box-desk 20 "any news?"
env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$T/rows9" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  _spl_sweep_rows_read "$OUT"' >"$T/o9r" 2>&1 || fail "9. read: $(cat "$T/o9r")"
c9() { awk -F'\t' -v t="40000000-0000-4000-8000-00000000000$1" -v c="$2" '$4 == t { print $c }' "$T/rows9"; }
[[ "$(c9 1 9) $(c9 1 15) $(c9 1 13)" == "take 50000000-0000-4000-8000-000000000011 " ]] &&
  pass "9. a take last is 'take', anchored on the human post before it, no body" || fail "9. take: '$(c9 1 9)' '$(c9 1 15)' '$(c9 1 13)'"
[[ "$(c9 2 9) $(c9 3 9)" == "agent agent" && -z "$(c9 2 15)$(c9 3 15)" ]] &&
  pass "9. a real answer after a take is 'agent'; CONTROL: a line that only starts 'Taken by' is 'agent'" || fail "9. agent: $(c9 2 9) $(c9 3 9) '$(c9 2 15)$(c9 3 15)'"
[[ "$(c9 4 9) $(c9 4 15)" == "human 50000000-0000-4000-8000-000000000041" ]] &&
  pass "9. a human post after a take keeps the anchor before the take" || fail "9. after take: $(c9 4 9) $(c9 4 15)"
# The clock is the DB's, 30 s past the seed: a row's epoch is ::bigint-rounded
# (up to 1 s late) and a wall clock read under a second after the seed made
# the 40-minute ask '39m' (wf 10 run 38472051929, SPL-1747).
now9=$(( $(psql_owner -c "SELECT floor(extract(epoch FROM now()))::bigint") + 30 ))
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" ENV=prd SWEEP_ROWS_FILE="$T/rows9" SWEEP_TO=CLE-002 SWEEP_MIN_AGE=3 SWEEP_TAKE_GRACE=10 SWEEP_NOW="$now9" HOME="$T/home" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  do_spl_unanswered_sweep' >"$T/o9" 2>&1
grep -q '^| open | t1 | #dev | 40000000-0000-4000-8000-000000000001 | .* | 30m | c-002 | (taken by c-002 20m ago, no answer since) |' "$T/o9" &&
  grep -q '^| open | t1 | #dev | 40000000-0000-4000-8000-000000000004 | .* | 40m | HUM-2 | any news? |' "$T/o9" &&
  ! grep -q '^| open | .*4000000[0-9-]*0000000000[23] |' "$T/o9" &&
  pass "9. the classifier lists the stalled take (aged from the ask) and the follow-up, not the answered ones" || fail "9. classify: $(grep 40000000 "$T/o9")"

# --- 10. spec 042: a note to self is no ask -----------------------------------
m9 5 51 HUM-2 ALL-0 20 "@HUM-2 send the zip file"
m9 6 61 HUM-2 box-desk 40 "is the release out"; m9 6 62 HUM-2 ALL-0 20 "@HUM-2 noted"
psql_owner -c "UPDATE messages SET note_to_self = true WHERE tenant_id = 't1'
  AND msg_id IN ('50000000-0000-4000-8000-000000000051', '50000000-0000-4000-8000-000000000062')" >/dev/null || fail "10. flag"
env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$T/rows9" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  _spl_sweep_rows_read "$OUT"' >"$T/o10r" 2>&1 || fail "10. read: $(cat "$T/o10r")"
[[ "$(c9 5 9) [$(c9 5 15)] $(c9 6 9) $(c9 6 15)" == "self [] self 50000000-0000-4000-8000-000000000061" ]] &&
  pass "10. a note to self last is 'self': alone no anchor, after an open ask anchored on the ask" || fail "10. rows: '$(c9 5 9)' '$(c9 5 15)' '$(c9 6 9)' '$(c9 6 15)'"
now10=$(( $(psql_owner -c "SELECT floor(extract(epoch FROM now()))::bigint") + 30 ))
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool10" ENV=prd SWEEP_ROWS_FILE="$T/rows9" SWEEP_TO=CLE-002 SWEEP_MIN_AGE=3 SWEEP_TAKE_GRACE=10 SWEEP_NOW="$now10" HOME="$T/home" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
  do_spl_unanswered_sweep' >"$T/o10" 2>&1
! grep -q '^| open | .*40000000-0000-4000-8000-000000000005 |' "$T/o10" &&
  grep -q '^| open | t1 | #dev | 40000000-0000-4000-8000-000000000006 | .* | 40m | HUM-2 | (asked before a note to self) |' "$T/o10" &&
  pass "10. the classifier skips the lone note to self and lists the ask before the other (aged 40m)" || fail "10. classify: $(grep '4000000[0-9-]*00000000000[56]' "$T/o10")"

# --- 11. spec 182: a loop prompt message is never an ask ---------------------
m9 7 71 HUM-2 box-desk 40 "deploy status?"; m9 7 72 c-002 HUM-2 30 "deployed"; m9 7 73 HUM-2 c-002 20 "summarise the topic"
m9 8 81 HUM-2 c-002 20 "summarise the topic"
m9 9 91 c-002 HUM-2 40 "deployed"; m9 9 92 HUM-2 c-002 30 "summarise the topic"; m9 9 93 HUM-2 box-desk 20 "and dev?"
psql_owner -c "UPDATE messages SET loop_id = '60000000-0000-4000-8000-000000000001' WHERE tenant_id = 't1'
  AND msg_id IN ('50000000-0000-4000-8000-000000000073', '50000000-0000-4000-8000-000000000081',
                 '50000000-0000-4000-8000-000000000092')" >/dev/null || fail "11. flag"
# sweep11 <func file> <rows out> <report out>: the read, then the classifier
sweep11() {
  env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$2" FUNC="$1" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$FUNC"
    _spl_sweep_rows_read "$OUT"' >"$3.r" 2>&1 || fail "11. read ($1): $(cat "$3.r")"
  local now11=$(( $(psql_owner -c "SELECT floor(extract(epoch FROM now()))::bigint") + 30 ))
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool11-$RANDOM" ENV=prd SWEEP_ROWS_FILE="$2" SWEEP_TO=CLE-002 SWEEP_MIN_AGE=3 SWEEP_TAKE_GRACE=10 SWEEP_NOW="$now11" HOME="$T/home" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
    do_spl_unanswered_sweep' >"$3" 2>&1
}
sweep11 "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/rows11" "$T/o11"
c11() { awk -F'\t' -v t="40000000-0000-4000-8000-00000000000$1" -v c="$2" '$4 == t { print $c }' "$T/rows11"; }
[[ "$(c11 7 9) $(c11 7 5) [$(c11 7 15)]" == "agent 50000000-0000-4000-8000-000000000072 []" ]] &&
  pass "11. a loop prompt after an agent answer: the answer is the last line, no anchor" || fail "11. after answer: '$(c11 7 9)' '$(c11 7 5)' '$(c11 7 15)'"
[[ -z "$(c11 8 4)" ]] && pass "11. a topic holding only a loop prompt has no row" || fail "11. lone loop prompt: $(c11 8 9) $(c11 8 5)"
[[ "$(c11 9 9) $(c11 9 15)" == "human 50000000-0000-4000-8000-000000000093" ]] &&
  pass "11. a human post after a loop prompt is anchored on itself, not on the loop prompt" || fail "11. anchor: '$(c11 9 9)' '$(c11 9 15)'"
! grep -q '^| open | .*40000000-0000-4000-8000-00000000000[78] |' "$T/o11" &&
  grep -q '^| open | t1 | #dev | 40000000-0000-4000-8000-000000000009 | .* | 20m | HUM-2 | and dev? |' "$T/o11" &&
  pass "11. the classifier lists no loop prompt; the human post after one is listed, aged 20m" || fail "11. classify: $(grep '4000000[0-9-]*00000000000[789]' "$T/o11")"
# CONTROL: the same sweep without its loop_id filters (a planted copy beside
# links to the real features/ and scripts/ dirs it resolves) lists the loop prompts.
mkdir -p "$T/p11/run"; ln -s "$PROJ_ROOT/src/bash/features" "$T/p11/features"; ln -s "$PROJ_ROOT/src/bash/scripts" "$T/p11/scripts"
grep -v 'loop_id IS NULL' "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" >"$T/p11/run/spl-unanswered-sweep.func.sh"
sweep11 "$T/p11/run/spl-unanswered-sweep.func.sh" "$T/rows11p" "$T/o11p"
grep -q '^| open | t1 | dm c-002 | 40000000-0000-4000-8000-000000000007 | .* | HUM-2 | summarise the topic |\|^| open | t1 | #dev | 40000000-0000-4000-8000-000000000007 | .* | HUM-2 | summarise the topic |' "$T/o11p" &&
  pass "11. CONTROL: without the filters the loop prompt is listed as unanswered (the checks above would be red)" ||
  fail "11. CONTROL: the planted copy did not list the loop prompt: $(grep 40000000-0000-4000-8000-000000000007 "$T/o11p")"

# --- 13. spec 179: a paused topic is never listed, re-sent or escalated ------
# m13 <task n> <msg nn> <from> <to> <minutes ago> <body> [<env_sig>]: a line in
# t1 #dev; env_sig '' with a HUM from is the hub's own unsigned note (6.2)
m13() {
  psql_owner -c "INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
    VALUES ('t1', '80000000-0000-4000-8000-0000000000$2', '70000000-0000-4000-8000-00000000000$1', 'dev', now(),
            CASE WHEN '$3' LIKE 'HUM-%' THEN 'box-wui' ELSE 'box-desk' END, '$3', 'box-wui', '$4', 'note', \$b\$$6\$b\$,
            '{}'::jsonb, '${7-sig}', '\\x00', now() - interval '$5 minutes', now() + interval '30 days')" >/dev/null || fail "13. seed task $1 msg $2"
}
PN='Agents paused on this discussion by @HUM-2 (2026-11-30 04:00 UTC). Running agents stop cleanly and open issues move to on-hold.'
RN='Agents resumed on this discussion by @HUM-2 (2026-11-30 04:10 UTC).'
pause13() { psql_owner -c "INSERT INTO topic_pauses (tenant_id, task_id, paused_by, paused_at) VALUES ('t1', '70000000-0000-4000-8000-00000000000$1', 'HUM-2', now() - interval '$2 minutes')" >/dev/null || fail "13. pause $1"; }
m13 1 11 HUM-2 ALL-0 40 "is the deploy green?"; m13 1 12 HUM-2 ALL-0 30 "$PN" ''; pause13 1 30
m13 2 21 HUM-2 ALL-0 40 "question"; m13 2 22 c-002 HUM-2 35 "the answer"; m13 2 23 HUM-2 ALL-0 30 "$PN" ''; m13 2 24 HUM-2 ALL-0 20 "$RN" ''
m13 3 31 HUM-2 ALL-0 40 "deploy?"; m13 3 32 HUM-2 ALL-0 35 "$PN" ''; m13 3 33 HUM-2 ALL-0 30 "still there?"; m13 3 34 HUM-2 ALL-0 20 "$RN" ''
m13 4 41 HUM-2 ALL-0 40 "$PN"      # CONTROL: the notice text with a signature is a box's post, not the hub's notice
read13() { # <func file> <rows out>
  env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$2" FUNC="$1" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$FUNC"
    _spl_sweep_rows_read "$OUT"' >"$2.r" 2>&1 || fail "13. read ($1): $(cat "$2.r")"
}
read13 "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/rows13"
c13() { awk -F'\t' -v t="70000000-0000-4000-8000-00000000000$1" -v c="$2" '$4 == t { print $c }' "$T/rows13"; }
[[ "$(c13 1 10) $(c13 1 9) $(c13 1 5)" == "paused human 80000000-0000-4000-8000-000000000011" ]] &&
  pass "13. a paused topic is 'paused' in column 10; its pause notice is not the last line" || fail "13. paused row: '$(c13 1 10)' '$(c13 1 9)' '$(c13 1 5)'"
[[ "$(c13 2 10) $(c13 2 9) $(c13 2 5)" == "open agent 80000000-0000-4000-8000-000000000022" ]] &&
  pass "13. after a resume the notices are skipped: the agent answer is the last line, nothing to list" || fail "13. resumed answered: '$(c13 2 10)' '$(c13 2 9)' '$(c13 2 5)'"
[[ "$(c13 3 10) $(c13 3 9) $(c13 3 5) $(c13 3 15)" == "open human 80000000-0000-4000-8000-000000000033 80000000-0000-4000-8000-000000000031" ]] &&
  pass "13. a human post during the pause is the last line after the resume, anchored on the ask before the pause" || fail "13. resumed open: '$(c13 3 10)' '$(c13 3 9)' '$(c13 3 5)' '$(c13 3 15)'"
[[ "$(c13 4 9) $(c13 4 5)" == "human 80000000-0000-4000-8000-000000000041" ]] &&
  pass "13. CONTROL: a signed post with the notice text is read as a post" || fail "13. signed notice text: '$(c13 4 9)' '$(c13 4 5)'"
# classify13 <func file> <outdir>: the classifier over rows13 with a state that
# holds the paused topic's item at stage 2, sent 3 h ago: open, it escalates
classify13() {
  mkdir -p "$2/lease"
  printf 't1|70000000-0000-4000-8000-000000000001|80000000-0000-4000-8000-000000000011\t2\t%s\t%s\n' "$((now13 - 10800))" "$((now13 - 10800))" >"$2/lease/unanswered.state"
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$2/spool" LEASE_DIR="$2/lease" ENV=prd FUNC="$1" SWEEP_MIN_AGE=3 SWEEP_RESEND=7200 SWEEP_NOW="$now13" \
    SWEEP_TO_ID=CLE-002 SWEEP_ORCH_ID=CLE-001 ENVN=prd OUT="$2" ROWS="$T/rows13" HOME="$T/home" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$FUNC"
    spl_sweep_classify "$ROWS" "$LEASE_DIR/unanswered.state" "$OUT"' >"$2/o" 2>&1 || fail "13. classify ($1): $(cat "$2/o")"
}
now13=$(( $(psql_owner -c "SELECT floor(extract(epoch FROM now()))::bigint") + 30 ))
classify13 "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/c13"
! grep -q '70000000-0000-4000-8000-000000000001' "$T/c13/report.md" "$T/c13/holder.md" "$T/c13/orch.md" &&
  [[ ! -s "$T/c13/orch.md" ]] && ! grep -q '70000000-0000-4000-8000-000000000001' "$T/c13/state.new" &&
  pass "13. the paused topic is not listed, not re-sent, not escalated (orch.md empty), its state entry dropped" ||
  fail "13. paused classify: $(cat "$T/c13/orch.md") / $(grep 70000000 "$T/c13/report.md" "$T/c13/state.new")"
grep -q '^| open | t1 | #dev | 70000000-0000-4000-8000-000000000003 | .* | 40m | HUM-2 | still there? |' "$T/c13/report.md" &&
  ! grep -q '70000000-0000-4000-8000-000000000002' "$T/c13/report.md" &&
  pass "13. after the resume the post written during the pause is listed (aged 40m); the answered topic is not" || fail "13. resumed classify: $(grep 7000000 "$T/c13/report.md")"
# CONTROL (the row's red control): a classifier that reads 'paused' as 'open'
# escalates the paused topic to orch.md
mkdir -p "$T/p13/run" "$T/p13/scripts"; ln -s "$PROJ_ROOT/src/bash/features" "$T/p13/features"
cp "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/p13/run/"
sed 's/topic in ("archived", "paused")/topic == "archived"/' "$PROJ_ROOT/src/bash/scripts/unanswered-sweep-classify.py" >"$T/p13/scripts/unanswered-sweep-classify.py"
classify13 "$T/p13/run/spl-unanswered-sweep.func.sh" "$T/c13p"
grep -q '^| ESC | t1 | #dev | 70000000-0000-4000-8000-000000000001 |' "$T/c13p/orch.md" &&
  pass "13. CONTROL: 'paused' read as 'open' escalates the paused topic to orch.md (the checks above would be red)" ||
  fail "13. CONTROL: the planted classifier did not escalate: $(cat "$T/c13p/orch.md")"
# the v=3 row cache: a v=2 cache is replaced by a full read; then a pause and
# a resume each move their topic into the delta
cache13() { # <lease dir> -> the read's rows=... line
  env PROJ_PATH="$PROJ_ROOT" RT_DSN="$RT_DSN" LEASE_DIR="$1" ENV=prd OUT="$1/out" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
    spl_via_proxy() { SPL_PROXY_DSN="$RT_DSN" "$@"; }
    spl_sweep_rows_cached "$OUT"' 2>"$1/err" || fail "13. cached read: $(cat "$1/err")"
  sed -n 's/^rows=//p' "$1/unanswered.rows.info"
}
L13="$T/l13"; mkdir -p "$L13"
cp "$T/rows13" "$L13/unanswered.rows"
printf 'env=prd\ndays=7\nnow=%s\nfull=%s\nv=2\n' "$((now13 - 60))" "$((now13 - 60))" >"$L13/unanswered.rows.meta"
r1="$(cache13 "$L13")"; v1="$(sed -n 's/^v=//p' "$L13/unanswered.rows.meta")"; sleep 1.1; r2="$(cache13 "$L13")"
[[ "$r1 $v1 $r2" == "full 4 delta" ]] && pass "13. a v=2 row cache is replaced by a full read (meta v=4), the next read is a delta" ||
  fail "13. cache: '$r1' v='$v1' then '$r2'"
k13() { awk -F'\t' -v t="70000000-0000-4000-8000-00000000000$2" '$4 == t { print $10 }' "$1"; }
# a long-quiet topic: its head older than the delta's since (SWEEP_OVERLAP)
m13 5 51 HUM-2 ALL-0 30 "old ask"
psql_owner -c "UPDATE topic_heads SET changed_at = now() - interval '1 hour' WHERE tenant_id = 't1' AND task_id = '70000000-0000-4000-8000-000000000005'" >/dev/null || fail "13. age head"
sleep 1.1; cache13 "$L13" >/dev/null; sleep 1.1
pause13 5 0; sleep 1.1
[[ "$(cache13 "$L13") $(k13 "$L13/unanswered.rows" 5)" == "delta paused" ]] && pass "13. a pause moves its topic into the delta read: 'paused'" ||
  fail "13. delta after pause: $(grep 70000000-0000-4000-8000-000000000005 "$L13/unanswered.rows")"
psql_owner -c "DELETE FROM topic_pauses WHERE tenant_id = 't1' AND task_id = '70000000-0000-4000-8000-000000000005'" >/dev/null || fail "13. resume"
m13 5 52 HUM-2 ALL-0 0 "$RN" ''; sleep 1.1
[[ "$(cache13 "$L13") $(k13 "$L13/unanswered.rows" 5)" == "delta open" ]] && pass "13. a resume (its notice) moves the topic into the delta read: 'open'" ||
  fail "13. delta after resume: $(grep 70000000-0000-4000-8000-000000000005 "$L13/unanswered.rows")"

# --- 14. spec 177: the topic's priority, and the body-free JSON ---------------
prio14() { psql_owner -c "INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at) VALUES ('$1', '$2', $3, 'HUM-2', now())
  ON CONFLICT (tenant_id, task_id) DO UPDATE SET priority = EXCLUDED.priority, set_at = EXCLUDED.set_at" >/dev/null || fail "14. prio $2"; }
T8=00000000-0000-4000-8000-000000000008; T6=00000000-0000-4000-8000-000000000006; SECRET_T=90000000-0000-4000-8000-000000000001
prio14 t1 "$T8" 1; prio14 csi-rel "$T6" 2
psql_owner -c "INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
  VALUES ('t1', '91000000-0000-4000-8000-000000000001', '$SECRET_T', 'dev', now(), 'box-wui', 'HUM-4', 'box-desk', 'box-desk', 'note',
          'SECRET-CUSTOMER-LINE card 4111', '{}'::jsonb, 'sig', '\\x00', now() - interval '50 minutes', now() + interval '30 days')" >/dev/null ||
  fail "14. seed the secret post"
read13 "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/rows14"
c14() { awk -F'\t' -v t="$1" '$4 == t { print NF, $16 }' "$T/rows14"; }
[[ "$(c14 "$T8") / $(c14 "$T6") / $(c14 00000000-0000-4000-8000-000000000001)" == "16 1 / 16 2 / 16 3" ]] &&
  awk -F'\t' -v t="$SECRET_T" '$4 == t && $13 ~ /SECRET-CUSTOMER-LINE/ { f = 1 } END { exit !f }' "$T/rows14" &&
  pass "14. column 16 is the topic's priority (set 1, set 2, unset 3); the non-spool_enc body is in the rows" ||
  fail "14. rows: '$(c14 "$T8")' '$(c14 "$T6")' '$(c14 00000000-0000-4000-8000-000000000001)'"
# run14 <rows> <out> [VAR=val ...]: the report-only sweep over those rows
run14() {
  local rows="$1" out="$2"; shift 2
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool14-$RANDOM" ENV=prd SWEEP_ROWS_FILE="$rows" SWEEP_TO=CLE-002 HOME="$T/home" "$@" bash -c '
    set -uo pipefail
    do_log() { if [[ "${RUN_STDOUT_IS_DATA:-0}" == 1 ]]; then echo "$*" >&2; else echo "$*"; fi; } # as run.sh
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
    do_spl_unanswered_sweep' >"$out" 2>"$out.err"
}
now14=$(( $(psql_owner -c "SELECT floor(extract(epoch FROM now()))::bigint") + 30 ))
run14 "$T/rows14" "$T/o14" SWEEP_NOW="$now14"
order14="$(sed -n '/^| open |/{s/^| open | [^|]* | [^|]* | \([0-9a-f-]*\) |.*/\1/p}' "$T/o14" | sed -n '/^[0-9a-f-]\{36\}$/p' | sed -n 1,3p | tr '\n' ' ')"
[[ "$order14" == "$T8 $T6 00000000-0000-4000-8000-000000000005 " ]] &&
  pass "14. the report lists P1, then P2, then the oldest of the rest (csi-rel bug one, 2d18h)" || fail "14. order: '$order14' $(cat "$T/o14")"
cut -f1-15 "$T/rows14" >"$T/rows14.15"
run14 "$T/rows14.15" "$T/o14b" SWEEP_NOW="$now14"
cmp -s <(LC_ALL=C sort "$T/o14") <(LC_ALL=C sort "$T/o14b") && ! cmp -s "$T/o14" "$T/o14b" &&
  pass "14. the markdown report is the same lines as a 15-column read, only reordered" ||
  fail "14. markdown drift: $(diff <(LC_ALL=C sort "$T/o14") <(LC_ALL=C sort "$T/o14b") | sed -n 1,6p)"
run14 "$T/rows14" "$T/j14" SWEEP_NOW="$now14" SWEEP_FORMAT=metadata-json
if python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d["format"] == "metadata-json"; o = {r["task_id"]: r for r in d["open"]}
assert o[sys.argv[2]]["priority"] == 1 and o[sys.argv[3]]["who"] == "HUM-4" and o[sys.argv[3]]["priority"] == 3, o
assert [r["task_id"] for r in d["open"]][:2] == [sys.argv[2], sys.argv[4]]' "$T/j14" "$T8" "$SECRET_T" "$T6" 2>"$T/j14.py"; then
  pass "14. SWEEP_FORMAT=metadata-json: stdout is one JSON object, P1 first, the secret topic listed by id, seat and priority"
else fail "14. json: $(cat "$T/j14.py") $(head -c 600 "$T/j14")"; fi
! grep -qE 'SECRET-CUSTOMER-LINE|4111|still broken|bug one|please fix|a tab and|taken by' "$T/j14" &&
  pass "14. redaction: no body, excerpt or take text in the JSON, spool_enc or not" || fail "14. redaction: a body is in the JSON: $(grep -oE 'SECRET[^\"]*|still broken|bug one' "$T/j14" | sed -n 1,3p)"
run14 "$T/rows14" "$T/j14d" SWEEP_NOW="$now14" SWEEP_FORMAT=metadata-json DELIVER=1; rc14=$?
[[ $rc14 -ne 0 && ! -s "$T/j14d" ]] && grep -q 'report only' "$T/j14d.err" &&
  pass "14. SWEEP_FORMAT=metadata-json with DELIVER=1 is refused, nothing printed" || fail "14. deliver json: rc=$rc14 $(cat "$T/j14d" "$T/j14d.err")"
# CONTROL: a classifier copy whose JSON items keep their text leaks the post
mkdir -p "$T/p14/run" "$T/p14/scripts"; ln -s "$PROJ_ROOT/src/bash/features" "$T/p14/features"
cp "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/p14/run/"
sed 's/^        stage=r.get("stage", ""),$/&\n        text=r["text"],/' "$PROJ_ROOT/src/bash/scripts/unanswered-sweep-classify.py" >"$T/p14/scripts/unanswered-sweep-classify.py"
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool14p" ENV=prd SWEEP_ROWS_FILE="$T/rows14" SWEEP_TO=CLE-002 HOME="$T/home" SWEEP_NOW="$now14" SWEEP_FORMAT=metadata-json \
  FUNC="$T/p14/run/spl-unanswered-sweep.func.sh" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
  source "$FUNC"
  do_spl_unanswered_sweep' >"$T/j14p" 2>&1
grep -q 'SECRET-CUSTOMER-LINE' "$T/j14p" &&
  pass "14. CONTROL: a JSON that keeps the text leaks SECRET-CUSTOMER-LINE (the redaction check above would be red)" ||
  fail "14. CONTROL: the planted classifier did not leak: $(head -c 400 "$T/j14p")"
# a priority set moves its topic into the delta read (meta v=4)
L14="$T/l14"; mkdir -p "$L14"; cache13 "$L14" >/dev/null; sleep 1.1
psql_owner -c "UPDATE topic_heads SET changed_at = now() - interval '1 hour' WHERE tenant_id = 't1' AND task_id = '00000000-0000-4000-8000-000000000001'" >/dev/null
prio14 t1 00000000-0000-4000-8000-000000000001 4; sleep 1.1
[[ "$(cache13 "$L14") $(awk -F'\t' '$4 == "00000000-0000-4000-8000-000000000001" { print $16 }' "$L14/unanswered.rows")" == "delta 4" ]] &&
  pass "14. a priority set moves its topic into the delta read: column 16 is 4" ||
  fail "14. delta after prio: $(grep 00000000-0000-4000-8000-000000000001 "$L14/unanswered.rows")"

# --- 12. the loop_id guard: a hub before rdb 0301 -----------------------------
[[ "$(grep -c 'loop_id is not on this hub' "$T/o11.r")" == 0 ]] &&
  pass "12. with the column the read keeps its filter and says nothing" || fail "12. with column: $(cat "$T/o11.r")"
psql_owner -c "ALTER TABLE messages DROP COLUMN loop_id CASCADE" >/dev/null || fail "12. drop column"
sweep11 "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" "$T/rows12" "$T/o12"
[[ "$(grep -c 'loop_id is not on this hub' "$T/o12.r")" == 1 ]] && ! grep -q 'does not exist' "$T/o12.r" &&
  [[ "$(awk -F'\t' '$4 == "40000000-0000-4000-8000-000000000008" { print $5 }' "$T/rows12")" == 50000000-0000-4000-8000-000000000081 ]] &&
  pass "12. without the column the read runs unfiltered, said once: the former loop prompt is a plain row" ||
  fail "12. no column: $(cat "$T/o12.r") / $(grep 40000000-0000-4000-8000-000000000008 "$T/rows12")"
# CONTROL: the read with its schema probe skipped (the filter always on) fails here
mkdir -p "$T/p12/run"; ln -s "$PROJ_ROOT/src/bash/features" "$T/p12/features"; ln -s "$PROJ_ROOT/src/bash/scripts" "$T/p12/scripts"
sed '/loop_id is not on this hub/d' "$PROJ_ROOT/src/bash/run/spl-unanswered-sweep.func.sh" >"$T/p12/run/spl-unanswered-sweep.func.sh"
env PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" OUT="$T/rows12p" FUNC="$T/p12/run/spl-unanswered-sweep.func.sh" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  source "$FUNC"
  _spl_sweep_rows_read "$OUT"' >"$T/o12p.r" 2>&1
grep -q 'loop_id does not exist' "$T/o12p.r" &&
  pass "12. CONTROL: unguarded, the read fails on the missing column (the check above would be red)" ||
  fail "12. CONTROL: the unguarded copy did not fail: $(cat "$T/o12p.r")"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
