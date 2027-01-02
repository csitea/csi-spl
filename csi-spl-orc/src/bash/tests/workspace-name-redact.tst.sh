#!/usr/bin/env bash
# do_spl_workspace_name_redact / _undo (SPL-10019): the guards (hermetic,
# refused before any cloud call), then redact.sql and undo.sql against a REAL
# throwaway Postgres with the real rdb migrations, as a NON-owner login so
# row-level security binds. The name here is invented.
#
# The controls are the point:
#   - hits in text, jsonb, text[] and bytea (messages.env, what the web UI
#     shows), mixed case, inside a path; an escape that only looks like a hit
#   - another workspace with the same name is untouched
#   - the dry run, a wrong EXPECT_N and a broken length limit change nothing
#   - no edit mark, no revision, no issue history row, no moved message
#   - a second run changes 0 rows; a hit left over ends rc 1
#   - the undo restores every row byte for byte
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=workspace-name-redact.inc.sh
source "$HERE/workspace-name-redact.inc.sh"

# --- the guards --------------------------------------------------------------
printf 'abc\n' >"$T/short"; printf 'Nor\\corp\n' >"$T/bs"; printf 'one name\nand two\n' >"$T/two"; printf 'not-a-uuid\n' >"$T/badids"
guards do_spl_workspace_name_redact <<LIST
no NAME_FILE|NAME_FILE must be a readable|NAME_FILE=$T/nope
a 3 character name|NAME_FILE must hold one line|NAME_FILE=$T/short
a backslash in the name|NAME_FILE must hold one line|NAME_FILE=$T/bs
two lines|NAME_FILE must hold one line|NAME_FILE=$T/two
a quote in REPLACE_WITH|REPLACE_WITH must be|REPLACE_WITH=a"b
the name in REPLACE_WITH|REPLACE_WITH holds the name|REPLACE_WITH=old ${NAME^^}
DRY_RUN=0 without EXPECT_N|DRY_RUN=0 needs EXPECT_N|DRY_RUN=0
a bad DRY_RUN|DRY_RUN must be 0 or 1|DRY_RUN=yes
a bad tenant|TENANT_ID must be|TENANT_ID=t2'--
a bad id in DELETE_IDS_FILE|not a message uuid|DELETE_IDS_FILE=$T/badids
CONTROL: good arguments reach the cloud step||DRY_RUN=0|EXPECT_N=1
LIST

# --- the SQL against a real Postgres -----------------------------------------
pg_up
# A type the scan does not read must be named here, or a hit in it is silent.
other="$(q -c "SELECT string_agg(DISTINCT format_type(a.atttypid, NULL), ',') FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
  WHERE c.relkind IN ('r','p') AND a.attnum > 0 AND NOT a.attisdropped AND c.relnamespace NOT IN ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
    AND EXISTS (SELECT 1 FROM pg_attribute t WHERE t.attrelid = c.oid AND t.attname = 'tenant_id')
    AND format_type(a.atttypid, NULL) NOT IN ('text','character varying','character','text[]','jsonb','bytea','uuid','uuid[]','tsvector','bit','boolean',
      'smallint','integer','bigint','numeric','real','double precision','date','timestamp with time zone','time without time zone')")"
[[ -z "$other" ]] && pass "no workspace table has a column type the scan does not know" || fail "unknown column types: $other"

TA=$(id a0000000 1); TB=$(id b0000000 1); TX=$(id d0000000 1); TI=$(id e0000000 1)
A0=$(id aaaaaaaa 0); A1=$(id aaaaaaaa 1); A2=$(id aaaaaaaa 2); A3=$(id aaaaaaaa 3); B0=$(id bbbbbbbb 0); X0=$(id dddddddd 0)
# A1: mixed case, inside a path, quotes, a backslash, a newline, non-ASCII. A2: only
# its JSON looks like the name (\n + "orcorp-x"); the text does not hold it.
BODY1=$'\xc3\xa4 "NORCORP-X" at C:\\norcorp-x\\ and\n/opt/Norcorp-x/src \xe2\x82\xac <b>'
WANT1=$'\xc3\xa4 "the customer repository" at C:\\the customer repository\\ and\n/opt/the customer repository/src \xe2\x82\xac <b>'
seed t2 "$A0" "$TA" 1 0 "the topic"; seed t2 "$A1" "$TA" 0 1 "$BODY1"; seed t2 "$A2" "$TA" 0 2 $'x\norcorp-x'
seed t2 "$A3" "$TA" 0 3 "remove norcorp-x, this one too"; seed t2 "$B0" "$TB" 1 0 "norcorp-x alone in its topic"
seed t3 "$X0" "$TX" 1 0 "Norcorp-x of another workspace"
q -1 >/dev/null <<PSQL || { fail "seed"; exit 1; }
INSERT INTO message_revisions VALUES ('t2', '$A1', 1, 'first norcorp-x', 'c-002', now()), ('t2', '$A3', 1, 'its norcorp-x', 'c-002', now());
INSERT INTO message_reactions (tenant_id, msg_id, actor, emoji) VALUES ('t2', '$A3', 'HUM-10', 'x');
INSERT INTO deliveries (tenant_id, msg_id, to_box, state, received_at, expires_at) VALUES ('t2', '$A1', 'box-b', 'queued', now(), now() + interval '1 day');
INSERT INTO issues (tenant_id, number, title, description, labels, task_id, created_by, updated_by, dod_ac)
VALUES ('t2', 1, 'Fix NORCORP-X now' || repeat('.', 238), 'see norcorp-x', '{plain,norcorp-x}', '$TI', 'c-002', 'c-002', 'norcorp-x builds'),
       ('t2', 2, 'untouched', '', '{}', '$TB', 'c-002', 'c-002', '');
INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES ('t2', 1, '$TI'), ('t2', 2, '$TB');
INSERT INTO fleet_asks (tenant_id, fleet, ask_id, kind, from_agent, summary, state, writer_box, placement)
VALUES ('t2', 'fleet', '$A0', 'task', 'c-002', 'queue row for norcorp-x', 'open', 'box-a', 'claude:hand-norcorp-x-day');
INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, repo, branch, scope, topic, issue_key, origin_issue, state, writer_box)
VALUES ('t2', 'fleet', 'c-233', 'box-a', 'Norcorp-x', 'c-233-norcorp-x-day', 'read norcorp-x', 'eval', 'SPL-1', '', 'done', 'box-a');
INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by) VALUES ('t2', '$TX', 'about-norcorp-x', 'HUM-10');
PSQL
TABLES="messages message_revisions message_reactions deliveries issues issue_events fleet_asks fleet_lanes topic_tags topic_heads topic_head_parts"
snap() { # <tenant>: every row of the tables above, the ids of the rows that hold the name too
  local t c=(); for t in $TABLES; do c+=(-c "SELECT '$t', to_jsonb(x)::text FROM $t x WHERE tenant_id = '$1' ORDER BY 2"); done; q "${c[@]}"
}
hits() { grep -v "^messages.*$A2" "$1" | grep -i norcorp-x | cut -d'|' -f1 | sort -u | xargs; } # A2 only looks like one
snap t2 >"$T/before"; snap t3 >"$T/before3"
psql() { echo start >>"$T/psqls"; command psql "$@"; }
snap t2 | cmp -s - "$T/before" && [[ "$(wc -l <"$T/psqls")" == 1 && "$(cut -d'|' -f1 "$T/before" | sort -u | wc -l)" -ge 9 ]] \
  && pass "cost: one snapshot of every table starts one psql" || fail "cost: a snapshot started $(wc -l <"$T/psqls") psql, want 1"
unset -f psql
same() { snap t2 | cmp -s - "$T/before" && snap t3 | cmp -s - "$T/before3"; }

run() { # <dry> <expect> <del> [replacement]
  mkdir -p "$T/j"
  env PROJ_PATH="$PROJ_ROOT" ENV=dev GCP_ACCOUNT=test@example.com SPL_PROXY_DSN="$RT_DSN" TENANT_ID=t2 NAME_FILE="$T/name" \
    REPLACE_WITH="${4:-$TO}" EXPECT_N="$2" SPL_NR_DRY="$1" SPL_NR_DEL="$3" SPL_NR_BASE="$T/j/r$((++RUNS))" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-workspace-name-redact.func.sh"
    _spl_name_redact_all' >"$T/out" 2>&1
}
undo() { # <dry> <journal>
  env PROJ_PATH="$PROJ_ROOT" ENV=dev GCP_ACCOUNT=test@example.com SPL_PROXY_DSN="$RT_DSN" SPL_NR_J="$2" SPL_NR_TENANT=t2 SPL_NR_DRY="$1" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-workspace-name-redact-undo.func.sh"
    _spl_name_redact_undo_run' >"$T/out" 2>&1
}
# B0, A1, A1's revision, issue 1, the queue row, the lane = 6; A3 and its revision go; a tag's slug is a key.
run 1 0 "$A3"; rc=$?
[[ $rc -eq 0 ]] && has "dev/t2: 6 row(s) to change, 1 of 1 message(s) to delete, 1 queued" && same \
  && pass "dry run: 6 rows, 1 delete, 1 queued delivery; nothing changed" || fail "dry: rc=$rc $(cat "$T/out")"
for h in "messages body 2" "messages msg 2" "messages env 2" "message_revisions body 1" "issues title 1" "issues description 1" \
         "issues labels 1" "issues dod_ac 1" "fleet_asks summary 1" "fleet_asks placement 1" "fleet_lanes branch 1" "fleet_lanes repo 1" "fleet_lanes scope 1"; do check "dry run lists $h" has "HIT $h change"; done
grep -qE '^HIT topic_tags slug [12] LEFT:key' "$T/out" && pass "a hit in a key column is listed and left" || fail "key: $(cat "$T/out")"
check "dry run: a title that gets too long is counted as cut" has "CUT issues title 1"
grep -qi "$NAME" "$T/out" && fail "the output prints the name" || pass "the output never prints the name"
[[ "$(stat -c %a "$T/j/r1.ids.tsv")" == 600 && "$(grep -vc '^topic_tags' "$T/j/r1.ids.tsv")" == 6 ]] && grep -q "^messages.*$A1" "$T/j/r1.ids.tsv" \
  && pass "the ids are in a 0600 file, one line per row" || fail "ids: $(cat "$T/j/r1.ids.tsv")"

refused() { # <label> <needle>
  [[ $rc -ne 0 ]] && has "$2" && same && ! ls "$T/j/"*.undo.tsv >/dev/null 2>&1 && pass "$1: refused, nothing changed, no journal" || fail "$1: rc=$rc $(cat "$T/out")"
}
run 0 5 "$A3"; rc=$?; refused "a wrong EXPECT_N" "n=6, EXPECT_N=5"
run 0 6 "$(id ffffffff 9)"; rc=$?; refused "a message to delete that does not exist" "0 of 1 message(s)"
run 0 6 "$B0"; rc=$?; refused "deleting the last message of a topic" "the last of its topic"
run 0 6 "$X0"; rc=$?; refused "deleting another workspace's message" "0 of 1 message(s)"
q -c "UPDATE fleet_asks SET summary = 'norcorp-x' || repeat('y', 485)" >/dev/null; snap t2 >"$T/before"
run 1 0 "$A3"; rc=$?; refused "a text that would break its length limit" "BAD fleet_asks fleet_asks_summary_check 1"
q -c "UPDATE fleet_asks SET summary = 'queue row for norcorp-x'" >/dev/null; snap t2 >"$T/before"

# SPL-10035: while a real run is between its scan and its write, a person's lock
# on a hit row (a message, an issue, a lane) does not wait for it. Another session
# holds the message to delete, so the run stops at its delete.
hold() { mkfifo "$T/hold"; q <"$T/hold" >/dev/null 2>&1 & HOLD=$!; exec 7>"$T/hold"; echo "BEGIN; $1" >&7; }
unhold() { echo "SELECT pg_advisory_unlock_all(); COMMIT;" >&7; exec 7>&-; wait "$HOLD"; rm -f "$T/hold"; }
waiting() { q -c "DO \$\$ BEGIN FOR i IN 1..3000 LOOP PERFORM pg_stat_clear_snapshot(); EXIT WHEN EXISTS (SELECT 1 FROM pg_stat_activity
  WHERE usename = 'spool_rt' AND wait_event_type = 'Lock'); PERFORM pg_sleep(0.01); END LOOP; END \$\$" >/dev/null; }
hold "SELECT 1 FROM messages WHERE msg_id = '$A3' FOR KEY SHARE;"
run 0 6 "$A3" 7>&- & RUNP=$!; RUNS=$((RUNS + 1))
waiting; t0=$(date +%s%N)
q -c "SET lock_timeout = '3s'" -c "BEGIN; SELECT 1 FROM messages WHERE msg_id = '$B0' FOR NO KEY UPDATE;
  SELECT 1 FROM issues WHERE tenant_id = 't2' AND number = 1 FOR NO KEY UPDATE; SELECT 1 FROM fleet_lanes WHERE tenant_id = 't2' FOR NO KEY UPDATE; COMMIT" >"$T/w" 2>&1; wrc=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
for _ in $(seq 1 100); do kill -0 "$RUNP" 2>/dev/null || break; sleep 0.1; done
unhold; wait "$RUNP"; rc=$?
[[ $wrc -eq 0 && $ms -lt 1000 ]] && pass "a lock on a hit row while the run waits after its scan: ${ms} ms, no wait" || fail "a lock on a hit row waited ${ms} ms for the run: $(cat "$T/w")"
refused "a message to delete held by another session: the run gives way" "refused, nothing changed"

run 0 6 "$A3"; rc=$?
J="$T/j/r$RUNS.undo.tsv"
[[ $rc -ne 0 ]] && has "6 row(s) changed, 1 message(s) deleted" && has "HIT topic_tags slug 1 LEFT:key" && has "the hits above are left" \
  && pass "real run: 6 changed, 1 deleted; the hit left in a key column ends rc 1" || fail "real: rc=$rc $(cat "$T/out")"
[[ "$(q -c "SELECT body FROM messages WHERE msg_id = '$A1'")" == "$WANT1" ]] && pass "the body: every form replaced, the rest byte for byte" || fail "body: $(q -c "SELECT body FROM messages WHERE msg_id = '$A1'")"
[[ "$(q -c "SELECT convert_from(env, 'UTF8') FROM messages WHERE msg_id = '$A1'" | jq -r .msg.body)" == "$WANT1" \
  && "$(q -c "SELECT msg->>'body' FROM messages WHERE msg_id = '$A1'")" == "$WANT1" ]] \
  && pass "env (bytea) and msg (jsonb) are valid JSON with the same body" || fail "env/msg of A1"
[[ "$(q -c "SELECT title || '|' || description || '|' || labels::text || '|' || dod_ac FROM issues WHERE tenant_id = 't2' AND number = 1")" == \
   "$(printf 'Fix %s now%0238d' "$TO" 0 | tr 0 . | cut -c1-254)…|see $TO|{plain,\"$TO\"}|$TO builds" ]] && pass "the issue's title, description, labels and dod_ac" || fail "issue: $(q -c 'SELECT * FROM issues')"
[[ "$(q -c "SELECT placement || '|' || repo || '|' || branch || '|' || scope FROM fleet_asks a JOIN fleet_lanes l USING (tenant_id) WHERE tenant_id = 't2'")" == \
   "claude:hand-the-customer-repository-day|the-customer-repository|c-233-the-customer-repository-day|read $TO" ]] \
  && pass "a placement, a repo and a branch get the text with hyphens, prose gets it as given" || fail "identifiers: $(q -c 'SELECT * FROM fleet_lanes')"
snap t2 >"$T/after"
grep "^messages|.*\"msg_id\": \"$A2\"" "$T/after" | cmp -s - <(grep "^messages|.*\"msg_id\": \"$A2\"" "$T/before") && pass "a JSON escape that only looks like the name is untouched" || fail "A2 changed"
snap t3 | cmp -s - "$T/before3" && pass "the other workspace is untouched" || fail "t3 changed"
[[ "$(hits "$T/after")" == topic_tags ]] && pass "no hit is left outside the key column" || fail "left in: $(hits "$T/after")"
[[ "$(q -c "SELECT count(*) FROM messages WHERE edited_at IS NOT NULL")/$(q -c "SELECT count(*) FROM message_revisions")/$(q -c "SELECT count(*) FROM issue_events WHERE event = 'changed'")" == 0/1/0 ]] \
  && pass "no edit mark, no new revision, no issue history row" || fail "a trace of the change was written"
kept() { grep -E '^(topic_heads|topic_head_parts|deliveries)' "$1" | grep -v "$TA"; grep -c '^deliveries' "$1"; }
cmp -s <(kept "$T/after") <(kept "$T/before") && pass "no topic moved and no delivery was made (but the head of the deleted message's topic)" || fail "heads: $(diff <(kept "$T/before") <(kept "$T/after"))"
[[ "$(q -c "SELECT string_agg(msg_id || '@' || received_at, ',' ORDER BY received_at, msg_id) FROM messages WHERE tenant_id = 't2'" | md5sum)" == \
   "$(grep '^messages|' "$T/before" | cut -d'|' -f2- | jq -rs --arg d "$A3" '[.[] | select(.msg_id != $d)] | sort_by(.received_at, .msg_id) | map(.msg_id + "@" + (.received_at | sub("T"; " ") | sub("[+]00:00"; "+00"))) | join(",")' | md5sum)" ]] \
  && pass "every message keeps its received_at" || fail "received_at"
[[ "$(q -c "SELECT count(*) FROM messages WHERE tenant_id = 't2' AND search_tsv @@ to_tsquery('spool_search', 'norcorp')")" == 0 ]] && pass "search finds no message under the name" || fail "search"
[[ "$(q -c "SELECT count(*) FROM messages WHERE msg_id = '$A3' OR archived_at IS NOT NULL")" == 0 ]] && pass "the listed message is deleted, its topic not archived" || fail "delete"
[[ "$(stat -c %a "$J")" == 600 ]] && pass "the journal is 0600" || fail "journal mode"

q -c "DELETE FROM topic_tags WHERE slug = 'about-norcorp-x'" >/dev/null
run 0 0 ""; rc=$?
[[ $rc -eq 0 ]] && has "0 row(s) changed" && has "no hit left" && pass "a second run changes 0 rows and ends rc 0" || fail "second: rc=$rc $(cat "$T/out")"

grep '^topic_tags.*about-norcorp-x' "$T/before" | cut -d'|' -f2- >"$T/tag"
q -v r="$(<"$T/tag")" <<<"INSERT INTO topic_tags SELECT * FROM jsonb_populate_record(NULL::topic_tags, :'r'::jsonb)" >/dev/null
undo 1 "$J"; rc=$?
[[ $rc -eq 0 ]] && has "6 of 6 changed row(s) and 1 of 1 deleted" && snap t2 | cmp -s - "$T/after" && pass "undo dry run: counts, nothing changed" || fail "undo dry: rc=$rc $(cat "$T/out")"
sed '1s/"tenant": "t2"/"tenant": "t3"/' "$J" >"$T/forged"; undo 0 "$T/forged"; rc=$?
[[ $rc -ne 0 ]] && has refused && pass "a journal of another workspace is refused" || fail "forged: $(cat "$T/out")"
undo 0 "$J"; rc=$?
# Heads carry no text (topic_head_diff checks them); a label's tag is made again
# by the labels trigger, with a new tag_id.
strip() { grep -v '^topic_head' "$1" | sed '/^topic_tags|{"slug": "norcorp-x"/s/"tag_id": "[^"]*"//'; }
[[ $rc -eq 0 ]] && snap t2 >"$T/undone" && cmp -s <(strip "$T/undone") <(strip "$T/before") && pass "undo: every row of $TABLES is back byte for byte" \
  || fail "undo: rc=$rc $(cat "$T/out") $(diff <(strip "$T/before") <(strip "$T/undone") | cut -c1-600)"
[[ -z "$(q -c "SELECT * FROM topic_head_diff('t2')")" ]] && pass "the topic heads agree with their messages" || fail "topic heads"
undo 0 "$J"; rc=$?
[[ $rc -ne 0 ]] && has refused && pass "a second undo is refused (the deleted message is back)" || fail "re-undo: rc=$rc $(cat "$T/out")"

run 0 8 ""; q -c "UPDATE issues SET title = 'edited since' WHERE number = 1 AND tenant_id = 't2'" >/dev/null
undo 0 "$T/j/r$RUNS.undo.tsv"; rc=$?
[[ $rc -ne 0 ]] && has "1 row(s) were changed again since" && [[ "$(q -c "SELECT title FROM issues WHERE tenant_id = 't2' AND number = 1")" == "edited since" ]] \
  && [[ "$(q -c "SELECT body FROM messages WHERE msg_id = '$A1'")" == "$BODY1" ]] && pass "undo leaves a row edited since as it is, restores the rest, rc 1" || fail "kept: rc=$rc $(cat "$T/out")"

# SPL-10035: 3000 more hit messages, written in batches of 200. A row held by
# another session fails its batch only; the undo of that half-way run is whole.
q -c "INSERT INTO messages (tenant_id, msg_id, task_id, ts, received_at, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, expires_at, is_parent)
  SELECT tenant_id, gen_random_uuid(), task_id, ts, received_at + g * interval '1 ms', from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, expires_at, 0
  FROM messages, generate_series(1, 3000) g WHERE msg_id = '$A1'" >/dev/null
count() { run 1 0 ""; sed -n 's/.*dev\/t2: \([0-9]*\) row(s) to change.*/\1/p' "$T/out"; }
# The cost check: the scan looks for the name once per text column and row, not
# again for each column it writes (28 times, SPL-10288). During this one dry run
# the login finds a counting strpos before the built-in one.
q >/dev/null <<'PSQL' || fail "the counting strpos"
CREATE SCHEMA shim; CREATE SEQUENCE shim.calls;
CREATE FUNCTION shim.strpos(a text, b text) RETURNS int LANGUAGE plpgsql STABLE SECURITY DEFINER AS
$$ BEGIN PERFORM nextval('shim.calls'); RETURN pg_catalog.strpos(a, b); END $$;
GRANT USAGE ON SCHEMA shim TO spool_rt;
ALTER ROLE spool_rt SET search_path = shim, pg_catalog, public;
PSQL
N=$(count); snap t2 >"$T/before"
q -c "ALTER ROLE spool_rt RESET search_path" >/dev/null
IFS='|' read -r calls cells < <(q -c "SELECT (SELECT last_value FROM shim.calls), (SELECT count(*) FROM messages WHERE tenant_id = 't2')
  * (SELECT count(*) FROM pg_attribute WHERE attrelid = 'messages'::regclass AND attnum > 0 AND format_type(atttypid, NULL) IN ('text', 'text[]', 'jsonb', 'bytea'))")
(( N > 3000 && calls > 3000 && calls < 2 * cells )) && pass "cost: the scan looks once per text column and row ($calls looks, $cells message cells)" \
  || fail "cost: $calls looks for the name in $cells message cells of $N rows, want less than twice the cells"
hold "SELECT 1 FROM messages WHERE msg_id = '$A1' FOR SHARE;"
run 0 "$N" ""; rc=$?; unhold; J="$T/j/r$RUNS.undo.tsv"; cp "$T/out" "$T/out.half"
[[ $rc -ne 0 ]] && has "row(s) left: changed, gone or held" && grep -qE "the write took [0-9.]+ s, [0-9]+ of [0-9]+ batch" "$T/out" \
  && [[ "$(q -c "SELECT body FROM messages WHERE msg_id = '$A1'")" == "$BODY1" && "$(q -c "SELECT count(*) FROM messages WHERE tenant_id = 't2' AND body LIKE '%$TO%'")" -gt 2000 ]] \
  && pass "a row held by another session: its batch gives way, the others are written, rc 1: $(grep -o 'the write took.*' "$T/out")" || fail "half: rc=$rc $(cat "$T/out")"
undo 0 "$J"; rc=$?
[[ $rc -eq 0 ]] && has "row(s) the run never wrote" && snap t2 >"$T/undone" && cmp -s <(strip "$T/undone") <(strip "$T/before") \
  && pass "the undo of a run that stopped half way puts every row back, rc 0" || fail "half undo: rc=$rc $(cat "$T/out")"

# A row changed and a row deleted between the scan and the write: left alone, counted.
hold "SELECT pg_advisory_lock(10035);"
SPL_NR_PAUSE=10035 run 0 "$N" "" 7>&- & RUNP=$!; RUNS=$((RUNS + 1))
waiting; q -c "UPDATE fleet_asks SET summary = 'edited norcorp-x' WHERE tenant_id = 't2'" -c "DELETE FROM fleet_lanes WHERE tenant_id = 't2'" >/dev/null
unhold; wait "$RUNP"; rc=$?
[[ $rc -ne 0 ]] && has "2 row(s) left" && has "SKIP fleet_asks 1" && has "SKIP fleet_lanes 1" && [[ "$(q -c "SELECT summary FROM fleet_asks WHERE tenant_id = 't2'")" == "edited norcorp-x" \
  && "$(q -c "SELECT body FROM messages WHERE msg_id = '$A1'")" == "$WANT1" ]] \
  && pass "a row changed and a row deleted since the scan: left, counted, the rest written, rc 1" || fail "since: rc=$rc $(cat "$T/out")"

done_line
