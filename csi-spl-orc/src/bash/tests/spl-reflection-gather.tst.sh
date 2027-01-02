#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_reflection_gather (spec 166 row B8) gathers the last 24 h at
# night and queues one refactor lane whose brief carries the gathered file.
#   1. a fixture repo with one revert in the window (and one before it), a
#      fake CI report with 2 reds in the window (and one before it), 2 owner
#      msg ids, one diss issue in the window: the gathered file lists the
#      revert, both reds and both msg ids, and none of the older ones
#   2. the enqueued brief carries Class: refactor, Kind, Epic: and Spec: lines
#      and the gathered file, and passes the existing enqueue gate (the real
#      do_spl_spawn_enqueue, li_brief_epic_spec on a fixture specs repo): the
#      queue op is called with refactor and claude:reflection-<night>; the
#      ask goes to the hub once; the night is stamped
#   2b. the queued brief is mode 0660, group-readable: written from a 0600
#      mktemp file by plain cp it kept 0600 and the placer could not read it
#      (SPL-5826). Red control: master's cp gives 600
#   3. nothing is written to git: the fixture repo's refs and status, and this
#      checkout's status, are the same before and after
#   4. red control: the same brief without its Spec: line is refused by the
#      existing gate (one FATAL line), no queue op, no stamp
#   5. by day nothing runs: no read, no gathered file, no stamp
#   6. a second tick the same night does nothing
#   7. DRY_RUN=1 (the default): the gathered file and the brief are printed,
#      no ask, no queue op
#   8. not the dispatch holder's box: nothing
#   9. a reader that fails is one "(not read" line; the lane is still queued
#   9b. sections 3, 4 and 5: a reader that fails says why, its last stderr
#      line cut to 200 chars, with the state dir, the home dir and a key
#      path masked (SPL-5469); a reader that failed through do_log (stdout,
#      coloured, no stderr) gives its last stdout line. Red control: master's 2>/dev/null readers print
#      the fixed "(not read: ...)" text, so the three cases fail there
#  10. the lane mix gives no vendor fit for private data: nothing queued, rc 1,
#      no stamp, nothing posted
#  10b. nor is anything posted when the night's date, the gathered file, the
#      stale check, the brief template or the queue's hub fails: rc 1, no
#      post, no queue op. Control: the same run with nothing broken posts
#      nothing and queues the lane (SPL-9733: no topic per night)
#  11. the cron row: manifest row reflection every 15 min after zombie-topics,
#      its script is executable, refuses a worktree, passes REFLECTION_DRY_RUN
#      from lease.conf
#  12. the brief names its discussion on a Discussion: line, the ONE
#      discussion of #reports in cnf env.rhythm.reflection_discussion
#      (SPL-9733; owner HUM-10, t1 1b31d6b1 msg e80d9623), so
#      li_discussion_from_brief never picks a topic of the gathered owner
#      messages (SPL-5646), and nothing is posted: no topic per night. Red
#      on origin/master 838d5659d5: it opened a topic per night (one post)
#      and named that one (commit body)
#  12b. the template's Discussion: line holds no fixed uuid. Red control: the
#      old line back (the owner topic c0b0d572, archived 2026-11-04) renders
#      a brief whose Discussion: is not the night's topic, and the template
#      check names the uuid
#  12c. the discussion is not usable (no key or no full uuid in the cnf, its
#      archive state unread, the hub not answering whether it holds it, gone,
#      archived and not opened again): one FATAL line, rc 1, nothing
#      gathered, no queue op, no stamp, no post, and ONE blocker line to the
#      dispatch holder; a second tick the same night sends none
#  12d. all.env.yaml names the discussion of #reports; the gather names no
#      fixed topic itself
#  12e. on a fake hub that answers like the real one (SPL-9395, SPL-9316): a
#      live discussion is named; an archived one is opened again once
#      (do_spl_topic_archive MODE=unarchive) and named; a gone one is never
#      named and no other is opened. A retry the same night posts nothing and
#      puts the same ask. A second night in the same discussion is queued
#      with its own slug, after a first night that is done, and while the
#      first night's lane is still live (section 8 does not end its issue)
#  13. the owner SQL on a real Postgres (rdb migrations, runtime login): an
#      owner with role admin and a biz_owner are listed; a tester, a developer,
#      an older post, another workspace are not. Red control: the old
#      role = 'owner' join lists nobody (SPL-5460)
#  13b. the generated kinds on the same Postgres (SPL-7311): one owner post of
#      each generated kind (an AI action prompt, a pause card, a mention
#      notice from a card /t/<task> and one from an issue /issues?issue=<KEY>,
#      a loop firing with messages.loop_id, a multicast copy with
#      messages.mc_id) and one typed post, each in its own topic: the SQL
#      marks the six, section 4 lists the typed one alone and prints the
#      five counts. Red controls: master's SELECT (no gen column) lists all
#      seven; the first build's /t/-only mention marker (R7 W1) lists the
#      issue mention as typed
#  14. section 1 counts fail-fast stops apart (SPL-5648): a report with 1 red
#      and 2 "gate fail-fast: stopped" lines in the window lists the red and
#      says "2 stopped by fail-fast, not listed". Red control: master listed 3
#  15. section 3 names who set each diss (SPL-5648): updated_by when the
#      issue's updated_at is its canceled_at (the diss was its last write),
#      "by HUM-10"; a later write leaves the line without "by" and the
#      section says why once. Red control: master named no actor
#  15b. section 3 lists the archived diss issues too (SPL-8476: on 12-17 the
#      diss-only read listed 1 of 29): the read asks --status diss,archived;
#      an archived and a live diss issue in the window are both listed, only
#      the archived one marked " (archived)"; an archived done issue is not
#      listed; a full page still in the window says so. Red control: master's
#      file (--status diss, no mark) fails the read and the mark
#  16. section 7 lists the stalled wip issues (SPL-5825, owner msg 8389d2d8):
#      a wip issue no live lane, no live ask and no master commit of the last
#      72 h names is listed with its title cut to 80 chars and its last commit
#      date or "none"; one named by a live lane (issue_key or branch slug), a
#      queued ask or a commit 1 day old is not; a done ask or a done lane does
#      not count; SPL-70 is not named by SPL-703. Red control: the same issue
#      with its live lane taken out of the lane map is listed. A lane map read
#      LOCAL-ONLY is one "(not read" line and no issue line
#  16b. section 7 reads the whole commit message (b14-01): a wip key named
#      only in a commit body (Refs: SPL-7) inside the 72 h is not stalled,
#      (none); a judge that fails (python3 exits 1) is one "(not read: the
#      judge failed: ...)" line, never an empty section. Red control: master
#      read subjects only and ignored the judge's rc: A listed SPL-7 with
#      "last commit none", B printed nothing
#  16c. section 7 reads the origin review/* branches (SPL-6642): a wip key
#      named only in a review branch commit (not on master) 1 day old is not
#      stalled; one no commit names, and one whose only review commit is 5
#      days old, still are. Red control: the review read emptied (master's
#      judge, REFLECTION_REF only) lists the first. A failed review read is
#      one "(not read" line and no issue line
#  16d. section 7 leaves every wip epic out (SPL-7285, ruling c-001
#      d71a1645): a wip epic with an open todo child and one whose only child
#      is done are not listed and are counted on one "(2 epic(s) left out)"
#      line; a plain wip issue is listed as before. Red control: the judge
#      with its epic lines cut out (master's judge) lists all three
#  17. the brief lists the night's live origin topics (SPL-5829): the
#      topics of section 4 newest first, once each, without the night's own
#      topic, the backlog topic, an archived one, one whose archive state is unread and a
#      relay hash; it binds each proposed row to a Discussion: line of its
#      own, never the backlog alone.
#  17e. the lane's own issue links only the night's own reflection topic,
#      never an origin topic (SPL-7694, owner msg 8eb8b0e9: "the reflection
#      links only its own page, never the topics it read"): the rendered
#      brief names that topic, already open, names origin topics on the page as
#      links only, and asks no origin link. Red control: master's step 0
#      ("Link your own issue to every origin topic above") fails the check.
#      An archive state not read is one (not read line, whatever is listed;
#      REFLECTION_ORIGIN_MAX caps the reads (R7 c-168 W2, N1). The brief's row
#      lines (Topic: and Discussion:) put on a row brief set its issue topic
#      (spl_lane_issue_topic) and lane-map discussion; red control: a
#      Discussion: line alone does not set the issue topic (R7 c-168 W1).
#      Red control: master's template renders none, so a lane on it links
#      only the backlog topic and its push fails commit-links (SPL-5826).
#      A night with no live owner topic is one (none line
#  17g. the reflection lane's own issue is filed on the template's Topic:
#      line (the night's own topic), never on a topic of section 4 (SPL-7826); red
#      control: master's template resolves to a section 4 topic.
#  17h. HUM-10 gets one message card (SPL-9609, owner msg 43cf96c4: "Instead of
#      an ND file, present a simple message card"): the rendered brief asks for
#      the card (title, table, What to remember, checked:), its reply carries
#      no page id, and it never says "linked here once written".
#      Red controls: the card cut out of the template, and the old reply line
#      put back, each fail the check
#  18. section 6 reads the zombie sweep log under SPL_VAR_APP_DIR, as the
#      cron that writes it (r65-01): REFLECTION_ZOMBIE_LOG unset and
#      SPL_VAR_APP_DIR=$T/v gives the summary in $T/v/zombie-topics/cron.log;
#      a tree at <b>/csi/csi-spl gives <b>/../var/csi/csi-spl/...; the
#      override wins over both; no override and no tree (SPL_RUN_PATHS_TOP=)
#      is one "(not read: ...)" line naming REFLECTION_ZOMBIE_LOG. Red
#      control: master read a literal box path, so $T/v was never read
#  19. the brief fits the lane's start budget on a busy night (SPL-6633;
#      2026-11-26: 380 owner messages, a 76870 B brief, the start refused):
#      seed (a 10180 B fixture, that night's seed) + brief through
#      brief-token-estimate.sh at its default budget:
#        quiet night (the fixture above)    pasted as before, byte for byte   rc 0
#        400 owner msgs in 60 topics        section 4 grouped per topic       rc 0
#        400 msgs in 400 topics + 60 reds   grouped, then each section capped rc 0
#      the gathered file stays whole in every case. Red control: the old
#      paste-all (REFLECTION_BRIEF_GATHER_BYTES past the file) on both busy
#      fixtures: rc 3, the FATAL line of that night
#  20. section 2 counts a commit as a revert by its SUBJECT only (SPL-6639):
#      a fixture repo with one real revert and one feat commit whose body has
#      a "Reverted: postgres PASS" line lists exactly the revert. Red control:
#      master's git log --grep='^Revert' (any message line) lists both
#  20b. section 2 prints the commit time in UTC with a Z (SPL-8811): a revert
#      committed at 13:30+02:00 is listed at 11:30:00Z. Red control: the old
#      %cI prints 13:30:00+02:00 (and UTC itself as +00:00 on git 2.39.5, Z
#      on 2.56.1, so cases 20 and 22 were red on one box and green in CI)
#  21. section 4 lists only the posts the owner typed (SPL-7311; 2026-12-03:
#      127 of 227 owner posts generated, 9 of 18 origin topics held only
#      those): one row of each generated kind and one typed row, six
#      topics: the typed row alone is listed and is the one origin topic;
#      one count line per generated kind. Red control: the old SQL's three
#      columns list all six and make all six origin topics
#  22. section 2 lists a conventional revert too (SPL-7897): a fixture repo
#      with a Revert "x" commit, a revert(wui, SPL-1): x commit and a feat
#      whose body has a "Reverted:" line lists exactly the first two. Red
#      control: master's awk '$4 ~ /^Revert/' lists only the first
#  23. section 8 (SPL-8745): earlier nights' reflection issues still wip
#      with no live lane are ended diss "no reflection page reported": a
#      store of 8 wip issues (2 stale, one named by a live lane's branch slug,
#      one by a live lane's issue_key, one by a live ask, tonight's, a plain
#      one, an epic). DRY_RUN=1 names the 2 and writes nothing; DRY_RUN=0
#      comments then sets diss on exactly the 2; an unread lane map ends
#      nothing; two gathers at once end each once (the flock). Red controls:
#      the same two gathers without the flock comment SPL-7977 twice;
#      origin/master's gather (no section 8) ends none (commit body)
#  24. section 1 lists the failed and timed-out master runs of every other
#      workflow too (SPL-9831), on a stubbed gh whose --jq runs for real: a
#      scheduled one with its red row (a cancelled run with no timeout neither
#      counts nor ends it, a timed-out one counts, a green one ends it), a push
#      one, one that timed out (GitHub concludes it cancelled); not the gate's
#      own, a superseded run's, a pull request's or one at the window's end.
#      24b. no such run: (none). 24c. a run list, a run's jobs, a cancelled
#      run's jobs or the row's history not read says so with gh's reason. 24d.
#      100 scheduled runs and no green: "at least". Red control:
#      origin/master's gather lists none of them (commit body)
#  25. section 1 reads every gate run of the window (SPL-10232): the real
#      do_report_ci_gate on a stubbed gh that honours --limit and --created;
#      120 runs, a failed one among the oldest 20 is listed. 25b. 0 runs:
#      (none). 25c. exactly 100: no cap line. 25d. 1000 runs, the cap: it says
#      from when on it read. 25e. a run list or a failed run's jobs not read
#      says so, never (none). Red control: origin/master's gather asks for the
#      newest 100 and lists no red (commit body)
#  26. SPL-10288: the cost of this file, counted, never timed: a run loads only
#      the run files of IN_ORC_RUN (each one not needed makes the shell and all
#      its forks slower); no run called an action function that set lacks; the
#      throwaway Postgres does not sync to disk
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# the run files the gather and the real enqueue call (an xtrace of every case,
# SPL-10288), and those a declare -F on their way asks for. Case 26 names a
# function that is called but not loaded; one behind a declare -F it cannot see
export IN_ORC_RUN="spl-reflection-gather spl-zombie-topics spl-rhythm-phase spl-owner-digest-post spl-lane-issue
  spl-lane-issue-enqueue spl-lane-map spl-lane-mix spl-brief-header-check spl-asks-open spl-asks-tick spl-spawn-enqueue
  spl-spawn-queue spl-spawn-queue-issue spl-spawn-links spl-spawn-place spl-spawn-placed spl-spawn-after
  spl-spawn-claim spl-spawn-brief-fetch spl-work-windows"
NIGHT_NOW=2026-01-15T19:30Z
NIGHT=2026-01-15
SLUG="reflection-$NIGHT"
TPL="$PROJ_ROOT/src/bash/features/dispatch/brief-reflection.tpl.md"

mkdir -p "$T/spool/dispatch" "$T/bin"
echo "c-002@box-a 1793464017" >"$T/spool/dispatch/lease"
printf 'LEASE_ORCH=c-001\nLEASE_ENV=dev\nLEASE_TENANT=t1\n' >"$T/spool/dispatch/lease.conf"
printf '#!/bin/bash\necho "mix kind=$LANE_MIX_KIND sensitive=$LANE_MIX_SENSITIVE" >>"%s/mix.log"\necho "pick=${PICK:-claude}"\n' "$T" >"$T/bin/mix"
chmod +x "$T/bin/mix"

# The fixture repo: a bare origin, a clone with the spec folder and four
# commits, two of them reverts (one before the window, one in it).
R="$T/repo"
g() { git -C "$R" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
at() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" g commit -q --allow-empty -m "$2"; }
git init -q --bare "$T/origin.git" && git init -q -b master "$R"
mkdir -p "$R/csi-spl-doc/specs/166-orchestrator-daily-rhythm"
echo "# Spec 166" >"$R/csi-spl-doc/specs/166-orchestrator-daily-rhythm/spec.md"
g add -A && GIT_AUTHOR_DATE=2026-01-13T10:00:00Z GIT_COMMITTER_DATE=2026-01-13T10:00:00Z g commit -q -m "feat: base"
at 2026-01-10T10:00:00Z 'fix(y, SPL-703): older than 72 h'
at 2026-01-14T10:00:00Z 'feat(z, SPL-704): one day old'
at 2026-01-13T12:00:00Z 'Revert "feat(old): before the window"'
at 2026-01-15T08:00:00Z 'feat(x): a thing'
at 2026-01-15T09:00:00Z 'Revert "feat(x): a thing"'
g remote add origin "$T/origin.git" && g push -q origin master 2>/dev/null
OLD_REV="$(g rev-parse --short 'HEAD~2')"; NEW_REV="$(g rev-parse --short HEAD)"

cat >"$T/ci.txt" <<'EOF'
== 10_ci-quality.yml on master -- last 100 run(s), 2026-01-09T00:00:00Z .. 2026-01-15T18:00:00Z
== failed runs, newest first
   9001  2026-01-15T10:00:00Z  abc1234  wui-e2e  || FAIL: a shard
   9000  2026-01-15T09:00:00Z  abc1230  iac-suite
   8000  2026-01-10T09:00:00Z  abc0000  old-job
== first red per JOB, over the 3 failed run(s)
      1 wui-e2e
EOF
M1=11111111-0000-4000-8000-000000000001
M2=22222222-0000-4000-8000-000000000002
printf '%s\tt-aaaa\t2026-01-15T07:00:00Z\n%s\tt-bbbb\t2026-01-15T11:00:00Z\n' "$M1" "$M2" >"$T/owner.tsv"
cat >"$T/diss.json" <<'EOF'
{"op": "list", "result": {"issues": [
 {"key": "SPL-902", "title": "set by the owner", "status": "diss", "canceled_at": "2026-01-15T13:00:00Z", "updated_at": "2026-01-15T13:00:00Z", "updated_by": "HUM-10"},
 {"key": "SPL-901", "title": "a lane dropped by its gate", "status": "diss", "canceled_at": "2026-01-15T12:00:00.5Z", "updated_at": "2026-01-15T12:00:01Z", "updated_by": "c-002"},
 {"key": "SPL-800", "title": "an old one", "status": "diss", "canceled_at": "2026-01-10T12:00:00Z", "updated_at": "2026-01-10T12:00:00Z"}]}}
EOF
DISC=33333333-0000-4000-8000-000000000003
NEWT=34343434-0000-4000-8000-000000000034
printf 'env:\n  rhythm:\n    reflection_discussion: %s\n' "$DISC" >"$T/cnf.yaml"
printf '#!/bin/bash\necho "send $*" >>"%s/calls.log"\n' "$T" >"$T/bin/send"
printf '#!/bin/bash\necho "{\\"lanes\\": []}"\n' >"$T/bin/live"
chmod +x "$T/bin/send" "$T/bin/live"
echo '{"topics": [], "next": null}' >"$T/topics.json"
LONG_TITLE="stalled: $(printf 'x%.0s' {1..100})"
cat >"$T/wip.json" <<EOF
{"op": "list", "result": {"issues": [
 {"key": "SPL-701", "title": "$LONG_TITLE", "status": "wip"},
 {"key": "SPL-703", "title": "its last commit is 5 days old", "status": "wip"},
 {"key": "SPL-704", "title": "a commit 1 day old", "status": "wip"},
 {"key": "SPL-705", "title": "a live lane carries it", "status": "wip"},
 {"key": "SPL-706", "title": "a live lane's branch slug names it", "status": "wip"},
 {"key": "SPL-707", "title": "a queued ask names it", "status": "wip"},
 {"key": "SPL-708", "title": "only a done ask names it", "status": "wip"},
 {"key": "SPL-709", "title": "only a done lane carries it", "status": "wip"},
 {"key": "SPL-70", "title": "a shorter key", "status": "wip"}]}}
EOF
LANE_705='{"agent_id": "c-9", "agent_box": "box-a", "branch": "c-9-x", "scope": "a lane", "issue_key": "SPL-705", "state": "live"}'
cat >"$T/lanes.json" <<EOF
{"hub": "ok", "lanes": [$LANE_705,
 {"agent_id": "c-8", "agent_box": "box-b", "branch": "c-8-c002-spl706-fix", "scope": "x", "issue_key": "", "state": "live"},
 {"agent_id": "c-7", "agent_box": "box-a", "branch": "c-7-y", "scope": "y", "issue_key": "SPL-709", "state": "done"}]}
EOF
cat >"$T/asks.json" <<'EOF'
{"hub": "ok", "asks": [
 {"ask_id": "a1", "state": "queued", "summary": "QUEUE: SPL-707 a follow-up", "topic": "dispatch-x", "placement": "claude:x"},
 {"ask_id": "a2", "state": "done", "summary": "SPL-708 placed long ago", "topic": "dispatch-y", "placement": "claude:y"}]}
EOF
echo "2026-01-15T19:01:00Z OK zombie sweep, night of 2026-01-15 (DRY_RUN=1, cap 500, idle 7 d): 3 candidate(s); would archive 1" >"$T/zombie.log"

# gh, a stub: a read answers from $T/gh/<runs-<status>|jobs-<run>|ann-<job>|
# hist-<workflow>>.json through the caller's own --jq; an unknown list is empty,
# and a url that matches $GH_FAIL fails as gh does.
mkdir -p "$T/stub" "$T/gh"
cat >"$T/stub/gh" <<'EOF'
#!/bin/bash
url="$2"; shift 2; q=.
while (($#)); do [[ "$1" != --jq ]] || { q="$2"; shift; }; shift; done
echo "$url" >>"$T/gh.log"
[[ -z "${GH_FAIL:-}" || ! "$url" =~ $GH_FAIL ]] || { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
case "$url" in
  *"/actions/runs?branch=master&status="*) f="${url#*status=}"; f="runs-${f%%&*}" ;;
  */actions/runs/*/jobs*) f="${url#*/actions/runs/}"; f="jobs-${f%%/*}" ;;
  */check-runs/*/annotations) f="${url#*/check-runs/}"; f="ann-${f%%/*}" ;;
  */actions/workflows/*"/runs?branch=master&event=schedule&"*) f="${url#*/workflows/}"; f="hist-${f%%/*}" ;;
  *) echo "gh stub: $url" >&2; exit 1 ;;
esac
d='{"workflow_runs": [], "jobs": []}'; [[ "$f" != ann-* ]] || d='[]'
if [[ -f "$T/gh/$f.json" ]]; then cat "$T/gh/$f.json"; else echo "$d"; fi | jq -r "$q"
EOF
chmod +x "$T/stub/gh"

# The hub and the readers, replaced (SNIPPET of in_orc): calls land in
# $T/calls.log. The real do_spl_spawn_enqueue and its gate run.
STUBS='
command_not_found_handle() { [[ "$1" != *spl_* ]] || echo "$1" >>"$T/missing"; echo "$1: command not found" >&2; return 127; }
spl_reflection_ci_report() { [[ "${CI_FAIL:-0}" == 1 ]] && { echo "gh: no token"; return 1; }; echo ci >>"$T/reads"; cat "$T/ci.txt"; }
spl_reflection_owner_msgs() { [[ "${OWNER_FAIL:-0}" == 1 ]] && { printf "psql: a first line\npsql: error: %0250d\n" 0 >&2; return 1; }; cat "$T/owner.tsv"; }
spl_reflection_ended_read() { [[ "${ENDED_FAIL:-0}" == 2 ]] && { printf "\033[0;31m 💣 [FATAL] no desk for c-002 on box-a\033[0m\n"; return 1; }
  [[ "${ENDED_FAIL:-0}" == 1 ]] && { echo "FATAL desk: cannot read $HOME/.gcp/.csi/key-csi-spl-dev.json: permission denied" >&2; return 1; }; cat "$T/diss.json"; }
spl_reflection_share_line() { [[ "${SHARE_FAIL:-0}" == 1 ]] && { echo "spool: no queue db under $SPL_STATE_DIR/spawn-q in $HOME" >&2; return 1; }; echo "share of 4 known live lanes: refactor 1 25%; phase night"; }
spl_reflection_wip_read() { cat "$T/wip.json"; }
spl_reflection_lanes_read() { cat "${LANES_JSON:-$T/lanes.json}"; }
spl_reflection_asks_read() { cat "$T/asks.json"; }
spl_spawn_q_init() { LANE_FLEET=main LANE_MODE=hub ASKS_BOX=box-a; }
spl_asks_hub() { echo "hub $*" >>"$STUB_LOG"; local op="$1" d="" i="" r="orch" f="" b="" t="" all=0 k="" v=""
  shift
  for v in "$@"; do
    case "$k" in --id) i="$v";; --discussion) d="$v";; --role) r="$v";; --from) f="$v";; --by) b="$v";; --topic) t="$v";; esac
    [[ "$v" == --all ]] && all=1; k="$v"
  done
  ( flock 9
    local db="$T/hub-asks.json" row created=false
    [[ -s "$db" ]] || echo "{}" >"$db"
    case "$op" in
      list)
        [[ "${HUB_LIST_FAIL:-0}" == 1 ]] && { echo "hub: 503" >&2; exit 1; }
        jq -c --arg r "$r" --argjson all "$all" "{asks: [.[] | select((\$r == \"\" or .role == \$r) and (\$all == 1 or .state == \"open\" or .state == \"acked\" or .state == \"queued\"))]}" "$db" ;;
      put)
        [[ "${HUB_PUT_FAIL:-0}" == 1 ]] && { echo "hub: 503" >&2; exit 1; }
        [[ "${HUB_PUT_BAD:-0}" == 1 ]] && { echo "not json"; exit 0; }
        if jq -e --arg i "$i" "has(\$i)" "$db" >/dev/null 2>&1; then
          row="$(jq -c --arg i "$i" --arg age "${CLAIM_AGE:-}" ".[\$i] | if \$age != \"\" then .age_s = (\$age | tonumber) else . end" "$db")"
        else
          created=true
          row="$(jq -nc --arg i "$i" --arg r "$r" --arg f "$f" --arg t "$t" --arg d "$d" \
            "{ask_id: \$i, role: \$r, from: \$f, topic: \$t, discussion: \$d, state: \"open\", closed_by: \"\", age_s: 0, enqueued_at: \"\"}")"
          jq -c --arg i "$i" --argjson row "$row" ".[\$i] = \$row" "$db" >"$db.$$" && mv "$db.$$" "$db"
        fi
        jq -nc --argjson c "$created" --argjson row "$row" "{created: \$c, asks: [\$row]}" | tee "$T/ask.json" ;;
      done)
        jq -c --arg i "$i" --arg b "$b" "if has(\$i) then .[\$i].state = \"done\" | .[\$i].closed_by = \$b else . end" "$db" >"$db.$$" && mv "$db.$$" "$db"
        jq -nc --arg i "$i" --argjson r "$(cat "$db")" "{asks: (if \$r[\$i] then [\$r[\$i]] else [] end)}" ;;
    esac
  ) 9>"$T/hub.lock"; }
spl_asks_discussion_ok() { :; }
spl_asks_by() { echo c-001@box-a; }
spl_asks_holder() { echo c-001@box-a; }
spl_spawn_place_dispatch() { echo c-002@box-a; }
spl_spawn_q_resolve() { echo "$ASK_ID"; }
spl_spawn_q_op() { echo "qop $*" >>"$STUB_LOG"
  if [[ "$1" == queue && -s "$T/hub-asks.json" ]]; then
    ( flock 9; jq -c --arg i "$2" "if has(\$i) then .[\$i].state = \"queued\" | .[\$i].enqueued_at = \"2026-01-15T19:30:01Z\" else . end" "$T/hub-asks.json" >"$T/hub-asks.json.$$" && mv "$T/hub-asks.json.$$" "$T/hub-asks.json" ) 9>"$T/hub.lock"
  fi
  echo "{\"position\": 1, \"queue_len\": 1, \"summary\": \"x\"}"; }
spl_spawn_q_reply() { :; }
do_spl_topic_list() { echo "topics $CHANNEL as $DESK_AGENT dry=$DRY_RUN" >>"$STUB_LOG"; [[ "${TOPICS_FAIL:-0}" != 1 ]] || { do_log "FATAL no desk for $DESK_AGENT"; return 1; }; cat "$T/topics.json"; }
do_spl_desk_post() { echo "post $DESK_CHANNEL as $DESK_AGENT dry=$DRY_RUN $DESK_BODY" >>"$STUB_LOG"; echo "{\"send\": {\"task_id\": \"$NEWT\"}}"; }
do_spl_topic_archive() { echo "unarchive $TOPIC mode=$MODE as $DESK_AGENT dry=$DRY_RUN" >>"$STUB_LOG"
  [[ "${UNARCH_FAIL:-0}" != 1 ]] || { do_log "FATAL unarchive $TOPIC as $DESK_AGENT: not_allowed"; return 1; }
: >"$T/unarchived.$TOPIC"; echo "{\"mode\": \"$MODE\", \"archive\": {\"task_id\": \"$TOPIC\", \"archived\": false}}"; }
eval "${BREAK:-:}"
do_spl_reflection_gather'

# run NOW [VAR=value]...: the action, output in $T/out, rc in $rc.
run() {
  local now="$1"; shift
  SNIPPET="$STUBS" in_orc T="$T" DISC="$DISC" NEWT="$NEWT" RHYTHM_NOW="$now" SPOOL_ROOT="$T/spool" SPOOL_BOX_TAG=box-a \
    REFLECTION_CNF="$T/cnf.yaml" REFLECTION_SEND="$T/bin/send" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/live" \
    REFLECTION_STATE="$T/stamp" REFLECTION_DIR="$T/spool/dispatch/reflection" SPAWN_PLACE_BRIEF_DIR="$T/briefs" \
    REFLECTION_REPO="$R" REFLECTION_ZOMBIE_LOG="$T/zombie.log" REFLECTION_MIX_CMD="$T/bin/mix" \
    LI_SPEC_REPO="$R" LI_SPEC_FETCH_TIMEOUT=5 ENV= TENANT_ID= DESK_AGENT= "$@" >"$T/out" 2>&1
  rc=$?
}
reset() { rm -rf "$T/stamp" "$T/reads" "$T/briefs" "$T/spool/dispatch/reflection" "$T/ask.json" "$T/hub-asks.json"; : >"$T/calls.log"; }
snap() { { git -C "$R" for-each-ref --format='%(refname) %(objectname)'; git -C "$R" status --porcelain; git -C "$APP_ROOT" status --porcelain; } 2>&1; }
GF="$T/spool/dispatch/reflection/$NIGHT.md"

# --- 1-3. at night: the gathered file, the enqueue through the gate, no git write ---
reset; BEFORE="$(snap)"
run "$NIGHT_NOW" DRY_RUN=0
[[ $rc == 0 ]] && pass "1. at night the action runs (rc 0)" || fail "1. rc=$rc: $(cat "$T/out")"
grep -q "^- $NEW_REV .*Revert \"feat(x): a thing\"" "$GF" 2>/dev/null && ! grep -q "$OLD_REV" "$GF" &&
  pass "1. the gathered file lists the revert in the window, not the one before it" || fail "1. reverts: $(cat "$GF" 2>/dev/null)"
grep -q '^- run 9001  2026-01-15T10:00:00Z  abc1234  wui-e2e  || FAIL: a shard$' "$GF" && grep -q '^- run 9000 .* iac-suite$' "$GF" && ! grep -q old-job "$GF" &&
  pass "1. it lists both CI reds in the window, not the older one" || fail "1. reds: $(cat "$GF" 2>/dev/null)"
grep -q "^- msg $M1, topic t-aaaa" "$GF" && grep -q "^- msg $M2, topic t-bbbb" "$GF" &&
  pass "1. it lists the window's owner msg ids" || fail "1. owner ids: $(cat "$GF" 2>/dev/null)"
grep -q '^- SPL-901 ended diss 2026-01-15T12:00:00Z: a lane dropped by its gate$' "$GF" && ! grep -q SPL-800 "$GF" &&
  grep -q 'phase night' "$GF" && grep -q 'OK zombie sweep, night of 2026-01-15' "$GF" &&
  pass "1. it lists the diss lane in the window, the share line and the zombie summary" || fail "1. rest: $(cat "$GF" 2>/dev/null)"
B="$T/briefs/$SLUG.md"
grep -qx 'Class: refactor' "$B" 2>/dev/null && grep -qx 'Kind: specs_and_docs' "$B" && grep -qx 'Epic: SPL-2129' "$B" &&
  grep -qx 'Spec: csi-spl-doc/specs/166-orchestrator-daily-rhythm' "$B" && grep -q "msg $M1" "$B" && ! grep -q '{GATHER}\|{NIGHT}' "$B" &&
  pass "2. the brief carries Class: refactor, Kind, Epic: and Spec: lines and the gathered file" || fail "2. brief: $(cat "$B" 2>/dev/null)"
[[ "$(stat -c %a "$B" 2>/dev/null)" == 660 ]] &&
  pass "2b. the queued brief is group-readable, mode 0660 (the placer runs as another user)" || fail "2b. brief mode: $(stat -c %a "$B" 2>/dev/null)"
grep -q "^qop queue .* c-001@box-a  claude:$SLUG refactor" "$T/calls.log" &&
  pass "2. it passes the enqueue gate: the queue op takes refactor, claude:$SLUG" || fail "2. qop: $(cat "$T/calls.log") $(cat "$T/out")"
[[ "$(grep -c '^hub put .*--topic '"$SLUG" "$T/calls.log")" == 1 ]] && grep -qx 'mix kind=specs_and_docs sensitive=1' "$T/mix.log" &&
  pass "2. one ask put on the hub, topic $SLUG; the vendor asked as specs_and_docs on private data" || fail "2. hub: $(cat "$T/calls.log")"
[[ "$(jq -r '.asks[0].discussion' "$T/ask.json" 2>/dev/null)" == "$DISC" ]] &&
  pass "2c. the ask's hub row carries the reflection's discussion (SPL-9316)" || fail "2c. row: $(cat "$T/ask.json" 2>/dev/null)"
# --- 12. the brief's discussion is the cnf's one discussion of #reports -----------
LIB="$PROJ_ROOT/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"
disc_of() { bash -c 'do_log() { :; }; . "$1"; li_discussion_from_brief "$2"' _ "$LIB" "$1" 2>/dev/null; }
got="$(disc_of "$B")"
[[ "$got" == "$DISC" ]] && grep -qx "Discussion: $DISC" "$B" && grep -qx "Topic: $DISC" "$B" &&
  ! grep -q '^post \|^topics \|^unarchive \|^send ' "$T/calls.log" &&
  pass "12. the brief's discussion is the one discussion of #reports from the cnf; nothing posted, no topic opened (SPL-9733)" ||
  fail "12. discussion: '$got' $(grep '^post\|^topics\|^unarchive\|^send' "$T/calls.log")"
[[ "$(cat "$T/stamp" 2>/dev/null)" == "$NIGHT" ]] && pass "2. the night is stamped $NIGHT" || fail "2. stamp: $(cat "$T/stamp" 2>/dev/null)"
[[ "$(snap)" == "$BEFORE" ]] && pass "3. nothing is written to git (fixture refs and status, this checkout's status)" ||
  fail "3. git changed: $(diff <(echo "$BEFORE") <(snap))"

# --- 12b. no fixed uuid on the template's Discussion: line; red control: the old line
fixed_disc() { grep -oE '^Discussion: .*[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' "$1"; }
[[ -z "$(fixed_disc "$TPL")" ]] && grep -qx 'Discussion: {DISCUSSION}' "$TPL" &&
  pass "12b. the template's Discussion: line is {DISCUSSION}, no fixed topic uuid" || fail "12b. template: $(fixed_disc "$TPL")"
reset; sed 's/^Discussion: .*/Discussion: c0b0d572-c575-4849-8792-4c3ce4d170f2/' "$TPL" >"$T/old.tpl.md"
run "$NIGHT_NOW" DRY_RUN=0 REFLECTION_TPL="$T/old.tpl.md"
got="$(disc_of "$T/briefs/$SLUG.md")"
[[ "$got" != "$DISC" && -n "$(fixed_disc "$T/old.tpl.md")" ]] &&
  pass "12b. red control: the old Discussion: line renders '$got', not the night's topic, and the template check names it" ||
  fail "12b. red control did not go red: '$got'"

# --- 12c. the discussion is not usable: one FATAL line, one line to the holder ----
# hub_fake: answers as the real hub does (SPL-9395, SPL-9316): any full uuid
# back as its topic; an 8-hex prefix names $DISC or $OLD, nothing else; $OLD
# is archived until the do_spl_topic_archive stub opens it again; HUB_DOWN=1
# answers nothing readable.
GONE=99999999-0000-4000-8000-000000000009
OLD=aaaaaaaa-0000-4000-8000-00000000000a
cat >"$T/bin/hub" <<EOF2
#!/bin/bash
echo "\$1" >>"$T/hub.log"
[[ "\${HUB_DOWN:-0}" != 1 ]] || { echo 'hub: 503'; exit 1; }
case "\$1" in
  $OLD) [[ -e "$T/unarchived.$OLD" ]] && echo '{"lanes": [], "topic": "$OLD"}' || echo '{"lanes": [], "topic": "$OLD", "topic_archived_at": "2026-01-14T00:00:00Z"}' ;;
  ${DISC:0:8}) echo '{"lanes": [], "topic": "$DISC"}' ;;
  ${OLD:0:8}) echo '{"lanes": [], "topic": "$OLD"}' ;;
  ????????) echo '{"lanes": []}' ;;
  *) echo "{\"lanes\": [], \"topic\": \"\$1\"}" ;;
esac
EOF2
printf '#!/bin/bash\n[[ "${TAIL_DOWN:-0}" != 1 ]] || { echo "dial: refused"; exit 1; }\necho "spool: no messages visible for %%s" "$1"; exit 1\n' >"$T/bin/tail"
chmod +x "$T/bin/hub" "$T/bin/tail"
cnf_id() { printf 'env:\n  rhythm:\n    reflection_discussion: %s\n' "$1" >"$T/cnf.yaml"; }
# night_row [VAR=value]...: tonight's row on the fake hub; the brief's discussion in $got.
night_row() { : >"$T/calls.log"; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/hub" SPAWN_LINKS_TAIL_CMD="$T/bin/tail" "$@"
  got="$(disc_of "$T/briefs/$SLUG.md")"; posts="$(grep -c '^post \|^topics ' "$T/calls.log")"; }
for c in "-|no full uuid: ..)" "1b31d6b1|no full uuid: .1b31d6b1.)" "$DISC HUB_DOWN=1|its archive state was not read" \
  "$GONE TAIL_DOWN=1|the hub did not answer whether it holds it" "$GONE|the hub holds no message of it" \
  "$OLD UNARCH_FAIL=1|archived at 2026-01-14T00:00:00Z, and not opened again: FATAL unarchive"; do
  set -- ${c%%|*}; id="$1"; shift; reset; cnf_id "${id#-}"; [[ "$id" != - ]] || printf 'env:\n  rhythm: {}\n' >"$T/cnf.yaml"
  night_row "$@"
  [[ $rc != 0 && ! -e "$T/stamp" && ! -e "$T/briefs/$SLUG.md" && ! -e "$GF" && "$posts" == 0 ]] && ! grep -q '^qop\|^hub' "$T/calls.log" &&
    [[ "$(grep -c 'FATAL reflection' "$T/out")" == 1 && "$(grep -c '^send ' "$T/calls.log")" == 1 ]] && grep -q "FATAL reflection: .*${c#*|}" "$T/out" &&
    grep -q "no discussion for the night of $NIGHT" "$T/out" && grep -q "^send --from c-001 --to c-002@box-a --kind blocker --task dispatch-reflection-$NIGHT --body BLOCKED BY the reflection discussion .* IN #reports, BECAUSE " "$T/calls.log" &&
    pass "12c. ${c%%|*}: one FATAL line, one blocker line to the holder, nothing gathered or queued, no post" ||
    fail "12c. ${c%%|*}: rc=$rc posts=$posts $(cat "$T/calls.log") $(grep -v '^OK' "$T/out" | tail -3)"
  : >"$T/calls.log"; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/hub" SPAWN_LINKS_TAIL_CMD="$T/bin/tail" "$@"
  [[ $rc != 0 ]] && ! grep -q '^send ' "$T/calls.log" &&
    pass "12c. ${c%%|*}: the next tick of the night tells the holder nothing again" || fail "12c. ${c%%|*}: second send $(cat "$T/calls.log")"
  rm -f "$T/spool/dispatch/reflection/.discussion-told.$NIGHT"
done
cnf_id "$DISC"
# --- 12d. the cnf names the discussion of #reports; the gather names none itself --
[[ "$(yq -r '.env.rhythm.reflection_discussion' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" == 1b31d6b1-4303-4834-a417-9e3eb43c60ef ]] &&
  ! grep -qE '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' "$PROJ_ROOT/src/bash/run/spl-reflection-gather.func.sh" &&
  pass "12d. all.env.yaml names the discussion of #reports; the gather names no fixed topic itself" || fail "12d. cnf or gather"
# --- 12e. live, archived (opened again), retry, the next nights -------------------
reset; night_row
[[ $rc == 0 && "$got" == "$DISC" && "$posts" == 0 ]] && grep -q '^qop queue ' "$T/calls.log" && ! grep -q '^unarchive \|^send ' "$T/calls.log" &&
  pass "12e. a live discussion is named, nothing posted or reopened" || fail "12e. live: rc=$rc '$got' posts=$posts $(cat "$T/calls.log")"
reset; rm -f "$T"/unarchived.*; cnf_id "$OLD"; night_row
[[ $rc == 0 && "$got" == "$OLD" && "$posts" == 0 && "$(grep -c "^unarchive $OLD mode=unarchive as c-002 dry=0" "$T/calls.log")" == 1 ]] &&
  grep -q '^qop queue ' "$T/calls.log" && ! grep -q '^send ' "$T/calls.log" && grep -q "OK reflection: the discussion $OLD of #reports was archived at 2026-01-14T00:00:00Z: opened again as c-002" "$T/out" &&
  pass "12e. an archived discussion is opened again once and named" || fail "12e. archived: rc=$rc '$got' posts=$posts $(cat "$T/calls.log") $(tail -3 "$T/out")"
cnf_id "$DISC"
reset; night_row; id1="$(sed -n 's/^hub put .*--id \([0-9a-f-]*\).*--role orch .*/\1/p' "$T/calls.log")"
reset; night_row BREAK='spl_reflection_gather_md() { return 1; }'
rm -f "$T/stamp"; CLAIM_AGE=3600 night_row; id2="$(sed -n 's/^hub put .*--id \([0-9a-f-]*\).*--role orch .*/\1/p' "$T/calls.log")"
[[ $rc == 0 && "$got" == "$DISC" && "$posts" == 0 && -n "$id1" && "$id1" == "$id2" ]] &&
  pass "12e. a retry the same night posts nothing and puts the same ask (${id1:0:8})" || fail "12e. retry: rc=$rc '$got' posts=$posts '$id1' '$id2'"
NIGHT2=2026-01-16
night2() { : >"$T/calls.log"; rm -f "$T/stamp"; run 2026-01-16T19:30Z DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/hub" SPAWN_LINKS_TAIL_CMD="$T/bin/tail" "$@"
  got="$(disc_of "$T/briefs/reflection-$NIGHT2.md")"; posts="$(grep -c '^post \|^topics ' "$T/calls.log")"; }
jq -c --arg d "$DISC" '.lanes += [{agent_id: "c-6", agent_box: "box-a", branch: "c-6-reflection-2026-01-15", scope: "reflection", issue_key: "SPL-950", topic: $d, state: "done"}]' "$T/lanes.json" >"$T/lanes-done.json"
night2 LANES_JSON="$T/lanes-done.json"
[[ $rc == 0 && "$got" == "$DISC" && "$posts" == 0 && "$(cat "$T/stamp")" == "$NIGHT2" ]] && grep -q "^qop queue .* claude:reflection-$NIGHT2 refactor" "$T/calls.log" &&
  pass "12e. the next night, the first one done, is queued in the same discussion as reflection-$NIGHT2" || fail "12e. night 2: rc=$rc '$got' posts=$posts $(cat "$T/calls.log") $(tail -3 "$T/out")"
rm -f "$T/hub-asks.json"
jq -c '.result.issues += [{key: "SPL-950", title: "the night'"'"'s reflection, night of 2026-01-15 (refactor)", status: "wip"}]' "$T/wip.json" >"$T/wip.keep2" && cp "$T/wip.json" "$T/wip.orig" && cp "$T/wip.keep2" "$T/wip.json"
jq -c '.lanes |= map(if .issue_key == "SPL-950" then .state = "live" else . end)' "$T/lanes-done.json" >"$T/lanes-live.json"
night2 LANES_JSON="$T/lanes-live.json"
[[ $rc == 0 && "$got" == "$DISC" ]] && grep -q "^qop queue .* claude:reflection-$NIGHT2 refactor" "$T/calls.log" &&
  ! grep -q 'SPL-950' <(sed -n '/^## 8\./,$p' "$T/spool/dispatch/reflection/$NIGHT2.md") &&
  pass "12e. the next night is queued while the first night's lane is live in the same discussion; section 8 leaves its issue" ||
  fail "12e. night 2 beside a live lane: rc=$rc '$got' $(grep '^qop' "$T/calls.log") $(sed -n '/^## 8\./,$p' "$T/spool/dispatch/reflection/$NIGHT2.md")"
cp "$T/wip.orig" "$T/wip.json"
echo '{"topics": [], "next": null}' >"$T/topics.json"

# --- 4. red control: the brief without its Spec: line is refused by the gate -------
reset; grep -v '^Spec:' "$TPL" >"$T/nospec.tpl.md"
run "$NIGHT_NOW" DRY_RUN=0 REFLECTION_TPL="$T/nospec.tpl.md"
[[ $rc != 0 ]] && ! grep -q '^qop' "$T/calls.log" && grep -q 'FATAL ask not queued: no issue without an epic and a git spec .*no spec folder named' "$T/out" &&
  [[ ! -e "$T/stamp" ]] && pass "4. red control: the same brief without Spec: is refused by the existing gate, no queue op, no stamp" ||
  fail "4. red: rc=$rc $(cat "$T/calls.log") $(cat "$T/out")"

# --- 5. by day nothing runs ---------------------------------------------------------
reset; run 2026-01-15T12:00Z DRY_RUN=0
[[ $rc == 0 && ! -e "$T/reads" && ! -e "$GF" && ! -e "$T/stamp" ]] && grep -q 'phase day: the reflection runs at night only' "$T/out" &&
  pass "5. by day: no read, no gathered file, no stamp" || fail "5. day: rc=$rc $(cat "$T/out")"

# --- 6. a second tick the same night ------------------------------------------------
reset; run "$NIGHT_NOW" DRY_RUN=0; rm -f "$T/reads"; : >"$T/calls.log"
run 2026-01-16T05:30Z DRY_RUN=0
[[ $rc == 0 && ! -e "$T/reads" ]] && ! grep -q '^qop' "$T/calls.log" && grep -q "already ran in the night of $NIGHT" "$T/out" &&
  pass "6. 06:30 CET the next morning is the same night: nothing" || fail "6. second tick: $(cat "$T/out")"

# --- 7. DRY_RUN=1 -------------------------------------------------------------------
# one dirname for each run file that sources a neighbour: counted here, judged in 26
mkdir "$T/count"; printf '#!/bin/sh\necho x >>"%s"\nexec "%s" "$@"\n' "$T/dirnames" "$(command -v dirname)" >"$T/count/dirname"; chmod +x "$T/count/dirname"
reset; PATH="$T/count:$PATH" run "$NIGHT_NOW"; dirnames="$(wc -l <"$T/dirnames")"
[[ $rc == 0 && -s "$GF" ]] && ! grep -q '^hub\|^qop\|^post' "$T/calls.log" && grep -q "PLAN reflection: would queue $SLUG" "$T/out" &&
  grep -qx 'Spec: csi-spl-doc/specs/166-orchestrator-daily-rhythm' "$T/out" && [[ ! -e "$T/briefs/$SLUG.md" ]] &&
  pass "7. DRY_RUN=1: the gathered file and the brief, nothing posted, no ask, no queue op" || fail "7. dry: rc=$rc $(cat "$T/calls.log") $(cat "$T/out")"

# --- 8. not the holder's box --------------------------------------------------------
reset; run "$NIGHT_NOW" DRY_RUN=0 SPOOL_BOX_TAG=box-b
[[ $rc == 0 && ! -e "$T/reads" && ! -e "$T/stamp" ]] && grep -q 'is not on this box (box-b)' "$T/out" &&
  pass "8. not the dispatch holder's box: nothing" || fail "8. box: $(cat "$T/out")"

# --- 9. a reader that fails ---------------------------------------------------------
reset; run "$NIGHT_NOW" DRY_RUN=0 CI_FAIL=1
grep -q '^(not read: do_report_ci_gate failed: gh: no token)$' "$GF" 2>/dev/null && grep -q '^qop queue' "$T/calls.log" &&
  pass "9. a failed CI read is one (not read line; the lane is still queued" || fail "9. not read: $(cat "$GF" 2>/dev/null) $(cat "$T/out")"

# --- 9b. sections 3, 4 and 5 say why (SPL-5469) -----------------------------------
reset; run "$NIGHT_NOW" DRY_RUN=1 ENDED_FAIL=1 OWNER_FAIL=1 SHARE_FAIL=1
grep -qxF '(not read: the diss issues were not listed: FATAL desk: cannot read <key>: permission denied)' "$GF" 2>/dev/null &&
  pass "9b. section 3: the diss read's stderr line, the key path masked" || fail "9b. section 3: $(grep -F 'not read' "$GF" 2>/dev/null) $(tail -3 "$T/out")"
L4="$(grep -F '(not read: the hub DB read failed: ' "$GF" 2>/dev/null)"
W4="psql: error: $(printf '%0250d' 0)"
[[ "$L4" == "(not read: the hub DB read failed: ${W4:0:200})" ]] &&
  pass "9b. section 4: the hub read's last stderr line, cut to 200 chars" || fail "9b. section 4: ${L4:-$(grep -F 'not read' "$GF" 2>/dev/null)}"
grep -qxF '(not read: do_spl_spawn_share failed: spool: no queue db under <state>/spawn-q in <home>)' "$GF" 2>/dev/null &&
  pass "9b. section 5: the share's stderr line, the state and home dirs masked" || fail "9b. section 5: $(grep -F 'not read' "$GF" 2>/dev/null)"
! grep -qF -e "$HOME" -e "$T/state" "$GF" 2>/dev/null && [[ -s "$GF" ]] &&
  pass "9b. no home or state dir in the gathered file" || fail "9b. a path leaked: $(grep -F -e "$HOME" -e "$T/state" "$GF" 2>/dev/null)"
reset; run "$NIGHT_NOW" DRY_RUN=1 ENDED_FAIL=2
grep -qxF '(not read: the diss issues were not listed: 💣 [FATAL] no desk for c-002 on box-a)' "$GF" 2>/dev/null &&
  pass "9b. section 3: a do_log FATAL on stdout (no stderr) is the reason, colours stripped" || fail "9b. stdout reason: $(grep -F 'not read' "$GF" 2>/dev/null | cat -v)"

# --- 10. no vendor fit for private data ---------------------------------------------
reset; run "$NIGHT_NOW" DRY_RUN=0 PICK=qwen
[[ $rc != 0 && ! -e "$T/stamp" ]] && ! grep -q '^qop\|^hub put .*--role orch\|^post' "$T/calls.log" && grep -q 'no vendor for private data' "$T/out" &&
  pass "10. the mix picks qwen for private data: not queued, nothing posted, rc $rc, no stamp (agy may take it since SPL-7604)" || fail "10. vendor: rc=$rc $(grep '^post' "$T/calls.log") $(cat "$T/out")"

# --- 10b. a run that fails posts nothing (SPL-9733: no topic per night) ------------
# no_post NAME WHY [VAR=value]...: the run fails saying WHY, and posts nothing.
no_post() {
  local name="$1" why="$2"; shift 2
  reset; run "$NIGHT_NOW" DRY_RUN=0 "$@"
  [[ $rc != 0 && ! -e "$T/stamp" ]] && ! grep -q '^qop\|^post' "$T/calls.log" && grep -q "$why" "$T/out" &&
    pass "10b. $name: rc $rc, nothing posted, nothing queued" || fail "10b. $name: rc=$rc $(grep '^post\|^qop' "$T/calls.log") $(tail -3 "$T/out")"
}
no_post "a moment that is no date" 'RHYTHM_NOW is not a date' RHYTHM_NOW=soon BREAK='spl_zombie_night() { echo "$NIGHT"; }' REFLECTION_FORCE=1 NIGHT="$NIGHT"
no_post "the gather fails" 'was not written' BREAK='spl_reflection_gather_md() { return 1; }'
no_post "the stale check fails" 'was not written' BREAK='spl_reflection_stale() { return 1; }'
no_post "no brief template" 'OK reflection: gathered' REFLECTION_TPL="$T/no.tpl.md"
no_post "no fleet hub for the queue" 'no fleet hub on this machine' BREAK='spl_spawn_q_init() { do_log "FATAL no fleet hub on this machine"; return 1; }'
reset; run "$NIGHT_NOW" DRY_RUN=0 BREAK=:
[[ $rc == 0 && "$(grep -c '^post ' "$T/calls.log")" == 0 ]] && grep -q '^qop queue ' "$T/calls.log" && grep -qx "Discussion: $DISC" "$T/briefs/$SLUG.md" &&
  pass "10b. control: nothing broken, nothing posted, the lane queued on the discussion of #reports" || fail "10b. control: rc=$rc $(cat "$T/calls.log")"

# --- 11. the cron row ---------------------------------------------------------------
MF="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
CRON="$PROJ_ROOT/src/bash/scripts/reflection-cron.sh"
grep -qE '^reflection +\| \*/15 \* \* \* \* +\| src/bash/scripts/reflection-cron.sh +\| reflection/cron.log' "$MF" &&
  [[ "$(grep -nE '^(zombie-topics|reflection) ' "$MF" | cut -d: -f2 | cut -d' ' -f1 | tr '\n' ' ')" == "zombie-topics reflection " ]] &&
  pass "11. manifest row reflection runs reflection-cron.sh every 15 min, after zombie-topics" || fail "11. no manifest row"
[[ -x "$CRON" ]] && pass "11. the cron script is executable" || fail "11. $CRON not executable"
mkdir -p "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts"; cp "$CRON" "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts/"
bash "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts/reflection-cron.sh" >"$T/cout" 2>&1; rc=$?
[[ $rc == 2 ]] && grep -q 'agent worktree' "$T/cout" && pass "11. the cron script refuses an agent worktree (rc 2)" || fail "11. worktree: rc=$rc $(cat "$T/cout")"
O="$T/orc/csi-spl-orc"; mkdir -p "$O/src/bash/scripts"; cp "$CRON" "$O/src/bash/scripts/"
printf '#!/bin/bash\necho "reflection: DRY_RUN=$DRY_RUN $*"\n' >"$O/run"; chmod +x "$O/run"
echo REFLECTION_DRY_RUN=0 >>"$T/spool/dispatch/lease.conf"
SPOOL_ROOT="$T/spool" bash "$O/src/bash/scripts/reflection-cron.sh" >"$T/cout" 2>&1; rc=$?
[[ $rc == 0 ]] && grep -q 'reflection: DRY_RUN=0 -a do_spl_reflection_gather' "$T/cout" &&
  pass "11. REFLECTION_DRY_RUN=0 in lease.conf runs the action with DRY_RUN=0" || fail "11. lease knob: rc=$rc $(cat "$T/cout")"
SPOOL_ROOT="$T/no-spool" bash "$O/src/bash/scripts/reflection-cron.sh" >"$T/cout" 2>&1
grep -q 'reflection: DRY_RUN=1 ' "$T/cout" && pass "11. no lease knob: DRY_RUN=1" || fail "11. default dry: $(cat "$T/cout")"


# --- 14. section 1: fail-fast stops counted, not listed (SPL-5648) ----------------
FUNC="$PROJ_ROOT/src/bash/run/spl-reflection-gather.func.sh"
fn() { bash -c 'do_log() { :; }; source "$1"; shift; "$@"' _ "$FUNC" "$@"; }
cat >"$T/ci-ff.txt" <<'CI'
== failed runs, newest first
   9101  2026-01-15T10:00:00Z  abc1234  wui-e2e  || FAIL: a shard
   9101  2026-01-15T10:00:00Z  abc1234  iac-suite  || gate fail-fast: stopped, so the next gate run starts; red in this run: wui-e2e
   9101  2026-01-15T10:00:00Z  abc1234  api-suite  || gate fail-fast: stopped, so the next gate run starts; red in this run: wui-e2e
   8100  2026-01-10T10:00:00Z  abc0000  old-job  || gate fail-fast: stopped, so the next gate run starts; red in this run: x
== first red per JOB, over the 1 failed run(s)
CI
got="$(fn spl_reflection_ci_reds 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z <"$T/ci-ff.txt")"
[[ "$got" == "- run 9101  2026-01-15T10:00:00Z  abc1234  wui-e2e  || FAIL: a shard
2 stopped by fail-fast, not listed" ]] &&
  pass "14. 1 red + 2 fail-fast stops in the window: the red listed, '2 stopped by fail-fast, not listed', the older stop not counted" ||
  fail "14. ci reds: $got"
got="$(grep -v 'FAIL: a shard' "$T/ci-ff.txt" | fn spl_reflection_ci_reds 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z)"
[[ "$got" == "(none)
2 stopped by fail-fast, not listed" ]] && pass "14. only stops in the window: (none) and the count" || fail "14. stops only: $got"

# --- 15. section 3: who set each diss (SPL-5648) ----------------------------------
got="$(fn spl_reflection_ended 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z <"$T/diss.json")"
grep -qxF -- '- SPL-902 ended diss 2026-01-15T13:00:00Z by HUM-10: set by the owner' <<<"$got" &&
  pass "15. the diss was the issue's last write: 'by HUM-10' (its updated_by)" || fail "15. actor: $got"
grep -qxF -- '- SPL-901 ended diss 2026-01-15T12:00:00Z: a lane dropped by its gate' <<<"$got" &&
  [[ "$(grep -c '^(no actor on 1 line' <<<"$got")" == 1 ]] && ! grep -q 'c-002' <<<"$got" &&
  pass "15. written after its diss: no 'by' (updated_by c-002 not guessed), the section says why once" || fail "15. no actor: $got"
reset; run "$NIGHT_NOW"
grep -qxF -- '- SPL-902 ended diss 2026-01-15T13:00:00Z by HUM-10: set by the owner' "$GF" 2>/dev/null &&
  grep -q '^(no actor on 1 line' "$GF" && pass "15. the gathered file carries the actor and the note" ||
  fail "15. gathered: $(sed -n '/^## 3/,/^## 4/p' "$GF" 2>/dev/null)"
got="$(printf '{"result":{"issues":[]}}' | fn spl_reflection_ended 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z)"
[[ "$got" == "(none)" ]] && pass "15. no diss in the window: (none), no note" || fail "15. empty: $got"

# --- 15b. section 3: the archived diss issues too (SPL-8476) ----------------------
cat >"$T/diss-arc.json" <<'EOF'
{"op": "list", "result": {"next_cursor": "", "issues": [
 {"key": "SPL-912", "title": "archived after its diss", "status": "diss", "canceled_at": "2026-01-15T14:00:00Z", "updated_at": "2026-01-15T15:00:00Z", "updated_by": "c-003", "archived_at": "2026-01-15T15:00:00Z"},
 {"key": "SPL-911", "title": "a live diss", "status": "diss", "canceled_at": "2026-01-15T13:30:00Z", "updated_at": "2026-01-15T13:30:00Z", "updated_by": "c-002"},
 {"key": "SPL-910", "title": "archived done", "status": "done", "completed_at": "2026-01-15T13:00:00Z", "updated_at": "2026-01-15T13:00:00Z", "archived_at": "2026-01-15T13:00:00Z"}]}}
EOF
got="$(fn spl_reflection_ended 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z <"$T/diss-arc.json")"
grep -qxF -- '- SPL-912 ended diss 2026-01-15T14:00:00Z (archived): archived after its diss' <<<"$got" &&
  grep -qxF -- '- SPL-911 ended diss 2026-01-15T13:30:00Z by c-002: a live diss' <<<"$got" &&
  [[ "$(grep -c '(archived)' <<<"$got")" == 1 ]] && ! grep -q 'SPL-910' <<<"$got" &&
  pass "15b. an archived and a live diss both listed, only the archived one marked; an archived done one not" || fail "15b. lines: $got"

# --- 15c. section 3 reads every page that reaches into the window (SPL-9290) -------
# fakehub LIST-FLAGS: the hub's list over 224 archived diss rows and 40 archived
# done rows of the window, 900 archived diss rows older than it, and 2 live diss
# rows, one 30 days old. Every live row sorts before every archived one, whatever
# the sort (issueLess, SPL-8992), so page 1 holds a row older than the window.
# HUB_BAD breaks page 2: fail | cut (half a JSON document) | text (no JSON list).
cat >"$T/fakehub" <<'FAKE'
#!/usr/bin/env python3
import datetime, json, os, sys
a = sys.argv[1:]
with open(os.environ["HUB_LOG"], "a", encoding="utf-8") as log:
    log.write(" ".join(a) + "\n")
opt = {a[i]: a[i + 1] for i in range(len(a) - 1) if a[i].startswith("--")}
top = datetime.datetime(2026, 1, 15, 19, 0, 0)
def row(key, status="diss", arc=True, **ago):
    t = (top - datetime.timedelta(**ago)).strftime("%Y-%m-%dT%H:%M:%SZ")
    r = {"key": "SPL-%d" % key, "title": "t", "status": status, "canceled_at": t, "updated_at": t}
    return dict(r, archived_at=t) if arc else r
rows = [row(1, arc=False, minutes=1), row(2, arc=False, days=30)]
rows += [row(1000 + n, "done" if n < 40 else "diss", minutes=2 * n) for n in range(264)]
rows += [row(5000 + n, days=2, minutes=n) for n in range(900)]
start = int(opt.get("--cursor", "0"))
bad = os.environ.get("HUB_BAD") if start else ""
if bad == "fail":
    sys.exit("FATAL spool issue list: page 2 was refused")
if bad == "cut":
    print('{"op": "list", "result": {"issues": [')
elif bad == "text":
    print(json.dumps({"op": "list", "result": "a line of text"}))
if bad:
    raise SystemExit(0)
end = min(len(rows), start + int(opt["--limit"]))
print(json.dumps({"op": "list", "result": {"issues": rows[start:end], "next_cursor": str(end) if end < len(rows) else ""}}))
FAKE
chmod +x "$T/fakehub"
# ended_read [HUB_BAD]: the read over fakehub -> $T/ended.json, $T/hub.log, rc
ended_read() {
  : >"$T/hub.log"
  HUB="$T/fakehub" HUB_LOG="$T/hub.log" HUB_BAD="${1:-}" bash -c 'do_log() { echo "$*"; }; source "$1"
    do_spl_desk_cnf() { :; }; spl_desk_issue_run() { "$HUB" "$@"; }
    spl_reflection_ended_read 2026-01-14T19:30:00Z' _ "$FUNC" >"$T/ended.json" 2>"$T/ended.err"
}
ended_read; rc=$?
got="$(fn spl_reflection_ended 2026-01-14T19:30:00Z 2026-01-15T19:30:00Z <"$T/ended.json")"
[[ $rc == 0 && "$(grep -c '^- SPL-1[0-9]\{3\} ended diss .* (archived): t$' <<<"$got")" == 224 ]] &&
  [[ "$(grep -c '^- ' <<<"$got")" == 225 ]] && grep -q '^- SPL-1 ended diss' <<<"$got" &&
  pass "15c. 224 archived diss issues and 1 live one in the window: all 225 listed, none older" ||
  fail "15c. ended (rc=$rc): $(grep -c '^- ' <<<"$got") lines, last: $(tail -1 <<<"$got")"
L="list --status diss,archived --sort updated --limit 100"
[[ "$(cat "$T/hub.log")" == "$L"$'\n'"$L --cursor 100"$'\n'"$L --cursor 200" ]] &&
  pass "15c. 3 of 12 pages: the old live row does not end the read, the first archived row older than the window does" ||
  fail "15c. $(wc -l <"$T/hub.log") page(s): $(head -5 "$T/hub.log")"
for bad in fail cut text; do
  ended_read "$bad"; rc=$?
  [[ $rc != 0 && ! -s "$T/ended.json" && -s "$T/ended.err" ]] &&
    pass "15c. page 2 is bad ($bad): the read fails and says why, no short list" ||
    fail "15c. page 2 is bad ($bad): rc=$rc, $(wc -c <"$T/ended.json") B out, $(tail -1 "$T/ended.err")"
done

# --- 16. section 7: the stalled wip issues (SPL-5825) ------------------------------
s7() { sed -n '/^## 7\. Stalled wip issues/,/^## 8\. /p' "$GF" 2>/dev/null | grep -v '^#\|^$'; }
reset; run "$NIGHT_NOW"
want="- SPL-70: a shorter key (last commit none)
- SPL-701: ${LONG_TITLE:0:80} (last commit none)
- SPL-703: its last commit is 5 days old (last commit 2026-01-10)
- SPL-708: only a done ask names it (last commit none)
- SPL-709: only a done lane carries it (last commit none)"
got="$(s7)"
[[ "$got" == "$want" ]] &&
  pass "16. section 7 lists the wip issues with no live lane, no live ask and no commit in 72 h, title cut to 80, last commit or none" ||
  fail "16. stalled: got
$got
want
$want"
! grep -qE 'SPL-70[4567]' <<<"$got" &&
  pass "16. a commit 1 day old, a live lane (issue_key, branch slug spl706) and a queued ask keep an issue off the list" || fail "16. kept: $got"
# red control: the same issue with its live lane taken out of the lane map
jq -c --argjson l "$LANE_705" '.lanes -= [$l]' "$T/lanes.json" >"$T/lanes-no705.json"
reset; run "$NIGHT_NOW" LANES_JSON="$T/lanes-no705.json"
grep -qxF -- '- SPL-705: a live lane carries it (last commit none)' <<<"$(s7)" &&
  pass "16. red control: SPL-705 with its live lane out of the map is listed" || fail "16. red control: $(s7)"
echo '{"hub": "unreachable", "lanes": []}' >"$T/lanes-local.json"
reset; run "$NIGHT_NOW" LANES_JSON="$T/lanes-local.json"
got="$(s7)"
[[ "$got" == "(not read: the fleet lane map (do_spl_lane_map; LOCAL-ONLY is not read): hub: unreachable)" ]] &&
  pass "16. a lane map read LOCAL-ONLY: one (not read line, no issue line" || fail "16. local-only: $got"

# --- 16b. section 7 reads the commit body; a failed judge says so (b14-01) ---
git init -q "$T/b14" && git -C "$T/b14" -c user.name='FirstName LastName' -c user.email=dev@example.com \
  commit -q --allow-empty -m 'docs(orc): a change' -m 'Refs: SPL-7' && git -C "$T/b14" update-ref refs/remotes/origin/master HEAD
mkdir -p "$T/b14bin" && printf '#!/bin/sh\necho "a judge error" >&2\nexit 1\n' >"$T/b14bin/python3" && chmod +x "$T/b14bin/python3"
s7b() { REFLECTION_REPO="$T/b14" PATH="$1" bash -c 'do_log() { :; }; source "$0"
  spl_reflection_wip_read() { echo "{\"issues\":[{\"key\":\"SPL-7\",\"status\":\"wip\",\"title\":\"named in a body only\"}]}"; }
  spl_reflection_lanes_read() { echo "{\"hub\":\"ok\",\"lanes\":[]}"; }
  spl_reflection_asks_read() { echo "{\"hub\":\"ok\",\"asks\":[]}"; }
  spl_reflection_stalled "$(date +%s)" "$1"; echo "rc=$?"' "$FUNC" "$2"; }
got="$(s7b "$PATH" "$T/b14err")"
[[ "$got" == "(none)
rc=0" ]] && pass "16b. a key named only in a commit body inside 72 h: (none), not stalled" || fail "16b. body key: $got"
got="$(s7b "$T/b14bin:$PATH" "$T/b14err")"
[[ "$got" == "(not read: the judge failed: a judge error)
rc=0" ]] && pass "16b. the judge fails: one (not read: the judge failed: <its last stderr line>) line, rc 0" || fail "16b. judge failed: $got"

# --- 16c. section 7 reads the origin review/* branches (SPL-6642) -----------------
RV="$T/b16c" && git init -q -b master "$RV"
rv() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$RV" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m "$2"; }
rv "$(date -u -d '-10 days' +%Y-%m-%dT%H:%M:%SZ)" 'feat: base' && git -C "$RV" update-ref refs/remotes/origin/master HEAD
rv "$(date -u -d '-5 days' +%Y-%m-%dT%H:%M:%SZ)" 'feat(wui, SPL-23): waits for its R7 since 5 days' &&
  git -C "$RV" update-ref refs/remotes/origin/review/old-lane HEAD
git -C "$RV" checkout -q -b lane origin/master && rv "$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ)" 'feat(api, SPL-21): built, waits for its R7' &&
  git -C "$RV" update-ref refs/remotes/origin/review/c002-lane HEAD
s7c() { REFLECTION_REPO="$RV" bash -c 'do_log() { :; }; source "$0"
  spl_reflection_wip_read() { echo "{\"issues\":[{\"key\":\"SPL-21\",\"status\":\"wip\",\"title\":\"on a review branch, 1 day\"},{\"key\":\"SPL-22\",\"status\":\"wip\",\"title\":\"no commit anywhere\"},{\"key\":\"SPL-23\",\"status\":\"wip\",\"title\":\"on a review branch, 5 days\"}]}"; }
  spl_reflection_lanes_read() { echo "{\"hub\":\"ok\",\"lanes\":[]}"; }
  spl_reflection_asks_read() { echo "{\"hub\":\"ok\",\"asks\":[]}"; }
  [[ -z "${REFLECTION_NO_REVIEW:-}" ]] || spl_reflection_review_msgs() { :; }
  [[ -z "${REFLECTION_REVIEW_FAIL:-}" ]] || spl_reflection_review_msgs() { echo "fatal: a bad ref" >&2; return 128; }
  spl_reflection_stalled "$(date +%s)" "$1"' "$1" "$T/b16cerr"; }
got="$(s7c "$FUNC")"
[[ "$got" == "- SPL-22: no commit anywhere (last commit none)
- SPL-23: on a review branch, 5 days (last commit none)" ]] &&
  pass "16c. a key only in a review branch commit 1 day old is not stalled; no commit anywhere and a 5-day-old review commit still are" ||
  fail "16c. review branches: $got"
got="$(REFLECTION_NO_REVIEW=1 s7c "$FUNC")"
grep -qxF -- '- SPL-21: on a review branch, 1 day (last commit none)' <<<"$got" &&
  pass "16c. red control: with the review branch read emptied (master's judge, REFLECTION_REF only) SPL-21 is listed" || fail "16c. red control: $got"
got="$(REFLECTION_REVIEW_FAIL=1 s7c "$FUNC")"
[[ "$got" == "(not read: git log origin/review/* --not origin/master: fatal: a bad ref)" ]] &&
  pass "16c. a failed review branch read: one (not read line, no issue line" || fail "16c. review read failed: $got"

# --- 16d. section 7 leaves every wip epic out (SPL-7285) ------------------------
D16='{"issues":[{"key":"SPL-31","kind":"epic","status":"wip","title":"an epic, its todo child SPL-34 open"},{"key":"SPL-32","kind":"epic","status":"wip","title":"an epic, its only child SPL-35 done"},{"key":"SPL-33","kind":"issue","status":"wip","title":"a plain wip issue"}]}'
s7d() { REFLECTION_REPO="$RV" D16="$D16" bash -c 'do_log() { :; }; source "$0"
  spl_reflection_wip_read() { printf "%s\n" "$D16"; }
  spl_reflection_lanes_read() { echo "{\"hub\":\"ok\",\"lanes\":[]}"; }
  spl_reflection_asks_read() { echo "{\"hub\":\"ok\",\"asks\":[]}"; }
  spl_reflection_stalled "$(date +%s)" "$1"' "$1" "$T/b16derr"; }
got="$(s7d "$FUNC")"
[[ "$got" == "- SPL-33: a plain wip issue (last commit none)
(2 epic(s) left out)" ]] &&
  pass "16d. a wip epic with an open child and one with only a done child are left out and counted; a plain wip issue is listed" ||
  fail "16d. epics: $got"
mkdir -p "$T/b16d" && cp "$(dirname "$FUNC")"/*.func.sh "$T/b16d/"
grep -vE '^(epics = |issues = \[i for i in issues if|if epics:|    print\(f"\(\{epics\})' "$FUNC" >"$T/b16d/old.func.sh"
got="$(s7d "$T/b16d/old.func.sh")"
[[ "$got" == "- SPL-31: an epic, its todo child SPL-34 open (last commit none)
- SPL-32: an epic, its only child SPL-35 done (last commit none)
- SPL-33: a plain wip issue (last commit none)" ]] &&
  pass "16d. red control: the judge without its epic lines (master's) lists all three" || fail "16d. red control: $got"

# --- 17. the brief lists the live origin topics, never the backlog alone (SPL-5829)
LIVE_OLD=44444444-0000-4000-8000-000000000004
LIVE_NEW=55555555-0000-4000-8000-000000000005
ARCH=66666666-0000-4000-8000-000000000006
UNREAD=77777777-0000-4000-8000-000000000007
RELAY=88888888-0000-5000-8000-000000000008
BACKLOG="$(printf 'spool-issue-backlog:t1' | sha256sum | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12}).*/\1-\2-\3-\4-\5/')"
printf '%s\t%s\t%s\n' "$M1" "$LIVE_OLD" 2026-01-15T05:00:00Z "$M1" "$DISC" 2026-01-15T06:00:00Z "$M1" "$ARCH" 2026-01-15T07:00:00Z \
  "$M1" "$BACKLOG" 2026-01-15T07:30:00Z "$M1" "$RELAY" 2026-01-15T08:00:00Z "$M1" "$UNREAD" 2026-01-15T09:00:00Z "$M2" "$LIVE_NEW" 2026-01-15T10:00:00Z \
  "$M2" "$LIVE_NEW" 2026-01-15T11:00:00Z >"$T/owner-origin.tsv"
cat >"$T/bin/archived" <<EOF2
#!/bin/bash
echo "\$1" >>"$T/archived.log"
case "\$1" in
  $ARCH) echo '{"lanes": [], "topic_archived_at": "2026-01-14T00:00:00Z"}' ;;
  $UNREAD) echo 'hub: 503' ;;
  *) echo '{"lanes": []}' ;;
esac
EOF2
chmod +x "$T/bin/archived"
# gather_reads: the archive reads of the gather alone. The enqueue that follows
# it reads the brief's `Discussion: {DISCUSSION}` (SPL-7234, the placer's
# spl_spawn_place_archive_topics; SPL-9316), its uuid and its 8 hex, the log's last lines: left out.
gather_reads() { awk -v d="$DISC" '{l[NR] = $0} END {n = NR; while (n && (l[n] == d || l[n] == substr(d, 1, 8))) n--; for (i = 1; i <= n; i++) print l[i]}' "$T/archived.log" 2>/dev/null; }
# origin_of BRIEF: the uuids of its "## Origin topics" section other than the
# night's own topic.
origin_of() { sed -n '/^## Origin topics$/,/^## /p' "$1" | grep -oE '^- [0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' | cut -c3- | grep -vx "$DISC" | tr '\n' ' '; }
cp "$T/owner.tsv" "$T/owner.keep"; cp "$T/owner-origin.tsv" "$T/owner.tsv"
# A retry: the night's topic is live and holds an owner message. finds_out takes
# the two finds of that topic out of the log: its first line, and the queue's,
# next to the enqueue's own read of it.
titled "$DISC" "**Reflection $NIGHT**: the review page of the night"
finds_out() { awk -v d="$DISC" 'h == 0 && ($0 == d || $0 == substr(d, 1, 8)) { next } { h = 1; print }' "$T/archived.log" >"$T/archived.trim" && mv "$T/archived.trim" "$T/archived.log"; }
reset; rm -f "$T/archived.log"; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"; finds_out
B="$T/briefs/$SLUG.md"
[[ $rc == 0 && "$(origin_of "$B")" == "$LIVE_NEW $LIVE_OLD " ]] && grep -qx "Discussion: $DISC" "$B" &&
  pass "17. the brief lists the live origin topics newest first, once each; the backlog, an archived, an unread and a relay-hash topic are left out" ||
  fail "17. origin topics: rc=$rc '$(origin_of "$B")' $(sed -n '/^## Origin topics$/,/^## Do$/p' "$B" 2>/dev/null) $(tail -3 "$T/out")"
! grep -qx "$RELAY" <(gather_reads) && ! grep -qx "$DISC" <(gather_reads) && ! grep -qx "$BACKLOG" <(gather_reads) &&
  pass "17. the night's own topic, the backlog and a relay hash are not even read for their archive state" || fail "17. archive reads: $(gather_reads)"
grep -qx "(not read: 1 topic(s) whose archive state was not read (no answer, or past the cap of 20 reads): left out)" "$B" &&
  pass "17. an unread archive state is one (not read line even when topics are listed (R7 c-168 W2)" || fail "17. unread line: $(sed -n '/^## Origin topics$/,/^## Do$/p' "$B" 2>/dev/null)"
grep -q "Never \`$DISC\`: it is the$" "$B" && grep -q 'nor the backlog topic, whose$' "$B" &&
  pass "17. the brief binds each row to its own topic, never the night's topic or the backlog" || fail "17. row rule missing"
# 17e (SPL-7694): own_link_ok BRIEF: step 0 names the night's own reflection
# topic, already open, as the lane's issue's only link; the origin
# topics are named on the page as links only; no line asks an origin link.
own_link_ok() {
  local d0
  d0="$(sed -n '/^0\. /,/^1\. /p' "$1")"
  grep -q 'ONE discussion of `#reports`:$' <<<"$d0" && grep -q "^   \`$DISC\` (cnf" <<<"$d0" && grep -q 'filed on it and links nothing else' <<<"$d0" &&
    grep -q 'never link an origin topic' <<<"$d0" && ! grep -q 'do_spl_desk_post' <<<"$d0" &&
    grep -q 'as a link$' "$1" && grep -q 'Your own$' "$1" &&
    ! grep -qiE 'link your (own )?issue to (every|each|the) origin topic' "$1" &&
    ! grep -q -- '--discussion <topic>' "$1"
}
own_link_ok "$B" && pass "17e. the lane's issue links only its own reflection topic, step 0; origin topics are page links only (SPL-7694)" ||
  fail "17e. own topic: $(sed -n '/^0\. /,/^1\. /p' "$B")"
# 17f (SPL-7694, R7 a-795 W2/W3): cmd_blocks_ok BRIEF: every inline command of
# the brief (a backtick span naming './run -a' or 'spool ', joined across its
# line wraps, each '<placeholder>' read as a word) passes 'bash -n', and step
# 2's reply in the own topic names the human (DESK_TO=): desk_post opens that
# topic with no human post, so a DESK_TASK-only desk_reply exits 5.
cmd_blocks_ok() {
  local n=0 c
  while IFS= read -r -d '' c; do
    n=$((n + 1))
    bash -n <<<"$(sed -E 's/<[^>]*>/X/g' <<<"$c")" 2>/dev/null || { echo "bash -n: $c"; return 1; }
  done < <(python3 -c 'import re,sys
s=open(sys.argv[1],encoding="utf-8").read()
for m in re.findall(r"`([^`]+)`",s):
    c=re.sub(r"\s*\n\s*"," ",m)
    if "./run -a" in c or c.startswith("spool "): sys.stdout.write(c+"\0")' "$1")
  [[ "$n" -ge 2 ]] && grep -qE 'do_spl_desk_reply DESK_TASK=[^ ]+ DESK_TO=' "$1"
}
cmd_blocks_ok "$B" && pass "17f. every command of the brief passes bash -n, and step 2's reply names DESK_TO (SPL-7694 W2/W3)" ||
  fail "17f. commands: $(cmd_blocks_ok "$B")"
# red controls: a lone apostrophe in a command, and 3fc42089ba's step 2 reply (no DESK_TO)
sed -e "s/LEASE_CMD=show/LEASE_CMD='show/" "$TPL" >"$T/w2.tpl.md"
sed -e 's/ DESK_TO=HUM-10`/`/' "$TPL" >"$T/w3.tpl.md"
! cmd_blocks_ok "$T/w2.tpl.md" >/dev/null && ! cmd_blocks_ok "$T/w3.tpl.md" >/dev/null && cmd_blocks_ok "$TPL" >/dev/null &&
  pass "17f. red controls: the apostrophe alone and the missing DESK_TO alone each go red" ||
  fail "17f. a single-defect red control did not go red"
# red control: master's step 0 (8718b4168..7f0c93aa3) linked every origin topic
python3 - "$TPL" "$T/m7694.tpl.md" <<'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
old0 = ("0. Link your own issue to every origin topic above, as the discussions it\n"
        "   came from: `spool issue link --ref <your key> --discussion <topic>` (it\n"
        "   posts nothing in the topic). With none, your issue keeps the fallback\n"
        "   only; nothing of yours lands, so no gate reads it.\n")
s = re.sub(r"(?ms)^0\. .*?(?=^1\. )", lambda m: old0, s, count=1)
open(sys.argv[2], "w", encoding="utf-8").write(s)
PY
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" REFLECTION_TPL="$T/m7694.tpl.md"
grep -q 'Link your own issue to every origin topic above' "$T/briefs/$SLUG.md" && ! own_link_ok "$T/briefs/$SLUG.md" &&
  pass "17e. red control: master's step 0 (link every origin topic) fails the own-topic check" ||
  fail "17e. red control did not go red: $(sed -n '/^0\. /,/^1\. /p' "$T/briefs/$SLUG.md" 2>/dev/null)"
# W1 (R7 c-168): the row lines the brief asks for set the row lane's issue
# topic (spl_lane_issue_topic, the placer's issue step) and its lane-map
# discussion (li_discussion_from_brief). row_brief LINES: a holder-placed
# row brief, its heading, the given lines, then a prose line naming another topic.
FUNC="$PROJ_ROOT/src/bash/run/spl-reflection-gather.func.sh"
issue_topic_of() { bash -c "$(sed -n '/^spl_lane_issue_topic()/,/^}/p' "$PROJ_ROOT/src/bash/run/spl-lane-issue.func.sh")"'
  spl_lane_issue_topic "$1"' _ "$1"; }
row_brief() { { echo "# Lane brief: bug - a row"; printf '%s\n' "$1"; echo "Class: bug"; echo "Placed from the owner's topic $LIVE_OLD (prose)."; } >"$T/row.md"; }
rows="$(sed -n '/^   Topic: <topic uuid>$/,/^   Discussion: <topic uuid>$/p' "$B" | sed -E "s/^ +//; s/<topic uuid>/$LIVE_NEW/")"
row_brief "$rows"
[[ "$(wc -l <<<"$rows")" == 2 && "$(issue_topic_of "$T/row.md")" == "$LIVE_NEW" && "$(disc_of "$T/row.md")" == "$LIVE_NEW" ]] &&
  pass "17. a row brief with the brief's two row lines files its issue on the origin topic and maps its lane to it" ||
  fail "17. row lines: '$rows' issue topic '$(issue_topic_of "$T/row.md")' discussion '$(disc_of "$T/row.md")'"
row_brief "Discussion: $LIVE_NEW"
[[ "$(issue_topic_of "$T/row.md")" != "$LIVE_NEW" ]] &&
  pass "17. red control (8718b4168's ask, a Discussion: line only): the issue step does not take it ('$(issue_topic_of "$T/row.md")')" ||
  fail "17. red control did not go red: a Discussion: line alone set the issue topic"
# red control: master's template (no Origin topics section) names no origin
# topic, so a lane on it links only the backlog
sed '/^## Origin topics$/,/^## Do$/{/^## Do$/!d}' "$TPL" >"$T/master.tpl.md"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" REFLECTION_TPL="$T/master.tpl.md"
[[ -s "$T/master.tpl.md" && -z "$(origin_of "$T/briefs/$SLUG.md")" ]] && [[ "$(disc_of "$T/briefs/$SLUG.md")" == "$DISC" ]] &&
  pass "17. red control: master's template names no origin topic, only the night's own $DISC" || fail "17. red control did not go red: '$(origin_of "$T/briefs/$SLUG.md")'"
# no live owner topic in the night: one (none line, the fallback stays
printf '%s\t%s\t%s\n' "$M1" "$DISC" 2026-01-15T06:00:00Z "$M1" "$ARCH" 2026-01-15T07:00:00Z >"$T/owner.tsv"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"
[[ $rc == 0 && -z "$(origin_of "$T/briefs/$SLUG.md")" ]] && grep -qx '(none: no owner message of the night is in a live topic other than the backlog; 1 archived)' "$T/briefs/$SLUG.md" &&
  ! grep -q '^(not read: ' <(sed -n '/^## Origin topics$/,/^## Do$/p' "$T/briefs/$SLUG.md") &&
  pass "17. no live owner topic: one (none line, the lane still queued on the night's topic" || fail "17. none: rc=$rc $(sed -n '/^## Origin topics$/,/^## Do$/p' "$T/briefs/$SLUG.md" 2>/dev/null)"
# N1: at most REFLECTION_ORIGIN_MAX archive reads; the rest is counted unread
cp "$T/owner-origin.tsv" "$T/owner.tsv"
reset; rm -f "$T/archived.log"; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" REFLECTION_ORIGIN_MAX=1; finds_out
[[ "$(origin_of "$T/briefs/$SLUG.md")" == "$LIVE_NEW " && "$(gather_reads | wc -l)" == 1 ]] &&
  grep -qx '(not read: 3 topic(s) whose archive state was not read (no answer, or past the cap of 1 reads): left out)' "$T/briefs/$SLUG.md" &&
  pass "17. REFLECTION_ORIGIN_MAX=1: one archive read, the newest live topic listed, the rest counted not read" ||
  fail "17. cap: '$(origin_of "$T/briefs/$SLUG.md")' reads $(gather_reads | wc -l) $(grep '^(not read' "$T/briefs/$SLUG.md")"
# 17g (SPL-7826): the placer files the reflection lane's own issue on the
# brief's first "topic <uuid>" (spl_lane_issue_topic): the template's Topic:
# line, the night's own topic, never a topic of the pasted section 4
# ("- msg <id>, topic <uuid>, <ts>"). Red control: master's template (no
# Topic: line) resolves to a section 4 topic, as SPL-7823 was filed on 14994187.
cp "$T/owner-origin.tsv" "$T/owner.tsv"
RB="$T/briefs/$SLUG.md"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"
s4="$(grep -cE '^- msg [^,]+, topic [0-9a-f-]{36}, ' "$RB" 2>/dev/null)"
[[ $rc == 0 && "$s4" -gt 0 && "$(issue_topic_of "$RB")" == "$DISC" && "$(disc_of "$RB")" == "$DISC" ]] &&
  pass "17g. section 4 lists $s4 owner msg(s): the reflection's issue topic is the night's own $DISC, never a section 4 topic (SPL-7826)" ||
  fail "17g. issue topic: rc=$rc s4=$s4 topic '$(issue_topic_of "$RB")' discussion '$(disc_of "$RB")'"
grep -vx 'Topic: {DISCUSSION}' "$TPL" >"$T/m7826.tpl.md"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" REFLECTION_TPL="$T/m7826.tpl.md"
got="$(issue_topic_of "$RB")"
[[ "$(wc -l <"$T/m7826.tpl.md")" -lt "$(wc -l <"$TPL")" && -n "$got" && "$got" != "$DISC" ]] && grep -qE "^- msg [^,]+, topic $got, " "$RB" &&
  pass "17g. red control: master's template (no Topic: line) files the issue on the section 4 topic $got" ||
  fail "17g. red control did not go red: issue topic '$got'"
cp "$T/owner.keep" "$T/owner.tsv"
echo '{"topics": [], "next": null}' >"$T/topics.json"

# --- 17h. HUM-10 gets one message card, not a page or a file (SPL-9609) ----------
card_ok() {
  local want
  for want in 'ONE message card' '**Night review, <day> <month>**' '|---|---|' '**What to remember**' 'checked: <' \
    'At most 4 table rows' 'at most 3 bullets' 'attached file, no page id, no link to the page'; do
    grep -qF -- "$want" "$1" || { echo "missing: $want"; return 1; }
  done
  ! grep -niE "linked here once written|reply naming the page|with the page's doc id" "$1"
}
reset; run "$NIGHT_NOW" DRY_RUN=0
got="$(card_ok "$RB")" && pass "17h. the brief asks for one message card for HUM-10, no page id, no file (SPL-9609)" || fail "17h. card: rc=$rc $got"
sed '/\*\*The card\*\* is what/,/checked: </d' "$TPL" >"$T/nocard.tpl.md"
sed "s/^   (\`\/t\/<uuid>\`) only\.$/&  Reply with the page's doc id./" "$TPL" >"$T/oldreply.tpl.md"
! card_ok "$T/nocard.tpl.md" >/dev/null && ! card_ok "$T/oldreply.tpl.md" >/dev/null && card_ok "$TPL" >/dev/null &&
  pass "17h. red controls: no card, and the old reply with the page's doc id, each go red" || fail "17h. a red control did not go red"

# --- 18. section 6: the zombie log under SPL_VAR_APP_DIR (r65-01) -------------------
mkdir -p "$T/v/zombie-topics" "$T/b/csi/csi-spl/.git" "$T/var/csi/csi-spl/zombie-topics"
echo "2026-01-15T19:02:00Z OK zombie sweep, night of 2026-01-15 (v): 1 candidate(s)" >"$T/v/zombie-topics/cron.log"
echo "2026-01-15T19:03:00Z OK zombie sweep, night of 2026-01-15 (tree): 2 candidate(s)" >"$T/var/csi/csi-spl/zombie-topics/cron.log"
s6() { env -u REFLECTION_ZOMBIE_LOG -u APP_PATH -u PROJ_PATH -u SPL_VAR_APP_DIR -u SPL_RUN_PATHS_TOP "$@" \
  bash -c 'do_log() { :; }; source "$0"; spl_reflection_zombie' "$FUNC" 2>&1; }
got="$(s6 SPL_VAR_APP_DIR="$T/v")"
[[ "$got" == *"night of 2026-01-15 (v): 1 candidate(s)" ]] &&
  pass "18. REFLECTION_ZOMBIE_LOG unset: section 6 reads \$SPL_VAR_APP_DIR/zombie-topics/cron.log" || fail "18. SPL_VAR_APP_DIR: $got"
got="$(s6 SPL_RUN_PATHS_TOP="$T/b/csi/csi-spl")"
[[ "$got" == *"night of 2026-01-15 (tree): 2 candidate(s)" ]] &&
  pass "18. derived from the tree: <base>/../var/<org>/<app>/zombie-topics/cron.log" || fail "18. tree: $got"
got="$(s6 SPL_VAR_APP_DIR="$T/v" REFLECTION_ZOMBIE_LOG="$T/zombie.log")"
[[ "$got" == *"night of 2026-01-15 (DRY_RUN=1, cap 500, idle 7 d)"* ]] &&
  pass "18. REFLECTION_ZOMBIE_LOG set: the override wins" || fail "18. override: $got"
got="$(s6 SPL_RUN_PATHS_TOP=)"
[[ "$got" == "(not read: no zombie sweep log: REFLECTION_ZOMBIE_LOG unset and no SPL_VAR_APP_DIR derived)" ]] &&
  pass "18. no override and no tree: one (not read line naming REFLECTION_ZOMBIE_LOG" || fail "18. no dir: $got"
# r72-02: the derive runs in a $( ): no SPL_* export of spl_run_paths reaches the gather's shell
got="$(env -u REFLECTION_ZOMBIE_LOG -u APP_PATH -u PROJ_PATH -u SPL_VAR_APP_DIR -u SPL_WT_ROOT SPL_RUN_PATHS_TOP="$T/b/csi/csi-spl" \
  bash -c 'do_log() { :; }; source "$0"; spl_reflection_zombie >/dev/null; printf "%s" "${SPL_WT_ROOT-unset}"' "$FUNC" 2>&1)"
[[ "$got" == unset ]] &&
  pass "18. derived from the tree, SPL_WT_ROOT unset before: still unset in the caller after" || fail "18. no-leak: SPL_WT_ROOT=$got"

# --- 19. the brief fits the start budget on a busy night (SPL-6633) ---------------
EST="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/brief-token-estimate.sh"
printf '%*s' 10180 '' | tr ' ' s >"$T/seed.txt"
B="$T/briefs/$SLUG.md"
est() { env -u SPOOL_BRIEF_TOKEN_BUDGET bash "$EST" "$T/seed.txt" "$B" >"$T/est" 2>&1; }
pasted() { sed -n '/^## The gathered file$/,$p' "$B" | tail -n +3; }
cp "$T/owner.tsv" "$T/owner.keep"; cp "$T/ci.txt" "$T/ci.keep"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"; est; erc=$?
[[ $rc == 0 && $erc == 0 ]] && diff <(pasted) <(sed 's/^#/###/' "$GF") >/dev/null &&
  pass "19. quiet night: the gathered file pasted byte for byte as before; the brief is $(wc -c <"$B") B, seed + brief pass the estimate ($(cat "$T/est"))" ||
  fail "19. quiet: rc=$rc est=$erc $(cat "$T/est") $(diff <(pasted) <(sed 's/^#/###/' "$GF") | sed -n 1,5p)"
# owner_tsv N TOPICS: N owner msgs spread over TOPICS live topics, one minute apart
owner_tsv() { local i; for ((i = 0; i < $1; i++)); do
  printf '%08x-0000-4000-8000-%012x\t%08x-0000-4000-9000-%012x\t2026-01-15T%02d:%02d:00Z\n' "$i" "$i" "$((i % $2))" "$((i % $2))" "$((i / 60 % 24))" "$((i % 60))"
done >"$T/owner.tsv"; }
busy_ci() { local i; { sed -n '1,2p' "$T/ci.keep"; for ((i = 0; i < 60; i++)); do
  printf '   %d  2026-01-15T%02d:00:00Z  abc%04d  job-%d  || FAIL: %0180d\n' "$((9100 + i))" "$((i % 18))" "$i" "$i" 0; done; } >"$T/ci.txt"; }
for case in grouped capped; do
  if [[ $case == grouped ]]; then owner_tsv 500 60; cp "$T/ci.keep" "$T/ci.txt"; else owner_tsv 400 400; busy_ci; fi
  reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"; est; erc=$?
  whole="$(grep -c "^- msg " "$GF" 2>/dev/null)"
  if [[ $case == grouped ]]; then
    ok() { grep -qxF "(500 owner msg id(s) in 60 topic(s), grouped per topic to fit the brief: read each topic's owner messages of the window with \`spool tail --task <topic>\` on the hub)" "$B" &&
      [[ "$(pasted | grep -c '^- topic .*: [0-9]* owner msg(s), ')" == 60 ]] && ! pasted | grep 'not pasted' >/dev/null; }
  else
    ok() { [[ "$(pasted | grep -c '^- topic ')" -lt 400 ]] && grep -qE "^\([0-9]+ more line\(s\) not pasted, to fit the brief: the whole list is in $GF on the queuing box\)$" "$B" &&
      [[ "$(pasted | sed -n '/^#### 1\./,/^#### 2\./p' | grep -c '^- run ')" -lt 60 ]]; }
  fi
  [[ $rc == 0 && $erc == 0 && "$whole" == "$(wc -l <"$T/owner.tsv")" ]] && ok &&
    pass "19. busy night ($case): the brief is $(wc -c <"$B") B, seed + brief pass the estimate ($(cat "$T/est")); the gathered file keeps all $whole msg lines" ||
    fail "19. busy $case: rc=$rc est=$erc whole=$whole $(cat "$T/est") $(pasted | sed -n 1,20p)"
  reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" REFLECTION_BRIEF_GATHER_BYTES=100000000; est; erc=$?
  [[ $rc == 0 && $erc == 3 ]] && grep -q '^FATAL brief-token-estimate: seed + brief estimate [0-9]* tokens .* is over the budget 16000 tokens' "$T/est" &&
    pass "19. red control ($case): the old paste-all, $(wc -c <"$B") B, fails the estimate (rc 3)" ||
    fail "19. red control ($case) did not go red: rc=$rc est=$erc $(cat "$T/est")"
done
cp "$T/owner.keep" "$T/owner.tsv"; cp "$T/ci.keep" "$T/ci.txt"

# --- 20. section 2: a revert by its subject, never a body line (SPL-6639) ----------
R2="$T/repo-rev"
git init -q -b master "$R2"
at2() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$R2" -c user.name='FirstName LastName' \
  -c user.email=dev@example.com commit -q --allow-empty -m "$2" -m "${3:-}"; }
at2 2026-01-15T08:00:00Z 'feat(x): a thing'
at2 2026-01-15T09:00:00Z 'Revert "feat(x): a thing"' 'This reverts commit 0000000.'
REAL_REV="$(git -C "$R2" rev-parse --short HEAD)"
at2 2026-01-15T10:00:00Z 'feat(api, SPL-6568): a body line starts with Revert' 'Reverted: postgres PASS, memory PASS.'
BODY_REV="$(git -C "$R2" rev-parse --short HEAD)"
s2() { REFLECTION_REPO="$R2" REFLECTION_REF=master REFLECTION_FETCH=0 \
  bash -c 'do_log() { :; }; source "$0"; spl_reflection_reverts 2026-01-15T00:00:00Z 2026-01-16T00:00:00Z' "$1" 2>&1; }
got="$(s2 "$FUNC")"
[[ "$(wc -l <<<"$got")" == 1 && "$got" == "- $REAL_REV 2026-01-15T09:00:00Z Revert \"feat(x): a thing\"" ]] &&
  pass "20. a real revert and a body 'Reverted:' line: exactly the revert listed" || fail "20. reverts: $got"
got="$(REFLECTION_REPO="$R2" REFLECTION_REF=master REFLECTION_FETCH=0 \
  bash -c 'do_log() { :; }; source "$0"; spl_reflection_reverts 2026-01-16T00:00:00Z 2026-01-17T00:00:00Z' "$FUNC" 2>&1)"
[[ "$got" == "(none)" ]] && pass "20. no commit in the window: (none)" || fail "20. empty: $got"
sed -e "s|--until=\"\$2\" --format=|--until=\"\$2\" --grep='^Revert' --format=|" -e "/^  out=\"\$(awk '{ s = /d" \
  "$FUNC" >"$T/reverts-old.func.sh"
got="$(s2 "$T/reverts-old.func.sh")"
grep -q -- "--grep='^Revert'" "$T/reverts-old.func.sh" && grep -q "^- $BODY_REV " <<<"$got" && grep -q "^- $REAL_REV " <<<"$got" &&
  pass "20. red control: master's --grep='^Revert' lists both, the body line too" || fail "20. red control: $got"
# 20b. the time is UTC whatever the committer's offset and the git version (SPL-8811)
at2 2026-01-15T13:30:00+02:00 'Revert "feat(y): an offset"' 'This reverts commit 0000000.'
OFF_REV="$(git -C "$R2" rev-parse --short HEAD)"
got="$(s2 "$FUNC" | grep "^- $OFF_REV ")"
[[ "$got" == "- $OFF_REV 2026-01-15T11:30:00Z Revert \"feat(y): an offset\"" ]] &&
  pass "20b. a revert committed at 13:30+02:00 is listed at 11:30:00Z" || fail "20b. offset: $got"
sed -e "s|--format='- %h %cd %s'|--format='- %h %cI %s'|" "$FUNC" >"$T/reverts-ci.func.sh"
got="$(s2 "$T/reverts-ci.func.sh" | grep "^- $OFF_REV ")"
grep -q -- "--format='- %h %cI %s'" "$T/reverts-ci.func.sh" && [[ "$got" == "- $OFF_REV 2026-01-15T13:30:00+02:00 "* ]] &&
  pass "20b. red control: the old %cI keeps the committer's offset" || fail "20b. red control: $got"

# --- 22. section 2: a conventional revert(<scope>): is a revert too (SPL-7897) ----------
R3="$T/repo-rev3"
git init -q -b master "$R3"
at3() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$R3" -c user.name='FirstName LastName' \
  -c user.email=dev@example.com commit -q --allow-empty -m "$2" -m "${3:-}"; }
at3 2026-01-15T08:00:00Z 'Revert "x"' 'This reverts commit 0000000.'
GIT_REV="$(git -C "$R3" rev-parse --short HEAD)"
at3 2026-01-15T09:00:00Z 'revert(wui, SPL-1): x'
CONV_REV="$(git -C "$R3" rev-parse --short HEAD)"
at3 2026-01-15T10:00:00Z 'feat(api, SPL-2): a body line starts with Reverted' 'Reverted: postgres PASS, memory PASS.'
s3() { REFLECTION_REPO="$R3" REFLECTION_REF=master REFLECTION_FETCH=0 \
  bash -c 'do_log() { :; }; spl_zombie_night() { :; }; source "$0"; spl_reflection_reverts 2026-01-15T00:00:00Z 2026-01-16T00:00:00Z' "$1" 2>&1; }
got="$(s3 "$FUNC")"
[[ "$got" == "- $CONV_REV 2026-01-15T09:00:00Z revert(wui, SPL-1): x
- $GIT_REV 2026-01-15T08:00:00Z Revert \"x\"" ]] &&
  pass "22. Revert \"x\", revert(wui, SPL-1): x and a body 'Reverted:' line: exactly the first two listed" || fail "22. reverts: $got"
sed -e "s|^  out=\"\$(awk '{ s = .*|  out=\"\$(awk '\$4 ~ /^Revert/' <<<\"\$out\")\"|" "$FUNC" >"$T/reverts-awk4.func.sh"
got="$(s3 "$T/reverts-awk4.func.sh")"
grep -q "awk '\$4 ~ /^Revert/'" "$T/reverts-awk4.func.sh" && [[ "$got" == "- $GIT_REV 2026-01-15T08:00:00Z Revert \"x\"" ]] &&
  pass "22. red control: master's awk '\$4 ~ /^Revert/' lists only Revert \"x\"" || fail "22. red control: $got"

# --- 21. section 4: typed posts listed, generated ones counted (SPL-7311) ----------
T_TY=a0000000-0000-4000-8000-0000000000a1; T_AI=a0000000-0000-4000-8000-0000000000a2
T_PA=a0000000-0000-4000-8000-0000000000a3; T_ME=a0000000-0000-4000-8000-0000000000a4
T_LO=a0000000-0000-4000-8000-0000000000a5; T_MC=a0000000-0000-4000-8000-0000000000a6
cp "$T/owner.tsv" "$T/owner.keep"
printf '%s\t%s\t%s\t%s\n' "$M1" "$T_TY" 2026-01-15T05:00:00Z '' "$M2" "$T_AI" 2026-01-15T06:00:00Z ai_action \
  "$M2" "$T_PA" 2026-01-15T07:00:00Z pause "$M2" "$T_ME" 2026-01-15T08:00:00Z mention \
  "$M2" "$T_LO" 2026-01-15T09:00:00Z loop "$M2" "$T_MC" 2026-01-15T10:00:00Z multicast >"$T/owner.tsv"
s4() { sed -n '/^## 4\./,/^## 5\./p' "$GF"; }
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"
[[ $rc == 0 && "$(s4 | grep '^- msg ')" == "- msg $M1, topic $T_TY, 2026-01-15T05:00:00Z" ]] &&
  pass "21. section 4 lists the typed post alone, not the five generated ones" || fail "21. listed: rc=$rc $(s4)"
[[ "$(s4 | grep '^(generated, ')" == "(generated, not listed: 1 AI action prompt(s))
(generated, not listed: 1 pause / resume card(s))
(generated, not listed: 1 mention notice(s))
(generated, not listed: 1 loop firing(s))
(generated, not listed: 1 multicast copy(ies))" ]] &&
  pass "21. one count line per generated kind" || fail "21. counts: $(s4)"
[[ "$(origin_of "$T/briefs/$SLUG.md")" == "$T_TY " ]] &&
  pass "21. the typed post's topic is the one origin topic; a topic with only generated posts is none" ||
  fail "21. origin: '$(origin_of "$T/briefs/$SLUG.md")'"
cut -f1-3 "$T/owner.tsv" >"$T/owner.old" && cp "$T/owner.old" "$T/owner.tsv"
reset; run "$NIGHT_NOW" DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived"
[[ "$(s4 | grep -c '^- msg ')" == 6 && "$(origin_of "$T/briefs/$SLUG.md" | wc -w)" == 6 ]] &&
  pass "21. red control: the old SQL's three columns list all six and make six origin topics" ||
  fail "21. red control did not go red: $(s4) origin '$(origin_of "$T/briefs/$SLUG.md")'"
cp "$T/owner.keep" "$T/owner.tsv"

# --- 13. the owner SQL on a REAL Postgres: an admin owner listed, a tester not ------
# (SPL-5460: prd t1's owner holds role admin, not owner; the old role = 'owner'
# join listed nobody.) The real rdb migrations, the runtime login (RLS binds).
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1 || ! command -v psql >/dev/null; then
  echo "SKIP 13: no cached $PG_IMAGE image or no psql; the owner SQL is not run"
else
  export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
  # shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
  source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
  spl_export_go_path || fail "13. no go toolchain"
  BIN="$T/spool-bin"
  (cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || fail "13. spool build"
  PG_CTR="spl-reflection-pg-$$"
  trap 'docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"' EXIT
  docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
    -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 --tmpfs /var/lib/postgresql/data \
    "$PG_IMAGE" -c fsync=off -c synchronous_commit=off -c full_page_writes=off >/dev/null
  # shellcheck source=pg-throwaway.inc.sh
  source "$TEST_DIR/pg-throwaway.inc.sh"
  PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
  for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
  OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
  RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
  q() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
  "$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || fail "13. migrate"
  [[ "$(q -c 'SHOW fsync')" == off ]] && pass "26. the throwaway Postgres does not sync to disk" || fail "26. fsync is on: the migrations take several times longer"
  q -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
  q -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || fail "13. grants"
  q -c "INSERT INTO humans (human_id) VALUES ('HUM-10'), ('HUM-5'), ('HUM-51'), ('HUM-46')" >/dev/null
  q -c "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('t1', decode(repeat('ab', 32), 'hex')), ('t2', decode(repeat('ac', 32), 'hex'))" >/dev/null
  q -c "INSERT INTO tenant_memberships (tenant_id, human_id, role, admitted_by) VALUES
     ('t1', 'HUM-10', 'admin', 'operator'), ('t1', 'HUM-5', 'biz_owner', 'operator'),
     ('t1', 'HUM-51', 'tester', 'operator'), ('t1', 'HUM-46', 'developer', 'operator'),
     ('t2', 'HUM-10', 'admin', 'operator')" >/dev/null || fail "13. seed memberships"
  # pm <tenant> <msg n> <from> <hours ago>
  pm() { q -c "INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
    VALUES ('$1', '20000000-0000-4000-8000-00000000000$2', '00000000-0000-4000-8000-00000000000$2', now(), 'box-wui', '$3', 'box-wui', 'c-001', 'note', 'b',
            '{}'::jsonb, 'sig', '\x00', now() - interval '$4 hours', now() + interval '60 days')" >/dev/null || fail "13. seed msg $2"; }
  pm t1 1 HUM-10 2    # listed: the owner, role admin
  pm t1 2 HUM-5 3     # listed: a biz_owner (tenant_owner)
  pm t1 3 HUM-51 1    # control: a tester
  pm t1 4 HUM-46 1    # control: a developer
  pm t1 5 HUM-10 30   # control: the owner, before the window
  pm t2 6 HUM-10 1    # control: the owner in another workspace
  now="$(date -u +%s)"
  got="$(env FUNC="$FUNC" PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" bash -c '
    set -uo pipefail; do_log() { :; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"; source "$FUNC"
    spl_reflection_owner_sql t1 "$1" "$2"' _ "$((now - 86400))" "$((now + 60))" 2>"$T/pgerr" | cut -f1 | sed 's/20000000-0000-4000-8000-00000000000//' | tr '
' ' ')"
  [[ "$got" == "2 1 " ]] &&
    pass "13. on Postgres as the runtime login: the owner with role admin and a biz_owner are listed; a tester, a developer, an older post and another workspace are not" ||
    fail "13. owner sql: got='$got' $(cat "$T/pgerr")"
  # red control: the pre-fix predicate (role = 'owner') lists nobody on the same rows.
  old="$(sed -n '/^spl_reflection_owner_sql()/,/^}/p' "$FUNC" | sed -n '/^SELECT/,/^ ORDER/p' |
    sed -e '/AND EXISTS/,/tenant_owner OR/d' -e "s|^  FROM messages m|  FROM messages m JOIN tenant_memberships tm ON tm.tenant_id = m.tenant_id AND tm.human_id = m.from_id AND tm.role = 'owner'|")"
  red="$(PGPASSWORD=rt psql -X -q -At "$RT_DSN" -v t=t1 -v since="$((now - 86400))" -v until="$((now + 60))" <<SQL 2>&1
BEGIN; SET LOCAL app.rls_scope = 'operator';
$old;
ROLLBACK;
SQL
)"
  grep -q "tm.role = 'owner'" <<<"$old" && [[ -z "$red" ]] &&
    pass "13. red control: the old role = 'owner' join lists nobody on the same rows" || fail "13. red control: '$red' sql: $old"
  # 13b. SPL-7311: the generated kinds, workspace t3, one topic each
  q -c "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('t3', decode(repeat('ad', 32), 'hex'))" >/dev/null &&
    q -c "INSERT INTO tenant_memberships (tenant_id, human_id, role, admitted_by) VALUES ('t3', 'HUM-10', 'admin', 'operator')" >/dev/null ||
    fail "13b. seed t3"
  q >/dev/null <<'SQL' || fail "13b. seed msgs"
INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at, loop_id, mc_id)
SELECT 't3', ('30000000-0000-4000-8000-00000000000' || n)::uuid, ('b0000000-0000-4000-8000-00000000000' || n)::uuid, now(),
       'box-wui', 'HUM-10', 'box-wui', 'c-001', k, b, '{}'::jsonb, 'sig', '\x00', now() - interval '1 hour', now() + interval '60 days', l::uuid, c::uuid
  FROM (VALUES
    (1, 'note', 'a typed post that names **AI action: Spec** and "needs you in" mid-line', NULL, NULL),
    (2, 'task', '**AI action: Check report status** (ai-action=status): follow the prompt below, read from Qto doc "x".', NULL, 'd0000000-0000-4000-8000-000000000002'),
    (3, 'note', 'Agents paused on this discussion by @HUM-10 (2026-12-03 19:00 UTC). Running agents stop cleanly.', NULL, NULL),
    (4, 'note', 'HUM-10 needs you in https://example.com/t/b0000000-0000-4000-8000-000000000001: "look"', NULL, NULL),
    (5, 'task', 'Loop prompt (background; set by @HUM-10, fired by msg:x): a', 'c0000000-0000-4000-8000-000000000005', NULL),
    (6, 'note', '# 1. a prompt doc multicast to many topics', NULL, 'd0000000-0000-4000-8000-000000000006'),
    (7, 'note', 'HUM-10 needs you in https://example.com/issues?issue=SPL-1: "look"', NULL, NULL)
  ) AS v(n, k, b, l, c);
SQL
  gen_run() { env FUNC="$1" PROJ_PATH="$PROJ_ROOT" SPL_PROXY_DSN="$RT_DSN" bash -c '
    set -uo pipefail; do_log() { :; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"; source "$FUNC"
    spl_reflection_owner_sql t3 "$1" "$2" | spl_reflection_owner_md' _ "$((now - 86400))" "$((now + 60))" 2>"$T/pgerr"; }
  got="$(gen_run "$FUNC")"
  [[ "$got" == "- msg 30000000-0000-4000-8000-000000000001, topic b0000000-0000-4000-8000-000000000001, "*"
(generated, not listed: 1 AI action prompt(s))
(generated, not listed: 1 pause / resume card(s))
(generated, not listed: 2 mention notice(s))
(generated, not listed: 1 loop firing(s))
(generated, not listed: 1 multicast copy(ies))" && "$(grep -c '^- msg ' <<<"$got")" == 1 ]] &&
    pass "13b. on Postgres: the five generated kinds (an AI action run as a multicast counts as ai_action; a mention from a card and from an issue) are counted, the typed post alone is listed" ||
    fail "13b. gen sql: '$got' $(cat "$T/pgerr")"
  sed -e '/^       CASE WHEN m.loop_id/,/ELSE .* END$/d' -e '/^SELECT m.msg_id/s/),$/)/' "$FUNC" >"$T/gen-old.func.sh"
  got="$(gen_run "$T/gen-old.func.sh")"
  ! grep -q 'loop_id IS NOT NULL' "$T/gen-old.func.sh" && [[ "$(grep -c '^- msg ' <<<"$got")" == 7 ]] &&
    pass "13b. red control: master's SELECT (no gen column) lists all seven" || fail "13b. red control: '$got' $(cat "$T/pgerr")"
  # R7 W1: the first build's mention marker read only the card link /t/<task>
  sed -e 's#\\S\*/(t/\[0-9a-fA-F-\]{36}|issues\\?issue=\[A-Za-z0-9%-\]+): "#\\S*/t/[0-9a-fA-F-]{36}: "#' "$FUNC" >"$T/gen-w1.func.sh"
  got="$(gen_run "$T/gen-w1.func.sh")"
  ! grep -q 'issues\\?issue=' "$T/gen-w1.func.sh" && grep -q 'needs you in \\S\*/t/' "$T/gen-w1.func.sh" &&
    grep -q '^- msg 30000000-0000-4000-8000-000000000007,' <<<"$got" && grep -q '(generated, not listed: 1 mention notice(s))' <<<"$got" &&
    pass "13b. red control: the /t/-only mention marker lists the issue mention as typed" || fail "13b. red control W1: '$got' $(cat "$T/pgerr")"
fi

# --- 23. section 8: an earlier night's reflection issue still wip with no live
# lane is ended diss, once, under the flock (SPL-8745) ------------------------
RT() { printf "Lane brief: the night's reflection, night of %s (one small task, refactor, from do_spl_reflection_gather)" "$1"; }
cat >"$T/store0.json" <<EOF
{"op": "list", "result": {"issues": [
 {"key": "SPL-7977", "title": "$(RT 2026-01-10)", "status": "wip"},
 {"key": "SPL-7970", "title": "$(RT 2026-01-09)", "status": "wip"},
 {"key": "SPL-7990", "title": "$(RT 2026-01-12)", "status": "wip"},
 {"key": "SPL-7995", "title": "$(RT 2026-01-13)", "status": "wip"},
 {"key": "SPL-7996", "title": "$(RT 2026-01-14)", "status": "wip"},
 {"key": "SPL-8000", "title": "$(RT 2026-01-15)", "status": "wip"},
 {"key": "SPL-7985", "title": "a plain lane, not a reflection", "status": "wip"},
 {"key": "SPL-7960", "title": "$(RT 2026-01-08)", "status": "wip", "kind": "epic"}]}}
EOF
cat >"$T/lanes23.json" <<'EOF'
{"hub": "ok", "lanes": [
 {"agent_id": "c-5", "agent_box": "box-b", "branch": "c-5-reflection-2026-01-12", "scope": "x", "issue_key": "", "state": "live"},
 {"agent_id": "c-6", "agent_box": "box-a", "branch": "c-6-y", "scope": "y", "issue_key": "SPL-7995", "state": "live"},
 {"agent_id": "c-4", "agent_box": "box-a", "branch": "c-4-reflection-2026-01-09", "scope": "z", "issue_key": "SPL-7970", "state": "done"}]}
EOF
cat >"$T/asks23.json" <<'EOF'
{"hub": "ok", "asks": [
 {"ask_id": "a9", "state": "placing", "summary": "REFLECTION night of 2026-01-14", "topic": "reflection-2026-01-14", "placement": "claude:reflection-2026-01-14"}]}
EOF
STUBS23="${STUBS%do_spl_reflection_gather}"'
spl_reflection_claim() { :; }
spl_reflection_wip_read() { jq ".result.issues |= map(select(.status == \"wip\"))" "$T/store.json"; [[ -z "${STORE_SLOW:-}" || " ${FUNCNAME[*]} " != *" spl_reflection_stale "* ]] || sleep "$STORE_SLOW"; }
spl_reflection_asks_read() { cat "$T/asks23.json"; }
spl_desk_issue_run() {
  echo "$1 $3" >>"$T/writes.log"
  [[ "$1" == update ]] || return 0
  jq --arg k "$3" "(.result.issues[] | select(.key == \$k)).status = \"diss\"" "$T/store.json" >"$T/store.$$" && mv "$T/store.$$" "$T/store.json"
}
do_spl_reflection_gather'
run23() { local pre="$1"; shift; STUBS_SAVE="$STUBS"; STUBS="$pre$STUBS23"; run "$NIGHT_NOW" LANES_JSON="$T/lanes23.json" "$@"; STUBS="$STUBS_SAVE"; }
reset23() { reset; cp "$T/store0.json" "$T/store.json"; : >"$T/writes.log"; }
wip_of() { jq -r '.result.issues[] | select(.status == "wip") | .key' "$T/store.json" | sort | tr '\n' ' '; }
KEEP="SPL-7960 SPL-7985 SPL-7990 SPL-7995 SPL-7996 SPL-8000 "

reset23; run23 "" DRY_RUN=1
grep -q '^- SPL-7970 (night of 2026-01-09) would end diss (DRY_RUN=1): no reflection page reported' "$GF" 2>/dev/null &&
  grep -q '^- SPL-7977 (night of 2026-01-10) would end diss (DRY_RUN=1)' "$GF" && [[ "$(grep -c '^- SPL-79[0-9][0-9] (night of' "$GF")" == 2 ]] &&
  [[ ! -s "$T/writes.log" && "$(wip_of)" == "SPL-7960 SPL-7970 SPL-7977 SPL-7985 SPL-7990 SPL-7995 SPL-7996 SPL-8000 " ]] &&
  pass "23a. DRY_RUN=1 names the two stale earlier reflection issues in the gathered file and writes no issue" ||
  fail "23a. rc=$rc writes='$(cat "$T/writes.log")' $(sed -n '/^## 8/,$p' "$GF" 2>/dev/null) $(tail -5 "$T/out")"

reset23; run23 "" DRY_RUN=0
[[ $rc == 0 && "$(sort "$T/writes.log" | tr '\n' ' ')" == "comment SPL-7970 comment SPL-7977 update SPL-7970 update SPL-7977 " && "$(wip_of)" == "$KEEP" ]] &&
  grep -q '^- SPL-7977 (night of 2026-01-10) ended diss: no reflection page reported' "$GF" &&
  pass "23b. DRY_RUN=0 ends only the stale ones (comment, then diss); a live lane's (key or slug), a live ask's, tonight's, a plain and an epic issue stay wip" ||
  fail "23b. rc=$rc writes='$(cat "$T/writes.log")' wip='$(wip_of)' $(sed -n '/^## 8/,$p' "$GF" 2>/dev/null)"

reset23; run23 "" DRY_RUN=0 LANES_JSON="$T/no-such.json"
[[ ! -s "$T/writes.log" ]] && grep -q '^(not read: the fleet lane map .*: nothing ended)$' "$GF" &&
  pass "23c. the lane map not read: one (not read line, nothing ended" || fail "23c. writes='$(cat "$T/writes.log")' $(sed -n '/^## 8/,$p' "$GF" 2>/dev/null)"

# two gathers at once: each stale issue gets one comment and one diss
two23() {
  reset23
  ( run23 "$1" DRY_RUN=0 REFLECTION_FORCE=1 STORE_SLOW=2 ) & local p1=$!
  ( run23 "$1" DRY_RUN=0 REFLECTION_FORCE=1 STORE_SLOW=2 ) & local p2=$!
  wait "$p1" "$p2"
  sort "$T/writes.log" | tr '\n' ' '
}
got="$(two23 "")"
[[ "$got" == "comment SPL-7970 comment SPL-7977 update SPL-7970 update SPL-7977 " && "$(wip_of)" == "$KEEP" ]] &&
  pass "23d. two gathers at once: each stale issue is commented and ended once (the flock)" || fail "23d. writes='$got' wip='$(wip_of)'"
sed 's|^    flock -w .*$|    :|' "$PROJ_ROOT/src/bash/run/spl-reflection-gather.func.sh" >"$T/nolock.func.sh"
got="$(two23 "source $T/nolock.func.sh;")"
! grep -q 'flock -w' "$T/nolock.func.sh" && [[ "$(grep -c '^comment SPL-7977$' "$T/writes.log")" == 2 ]] &&
  pass "23d. red control: without the flock both gathers comment and end SPL-7977" || fail "23d. red control: writes='$got'"

# --- 24. section 1: the other workflows' failed and timed-out runs (SPL-9831) ---
# ghr <id> <conclusion> <created> <workflow file> <event> <workflow id>
ghr() { printf '{"id": %s, "conclusion": "%s", "created_at": "%s", "head_sha": "abcdef0123456789", "path": ".github/workflows/%s", "event": "%s", "workflow_id": %s}' "$@"; }
runs() { local IFS=,; echo "{\"workflow_runs\": [$*]}"; }
sec1() { sed -n '/^## 1/,/^## 2/p' "$GF" 2>/dev/null; }
D=2026-01-15T
runs "$(ghr 501 failure ${D}03:22:40Z 45_db-backup.yml schedule 45)" "$(ghr 502 failure ${D}12:00:00Z 30_wui.yml push 30)" \
  "$(ghr 503 failure ${D}11:00:00Z 10_ci-quality.yml push 10)" "$(ghr 504 failure ${D}11:30:00Z 50_oss.yml pull_request 50)" \
  "$(ghr 505 failure ${D}19:30:00Z 30_wui.yml push 30)" >"$T/gh/runs-failure.json"
runs "$(ghr 506 cancelled ${D}08:00:00Z 16_push.yml push 16)" "$(ghr 507 cancelled ${D}09:00:00Z 16_push.yml push 16)" >"$T/gh/runs-cancelled.json"
echo '{"jobs": [{"id": 1, "conclusion": "failure", "name": "topic heads: long run"}, {"id": 2, "conclusion": "success", "name": "backup dev"}]}' >"$T/gh/jobs-501.json"
echo '{"jobs": [{"id": 3, "conclusion": "failure", "name": "Deploy to dev"}, {"id": 4, "conclusion": "failure", "name": "Deploy to prd"}]}' >"$T/gh/jobs-502.json"
echo '{"jobs": [{"id": 5, "conclusion": "cancelled", "name": "commit links"}]}' >"$T/gh/jobs-506.json"
echo '{"jobs": [{"id": 6, "conclusion": "cancelled", "name": "superseded"}]}' >"$T/gh/jobs-507.json"
echo '{"jobs": [{"id": 5, "conclusion": "cancelled", "name": "an old timeout"}]}' >"$T/gh/jobs-499.json"
echo '{"jobs": [{"id": 6, "conclusion": "cancelled", "name": "superseded"}]}' >"$T/gh/jobs-498.json"
echo '[{"message": "The job has exceeded the maximum execution time of 5m0s"}]' >"$T/gh/ann-5.json"
echo '[{"message": "The operation was canceled."}]' >"$T/gh/ann-6.json"
h() { ghr "$1" "$2" 2026-01-14T03:00:00Z 45_db-backup.yml schedule 45; }
runs "$(h 501 failure)" "$(h 500 failure)" "$(h 499 cancelled)" "$(h 498 cancelled)" "$(h 497 failure)" "$(h 496 success)" "$(h 495 failure)" >"$T/gh/hist-45.json"
OTHER="- run 502  ${D}12:00:00Z  abcdef01  30_wui.yml (push)  Deploy to dev; Deploy to prd
- run 506  ${D}08:00:00Z  abcdef01  16_push.yml (push)  commit links (timeout)
- run 501  ${D}03:22:40Z  abcdef01  45_db-backup.yml (schedule, 4 red in a row)  topic heads: long run"
oth() { sec1 | sed -n '/^Other workflows, failed or timed-out runs on master:$/,$p' | grep -E '^(- |\()'; }

reset; : >"$T/gh.log"; run "$NIGHT_NOW"
[[ $rc == 0 && "$(oth)" == "$OTHER" ]] && grep -q '^- run 9001 .* wui-e2e' <<<"$(sec1)" &&
  pass "24. section 1 lists the other workflows' failed and timed-out master runs, a scheduled one with its red row" || fail "24. rc=$rc $(sec1)"
grep -q "status=failure&created=2026-01-14T19:30:00Z\.\.${D}19:30:00Z&" "$T/gh.log" && grep -q "workflows/45/runs.*created=%3C%3D${D}03:22:40Z&" "$T/gh.log" &&
  pass "24. it asks GitHub for the window only, and for the row up to that run" || fail "24. asked: $(cat "$T/gh.log")"

reset; run "$NIGHT_NOW" GH_FAIL='status=cancelled'
[[ $rc == 0 && "$(oth)" == "(not read: the cancelled runs were not listed: gh: Server Error (HTTP 502))" ]] &&
  pass "24c. a run list not read is one (not read: why) line, never a short list" || fail "24c. list: rc=$rc $(sec1)"
reset; run "$NIGHT_NOW" GH_FAIL='runs/50[16]/jobs|workflows/45/'
[[ $rc == 0 ]] && grep -qxF -- "- run 501  ${D}03:22:40Z  abcdef01  45_db-backup.yml (schedule, row not read: gh: Server Error (HTTP 502))  (failed job not read: gh: Server Error (HTTP 502))" <<<"$(oth)" &&
  grep -qxF "(not read: the jobs of 1 cancelled run(s): a timeout among them is not listed)" <<<"$(oth)" && ! grep -q 'run 506' <<<"$(oth)" &&
  pass "24c. a run's jobs, a cancelled run's jobs and the row not read each say so; the run stays listed" || fail "24c. jobs: rc=$rc $(sec1)"

mapfile -t HUNDRED < <(for i in $(seq 501 -1 402); do h "$i" failure; echo; done)
runs "${HUNDRED[@]}" >"$T/gh/hist-45.json"
reset; run "$NIGHT_NOW"
grep -qF '45_db-backup.yml (schedule, at least 100 red in a row)' <<<"$(oth)" &&
  pass "24d. no green among the 100 runs read: at least 100 red in a row" || fail "24d. $(sec1)"

rm -f "$T/gh/"*; reset; run "$NIGHT_NOW"
[[ $rc == 0 && "$(oth)" == "(none)" ]] && pass "24b. no other failed run: (none)" || fail "24b. rc=$rc $(sec1)"

# --- 25. section 1 reads every gate run of the window (SPL-10232) -----------------
G="$T/gate"; mkdir -p "$G/bin" "$G/app/csi-spl-iac"
cat >"$G/app/csi-spl-iac/run" <<'EOF'
#!/bin/bash
do_log() { echo "$*"; }
source "$REAL_IAC/src/bash/run/report-ci-gate.func.sh"; "$2"
EOF
# gh: the newest <limit> of $G/runs.json created in the asked window
cat >"$G/bin/gh" <<'EOF'
#!/bin/bash
sub="$1"; url="$2"; q=.; lim=20; win=0000..9999
while (($#)); do case "$1" in --jq) q="$2"; shift ;; --limit) lim="$2"; shift ;; --created) win="$2"; shift ;; esac; shift; done
[[ -z "${GH_FAIL:-}" || ! "$sub $url" =~ $GH_FAIL ]] || { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
case "$sub $url" in
  run*) jq --arg s "${win%..*}" --arg u "${win#*..}" --argjson n "$lim" '[.[] | select(.createdAt >= $s and .createdAt <= $u)][:$n]' "$G/runs.json" | jq -r "$q" ;;
  */jobs) if [[ "$url" == */runs/7/jobs ]]; then echo '{"jobs": [{"id": 70, "conclusion": "failure", "name": "wui-e2e"}]}'; else echo '{"jobs": []}'; fi ;;
  */logs) echo "2026-01-14T20:00:00Z FAIL: a shard" ;;
  *) echo '[]' | jq -r "$q" ;;
esac
EOF
chmod +x "$G/bin/gh" "$G/app/csi-spl-iac/run"
# gate <n>: n runs in the window, newest first, the 5th oldest (id 7) failed; one older failed run
gate() { jq -n --argjson n "$1" '("2026-01-15T19:00:00Z" | fromdate) as $t | # UTC in, UTC out
  [range($n) | {databaseId: (if . == $n - 5 then 7 else . + 1000 end), conclusion: (if . == $n - 5 then "failure" else "success" end),
    createdAt: ($t - . * 60 | todate), headSha: "abcdef0123456789", headBranch: "master", event: "push"}]
  + [{databaseId: 6, conclusion: "failure", createdAt: "2026-01-14T10:00:00Z", headSha: "abcdef0123456789", headBranch: "master", event: "push"}]' >"$G/runs.json"; }
# sec1g [VAR=value]...: the gate list, as section 1 makes it
sec1g() { env "$@" G="$G" REAL_IAC="$APP_ROOT/csi-spl-iac" APP_PATH="$G/app" CI_GATE_WORKFLOW_FILE="$G/none" PATH="$G/bin:$PATH" bash -c 'do_log() { :; }; source "$1"
  s=2026-01-14T19:30:00Z u=2026-01-15T19:30:00Z
  out="$(spl_reflection_ci_report "$s" "$u" 2>&1)" || { echo "(not read: $out)"; exit 0; }
  spl_reflection_ci_reds "$s" "$u" <<<"$out"' _ "$FUNC"; }
RED7='abcdef01  wui-e2e  || FAIL: a shard'
gate 120; got="$(sec1g)"
[[ "$got" == "- run 7  2026-01-15T17:05:00Z  $RED7" ]] &&
  pass "25. 120 gate runs in the window: the failed one among the oldest 20 is listed" || fail "25. $got"
got="$(sec1g GH_FAIL='^run')"
[[ "$got" == "(not read: "*"HTTP 502"* && "$got" != *"(none)"* ]] && pass "25e. a run list not read says so" || fail "25e. list: $got"
got="$(sec1g GH_FAIL='runs/7/jobs')"
[[ "$got" == "(not read: the jobs of run 7, 2026-01-15T17:05:00Z, abcdef01, concluded failure)" ]] &&
  pass "25e. a failed run whose jobs are not read is named, never (none)" || fail "25e. jobs: $got"
gate 0; got="$(sec1g)"; [[ "$got" == "(none)" ]] && pass "25b. no gate run in the window: (none)" || fail "25b. $got"
gate 100; got="$(sec1g)"; [[ "$got" == "- run 7  2026-01-15T17:25:00Z  $RED7" ]] && pass "25c. exactly 100 runs: listed, no cap line" || fail "25c. $got"
gate 1000; got="$(sec1g CI_GATE_RUNS=120)"
[[ "$got" == "(not read: any run created before 2026-01-15T17:01:00Z: the list stopped at its cap of 120 runs)" ]] &&
  pass "25d. a list cut at its cap says from when on it read, never (none)" || fail "25d. cap: $got"

# --- 26. the cost of this file (SPL-10288) ----------------------------------------
[[ "$dirnames" -gt 0 && "$dirnames" -le 30 ]] && pass "26. a dry run started $dirnames dirname (bound 30): only the run files it needs are loaded" ||
  fail "26. a dry run started $dirnames dirname (bound 30): is IN_ORC_RUN set?"
[[ ! -s "$T/missing" ]] && pass "26. no run called a function that IN_ORC_RUN does not load" || fail "26. not loaded: $(sort -u "$T/missing" | tr '\n' ' ')"

# --- 27. the night claim on the hub (SPL-9734 step 1) ----------------------------
CLAIM_ID="$(fn spl_reflection_ask_id "$NIGHT" reflection-claim)"
# 27a. first DRY_RUN=0 run puts reflection-claim:<night> and closes it at once
reset
run "$NIGHT_NOW" DRY_RUN=0
[[ $rc == 0 ]] && grep -q "^hub put .*--id $CLAIM_ID .*--role reflection-claim " "$T/calls.log" &&
  grep -q "^hub done .*--id $CLAIM_ID " "$T/calls.log" &&
  [[ "$(jq -r --arg i "$CLAIM_ID" '.[$i] | "\(.state) \(.closed_by)"' "$T/hub-asks.json")" == "done c-002@box-a" ]] &&
  pass "27a. first DRY_RUN=0 run puts claim ${CLAIM_ID:0:8} (reflection-claim:$NIGHT) and closes it done" ||
  fail "27a. claim: rc=$rc $(cat "$T/calls.log") $(cat "$T/hub-asks.json" 2>/dev/null)"

# 27b. second DRY_RUN=0 run with another REFLECTION_STATE: stops with OK, gathers nothing, judges nothing, queues nothing
: >"$T/calls.log"; rm -f "$T/reads"; rm -rf "$T/spool/dispatch/reflection" "$T/briefs"
run "$NIGHT_NOW" DRY_RUN=0 REFLECTION_STATE="$T/stamp2" BREAK='spl_reflection_stale() { echo stale >>"$T/reads"; }'
[[ $rc == 0 && ! -e "$T/reads" && ! -e "$GF" && ! -e "$T/briefs/$SLUG.md" && ! -e "$T/stamp2" ]] &&
  ! grep -q '^qop ' "$T/calls.log" && [[ "$(grep -c '^OK reflection: ' "$T/out")" == 1 ]] &&
  grep -q "the night of $NIGHT is already claimed by c-002@box-a" "$T/out" &&
  pass "27b. second run with another REFLECTION_STATE: one OK line naming night and holder, nothing gathered/judged/queued" ||
  fail "27b. second run: rc=$rc reads=$(cat "$T/reads" 2>/dev/null) $(cat "$T/out")"

# 27c. DRY_RUN=1 writes no claim
reset
run "$NIGHT_NOW" DRY_RUN=1
[[ $rc == 0 ]] && ! grep -q '^hub ' "$T/calls.log" &&
  pass "27c. DRY_RUN=1 writes no claim" || fail "27c. dry: rc=$rc $(cat "$T/calls.log")"

# 27d. hub failure / bad answer at claim: clear FATAL before any gathering, nothing queued
for mode in "HUB_PUT_FAIL=1" "HUB_PUT_BAD=1"; do
  reset; rm -f "$T/reads"
  run "$NIGHT_NOW" DRY_RUN=0 "$mode"
  [[ $rc != 0 && ! -e "$T/reads" && ! -e "$GF" && ! -e "$T/stamp" ]] && ! grep -q '^qop ' "$T/calls.log" &&
    grep -q '^FATAL reflection:' "$T/out" &&
    pass "27d. $mode: clear FATAL before any gathering, no claim assumed" ||
    fail "27d. $mode: rc=$rc $(cat "$T/out")"
done

# 27e. claim < 60 min old with NO queued ask: still stops; >= 60 min old with NO queued ask: goes on
reset
run "$NIGHT_NOW" DRY_RUN=0 BREAK='spl_reflection_gather_md() { return 1; }'
[[ $rc != 0 ]] || fail "27e. setup failed"
: >"$T/calls.log"; rm -f "$T/reads" "$T/stamp" "$GF"
run "$NIGHT_NOW" DRY_RUN=0 CLAIM_AGE=3599 REFLECTION_STATE="$T/stamp2"
[[ $rc == 0 && ! -e "$T/reads" && ! -e "$GF" ]] && ! grep -q '^qop ' "$T/calls.log" &&
  grep -q "the night of $NIGHT is already claimed by c-002@box-a" "$T/out" &&
  pass "27e. claim < 60 min old (3599 s) and nothing queued: stops with OK, gathers and queues nothing" ||
  fail "27e. <60m: rc=$rc $(cat "$T/out")"

: >"$T/calls.log"; rm -f "$T/reads"
run "$NIGHT_NOW" DRY_RUN=0 CLAIM_AGE=3600 ASKS_HUB_TRIES=1 HUB_LIST_FAIL=1 REFLECTION_STATE="$T/stamp2"
[[ $rc != 0 && ! -e "$T/reads" && ! -e "$GF" ]] && grep -q '^FATAL reflection:' "$T/out" &&
  pass "27e. claim >= 60 min old but asks list unreachable: FATAL before gathering" ||
  fail "27e. list fail: rc=$rc $(cat "$T/out")"

: >"$T/calls.log"; rm -f "$T/reads"
run "$NIGHT_NOW" DRY_RUN=0 CLAIM_AGE=3600 REFLECTION_STATE="$T/stamp2"
[[ $rc == 0 && -s "$GF" ]] && grep -q '^qop queue ' "$T/calls.log" &&
  pass "27e. claim >= 60 min old (3600 s) and no queued ask: failed run retried, gathers and queues" ||
  fail "27e. >=60m retry: rc=$rc $(cat "$T/out")"

# 27f. claim >= 60 min old WITH a queued ask for the night: stops
: >"$T/calls.log"; rm -f "$T/reads" "$T/spool/dispatch/reflection/$NIGHT.md"
run "$NIGHT_NOW" DRY_RUN=0 CLAIM_AGE=3600 REFLECTION_STATE="$T/stamp3"
[[ $rc == 0 && ! -e "$T/reads" && ! -e "$GF" ]] && ! grep -q '^qop ' "$T/calls.log" &&
  grep -q "the night of $NIGHT is already claimed by c-002@box-a" "$T/out" &&
  pass "27f. claim >= 60 min old with queued ask: stops with OK, gathers and queues nothing" ||
  fail "27f. >=60m queued: rc=$rc $(cat "$T/out")"

# 27g. two concurrent DRY_RUN=0 runs in the same second (two OS users / state files): exactly one gathers and queues
reset
( run "$NIGHT_NOW" DRY_RUN=0 REFLECTION_STATE="$T/stamp-u1" REFLECTION_DIR="$T/d1"; echo "$rc" >"$T/rc1" ) & p1=$!
( run "$NIGHT_NOW" DRY_RUN=0 REFLECTION_STATE="$T/stamp-u2" REFLECTION_DIR="$T/d2"; echo "$rc" >"$T/rc2" ) & p2=$!
wait "$p1" "$p2"
[[ "$(cat "$T/rc1")" == 0 && "$(cat "$T/rc2")" == 0 && "$(grep -c '^qop queue ' "$T/calls.log")" == 1 ]] &&
  { [[ -s "$T/d1/$NIGHT.md" && ! -e "$T/d2/$NIGHT.md" ]] || [[ -s "$T/d2/$NIGHT.md" && ! -e "$T/d1/$NIGHT.md" ]]; } &&
  pass "27g. two concurrent DRY_RUN=0 runs: both rc 0, exactly one gathers and queues" ||
  fail "27g. concurrent: rc=$(cat "$T/rc1")/$(cat "$T/rc2") qops=$(grep -c '^qop queue ' "$T/calls.log")"

echo "---"
[[ $fails == 0 ]] && echo "spl-reflection-gather: all passed" || echo "spl-reflection-gather: $fails FAILED"
exit $((fails > 0))
