#!/usr/bin/env bash
# spool-send.sh, one topic per lane (token/focus practice 08): a task on a
# second topic to a lane that owns one is refused (exit 3, nothing sent),
# SPOOL_SECOND_TOPIC_OK=1 overrides and is logged, role seats are exempt, the
# lane's topic comes from its spawn brief and never from a role task
# (SPL-8605), and a long body WARNs but still sends.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
n_inbox() { find "$SPOOL_ROOT/$1/inbox" -maxdepth 1 -name '*.json' 2>/dev/null | wc -l; }
tid() { sed -n 's/.*"task_id" *: *"\([^"]*\)".*/\1/p'; }

for id in CLE-81 CLE-82 CLE-001 CLE-85; do
  printf '%s\tclaude\t%%0\t/x\t20260101T000000Z\n' "$id" >> "$SPOOL_ROOT/registry.tsv"
done

# ---- the first task gives the lane its topic --------------------------------
T1="$(bash "$SS" --from CLE-80 --to CLE-81 --kind task --body one --no-poke | tid)"
check "the first task mints the lane's topic" test -n "$T1"

# ---- refuse: a task on another topic ---------------------------------------
err="$(bash "$SS" --from CLE-80 --to CLE-81 --kind task --body two --no-poke 2>&1 >/dev/null)"; rc=$?
eq "a task on a new topic: refused, exit 3" 3 "$rc"
has "the refusal names the owned topic" "that lane owns topic ${T1}; spawn a new lane" "$err"
eq "…and nothing was sent" 1 "$(n_inbox CLE-81)"
bash "$SS" --from CLE-80 --to CLE-81 --kind task --task 11111111-2222-4333-8444-555555555555 --body two --no-poke >/dev/null 2>&1
eq "an explicit other --task: refused, exit 3" 3 "$?"

# ---- same topic, and the non-task kinds, pass -------------------------------
bash "$SS" --from CLE-80 --to CLE-81 --kind task --task "$T1" --body more --no-poke >/dev/null 2>&1
eq "a task on the lane's own topic: exit 0" 0 "$?"
bash "$SS" --from CLE-80 --to CLE-81 --kind note --body fyi --no-poke >/dev/null 2>&1
eq "a note on a new topic is not a task: exit 0" 0 "$?"

# ---- override: SPOOL_SECOND_TOPIC_OK=1 sends and logs -----------------------
err="$(SPOOL_SECOND_TOPIC_OK=1 bash "$SS" --from CLE-80 --to CLE-81 --kind task --body forced --no-poke 2>&1 >/dev/null)"; rc=$?
eq "SPOOL_SECOND_TOPIC_OK=1: sent, exit 0" 0 "$rc"
has "the override WARNs" "SPOOL_SECOND_TOPIC_OK=1" "$err"
has "the override is logged" "$(printf 'CLE-80\tCLE-81\t%s\tnew' "$T1")" "$(cat "$SPOOL_ROOT/second-topic.log" 2>/dev/null)"

# ---- a reused id starts clean: only tasks since its registry row count ------
printf 'CLE-81\tclaude\t%%0\t/x\t20991231T000000Z\n' >> "$SPOOL_ROOT/registry.tsv"
bash "$SS" --from CLE-80 --to CLE-81 --kind task --body respawned --no-poke >/dev/null 2>&1
eq "a respawned id owns no topic from before its spawn: exit 0" 0 "$?"

# ---- role seats are exempt ---------------------------------------------------
bash "$SS" --from CLE-80 --to CLE-001 --kind task --body a --no-poke >/dev/null 2>&1
bash "$SS" --from CLE-80 --to CLE-001 --kind task --body b --no-poke >/dev/null 2>&1
eq "role seat 001 takes a second topic: exit 0" 0 "$?"
mkdir -p "$SPOOL_ROOT/dispatch"; echo 'LEASE_ORCH=CLE-85' > "$SPOOL_ROOT/dispatch/lease.conf"
bash "$SS" --from CLE-80 --to CLE-85 --kind task --body a --no-poke >/dev/null 2>&1
bash "$SS" --from CLE-80 --to CLE-85 --kind task --body b --no-poke >/dev/null 2>&1
eq "the lease.conf orch seat takes a second topic: exit 0" 0 "$?"

# ---- the spawn record names the topic; a role task never does (SPL-8605) ---
# c-070@sat: its first task came on dispatch-lease, so its own GO on its spawn
# topic (its brief's Task:) was refused as a second topic.
NOW="$(date -u -d '-60 sec' +%Y%m%dT%H%M%SZ)"
SPAWN_T=9c438238-9e0c-4d75-9f20-a17fbf2ebca9 OTHER_T=22222222-3333-4444-8555-666666666666
for id in CLE-86 CLE-87 CLE-88; do printf '%s\tclaude\t%%0\t/x\t%s\n' "$id" "$NOW" >> "$SPOOL_ROOT/registry.tsv"; done
mkdir -p "$SPOOL_ROOT/CLE-86/lifetime" "$SPOOL_ROOT/CLE-88/lifetime"
printf '# Lane brief\n\nTopic: d50ef410-8a06-42a2-957f-9b341dbc1ad9 (context only)\nTask: %s\n' "$SPAWN_T" > "$SPOOL_ROOT/CLE-86/lifetime/brief.md"
bash "$SS" --from CLE-80 --to CLE-86 --kind task --task dispatch-lease --body lease --no-poke >/dev/null 2>&1
eq "a first task on dispatch-lease is delivered" 0 "$?"
bash "$SS" --from CLE-80 --to CLE-86 --kind task --task "$SPAWN_T" --body GO --no-poke >/dev/null 2>&1
eq "spawn topic: a lane whose first task came on dispatch-lease takes a task on its brief's Task:, exit 0" 0 "$?"
bash "$SS" --from CLE-80 --to CLE-86 --kind task --task dispatch-d50ef410-brief --body b --no-poke >/dev/null 2>&1
eq "spawn topic: dispatch-<topic8> of its Topic: is the same topic, exit 0" 0 "$?"
err="$(bash "$SS" --from CLE-80 --to CLE-86 --kind task --task "$OTHER_T" --body other --no-poke 2>&1 >/dev/null)"; rc=$?
eq "spawn topic: a real second topic is still refused, exit 3" 3 "$rc"
has "…naming the brief's topic" "that lane owns topic d50ef410-8a06-42a2-957f-9b341dbc1ad9" "$err"
# no brief: the first task not on a role task is the topic
bash "$SS" --from CLE-80 --to CLE-87 --kind task --task dispatch-lease --body lease --no-poke >/dev/null 2>&1
bash "$SS" --from CLE-80 --to CLE-87 --kind task --task "$SPAWN_T" --body first --no-poke >/dev/null 2>&1
eq "no brief: a role task does not set the topic, the next task does, exit 0" 0 "$?"
bash "$SS" --from CLE-80 --to CLE-87 --kind task --task "$OTHER_T" --body other --no-poke >/dev/null 2>&1
eq "no brief: a second real topic after it is refused, exit 3" 3 "$?"
# a brief older than the registry row is a former lane's: it does not count
printf 'Task: %s\n' "$OTHER_T" > "$SPOOL_ROOT/CLE-88/lifetime/brief.md"
touch -d '-2 hours' "$SPOOL_ROOT/CLE-88/lifetime/brief.md"
bash "$SS" --from CLE-80 --to CLE-88 --kind task --task "$SPAWN_T" --body first --no-poke >/dev/null 2>&1
eq "a former lane's brief (older than the registry row) does not set the topic, exit 0" 0 "$?"

# ---- a long body WARNs and still sends --------------------------------------
long="$(printf 'x%.0s' $(seq 1 1300))"
err="$(bash "$SS" --from CLE-80 --to CLE-82 --kind note --body "$long" --no-poke 2>&1 >/dev/null)"; rc=$?
eq "a 1300-char body: sent, exit 0" 0 "$rc"
has "…with a WARN to send a path" "put the detail in a file and send the path" "$err"
eq "…and it was delivered" 1 "$(n_inbox CLE-82)"
err="$(bash "$SS" --from CLE-80 --to CLE-82 --kind note --body short --no-poke 2>&1 >/dev/null)"
hasnt "a short body does not WARN" "send the path" "$err"

t_done
