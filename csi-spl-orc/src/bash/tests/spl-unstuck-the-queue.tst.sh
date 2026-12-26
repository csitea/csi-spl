#!/usr/bin/env bash
# do_spl_unstuck_the_queue + do_spl_unstuck_the_queue_undo (SPL-8403): the
# input guards (hermetic), then the whole action against a REAL throwaway
# Postgres carrying the real rdb migrations (the rdb 0390 trigger included),
# connected as a NON-owner login so row-level security binds. The cloud
# steps are stubbed; spl_via_proxy hands the test DSN; spool-send is a stub
# that logs each note.
#
# Fixture (operator workspace op1, prefix OP; customer workspace w2, prefix CUS):
#   topics  T1=1 (OP-1=1), T2=2 (OP-2=2, lane c-101), T3=2 (OP-8=2, its own
#           change newer), T5=5 (OP-5=5), TA=2 archived (OP-6=2), TK=3 (the
#           key OP-10=3), TR=1 (role seat c-001's lane, OP-11=1), W1=1 (CUS-1=1)
#   issues  OP-7=3 and OP-12=4 link only the default discussion; OP-9=1 done
#   queue   A1 own 1 held by its After:, A2 ranked 1 by T1 with no placement,
#           A3 own 1 startable, A4 own 2, A5 own 5, K1 the key's row
#   lanes   c-101 live (OP-2), c-102 paused (OP-7), c-103 done, c-001 role (OP-11)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
MSG=0a0a0a0a-1111-4222-8333-444444444444
mkdir -p "$T/spool/dispatch" "$T/bk" "$T/home"
echo "c-003@boxb 1797588144" >"$T/spool/dispatch/lease"
cat >"$T/send.sh" <<'SH'
#!/usr/bin/env bash
to=""; while (( $# )); do case "$1" in --to) to="$2"; shift 2;; --body) body="$2"; shift 2;; *) shift;; esac; done
[[ "$to" == "c-102@boxb" && -e "$SEND_FAIL" ]] && exit 13
printf '%s\t%s\n' "$to" "$body" >>"$SEND_LOG"
SH

# act <env assignments...>: the action through ./run's dispatch path, sourced
# like the other orc tests; the cloud steps stubbed; output in $T/out.
act() {
  local action=do_spl_unstuck_the_queue
  [[ "${1:-}" == undo ]] && { action=do_spl_unstuck_the_queue_undo; shift; }
  env -u DRY_RUN -u AGENT_ID -u RUN_LOG_COMPACT -u RUN_STDOUT_IS_DATA -u UNSTUCK_ISSUE -u UNSTUCK_OWNER_MSG -u UNSTUCK_RUN \
    HOME="$T/home" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" ENV=dev SPOOL_ROOT="$T/spool" \
    SPL_UNSTUCK_DIR="$T/ledger" SPL_UNSTUCK_BACKUP_ROOT="$T/bk" SPL_UNSTUCK_SEND="$T/send.sh" \
    SEND_LOG="$T/sent.log" SEND_FAIL="$T/send-fail" TEST_DSN="${RT_DSN:-}" ACTION="$action" "$@" bash -c '
    set -uo pipefail
    if [[ -n "${REAL_DO_LOG:-}" ]]; then
      source <(awk '\''/^(do_log|_do_log_[a-z_]+)\(\) \{/ { p = 1 } p { print } p && /^}/ { p = 0 }'\'' "$PROJ_PATH/src/bash/run/run.sh")
      declare -F do_log _do_log_format_line >/dev/null || { echo "NO-REAL-DO-LOG"; exit 97; }
    else
      do_log() { echo "$*"; }
    fi
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-unstuck-the-queue*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { [[ -n "$TEST_DSN" ]] || { echo REACHED-CLOUD; return 1; }; SPL_CNF=x; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { :; }
    spl_via_proxy() { SPL_PROXY_DSN="$TEST_DSN" "$@"; }
    "$ACTION"' >"$T/out" 2>&1 </dev/null
}
guard() { # <label> <needle> <env assignments...>
  local label="$1" needle="$2"; shift 2
  act "$@"; local rc=$?
  [[ $rc -ne 0 ]] && grep -q -- "$needle" "$T/out" && ! grep -q REACHED-CLOUD "$T/out" \
    && pass "$label (refused before any cloud call)" || fail "$label: rc=$rc $(tail -n 5 "$T/out")"
}
guard "no UNSTUCK_ISSUE"              "UNSTUCK_ISSUE must be an issue key"  UNSTUCK_OWNER_MSG=$MSG
guard "a bad UNSTUCK_ISSUE"           "UNSTUCK_ISSUE must be an issue key"  UNSTUCK_ISSUE=spl-1 UNSTUCK_OWNER_MSG=$MSG
guard "no owner msg"                  "UNSTUCK_OWNER_MSG must be"           UNSTUCK_ISSUE=OP-10
guard "a bad DRY_RUN"                 "DRY_RUN must be 0 or 1"              UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=yes
guard "DRY_RUN=0 without AGENT_ID"    "needs AGENT_ID"                      UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=0
guard "DRY_RUN=0 with no dry run"     "needs a dry run of OP-10"            UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900
guard "undo of an unknown run"        "is no open run"                      undo UNSTUCK_RUN=unstuck-20261218T000000Z-OP-10 UNSTUCK_OWNER_MSG=$MSG
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG
grep -q "WHAT IT CHANGES - DRASTIC AND FLEET-WIDE" "$T/out" && grep -q "open unstuck runs: 0 of 3" "$T/out" \
  && pass "every run prints the header for the agent and the open-run count" || fail "banner: $(head -n 3 "$T/out")"

# --- against a real Postgres -------------------------------------------------
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "SKIP: no cached $PG_IMAGE image; the SQL part is not run"
  (( fails == 0 )) && { echo "PASS: all $(basename "$0") guard assertions (SQL part skipped)"; exit 0; }
  echo "FAIL: $fails assertion(s)"; exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool-bin"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-unstuck-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
# shellcheck source=wait-event.inc.sh
source "$HERE/wait-event.inc.sh"
wait_event 60 docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
psql_owner() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
psql_owner -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
psql_owner -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }

u() { printf '%08x-0000-4000-8000-%012d' "$1" "$1"; }  # a fixture uuid
aid() { printf '%s000000-0000-4000-8000-000000000000' "$1"; }  # a fixture ask id: a1 -> a1000000-...
T1=$(u 1) T2=$(u 2) T3=$(u 3) T5=$(u 5) TA=$(u 6) TK=$(u 10) TR=$(u 11) W1=$(u 21)
psql_owner <<SQL >/dev/null || { fail "fixture"; exit 1; }
INSERT INTO tenants (tenant_id, root_pubkey, is_operator) VALUES ('op1', decode(repeat('ab', 32), 'hex'), true),
  ('w2', decode(repeat('cd', 32), 'hex'), false);
INSERT INTO issue_counters (tenant_id, prefix, last_number) VALUES ('op1', 'OP', 20), ('w2', 'CUS', 5);
INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at) VALUES
  ('op1', '$T1', 1, 'HUM-10', now() - interval '2 days'), ('op1', '$T2', 2, 'HUM-10', now() - interval '2 days'),
  ('op1', '$T3', 2, 'HUM-10', now() - interval '2 days'), ('op1', '$T5', 5, 'HUM-10', now() - interval '2 days'),
  ('op1', '$TA', 2, 'HUM-10', now() - interval '2 days'), ('op1', '$TK', 3, 'HUM-10', now() - interval '2 days'),
  ('op1', '$TR', 1, 'HUM-10', now() - interval '2 days'), ('w2', '$W1', 1, 'HUM-20', now() - interval '2 days');
INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, files, msg, env_sig, env, expires_at, archived_at)
VALUES ('op1', '$TA', '$TA', now(), 'box-a', 'HUM-10', 'box-wui', 'HUM-10', 'note', 'old', '[]', '{}', 'sig', '\\x00', now() + interval '30 days', now()),
       ('op1', '$TK', '$TK', now(), 'box-a', 'HUM-10', 'box-wui', 'HUM-10', 'note', 'blocker', '[]', '{}', 'sig', '\\x00', now() + interval '30 days', NULL);
SQL
issue() { # <tenant> <number> <prio> <status> <topic or ''> [own change: 1]
  local disc="issue_discussion_default('$1')" own=NULL
  [[ -z "${5:-}" ]] || disc="'$5'"
  [[ "${6:-}" == 1 ]] && own="now() - interval '1 day'"
  psql_owner <<SQL >/dev/null || fail "issue $1/$2"
BEGIN;
INSERT INTO issues (tenant_id, number, title, status, priority, task_id, created_by, updated_by, priority_set_at, completed_at)
VALUES ('$1', $2, 'issue $2', '$4', $3, '$(u $((100 + $2)))', 'HUM-10', 'HUM-10', $own, CASE WHEN '$4' = 'done' THEN now() END);
INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES ('$1', $2, $disc);
COMMIT;
SQL
}
issue op1 1 1 wip "$T1"; issue op1 2 2 wip "$T2"; issue op1 5 5 todo "$T5"; issue op1 6 2 todo "$TA"
issue op1 7 3 todo ""; issue op1 8 2 wip "$T3" 1; issue op1 9 1 "done" "$T1"; issue op1 10 3 todo "$TK"
issue op1 11 1 wip "$TR"; issue op1 12 4 todo ""; issue w2 1 1 todo "$W1"
NODISC=0d15c0de-0000-4000-8000-000000009351  # a discussion nobody set: a queue row always names one (SPL-9351)
ask() { # <id8> <state> <own prio or NULL> <discussion or ''> <placement> <issue key> <hold>
  psql_owner <<SQL >/dev/null || fail "ask $1"
INSERT INTO fleet_asks (tenant_id, fleet, ask_id, kind, from_agent, state, writer_box, placement, issue_key, discussion, priority, priority_by, priority_at, hold_reason, enqueued_at)
VALUES ('op1', 'main', '$(aid "$1")', 'spawn', 'c-001', '$2', 'boxa', '$5', '$6', $(if [[ -n "$4" ]]; then echo "'$4'"; else echo "'$NODISC'"; fi), $3, CASE WHEN $3 IS NULL THEN NULL ELSE 'HUM-10' END,
        CASE WHEN $3 IS NULL THEN NULL ELSE now() - interval '1 hour' END, NULLIF('$7', ''), now());
SQL
}
ask a1 queued 1 "" claude:a1 OP-12 "held: waiting on lane-x (OP-99): not landed"
ask a2 queued NULL "$T1" "" OP-1 ""
ask a3 queued 1 "" claude:a3 OP-7 ""
ask a4 queued 2 "" claude:a4 OP-2 ""
ask a5 queued 5 "" claude:a5 OP-5 ""
ask a6 queued 5 "$T2" claude:a6 OP-5 ""
ask c1 queued NULL "$TK" claude:c1 OP-10 ""
lane() { # <agent> <box> <state> <issue> <topic>
  psql_owner -c "INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, topic, state, writer_box, issue_key)
                 VALUES ('op1', 'main', '$1', '$2', '$5', '$3', '$2', '$4')" >/dev/null || fail "lane $1"
}
lane c-101 boxa live OP-2 "$T2"; lane c-102 boxb paused OP-7 none; lane c-103 boxa "done" OP-1 "$T1"; lane c-001 boxa live OP-11 "$TR"

snap() { psql_owner -c "SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (
  SELECT tenant_id || task_id || priority || set_by || set_at AS x FROM topic_priorities UNION ALL
  SELECT tenant_id || number || priority || coalesce(priority_set_at::text, '-') || updated_by FROM issues UNION ALL
  SELECT ask_id || coalesce(priority::text, '-') || coalesce(priority_by, '-') FROM fleet_asks) s"; }
iprio() { psql_owner -c "SELECT priority FROM issues i JOIN issue_counters c USING (tenant_id) WHERE c.prefix || '-' || i.number = '$1'"; }
tprio() { psql_owner -c "SELECT priority FROM topic_priorities WHERE task_id = '$1'"; }
aprio() { psql_owner -c "SELECT coalesce(priority::text, '-') FROM fleet_asks WHERE ask_id = '$(aid "$1")'"; }
# The rank the hub reads (store askFillPriorities): own vs discussion, newer write wins, own wins a tie.
aeff() { psql_owner -c "SELECT CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at)
  THEN a.priority ELSE coalesce(tp.priority, 3) END FROM fleet_asks a LEFT JOIN topic_priorities tp
  ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion WHERE a.ask_id = '$(aid "$1")'"; }
S0="$(snap)"

# --- refusals in the SQL -------------------------------------------------------
act UNSTUCK_ISSUE=OP-999 UNSTUCK_OWNER_MSG=$MSG; rc=$?
[[ $rc -ne 0 ]] && grep -q "OP-999 is no open issue" "$T/out" && pass "an unknown key is refused" || fail "unknown key: rc=$rc $(tail -n 4 "$T/out")"
act UNSTUCK_ISSUE=OP-9 UNSTUCK_OWNER_MSG=$MSG; rc=$?
[[ $rc -ne 0 ]] && grep -q "OP-9 is no open issue" "$T/out" && pass "a closed (done) key is refused" || fail "done key: rc=$rc $(tail -n 4 "$T/out")"
psql_owner -c "INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES ('op1', 2, '$TK')" >/dev/null
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG; rc=$?
[[ $rc -ne 0 ]] && grep -q "REFUSED issue op1/OP-2 would go to 1 with topic $TK" "$T/out" && grep -q "would raise its topics" "$T/out" \
  && pass "a pinned topic that another open issue links is refused and named (CONFLICT)" || fail "conflict: rc=$rc $(grep -E 'REFUSED|ERROR' "$T/out")"
psql_owner -c "DELETE FROM issue_discussions WHERE tenant_id = 'op1' AND number = 2 AND task_id = '$TK'" >/dev/null
[[ "$(snap)" == "$S0" ]] && pass "the refused runs changed nothing" || fail "a refused run wrote"

# --- the dry run -----------------------------------------------------------------
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG; rc=$?
if [[ $rc -eq 0 ]] && grep -q "PLAN rows(A)=2 own-ranked asks(B)=2 topics(B)=5 open issues 1-4(B)=7 pin topics(C)=1" "$T/out" \
   && grep -q "OK DRY_RUN rolled back" "$T/out" && [[ "$(snap)" == "$S0" ]]; then
  pass "DRY_RUN=1 plans A=2 own=2 topics=5 issues=7 pin=1 and writes nothing"
else
  fail "dry: rc=$rc $(grep -E 'PLAN|ERROR|FATAL|REFUSED' "$T/out")"
fi
grep -q "A   row $(aid a1) (claude:a1) cannot start: After: not landed (held: waiting on lane-x (OP-99)) -> own priority 2" "$T/out" \
  && grep -q "A   row $(aid a2) (-) cannot start: no placement" "$T/out" && ! grep -q "row $(aid a3)" "$T/out" \
  && pass "step A lists the two unstartable priority-1 rows with their reason, not the startable one" || fail "AROW: $(grep '^A ' "$T/out")"
grep -q "C   topic op1/$TK (after the shift: 4) -> 1, raised through the issue-to-discussion follow" "$T/out" \
  && pass "the dry run names the topic the key raises" || fail "PIN: $(grep '^C ' "$T/out")"
grep -q "WOULD-TELL c-101@boxa lane OP-2: priority 2 -> 3" "$T/out" && grep -q "WOULD-TELL c-102@boxb lane OP-7: priority 3 -> 4" "$T/out" \
  && grep -q "WOULD-TELL c-001@boxa lane OP-11: priority 1 -> 1 (role seat, stays 1)" "$T/out" && ! grep -q "c-103" "$T/out" \
  && grep -q "WOULD-TELL the dispatch lease holder c-003@boxb and the orchestrator" "$T/out" && [[ ! -e "$T/sent.log" ]] \
  && pass "the dry run prints the would-send list (live + paused lanes, role seat FYI, holder, orch) and sends nothing" \
  || fail "would-tell: $(grep WOULD "$T/out")"

# RED control: a dry-run plan that no longer matches is refused at DRY_RUN=0.
plan="$T/ledger/plan-dev-OP-10-$MSG.txt"; good="$(cat "$plan")"
echo "9,9,9,9,9" >"$plan"
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900; rc=$?
[[ $rc -ne 0 ]] && grep -q "count mismatch: the dry run planned 9,9,9,9,9" "$T/out" && [[ "$(snap)" == "$S0" ]] \
  && [[ -z "$(ls -A "$T/bk")" ]] && pass "the guard refuses a count mismatch: nothing written, no backup left" \
  || fail "mismatch: rc=$rc $(grep -E 'ERROR|FATAL' "$T/out")"
echo "$good" >"$plan"

# --- the real run ----------------------------------------------------------------
touch "$T/send-fail"
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900; rc=$?
[[ $rc -eq 0 ]] && grep -q "OK dev: run unstuck-.*-OP-10 committed" "$T/out" && pass "DRY_RUN=0 commits" || fail "real: rc=$rc $(tail -n 8 "$T/out")"
RUN="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
want="T1=2 T2=3 T3=3 T5=5 TA=2 TK=1 TR=1 W1=2"
got="T1=$(tprio $T1) T2=$(tprio $T2) T3=$(tprio $T3) T5=$(tprio $T5) TA=$(tprio $TA) TK=$(tprio $TK) TR=$(tprio $TR) W1=$(tprio $W1)"
[[ "$got" == "$want" ]] && pass "topics: n+1 below 5, 5 stays 5, the archived one and the role seat's untouched, the key's pinned to 1" \
  || fail "topics: $got (want $want)"
want="OP-1=2 OP-2=3 OP-5=5 OP-6=3 OP-7=4 OP-8=3 OP-9=1 OP-10=1 OP-11=1 OP-12=5 CUS-1=2"
got=""; for k in OP-1 OP-2 OP-5 OP-6 OP-7 OP-8 OP-9 OP-10 OP-11 OP-12 CUS-1; do got+="${got:+ }$k=$(iprio $k)"; done
[[ "$got" == "$want" ]] && pass "issues: trigger-moved ones once (OP-1, OP-2 no double shift), the rest +1, 5 stays, done and role seat untouched" \
  || fail "issues: $got (want $want)"
p1="$(psql_owner -c "SELECT string_agg(c.prefix || '-' || i.number, ' ' ORDER BY i.number) FROM issues i JOIN issue_counters c USING (tenant_id)
  WHERE i.priority = 1 AND i.status NOT IN ('done', 'diss')")"
[[ "$p1" == "OP-10 OP-11" ]] && pass "UNSTUCK_ISSUE is the only open priority-1 issue (role seat OP-11 aside)" || fail "open p1: $p1"
got="a1=$(aprio a1) a2=$(aprio a2) a3=$(aprio a3) a4=$(aprio a4) a5=$(aprio a5) c1=$(aprio c1)"
[[ "$got" == "a1=2 a2=2 a3=2 a4=3 a5=5 c1=1" ]] && pass "queue rows: unstartable -> 2, own-ranked n+1, 5 stays, the key's row own 1" || fail "asks: $got"
got="$(aprio a6)/$(aeff a6)"
[[ "$got" == "5/5" ]] && pass "an own-5 row whose discussion shifts stays ranked 5 (restamped, R7 W1)" || fail "own-5 row with a shifted discussion: own/rank $got (want 5/5)"
wr="$(psql_owner -c "SELECT (SELECT count(*) FROM fleet_asks WHERE priority_by = '$MSG unstuck-the-queue') || ' '
  || (SELECT count(*) FROM topic_priorities WHERE set_by = '$MSG unstuck-the-queue') || ' '
  || (SELECT count(*) FROM issues WHERE updated_by = '$MSG unstuck-the-queue')")"
[[ "$wr" == "6 5 8" ]] && pass "every write records the owner msg id as its writer (6 queue rows, 5 topics, 8 issues)" || fail "writers: $wr"
# PRIO-01 first (SPL-8310) over the hub's own list of the queue after the run.
list="$(psql_owner -c "SELECT json_agg(json_build_object('ask_id', a.ask_id, 'state', a.state, 'priority',
  CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN a.priority ELSE coalesce(tp.priority, 3) END))
  FROM fleet_asks a LEFT JOIN topic_priorities tp ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion")"
held="$(env PROJ_PATH="$PROJ_ROOT" ROWS="$list" bash -c 'do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-spawn-queue.func.sh"
  spl_spawn_q_p1_pre() { SPL_SPAWN_P1_EXEMPT=""; }
  spl_spawn_q_p1_r "$ROWS" >/dev/null; ahead="$REPLY"
  for r in $(jq -c ".[]" <<<"$ROWS"); do REPLY="$ahead"; spl_spawn_q_p1_holds "$r" && jq -r .ask_id <<<"$r"; done | cut -c1-2 | sort | paste -sd" "')"
[[ "$held" == "a1 a2 a3 a4 a5 a6" ]] && pass "PRIO-01 first holds every row at priority 2 or lower; the key's row c1 places" || fail "p1 hold: '$held'"
for f in topic_priorities issues fleet_asks; do [[ -s "$T/bk/$RUN/$f.before.csv" ]] || fail "no backup $f"; done
grep -q ",$T1,1,HUM-10," "$T/bk/$RUN/topic_priorities.before.csv" && pass "the backup CSVs hold the values before the run" || fail "backup content"
grep -q "undo (owner's order only, refused while a later run is open): ENV=dev UNSTUCK_RUN=$RUN" "$T/out" && pass "the run prints the exact undo" || fail "no undo line"

# --- step D ------------------------------------------------------------------------
grep -q "^c-101@boxa	FLEET PRIORITY SHIFT: a new fleet blocker OP-10 \"issue 10\" was found and is now the only priority 1 (owner msg $MSG). Your lane OP-2 moved from priority 2 to 3. Finish or park" "$T/sent.log" \
  && grep -q "^c-001@boxa	.*Your lane OP-11 is a role seat: it stays at priority 1" "$T/sent.log" \
  && grep -q "^c-003@boxb	.*NOT reached: c-102@boxb" "$T/sent.log" && grep -q "^orchestrator	" "$T/sent.log" \
  && grep -q "WARN step D: 1 note(s) NOT delivered: c-102@boxb - the DB step stands" "$T/out" \
  && pass "step D: one note per live or paused lane agent, the role seat FYI, holder and orch; a failed send is listed, the commit stands" \
  || fail "tell: $(cat "$T/sent.log") $(grep 'step D' "$T/out")"
rm -f "$T/send-fail"; S1="$(snap)"; n1="$(wc -l <"$T/sent.log")"
act UNSTUCK_ISSUE=OP-10 UNSTUCK_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900; rc=$?
[[ $rc -eq 0 && "$(snap)" == "$S1" && "$(wc -l <"$T/sent.log")" == $((n1 + 1)) ]] && grep -q "^c-102@boxb" "$T/sent.log" \
  && pass "the same inputs again write nothing and send only the failed note (no duplicate)" || fail "rerun: rc=$rc $(tail -n 4 "$T/out")"

# --- stacking: at most 3 open runs; undo newest first ----------------------------
M2=0b0b0b0b-1111-4222-8333-444444444444 M3=0c0c0c0c-1111-4222-8333-444444444444 M4=0d0d0d0d-1111-4222-8333-444444444444
for km in "OP-12 $M2" "OP-7 $M3"; do
  set -- $km
  act UNSTUCK_ISSUE=$1 UNSTUCK_OWNER_MSG=$2 && act UNSTUCK_ISSUE=$1 UNSTUCK_OWNER_MSG=$2 DRY_RUN=0 AGENT_ID=c-900 || fail "run $1: $(grep -E 'ERROR|FATAL' "$T/out")"
done
[[ "$(iprio OP-7)" == 1 && "$(iprio OP-12)" == 2 && "$(iprio OP-10)" == 3 ]] && pass "stacked runs: each new key is the only 1, the older keys move n+1" \
  || fail "stack: OP-7=$(iprio OP-7) OP-12=$(iprio OP-12) OP-10=$(iprio OP-10)"
S3="$(snap)"
act UNSTUCK_ISSUE=OP-2 UNSTUCK_OWNER_MSG=$M4; rc=$?
[[ $rc -ne 0 ]] && grep -q "open unstuck runs: 3 of 3" "$T/out" && grep -q "3 unstuck runs are open (their issues: OP-10, OP-12, OP-7)" "$T/out" \
  && [[ "$(snap)" == "$S3" ]] && pass "a 4th run is refused and names the 3 open ones" || fail "4th: rc=$rc $(grep -E 'open unstuck|ERROR' "$T/out")"
act undo UNSTUCK_RUN=$RUN UNSTUCK_OWNER_MSG=$M4 DRY_RUN=0; rc=$?
[[ $rc -ne 0 ]] && grep -q "a later run is still open on dev" "$T/out" && pass "an undo is refused while a later run is open" || fail "undo order: rc=$rc $(tail -n 2 "$T/out")"
R3="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
act undo UNSTUCK_RUN=$R3 UNSTUCK_OWNER_MSG=$M4; rc=$?
[[ $rc -eq 0 && "$(snap)" == "$S3" ]] && grep -q "OK DRY_RUN rolled back: nothing was restored" "$T/out" && pass "the undo dry run restores nothing" || fail "undo dry: $(tail -n 3 "$T/out")"
act undo UNSTUCK_RUN=$R3 UNSTUCK_OWNER_MSG=$M4 DRY_RUN=0; rc=$?
[[ $rc -eq 0 && "$(iprio OP-7)" == 5 && "$(iprio OP-12)" == 1 && "$(iprio OP-10)" == 2 ]] && grep -q $'\tundone\t' "$T/ledger/ledger.tsv" \
  && pass "the undo of the newest run puts back its own shift and pin, from its backup" \
  || fail "undo: rc=$rc OP-7=$(iprio OP-7) OP-12=$(iprio OP-12) OP-10=$(iprio OP-10) $(tail -n 4 "$T/out")"
psql_owner -c "UPDATE issues SET status = 'done', completed_at = now() WHERE tenant_id = 'op1' AND number = 10" >/dev/null
act UNSTUCK_ISSUE=OP-2 UNSTUCK_OWNER_MSG=$M4; rc=$?
[[ $rc -eq 0 ]] && grep -q "LEDGER run of OP-10 closes" "$T/out" && pass "a run whose key landed (done) closes and stops counting" || fail "close: $(grep -E 'LEDGER|ERROR' "$T/out")"

# --- through the REAL do_log of run.sh (SPL-9556: a caller local named msg took
# its write, so the plan file and every writer carried a log line) -------------
RM=0e0e0e0e-1111-4222-8333-444444444444 RU=0f0f0f0f-1111-4222-8333-444444444444
real() { REAL_DO_LOG=1 LOG_DIR="$T/log" act "$@"; }
rm -f "$T/ledger"/plan-*
real UNSTUCK_ISSUE=OP-2 UNSTUCK_OWNER_MSG=$RM || fail "real do_log trial: $(tail -n 5 "$T/out")"
grep -qF "[INFO]" "$T/out" && pass "real do_log: the trial ran through run.sh's do_log" || fail "real do_log: no [INFO] line in $(tail -n 3 "$T/out")"
[[ "$(cd "$T/ledger" && ls plan-* 2>&1)" == "plan-dev-OP-2-$RM.txt" ]] && pass "real do_log: the trial's plan file is named by the owner msg" \
  || fail "real do_log plan file: $(ls "$T/ledger")"
real UNSTUCK_ISSUE=OP-2 UNSTUCK_OWNER_MSG=$RM DRY_RUN=0 AGENT_ID=c-900 && pass "real do_log: DRY_RUN=0 after the trial commits" \
  || fail "real do_log run: $(tail -n 5 "$T/out")"
RUN="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
[[ "$(tail -n 1 "$T/ledger/ledger.tsv" | cut -f3,4)" == "OP-2	$RM" ]] && pass "real do_log: the ledger row carries the owner msg" \
  || fail "real do_log ledger: $(tail -n 1 "$T/ledger/ledger.tsv")"
w="$(psql_owner -c "SELECT string_agg(DISTINCT updated_by, ',') FROM issues WHERE updated_by LIKE '$RM%' OR updated_by LIKE '%] %'")"
[[ "$w" == "$RM unstuck-the-queue" ]] && pass "real do_log: every issue written carries the owner msg as its writer" || fail "real do_log writer: '$w'"
grep -q "^c-003@boxb	FLEET PRIORITY SHIFT: a new fleet blocker OP-2 .*(owner msg $RM)\." "$T/sent.log" \
  && pass "real do_log: the notes name the owner msg" || fail "real do_log notes: $(tail -n 2 "$T/sent.log")"
real undo UNSTUCK_RUN="$RUN" UNSTUCK_OWNER_MSG=$RU DRY_RUN=0 || fail "real do_log undo: $(tail -n 4 "$T/out")"
[[ "$(awk -F'\t' -v r="$RUN" '$1 == r { print $7 " " $8 }' "$T/ledger/ledger.tsv")" == "undone $RU" ]] \
  && grep -qF "undone on owner msg $RU (ledger: undone)" "$T/out" \
  && pass "real do_log: the undo marks the run undone by its owner msg" || fail "real do_log undo ledger: $(grep "$RUN" "$T/ledger/ledger.tsv")"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
