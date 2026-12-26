#!/usr/bin/env bash
# do_spl_priority_triage_shift (SPL-9556) and its undo: the input guards
# (hermetic), then the action against a REAL throwaway Postgres with the real
# rdb migrations, as a NON-owner login so row-level security binds. The cloud
# steps are stubbed as in spl-unstuck-the-queue.tst.sh; spool-send logs.
#
# Fixture (operator workspace op1, prefix OP; workspace w2, prefix CUS); KEEP =
# OP-1 OP-4 OP-5 OP-8:
#   TS=1 split: OP-1=1 kept, OP-2=1, OP-3=2 (own change), OP-10=5, OP-12=0
#   TW=1 whole: OP-4=1 and OP-5=1, both kept
#   TD=1 and TE=2: OP-6=1 is in both      T3=3: OP-7=3, OP-8=3 kept
#   TA=1 archived: OP-11=3                TR=1: role seat c-001's OP-15=1
#   W1=1: CUS-1=1    no discussion: OP-13=4    OP-14 done
#   rows: see the ask lines
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
eq() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1: got '$2', want '$3'"; }
has() { grep -qF -- "$2" "$T/out" && pass "$1" || fail "$1: no '$2' in: $(grep -vE '^ |^WHAT|^HOW' "$T/out" | tail -n 25)"; }
MSG=0a0a0a0a-1111-4222-8333-444444444444 KEEP="OP-1 OP-4 OP-5 OP-8"
mkdir -p "$T/spool/dispatch" "$T/bk" "$T/home"
echo "c-003@boxb 1797588144" >"$T/spool/dispatch/lease"
cat >"$T/send.sh" <<'SH'
#!/usr/bin/env bash
to=""; while (( $# )); do case "$1" in --to) to="$2"; shift 2;; --body) body="$2"; shift 2;; *) shift;; esac; done
[[ "$to" == "c-102@boxb" && -e "$SEND_FAIL" ]] && exit 13
printf '%s\t%s\n' "$to" "$body" >>"$SEND_LOG"
SH
act() { # [undo] <env assignments...>
  local action=do_spl_priority_triage_shift
  [[ "${1:-}" == undo ]] && { action=do_spl_unstuck_the_queue_undo; shift; }
  env -u DRY_RUN -u AGENT_ID -u RUN_LOG_COMPACT -u RUN_STDOUT_IS_DATA -u TRIAGE_KEEP -u TRIAGE_KEEP_FILE -u TRIAGE_OWNER_MSG -u UNSTUCK_RUN -u UNSTUCK_OWNER_MSG \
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
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-{unstuck-the-queue,priority-triage-shift}*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { [[ -n "$TEST_DSN" ]] || { echo REACHED-CLOUD; return 1; }; SPL_CNF=x; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { :; }
    spl_via_proxy() { SPL_PROXY_DSN="$TEST_DSN" "$@"; }
    "$ACTION"' >"$T/out" 2>&1 </dev/null
}
guard() { # <label> <needle> <env assignments...>
  local label="$1" needle="$2"; shift 2
  act "$@"; local rc=$?
  [[ $rc -ne 0 ]] && grep -qF -- "$needle" "$T/out" && ! grep -q REACHED-CLOUD "$T/out" \
    && pass "$label (refused before any cloud call)" || fail "$label: rc=$rc $(tail -n 3 "$T/out")"
}
printf 'OP-1\nOP-4\n' >"$T/keep.txt"
guard "no keep list"           "the keep list is empty"             TRIAGE_OWNER_MSG=$MSG
guard "a word that is no key"  "holds 'OP-1x'"                      TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP="OP-2 OP-1x"
guard "a doubled key"          "names a key twice: OP-2"            TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP="OP-2,OP-1 OP-2"
guard "a missing keep file"    "TRIAGE_KEEP_FILE cannot be read"    TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP_FILE="$T/none"
guard "both keep inputs"       "not both"                           TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP=OP-1 TRIAGE_KEEP_FILE="$T/keep.txt"
guard "no owner msg"           "TRIAGE_OWNER_MSG must be"           TRIAGE_KEEP="$KEEP"
guard "DRY_RUN=0, no AGENT_ID" "needs AGENT_ID"                     TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP="$KEEP" DRY_RUN=0
guard "DRY_RUN=0, no trial"    "needs a dry run of triage-"         TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP="$KEEP" DRY_RUN=0 AGENT_ID=c-900
act TRIAGE_OWNER_MSG=$MSG TRIAGE_KEEP_FILE="$T/keep.txt"; has "a keep file with one key per line is read" REACHED-CLOUD
has "every run prints this action's own header" "PRIORITY TRIAGE SHIFT (SPL-9556"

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
PG_CTR="spl-triage-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
# shellcheck source=wait-event.inc.sh
source "$HERE/wait-event.inc.sh"
wait_event 60 docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
db() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
db -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
db -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"

u() { printf '%08x-0000-4000-8000-%012d' "$1" "$1"; }
aid() { printf '%s000000-0000-4000-8000-000000000000' "$1"; }
TS=$(u 1) TW=$(u 2) TD=$(u 3) TE=$(u 4) T3=$(u 5) TA=$(u 6) TR=$(u 7) W1=$(u 8)
db <<SQL >/dev/null || { fail "fixture"; exit 1; }
INSERT INTO tenants (tenant_id, root_pubkey, is_operator) VALUES ('op1', decode(repeat('ab', 32), 'hex'), true),
  ('w2', decode(repeat('cd', 32), 'hex'), false);
INSERT INTO issue_counters (tenant_id, prefix, last_number) VALUES ('op1', 'OP', 40), ('w2', 'CUS', 5);
INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
SELECT t, k::uuid, p, 'HUM-10', now() - interval '2 days' FROM (VALUES ('op1', '$TS', 1), ('op1', '$TW', 1), ('op1', '$TD', 1),
  ('op1', '$TE', 2), ('op1', '$T3', 3), ('op1', '$TA', 1), ('op1', '$TR', 1), ('w2', '$W1', 1)) v (t, k, p);
INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, files, msg, env_sig, env, expires_at, archived_at)
VALUES ('op1', '$TA', '$TA', now(), 'box-a', 'HUM-10', 'box-wui', 'HUM-10', 'note', 'old', '[]', '{}', 'sig', '\\x00', now() + interval '30 days', now());
SQL
issue() { # <tenant> <number> <prio> <status> <own change: 1 or 0> [topic...]
  local t="$1" n="$2" p="$3" st="$4" own=NULL d; shift 4
  [[ "$1" == 1 ]] && own="now() - interval '1 day'"; shift
  { echo "BEGIN; INSERT INTO issues (tenant_id, number, title, status, priority, task_id, created_by, updated_by, priority_set_at, completed_at)
      VALUES ('$t', $n, 'issue $n', '$st', $p, '$(u $((100 + n)))', 'HUM-10', 'HUM-10', $own, CASE WHEN '$st' = 'done' THEN now() END);"
    (( $# )) || echo "INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES ('$t', $n, issue_discussion_default('$t'));"
    for d in "$@"; do echo "INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES ('$t', $n, '$d');"; done
    echo "COMMIT;"; } | db >/dev/null || fail "issue $t/$n"
}
issue op1 1 1 wip 0 "$TS"; issue op1 2 1 wip 0 "$TS"; issue op1 3 2 todo 1 "$TS"; issue op1 10 5 todo 1 "$TS"; issue op1 12 0 todo 1 "$TS"
issue op1 4 1 wip 0 "$TW"; issue op1 5 1 todo 0 "$TW"; issue op1 6 1 todo 0 "$TD" "$TE"; issue op1 7 3 wip 0 "$T3"; issue op1 8 3 todo 0 "$T3"
issue op1 11 3 todo 1 "$TA"; issue op1 13 4 todo 0; issue op1 14 1 "done" 0 "$TW"; issue op1 15 1 wip 0 "$TR"; issue w2 1 1 todo 0 "$W1"
NODISC=0d15c0de-0000-4000-8000-000000009351  # a discussion nobody set: a queue row always names one (SPL-9351)
ask() { # <id> <state> <own or NULL> <brief> <discussion or ''> <class> <placement> <issue key> [hold]
  db <<SQL >/dev/null || fail "ask $1"
INSERT INTO fleet_asks (tenant_id, fleet, ask_id, kind, from_agent, state, writer_box, class, placement, issue_key, discussion, brief_priority, priority, priority_by, priority_at, hold_reason, enqueued_at)
VALUES ('op1', 'main', '$(aid "$1")', 'spawn', 'c-001', '$2', 'boxa', '$6', '$7', '$8', COALESCE(NULLIF('$5', ''), CASE WHEN '$2' IN ('queued', 'paused') THEN '$NODISC' END)::uuid, $4, $3, CASE WHEN $3 IS NULL THEN NULL ELSE 'HUM-10' END,
        CASE WHEN $3 IS NULL THEN NULL ELSE now() - interval '1 hour' END, NULLIF('${9:-}', ''), now());
SQL
}
ask a1 queued NULL 0 "$TS" feature claude:a1-land  OP-1  "held: waiting on lane-x (OP-99): not landed"  # kept, held by its After:
ask a2 queued NULL 1 "$TS" feature claude:a2       OP-2                                       # not kept, its brief says 1
ask a3 queued 1    0 ""    feature claude:a3-r7    OP-3                                       # a review row at its own 1
ask a4 queued NULL 2 "$TW" feature claude:a4       OP-4                                       # kept, its brief says 2
ask a5 queued 5    0 "$TS" feature claude:a5       OP-1                                       # own 5 of a kept issue
ask a6 queued 5    0 "$TS" feature claude:a6       OP-2                                       # own 5 of a moved one
ask a7 paused NULL 0 "$TA" feature agy:a7-reviewer OP-11                                      # its discussion is archived at 1 (prd row 7dd0c9ef)
ask a8 queued NULL 1 ""    feature claude:a8       OP-7                                       # only its brief ranks it
ask a9 queued NULL 0 "$T3" ci      claude:a9       OP-7                                       # a ci row
ask b1 queued 1    0 ""    feature claude:b1       OP-15                                      # a role seat's
ask b2 queued NULL 0 "$TW" feature claude:b2       OP-99                                      # an issue nobody has, in the discussion that stays at 1
ask b3 open   NULL 0 ""    feature ""              ""                                         # nothing ranks it: the default 3
lane() { db -c "INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, topic, state, writer_box, issue_key)
                VALUES ('op1', 'main', '$1', '$2', '$5', '$3', '$2', '$4')" >/dev/null || fail "lane $1"; }
lane c-101 boxa live OP-2 "$TS"; lane c-102 boxb paused OP-1 "$TS"; lane c-001 boxa live OP-15 "$TR"

snap() { db -c "SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (
  SELECT tenant_id || task_id || priority || set_by || set_at AS x FROM topic_priorities UNION ALL
  SELECT tenant_id || number || priority || coalesce(priority_set_at::text, '-') || updated_by FROM issues UNION ALL
  SELECT ask_id || coalesce(priority::text, '-') || coalesce(priority_by, '-') || coalesce(priority_at::text, '-') || coalesce(discussion::text, '-') FROM fleet_asks) s"; }
issues() { db -c "SELECT string_agg(c.prefix || '-' || i.number || '=' || i.priority, ' ' ORDER BY c.prefix DESC, i.number) FROM issues i JOIN issue_counters c USING (tenant_id)"; }
topics() { db -c "SELECT string_agg(left(task_id::text, 8)::int || '=' || priority, ' ' ORDER BY task_id) FROM topic_priorities"; }
# The rank of every row as the hub reads it (store askFillPriorities).
ranks() { db -c "SELECT string_agg(left(a.ask_id, 2) || '=' || CASE
    WHEN a.priority > 0 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN a.priority
    WHEN a.brief_priority > coalesce(tp.priority, 0) THEN a.brief_priority ELSE coalesce(tp.priority, 3) END, ' ' ORDER BY a.ask_id)
  FROM fleet_asks a LEFT JOIN topic_priorities tp ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion"; }
# Every topic pulls its issues again, as a later set or the 5-min sync does.
pull() { db -c "SELECT topic_priority_chain_issues(tenant_id, task_id, 'sync') FROM topic_priorities" >/dev/null; }
pull; S0="$(snap)" I0="$(issues)" R0="$(ranks)"
eq "the fixture is stable, its ranks as the hub reads them" "$R0" "a1=1 a2=1 a3=1 a4=2 a5=5 a6=5 a7=1 a8=1 a9=3 b1=1 b2=1 b3=3"

# --- refused keys, the trial --------------------------------------------------
for k in "OP-999 (unknown)" "OP-14 (done)" "CUS-1 (unknown)"; do
  act TRIAGE_KEEP="OP-1 ${k% *}" TRIAGE_OWNER_MSG=$MSG && fail "$k was taken" || has "$k is refused and named" "no open issue of the operator workspace: $k"
done
go() { act TRIAGE_KEEP="$KEEP" TRIAGE_OWNER_MSG=$MSG "$@"; }
go || fail "the trial failed: $(tail -n 5 "$T/out")"
eq "the trial writes nothing" "$(snap)" "$S0"
has "the trial's plan" "PLAN  kept=4 1->2=3 2->3=1 3->4=2 4->5=1 discussions=5 split=2 queue rows=8"
has "the trial counts what moves and stays" "MOVED 8 open issue(s) move, 6 stay"
has "the trial counts per level" "LEVEL priority 1: 7 open issue(s) before, 5 after"
has "the trial names a kept key" "KEEP  OP-8 stays at 1 (now 3): issue 8"
has "the trial names a split discussion" "SPLIT discussion op1/$TS goes 1 -> 2; its kept issue(s) get their own 1: OP-1; 4 other open issue(s) shift"
has "the trial names a row that ranks 1" "RANK1 row $(aid a1) (claude:a1-land) of OP-1 ranks 1 afterwards: kept"
eq "the rows that rank 1 afterwards" "$(grep -c '^RANK1' "$T/out")" 4
has "the trial lists the notes" "WOULD-TELL c-101@boxa lane OP-2: priority 1 -> 2"
act TRIAGE_KEEP="OP-1 OP-4 OP-5" TRIAGE_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900 && fail "another keep list ran" \
  || has "DRY_RUN=0 with another keep list than the trial's is refused" "needs a dry run of triage-"
issue op1 30 2 todo 0
go DRY_RUN=0 AGENT_ID=c-900 && fail "changed counts ran" || has "a count that changed since the trial is refused" "count mismatch: the trial planned 4,3,1,2,1,5,2,8"
db -c "DELETE FROM issue_discussions WHERE number = 30; DELETE FROM issues WHERE number = 30" >/dev/null
eq "the refused runs wrote nothing and left no backup" "$(snap)$(ls -A "$T/bk")" "$S0"

# --- the run ------------------------------------------------------------------
touch "$T/send-fail"
act TRIAGE_KEEP="OP-8,OP-5 OP-4 OP-1" TRIAGE_OWNER_MSG=$MSG DRY_RUN=0 AGENT_ID=c-900 && pass "DRY_RUN=0 commits (the same list in another order)" || fail "run: $(tail -n 6 "$T/out")"
RUN="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
I1="OP-1=1 OP-2=2 OP-3=3 OP-4=1 OP-5=1 OP-6=2 OP-7=4 OP-8=1 OP-10=5 OP-11=4 OP-12=0 OP-13=5 OP-14=1 OP-15=1 CUS-1=2"
eq "issues: kept at 1, the rest +1 once, 5, 0, done and the role seat's stay, two workspaces" "$(issues)" "$I1"
eq "discussions: split and mixed ones shift, the whole kept, archived and role seat's stay" "$(topics)" "1=2 2=1 3=2 4=3 5=4 6=1 7=1 8=2"
eq "rows rank as their issue: a1 held by After: 1, a2 brief-1 2, a4 kept brief-2 1, own 5 5, a7 archived 4, ci and role seat as before" \
  "$(ranks)" "a1=1 a2=2 a3=3 a4=1 a5=5 a6=5 a7=4 a8=4 a9=4 b1=1 b2=2 b3=3"
pull; eq "no topic moves an issue a second time" "$(issues)" "$I1"
issue op1 31 5 todo 0 "$TS"; pull
eq "a new issue of the split discussion takes 2, the kept one stays 1" "$(db -c "SELECT string_agg(priority::text, ' ' ORDER BY number) FROM issues WHERE tenant_id = 'op1' AND number IN (1, 31)")" "1 2"
db -c "DELETE FROM issue_discussions WHERE number = 31; DELETE FROM issues WHERE number = 31" >/dev/null
grep -q "^c-101@boxa	FLEET PRIORITY SHIFT: 4 issue(s) stay at priority 1, .*Your lane OP-2 moved from priority 1 to 2\. This pauses nothing: work you started goes on" "$T/sent.log" \
  && grep -q "^c-003@boxb	.*NOT reached: c-102@boxb.*The issues at 1: OP-1 OP-4 OP-5 OP-8" "$T/sent.log" && ! grep -q "Finish or park" "$T/sent.log" \
  && pass "each lane is told its new priority and that it goes on" || fail "notes: $(cat "$T/sent.log")"
rm -f "$T/send-fail"; S1="$(snap)" n1="$(wc -l <"$T/sent.log")"
go DRY_RUN=0 AGENT_ID=c-900 || fail "rerun: $(tail -n 3 "$T/out")"
eq "the same inputs again write nothing and send only the failed note" "$(snap) $(wc -l <"$T/sent.log")" "$S1 $((n1 + 1))"

# --- the undo -------------------------------------------------------------------
undo() { act undo UNSTUCK_RUN="$RUN" UNSTUCK_OWNER_MSG=$MSG "$@" || fail "undo: $(tail -n 4 "$T/out")"; }
undo; eq "the undo's dry run restores nothing" "$(snap)" "$S1"
undo DRY_RUN=0; eq "the undo gives the exact state before" "$(snap)" "$S0"
KEEP="OP-1 OP-4" ; go && go DRY_RUN=0 AGENT_ID=c-900 || fail "second run: $(tail -n 5 "$T/out")"
RUN="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
db -c "UPDATE issues SET priority = 3, priority_set_at = now(), updated_by = 'HUM-9' WHERE tenant_id = 'op1' AND number = 13;
  UPDATE issues SET title = 'edited', updated_by = 'HUM-9' WHERE tenant_id = 'op1' AND number = 2;
  UPDATE fleet_asks SET priority = 4, priority_by = 'HUM-9', priority_at = now() WHERE ask_id = '$(aid a3)'" >/dev/null
undo DRY_RUN=0
eq "undo after a change: the changed priority stays, an issue only edited goes back" "$(issues)" "${I0/OP-13=4/OP-13=3}"
eq "undo after a change: the changed row stays, the other rows go back" "$(ranks)" "${R0/a3=1/a3=4}"
has "the undo names the issue it left" "LEFT issue OP-13: changed since the run, stays at 3 (before the run 4)"
has "the undo names the row it left" "LEFT queue row $(aid a3): changed since the run, stays at 4 (before the run 1)"
eq "the undo names nothing else" "$(grep -c '^LEFT' "$T/out")" 2

# --- through the REAL do_log of run.sh (SPL-9556: a caller local named msg took
# its write, so the plan file and every writer carried a log line) -------------
RM=0e0e0e0e-1111-4222-8333-444444444444 RU=0f0f0f0f-1111-4222-8333-444444444444 KEEP="OP-1 OP-5"
real() { REAL_DO_LOG=1 LOG_DIR="$T/log" act "$@"; }
real TRIAGE_KEEP="$KEEP" TRIAGE_OWNER_MSG=$RM || fail "real do_log trial: $(tail -n 5 "$T/out")"
has "real do_log: the trial ran through run.sh's do_log" "[INFO]"
eq "real do_log: the trial's plan file is named by the owner msg" "$(cd "$T/ledger" && ls plan-* 2>&1)" \
  "plan-dev-triage-$(printf '%s' "+OP-1+OP-5" | sha256sum | cut -c1-8)-$RM.txt"
real TRIAGE_KEEP="$KEEP" TRIAGE_OWNER_MSG=$RM DRY_RUN=0 AGENT_ID=c-900 && pass "real do_log: DRY_RUN=0 after the trial commits" \
  || fail "real do_log run: $(tail -n 5 "$T/out")"
RUN="$(cut -f1 "$T/ledger/ledger.tsv" | tail -n 1)"
eq "real do_log: the ledger row carries the owner msg" "$(tail -n 1 "$T/ledger/ledger.tsv" | cut -f4)" "$RM"
eq "real do_log: every issue written carries the owner msg as its writer" \
  "$(db -c "SELECT string_agg(DISTINCT updated_by, ',') FROM issues WHERE updated_by LIKE '%priority-triage-shift'")" "$RM priority-triage-shift"
grep -q "^c-003@boxb	FLEET PRIORITY SHIFT: 2 issue(s) stay at priority 1, every other open priority moved down one (owner msg $RM)\." "$T/sent.log" \
  && pass "real do_log: the notes name the owner msg" || fail "real do_log notes: $(tail -n 2 "$T/sent.log")"
real undo UNSTUCK_RUN="$RUN" UNSTUCK_OWNER_MSG=$RU DRY_RUN=0 || fail "real do_log undo: $(tail -n 4 "$T/out")"
eq "real do_log: the undo marks the run undone by its owner msg" "$(awk -F'\t' -v r="$RUN" '$1 == r { print $7 " " $8 }' "$T/ledger/ledger.tsv")" "undone $RU"
has "real do_log: the undo's last line names its owner msg" "undone on owner msg $RU (ledger: undone)"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
