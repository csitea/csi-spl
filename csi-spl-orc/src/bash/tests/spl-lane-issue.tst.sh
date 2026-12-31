#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_issue places a lane's issue and ends it (owner HUM-10,
# t1 5ea2e615 msg 346238a8; csi-spl-doc/doc/md/lane-issue-and-docs.md). The
# hub is stubbed (spl_desk_issue_run logs its args), so the test proves which
# calls are made: a brief with no key files one (wip, the lane assigned, the
# owner's words + the topic link) and records the key; a key is linked; a
# roster that does not know the lane keeps the issue's holder (a new one: its
# reporter, the desk, as a placeholder; never cleared, SPL-7967) and a pending
# file that do_spl_desk_up's seat retries; an end
# needs a reason; an end as done (SPL-2229) needs a cnf repo whose fetched
# origin trunk has the sha; a dry run calls nothing and writes nothing.
# No issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg
# 5863d0d6): a filed issue names a spec folder on origin/master and its epic
# (the brief's Epic: line, the spec's pin, or the hub's "Spec NNN" epic).
# A workspace lane (a `Workspace: <tenant>` brief line, a row in the box map
# workspace-repos.tsv; owner HUM-10 msgs ca8a036d, dbead7a1) files and ends
# its issue in that workspace, as the map's desk, no csi-spl spec, no post.
# A lane that only reviews or shares its placed key cannot end it (SPL-6099).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-lane-issue spl-lane-issue-applied spl-lane-issue-seat spl-lane-issue-topic-ws spl-desk-up"  # perf p15-01: only the run files whose functions it runs (in_orc, test-lib.inc.sh)
fails=0

S="$T/spool"
# The specs repo (LI_SPEC_REPO): 135 and 077 plain, 040 pins its epic, 099
# committed but never pushed (not on origin/master).
SR="$T/specs"
sg() { git -C "$SR/repo" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
git init -q --bare "$SR/origin.git" && git init -q -b master "$SR/repo"
for d in 135-work-process 077-plain 040-pinned; do mkdir -p "$SR/repo/csi-spl-doc/specs/$d"; printf '# Spec %s\n' "$d" >"$SR/repo/csi-spl-doc/specs/$d/spec.md"; done
printf '# Spec 040\n\nEpic SPL-74\n' >"$SR/repo/csi-spl-doc/specs/040-pinned/spec.md"
sg add -A && sg commit -q -m specs && sg remote add origin "$SR/origin.git" && sg push -q origin master 2>/dev/null
mkdir -p "$SR/repo/csi-spl-doc/specs/099-local-only" && echo x >"$SR/repo/csi-spl-doc/specs/099-local-only/spec.md"
sg add -A && sg commit -q -m local-only
export LI_SPEC_REPO="$SR/repo"
ES=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1'
mkdir -p "$S/dispatch" "$S/c-123/lifetime" "$T/state/dev/desk/t1/box-a/spool/c-002"
printf '%s\n' LEASE_MASTER=c-002 LEASE_ORCH=c-001 LEASE_ENV=dev LEASE_TENANT=t1 >"$S/dispatch/lease.conf"
cat >"$T/brief.md" <<'EOF'
# Brief: make the widget blue (one lane)

Owner HUM-10, t1 topic 5ea2e615-ca23-451f-9fea-e1b87c369476: "make it blue".

Spec: csi-spl-doc/specs/135-work-process
Epic: SPL-1

## Task
Paint it.
EOF
cp "$T/brief.md" "$S/c-123/lifetime/brief.md"

STUBS='do_spl_desk_cnf() { SPL_WUI_URL=https://wui.invalid; return 0; }
spl_desk_issue_run() {
  local a; for a in "$@"; do printf "%s|" "$a"; done >>"$STUB_LOG"; echo >>"$STUB_LOG"
  [[ "$1" == list ]] && { printf "%s\n" "${EPICS:-no epics}"; return 0; }
  [[ "$1" == get ]] && { [[ -n "${ISSUE_GET:-}" ]] && printf "%s\n" "$ISSUE_GET"; return 0; }
  echo "$DESK_AGENT" >>"$STUB_LOG.as"; echo "$TENANT_ID $ENV" >>"$STUB_LOG.tenant"
  if [[ "$1" =~ ^(comment|update)$ && "$DESK_AGENT" == "${NOT_ANNOUNCED:-none}" ]]; then
    echo "FATAL spool issue $1 as $DESK_AGENT: spool: hub refused: from_not_announced ($DESK_AGENT is not an agent announced by box-a)" >&2; return 1
  fi
  # ARCHIVE_ON_UPDATE: the last open issue of an epic; its close auto-closes
  # the epic (SPL-1729), whose cascade archives this issue too.
  if [[ "$1" == comment && -e "$STUB_LOG.archived" ]]; then echo "FATAL spool issue comment as $DESK_AGENT: spool: hub refused: not_found (no such issue)" >&2; return 1; fi
  [[ "$1" == update && "${ARCHIVE_ON_UPDATE:-0}" == 1 ]] && : >"$STUB_LOG.archived"
  if [[ "$1" =~ ^(create|update)$ && -n "${DESC_COPY:-}" ]]; then
    local i; for ((i = 1; i <= $#; i++)); do [[ "${!i}" == --description-file ]] && { i=$((i + 1)); cp "${!i}" "$DESC_COPY.$1"; }; done
    # SPL-9355: .desc = the description as sent; .create = it plus one line per attribute flag
    if [[ "$1" == create ]]; then cp "$DESC_COPY.create" "$DESC_COPY.desc"
      for ((i = 2; i < $#; i += 2)); do local v=$((i + 1)); case "${!i}" in
        --context) echo "Context / Why: ${!v}" ;; --scope) echo "Scope & Non-Goals: ${!v}" ;; --acceptance) echo "Acceptance Criteria: ${!v}" ;;
        --anchor) echo "Traceability anchor: ${!v}" ;; --type) echo "Type: ${!v}" ;; esac; done >>"$DESC_COPY.create"
    fi
  fi
  if [[ "${ROSTER:-1}" == 0 && " $* " =~ " --assignee c-123"(@box-[ab])?" " ]]; then echo "FATAL spool issue $1 as c-002: hub refused: bad_assignee"; return 1; fi
  # TWO_BOXES: box-a and box-b announce c-123 (locateAgent, agent_box.go): 1 = a bare id is refused, all = the full one too
  if [[ " $* " == *" --assignee c-123 "* && -n "${TWO_BOXES:-}" ]] || [[ " $* " == *" --assignee c-123@box-a "* && "${TWO_BOXES:-}" == all ]]; then
    echo "FATAL spool issue $1 as c-002: hub refused: bad_assignee (c-123 is ambiguous: c-123@box-a, c-123@box-b; add @<box>)"; return 1; fi
  [[ "$1" == link && "${LINK_FAIL:-0}" == 1 ]] && { echo "FATAL spool issue link as c-002: hub refused: unknown_discussion"; return 1; }
  # GHOST: an epic the workspace does not have; NEED_EPIC: the refusal of spec 135 12.5, as the CLI prints it
  if [[ "$1" == create && -n "${GHOST:-}" && " $* " == *" --epic $GHOST "* ]]; then echo "FATAL spool issue create as $DESK_AGENT: hub refused: unknown_parent"; return 1; fi
  if [[ "$1" == create && -n "${NEED_EPIC:-}" && ( " $* " != *" --epic "* || "$NEED_EPIC" == always ) ]]; then
    echo "FATAL spool issue create as $DESK_AGENT: spool: hub refused: issue_attrs_required (a new issue needs every required attribute; missing: ${MISSING:-epic}. Send each in its own field (attr_context))"; return 1
  fi
  if [[ "$1" == create && "${REFUSE_TOPIC:-0}" == 1 ]]; then
    local j; for ((j = 1; j <= $#; j++)); do [[ "${!j}" == --description-file ]] && { j=$((j + 1)); break; }; done
    [[ "$(sed -n 2p "${!j}")" == /t/8af34b9c-d2e7-e4e9-65b1-9b765c75ca9d ]] || { echo "FATAL spool issue create as c-002: hub refused: unknown_discussion"; return 1; }
  fi
  local ds=""; [[ -n "${RESOLVE:-}" ]] && ds=", \"discussions\": [{\"task_id\": \"$RESOLVE\"}]"
  # the hub (SPL-7967): a create with no assignee is held by its reporter, the desk
  local who="$DESK_AGENT" k; for ((k = 1; k < $#; k++)); do [[ "${!k}" == --assignee ]] && { k=$((k + 1)); who="${!k}"; }; done
  [[ "$1" == create ]] && echo "{\"op\": \"create\", \"result\": {\"key\": \"SPL-42\", \"epic\": \"SPL-1\", \"assignee\": \"$who\"$ds}}"
  return 0
}
do_spl_desk_reply() { printf "post|%s|%s|%s|\n" "$DESK_TASK" "$DRY_RUN" "$DESK_BODY" >>"$STUB_LOG"; }
'
run() {  # VAR=value... -> output in $T/o, rc in $rc
  : >"$T/calls.log"; : >"$T/calls.log.as"; : >"$T/calls.log.tenant"; rm -f "$T/calls.log.archived"
  SNIPPET="${STUBS}do_spl_lane_issue" in_orc SPOOL_ROOT="$S" SPOOL_DESK_BOX=box-a TENANT_ID= "$@" >"$T/o" 2>&1; rc=$?
}

# A dry run calls nothing and writes nothing.
run AGENT_ID=c-123 BRIEF="$T/brief.md"
[[ $rc -eq 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue" ]] && grep -q 'would: spool issue create' "$T/o" &&
  pass "dry run: plans the create, no hub call, no file" || fail "dry run (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"

# No key: files one.
run AGENT_ID=c-123 BRIEF="$T/brief.md" DESC_COPY="$T/desc.md" DRY_RUN=0
line="$(head -1 "$T/calls.log")"
[[ $rc -eq 0 && "$(cat "$S/c-123/lifetime/issue" 2>/dev/null)" == SPL-42 ]] &&
  pass "no key: files one and records SPL-42 in lifetime/issue" || fail "file (rc=$rc): $(cat "$T/o")"
[[ "$line" == "create|--title|make the widget blue (one lane)|--description-file|"*"|--status|wip|--epic|SPL-1|--assignee|c-123@box-a|" ]] &&
  pass "... title = the brief's heading, status wip, under the brief's epic, the lane assigned" || fail "create args: $line"
grep -q '"make it blue"' "$T/desc.md.create" && grep -qx -- '- Lane: c-123' "$T/desc.md.create" &&
  grep -qx -- '- Topic: https://wui.invalid/t/5ea2e615-ca23-451f-9fea-e1b87c369476' "$T/desc.md.create" && ! grep -q 'Paint it' "$T/desc.md.create" &&
  pass "... description = the owner's words up to the first ## + the lane + the topic link" || fail "description: $(cat "$T/desc.md.create")"
grep -qx 'Issue: SPL-42' "$S/c-123/lifetime/brief.md" && pass "... the recorded brief carries the key" || fail "brief: $(tail -2 "$S/c-123/lifetime/brief.md")"

# Q4A (spec 135 section 7.1): the card starts the description, names its own
# key once filed, and the key is posted back in the topic.
[[ "$(sed -n 1,4p "$T/desc.md.create")" == $'## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\n\n## Restart' ]] &&
  grep -qx -- '- key: <new>' "$T/desc.md.create" && grep -qx -- '- last citing sha: none' "$T/desc.md.create" &&
  grep -qx -- '- spec: csi-spl-doc/specs/135-work-process' "$T/desc.md.create" &&
  pass "card: ## Source /t/<topic> then ## Restart at the top of the description" || fail "card: $(head -16 "$T/desc.md.create")"
grep -q '^update|--ref|SPL-42|--description-file|' "$T/calls.log" && grep -qx -- '- key: SPL-42' "$T/desc.md.update" &&
  grep -q '"make it blue"' "$T/desc.md.update" && pass "... once filed, the card names SPL-42" || fail "card key: $(cat "$T/calls.log")"
# SPL-6912 (t1 78f0138c msg d4ebf6f8): a placed lane is building, so its
# post-back says **In progress** (how-to-post.md rule 15), never Planned.
grep -qxE 'post\|5ea2e615-ca23-451f-9fea-e1b87c369476\|0\|\*\*In progress\*\* \(lane c-123, since [0-2][0-9]:[0-5][0-9]Z\): tracked as \*\*SPL-42\*\*: make the widget blue \(one lane\)\.\|' "$T/calls.log" &&
  pass "... the key is posted back in the topic: **In progress** (lane c-123, since HH:MMZ)" || fail "post back: $(cat "$T/calls.log")"
! grep -q 'asked by' "$T/calls.log" && pass "... a local spawn's post-back names no asker (SPL-7922)" || fail "local post names an asker: $(cat "$T/calls.log")"
! grep -q '^post|.*Planned, not built yet' "$T/calls.log" &&
  pass "... a placement's post-back never says Planned, not built yet (SPL-6912)" || fail "place post says Planned: $(cat "$T/calls.log")"
# SPL-7922: a spawn another box asked for (spawn-remote.sh --serve) is noted by
# this box's desk, the only sender the hub takes from here, so the note names
# the lane's box and the dispatcher who asked. 2026-12-13 21:25Z: such a note
# read as a post of this box's own idle c-003.
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_ASKED_BY=c-003@box-b DRY_RUN=0
grep -qxE 'post\|5ea2e615-ca23-451f-9fea-e1b87c369476\|0\|\*\*In progress\*\* \(lane c-123@box-a, asked by c-003@box-b, since [0-2][0-9]:[0-5][0-9]Z\): tracked as \*\*SPL-42\*\*: make the widget blue \(one lane\)\.\|' "$T/calls.log" &&
  pass "SPL-7922: a remote spawn's post-back names the dispatcher who asked and the lane's box" || fail "remote post: $(cat "$T/calls.log")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_ASKED_BY='c-003@box-b **x**' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -q '^post|.*In progress\*\* (lane c-123, since ' "$T/calls.log" && ! grep -q 'asked by' "$T/calls.log" &&
  pass "SPL-7922: an asker that is no <id>@<box> is left out, the issue and the note stand" || fail "bad asker (rc=$rc): $(cat "$T/calls.log")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -q '^create|' "$T/calls.log" && ! grep -q '^post|' "$T/calls.log" &&
  pass "control: LANE_ISSUE_POST=0 files the issue, posts nothing" || fail "post control (rc=$rc): $(cat "$T/calls.log")"
run AGENT_ID=c-123 BRIEF="$T/brief.md"
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'would: post' "$T/o" &&
  pass "dry run: plans the post, posts nothing" || fail "dry post (rc=$rc): $(cat "$T/o")"

# A key: linked, never a second issue.
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q '^create' "$T/calls.log" && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-a|' "$T/calls.log" &&
  grep -q '^comment|--ref|SPL-7|--body|Lane c-123 placed on SPL-7' "$T/calls.log" && [[ "$(cat "$S/c-123/lifetime/issue")" == SPL-7 ]] &&
  ! grep -q '^post|' "$T/calls.log" && pass "a key: wip, the lane assigned, a comment; no create, no post (no migration)" || fail "link (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"

# SPL-6096: every further `Topic: <full uuid>` line is linked to the issue too
# (round 24 row 01 linked only the round topic, so 32cb9c05 got no done post);
# the first topic and a repeat of it are not linked again; best effort.
{ cat "$T/brief.md"; printf '%s\n' 'Topic: 32cb9c05-f8c8-4f32-9cfd-8ff736c28d8d' 'Topic: 5EA2E615-ca23-451f-9fea-e1b87c369476' 'Topic: 32cb9c05-f8c8-4f32-9cfd-8ff736c28d8d' '  see topic 7d1e0a42-0000-4000-8000-000000000001'; } >"$T/brief-mt.md"
MT='link|--ref|SPL-7|--discussion|32cb9c05-f8c8-4f32-9cfd-8ff736c28d8d|'
run AGENT_ID=c-123 BRIEF="$T/brief-mt.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^link|' "$T/calls.log")" == 1 ]] && grep -qx -- "$MT" "$T/calls.log" &&
  pass "further Topic: lines: a key links 32cb9c05 once; the first topic, its repeat and prose are not linked" || fail "more topics key (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief-mt.md" DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^link|' "$T/calls.log")" == 1 ]] && grep -qx -- "${MT/SPL-7/SPL-42}" "$T/calls.log" &&
  pass "... a filed issue links it too (SPL-42)" || fail "more topics create (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief-mt.md" LANE_ISSUE_KEY=SPL-7
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'would: spool issue link --ref SPL-7 --discussion 32cb9c05-f8c8-4f32-9cfd-8ff736c28d8d' "$T/o" &&
  pass "... a dry run prints the link, calls nothing" || fail "more topics dry (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief-mt.md" LANE_ISSUE_KEY=SPL-7 LINK_FAIL=1 DRY_RUN=0
[[ $rc -eq 0 && "$(cat "$S/c-123/lifetime/issue")" == SPL-7 ]] && grep -q 'WARN SPL-7: the hub did not link the brief.s further topic 32cb9c05-f8c8-4f32-9cfd-8ff736c28d8d: .*unknown_discussion' "$T/o" &&
  pass "... a refused link is a WARN, the placement still lands" || fail "more topics refused (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q '^link|' "$T/calls.log" && pass "control: a brief with one topic links nothing more" || fail "one topic (rc=$rc): $(cat "$T/calls.log")"

# SPL-7172 + SPL-7967: the roster does not announce the lane (bad_assignee):
# the call again WITHOUT --assignee, never `--assignee ''` (the hub refuses to
# clear an assignee and an issue is never unassigned, owner msgs fa1c4990,
# 5eed8c23; red control: the old func sent --assignee ''), and
# lifetime/issue-assignee-pending (key, tenant, env, placeholder) for the retry.
PEND="$S/c-123/lifetime/issue-assignee-pending"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ROSTER=0 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|' "$T/calls.log" && ! grep -q -- '--assignee||' "$T/calls.log" &&
  grep -q 'does not announce c-123' "$T/o" && [[ "$(cat "$PEND" 2>/dev/null)" == $'SPL-7\tt1\tdev\t' ]] &&
  pass "bad_assignee: no --assignee (the holder kept, never cleared), said why, the key pending in lifetime/issue-assignee-pending" ||
  fail "roster fallback (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o") / $(cat "$PEND" 2>/dev/null)"
grep -q 'c-002' "$T/calls.log.as" && pass "... the desk still makes the call" || fail "as: $(cat "$T/calls.log.as")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" ROSTER=0 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -q '^create|.*|--epic|SPL-1|$' "$T/calls.log" && ! grep -q -- '--assignee||' "$T/calls.log" &&
  [[ "$(cat "$PEND" 2>/dev/null)" == $'SPL-42\tt1\tdev\tc-002' ]] &&
  pass "... a filed issue too: created with no --assignee (the hub gives it its reporter c-002), SPL-42 pending with c-002 as placeholder" ||
  fail "create no assignee (rc=$rc): $(cat "$T/calls.log") / $(cat "$PEND" 2>/dev/null)"

# LANE_ISSUE_OP=assign retries it (do_spl_desk_up runs it when it seats the lane).
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ROSTER=0 DRY_RUN=0
[[ $rc -eq 0 && -s "$PEND" ]] && grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-a|' "$T/calls.log" && grep -q 'does not announce c-123@box-a (not seated on the t1 desk): SPL-42 stays' "$T/o" &&
  pass "assign: still not announced: rc 0, the pending file kept" || fail "assign kept (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign
[[ $rc -eq 0 && -s "$PEND" && ! -s "$T/calls.log" ]] && grep -q 'would: spool issue update --ref SPL-42 --assignee c-123@box-a' "$T/o" &&
  pass "assign: a dry run prints the update, calls nothing" || fail "assign dry (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ENV=prd TENANT_ID=t1 DRY_RUN=0
[[ $rc -eq 0 && -s "$PEND" && ! -s "$T/calls.log" ]] && grep -q 'SPL-42 of c-123 is in t1 (dev), not t1 (prd)' "$T/o" &&
  pass "assign: a seat in another env assigns nothing" || fail "assign other env (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-a|' "$T/calls.log" && grep -q 'OK SPL-42 is assigned to c-123' "$T/o" &&
  pass "assign: announced now: the lane assigned, the pending file removed" || fail "assign (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign DRY_RUN=0
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'c-123 has no pending assignee' "$T/o" &&
  pass "assign: nothing pending: no hub call" || fail "assign none (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf 'SPL-7\tt1\tdev\n' >"$PEND"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "a placement the hub assigns removes a stale pending file" || fail "stale pending (rc=$rc): $(cat "$T/calls.log")"

# SPL-7969: c-123 lives on box-a and box-b. A bare id is refused as ambiguous
# and read as "not announced", so the issue stayed with the placing desk. The
# lane is named with its box, at the placement and at the pending retry (of a
# file the old code wrote). Red control: the old func sends the bare c-123.
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 TWO_BOXES=1 DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-a|' "$T/calls.log" && ! grep -q WARN "$T/o" &&
  pass "SPL-7969 placement: an id on two boxes is assigned as c-123@box-a, nothing pending" || fail "7969 place (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf 'SPL-7\tt1\tdev\tc-002\n' >"$PEND"; cp "$PEND" "$T/pend.old"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign TWO_BOXES=all DRY_RUN=0
[[ $rc -eq 0 ]] && cmp -s "$PEND" "$T/pend.old" && grep -q 'INFO the hub calls c-123@box-a ambiguous, more than one box announces the id: SPL-7 stays with c-002' "$T/o" && ! grep -q 'does not announce' "$T/o" &&
  pass "SPL-7969 retry: still ambiguous: said so, not 'not announced', the pending file kept" || fail "7969 ambiguous retry (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign TWO_BOXES=1 ISSUE_GET='{"result":{"issue":{"key":"SPL-7","status":"wip","assignee":"c-002@box-a"}}}' DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "SPL-7969 retry: c-123@box-a is taken from the placeholder, bare c-002 in the file, c-002@box-a on the hub" || fail "7969 retry (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 TWO_BOXES=all DRY_RUN=0
[[ $rc -eq 0 && -s "$PEND" ]] && grep -q 'WARN the hub calls c-123@box-a ambiguous' "$T/o" && ! grep -q 'does not announce' "$T/o" &&
  pass "SPL-7969 placement: ambiguous has its own message, the key pending" || fail "7969 ambiguous place (rc=$rc): $(cat "$T/o")"
rm -f "$PEND"
# W1: the desk on box-a files for a lane on box-b (LANE_ISSUE_BOX); box-a has a
# c-123 of its own, which must not get it. Red control: 576675ea5e sends c-123@box-a.
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 LANE_ISSUE_BOX=box-b TWO_BOXES=1 DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-b|' "$T/calls.log" && ! grep -q 'c-123@box-a' "$T/calls.log" &&
  pass "SPL-7969 W1: desk on box-a, lane on box-b: c-123@box-b, never the namesake" || fail "W1 place (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 LANE_ISSUE_BOX=box-b ISSUE_GET='{"result":{"issue":{"key":"SPL-7","status":"wip","assignee":"c-123@box-a"}}}' DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q -- '--assignee' "$T/calls.log" && grep -q 'c-123@box-a holds it' "$T/calls.log" &&
  pass "SPL-7969 W1: an issue the namesake holds is not the lane's: kept" || fail "W1 namesake holds (rc=$rc): $(cat "$T/calls.log")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_BOX=box-b ROSTER=0 DRY_RUN=0
[[ $rc -eq 0 && "$(cat "$PEND")" == $'SPL-42\tt1\tdev\tc-002\tbox-b' ]] && run AGENT_ID=c-123 LANE_ISSUE_OP=assign DESK_BOX=box-a DRY_RUN=0 &&
  grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-b|' "$T/calls.log" && [[ ! -e "$PEND" ]] &&
  pass "SPL-7969 W1 retry: the pending file names the lane's box, the retry uses it" || fail "W1 pending (rc=$rc): $(cat "$PEND") / $(cat "$T/calls.log")"
printf 'SPL-7\tacme\tdev\n' >"$PEND"; printf 'acme\tdev\n' >"$S/c-123/lifetime/issue-tenant"
printf 'acme\tdev\tr\t/x\t-\thttps://x.invalid\tc-900\tbox-a\n' >"$T/w1.map"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign DESK_BOX=box-b SPOOL_WORKSPACE_REPOS_MAP="$T/w1.map" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--assignee|c-123@box-b|' "$T/calls.log" &&
  pass "SPL-7969 W1 retry: an old pending file: the box that seats the lane, not the workspace's desk box" || fail "W1 old pending (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
rm -f "$PEND" "$S/c-123/lifetime/issue-tenant"
ok=1; for b in 'box b' 'x;y' Box -b "$(printf 'b%.0s' {1..33})"; do
  run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 LANE_ISSUE_BOX="$b" DRY_RUN=0
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'FATAL LANE_ISSUE_BOX' "$T/o" || { ok=0; fail "W1 bad box '$b' (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"; }
done; (( ! ok )) || pass "SPL-7969 W1: a bad LANE_ISSUE_BOX is refused, no hub call"
STUBS0="$STUBS"; STUBS+='spl_desk_action_hop_to() { printf deskuser; }; spl_desk_action_hop() { shift 5; local v; for v in "$@"; do echo "$v=${!v:-}"; done; }
'
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 LANE_ISSUE_BOX=box-b DRY_RUN=0; STUBS="$STUBS0"
grep -qx 'LANE_ISSUE_BOX=box-b' "$T/o" && pass "SPL-7969 W1: the hop to the desk's user carries the lane's box" || fail "W1 hop (rc=$rc): $(cat "$T/o")"

# SPL-8490: LANE_ISSUE_OP=seat, which spawn-window.sh runs once a lane's window
# is up (every path: placer, hand spawn, a spawn-remote request's far box).
# The pending assignee seats the lane on this box's pinned desk through
# do_spl_desk_up (stubbed: it puts the lane in the desk's spool, the roster the
# sidecar announces, and runs the real seat step spl_desk_up_seated, whose
# assign clears the key); a desk that scans the fleet root itself only retries
# the assign; an unpinned desk mints nothing. Red control: without the op the
# action refuses it, and the lane is never seated.
SEATD="$T/state/dev/desk/t1/box-a"
SEAT_STUB='do_spl_desk_up() { printf "desk_up|%s|%s|%s|%s|\n" "$DESK_AGENT" "$DESK_BOX" "$SPOOL_FLEET_ROOT" "$DRY_RUN" >>"$STUB_LOG"
  [[ "${DESK_UP_FAIL:-0}" == 1 ]] && { echo "FATAL no live hub-run sidecar"; return 1; }
  mkdir -p "'"$SEATD"'/spool/$DESK_AGENT"; spl_desk_up_seated "$TENANT_ID" "$DESK_BOX" "$DESK_AGENT" https://wui.invalid; }
'
seat() {  # VAR=value... -> output in $T/o, rc in $rc
  : >"$T/calls.log"; : >"$T/calls.log.as"; : >"$T/calls.log.tenant"
  SNIPPET="${STUBS}${SEAT_STUB}do_spl_lane_issue" in_orc SPOOL_ROOT="$S" SPOOL_DESK_BOX=box-a TENANT_ID= LANE_ISSUE_SEAT_WAIT=0 "$@" >"$T/o" 2>&1; rc=$?
}
rm -rf "$SEATD/spool/c-123"; rm -f "$SEATD/pinned"
printf 'SPL-42\tt1\tdev\tc-002\n' >"$PEND"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0
[[ $rc -eq 0 && -s "$PEND" && ! -s "$T/calls.log" && ! -d "$SEATD/spool/c-123" ]] && grep -q 'WARN c-123 is not seated: the t1 desk box-a (dev) is not pinned on this box' "$T/o" &&
  grep -q 'DESK_AGENT=c-123 DRY_RUN=0 ./run -a do_spl_desk_up' "$T/o" &&
  pass "seat: an unpinned desk: a WARN with the command, no desk_up (no key minted), the key kept pending" || fail "seat unpinned (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
echo box-a >"$SEATD/pinned"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat
[[ $rc -eq 0 && -s "$PEND" && ! -s "$T/calls.log" ]] && grep -q 'DRY_RUN would: seat c-123 on box-a in t1 (dev)' "$T/o" &&
  pass "seat: a dry run plans the seat, calls nothing" || fail "seat dry (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0 DESK_UP_FAIL=1
[[ $rc -eq 0 && -s "$PEND" ]] && grep -q 'WARN c-123 is not seated: do_spl_desk_up failed' "$T/o" &&
  pass "seat: a failed desk_up is a WARN, rc 0, the key kept pending" || fail "seat fail (rc=$rc): $(cat "$T/o")"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" && -d "$SEATD/spool/c-123" ]] && grep -qx "desk_up|c-123|box-a|$S|0|" "$T/calls.log" &&
  grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-a|' "$T/calls.log" && grep -q 'OK c-123 is seated on box-a in t1 (dev): its pending assignee of SPL-42 is settled' "$T/o" &&
  pass "seat: a pinned desk seats the lane (in the desk's roster) and its seat step assigns SPL-42; the pending file is gone" ||
  fail "seat (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'OK c-123 needs no seat: no pending assignee' "$T/o" &&
  pass "seat: nothing pending: no desk_up, no hub call" || fail "seat none (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf 'SPL-42\tt1\tprd\tc-002\n' >"$PEND"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0
[[ $rc -eq 0 && -s "$PEND" && ! -s "$T/calls.log" ]] && grep -q 'SPL-42 of c-123 is in t1 (prd), not t1 (dev): no seat here' "$T/o" &&
  pass "seat: a key pending in another env seats nothing here" || fail "seat other env (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# A desk whose spool dir IS the fleet root (a symlink): the lane is on its scan
# already, so no desk_up; the assign is retried until the hub announces it.
S_C002=0; [[ -d "$S/c-002" ]] || { mkdir -p "$S/c-002"; S_C002=1; }
rm -rf "$SEATD/spool"; ln -s "$S" "$SEATD/spool"
printf 'SPL-42\tt1\tdev\tc-002\n' >"$PEND"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0 ROSTER=0 LANE_ISSUE_SEAT_TRIES=3
[[ $rc -eq 0 && -s "$PEND" ]] && ! grep -q '^desk_up|' "$T/calls.log" && [[ "$(grep -c '^update|--ref|SPL-42|--assignee|c-123@box-a|$' "$T/calls.log")" == 3 ]] &&
  grep -q 'WARN c-123 is on the desk.s scan .* after 3 tries' "$T/o" &&
  pass "seat: a desk that scans the fleet root: no desk_up, 3 assign tries, then a WARN, the key kept pending" || fail "seat scanned (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
seat AGENT_ID=c-123 LANE_ISSUE_OP=seat DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && ! grep -q '^desk_up|' "$T/calls.log" && grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-a|' "$T/calls.log" &&
  grep -q 'OK c-123 is on the desk.s scan already' "$T/o" &&
  pass "seat: ... announced: assigned with no desk_up, the pending file gone" || fail "seat scanned ok (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
rm -f "$SEATD/spool" "$SEATD/pinned"; mkdir -p "$SEATD/spool/c-002"; (( S_C002 )) && rmdir "$S/c-002"

# SPL-7723: a lane placed on a key another LIVE agent holds, or with a brief
# saying Issue-Role: shared, never takes the assignee, at the placement and at
# the pending apply; the lane is named in a comment instead (red on a169b38428:
# SPL-7711 c-039 -> c-055 at a desk up and -> c-060 at an R7 placement,
# SPL-7712 c-047 -> c-049). Live = this box's fresh run report runs it, or
# another box's agent (not provable here).
RUNREP="$S/dispatch/agent-run.tsv"
runrep() { printf '# agent-run v1 %s\n' "$(date +%s)" >"$RUNREP"; printf '%s\trun\n' c-002 "$@" >>"$RUNREP"; }
held() { printf '{"result":{"issue":{"key":"SPL-7","status":"wip","assignee":"%s","description":"","discussions":[]}}}' "$1"; }
no_assignee_write() { ! grep -q -- '--assignee' "$T/calls.log"; }
runrep c-039
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ISSUE_GET="$(held c-039@box-a)" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|' "$T/calls.log" && no_assignee_write &&
  grep -q '^comment|--ref|SPL-7|--body|Lane c-123 placed on SPL-7, status wip; the assignee is left as it is: c-039@box-a holds it, a live agent.' "$T/calls.log" &&
  [[ "$(cat "$S/c-123/lifetime/issue")" == SPL-7 && ! -e "$PEND" ]] &&
  pass "SPL-7723 placement: a key a live agent (c-039@box-a) holds: wip, no --assignee, the lane named in a comment" ||
  fail "7723 live holder (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ISSUE_GET="$(held c-039@box-z)" ROSTER=0 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|' "$T/calls.log" && no_assignee_write && [[ ! -e "$PEND" ]] &&
  pass "... a holder on another box counts as live: kept, and no pending file for a later desk up" ||
  fail "7723 other box (rc=$rc): $(cat "$T/calls.log") / $(cat "$PEND" 2>/dev/null)"
{ cat "$T/brief.md"; printf '%s\n' 'Issue-Role: shared'; } >"$T/brief-shared.md"
run AGENT_ID=c-123 BRIEF="$T/brief-shared.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|' "$T/calls.log" && no_assignee_write &&
  grep -q '^comment|--ref|SPL-7|--body|Lane c-123 placed on SPL-7, status wip; the assignee is left as it is: the brief says Issue-Role: shared.' "$T/calls.log" &&
  pass "SPL-7723 placement: an Issue-Role: shared brief: wip, no --assignee, the lane named in a comment" ||
  fail "7723 shared (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf 'SPL-7\tt1\tdev\n' >"$PEND"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ISSUE_GET="$(held c-039@box-a)" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && no_assignee_write && grep -q 'OK SPL-7 is not assigned to c-123: c-039@box-a holds it' "$T/o" &&
  grep -q '^comment|--ref|SPL-7|--body|Lane c-123 is seated on SPL-7; the assignee is left as it is: c-039@box-a holds it, a live agent.' "$T/calls.log" &&
  pass "SPL-7723 pending apply (desk up): a key a live agent holds is not assigned, a comment, the pending file dropped" ||
  fail "7723 pending (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o") / $(cat "$PEND" 2>/dev/null)"
# Controls: a gone holder (a fresh report without it), the lane itself and a
# member are taken as before; the pending apply assigns a gone holder's key.
runrep
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ISSUE_GET="$(held c-039@box-a)" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "control: a holder this box's fresh run report does not run (gone): the lane assigned" || fail "7723 gone (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
for h in c-123 c-123@box-a HUM-10; do
  run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ISSUE_GET="$(held "$h")" DRY_RUN=0
  [[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-123@box-a|' "$T/calls.log" &&
    pass "control: assignee $h: the lane assigned" || fail "7723 $h (rc=$rc): $(cat "$T/calls.log")"
done
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 ISSUE_GET="$(held c-123@box-b)" DRY_RUN=0
[[ $rc -eq 0 ]] && no_assignee_write && grep -q 'left as it is: c-123@box-b holds it' "$T/calls.log" &&
  pass "SPL-7969: the same id on another box is another agent: kept" || fail "7969 other box (rc=$rc): $(cat "$T/calls.log")"
printf 'SPL-7\tt1\tdev\n' >"$PEND"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ISSUE_GET="$(held c-039@box-a)" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "control: the pending apply assigns a gone holder's key" || fail "7723 pending gone (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# SPL-7967: the placeholder (the placing desk the hub gave the new issue, live)
# never keeps it: the pending apply hands it to the lane. Red control: the
# keeper without its 5th arg kept it ("c-002@box-a holds it, a live agent").
runrep c-002
printf 'SPL-7\tt1\tdev\tc-002@box-a\n' >"$PEND"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ISSUE_GET="$(held c-002@box-a)" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && grep -qx 'update|--ref|SPL-7|--assignee|c-123@box-a|' "$T/calls.log" && grep -q 'OK SPL-7 is assigned to c-123' "$T/o" &&
  pass "SPL-7967 pending apply: the live placeholder c-002@box-a hands the key to the lane" ||
  fail "7967 placeholder (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf 'SPL-7\tt1\tdev\tc-002@box-a\n' >"$PEND"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign ISSUE_GET="$(held c-039@box-z)" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$PEND" ]] && no_assignee_write && grep -q 'OK SPL-7 is not assigned to c-123: c-039@box-z holds it' "$T/o" &&
  pass "control: another live holder than the placeholder still keeps it" ||
  fail "7967 other holder (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
rm -f "$RUNREP" "$PEND"

# do_spl_desk_up's seat runs the assign for the seated agent, in the seat's
# tenant and env only; a failed assign is a WARN, never a failed seat.
seated() {  # PENDING-LINE ASSIGN-RC [VAR=value...]
  local pl="$1" arc="$2"; shift 2
  mkdir -p "$T/fl/c-123/lifetime"; rm -f "$T/fl/c-123/lifetime/issue-assignee-pending" "$T/seat.log"
  [[ -n "$pl" ]] && printf '%s\n' "$pl" >"$T/fl/c-123/lifetime/issue-assignee-pending"
  SNIPPET='do_spl_lane_issue() { echo "assign|$SPOOL_ROOT|$AGENT_ID|$LANE_ISSUE_OP|$TENANT_ID|$ENV|$DESK_BOX|$DRY_RUN|${DESK_AGENT:-}" >>"$T_SEAT"; return "$ARC"; }
spl_desk_up_seated t1 box-a c-123 https://wui.invalid' IN_ORC_RUN=spl-desk-up in_orc SPOOL_FLEET_ROOT="$T/fl" T_SEAT="$T/seat.log" ARC="$arc" "$@" >"$T/o" 2>&1; rc=$?
}
seated $'SPL-7\tt1\tdev' 0
[[ $rc -eq 0 && "$(cat "$T/seat.log" 2>/dev/null)" == "assign|$T/fl|c-123|assign|t1|dev|box-a|0|" ]] && grep -q 'OK c-123 is seated on box-a in t1 (dev)' "$T/o" &&
  pass "desk up: a seated lane with a pending key runs LANE_ISSUE_OP=assign for it" || fail "seated (rc=$rc): $(cat "$T/seat.log" 2>/dev/null) / $(cat "$T/o")"
seated $'SPL-7\tt1\tdev' 1
[[ $rc -eq 0 ]] && grep -q 'WARN c-123 is seated, but its pending issue assignee (SPL-7) was not set' "$T/o" &&
  pass "... a failed assign is a WARN, the seat still rc 0" || fail "seated warn (rc=$rc): $(cat "$T/o")"
seated $'SPL-7\tcsitea\tdev' 0
[[ $rc -eq 0 && ! -e "$T/seat.log" ]] && pass "... a seat in another tenant runs no assign" || fail "seated other tenant: $(cat "$T/seat.log" 2>/dev/null)"
seated '' 0
[[ $rc -eq 0 && ! -e "$T/seat.log" ]] && grep -q 'OK c-123 is seated' "$T/o" && pass "... nothing pending: no assign" || fail "seated none: $(cat "$T/seat.log" 2>/dev/null) / $(cat "$T/o")"

# SPL-1707: the desk files as an agent its sidecar announces. 2026-10-13 on a satellite box:
# c-002 on a usage-limit screen (run report "stop"), the lease on box-b, so the
# sidecar left c-002 out and the hub refused it (from_not_announced).
mkdir -p "$T/state/dev/desk/t1/box-a/spool/c-946"
printf '# agent-run v1 1\nc-002\tstop\twd S2: HIT 10s ago\nc-946\trun\n' >"$S/dispatch/agent-run.tsv"
echo "c-002@box-b 1" >"$S/dispatch/lease"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-946 ]] && grep -q 'does not announce c-002' "$T/o" &&
  pass "c-002 stopped, the lease on box-b: files as c-946, which the desk announces, said why" || fail "announced pick (rc=$rc): $(cat "$T/calls.log.as") / $(cat "$T/o")"
echo "c-002@box-a 1" >"$S/dispatch/lease"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-002 ]] && ! grep -q 'does not announce' "$T/o" &&
  pass "control: the lease mirror seats c-002 on box-a: files as c-002" || fail "lease control (rc=$rc): $(cat "$T/calls.log.as")"
echo "c-002@box-b 1" >"$S/dispatch/lease"
printf '# agent-run v1 1\nc-002\tstop\theld: rotation since 5s\nc-946\trun\n' >"$S/dispatch/agent-run.tsv"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-002 ]] &&
  pass "control: a rotation holds c-002: files as c-002" || fail "held control (rc=$rc): $(cat "$T/calls.log.as")"
printf '# agent-run v1 1\nc-002\tstop\twd S2: HIT 10s ago\nc-946\trun\n' >"$S/dispatch/agent-run.tsv"
touch -d '-10 minutes' "$S/dispatch/agent-run.tsv"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-002 ]] &&
  pass "control: a stale run report drops nothing: files as c-002" || fail "stale control (rc=$rc): $(cat "$T/calls.log.as")"
printf '# agent-run v1 1\nc-002\tstop\twd S2: HIT 10s ago\n' >"$S/dispatch/agent-run.tsv"
run AGENT_ID=c-123 BRIEF="$T/brief.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-002 ]] &&
  pass "nobody announced: the first seated (c-002), as before" || fail "fallback (rc=$rc): $(cat "$T/calls.log.as")"
rm -rf "$S/dispatch/agent-run.tsv" "$S/dispatch/lease" "$T/state/dev/desk/t1/box-a/spool/c-946"

# No seated desk of the lease: refused, nothing called.
run AGENT_ID=c-123 BRIEF="$T/brief.md" SPOOL_DESK_BOX=box-z DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'no seated desk of the lease' "$T/o" &&
  pass "no seated desk on this box: refused, no hub call" || fail "no desk (rc=$rc): $(cat "$T/o")"

# A bad id or op.
run AGENT_ID=nope DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "a bad AGENT_ID is refused" || fail "bad id (rc=$rc)"

# End: needs a reason; then status + comment + issue-end.
echo SPL-42 >"$S/c-123/lifetime/issue"
run AGENT_ID=c-123 LANE_ISSUE_OP=end DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] && grep -q 'LANE_ISSUE_REASON must say why' "$T/o" &&
  pass "end with no reason: refused, nothing called" || fail "end no reason (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_ISSUE_REASON=x DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "end as done with no LANE_LANDED_REPO is refused (landing moves it, not the lane)" || fail "end done (rc=$rc)"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" &&
  grep -qx 'comment|--ref|SPL-42|--body|Lane c-123 ended without landing (diss): superseded by c-130 (booked by desk c-002 for lane c-123: the hub books only an agent its box announces)|' "$T/calls.log" &&
  [[ "$(cut -f1,2 "$S/c-123/lifetime/issue-end")" == $'diss\tsuperseded by c-130' ]] &&
  pass "end: diss, the reason as a comment (naming the desk that booked it for the lane) and in lifetime/issue-end" || fail "end (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"

# SPL-8479: end and assign act on the lane's own key, never on LANE_ISSUE_KEY.
# c-116's dry run of an end with LANE_ISSUE_KEY=SPL-8245 named its own seed
# issue SPL-8228. Red control: drop the spl_lane_issue_foreign_key call.
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_KEY=SPL-8245 LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] &&
  grep -q "FATAL refused, nothing changed: LANE_ISSUE_OP=end acts on lane c-123's own issue (SPL-42), never on LANE_ISSUE_KEY=SPL-8245; to change SPL-8245 use: cd csi-spl-orc && ISSUE_REF=SPL-8245 ./run -a do_spl_issue_update" "$T/o" &&
  pass "SPL-8479: end with a foreign LANE_ISSUE_KEY: FATAL naming do_spl_issue_update, no hub call, no issue-end" ||
  fail "SPL-8479 foreign end (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_KEY=SPL-8245 LANE_ISSUE_REASON='superseded by c-130'
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'FATAL refused, nothing changed: LANE_ISSUE_OP=end' "$T/o" && ! grep -q 'would: ' "$T/o" &&
  pass "SPL-8479: ... a dry run is refused too, it plans no SPL-42 diss" || fail "SPL-8479 foreign dry (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_KEY=SPL-42 LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" && [[ "$(cut -f1 "$S/c-123/lifetime/issue-end")" == diss ]] &&
  pass "SPL-8479 control: LANE_ISSUE_KEY = the lane's own key: the end goes on as before" || fail "SPL-8479 own key (rc=$rc): $(cat "$T/o")"
printf 'SPL-42\tt1\tdev\tc-002\n' >"$S/c-123/lifetime/issue-assignee-pending"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign LANE_ISSUE_KEY=SPL-8245 DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && -s "$S/c-123/lifetime/issue-assignee-pending" ]] &&
  grep -q "FATAL refused, nothing changed: LANE_ISSUE_OP=assign acts on lane c-123's own issue (SPL-42), never on LANE_ISSUE_KEY=SPL-8245" "$T/o" &&
  pass "SPL-8479: assign with a foreign LANE_ISSUE_KEY: refused, the pending file kept, no hub call" || fail "SPL-8479 foreign assign (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-123 LANE_ISSUE_OP=assign LANE_ISSUE_KEY=SPL-42 DRY_RUN=0
[[ $rc -eq 0 && ! -e "$S/c-123/lifetime/issue-assignee-pending" ]] && grep -qx 'update|--ref|SPL-42|--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "SPL-8479 control: assign with the pending key: assigned as before" || fail "SPL-8479 own assign (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"

# SPL-2287: the end books the LANE as the actor where the hub can. The hub
# books the --as agent and takes only one the desk's box announces: a seat in
# the desk's spool. SPL-2236's diss was booked to c-002, not its lane c-311.
mkdir -p "$T/state/dev/desk/t1/box-a/spool/c-123"
printf '# agent-run v1 1\nc-002\trun\nc-123\trun\n' >"$S/dispatch/agent-run.tsv"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-123 ]] && grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" &&
  grep -qx 'comment|--ref|SPL-42|--body|Lane c-123 ended without landing (diss): superseded by c-130|' "$T/calls.log" &&
  pass "end: the desk seats and announces c-123: the status change and the comment act as c-123" ||
  fail "end as the lane (rc=$rc): as=$(sort -u "$T/calls.log.as" | tr '\n' ' ') / $(cat "$T/calls.log")"
printf '# agent-run v1 1\nc-002\trun\nc-123\tstop\twd S2: HIT 10s ago\n' >"$S/dispatch/agent-run.tsv"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.as")" == c-002 ]] && grep -q '^comment|.*(booked by desk c-002 for lane c-123: ' "$T/calls.log" &&
  pass "control: seated but not announced (run report stop): the desk c-002 acts, the comment names the lane" ||
  fail "end not announced (rc=$rc): as=$(sort -u "$T/calls.log.as" | tr '\n' ' ') / $(cat "$T/calls.log")"
rm -rf "$S/dispatch/agent-run.tsv" "$T/state/dev/desk/t1/box-a/spool/c-123"

# SPL-4320: a close (tmux-close-window.sh --retire) moved the lane's spool dir
# to .retired/<id>.<spawned-utc>; the end reads the key from the newest
# retired generation and writes issue-end there (c-168 on 2026-10-29: FATAL
# "carries no issue key"). <root>/<id> is never recreated; a live dir wins.
mkdir -p "$S/.retired/c-123.20261001T000000Z/lifetime" "$S/.retired/c-123.20261029T203700Z.2/lifetime"
echo SPL-9 >"$S/.retired/c-123.20261001T000000Z/lifetime/issue"
echo SPL-8 >"$S/.retired/c-123.20261029T203700Z.2/lifetime/issue"
mv "$S/c-123" "$S/.retired/c-123.20261029T203700Z.10"
RL="$S/.retired/c-123.20261029T203700Z.10/lifetime"
rm -f "$RL/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='closed before its exit-clean' DRY_RUN=0
[[ $rc -eq 0 && ! -e "$S/c-123" && "$(cut -f1,2 "$RL/issue-end" 2>/dev/null)" == $'diss\tclosed before its exit-clean' ]] &&
  grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" && ! grep -qE 'SPL-(8|9)\|' "$T/calls.log" &&
  pass "end after a retire: the newest .retired generation's key (SPL-42, not .2's SPL-8), issue-end there, <root>/c-123 not recreated" ||
  fail "end retired (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log") / $(ls -a "$S")"
mkdir -p "$S/c-123"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='closed before its exit-clean' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "FATAL c-123 carries no issue key ($S/c-123/lifetime/issue)" "$T/o" &&
  pass "control: a live <root>/c-123 wins over the retired generations (a reused id never ends an old issue)" ||
  fail "end live wins (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
rmdir "$S/c-123" && mv "$S/.retired/c-123.20261029T203700Z.10" "$S/c-123" && rm -rf "$S/.retired"

# SPL-3064: an end that closes its epic's last open issue. The hub's epic
# auto-close (SPL-1729) archives the issue in the status change's own
# transaction, and a comment after it answered not_found (prd t1 SPL-3056 and
# SPL-3055, 2026-10-23): no lifetime/issue-end, /exit-clean refused.
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='files-only task' ARCHIVE_ON_UPDATE=1 DRY_RUN=0
[[ $rc -eq 0 && "$(cut -f1,2 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == $'diss\tfiles-only task' ]] &&
  [[ "$(grep -E '^(comment|update)\|' "$T/calls.log" | cut -d'|' -f1 | paste -sd,)" == comment,update ]] &&
  pass "end that archives the issue (epic auto-close): the comment goes first, then the status, issue-end written" ||
  fail "end + archive (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# The same end is retried, or the status already landed: the issue reads
# back at the target (get answers archived rows), so the end is recorded.
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='files-only task' DRY_RUN=0 \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "diss", "archived": true}}}'
[[ $rc -eq 0 && -s "$S/c-123/lifetime/issue-end" ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" &&
  grep -q 'SPL-42 is already diss (archived): nothing to change' "$T/o" &&
  pass "end of an issue already diss + archived: one OK line, no hub write, issue-end written" ||
  fail "end idempotent (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# SPL-4955: the archived-seats run holds a lane's issue; a hold never reopens one
# whose work landed or was discarded, nor moves one out of review. RED CONTROL:
# without the guard the first three checks fail (comment + update onhold). The second proves a hold still writes.
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='discussion archived' DRY_RUN=0 \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "done", "archived": false}}}'
[[ $rc -eq 0 ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" && grep -q 'SPL-42 is already done: a hold changes nothing' "$T/o" &&
  pass "SPL-4955 a hold of an issue already done: no hub write" || fail "hold of done (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
for st in diss qas; do
  rm -f "$S/c-123/lifetime/issue-end"
  run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='discussion archived' DRY_RUN=0 \
    ISSUE_GET="{\"op\": \"get\", \"result\": {\"issue\": {\"key\": \"SPL-42\", \"status\": \"$st\", \"archived\": false}}}"
  [[ $rc -eq 0 ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" && grep -q "SPL-42 is already $st: a hold changes nothing" "$T/o" &&
    pass "SPL-4955 a hold of an issue already $st: no hub write" || fail "hold of $st (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
done
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='discussion archived' DRY_RUN=0 \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "wip", "archived": false}}}'
[[ $rc -eq 0 ]] && grep -qE '^update\|.*onhold' "$T/calls.log" &&
  pass "SPL-4955 CONTROL: a hold of a wip issue goes onhold" || fail "hold of wip (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# SPL-6895: LANE_ISSUE_STATUS=paused is onhold's alias: the hub gets onhold and
# lifetime/issue-end records onhold (the exit gate and the close read that word).
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=paused LANE_ISSUE_REASON='discussion paused' DRY_RUN=0 \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "wip", "archived": false}}}'
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|onhold|' "$T/calls.log" && [[ "$(cut -f1 "$S/c-123/lifetime/issue-end")" == onhold ]] &&
  pass "SPL-6895 an end with LANE_ISSUE_STATUS=paused goes onhold" || fail "end paused (rc=$rc): $(cat "$T/calls.log") / $(cat "$S/c-123/lifetime/issue-end" 2>&1) / $(cat "$T/o")"
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='files-only task' DRY_RUN=0 \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "wip"}}}'
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" && grep -q '^comment|' "$T/calls.log" &&
  pass "control: an issue at wip is still commented and moved to diss" || fail "end from wip (rc=$rc): $(cat "$T/calls.log")"
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='files-only task' \
  ISSUE_GET='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "diss"}}}'
[[ $rc -eq 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] && grep -q 'would: spool issue comment' "$T/o" &&
  pass "dry run end: plans comment + status, reads nothing, writes nothing" || fail "dry end (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# The run report says the lane runs, the hub has not announced it yet (c-174
# on 2026-10-23, first try): the desk books it once, the comment names the lane.
mkdir -p "$T/state/dev/desk/t1/box-a/spool/c-123"
printf '# agent-run v1 1\nc-002\trun\nc-123\trun\n' >"$S/dispatch/agent-run.tsv"
rm -f "$S/c-123/lifetime/issue-end"
run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded by c-130' NOT_ANNOUNCED=c-123 DRY_RUN=0
[[ $rc -eq 0 && -s "$S/c-123/lifetime/issue-end" && "$(paste -sd, "$T/calls.log.as")" == c-123,c-002,c-002 ]] &&
  grep -qx 'comment|--ref|SPL-42|--body|Lane c-123 ended without landing (diss): superseded by c-130 (booked by desk c-002 for lane c-123: the hub books only an agent its box announces)|' "$T/calls.log" &&
  grep -qx 'update|--ref|SPL-42|--status|diss|' "$T/calls.log" && grep -q 'does not announce c-123 yet' "$T/o" &&
  pass "lane refused from_not_announced: retried once as the desk c-002, the comment names the lane, issue-end written" ||
  fail "not announced fallback (rc=$rc): as=$(paste -sd, "$T/calls.log.as") / $(cat "$T/calls.log") / $(cat "$T/o")"
rm -rf "$S/dispatch/agent-run.tsv" "$T/state/dev/desk/t1/box-a/spool/c-123"

# End done (SPL-2229): the work landed in ANOTHER repo. The repo comes from the
# cnf by name (a src_dir basename), its clone is fetched, the sha must be on
# origin/<trunk>; anything else is refused with nothing called or written.
# Fixture: origin.git <- clone "dvn-web" (the cnf's), and a second clone that
# pushes the commits the first has not fetched yet.
lg() { git -C "$1" -c user.name='FirstName LastName' -c user.email=dev@example.com "${@:2}"; }
git init -q --bare "$T/lr/origin.git"
git init -q -b master "$T/lr/push" && lg "$T/lr/push" commit -q --allow-empty -m init &&
  lg "$T/lr/push" remote add origin "$T/lr/origin.git" && lg "$T/lr/push" push -q origin master 2>/dev/null
git clone -q "$T/lr/origin.git" "$T/lr/dvn-web" 2>/dev/null
lg "$T/lr/push" checkout -q -b wip && lg "$T/lr/push" commit -q --allow-empty -m wip-only && lg "$T/lr/push" push -q origin wip 2>/dev/null
WIP="$(lg "$T/lr/push" rev-parse HEAD)"
lg "$T/lr/push" checkout -q master && lg "$T/lr/push" commit -q --allow-empty -m landed && lg "$T/lr/push" push -q origin master 2>/dev/null
LANDED="$(lg "$T/lr/push" rev-parse HEAD)"
printf 'env:\n  steps:\n    021-firebase-hosted-sites:\n      sites:\n        ws-hidden-12: {src_dir: %s}\n' "$T/lr/dvn-web" >"$T/lr/cnf.yaml"
done_run() { rm -f "$S/c-123/lifetime/issue-end"; run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_CNF="$T/lr/cnf.yaml" SPOOL_BOX_USER= "$@"; }
refused() {  # LABEL WANT: refused, no hub call, no issue-end, the line says WANT
  [[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] && grep -q -- "$2" "$T/o" &&
    pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
}
# An unfetched clone: the sha is on its origin only. Fetched, then done.
! lg "$T/lr/dvn-web" cat-file -e "$LANDED^{commit}" 2>/dev/null && pass "control: the clone has not fetched the landed sha yet" || fail "control: clone already has $LANDED"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="${LANDED:0:7}" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  grep -q "^comment|--ref|SPL-42|--body|Lane c-123 landed in dvn-web ${LANDED:0:12} on origin/master (another repo, no csi-spl commit). Landed, not live.* (booked by desk c-002 for lane c-123: " "$T/calls.log" &&
  [[ "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end")" == "done"$'\t'"dvn-web"$'\t'"$LANDED" ]] &&
  pass "done: an unfetched clone is fetched, the sha is on origin/master: done, a comment, issue-end with repo + full sha" ||
  fail "done (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
cp "$S/c-123/lifetime/issue-end" "$T/lr/issue-end" 2>/dev/null
# SPL-4320: the landed form after a retire reads the key and writes issue-end
# in the newest .retired generation, never <root>/c-123.
mkdir -p "$S/.retired" && mv "$S/c-123" "$S/.retired/c-123.20261029T203700Z"
RL="$S/.retired/c-123.20261029T203700Z/lifetime"; rm -f "$RL/issue-end"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$S/c-123" && "$(cut -f1,4,5 "$RL/issue-end" 2>/dev/null)" == "done"$'\t'"dvn-web"$'\t'"$LANDED" ]] &&
  grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  pass "done after a retire: the .retired generation's key (SPL-42), issue-end there, <root>/c-123 not recreated" ||
  fail "done retired (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log") / $(ls -a "$S")"
mv "$S/.retired/c-123.20261029T203700Z" "$S/c-123" && rm -rf "$S/.retired"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED" DRY_RUN=0 ARCHIVE_ON_UPDATE=1
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"dvn-web"$'\t'"$LANDED" ]] &&
  [[ "$(grep -E '^(comment|update)\|' "$T/calls.log" | cut -d'|' -f1 | paste -sd,)" == comment,update ]] &&
  pass "done that archives the issue (epic auto-close, SPL-3064): comment first, then done, issue-end written" || fail "done + archive (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED" DRY_RUN=0 ISSUE_GET='{"result": {"issue": {"status": "done", "archived": true}}}'
[[ $rc -eq 0 && -s "$S/c-123/lifetime/issue-end" ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" && grep -q 'SPL-42 is already done (archived)' "$T/o" &&
  pass "done of an issue already done: no hub write, issue-end written" || fail "done idempotent (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$WIP" DRY_RUN=0
refused "done: a sha only on a wip branch (fetched as origin/wip) is refused" "is not on origin/master (a branch only?)"
done_run LANE_LANDED_REPO=other-web LANE_LANDED_SHA="$LANDED" DRY_RUN=0
refused "done: a repo name the cnf does not know is refused, naming the known ones" "'other-web' is no repo the cnf knows (src_dir names: dvn-web)"
for bad in "$T/lr/dvn-web" ../dvn-web https://github.com/example/dvn-web.git git@example.com:x/dvn-web.git ""; do
  done_run LANE_LANDED_REPO="$bad" LANE_LANDED_SHA="$LANDED" DRY_RUN=0
  refused "done: a path or URL as the repo is refused: '$bad'" "must be a repo NAME the cnf knows, not a path or URL"
done
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA='HEAD' DRY_RUN=0
refused "done: a ref that is not a sha is refused" "LANE_LANDED_SHA must be a commit sha"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA=0123456789abcdef DRY_RUN=0
refused "done: a sha no repo has is refused" "is no commit of dvn-web, even after a fetch"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF= DRY_RUN=0
refused "done: a sandbox with no LANE_LANDED_CNF reads no cnf (never the live clones)" "'dvn-web' is no repo the cnf knows (src_dir names: none)"
SNIPPET=". \"\$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh\"; li_end_record SPL-42 '$T/lr/issue-end' c-123" in_orc >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qx "issue gate: SPL-42 landed in another repo: dvn-web ${LANDED:0:12} (checked on its origin trunk)" "$T/o" &&
  pass "done: li_gate's record check passes that issue-end, naming repo + short sha" || fail "li_end_record (rc=$rc): $(cat "$T/o")"
rm -f "$S/c-123/lifetime/issue-end"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED"
[[ $rc -eq 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] && grep -q "OK DRY_RUN SPL-42 -> done (landed in dvn-web" "$T/o" &&
  pass "done, dry run: checked, no hub call, nothing written" || fail "done dry (rc=$rc): $(cat "$T/o")"

# SPL-2420: a customer repo of env.box.landed_repos (name, src_dir, trunk,
# box), its clone on one box only. The entry's name counts, not the basename.
printf 'env:\n  box:\n    landed_repos:\n      - {name: cust-rel, src_dir: %s, trunk: master}\n      - {name: far-rel, src_dir: %s, trunk: master, box: box-b}\n      - {name: lost-rel, src_dir: %s}\n' \
  "$T/lr/dvn-web" "$T/lr/not-here" "$T/lr/not-here" >"$T/lr/cust.yaml"
done_run LANE_LANDED_REPO=cust-rel LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/cust.yaml" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  [[ "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end")" == "done"$'\t'"cust-rel"$'\t'"$LANDED" ]] &&
  pass "landed_repos: a cnf customer repo by its name, sha on its trunk: done, issue-end names it" ||
  fail "landed_repos done (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
done_run LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/cust.yaml" DRY_RUN=0
refused "landed_repos: RED CONTROL an unknown name (the basename, not the entry's name) is refused" "'dvn-web' is no repo the cnf knows (src_dir names: cust-rel far-rel lost-rel)"
done_run LANE_LANDED_REPO=cust-rel LANE_LANDED_SHA="$WIP" LANE_LANDED_CNF="$T/lr/cust.yaml" DRY_RUN=0
refused "landed_repos: a sha off the cnf trunk is refused" "is not on origin/master (a branch only?)"
done_run LANE_LANDED_REPO=far-rel LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_BOX_TAG=box-a DRY_RUN=0
refused "landed_repos: a clone on another box is refused in one line naming both boxes" "is not a git repo on this box (box-a); its clone is on box box-b: run it there"
done_run LANE_LANDED_REPO=lost-rel LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_BOX_TAG=box-a DRY_RUN=0
refused "landed_repos: no clone and no cnf box: refused, saying the cnf names no box" "on this box (box-a); the cnf names no box for it"
printf 'env:\n  box:\n    landed_repos:\n      - {name: cust-rel, src_dir: %s, trunk: main}\n' "$T/lr/dvn-web" >"$T/lr/main.yaml"
done_run LANE_LANDED_REPO=cust-rel LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/main.yaml" DRY_RUN=0
refused "landed_repos: a cnf trunk the clone lacks is refused (never another branch)" "cust-rel has no origin/main"
# SPL-3760: the repo's own all.env.yaml knows the Csitea repos lanes land in
# (doc-hub, csi-web), each with an absolute clone, a trunk and no box field.
SNIPPET='spl_landed_repo_rows' in_orc SPOOL_TEST=1 LANE_LANDED_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" >"$T/o" 2>&1
for r in doc-hub csi-web; do
  awk -F'\t' -v r="$r" '$1 == r && $2 ~ /^\// && $3 != "-" && $4 == "-" { ok = 1 } END { exit !ok }' "$T/o" &&
    pass "landed_repos: the repo cnf knows $r (clone, trunk, no box)" || fail "landed_repos: cnf has no $r row: $(cat "$T/o")"
done

# SPL-4471: a GitHub-only row (`github: <owner>/<repo>`, no src_dir) for a repo
# whose clone takes no git command (a live service runs from it). The sha is
# read on GitHub (stubbed), from any box; no clone is resolved or touched. A
# repo whose name stays out of the tree is a row of the box-side file.
# gh_landed_stub: a GitHub stub on PATH for a GitHub-only landed_repos row
# (SPL-4471): repo $GH_REPO, trunk master, $GH_ON on it, $GH_OFF on a branch
# only, compare "identical" for $GH_SAME and "ahead" for $GH_AHEAD, the
# commit $GH_ODD answered with $GH_ON's full sha, anything else a 404; each
# call logged to $GH_LOG.
gh_landed_stub() {
  mkdir -p "$T/stub"
  cat >"$T/stub/gh" <<'GHSTUB'
#!/bin/bash
echo "gh $*" >>"$GH_LOG"
r="repos/$GH_REPO"
[[ "$1" == api ]] || exit 1
case "$2" in
  "$r" | "$r/branches/master") echo master ;;
  "$r/commits/$GH_ODD") echo "$GH_ON" ;;
  "$r/commits/"*) for f in $GH_ON $GH_OFF $GH_SAME $GH_AHEAD; do [[ "$f" == "${2##*/}"* ]] && { echo "$f"; exit 0; }; done; echo 'HTTP 404' >&2; exit 1 ;;
  "$r/compare/master...$GH_SAME") echo identical ;;
  "$r/compare/master...$GH_AHEAD") echo ahead ;;
  "$r/compare/work/02...$GH_OFF") echo behind ;;
  "$r/compare/master..."*) [[ " $GH_ON " == *" ${2##*...} "* ]] && echo behind || echo diverged ;;
  *) echo 'HTTP 404' >&2; exit 1 ;;
esac
GHSTUB
  chmod +x "$T/stub/gh"
}
GH_ON=1a2b3c4d1a2b3c4d1a2b3c4d1a2b3c4d1a2b3c4d
GH_OFF=9f8e7d6c9f8e7d6c9f8e7d6c9f8e7d6c9f8e7d6c
GH_SAME=5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e
GH_AHEAD=a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4
GH_ODD=0dd0dd0dd0dd0dd0dd0dd0dd0dd0dd0dd0dd0dd0
GH=(GH_LOG="$T/gh.log" GH_REPO=example-org/far-hub GH_ON="$GH_ON" GH_OFF="$GH_OFF" GH_SAME="$GH_SAME" GH_AHEAD="$GH_AHEAD" GH_ODD="$GH_ODD" SPOOL_BOX_TAG=box-z)
gh_landed_stub
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-hub, github: example-org/far-hub, trunk: master}\n      - {name: bad-rel, github: "https://example.com/x/y"}\n' >"$T/lr/gh.yaml"
: >"$T/gh.log"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="${GH_ON:0:7}" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  [[ "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end")" == "done"$'\t'"far-hub"$'\t'"$GH_ON" ]] &&
  grep -qx "gh api repos/example-org/far-hub/compare/master...$GH_ON --jq .status" "$T/gh.log" &&
  pass "landed_repos github row: a sha on its GitHub trunk is done on any box (box-z), issue-end names it" ||
  fail "github row done (rc=$rc): $(cat "$T/o") / $(cat "$T/gh.log")"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_OFF" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: RED CONTROL a sha on a GitHub branch only (compare diverged) is refused" "far-hub ${GH_OFF:0:12} is not on origin/master (a branch only?)"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA=0123456789abcdef LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: a sha GitHub does not have is refused" "is no commit of far-hub on GitHub (example-org/far-hub)"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_ODD" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: RED CONTROL GitHub answering another commit's sha (on the trunk) is refused" "is no commit of far-hub on GitHub (example-org/far-hub)"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_SAME" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"far-hub"$'\t'"$GH_SAME" ]] &&
  pass "landed_repos github row: compare 'identical' (the trunk tip) is done" || fail "github row identical (rc=$rc): $(cat "$T/o")"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_AHEAD" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: RED CONTROL compare 'ahead' (a commit past the trunk) is refused" "far-hub ${GH_AHEAD:0:12} is not on origin/master (a branch only?)"
done_run LANE_LANDED_REPO=bad-rel LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/gh.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: a github value that is not <owner>/<repo> makes no row" "'bad-rel' is no repo the cnf knows (src_dir names: far-hub)"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/cust.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos github row: RED CONTROL a cnf with no far-hub row refuses far-hub" "'far-hub' is no repo the cnf knows (src_dir names: cust-rel far-rel lost-rel)"
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-hub, github: example-org/far-hub, trunk: master}\n' >"$T/lr/box-landed.yaml"
chmod 644 "$T/lr/box-landed.yaml"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-landed.yaml" "${GH[@]}" DRY_RUN=0
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"far-hub"$'\t'"$GH_ON" ]] &&
  pass "landed_repos: the box-side SPOOL_LANDED_REPOS_FILE adds a GitHub-only row to the cnf's: done" ||
  fail "landed_repos: box-side file row refused (rc=$rc): $(cat "$T/o")"
[[ "$(cut -f2 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "landed in a workspace repo ${GH_ON:0:12} on origin/master" ]] && ! grep -q far-hub "$T/o" "$T/calls.log" &&
  pass "landed_repos: a box-side row is 'a workspace repo' in the reason, the issue text and the log" || fail "box row named (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA=0123456789abcdef LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-landed.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos: a box-side row's unknown sha is refused" "is no commit of a workspace repo on GitHub"
! grep -qE 'far-hub' "$T/o" && pass "landed_repos: ... and the refusal names neither its name nor its owner/repo" || fail "box row in refusal: $(cat "$T/o")"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_OFF" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-landed.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos: RED CONTROL a box-side row's sha off the trunk is refused, unnamed" "a workspace repo ${GH_OFF:0:12} is not on origin/master"
! grep -q far-hub "$T/o" && pass "landed_repos: ... that refusal does not name it either" || fail "box row in off-trunk refusal: $(cat "$T/o")"
done_run LANE_LANDED_REPO=typo-hub LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-landed.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos: an unknown name's refusal counts the box-side row" "(src_dir names: cust-rel far-rel lost-rel and 1 workspace repo(s))"
! grep -q far-hub "$T/o" && pass "landed_repos: ... without naming it" || fail "box row in unknown-name refusal: $(cat "$T/o")"
sed 's/trunk: master/&, branches: [work\/02]/' "$T/lr/box-landed.yaml" >"$T/lr/box-gh-branch.yaml" && chmod 644 "$T/lr/box-gh-branch.yaml"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_OFF" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-gh-branch.yaml" "${GH[@]}" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -q "landed in a workspace repo ${GH_OFF:0:12} on origin/work/02" "$T/o" && ! grep -q far-hub "$T/o" "$T/calls.log" &&
  pass "branches: a GitHub-only row's branch counts too (SPL-10300)" || fail "gh branch (rc=$rc): $(cat "$T/o")"
chmod 664 "$T/lr/box-landed.yaml"
done_run LANE_LANDED_REPO=far-hub LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$T/lr/box-landed.yaml" "${GH[@]}" DRY_RUN=0
refused "landed_repos: RED CONTROL a group-writable box-side file adds no row" "'far-hub' is no repo the cnf knows (src_dir names: cust-rel far-rel lost-rel)"
grep -q "is group/other-writable (mode 664): ignored" "$T/o" && pass "landed_repos: ... one WARN names the mode" || fail "box file mode WARN: $(cat "$T/o")"
chmod 644 "$T/lr/box-landed.yaml"
# A box-side row never takes a name an earlier row has: the fork it names is
# what GitHub answers (GH_REPO), so the shadow alone would make it done.
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-hub, github: example-org/fork-hub, trunk: master}\n      - {name: cust-rel, github: example-org/fork-hub, trunk: master}\n' >"$T/lr/box-shadow.yaml"
chmod 644 "$T/lr/box-shadow.yaml"
for r in far-hub:gh.yaml cust-rel:cust.yaml; do
  done_run LANE_LANDED_REPO="${r%%:*}" LANE_LANDED_SHA="$GH_ON" LANE_LANDED_CNF="$T/lr/${r#*:}" SPOOL_LANDED_REPOS_FILE="$T/lr/box-shadow.yaml" "${GH[@]}" GH_REPO=example-org/fork-hub DRY_RUN=0
  refused "landed_repos: RED CONTROL a box-side row naming the cnf's ${r%%:*} at a fork is dropped, not done" "takes a name an earlier row has: dropped"
done
rm -f "$T/stub/gh"

# SPL-3794: a workspace's own repo is a landed repo through the workspace box
# map (workspace-repo.inc.sh, box-side, never in git): name = repo, clone,
# trunk ("-" = found on the clone), box = desk_box. A sandbox reads only
# SPOOL_WORKSPACE_REPOS_MAP. No refusal names a map row's repo or clone.
git clone -q "$T/lr/origin.git" "$T/lr/wsa" 2>/dev/null; git clone -q "$T/lr/origin.git" "$T/lr/wsb" 2>/dev/null
WM="$T/lr/ws-map.tsv"
{ printf '# tenant\tenv\trepo\tclone\ttrunk\tlive_url\tdesk_agent\tdesk_box\n'
  printf 'ws-a\tprd\tsite-alpha\t%s\tmaster\thttps://alpha.example.com\tc-901\tbox-a\n' "$T/lr/wsa"
  printf 'ws-b\tdev\tsite-beta\t%s\t-\thttps://beta.example.com\tc-902\tbox-a\n' "$T/lr/wsb"
  printf 'ws-c\tnope\tsite-gamma\t%s\tmaster\thttps://gamma.example.com\tc-903\tbox-a\n' "$T/lr/wsb"
  printf 'ws-d\tprd\tsite-delta\t%s\tmaster\thttps://delta.example.com\tc-904\tbox-b\n' "$T/lr/ws-gone"
} >"$WM"
no_map_leak() {  # LABEL: the output names no map repo and no map clone
  ! grep -qE "site-(alpha|beta|gamma|delta)|$T/lr/ws(a|b|-gone)" "$T/o" && pass "$1" || fail "$1: $(cat "$T/o")"
}
ws_run() { done_run LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_WORKSPACE_REPOS_MAP="$WM" SPOOL_BOX_TAG=box-a DRY_RUN=0 "$@"; }
ws_run LANE_LANDED_REPO=site-alpha LANE_LANDED_SHA="$LANDED"
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"site-alpha"$'\t'"$LANDED" ]] &&
  grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  pass "box map: a workspace repo with a trunk, sha on it: done, issue-end names it" || fail "box map trunk (rc=$rc): $(cat "$T/o")"
[[ "$(grep -c 'WARN the workspace box map .* has a malformed row: skipped' "$T/o")" -ge 1 ]] && ! grep -q 'FATAL' "$T/o" && ! grep -q site-gamma "$T/o" &&
  pass "box map: a malformed row is skipped with a WARN naming no repo, never a FATAL" || fail "box map malformed: $(cat "$T/o")"
ws_run LANE_LANDED_REPO=site-beta LANE_LANDED_SHA="$LANDED"
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"site-beta"$'\t'"$LANDED" ]] &&
  grep -q 'OK SPL-42 -> done: landed in site-beta .* on origin/master' "$T/o" &&
  pass "box map: trunk '-' is found on the clone (origin/master): done" || fail "box map trunk - (rc=$rc): $(cat "$T/o")"
cp "$WM" "$S/workspace-repos.tsv"
done_run LANE_LANDED_REPO=site-alpha LANE_LANDED_SHA="$LANDED" LANE_LANDED_CNF="$T/lr/cust.yaml" DRY_RUN=0
refused "box map: RED CONTROL no SPOOL_WORKSPACE_REPOS_MAP in a sandbox: public rows only, the spool root's map unread" \
  "'site-alpha' is no repo the cnf knows (src_dir names: cust-rel far-rel lost-rel): refused"
rm -f "$S/workspace-repos.tsv"
ws_run LANE_LANDED_REPO=other-web LANE_LANDED_SHA="$LANDED"
refused "box map: an unknown name is refused, the list names public rows and counts the map's" \
  "'other-web' is no repo the cnf knows (src_dir names: cust-rel far-rel lost-rel and 3 workspace repo(s)): refused"
no_map_leak "box map: ... and names no map repo or clone"
ws_run LANE_LANDED_REPO=site-delta LANE_LANDED_SHA="$LANDED"
refused "box map: a map clone not on this box is refused, naming the boxes only" \
  "the workspace box map's clone of that repo is not a git repo on this box (box-a); its desk is on box box-b: run it there"
grep -qE "$T/lr/ws-gone" "$T/o" && fail "box map: the missing clone's path is printed: $(cat "$T/o")" || pass "box map: ... its clone path is not printed"
ws_run LANE_LANDED_REPO=site-alpha LANE_LANDED_SHA="$WIP"
refused "box map: a sha off the map trunk is refused" "a workspace repo ${WIP:0:12} is not on origin/master (a branch only?)"
grep -qE "$T/lr/wsa" "$T/o" && fail "box map: the clone path is printed: $(cat "$T/o")" || pass "box map: ... naming no clone path"
SNIPPET='spl_landed_repo_rows' in_orc SPOOL_TEST=1 LANE_LANDED_CNF= SPOOL_WORKSPACE_REPOS_MAP="$T/lr/no-such-map.tsv" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -s "$T/o" ]] && pass "box map: a map path with no file: no rows, no error" || fail "box map absent (rc=$rc): $(cat "$T/o")"
SNIPPET='spl_landed_repo_rows' in_orc SPOOL_TEST=1 LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_WORKSPACE_REPOS_MAP="$WM" >"$T/o" 2>/dev/null
[[ "$(awk -F'\t' '$5 == "map" { print $1 "|" $3 "|" $4 }' "$T/o" | paste -sd,)" == "site-alpha|master|box-a,site-beta|-|box-a,site-delta|master|box-b" &&
   "$(awk -F'\t' '$5 == "cnf"' "$T/o" | wc -l)" == 3 ]] &&
  pass "box map: rows name = repo, trunk ('-' kept), box = desk_box; the cnf's rows unchanged" || fail "box map rows: $(cat "$T/o")"

# SPL-10300: work that landed on a customer's long-lived work branch. The
# repo's OWN row (box-side file or cnf) names the branches that count beside
# the trunk; a lane never does. A box-side row may be a clone (src_dir).
lg "$T/lr/push" push -q origin wip:work/02 wip:gone/01 2>/dev/null
lg "$T/lr/push" checkout -q -b other master && lg "$T/lr/push" commit -q --allow-empty -m other && lg "$T/lr/push" push -q origin other 2>/dev/null
OTHER="$(lg "$T/lr/push" rev-parse HEAD)"
lg "$T/lr/wsa" fetch -q origin; lg "$T/lr/push" push -q origin :gone/01 2>/dev/null
BF="$T/lr/box-branch.yaml"
box_rows() { printf 'env:\n  box:\n    landed_repos:\n' >"$BF"; printf '      - {%s}\n' "$@" >>"$BF"; chmod 644 "$BF"; }
br_run() { done_run LANE_LANDED_REPO=site-hidden LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$BF" DRY_RUN=0 "$@"; }
R="name: site-hidden, src_dir: $T/lr/wsa, trunk: master"
box_rows "$R, branches: [none/99, work/02]"
br_run LANE_LANDED_SHA="$WIP"
[[ $rc -eq 0 && "$(cut -f1,2,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"landed in a workspace repo ${WIP:0:12} on origin/work/02"$'\t'"$WIP" ]] &&
  grep -q "^comment|.*landed in a workspace repo ${WIP:0:12} on origin/work/02 " "$T/calls.log" && grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  ! grep -qE "site-hidden|$T/lr/wsa" "$T/o" "$T/calls.log" &&
  pass "branches: a sha on the row's 2nd branch (a slash in its name): done, the comment names the branch, never the repo" || fail "branches done (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
br_run LANE_LANDED_SHA="$OTHER"
refused "branches: a sha on a branch the row does not name is refused" "a workspace repo ${OTHER:0:12} is not on origin/master (a branch only?), nor on its row's origin/none/99, nor on its row's origin/work/02: not landed"
br_run LANE_LANDED_SHA="$LANDED"
[[ $rc -eq 0 ]] && grep -q "OK SPL-42 -> done: landed in a workspace repo ${LANDED:0:12} on origin/master" "$T/o" && pass "branches: a sha on the trunk still reads the trunk" || fail "branches trunk (rc=$rc): $(cat "$T/o")"
lg "$T/lr/push" push -q origin "$LANDED:refs/heads/work/02" -f 2>/dev/null; br_run LANE_LANDED_SHA="$LANDED"
[[ $rc -eq 0 ]] && grep -q 'on origin/master$' "$T/o" && pass "branches: a sha on the trunk and on the branch reads the trunk" || fail "branches both (rc=$rc): $(cat "$T/o")"
box_rows "$R, branches: [gone/01]"; br_run LANE_LANDED_SHA="$WIP"
lg "$T/lr/wsa" rev-parse -q --verify refs/remotes/origin/gone/01 >/dev/null && refused "branches: a branch gone on origin does not count, though the clone still has its old ref" "gone on origin?"
box_rows "$R"; br_run LANE_LANDED_SHA="$WIP" LANE_LANDED_BRANCH=wip
refused "branches: RED CONTROL the same sha with no branch in the row is refused" "is not on origin/master (a branch only?): not landed"
box_rows "$R, branches: 'wip'"; br_run LANE_LANDED_SHA="$WIP"
[[ $rc -eq 0 ]] && pass "branches: one name with no list is read too" || fail "branches scalar (rc=$rc): $(cat "$T/o")"
chmod 664 "$BF"; br_run LANE_LANDED_SHA="$WIP"
refused "branches: a group-writable box-side file adds no row and no branch" "'site-hidden' is no repo the cnf knows"
box_rows "name: site-hidden, src_dir: $T/lr/ws-gone, trunk: master, box: box-b"; br_run LANE_LANDED_SHA="$WIP" SPOOL_BOX_TAG=box-a
refused "branches: a box-side clone not on this box is refused, naming the boxes" "is not a git repo on this box (box-a); its clone is on box box-b: run it there"
! grep -qE "site-hidden|ws-gone" "$T/o" && pass "branches: ... and names neither the repo nor its path" || fail "box clone named: $(cat "$T/o")"
box_rows "$R, branches: [wip]"
SNIPPET='spl_landed_repo_rows' in_orc SPOOL_TEST=1 SPOOL_ROOT="$S" LANE_LANDED_CNF="$T/lr/cust.yaml" SPOOL_LANDED_REPOS_FILE="$BF" >"$T/o" 2>&1
[[ "$(awk -F'\t' '{ print NF }' "$T/o" | sort -u)" == 5 ]] && grep -qx "site-hidden"$'\t'"$T/lr/wsa"$'\t'"master"$'\t'"-"$'\t'"box" "$T/o" &&
  pass "branches: the other readers still get 5 columns" || fail "rows columns: $(cat "$T/o")"

# Kind: answer in the brief: the filed issue is labelled answer (the label made first).
printf '# Brief: evaluate the runner\n\nKind: answer\n%s\n' "$ES" >"$T/answer.md"
run AGENT_ID=c-124 BRIEF="$T/answer.md" DRY_RUN=0
grep -q '^label|--name|answer|' "$T/calls.log" && grep -q '^create|--title|evaluate the runner|.*|--status|wip|--labels|answer|--epic|SPL-1|--assignee|c-124@box-a|' "$T/calls.log" &&
  pass "Kind: answer: the label exists, the issue carries it" || fail "answer label (rc=$rc): $(cat "$T/calls.log")"
run AGENT_ID=c-125 BRIEF="$T/brief.md" DRY_RUN=0
! grep -q -- '--labels' "$T/calls.log" && pass "control: no Kind: answer, no label" || fail "label control: $(cat "$T/calls.log")"

# SPL-4725: the brief's Class: bug / refactor / alert labels the issue (the
# label made first), so the hub's prio default (hub/issue_prio_default.go)
# gives it 2 / 2 / 1 when no linked discussion has a prio set. ci and feature
# add no label. Red control: drop bug from spl_lane_issue_class's list.
for cls in bug Refactor alert; do
  lc="$(printf '%s' "$cls" | tr '[:upper:]' '[:lower:]')"
  printf '# Brief: fix the runner\n\nClass: %s\n%s\n' "$cls" "$ES" >"$T/class.md"
  run AGENT_ID=c-126 BRIEF="$T/class.md" DRY_RUN=0
  grep -q "^label|--name|$lc|" "$T/calls.log" && grep -q "^create|--title|fix the runner|.*|--status|wip|--labels|$lc|--epic|SPL-1|" "$T/calls.log" &&
    pass "Class: $cls: the label $lc exists, the issue carries it" || fail "class $cls (rc=$rc): $(cat "$T/calls.log")"
done
# Text after the class word (174 of 749 briefs on a box, R7 W1) still labels.
for line in 'Class: bug. Kind: fix' 'Class: refactor (owner bands)' 'Class: alert  '; do
  lc="$(printf '%s' "$line" | sed -E 's/^Class: ([a-z]+).*/\1/')"
  printf '# Brief: fix the runner\n\n%s\n%s\n' "$line" "$ES" >"$T/class.md"
  run AGENT_ID=c-126 BRIEF="$T/class.md" DRY_RUN=0
  grep -q "^create|--title|fix the runner|.*|--labels|$lc|--epic|SPL-1|" "$T/calls.log" &&
    pass "'$line': the issue carries $lc" || fail "trailing text '$line' (rc=$rc): $(cat "$T/calls.log")"
done
printf '# Brief: fix the runner\n\nClass: bugfix\n%s\n' "$ES" >"$T/class.md"
run AGENT_ID=c-127 BRIEF="$T/class.md" DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q -- '--labels' "$T/calls.log" && pass "control: Class: bugfix is not bug, no label" || fail "bugfix control (rc=$rc): $(cat "$T/calls.log")"
for cls in feature ci; do
  printf '# Brief: fix the runner\n\nClass: %s\n%s\n' "$cls" "$ES" >"$T/class.md"
  run AGENT_ID=c-127 BRIEF="$T/class.md" DRY_RUN=0
  [[ $rc -eq 0 ]] && ! grep -q -- '--labels' "$T/calls.log" && pass "control: Class: $cls adds no label" || fail "class $cls control (rc=$rc): $(cat "$T/calls.log")"
done
printf '# Brief: evaluate the bug\n\nKind: answer\nClass: bug\n%s\n' "$ES" >"$T/class.md"
run AGENT_ID=c-128 BRIEF="$T/class.md" DRY_RUN=0
grep -q '^create|--title|evaluate the bug|.*|--labels|answer,bug|' "$T/calls.log" &&
  pass "Kind: answer + Class: bug: both labels, one --labels" || fail "answer + class (rc=$rc): $(cat "$T/calls.log")"

# SPL-8203 (spec 135 section 12): a filed issue carries the required `Context
# / Why` (the hub will refuse one without it, step 2), as a flag since SPL-9355:
# a `Name: value` line below is the flag as the stub writes it.
# RED with spl_lane_issue_attrs removed from the place and discussion ops.
run AGENT_ID=c-123 BRIEF="$T/brief.md" DESC_COPY="$T/dc.md" LANE_ISSUE_POST=0 DRY_RUN=0
grep -qx 'Context / Why: make the widget blue (one lane). The why: the brief of lane c-123 and discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476.' "$T/dc.md.create" &&
  pass "attrs: no line in the brief: Context / Why is derived from its heading and topic" || fail "attrs derived: $(cat "$T/dc.md.create")"
{ sed -n 1,2p "$T/brief.md"; printf -- '- **Context / Why:** the widget is unreadable in the dark theme\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-why.md"
run AGENT_ID=c-123 BRIEF="$T/b-why.md" DESC_COPY="$T/dw.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^Context / Why:' "$T/dw.md.create")" == 1 ]] && grep -qx 'Context / Why: the widget is unreadable in the dark theme' "$T/dw.md.create" &&
  pass "attrs: the brief's own Context / Why line (list marker, bold) wins, written once" || fail "attrs brief (rc=$rc): $(cat "$T/dw.md.create")"
run AGENT_ID=c-123 BRIEF="$T/b-why.md" DESC_COPY="$T/dw2.md" LANE_ISSUE_POST=0 LANE_ISSUE_CONTEXT=$'the env\nwins' DRY_RUN=0
grep -qx 'Context / Why: the env wins' "$T/dw2.md.create" &&
  pass "attrs: LANE_ISSUE_CONTEXT beats the brief, on one line" || fail "attrs env: $(cat "$T/dw2.md.create")"
# SPL-8204: the `Scope & Non-Goals:` line, right after Context / Why: derived
# from the brief (a bug: where its reproduction is), the brief's own line, or
# LANE_ISSUE_SCOPE. RED with its spl_lane_issue_attr call removed.
grep -qx 'Scope & Non-Goals: in scope: what the brief of lane c-123 names, its files not to touch excluded; out of scope: anything else, filed as its own issue.' "$T/dc.md.create" &&
  [[ "$(grep -A1 '^Context / Why:' "$T/dc.md.create" | sed -n 2p)" == 'Scope & Non-Goals: '* ]] &&
  pass "attrs: no line in the brief: Scope & Non-Goals is derived, after Context / Why (SPL-8204)" || fail "scope derived: $(cat "$T/dc.md.create")"
{ sed -n 1,2p "$T/brief.md"; printf 'Class: bug
'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-bug.md"
run AGENT_ID=c-123 BRIEF="$T/b-bug.md" DESC_COPY="$T/db.md" LANE_ISSUE_POST=0 DRY_RUN=0
grep -qx 'Scope & Non-Goals: a bug: its reproduction and expected vs actual result are in the brief of lane c-123; in scope: that fix only.' "$T/db.md.create" &&
  pass "attrs: a Class: bug brief: Scope & Non-Goals points at its reproduction and expected vs actual (SPL-8204)" || fail "scope bug: $(cat "$T/db.md.create")"
{ sed -n 1,2p "$T/brief.md"; printf -- '- **Scope & Non-Goals:** the widget only, not the theme\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-scope.md"
run AGENT_ID=c-123 BRIEF="$T/b-scope.md" DESC_COPY="$T/ds.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^Scope & Non-Goals:' "$T/ds.md.create")" == 1 ]] && grep -qx 'Scope & Non-Goals: the widget only, not the theme' "$T/ds.md.create" &&
  pass "attrs: the brief's own Scope & Non-Goals line wins, written once (SPL-8204)" || fail "scope brief (rc=$rc): $(cat "$T/ds.md.create")"
run AGENT_ID=c-123 BRIEF="$T/b-scope.md" DESC_COPY="$T/ds2.md" LANE_ISSUE_POST=0 LANE_ISSUE_SCOPE=$'env\nscope' DRY_RUN=0
grep -qx 'Scope & Non-Goals: env scope' "$T/ds2.md.create" &&
  pass "attrs: LANE_ISSUE_SCOPE beats the brief, on one line (SPL-8204)" || fail "scope env: $(cat "$T/ds2.md.create")"
# SPL-8205: the `Acceptance Criteria:` line, right after Scope & Non-Goals:
# derived from the brief (a bug: its reproduction shows the expected result),
# the brief's own line, or LANE_ISSUE_ACCEPTANCE. RED with its spl_lane_issue_attr call removed.
grep -qx 'Acceptance Criteria: what the brief of lane c-123 asks for is on master, the tests it names pass and its files not to touch are unchanged.' "$T/dc.md.create" &&
  [[ "$(grep -A1 '^Scope & Non-Goals:' "$T/dc.md.create" | sed -n 2p)" == 'Acceptance Criteria: '* ]] &&
  pass "attrs: no line in the brief: Acceptance Criteria is derived, after Scope & Non-Goals (SPL-8205)" || fail "accept derived: $(cat "$T/dc.md.create")"
grep -qx 'Acceptance Criteria: the reproduction in the brief of lane c-123 shows the expected result, not the actual one, and a test that was red on the bug is green.' "$T/db.md.create" &&
  pass "attrs: a Class: bug brief: Acceptance Criteria is its reproduction showing the expected result (SPL-8205)" || fail "accept bug: $(cat "$T/db.md.create")"
{ sed -n 1,2p "$T/brief.md"; printf -- '- **Acceptance Criteria:** the widget renders at 360 px\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-acc.md"
run AGENT_ID=c-123 BRIEF="$T/b-acc.md" DESC_COPY="$T/da.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^Acceptance Criteria:' "$T/da.md.create")" == 1 ]] && grep -qx 'Acceptance Criteria: the widget renders at 360 px' "$T/da.md.create" &&
  pass "attrs: the brief's own Acceptance Criteria line wins, written once (SPL-8205)" || fail "accept brief (rc=$rc): $(cat "$T/da.md.create")"
run AGENT_ID=c-123 BRIEF="$T/b-acc.md" DESC_COPY="$T/da2.md" LANE_ISSUE_POST=0 LANE_ISSUE_ACCEPTANCE=$'env\naccept' DRY_RUN=0
grep -qx 'Acceptance Criteria: env accept' "$T/da2.md.create" &&
  pass "attrs: LANE_ISSUE_ACCEPTANCE beats the brief, on one line (SPL-8205)" || fail "accept env: $(cat "$T/da2.md.create")"
# SPL-8206: the `Traceability anchor:` line, right after Acceptance Criteria:
# the epic, spec and discussion the issue is filed under, the brief's own
# line, or LANE_ISSUE_ANCHOR. RED with its spl_lane_issue_attr call removed.
grep -qxE 'Traceability anchor: epic SPL-[0-9]+, spec csi-spl-doc/specs/[0-9]{3}-[a-z0-9-]+, discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476' "$T/dc.md.create" &&
  [[ "$(grep -A1 '^Acceptance Criteria:' "$T/dc.md.create" | sed -n 2p)" == 'Traceability anchor: '* ]] &&
  pass "attrs: no line in the brief: Traceability anchor is its epic, spec and discussion (SPL-8206)" || fail "anchor derived: $(cat "$T/dc.md.create")"
{ sed -n 1,2p "$T/brief.md"; printf -- '- **Traceability anchor:** the round plan, row 4\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-anc.md"
run AGENT_ID=c-123 BRIEF="$T/b-anc.md" DESC_COPY="$T/dn.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^Traceability anchor:' "$T/dn.md.create")" == 1 ]] && grep -qx 'Traceability anchor: the round plan, row 4' "$T/dn.md.create" &&
  pass "attrs: the brief's own Traceability anchor line wins, written once (SPL-8206)" || fail "anchor brief (rc=$rc): $(cat "$T/dn.md.create")"
run AGENT_ID=c-123 BRIEF="$T/b-anc.md" DESC_COPY="$T/dn2.md" LANE_ISSUE_POST=0 LANE_ISSUE_ANCHOR=$'env\nanchor' DRY_RUN=0
grep -qx 'Traceability anchor: env anchor' "$T/dn2.md.create" &&
  pass "attrs: LANE_ISSUE_ANCHOR beats the brief, on one line (SPL-8206)" || fail "anchor env: $(cat "$T/dn2.md.create")"
# SPL-8207: the `Type & Priority:` line, right after Traceability anchor: the
# brief's class and the hub's default priority for it (this op sends none),
# the brief's own line, or LANE_ISSUE_TYPE_PRIO. RED with its spl_lane_issue_attr call removed.
grep -qx "Type: Feature" "$T/dc.md.create" &&
  [[ "$(grep -A1 '^Traceability anchor:' "$T/dc.md.create" | sed -n 2p)" == 'Type: '* ]] &&
  pass "attrs: no line in the brief: Type & Priority is derived, after Traceability anchor (SPL-8207)" || fail "type derived: $(cat "$T/dc.md.create")"
grep -qx "Type: Bug" "$T/db.md.create" &&
  pass "attrs: a Class: bug brief: Type & Priority is Bug, prio 2 (SPL-8207)" || fail "type bug: $(cat "$T/db.md.create")"
for c in 'alert|Bug' 'refactor|Chore' 'ci|Chore' 'feature|Feature' 'bugfix|Feature'; do
  { sed -n 1,2p "$T/brief.md"; printf 'Class: %s\n' "${c%%|*}"; sed -n '3,$p' "$T/brief.md" | grep -v '^Class:'; } >"$T/b-typ.md"
  run AGENT_ID=c-123 BRIEF="$T/b-typ.md" DESC_COPY="$T/dt.md" LANE_ISSUE_POST=0 DRY_RUN=0
  grep -qx "Type: ${c#*|}" "$T/dt.md.create" &&
    pass "attrs: Class: ${c%%|*}: Type & Priority is ${c#*|} (SPL-8207)" || fail "type ${c%%|*}: $(cat "$T/dt.md.create")"
done
{ sed -n 1,2p "$T/brief.md"; printf -- '- **Type & Priority:** Chore, prio 3\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-typ.md"
run AGENT_ID=c-123 BRIEF="$T/b-typ.md" DESC_COPY="$T/dt.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q 'Type & Priority' "$T/dt.md.create" && grep -qx 'Type: Chore' "$T/dt.md.create" &&
  pass "attrs: the brief's own Type & Priority line wins, written once (SPL-8207)" || fail "type brief (rc=$rc): $(cat "$T/dt.md.create")"
run AGENT_ID=c-123 BRIEF="$T/b-typ.md" DESC_COPY="$T/dt2.md" LANE_ISSUE_POST=0 LANE_ISSUE_TYPE_PRIO=$'Bug,\nprio 1' DRY_RUN=0
grep -qx 'Type: Bug' "$T/dt2.md.create" &&
  pass "attrs: LANE_ISSUE_TYPE_PRIO beats the brief, on one line (SPL-8207)" || fail "type env: $(cat "$T/dt2.md.create")"

# SPL-9355 (spec 135 section 14.4): the 5 values are flags and the description
# as sent has no line of them. RED before it: the lines were in the description.
no_line() {  # DESC_COPY: 5 flags, no attribute line
  [[ -s "$1.desc" && "$(($(wc -l <"$1.create") - $(wc -l <"$1.desc")))" == 5 ]] &&
    ! grep -qiE '^[[:space:]]*([-*] )?(\*\*)?(Context / Why|Scope & Non-Goals|Acceptance Criteria|Traceability anchor|Type & Priority)(\*\*)?:' "$1.desc"
}
no_line "$T/dc.md" && no_line "$T/dw.md" && no_line "$T/dt.md" && grep -q '"make it blue"' "$T/dw.md.desc" &&
  pass "place: 5 flags, no attribute line in the description, a brief's own line included (SPL-9355)" || fail "place lines: $(cat "$T/dc.md.desc" "$T/dw.md.desc" "$T/dt.md.desc")"
{ sed -n 1,2p "$T/brief.md"; printf 'Context / Why: -x "the" brief'"'"'s $own\nScope & Non-Goals:\n- the widget\nType & Priority: Bugfix, prio 1\n'; sed -n '3,$p' "$T/brief.md"; } >"$T/b-odd.md"
run AGENT_ID=c-123 BRIEF="$T/b-odd.md" DESC_COPY="$T/od.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx "Context / Why: -x \"the\" brief's \$own" "$T/od.md.create" && grep -q '^Scope & Non-Goals: in scope' "$T/od.md.create" &&
  grep -qx 'Type: Feature' "$T/od.md.create" && grep -qx -- '- the widget' "$T/od.md.desc" && grep -qx 'Type & Priority: Bugfix, prio 1' "$T/od.md.desc" &&
  pass "place: a dash and quotes arrive as written; an empty line and a type the hub refuses give the default and stay as text" || fail "odd values (rc=$rc): $(cat "$T/o" "$T/od.md.create")"
run AGENT_ID=c-123 LANE_ISSUE_KEY=SPL-7 BRIEF="$T/b-odd.md" LANE_ISSUE_CONTEXT=x LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && -s "$T/calls.log" ]] && ! grep -qE '^create|\|--(context|scope|acceptance|anchor|type)\|' "$T/calls.log" &&
  pass "place: an issue that is only linked keeps its fields" || fail "linked (rc=$rc): $(cat "$T/calls.log")"

# discussion: the first answer files the discussion's issue (owner Q1A).
run AGENT_ID=c-002 LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=5ea2e615-ca23-451f-9fea-e1b87c369476 LANE_ISSUE_TITLE='Evaluate the runner' LANE_ISSUE_TEXT='"is the VM dead?"' LANE_ISSUE_ANSWER=1 LANE_ISSUE_SPEC=csi-spl-doc/specs/135-work-process LANE_ISSUE_EPIC=SPL-1 DESC_COPY="$T/d2.md" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -q '^create|--title|Evaluate the runner|.*|--status|eval|--labels|answer|--epic|SPL-1|--assignee|c-002@box-a|' "$T/calls.log" &&
  grep -qx 'SPL-42' "$T/o" && grep -qx -- '- Topic: https://wui.invalid/t/5ea2e615-ca23-451f-9fea-e1b87c369476' "$T/d2.md.create" && grep -q 'is the VM dead' "$T/d2.md.create" &&
  grep -qx '## Source' "$T/d2.md.create" && grep -qx 'post|5ea2e615-ca23-451f-9fea-e1b87c369476|0|\*\*Planned, not built yet.\*\* Tracked as \*\*SPL-42\*\*: Evaluate the runner (lane c-002).|' "$T/calls.log" &&
  pass "discussion: eval, answer label, the taker assigned, the card, the key printed and posted back" || fail "discussion (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
grep -qx 'Context / Why: discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476 asks: Evaluate the runner' "$T/d2.md.create" &&
  pass "discussion: the issue carries a Context / Why line from the title and topic (SPL-8203)" || fail "discussion attrs: $(cat "$T/d2.md.create")"
grep -qx 'Scope & Non-Goals: in scope: what discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476 decides for: Evaluate the runner; out of scope: anything else it raises, filed as its own issue.' "$T/d2.md.create" &&
  pass "discussion: the issue carries a Scope & Non-Goals line from the title and topic (SPL-8204)" || fail "discussion scope: $(cat "$T/d2.md.create")"
grep -qx 'Acceptance Criteria: what discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476 decides for: Evaluate the runner is done, and the answer is posted back there.' "$T/d2.md.create" &&
  pass "discussion: the issue carries an Acceptance Criteria line from the title and topic (SPL-8205)" || fail "discussion accept: $(cat "$T/d2.md.create")"
grep -qx 'Traceability anchor: epic SPL-1, spec csi-spl-doc/specs/135-work-process, discussion t1 /t/5ea2e615-ca23-451f-9fea-e1b87c369476' "$T/d2.md.create" &&
  pass "discussion: the issue carries a Traceability anchor line, its epic, spec and topic (SPL-8206)" || fail "discussion anchor: $(cat "$T/d2.md.create")"
grep -qx "Type: Chore" "$T/d2.md.create" &&
  pass "discussion: an answer's issue carries a Type & Priority line, Chore (SPL-8207)" || fail "discussion type: $(cat "$T/d2.md.create")"
no_line "$T/d2.md" && pass "discussion: 5 flags, no attribute line in the description (SPL-9355)" || fail "discussion lines: $(cat "$T/d2.md.desc")"
! grep -q '^post|.*In progress' "$T/calls.log" &&
  pass "... a discussion's first answer builds nothing: its post-back stays Planned, never In progress (SPL-6912)" || fail "discussion post says In progress: $(cat "$T/calls.log")"
run AGENT_ID=c-002 LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=5ea2e615-ca23-451f-9fea-e1b87c369476 DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'acks, chatter and announcements file no issue' "$T/o" &&
  pass "discussion with no title (an ack): refused, nothing filed" || fail "no title (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-002 LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=nope LANE_ISSUE_TITLE=x DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "discussion with a bad topic: refused" || fail "bad topic (rc=$rc)"

# SPL-1593 (rdb 0194): every issue links a discussion; a placement never
# fails on the link (c-002, dispatch-fcf09921 msg c5c7d032).
# (1) A full topic id: the card's Source line carries it (tested above).
# (2) An 8-hex short id: the card carries it, the hub resolves it inside the
# tenant, and the card and the post-back then use the full id.
printf '# Brief: short topic\n\nOwner on dispatch-0a1b2c3d: "do it".\n%s\n' "$ES" >"$T/short.md"
run AGENT_ID=c-126 BRIEF="$T/short.md" DESC_COPY="$T/s.md" RESOLVE=0a1b2c3d-0000-4000-8000-000000000001 DRY_RUN=0
[[ $rc -eq 0 && "$(sed -n 2p "$T/s.md.create")" == /t/0a1b2c3d ]] && [[ "$(sed -n 2p "$T/s.md.update")" == /t/0a1b2c3d-0000-4000-8000-000000000001 ]] &&
  grep -q '^post|0a1b2c3d-0000-4000-8000-000000000001|0|' "$T/calls.log" && ! grep -q 'WARN brief' "$T/o" &&
  pass "short id: the card sends /t/0a1b2c3d; the resolved full id goes into the card and the post-back" || fail "short id (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# (3) No topic: the tenant's default (t1: its Issue backlog topic 8af34b9c, rdb 0310), one WARN naming the brief, no post-back.
printf '# Brief: no topic at all\n\nJust do it.\n%s\n' "$ES" >"$T/none.md"
run AGENT_ID=c-127 BRIEF="$T/none.md" DESC_COPY="$T/n.md" DRY_RUN=0
[[ $rc -eq 0 && "$(sed -n 2p "$T/n.md.create")" == /t/8af34b9c-d2e7-e4e9-65b1-9b765c75ca9d ]] &&
  [[ "$(grep -c "WARN brief $T/none.md names no topic" "$T/o")" == 1 ]] && ! grep -q '^post|' "$T/calls.log" &&
  [[ "$(cat "$S/c-127/lifetime/issue")" == SPL-42 ]] &&
  pass "no topic: links t1's default, its backlog topic 8af34b9c, one WARN line names the brief, no post-back" || fail "no topic (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
# A topic the hub does not resolve: one WARN naming the brief, then the default; the placement stands.
run AGENT_ID=c-128 BRIEF="$T/short.md" DESC_COPY="$T/u.md" REFUSE_TOPIC=1 DRY_RUN=0
[[ $rc -eq 0 && "$(grep -c '^create|' "$T/calls.log")" == 2 && "$(sed -n 2p "$T/u.md.create")" == /t/8af34b9c-d2e7-e4e9-65b1-9b765c75ca9d ]] &&
  [[ "$(grep -c "WARN brief $T/short.md: topic /t/0a1b2c3d did not resolve in t1 (unknown_discussion)" "$T/o")" == 1 ]] &&
  [[ "$(cat "$S/c-128/lifetime/issue")" == SPL-42 ]] &&
  pass "an unresolved topic: one WARN naming the brief, the create again on the default, the lane keeps SPL-42" || fail "unresolved (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
# Another tenant's default is its backlog topic, as rdb 0194 computes it.
want="$(printf 'spool-issue-backlog:acme' | sha256sum | cut -c1-32)"
want="${want:0:8}-${want:8:4}-${want:12:4}-${want:16:4}-${want:20:12}"
mkdir -p "$T/state/dev/desk/acme/box-a/spool/c-002"
run AGENT_ID=c-129 BRIEF="$T/none.md" DESC_COPY="$T/a.md" TENANT_ID=acme DRY_RUN=0
[[ "$(sed -n 2p "$T/a.md.create" 2>/dev/null)" == "/t/$want" ]] &&
  pass "tenant acme: the default is its backlog topic $want" || fail "acme default (rc=$rc): $(head -3 "$T/a.md.create" 2>/dev/null) / $(cat "$T/o")"

# No issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg
# 5863d0d6). Each refusal: one FATAL line naming the order, no create; its
# control is the same brief with the missing line added, which files.
eb() {  # FILE LINES...: a brief with those extra lines
  local f="$1"; shift; { printf '# Brief: epic and spec\n\nOwner on t1 topic 5ea2e615-ca23-451f-9fea-e1b87c369476.\n'; printf '%s\n' "$@"; } >"$f"
}
refused_es() {  # LABEL WANT
  [[ $rc -ne 0 ]] && ! grep -q '^create|' "$T/calls.log" && [[ ! -e "$S/c-130/lifetime/issue" ]] &&
    grep -q "FATAL refused, nothing filed: no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6): $2" "$T/o" &&
    pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
}
filed_es() {  # LABEL EPIC
  [[ $rc -eq 0 ]] && grep -q "^create|.*|--epic|$2|--assignee|c-130@box-a|" "$T/calls.log" && [[ "$(cat "$S/c-130/lifetime/issue")" == SPL-42 ]] &&
    pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
}
rm -f "$S/c-130/lifetime/issue"
eb "$T/es-nospec.md" 'Epic: SPL-1'
run AGENT_ID=c-130 BRIEF="$T/es-nospec.md" DRY_RUN=0
refused_es "no spec named: refused, no hub call at all" "no spec folder named"
[[ ! -s "$T/calls.log" ]] && pass "... not even a read" || fail "no spec called: $(cat "$T/calls.log")"
run AGENT_ID=c-130 BRIEF="$T/es-nospec.md" LANE_ISSUE_SPEC=csi-spl-doc/specs/135-work-process DRY_RUN=0
filed_es "control: the same brief with LANE_ISSUE_SPEC files, under SPL-1" SPL-1
rm -f "$S/c-130/lifetime/issue"
eb "$T/es-ghost.md" 'Spec: csi-spl-doc/specs/098-nowhere' 'Epic: SPL-1'
run AGENT_ID=c-130 BRIEF="$T/es-ghost.md" DRY_RUN=0
refused_es "a spec folder that does not exist: refused" "csi-spl-doc/specs/098-nowhere is not a folder on origin/master"
eb "$T/es-local.md" 'Spec: csi-spl-doc/specs/099-local-only' 'Epic: SPL-1'
[[ -d "$SR/repo/csi-spl-doc/specs/099-local-only" ]] && pass "control: 099-local-only is in the local tree (committed, not pushed)" || fail "fixture 099"
run AGENT_ID=c-130 BRIEF="$T/es-local.md" DRY_RUN=0
refused_es "a spec committed locally but not on origin/master: refused" "csi-spl-doc/specs/099-local-only is not a folder on origin/master"
sg push -q origin master 2>/dev/null; git -C "$SR/repo" update-ref -d refs/remotes/origin/master; git -C "$SR/repo" update-ref refs/remotes/origin/master HEAD~1
run AGENT_ID=c-130 BRIEF="$T/es-local.md" DRY_RUN=0
filed_es "control: once 099 is on origin (a stale local ref is fetched once), it files" SPL-1
rm -f "$S/c-130/lifetime/issue"
eb "$T/es-noepic.md" 'Spec: csi-spl-doc/specs/077-plain'
run AGENT_ID=c-130 BRIEF="$T/es-noepic.md" EPICS='{"op": "list", "result": {"epics": [{"key": "SPL-60", "title": "Spec 078 - other"}]}}' DRY_RUN=0
refused_es "no epic (no Epic: line, no pin, no 'Spec 077' epic on the hub): refused" "csi-spl-doc/specs/077-plain has no epic titled 'Spec 077 - ...' on the hub"
grep -q '^list|--kind|epic|' "$T/calls.log" && pass "... after one read of the hub's epics" || fail "no epic read: $(cat "$T/calls.log")"
run AGENT_ID=c-130 BRIEF="$T/es-noepic.md" EPICS='{"op": "list", "result": {"epics": [{"key": "SPL-55", "title": "Spec 077 - plain"}, {"key": "SPL-56", "title": "Spec 077 - again"}]}}' DRY_RUN=0
refused_es "two 'Spec 077' epics: refused, both named" "csi-spl-doc/specs/077-plain has more than one (SPL-55 SPL-56) epic"
run AGENT_ID=c-130 BRIEF="$T/es-noepic.md" EPICS='{"op": "list", "result": {"epics": [{"key": "SPL-55", "title": "Spec 077 - plain"}]}}' DRY_RUN=0
filed_es "control: the hub's one epic titled 'Spec 077 - ...' (the spec import's mapping) is the epic" SPL-55
rm -f "$S/c-130/lifetime/issue"
run AGENT_ID=c-130 BRIEF="$T/es-noepic.md" LANE_ISSUE_EPIC=SPL-9 DRY_RUN=0
filed_es "control: LANE_ISSUE_EPIC names it, no hub read" SPL-9
! grep -q '^list|' "$T/calls.log" && pass "... no list call" || fail "list with an epic: $(cat "$T/calls.log")"
rm -f "$S/c-130/lifetime/issue"
eb "$T/es-pin.md" 'Spec: csi-spl-doc/specs/040-pinned'
run AGENT_ID=c-130 BRIEF="$T/es-pin.md" DRY_RUN=0
filed_es "the spec's pin (Epic SPL-74 in spec.md) is the epic" SPL-74
rm -f "$S/c-130/lifetime/issue"
run AGENT_ID=c-130 BRIEF="$T/es-noepic.md"
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q "would: look up the epic titled 'Spec 077 - ...'" "$T/o" &&
  pass "dry run: plans the epic look-up, no hub call" || fail "dry epic (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-130 BRIEF="$T/es-nospec.md"
[[ $rc -ne 0 ]] && grep -q 'no spec folder named' "$T/o" && pass "dry run: a brief with no spec is refused too" || fail "dry nospec (rc=$rc)"
run AGENT_ID=c-130 BRIEF="$T/es-nospec.md" LANE_ISSUE_KEY=SPL-7 DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7|--status|wip|--assignee|c-130@box-a|' "$T/calls.log" &&
  pass "an existing key is linked, not filed: no spec or epic asked" || fail "key with no spec (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-002 LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=5ea2e615-ca23-451f-9fea-e1b87c369476 LANE_ISSUE_TITLE='Evaluate' LANE_ISSUE_EPIC=SPL-1 DRY_RUN=0
[[ $rc -ne 0 ]] && ! grep -q '^create|' "$T/calls.log" && grep -q 'no spec folder named' "$T/o" &&
  pass "discussion with no LANE_ISSUE_SPEC: refused, nothing filed" || fail "discussion nospec (rc=$rc): $(cat "$T/o")"


# SPL-3471: an apply-only lane (a terraform apply, an IAM grant, a prd action)
# lands no commit. End done with LANE_APPLIED_EVIDENCE: the owner msg on the
# hub from a human, the ACCEPTED msg to this lane from a role seat, its body
# starting with ACCEPTED. The hub is stubbed: do_spl_db_message_show answers
# the rows of $T/ap/rows, or of $T/ap/rows.<TENANT_ID> when that file exists
# (one workspace's hub; rc 2 = no such msg, HUB_DOWN=1 = the read fails),
# the desk's hub-tail answers $T/ap/tail. Reads are not logged: a refusal
# leaves calls.log empty.
mkdir -p "$T/ap"
OWN=705a9b08-1111-4111-8111-111111111111 ACC=31919e11-2222-4222-8222-222222222222 LOC=5e1f0000-3333-4333-8333-333333333333
AP_STUBS='do_spl_db_message_show() {
  [[ "${HUB_DOWN:-0}" == 1 ]] && { echo "FATAL read-only query failed" >&2; return 1; }
  local f="$T_AP/rows"; [[ -e "$f.$TENANT_ID" ]] && f="$f.$TENANT_ID"
  grep -F "\"msg_id\": \"$MSG_ID\"" "$f" || { echo "FAIL no message" >&2; return 2; }
  echo "OK 1 message row(s)"
}
spl_desk_issue_once() { SPL_HUB_URL=https://hub.invalid; return 0; }
spl_desk_spool() { [[ " $* " == *" hub-tail --task t-acc --json "* ]] && cat "$T_AP/tail"; return 0; }
'
ap_rows() {  # OWNER_FROM ACC_FROM ACC_TO
  printf '{"msg_id": "%s", "task_id": "t-own", "from_box": "box-wui", "from_id": "%s", "to_box": "box-b", "to_id": "c-123", "kind": "msg", "copied_from": null}\n' "$OWN" "$1" >"$T/ap/rows"
  printf '{"msg_id": "%s", "task_id": "t-acc", "from_box": "box-b", "from_id": "%s", "to_box": "box-a", "to_id": "%s", "kind": "result", "copied_from": null}\n' "$ACC" "$2" "$3" >>"$T/ap/rows"
}
ap_tail() {  # BODY of ACC as the hub serves it (a cross-box msg: from_agent line first)
  python3 -c 'import json, sys; print(json.dumps({"v": 1, "msg_id": "00000000-0000-4000-8000-000000000000", "body": "other"})); print(json.dumps({"v": 1, "msg_id": sys.argv[1], "body": sys.argv[2]}))' "$ACC" "$1" >"$T/ap/tail"
}
ap_run() { rm -f "$S/c-123/lifetime/issue-end"; STUBS="$STUBS$AP_STUBS" run AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done T_AP="$T/ap" "$@"; }
echo SPL-42 >"$S/c-123/lifetime/issue"
ap_rows HUM-10 c-002 c-123; ap_tail $'from_agent: c-002@box-b\nACCEPTED by c-002: terraform 053 on dev and prd'
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  grep -q "^comment|--ref|SPL-42|--body|Lane c-123 applied, no commit: owner go 705a9b08 (HUM-10), ACCEPTED 31919e11 from c-002 (checked on the hub). Owner msg $OWN, ACCEPTED msg $ACC." "$T/calls.log" &&
  [[ "$(grep -c . "$T/calls.log")" == 3 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end")" == "done"$'\t'"applied"$'\t'"owner=$OWN accepted=$ACC" ]] &&
  pass "applied: owner HUM-10 + ACCEPTED to the lane from c-002 (on the hub): done, one comment naming both ids, issue-end" ||
  fail "applied (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
cp "$S/c-123/lifetime/issue-end" "$T/ap/issue-end" 2>/dev/null
# SPL-4320: the applied form after a retire reads the key and writes
# issue-end in the newest .retired generation, never <root>/c-123.
mkdir -p "$S/.retired" && mv "$S/c-123" "$S/.retired/c-123.20261029T203700Z"
RL="$S/.retired/c-123.20261029T203700Z/lifetime"; rm -f "$RL/issue-end"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$S/c-123" && "$(cut -f1,4,5 "$RL/issue-end" 2>/dev/null)" == "done"$'\t'"applied"$'\t'"owner=$OWN accepted=$ACC" ]] &&
  grep -qx 'update|--ref|SPL-42|--status|done|' "$T/calls.log" &&
  pass "applied after a retire: the .retired generation's key (SPL-42), issue-end there, <root>/c-123 not recreated" ||
  fail "applied retired (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log") / $(ls -a "$S")"
mv "$S/.retired/c-123.20261029T203700Z" "$S/c-123" && rm -rf "$S/.retired"
SNIPPET=". \"\$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh\"; li_end_record SPL-42 '$T/ap/issue-end' c-123" in_orc >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qx "issue gate: SPL-42 applied, no commit: owner go 705a9b08, ACCEPTED 31919e11 (checked)" "$T/o" &&
  pass "applied: li_gate's record check passes that issue-end" || fail "li_end_record applied (rc=$rc): $(cat "$T/o")"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC"
[[ $rc -eq 0 && ! -s "$T/calls.log" && ! -e "$S/c-123/lifetime/issue-end" ]] && grep -q "OK DRY_RUN SPL-42 -> done (applied, no commit" "$T/o" &&
  pass "applied, dry run: both ids checked, no hub write, nothing written" || fail "applied dry (rc=$rc): $(cat "$T/o")"
# Spec 169: a copied post is nobody's word. The row says so, or the read refuses.
ap_rows HUM-10 c-002 c-123
sed -i "/\"$OWN\"/s/\"copied_from\": null/\"copied_from\": \"$LOC\"/" "$T/ap/rows"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an owner msg that is a copy is refused" "the owner msg $OWN is not on the hub"
ap_rows HUM-10 c-002 c-123
sed -i "/\"$ACC\"/s/\"copied_from\": null/\"copied_from\": \"$LOC\"/" "$T/ap/rows"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an ACCEPTED that is a copy is refused" "$ACC"
ap_rows HUM-10 c-002 c-123
sed -i "/\"$OWN\"/s/, \"copied_from\": null//" "$T/ap/rows"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: a row that does not say whether it is a copy is refused" "the owner msg $OWN is not on the hub"
# The stubbed rows above cannot see the real output: the SELECT must name the key.
grep -q "'copied_from', r\.copied_from" "$TEST_DIR/../run/spl-db-message-show.func.sh" && pass "do_spl_db_message_show returns copied_from" || fail "do_spl_db_message_show has no copied_from"
ap_rows c-001 c-002 c-123
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an owner msg not from a human (c-001) is refused" "the owner msg $OWN is from 'c-001', not a human"
ap_rows c-123 c-002 c-123
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: the lane's own msg as the owner go is refused" "is from 'c-123', not a human"
ap_rows HUM-10 c-002 c-999
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an ACCEPTED to another lane is refused" "is addressed to 'c-999', not to c-123"
ap_rows HUM-10 c-123 c-123
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: the lane's own msg as the ACCEPTED is refused" "is from c-123 itself"
ap_rows HUM-10 c-555 c-123
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an ACCEPTED from another lane (not a seat, not a human) is refused" "is from 'c-555', not a role seat"
ap_rows HUM-10 c-002 c-123; ap_tail $'from_agent: c-002@box-b\nREJECT: the plan shows drift; not ACCEPTED'
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: a body that does not start with ACCEPTED is refused" "the msg $ACC does not start with ACCEPTED"
ap_tail $'from_agent: c-002@box-b\n**ACCEPTED** by c-002'
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
[[ $rc -eq 0 && -s "$S/c-123/lifetime/issue-end" ]] && pass "control: a markdown-bold **ACCEPTED** counts, as at the exit gate" || fail "bold (rc=$rc): $(cat "$T/o")"
: >"$T/ap/tail"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied: an ACCEPTED body the desk cannot read is refused" "could not be read through the box-a desk"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" HUB_DOWN=1 DRY_RUN=0
refused "applied: the hub read fails: refused" "is not on the hub of dev/t1 (or the read failed)"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$OWN" DRY_RUN=0
refused "applied: one msg as both ids is refused" "are one message"
ap_run LANE_APPLIED_EVIDENCE="owner=705a9b08 accepted=31919e11" DRY_RUN=0
refused "applied: short ids are refused" "LANE_APPLIED_EVIDENCE must be 'owner=<owner msg uuid> accepted=<ACCEPTED msg uuid>'"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" LANE_LANDED_REPO=dvn-web DRY_RUN=0
refused "applied: evidence and LANE_LANDED_REPO together are refused" "not both"
# SPL-3672: the owner order in one workspace (csitea), the ACCEPTED in another
# (t1, this run's TENANT_ID). LANE_APPLIED_OWNER_TENANT reads the owner msg
# there; the ACCEPTED is still read in TENANT_ID.
ap_rows HUM-10 c-002 c-123; ap_tail $'from_agent: c-002@box-b\nACCEPTED by c-002: applied'
grep -F "$OWN" "$T/ap/rows" >"$T/ap/rows.csitea"; grep -F "$ACC" "$T/ap/rows" >"$T/ap/rows.t1"; mv "$T/ap/rows" "$T/ap/rows.all"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" DRY_RUN=0
refused "applied, two workspaces: no LANE_APPLIED_OWNER_TENANT reads the owner msg in t1: refused" "the owner msg $OWN is not on the hub of dev/t1"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" LANE_APPLIED_OWNER_TENANT=csitea DRY_RUN=0
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"applied"$'\t'"owner=$OWN accepted=$ACC" ]] &&
  grep -q "owner go 705a9b08 (HUM-10 in csitea), ACCEPTED 31919e11 from c-002 (checked on the hub)" "$T/calls.log" &&
  pass "applied, two workspaces: owner msg in csitea, ACCEPTED in t1, LANE_APPLIED_OWNER_TENANT=csitea: done, the comment names the owner's workspace" ||
  fail "two workspaces (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" LANE_APPLIED_OWNER_TENANT=acme DRY_RUN=0
refused "applied, two workspaces: a wrong owner workspace is refused" "the owner msg $OWN is not on the hub of dev/acme"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" LANE_APPLIED_OWNER_TENANT=csitea TENANT_ID=csitea DESK_AGENT=c-002 DRY_RUN=0
refused "applied, two workspaces: the ACCEPTED is still read in TENANT_ID, not the owner's workspace" "the ACCEPTED msg $ACC is neither on the hub of dev/csitea"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$ACC" LANE_APPLIED_OWNER_TENANT='Bad/slug' DRY_RUN=0
refused "applied: a LANE_APPLIED_OWNER_TENANT that is not a slug is refused" "LANE_APPLIED_OWNER_TENANT must be a tenant slug"
rm -f "$T/ap/rows.csitea" "$T/ap/rows.t1"; mv "$T/ap/rows.all" "$T/ap/rows"
# A same-box ACCEPTED never reaches the hub: the lane's inbox copy counts only
# when the sender's outbox holds the same msg.
ap_rows HUM-10 c-002 c-123; ACC_SAVE="$ACC"; ACC="$LOC"
mkdir -p "$S/c-123/archive" "$S/c-002/outbox"
printf '{"v": 1, "msg_id": "%s", "from": "c-002", "to": "c-123", "kind": "result", "body": "ACCEPTED by c-002: applied"}\n' "$LOC" >"$S/c-123/archive/acc.json"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$LOC" DRY_RUN=0
refused "applied, same box: an inbox copy with no sender outbox copy is refused" "has no matching copy in $S/c-002/outbox"
cp "$S/c-123/archive/acc.json" "$S/c-002/outbox/acc.json"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$LOC" DRY_RUN=0
[[ $rc -eq 0 && "$(cut -f1,4,5 "$S/c-123/lifetime/issue-end" 2>/dev/null)" == "done"$'\t'"applied"$'\t'"owner=$OWN accepted=$LOC" ]] &&
  grep -q 'same box, not on the hub: checked in the spool' "$T/calls.log" &&
  pass "applied, same box: the inbox copy matched by the sender's outbox: done, the comment says where it was checked" ||
  fail "same box (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
printf '{"v": 1, "msg_id": "%s", "from": "c-123", "to": "c-123", "kind": "result", "body": "ACCEPTED"}\n' "$LOC" >"$S/c-123/archive/acc.json"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$LOC" DRY_RUN=0
refused "applied, same box: a lane's own spool msg is refused" "is from c-123 itself"
rm -rf "$S/c-123/archive" "$S/c-002/outbox"
ap_run LANE_APPLIED_EVIDENCE="owner=$OWN accepted=$LOC" DRY_RUN=0
refused "applied: an ACCEPTED neither on the hub nor in the spool is refused" "is neither on the hub of dev/t1 nor in"
ACC="$ACC_SAVE"; rm -f "$S/c-123/lifetime/issue-end"

# A workspace lane: the brief's Workspace: line + the box map's row.
printf '# box map\nacme\tdev\tacme-site\t%s/wsrepo\t-\thttps://site.example.com\tc-900\tbox-a\n' "$T" >"$S/workspace-repos.tsv"
mkdir -p "$S/c-321/lifetime"
cat >"$T/ws-brief.md" <<'EOF_WS'
# Lane brief: acme - the price table

Workspace: acme
Owner HUM-10, acme topic 8fb04ca9-e5d5-4000-af23-c92177d8e4a6: "new prices".

## Do
Edit the page.
EOF_WS
run AGENT_ID=c-321 BRIEF="$T/ws-brief.md" DESC_COPY="$T/wsd.md" DRY_RUN=0
line="$(head -1 "$T/calls.log")"
[[ $rc -eq 0 && "$(cat "$S/c-321/lifetime/issue" 2>/dev/null)" == SPL-42 && "$(cat "$S/c-321/lifetime/issue-tenant" 2>/dev/null)" == $'acme\tdev' ]] &&
  pass "workspace: no csi-spl spec, filed and recorded with its workspace (issue-tenant)" || fail "ws file (rc=$rc): $(cat "$T/o")"
[[ "$(sort -u "$T/calls.log.tenant")" == "acme dev" && "$(sort -u "$T/calls.log.as")" == c-900 ]] &&
  pass "... in workspace acme, as the map's desk c-900" || fail "ws tenant: $(cat "$T/calls.log.tenant") / $(cat "$T/calls.log.as")"
[[ "$line" == "create|--title|Lane brief: acme - the price table|--description-file|"*"|--status|wip|--assignee|c-321@box-a|" ]] &&
  pass "... no --epic (a workspace issue may stand alone)" || fail "ws create args: $line"
grep -qx '/t/8fb04ca9-e5d5-4000-af23-c92177d8e4a6' "$T/wsd.md.create" && ! grep -q '^post|' "$T/calls.log" &&
  pass "... it links the workspace topic and posts nothing there" || fail "ws link/post: $(cat "$T/calls.log")"
sed '/^Workspace:/d' "$T/ws-brief.md" >"$T/ws-nows.md"
run AGENT_ID=c-321 BRIEF="$T/ws-nows.md" DRY_RUN=0
[[ $rc -ne 0 ]] && ! grep -q '^create|' "$T/calls.log" && grep -q 'no spec folder named' "$T/o" &&
  pass "control: the same brief without its Workspace: line is refused (no spec)" || fail "ws control (rc=$rc): $(cat "$T/o")"
printf 'Epic: ACME-1\n' >>"$T/ws-brief.md"
run AGENT_ID=c-321 BRIEF="$T/ws-brief.md" DRY_RUN=0
grep -q '^create|.*|--epic|ACME-1|' "$T/calls.log" && pass "workspace: the brief's Epic: line is its epic there" || fail "ws epic: $(cat "$T/calls.log")"
# SPL-9355 (spec 135 12.5): the hub refuses the workspace issue for its missing
# epic: filed once more under that workspace's oldest open epic, one WARN.
sed '/^Epic:/d; /^Issue:/d' "$T/ws-brief.md" >"$T/ws-need.md"
WS_EPICS='{"op": "list", "result": {"issues": [{"key": "ACME-9", "created_at": "2026-12-02T08:00:00Z"}, {"key": "ACME-12", "created_at": "2026-12-01T08:00:00Z"}, {"key": "ACME-7", "created_at": "2026-12-01T08:00:00Z"}, {"key": "ACME-3", "created_at": "2026-12-01T08:00:00.5Z"}]}}'
need() {  # VAR=value...: place a fresh c-322 on the brief with no epic
  rm -rf "$S/c-322"; mkdir -p "$S/c-322/lifetime"
  run AGENT_ID=c-322 BRIEF="$T/ws-need.md" NEED_EPIC=1 EPICS="$WS_EPICS" DRY_RUN=0 "$@"
}
creates() { grep -c '^create|' "$T/calls.log"; }
under7() {  # LABEL CREATES: filed under ACME-7 with one WARN, after CREATES calls
  [[ $rc -eq 0 && "$(creates)" == "$2" && "$(cat "$S/c-322/lifetime/issue" 2>/dev/null)" == SPL-42 ]] &&
    [[ "$(grep '^create|' "$T/calls.log" | tail -1)" == *'|--epic|ACME-7|'* ]] && [[ "$(grep -c 'WARN .*its oldest open epic ACME-7' "$T/o")" == 1 ]] &&
    pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
}
need; under7 "workspace: refused for its epic: filed under the oldest open one (same age: the lower number), one WARN" 2
grep -qx 'list|--kind|epic,feature|--status|eval,todo,wip,blocked,onhold,qas|--limit|100|' "$T/calls.log" && [[ "$(sort -u "$T/calls.log.tenant")" == "acme dev" ]] &&
  pass "... after one read of that workspace's open epics" || fail "ws epic read: $(cat "$T/calls.log")"
need LANE_ISSUE_EPIC=ACME-99 GHOST=ACME-99; under7 "workspace: an epic it does not have, then refused for none: the oldest open one" 3
need REFUSE_TOPIC=1 LANE_ISSUE_TOPIC=0a1b2c3d
[[ "$(creates)" == 3 && "$(grep '^create|' "$T/calls.log" | tail -1)" == *'|--epic|ACME-7|'* ]] && grep -q 'did not resolve in acme (unknown_discussion)' "$T/o" &&
  pass "workspace: the retry for an unresolved discussion still runs after it, under the same epic" || fail "ws epic + topic (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
stays() {  # LABEL CREATES: FATAL with the hub's text, nothing recorded
  [[ $rc -ne 0 && "$(creates)" == "$2" && ! -e "$S/c-322/lifetime/issue" ]] && grep -q 'FATAL .*issue_attrs_required (.*missing: ' "$T/o" &&
    pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
}
need EPICS='{"op": "list", "result": {"issues": []}}'; stays "workspace: no open epic: FATAL with the hub's text, one create" 1
need NEED_EPIC=always; stays "workspace: refused again: FATAL, no third create" 2
need MISSING='Context / Why; discussions'; stays "workspace: refused, the epic not named: no retry" 1
rm -rf "$S/c-322"; mkdir -p "$S/c-322/lifetime"
run AGENT_ID=c-322 BRIEF="$T/brief.md" NEED_EPIC=always EPICS="$WS_EPICS" DRY_RUN=0
stays "the fleet's own workspace: refused for its epic: no retry" 1
! grep -q '^list|' "$T/calls.log" && pass "... and no read of its epics" || fail "own ws read: $(cat "$T/calls.log")"
run AGENT_ID=c-322 BRIEF="$T/ws-need.md" NEED_EPIC=1 EPICS="$WS_EPICS"
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && pass "workspace, dry run: asks the hub nothing" || fail "ws dry (rc=$rc): $(cat "$T/calls.log" "$T/o")"
sed 's/^Workspace: acme/Workspace: zed/' "$T/ws-brief.md" >"$T/ws-zed.md"
run AGENT_ID=c-321 BRIEF="$T/ws-zed.md" DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'FATAL refused, nothing filed: lane c-321 works in workspace zed, which has no row in the box map' "$T/o" &&
  pass "workspace without a map row: refused, nothing filed" || fail "ws no row (rc=$rc): $(cat "$T/o")"
run AGENT_ID=c-321 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded' DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "acme dev" ]] && grep -q '^update|--ref|SPL-42|--status|diss|' "$T/calls.log" &&
  pass "workspace end: the issue is ended in its workspace" || fail "ws end (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log.tenant")"

# SPL-10083 (owner HUM-10, csitea msg b69140b3): a brief with no Workspace:
# line whose Topic: is a topic of another workspace files there. The desks of
# box-a and the hub are stubbed: PROBE_HIT answers, PROBE_BAD fails every read.
printf '# Lane brief: invented\n\nTopic: 8fb04ca9-e5d5-4000-af23-c92177d8e4a6 (acme)\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\n' >"$T/tw-brief.md"
TW_STUBS='spl_lane_issue_topic_ws_tenants() { printf "%s\n" t1 acme zed; }
spl_lane_issue_topic_probe() { echo "$2" >>"$STUB_LOG.probe"; case "$2" in "${PROBE_BAD:-none}") return 2 ;; "${PROBE_HIT:-none}"|"${PROBE_HIT2:-none}") return 0 ;; esac; return 1; }
'
tw() {  # VAR=value...: place c-323 on a fresh copy of tw-brief.md (or of $TW_SRC)
  local src="${TW_SRC:-$T/tw-brief.md}"
  rm -rf "$S/c-323"; mkdir -p "$S/c-323/lifetime"; cp "$src" "$T/tw.md"; : >"$T/calls.log.probe"
  : >"$T/calls.log"; : >"$T/calls.log.as"; : >"$T/calls.log.tenant"
  SNIPPET="${STUBS}${TW_STUBS}do_spl_lane_issue" in_orc SPOOL_ROOT="$S" SPOOL_DESK_BOX=box-a TENANT_ID= AGENT_ID=c-323 BRIEF="$T/tw.md" "$@" >"$T/o" 2>&1; rc=$?
  probes="$(tr '\n' ' ' <"$T/calls.log.probe")"; same=0; cmp -s "$T/tw.md" "$src" && same=1
}
tw PROBE_HIT=acme DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "acme dev" && "$(sort -u "$T/calls.log.as")" == c-900 && "$probes" == "t1 acme zed " ]] &&
  [[ "$(cat "$S/c-323/lifetime/issue-tenant" 2>/dev/null)" == $'acme\tdev' && "$(tail -1 "$T/tw.md")" == 'Workspace: acme' ]] &&
  pass "SPL-10083: a topic of acme: t1 asked first, filed in acme as c-900, the brief ends Workspace: acme" || fail "tw acme (rc=$rc, $probes): $(cat "$T/o")"
tw DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "t1 dev" && $same == 1 ]] &&
  pass "SPL-10083 control: no workspace answers: filed in t1, the brief unchanged" || fail "tw none (rc=$rc): $(cat "$T/o")"
tw PROBE_HIT=t1 PROBE_BAD=zed DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "t1 dev" && "$probes" == "t1 " && $same == 1 ]] &&
  pass "SPL-10083: t1 answers: filed in t1, the failing zed never asked" || fail "tw t1 first (rc=$rc, $probes): $(cat "$T/o")"
# TESTS W1 of round 2: t1's own read fails, no other workspace answers. RED
# when a failed t1 read counts as "could not be read" and refuses the lane.
tw PROBE_BAD=t1 DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "t1 dev" && "$probes" == "t1 t1 acme zed " && $same == 1 ]] &&
  pass "SPL-10083: t1's read fails (asked twice), none answers: the lane starts in t1, the brief unchanged" || fail "tw t1 bad (rc=$rc, $probes): $(cat "$T/o")"
tw PROBE_HIT=acme PROBE_BAD=zed DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "acme dev" ]] &&
  pass "SPL-10083: a hit decides: acme answers, zed fails: filed in acme" || fail "tw hit+bad (rc=$rc): $(cat "$T/o")"
tw PROBE_BAD=acme DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && "$probes" == "t1 acme acme zed " && $same == 1 ]] &&
  grep -q "FATAL refused, nothing filed: topic 8fb04ca9-e5d5-4000-af23-c92177d8e4a6 .* workspace acme could not be read (twice).*box map $S/workspace-repos.tsv" "$T/o" &&
  pass "SPL-10083: its own workspace acme cannot be read: refused in one line naming acme and the map, nothing filed" || fail "tw bad (rc=$rc, $probes): $(cat "$T/o")"
tw PROBE_HIT=zed DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && $same == 1 ]] && grep -q 'works in workspace zed (its topic 8fb04ca9-e5d5-4000-af23-c92177d8e4a6 is a topic of zed), which has no row in the box map' "$T/o" &&
  pass "SPL-10083: a topic of zed, no map row: refused, nothing filed" || fail "tw zed (rc=$rc): $(cat "$T/o")"
tw PROBE_HIT=acme
[[ $rc -eq 0 && ! -s "$T/calls.log" && $same == 1 ]] && grep -q "would add 'Workspace: acme'" "$T/o" &&
  pass "SPL-10083: dry run says where, writes and files nothing" || fail "tw dry (rc=$rc): $(cat "$T/o")"
# CODE W1 of rewrite round 1: the author's own `Workspace: t1` line, plain or
# bold in a list item, is a Workspace: line: no probe, filed in t1, the brief
# unchanged. RED when only wr_tenant_of_brief's answer (none for t1) is read.
for tw_l in 'Workspace: t1' '- **Workspace:** t1'; do
  { printf '%s\n' "$tw_l"; cat "$T/tw-brief.md"; } >"$T/tw-t1.md"
  TW_SRC="$T/tw-t1.md" tw PROBE_HIT=acme DRY_RUN=0
  [[ $rc -eq 0 && -z "$probes" && "$(sort -u "$T/calls.log.tenant")" == "t1 dev" && $same == 1 ]] &&
    pass "SPL-10083: the author's '$tw_l' line: no workspace asked, filed in t1, the brief unchanged" || fail "tw own t1 '$tw_l' (rc=$rc, $probes): $(cat "$T/o")"
done
# TESTS W1 of rewrite round 1: two workspaces that are not the lease's answer.
# RED when the '> 1' of spl_lane_issue_topic_ws is weakened: filed in acme.
tw PROBE_HIT=acme PROBE_HIT2=zed DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && $same == 1 && "$(grep -c FATAL "$T/o")" == 1 ]] &&
  grep -q "FATAL refused, nothing filed: topic 8fb04ca9-e5d5-4000-af23-c92177d8e4a6 .* it answers in acme zed.*box map $S/workspace-repos.tsv" "$T/o" &&
  pass "SPL-10083: two workspaces answer: refused in one line naming acme, zed and the map, nothing filed" || fail "tw two hits (rc=$rc, $probes): $(cat "$T/o")"
# TESTS W2 of rewrite round 1: a Discussion: line only, then both lines with
# different ids (the first wins). RED when only Topic: is read.
sed 's/^Topic: /Discussion: /' "$T/tw-brief.md" >"$T/tw-disc.md"
TW_SRC="$T/tw-disc.md" tw PROBE_HIT=acme DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "acme dev" && "$probes" == "t1 acme zed " && "$(tail -1 "$T/tw.md")" == 'Workspace: acme' ]] &&
  pass "SPL-10083: a Discussion: line only: filed in acme, the brief ends Workspace: acme" || fail "tw discussion (rc=$rc, $probes): $(cat "$T/o")"
{ printf 'Discussion: 0d6e0c1a-3b7f-4e44-9c2a-5a1b2c3d4e5f\n'; cat "$T/tw-brief.md"; } >"$T/tw-both.md"
TW_SRC="$T/tw-both.md" tw PROBE_HIT=acme DRY_RUN=0
[[ $rc -eq 0 && "$(sort -u "$T/calls.log.tenant")" == "acme dev" ]] && grep -q 'topic 0d6e0c1a-3b7f-4e44-9c2a-5a1b2c3d4e5f is a topic of workspace acme' "$T/o" &&
  pass "SPL-10083: a Discussion: and a Topic: line: the first one is asked" || fail "tw both (rc=$rc, $probes): $(cat "$T/o")"
printf 'Issue: SPL-77\n' >>"$T/tw-brief.md"
tw PROBE_HIT=acme DRY_RUN=0
[[ -z "$probes" && "$(sort -u "$T/calls.log.tenant")" == "t1 dev" ]] &&
  pass "SPL-10083: a brief with its key asks no workspace" || fail "tw key ($probes): $(cat "$T/o")"
rm -f "$S/workspace-repos.tsv"

# Spec 153 3.12 (SPL-4620; owner HUM-10, t1 4e9f7153, msg 9a89d1e1): the issue a
# lane came from, in the placer's words only. RED on 06c1fa804: no origin-issue
# file and no origin line, so SPL-4420 of "row 3 of SPL-4420" was lost.
origin_of() { cat "$S/c-123/lifetime/origin-issue" 2>/dev/null; }
sed '1s/.*/# Brief: make it blue (row 3 of SPL-4420) (one lane)/' "$T/brief.md" >"$T/o-row.md"
run AGENT_ID=c-123 BRIEF="$T/o-row.md" DESC_COPY="$T/o1.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && "$(origin_of)" == SPL-4420 ]] && [[ "$(sed -n 1,3p "$T/o1.md.create")" == $'## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\norigin issue: https://wui.invalid/issues?issue=SPL-4420' ]] &&
  pass "origin: 'row N of KEY' in the heading: lifetime/origin-issue and both links under ## Source" || fail "origin row (rc=$rc): $(origin_of) / $(head -4 "$T/o1.md.create")"
{ echo 'Origin-Issue: SPL-77'; sed '1s/.*/# Brief: R7 review of SPL-4320/' "$T/brief.md"; } >"$T/o-line.md"
sed -i '1{h;d};2{G}' "$T/o-line.md"
run AGENT_ID=c-123 BRIEF="$T/o-line.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ "$(origin_of)" == SPL-77 ]] && pass "origin: an Origin-Issue: line beats the heading" || fail "origin line: $(origin_of)"
sed '1s/.*/# Seat brief: R7 review of SPL-4320, the fix/' "$T/brief.md" >"$T/o-rev.md"
run AGENT_ID=c-123 BRIEF="$T/o-rev.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ "$(origin_of)" == SPL-4320 ]] && pass "origin: 'review of KEY' in the heading" || fail "origin review: $(origin_of)"
# CONTROL: an epic, a prose key and a key the lane files itself are no origin.
{ cat "$T/brief.md"; echo; echo 'See SPL-999 for the old shape, row 3 of SPL-998 in the body.'; } >"$T/o-none.md"
run AGENT_ID=c-123 BRIEF="$T/o-none.md" DESC_COPY="$T/o2.md" LANE_ISSUE_POST=0 DRY_RUN=0
[[ $rc -eq 0 && -z "$(origin_of)" && ! -e "$S/c-123/lifetime/origin-issue" ]] && [[ "$(sed -n 3p "$T/o2.md.create")" == "" ]] &&
  pass "origin: none named shows nothing, not a guess (epic, prose keys and the filed key stay out)" || fail "origin none: $(origin_of) / $(head -4 "$T/o2.md.create")"
# A lane placed on an existing issue came from it; its description gains the
# missing links under ## Source, keeps the rest, and is not written twice.
{ echo '# Brief: make it blue (row 3 of SPL-4420)'; echo; echo 'Issue: SPL-55'; echo 'Report on `dispatch-5ea2e615`.'; } >"$T/o-key.md"
GET='{"result":{"issue":{"key":"SPL-55","description":"## Source\nnone\n\n## Restart\n- key: SPL-55","discussions":[{"task_id":"5ea2e615-ca23-451f-9fea-e1b87c369476"}]}}}'
run AGENT_ID=c-123 BRIEF="$T/o-key.md" DESC_COPY="$T/o3.md" ISSUE_GET="$GET" DRY_RUN=0
[[ $rc -eq 0 && "$(origin_of)" == SPL-4420 ]] && [[ "$(cat "$T/o3.md.update")" == $'## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\norigin issue: https://wui.invalid/issues?issue=SPL-4420\nnone\n\n## Restart\n- key: SPL-55' ]] &&
  pass "origin: a placed key's description gains the full topic uuid (from dispatch-<topic8>) and the origin" || fail "origin placed (rc=$rc): $(origin_of) / $(cat "$T/o3.md.update" 2>&1)"
rm -f "$T/o3.md.update"
GET2='{"result":{"issue":{"key":"SPL-55","description":"## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\norigin issue: https://wui.invalid/issues?issue=SPL-4420\n","discussions":[]}}}'
run AGENT_ID=c-123 BRIEF="$T/o-key.md" DESC_COPY="$T/o3.md" ISSUE_GET="$GET2" DRY_RUN=0
[[ $rc -eq 0 && ! -e "$T/o3.md.update" ]] && pass "origin: links already there write nothing" || fail "origin twice: $(cat "$T/o3.md.update" 2>&1)"
{ echo '# Brief: make it blue'; echo; echo 'Issue: SPL-55'; } >"$T/o-self.md"
run AGENT_ID=c-123 BRIEF="$T/o-self.md" DESC_COPY="$T/o3.md" ISSUE_GET="$GET2" DRY_RUN=0
[[ "$(origin_of)" == SPL-55 ]] && pass "origin: a lane placed on an existing issue came from that issue" || fail "origin self: $(origin_of)"
# CONTROL: a hub that answers no issue never blanks the description.
run AGENT_ID=c-123 BRIEF="$T/o-key.md" DESC_COPY="$T/o4.md" ISSUE_GET= DRY_RUN=0
[[ $rc -eq 0 && ! -e "$T/o4.md.update" ]] && pass "origin: no answer from the hub writes no description" || fail "origin empty get: $(cat "$T/o4.md.update" 2>&1)"
rm -f "$S/c-123/lifetime/origin-issue"

# SPL-6099: a seat that only shares its round's issue (m-484 / m-486 ended
# SPL-6081 / SPL-6080 diss at their exit while the rounds' rows were live): its
# end is refused in one line naming the owner, nothing called, no issue-end.
mkdir -p "$S/m-486/lifetime"
echo SPL-6080 >"$S/m-486/lifetime/issue"; echo SPL-6080 >"$S/m-486/lifetime/origin-issue"
printf '%s\n' '# Lane brief: bug round 29 (b29) plan - the PANEL seat, mistral (cross-vendor doc review, one task)' '' 'Issue: SPL-6080' \
  'Author: the planner seat (claude, placement `c002-bug-round-29-planner`; its id comes with its first message)' >"$S/m-486/lifetime/brief.md"
run AGENT_ID=m-486 LANE_ISSUE_OP=end LANE_ISSUE_REASON='panel seat done' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/m-486/lifetime/issue-end" ]] &&
  grep -q "FATAL refused, nothing changed: SPL-6080 is the planner seat's, lane m-486 only reviews or shares it" "$T/o" &&
  pass "end of a round's issue by its panel seat: refused naming the owner, nothing called" || fail "shared end (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
printf '%s\n' '# Brief: planner peer of round 9' '' 'Issue: SPL-6080' 'Issue-Role: shared' 'Author: c-275@box-b' >"$S/m-486/lifetime/brief.md"
run AGENT_ID=m-486 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_REPO=x LANE_LANDED_SHA=abcdef1 DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "FATAL refused, nothing changed: SPL-6080 is c-275's, lane m-486" "$T/o" &&
  pass "end (done too) with Issue-Role: shared: refused naming the Author: lane" || fail "shared end done (rc=$rc): $(cat "$T/o")"
# CONTROL: the same seat's own filed key (no origin-issue) ends as any lane.
rm -f "$S/m-486/lifetime/origin-issue"
run AGENT_ID=m-486 LANE_ISSUE_OP=end LANE_ISSUE_REASON='panel seat done' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-6080|--status|diss|' "$T/calls.log" &&
  pass "control: no origin-issue (the lane filed it): the end goes through" || fail "shared control (rc=$rc): $(cat "$T/o")"
rm -rf "$S/m-486"

# SPL-7824 (c-024 on SPL-7557, paused): a lane placed on its own issue whose
# brief got `Issue-Role: shared` (the SPL-6167 docs stamp) with no Author: line
# and no review heading, the only live lane on it, owns it: its onhold end goes
# through, else the issue stays wip with nobody on it. RED on
# 894244ac7: "SPL-7557 is the owning lane's, lane c-024 only reviews or shares it".
mkdir -p "$S/c-024/lifetime" "$S/c-025/lifetime"
fleet() {  # HUB [ID BOX KEY STATE]: the fleet lane map the end reads, box-a is this box
  jq -cn --arg h "$1" --arg i "${2:-c-024}" --arg b "${3:-box-a}" --arg k "${4:-SPL-7557}" --arg s "${5:-live}" '{hub: $h, load: [{box: "box-a", here: true}, {box: "box-b", here: false}],
    lanes: [{agent_id: "c-024", agent_box: "box-a", issue_key: "SPL-7557", state: "live"}, {agent_id: $i, agent_box: $b, issue_key: $k, state: $s}]}' >"$T/fleet.json"
}
export LANE_ISSUE_LANES_CMD="cat '$T/fleet.json'"; fleet ok
end24() { rm -f "$S/c-024/lifetime/issue-end"; run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS="$1" LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0; }
refused24() {  # LABEL TEXT: the end changed nothing and its FATAL line says TEXT
  [[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/c-024/lifetime/issue-end" ]] && grep -q "FATAL refused, nothing changed: .*$2" "$T/o" && pass "$1" || fail "$1 (rc=$rc): $(cat "$T/o")"
}
echo SPL-7557 >"$S/c-024/lifetime/issue"; echo SPL-7557 >"$S/c-024/lifetime/origin-issue"
printf '%s\n' '# Lane brief: docs - the paused-lane runbook line (claude, one small task)' '' 'Issue: SPL-7557' 'Kind: specs_and_docs' 'Issue-Role: shared' >"$S/c-024/lifetime/brief.md"
printf 'c-024\tclaude\t%%1\t/wt/c-024\t20261212T000000Z\tc-001\n' >"$S/registry.tsv"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7557|--status|onhold|' "$T/calls.log" && [[ "$(cut -f1 "$S/c-024/lifetime/issue-end" 2>/dev/null)" == onhold ]] &&
  pass "SPL-7824: the only live lane on its placed shared key (no Author:, no review heading) ends it onhold" || fail "SPL-7824 sole lane (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.log")"
# W1a: only onhold goes through; every other status stays refused, as on master.
for st in diss blocked "done"; do end24 "$st"; refused24 "SPL-7824 W1a: the same lane's end as $st is refused" "SPL-7557 is the owning lane's, lane c-024 only"; done
# W1b: the owner lane on ANOTHER box holds the key (the same id there is another lane); a done row holds nothing.
fleet ok c-024 box-b; end24 onhold; refused24 "SPL-7824 W1b: a live lane of another box holds the key: refused, naming it" "SPL-7557 is c-024@box-b's"
fleet ok c-031 box-b SPL-7557 "done"; end24 onhold
[[ $rc -eq 0 ]] && pass "SPL-7824 W1b control: a done row of another box holds nothing" || fail "SPL-7824 done row (rc=$rc): $(cat "$T/o")"
fleet unreachable; end24 onhold; refused24 "SPL-7824 W1b: the hub is silent, the map is this box only: refused" "cannot tell whether another lane holds SPL-7557: the fleet lane map did not answer .*LOCAL-ONLY"
: >"$T/fleet.json"; end24 onhold; refused24 "SPL-7824 W1b: the fleet read prints nothing: refused" "LOCAL-ONLY"
fleet ok
# W2: a registry that is missing or empty is not "no holder".
mv "$S/registry.tsv" "$T/reg.bak"; end24 onhold; refused24 "SPL-7824 W2: no registry.tsv: refused, naming the file" "$S/registry.tsv is missing, unreadable or empty"
: >"$S/registry.tsv"; end24 onhold; refused24 "SPL-7824 W2: an empty registry.tsv: refused" "$S/registry.tsv is missing, unreadable or empty"
mv "$T/reg.bak" "$S/registry.tsv"
# CONTROL: another live lane here holds the key (not ended): still refused, naming it.
rm -f "$S/c-024/lifetime/issue-end"; echo SPL-7557 >"$S/c-025/lifetime/issue"
printf 'c-025\tclaude\t%%2\t/wt/c-025\t20261212T000001Z\tc-001\n' >>"$S/registry.tsv"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" && ! -e "$S/c-024/lifetime/issue-end" ]] &&
  grep -q "FATAL refused, nothing changed: SPL-7557 is c-025's, lane c-024 only reviews or shares it" "$T/o" &&
  pass "SPL-7824 control: a live lane c-025 holds the key: the sharer's end is refused naming c-025" || fail "SPL-7824 holder (rc=$rc): $(cat "$T/o")"
# ... a holder that ended its issue, or has no registry row, holds nothing.
printf 'onhold\tx\t2026-12-12T00:00:00Z\n' >"$S/c-025/lifetime/issue-end"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7557|--status|onhold|' "$T/calls.log" &&
  pass "SPL-7824: a holder that ended the key holds nothing: the end goes through" || fail "SPL-7824 ended holder (rc=$rc): $(cat "$T/o")"
rm -f "$S/c-024/lifetime/issue-end" "$S/c-025/lifetime/issue-end"; sed -i '/^c-025/d' "$S/registry.tsv"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-7557|--status|onhold|' "$T/calls.log" &&
  pass "SPL-7824: a lane dir with no registry row (not live) holds nothing" || fail "SPL-7824 no row (rc=$rc): $(cat "$T/o")"
# CONTROL: a review heading with the same shared line stays a reviewer, sole or not.
rm -f "$S/c-024/lifetime/issue-end"
sed -i '1s/.*/# Lane brief: R7 reviewer of SPL-7557/' "$S/c-024/lifetime/brief.md"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "FATAL refused, nothing changed: SPL-7557 is the owning lane's, lane c-024" "$T/o" &&
  pass "SPL-7824 control: a shared R7 brief, the only live lane, is still refused" || fail "SPL-7824 R7 (rc=$rc): $(cat "$T/o")"
# A retired generation (window closed, .retired/<id>.<utc>) reads the live lanes of the root.
sed -i '1s/.*/# Lane brief: docs - the paused-lane runbook line (claude, one small task)/' "$S/c-024/lifetime/brief.md"
mkdir -p "$S/.retired" && mv "$S/c-024" "$S/.retired/c-024.20261212T000000Z"
printf 'c-025\tclaude\t%%2\t/wt/c-025\t20261212T000001Z\tc-001\n' >>"$S/registry.tsv"
run AGENT_ID=c-024 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='paused by c-001' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "FATAL refused, nothing changed: SPL-7557 is c-025's, lane c-024" "$T/o" &&
  pass "SPL-7824: a retired generation still sees the live holder c-025 in the root's registry" || fail "SPL-7824 retired (rc=$rc): $(cat "$T/o")"
rm -rf "$S/.retired/c-024.20261212T000000Z" "$S/c-024" "$S/c-025" "$S/registry.tsv"; unset LANE_ISSUE_LANES_CMD

# b40-02 (SPL-6294): an R7 reviewer lane (a review heading, an Author: line
# naming the fixer) placed on a key the closer already set done leaves its
# status and assignee alone: only the placement comment (the red control
# rc02.sh of bug-round-40-plan.md section 4.2 saw `update ... --status wip`).
mkdir -p "$S/g-777/lifetime"
printf '%s\n' '# Lane brief: R7 reviewer for SPL-77 (the fix landed first, rulebook 2.11.3)' '' 'Issue: SPL-77' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' \
  'Author: c-253@box-a (the fixer)' >"$S/g-777/lifetime/brief.md"
GETD='{"result":{"issue":{"key":"SPL-77","status":"done","description":"## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\n","discussions":[]}}}'
run AGENT_ID=g-777 LANE_ISSUE_KEY=SPL-77 ISSUE_GET="$GETD" DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q '^update|--ref|SPL-77|--status|' "$T/calls.log" && ! grep -q -- '--assignee' "$T/calls.log" &&
  grep -q '^comment|--ref|SPL-77|--body|Review lane g-777 placed on SPL-77, status and assignee left as they are.' "$T/calls.log" &&
  [[ "$(cat "$S/g-777/lifetime/issue")" == SPL-77 && "$(cat "$S/g-777/lifetime/origin-issue")" == SPL-77 ]] &&
  pass "b40-02: a reviewer placed on a done key: no status write, no assignee, a comment; issue + origin recorded" || fail "b40-02 review (rc=$rc): $(cat "$T/calls.log") / $(cat "$T/o")"
# The same R7 brief with `Issue-Role: shared` (the line the enqueue stamps on
# a specs_and_docs reviewer, doc row 1.6) is still a reviewer: left alone.
printf '%s\n' 'Issue-Role: shared' >>"$S/g-777/lifetime/brief.md"
run AGENT_ID=g-777 LANE_ISSUE_KEY=SPL-77 ISSUE_GET="$GETD" DRY_RUN=0
[[ $rc -eq 0 ]] && ! grep -q '^update|--ref|SPL-77|--status|' "$T/calls.log" && ! grep -q -- '--assignee' "$T/calls.log" &&
  grep -q '^comment|--ref|SPL-77|--body|Review lane g-777 placed on SPL-77' "$T/calls.log" &&
  pass "... an R7 brief with Issue-Role: shared is still a reviewer: no status write, no assignee" || fail "b40-02 shared R7 (rc=$rc): $(cat "$T/calls.log")"
# Control: a shared ROW lane (no review heading, SPL-6152) still sets wip,
# but takes no assignee (SPL-7723: a shared key keeps its own).
printf '%s\n' '# Lane brief: row T3 of the shared work (one lane)' '' 'Issue: SPL-77' 'Issue-Role: shared' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' \
  'Author: c-253@box-a (the planner)' >"$S/g-777/lifetime/brief.md"
run AGENT_ID=g-777 LANE_ISSUE_KEY=SPL-77 ISSUE_GET="$GETD" DRY_RUN=0
[[ $rc -eq 0 ]] && grep -qx 'update|--ref|SPL-77|--status|wip|' "$T/calls.log" && ! grep -q -- '--assignee' "$T/calls.log" &&
  pass "... control: a shared row lane with no review heading still sets wip, no assignee (SPL-7723)" || fail "b40-02 shared row control (rc=$rc): $(cat "$T/calls.log")"
rm -rf "$S/g-777"

# Spec 195 section 5.3 (G8, row T9, SPL-7648): Source-Msg: lines on the brief
# are recorded under ## Source both when filing a new issue and when placing a
# lane on an existing one; a brief without Source-Msg: binds by topic only.
SM1=19501111-1111-4111-8111-111111111111
SM2=19502222-2222-4222-8222-222222222222
{ cat "$T/brief.md"; printf '\nSource-Msg: %s\n**Source-Msg:** %s\nSource-Msg: %s\n' "$SM1" "${SM2^^}" "$SM1"; } >"$T/sm-new.md"
run AGENT_ID=c-123 BRIEF="$T/sm-new.md" DESC_COPY="$T/sm1.md" LANE_ISSUE_POST=0 DRY_RUN=0
if [[ $rc -eq 0 && "$(sed -n 1,4p "$T/sm1.md.create")" == $'## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\nSource-Msg: '"$SM1"$'\nSource-Msg: '"$SM2" ]]; then
  pass "spec 195 T9: filed issue records deduplicated Source-Msg: lines under ## Source, keeping /t/<topic> on line 2"
else
  fail "spec 195 T9 new issue (rc=$rc): $(head -6 "$T/sm1.md.create" 2>&1)"
fi
# Existing issue placement: adds missing Source-Msg: lines without duplicating existing ones.
{ echo '# Brief: source msg on existing issue'; echo; echo 'Issue: SPL-55'; echo "Source-Msg: $SM1"; echo "Source-Msg: $SM2"; } >"$T/sm-key.md"
GETSM='{"result":{"issue":{"key":"SPL-55","description":"## Source\n/t/5ea2e615-ca23-451f-9fea-e1b87c369476\nSource-Msg: '"$SM1"'\n\n## Restart\n- key: SPL-55","discussions":[]}}}'
run AGENT_ID=c-123 BRIEF="$T/sm-key.md" DESC_COPY="$T/sm2.md" ISSUE_GET="$GETSM" DRY_RUN=0
if [[ $rc -eq 0 && "$(grep -c "^Source-Msg: $SM1\$" "$T/sm2.md.update" 2>/dev/null)" == 1 && "$(grep -c "^Source-Msg: $SM2\$" "$T/sm2.md.update" 2>/dev/null)" == 1 ]]; then
  pass "spec 195 T9: existing issue gains only the missing Source-Msg: line under ## Source"
else
  fail "spec 195 T9 existing issue (rc=$rc): $(cat "$T/sm2.md.update" 2>&1)"
fi
# CONTROL: a brief without Source-Msg: writes no Source-Msg: line on the issue.
run AGENT_ID=c-123 BRIEF="$T/brief.md" DESC_COPY="$T/sm3.md" LANE_ISSUE_POST=0 DRY_RUN=0
if [[ $rc -eq 0 ]] && ! grep -q '^Source-Msg:' "$T/sm3.md.create"; then
  pass "spec 195 T9 CONTROL: brief without Source-Msg: writes no Source-Msg: line (binds by topic only)"
else
  fail "spec 195 T9 control (rc=$rc): $(head -6 "$T/sm3.md.create" 2>&1)"
fi

# SPL-8780: LANE_ISSUE_OP=enqueue files a queued row's issue before any lane
# exists; the placement then takes that issue as if it had filed it.
eq_brief() {  # FILE KIND HEADING [extra line]
  printf '# %s\n\nOwner HUM-10, t1 topic 5ea2e615-ca23-451f-9fea-e1b87c369476: "make it red".\nClass: bug\nKind: %s\nPriority: 2\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\n%s\n## Task\nPaint it.\n' \
    "$3" "$2" "${4:+$4$'\n'}" >"$1"
}
eq_run() { run AGENT_ID=c-002 LANE_ISSUE_OP=enqueue LANE_ISSUE_PLACEMENT=claude:red-widget BRIEF="$T/eq.md" "$@"; }
eq_brief "$T/eq.md" simple_coding "Lane brief: make the widget red"; cp "$T/eq.md" "$T/eq.before"
eq_run
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q "OK DRY_RUN the queued row red-widget -> a new issue (todo)" "$T/o" &&
  pass "enqueue: a dry run plans the issue, no hub call" || fail "enqueue dry (rc=$rc): $(cat "$T/o" "$T/calls.log")"
eq_run DRY_RUN=0 DESC_COPY="$T/eqd"
line="$(grep '^create|' "$T/calls.log")"
[[ $rc -eq 0 && "$line" == "create|--title|Lane brief: make the widget red|--description-file|"*"|--status|todo|--labels|bug|--priority|2|--epic|SPL-1|" ]] &&
  pass "enqueue: files one todo issue under the brief's epic, class and priority, no lane assigned" || fail "enqueue create (rc=$rc): $line $(cat "$T/o")"
grep -qx $'issue-filed\tSPL-42\t5ea2e615-ca23-451f-9fea-e1b87c369476' "$T/o" && pass "... prints issue-filed, the key and its topic for the enqueue" || fail "enqueue result: $(cat "$T/o")"
grep -q '^post|5ea2e615-ca23-451f-9fea-e1b87c369476|0|\*\*Planned, not built yet.\*\* Tracked as \*\*SPL-42\*\*' "$T/calls.log" && ! grep -q 'In progress' "$T/calls.log" &&
  pass "... its topic is told Planned, never In progress" || fail "enqueue post: $(cat "$T/calls.log")"
grep -qx -- '- Queued as: claude:red-widget, by c-002' "$T/eqd.create" && ! grep -q 'Lane: c-' "$T/eqd.create" && cmp -s "$T/eq.md" "$T/eq.before" && [[ ! -e "$S/c-002/lifetime/issue" ]] &&
  pass "... the description names the row, not a lane; the brief and the dispatcher's own files are untouched" || fail "enqueue desc: $(cat "$T/eqd.create")"
grep -qx 'Type: Bug' "$T/eqd.create" &&
  pass "... its Type & Priority is the brief's class (SPL-8207)" || fail "enqueue type: $(cat "$T/eqd.create")"
no_line "$T/eqd" && pass "enqueue: 5 flags, no attribute line in the description (SPL-9355)" || fail "enqueue lines: $(cat "$T/eqd.desc")"
eq_brief "$T/eq.md" simple_coding "Lane brief: x" 'Issue-Note: the spawn files it ("red widget (again)"); cite the new key'
eq_run DRY_RUN=0
grep -q '^create|--title|red widget (again)|' "$T/calls.log" && pass "enqueue: the title is the one Issue-Note: quotes" || fail "enqueue note title: $(head -1 "$T/calls.log")"
eq_brief "$T/eq.md" specs_and_docs "Lane brief: write a spec for red widgets"
eq_run DRY_RUN=0
grep -q '^create|--title|Spec creation: Lane brief: write a spec for red widgets|' "$T/calls.log" &&
  pass "enqueue: a brief that writes a spec gets a spec creation issue" || fail "enqueue spec title: $(head -1 "$T/calls.log")"
eq_brief "$T/eq.md" simple_coding "Lane brief: x"; sed -i '/^Epic:/d' "$T/eq.md"
eq_run DRY_RUN=0
[[ $rc -ne 0 ]] && ! grep -q '^create' "$T/calls.log" && grep -q FATAL "$T/o" && ! grep -q '^issue-filed' "$T/o" &&
  pass "enqueue: no epic is refused, nothing filed" || fail "enqueue no epic (rc=$rc): $(cat "$T/o" "$T/calls.log")"

# the placement of that row: the key was filed for it, by the desk c-002
eq_brief "$T/eq.md" simple_coding "Lane brief: make the widget red" $'Issue: SPL-42\nIssue-Filed: at the enqueue, topic 5ea2e615-ca23-451f-9fea-e1b87c369476'
rm -rf "$S/c-123/lifetime"; mkdir -p "$S/c-123/lifetime"; cp "$T/eq.md" "$S/c-123/lifetime/brief.md"
unstarted='{"op": "get", "result": {"issue": {"key": "SPL-42", "status": "todo", "assignee": "c-002@box-a", "created_by": "c-002"}}}'
runrep c-002  # the desk is live: any other issue it holds stays with it
run AGENT_ID=c-123 BRIEF="$S/c-123/lifetime/brief.md" ISSUE_GET="$unstarted" DRY_RUN=0
[[ $rc -eq 0 && "$(cat "$S/c-123/lifetime/issue" 2>/dev/null)" == SPL-42 ]] && ! grep -q '^create' "$T/calls.log" && grep -q '^update|.*--assignee|c-123@box-a|' "$T/calls.log" &&
  pass "placement of a row filed at the enqueue: no second issue, the lane takes SPL-42 from the desk" || fail "placement (rc=$rc): $(cat "$T/o" "$T/calls.log")"
grep -q '^post|5ea2e615-ca23-451f-9fea-e1b87c369476|0|\*\*In progress\*\* (lane c-123' "$T/calls.log" &&
  pass "... and its topic is told In progress" || fail "placement post: $(cat "$T/calls.log")"
run AGENT_ID=c-123 BRIEF="$S/c-123/lifetime/brief.md" ISSUE_GET="${unstarted/todo/wip}" DRY_RUN=0
[[ $rc -eq 0 ]] && no_assignee_write && pass "... CONTROL: the same issue in work (wip) stays with its live holder" || fail "placement control (rc=$rc): $(cat "$T/calls.log")"

# SPL-8780 R7 W1: LANE_ISSUE_OP=drop ends the issue a queued row's enqueue
# filed, when the row is declined before placement: diss, with the reason;
# a key the brief brought, or one a lane took (wip), is left as it is.
eq_brief "$T/eq.md" simple_coding "Lane brief: make the widget red" $'Issue: SPL-42\nIssue-Filed: at the enqueue, topic 5ea2e615-ca23-451f-9fea-e1b87c369476'
dr_run() { run AGENT_ID=c-002 LANE_ISSUE_OP=drop LANE_ISSUE_PLACEMENT=claude:red-widget BRIEF="$T/eq.md" LANE_ISSUE_REASON='duplicate of 39451306' "$@"; }
dr_run DRY_RUN=0 ISSUE_GET="$unstarted"
[[ $rc -eq 0 ]] && grep -q '^comment|--ref|SPL-42|--body|Queued row claude:red-widget dropped before placement by c-002: duplicate of 39451306' "$T/calls.log" &&
  grep -q '^update|--ref|SPL-42|--status|diss|' "$T/calls.log" && grep -q 'OK SPL-42 -> diss: its queued row was dropped before placement' "$T/o" &&
  pass "drop: a declined row's enqueue-filed todo issue ends diss, with the reason" || fail "drop (rc=$rc): $(cat "$T/o" "$T/calls.log")"
dr_run DRY_RUN=0 ISSUE_GET="${unstarted/todo/wip}"
[[ $rc -eq 0 ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" && grep -q 'OK SPL-42 is wip, not todo: a lane took it' "$T/o" &&
  pass "drop: CONTROL: the same issue taken by a lane (wip) is left as it is" || fail "drop wip (rc=$rc): $(cat "$T/o" "$T/calls.log")"
eq_brief "$T/eq.md" simple_coding "Lane brief: make the widget red" 'Issue: SPL-42'
dr_run DRY_RUN=0 ISSUE_GET="$unstarted"
[[ $rc -eq 0 ]] && ! grep -qE '^(get|comment|update)\|' "$T/calls.log" && grep -q 'names no issue filed at its enqueue: nothing to end' "$T/o" &&
  pass "drop: CONTROL: a key the brief brought (not filed at the enqueue) is never ended" || fail "drop brought key (rc=$rc): $(cat "$T/o" "$T/calls.log")"
dr_run DRY_RUN=0 LANE_ISSUE_REASON=''
[[ $rc -ne 0 ]] && ! grep -qE '^(comment|update)\|' "$T/calls.log" && grep -q 'FATAL LANE_ISSUE_REASON must say why the queued row was dropped' "$T/o" &&
  pass "drop: no reason is refused, nothing written" || fail "drop no reason (rc=$rc): $(cat "$T/o")"

echo "spl-lane-issue: $fails failure(s)"
exit "$fails"
