#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_prompts_sys_export (SPL-7088 step 2) on a local bare origin
# (real git, no network), a stub doc export (PROMPTS_SYS_EXPORT_CMD writes
# $T/docs/<path> over each map row it is given) and a stub send
# (PROMPTS_SYS_SEND records its args and the body).
#   1. No change: no branch, no note, "no change", the stamp is written; the
#      export got the prompt rows only (not the guide row, not another tenant).
#   2. A changed doc, DRY_RUN=0: ONE branch prompts-sys/<stamp> on origin with
#      ONE commit holding that file and the release note, master untouched,
#      ONE note to the holder naming the branch, its head and the file.
#   3. That branch still open: the next due run does nothing (no export, no
#      branch, no note). RED CONTROL: the same run with the open-branch check
#      stubbed out makes a second branch.
#   4. The branch landed on master (rebased, a new sha): the next run is not
#      blocked and finds no change.
#   5. A claude-md fragment changed: the CLAUDE.md fixture is re-pinned in the
#      same commit (render + personal tail), equal to a fresh render.
#   6. Gates: not due inside the interval; interval 0 = off; DRY_RUN=1 pushes
#      nothing; a standby box does nothing (RED CONTROL: the same lease read on
#      the holder's box runs); a stale lease does nothing.
#   7. The manifest row runs the cron script hourly, marked desk; the cnf key
#      ships 0, and a run on the shipped cnf (no env interval) is off.
#   8. R7 W1: an export that leaves a file empty, blank, stamp-only (front
#      matter + "# title" + the "> Generated from qto doc" line) or deleted is
#      refused rc 1: no branch, no note, no stamp. RED CONTROL: without the
#      guard the stamp-only file is pushed. One body line passes.
#   9. R7 W2: a held $st/run.lock makes a second (dry) run touch nothing (RED
#      CONTROL: without the flock it exports). Two runs from two clones race:
#      both saw no open branch, the later push loses the shared claim
#      refs/prompts-sys-claims/<n>, ONE branch (RED CONTROL: a claim number
#      per run lets both push, two branches).
#  10. SPL-8292: the export's push runs no pre-push hook (a stub hook in the
#      repo records every call): a doc hand-off branch never queues a gate
#      part on the box's gate slots. RED CONTROL: the same push without
#      --no-verify calls the hook. The land of that branch to master (a
#      normal push of refs/heads/master) still calls the hook.
#  11. SPL-8292 (R7 W1): before that push the export runs the worktree's own
#      do_check_pre_push with PRE_PUSH_REF=review (the scans, no slot part)
#      on the commit; a stub csi-spl-iac/run in the seed records the call and
#      fails on a planted marker. A failed scan, or a tree with no ./run to
#      scan with, pushes nothing: no branch, no claim, no note, no stamp. A
#      caller's PRE_PUSH_*, HYGIENE_* and SEC_* never reach the scan.
#      RED CONTROL: without the scan the planted file is pushed.
#  13. SPL-9462: the claims are read from the remote, never from local refs. A
#      plain "git fetch --prune" of the clone during the run (it deletes the
#      local claim refs) does not stop the push: claim n+1. A failed read, at
#      the start or before the push, is FATAL, never "claim 1". A claim lost
#      at the push names its sha and date; a push refused for another reason
#      never says "a concurrent run".
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
NOW=1796287000
SI=csi-spl-orc/src/bash/features/spool-install
CMD=csi-spl-orc/src/bash/features/spawn-agents/assets/commands/riname.md
RULE=$SI/assets/claude/claude-md/20-spawn-an-agent.md
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# The origin: a map with two prompt rows, a guide row and another tenant's
# prompt row; the files; the real spool-install renderer, assets and fixture.
S="$T/seed"; mkdir -p "$S/csi-spl-doc/doc/md" "$(dirname "$S/$CMD")" "$S/$SI/steps" "$S/$SI/tests"
cp -r "$PROJ_ROOT/src/bash/features/spool-install/assets" "$S/$SI/assets"
cp "$PROJ_ROOT/src/bash/features/spool-install/steps/y4-claude-config.py" "$S/$SI/steps/"
cp "$PROJ_ROOT/src/bash/features/spool-install/tests/claude-md-today.fixture.md" \
  "$PROJ_ROOT/src/bash/features/spool-install/tests/test-claude-config.sh" "$S/$SI/tests/"
printf '# riname\n\nRename the window.\n' >"$S/$CMD"
printf '# guide\n' >"$S/csi-spl-doc/doc/md/guide.md"
mkdir -p "$S/csi-spl-iac" && cat >"$S/csi-spl-iac/run" <<E
#!/bin/bash
echo "scan \$* ref=\${PRE_PUSH_REF:-} base=\${PRE_PUSH_BASE:-} env=\$(compgen -e | grep -E '^(PRE_PUSH|HYGIENE|SEC)_' | LC_ALL=C sort | paste -sd,) head=\$(git rev-parse HEAD)" >>"$T/scan.log"
! git grep -q PLANTED-MARKER HEAD -- ':(top)' ':(top,exclude)csi-spl-iac/run' || { echo "FATAL pre-push: 1 part(s) FAILED"; exit 1; }
E
chmod +x "$S/csi-spl-iac/run"
printf 'aaaa0001\t%s\tt1\tfi\nbbbb0002\t%s\tt1\ncccc0003\tcsi-spl-doc/doc/md/guide.md\tt1\ndddd0004\t%s\tcsitea\n' \
  "$CMD" "$RULE" "$CMD" >"$S/csi-spl-doc/doc/md/qto-docs.tsv"
git -C "$S" init -q -b master && git -C "$S" add -A && git -C "$S" -c user.name=t -c user.email=t@example.com commit -qm seed
git clone -q --bare "$S" "$T/origin.git"
git clone -q "$T/origin.git" "$T/repo"

# The docs as the hub holds them: start equal to the files.
mkdir -p "$T/docs/$(dirname "$CMD")" "$T/docs/$(dirname "$RULE")"
cp "$S/$CMD" "$T/docs/$CMD"; cp "$S/$RULE" "$T/docs/$RULE"
cat >"$T/export" <<E
#!/bin/bash
echo "export \$(cut -f2 "\$2" | paste -sd ' ')" >>"$T/export.log"
cut -f2 "\$2" | while read -r p; do cp "$T/docs/\$p" "\$1/\$p"; done
E
cat >"$T/send" <<E
#!/bin/bash
echo "send \$*" >>"$T/send.log"
while [ \$# -gt 0 ]; do [ "\$1" = --body-file ] && cp "\$2" "$T/sent.body"; shift; done
echo '{"delivery":"local","msg_id":"0a1b2c3d-0000-4000-8000-000000000002"}'
E
chmod +x "$T/export" "$T/send"
mkdir -p "$T/spool/dispatch"

lease() { echo "c-002@box-a $((${1:-$NOW} - 30))" >"$T/spool/dispatch/lease"; }
run() {
  SNIPPET="${SNIP:-do_spl_prompts_sys_export}" IN_ORC_RUN=spl-prompts-sys-export in_orc SPOOL_ROOT="$T/spool" \
    PROMPTS_SYS_BOX=box-a PROMPTS_SYS_REPO="$T/repo" PROMPTS_SYS_STATE_DIR="$T/state" PROMPTS_SYS_INTERVAL_H=2 \
    PROMPTS_SYS_EXPORT_CMD="$T/export" PROMPTS_SYS_SEND="$T/send" PROMPTS_SYS_GIT_NAME=t PROMPTS_SYS_GIT_EMAIL=t@example.com \
    "$@" 2>&1
}
clean() { rm -f "$T/send.log" "$T/export.log" "$T/sent.body"; }
branches() { git -C "$T/origin.git" for-each-ref --format='%(refname:short)' refs/heads/prompts-sys/; }
nb() { branches | grep -c . ; }
sends() { [ -f "$T/send.log" ] && wc -l <"$T/send.log" || echo 0; }
M0="$(git -C "$T/origin.git" rev-parse master)"

# 1. no change
lease; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$NOW)"; rc=$?
[ "$rc" = 0 ] && [ "$(nb)" = 0 ] && [ "$(sends)" = 0 ] && grep -q "OK prompts-sys-export: no change" <<<"$out" \
  && [ "$(cat "$T/state/last-run")" = "$NOW" ] && pass "1. no change: no branch, no note, the stamp written" || fail "1. (rc=$rc nb=$(nb)): $out"
grep -qx "export $CMD $RULE" "$T/export.log" && pass "1. the export got the two t1 prompt rows only" || fail "1. map: $(cat "$T/export.log")"

# 2. a changed doc
printf '# riname\n\nRename the window, keep the id.\n' >"$T/docs/$CMD"
N2=$((NOW + 7200)); lease $N2; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N2)"; rc=$?
B="$(branches)"; H="$(git -C "$T/origin.git" rev-parse "$B" 2>/dev/null)"
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] && [ "$B" = "prompts-sys/$(date -u -d "@$N2" +%Y%m%dT%H%M%SZ)" ] \
  && [ "$(git -C "$T/origin.git" rev-parse master)" = "$M0" ] \
  && pass "2. a change: one branch $B on origin, master untouched" || fail "2. (rc=$rc branches=$B): $out"
[ "$(git -C "$T/origin.git" rev-list --count "master..$B")" = 1 ] && [ "$(git -C "$T/origin.git" diff --name-only master "$B")" = "$CMD" ] \
  && grep -q '^Lay-What: ' <<<"$(git -C "$T/origin.git" log -1 --format=%B "$B")" \
  && grep -q '^docs(orc, SPL-7088): regenerate 1 fleet prompt file(s) from t1 /prompts/sys$' <<<"$(git -C "$T/origin.git" log -1 --format=%s "$B")" \
  && pass "2. one commit, the one file, the subject cites the issue, a release note" || fail "2. commit: $(git -C "$T/origin.git" log -1 --stat "$B" 2>&1)"
[ "$(sends)" = 1 ] && grep -q -- "--from c-002 --to c-002 --kind note --task prompts-sys-export --no-ask" "$T/send.log" \
  && grep -q "branch $B (head $H)" "$T/sent.body" && grep -qx -- "- $CMD" "$T/sent.body" \
  && grep -q "OK prompts-sys-export: pushed $B (head $H), note sent to c-002" <<<"$out" \
  && pass "2. one note to the holder: the branch, its head, the file" || fail "2. note: $(cat "$T/send.log" "$T/sent.body" 2>&1)"

# 3. the branch is open
N3=$((N2 + 7200)); lease $N3; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N3)"; rc=$?
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] && [ "$(sends)" = 0 ] && [ ! -f "$T/export.log" ] \
  && grep -q "branch $B (head $H) is not landed yet; one open branch at a time, nothing done" <<<"$out" \
  && pass "3. an open earlier branch: nothing exported, no branch, no note" || fail "3. (rc=$rc nb=$(nb)): $out"
clean; out="$(SNIP='_spl_pse_open_branch() { return 1; }; do_spl_prompts_sys_export' run DRY_RUN=0 PROMPTS_SYS_NOW=$((N3 + 1)))"
[ "$(nb)" = 2 ] && pass "3. RED CONTROL: without the open-branch check a second branch is made" || fail "3. red control (nb=$(nb)): $out"
git -C "$T/origin.git" for-each-ref --format='%(refname)' refs/heads/prompts-sys/ | grep -v "/$B\$" | while read -r r; do git -C "$T/origin.git" update-ref -d "$r"; done
git -C "$T/repo" fetch -q --prune origin '+refs/heads/prompts-sys/*:refs/remotes/origin/prompts-sys/*'

# 4. landed (rebased onto a newer master: a new sha, the same patch)
git -C "$T/repo" checkout -q -b land origin/master && echo x >"$T/repo/other.txt" && git -C "$T/repo" add other.txt \
  && git -C "$T/repo" -c user.name=t -c user.email=t@example.com commit -qm other \
  && git -C "$T/repo" -c user.name=t -c user.email=t@example.com cherry-pick "origin/$B" >/dev/null \
  && git -C "$T/repo" push -q origin land:master && git -C "$T/repo" checkout -q --detach && git -C "$T/repo" branch -qD land
N4=$((N3 + 7200)); lease $N4; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N4)"; rc=$?
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] && grep -q "OK prompts-sys-export: no change" <<<"$out" && ! grep -q "not landed" <<<"$out" \
  && pass "4. the branch landed (rebased): not blocking, no change" || fail "4. (rc=$rc): $out"

# 5. a claude-md fragment changed: the fixture is re-pinned
sed '0,/standing order/s//STANDING ORDER/' "$S/$RULE" >"$T/docs/$RULE"
N5=$((N4 + 7200)); lease $N5; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N5)"; rc=$?
B5="$(branches | grep -v "^$B\$")"
F="$(git -C "$T/origin.git" diff --name-only master "$B5" | sort | paste -sd ' ')"
mkdir -p "$T/r5/.claude" "$T/a5" && git -C "$T/origin.git" archive "$B5" "$SI" | tar -x -C "$T/a5" \
  && mapfile -t V5 < <(sed -n '/TODAY_VALS=(/,/)/p' "$S/$SI/tests/test-claude-config.sh" | sed 's/.*TODAY_VALS=(//; s/).*//' | tr -s ' \n' '\n' | sed '/^$/d') \
  && [ "${#V5[@]}" = 7 ] && python3 "$T/a5/$SI/steps/y4-claude-config.py" "$T/a5/$SI/assets/claude" "$T/r5" 0 0 "${V5[@]}" >/dev/null 2>&1
[ "$rc" = 0 ] && [ "$F" = "$RULE $SI/tests/claude-md-today.fixture.md" ] \
  && cmp -s <(cat "$T/r5/.claude/CLAUDE.md"; sed -n '/^<!-- fragment org\/55-personal -->$/,$p' "$S/$SI/tests/claude-md-today.fixture.md") "$T/a5/$SI/tests/claude-md-today.fixture.md" \
  && grep -q 'STANDING ORDER' "$T/a5/$SI/tests/claude-md-today.fixture.md" \
  && pass "5. a claude-md change re-pins the fixture in the same commit (render + personal tail)" || fail "5. (rc=$rc files=$F): $out"

# 6. gates
lease $((N5 + 600)); clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$((N5 + 600)))"
[ "$(sends)" = 0 ] && [ ! -f "$T/export.log" ] && grep -q "not due (last run 10 min ago, every 2 h)" <<<"$out" \
  && pass "6. inside the interval: not due" || fail "6. not due: $out"
clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N5 PROMPTS_SYS_INTERVAL_H=0)"
[ ! -f "$T/export.log" ] && grep -q "off (interval_hours 0)" <<<"$out" && pass "6. interval 0: off" || fail "6. off: $out"
git -C "$T/origin.git" update-ref -d "refs/heads/$B5"; git -C "$T/repo" fetch -q --prune origin '+refs/heads/prompts-sys/*:refs/remotes/origin/prompts-sys/*'
N6=$((N5 + 7200)); lease $N6; clean; out="$(run PROMPTS_SYS_NOW=$N6)"
[ "$(nb)" = 1 ] && [ "$(sends)" = 0 ] && grep -q "DRY_RUN would push prompts-sys/.* with 2 file(s)" <<<"$out" \
  && pass "6. DRY_RUN=1: names the branch and files, pushes nothing" || fail "6. dry run (nb=$(nb)): $out"
echo "c-002@box-b $((N6 - 30))" >"$T/spool/dispatch/lease"; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N6)"
[ "$(nb)" = 1 ] && [ ! -f "$T/export.log" ] && grep -q "held on box-b (c-002@box-b): its box runs, not box-a" <<<"$out" \
  && pass "6. a standby box: nothing done" || fail "6. standby: $out"
clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N6 PROMPTS_SYS_BOX=box-b)"
[ "$(nb)" = 2 ] && pass "6. RED CONTROL: the same lease read on box-b runs and pushes" || fail "6. red control: $out"
echo "c-002@box-a $((N6 - 181))" >"$T/spool/dispatch/lease"; clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N6)"
[ ! -f "$T/export.log" ] && grep -q "older than 180s" <<<"$out" && pass "6. a stale lease: nothing done" || fail "6. stale: $out"

# A fresh start for 8 and 9: no prompts-sys branch on origin, the docs equal
# the files again, a fresh state dir per case (never "not due").
reset_origin() {
  git -C "$T/origin.git" for-each-ref --format='%(refname)' refs/heads/prompts-sys/ | while read -r r; do git -C "$T/origin.git" update-ref -d "$r"; done
  git -C "$T/repo" fetch -q --prune origin '+refs/heads/prompts-sys/*:refs/remotes/origin/prompts-sys/*'
  git -C "$T/origin.git" show "master:$CMD" >"$T/docs/$CMD"; git -C "$T/origin.git" show "master:$RULE" >"$T/docs/$RULE"
}
N8=$((N6 + 7200)); lease $N8

# 8. R7 W1: a deleted, empty or stamp-only export is refused, nothing pushed
STAMP_ONLY="$(printf -- '---\nname: riname\n---\n\n# riname\n\n> Generated from qto doc `aaaa0001`; edit it there. Workspace `t1`.\n\n  \n')"
for c in empty blank stamp deleted; do
  reset_origin; clean
  case $c in
    empty) : >"$T/docs/$CMD" ;;
    blank) printf '\n   \n\t\n' >"$T/docs/$CMD" ;;
    stamp) printf '%s\n' "$STAMP_ONLY" >"$T/docs/$CMD" ;;
    deleted) ;;
  esac
  EX="$T/export"; [ $c = deleted ] && EX="$T/export-del"
  printf '#!/bin/bash\n"%s" "$@" && rm -f "$1/%s"\n' "$T/export" "$CMD" >"$T/export-del"; chmod +x "$T/export-del"
  out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state8-$c" PROMPTS_SYS_EXPORT_CMD="$EX")"; rc=$?
  [ "$rc" = 1 ] && [ "$(nb)" = 0 ] && [ "$(sends)" = 0 ] && [ ! -f "$T/state8-$c/last-run" ] \
    && grep -q "FATAL prompts-sys-export: the export left a deleted, empty or stamp-only file, nothing committed: $CMD" <<<"$out" \
    && pass "8. export $c: refused rc 1, no branch, no note" || fail "8. $c (rc=$rc nb=$(nb)): $out"
done
reset_origin; clean; printf '%s\n' "$STAMP_ONLY" >"$T/docs/$CMD"
out="$(SNIP='_spl_pse_bodies() { return 0; }; do_spl_prompts_sys_export' run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state8-red")"
[ "$(nb)" = 1 ] && pass "8. RED CONTROL: without the body guard the stamp-only file is pushed" || fail "8. red control (nb=$(nb)): $out"
reset_origin; clean; printf '%s\nKeep the id.\n' "$STAMP_ONLY" >"$T/docs/$CMD"
out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state8-ok")"; rc=$?
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] && pass "8. the same file with one body line passes the guard and is pushed" || fail "8. body (rc=$rc nb=$(nb)): $out"

# 9. R7 W2: one run per state dir; one open branch across runs, by claim
reset_origin; clean; printf '# riname\n\nRename it, race.\n' >"$T/docs/$CMD"
mkdir -p "$T/state9-lock"; exec 9>>"$T/state9-lock/run.lock"
flock -n 9
out="$(run PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state9-lock")"; rc=$?
[ "$rc" = 0 ] && [ ! -f "$T/export.log" ] && grep -q "another run holds $T/state9-lock/run.lock, nothing done" <<<"$out" \
  && pass "9. a held run.lock: a second (dry) run touches nothing" || fail "9. lock (rc=$rc): $out"
clean; out="$(SNIP='flock() { return 0; }; do_spl_prompts_sys_export' run PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state9-lock")"
[ -f "$T/export.log" ] && pass "9. RED CONTROL: without the flock the second run exports into the shared worktree" || fail "9. lock red control: $out"
exec 9>&-

# Two boxes race: run A fetches and saw no open branch, then (inside its
# export) run B, another clone and state dir, pushes; A's push must lose.
git clone -q "$T/origin.git" "$T/repo2"
cat >"$T/export-race" <<E
#!/bin/bash
"$T/export" "\$@" && touch "$T/race.started" && for _ in \$(seq 300); do [ -f "$T/race.go" ] && exit 0; sleep 0.1; done; exit 1
E
chmod +x "$T/export-race"
race() {
  reset_origin; clean; rm -f "$T/race.started" "$T/race.go"; rm -rf "$T/state9-a" "$T/state9-b"
  printf '# riname\n\nRename it, race.\n' >"$T/docs/$CMD"
  SNIP="$1" run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state9-a" PROMPTS_SYS_EXPORT_CMD="$T/export-race" >"$T/race.a" &
  local pa=$!
  for _ in $(seq 300); do [ -f "$T/race.started" ] && break; sleep 0.1; done
  SNIP="$1" run DRY_RUN=0 PROMPTS_SYS_NOW=$((N8 + 1)) PROMPTS_SYS_STATE_DIR="$T/state9-b" PROMPTS_SYS_REPO="$T/repo2" >"$T/race.b"
  RB=$?; touch "$T/race.go"; wait "$pa"; RA=$?
}
race do_spl_prompts_sys_export
[ "$RA" = 0 ] && [ "$RB" = 0 ] && [ "$(nb)" = 1 ] && [ "$(branches)" = "prompts-sys/$(date -u -d "@$((N8 + 1))" +%Y%m%dT%H%M%SZ)" ] \
  && grep -q "a concurrent run claimed the next prompts-sys branch first" "$T/race.a" && [ ! -f "$T/state9-a/last-run" ] \
  && pass "9. two racing runs: the later push loses its claim, ONE open branch" || fail "9. race (A=$RA B=$RB nb=$(nb)): $(cat "$T/race.a" "$T/race.b")"
race '_spl_pse_next_claim() { printf %s "$$"; }; do_spl_prompts_sys_export'
[ "$(nb)" = 2 ] && pass "9. RED CONTROL: without the shared claim number both runs push, two open branches" || fail "9. race red control (nb=$(nb)): $(cat "$T/race.a" "$T/race.b")"

# 10. SPL-8292: the export push does not run the pre-push hook (the gate);
# the land of its branch to master does.
HK="$(cd "$T/repo" && cd "$(git rev-parse --git-common-dir)" && pwd)/hooks"
mkdir -p "$HK" && cat >"$HK/pre-push" <<E
#!/bin/bash
{ echo "hook \$*"; cat; } >>"$T/hook.log"
E
chmod +x "$HK/pre-push"
reset_origin; clean; rm -f "$T/hook.log"; printf '# riname\n\nRename it, no gate.\n' >"$T/docs/$CMD"
out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state10")"; rc=$?
B10="$(branches)"
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] && [ ! -f "$T/hook.log" ] \
  && pass "10. the export push runs no pre-push hook: no gate run, no gate slot" || fail "10. (rc=$rc nb=$(nb) hook=$(cat "$T/hook.log" 2>/dev/null)): $out"
git -C "$T/repo" fetch -q origin "refs/heads/$B10" && git -C "$T/repo" push -q origin FETCH_HEAD:refs/heads/master
grep -q ' refs/heads/master ' "$T/hook.log" 2>/dev/null \
  && pass "10. the land of $B10 to master runs the pre-push hook (the normal land gate)" || fail "10. land: hook=$(cat "$T/hook.log" 2>/dev/null)"
reset_origin; clean; rm -f "$T/hook.log"; printf '# riname\n\nRename it, gated.\n' >"$T/docs/$CMD"
out="$(SNIP='git() { local a=() x; for x in "$@"; do [ "$x" = --no-verify ] || a+=("$x"); done; command git "${a[@]}"; }; do_spl_prompts_sys_export' \
  run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state10-red")"
grep -q ' refs/heads/prompts-sys/' "$T/hook.log" 2>/dev/null \
  && pass "10. RED CONTROL: without --no-verify the export push calls the hook" || fail "10. red control: hook=$(cat "$T/hook.log" 2>/dev/null) $out"
rm -f "$HK/pre-push"

# 11. SPL-8292 (R7 W1): the push is scanned first; a failed scan pushes nothing
claims() { git -C "$T/origin.git" for-each-ref --format='%(refname)' refs/prompts-sys-claims/ | grep -c .; }
refused() { [ "$rc" = 1 ] && [ "$(nb)" = 0 ] && [ "$(claims)" = "$C11" ] && [ "$(sends)" = 0 ] && [ ! -f "$1/last-run" ] \
  && grep -q "FATAL prompts-sys-export: the scan of prompts-sys/.* failed, nothing pushed" <<<"$out"; }
reset_origin; clean; rm -f "$T/scan.log"; printf '# riname\n\nRename it, scanned.\n' >"$T/docs/$CMD"
out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state11" PRE_PUSH_PLAN=1 PRE_PUSH_ONLY=lint PRE_PUSH_REVIEW_PARTS=none \
  PRE_PUSH_LINT=0 PRE_PUSH_LINT_ONLY=lint-mdlinks HYGIENE_TREE=/nonexistent SEC_SCAN_ROOT=/nonexistent)"; rc=$?
[ "$rc" = 0 ] && [ "$(nb)" = 1 ] \
  && [ "$(cat "$T/scan.log")" = "scan -a do_check_pre_push ref=review base=refs/remotes/origin/master env=PRE_PUSH_BASE,PRE_PUSH_MODE,PRE_PUSH_REF,PRE_PUSH_TIER head=$(git -C "$T/origin.git" rev-parse "$(branches)")" ] \
  && pass "11. the pushed commit is scanned once as ref=review, the caller's gate env dropped" || fail "11. (rc=$rc nb=$(nb) scan=$(cat "$T/scan.log" 2>/dev/null)): $out"
reset_origin; clean; C11="$(claims)"; printf '# riname\n\nPLANTED-MARKER\n' >"$T/docs/$CMD"
out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state11-bad")"; rc=$?
refused "$T/state11-bad" && grep -q "1 part(s) FAILED" <<<"$out" \
  && pass "11. a file the scan refuses: rc 1, no branch, no claim, no note, no stamp" || fail "11. bad (rc=$rc nb=$(nb)): $out"
out="$(SNIP='_spl_pse_scan() { return 0; }; do_spl_prompts_sys_export' run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state11-red")"
[ "$(nb)" = 1 ] && pass "11. RED CONTROL: without the scan the same file is pushed" || fail "11. red control (nb=$(nb)): $out"
reset_origin; clean; C11="$(claims)"; printf '# riname\n\nRename it, no scanner.\n' >"$T/docs/$CMD"
printf '#!/bin/bash\n"%s" "$@" && chmod -x "$1/csi-spl-iac/run"\n' "$T/export" >"$T/export-norun"; chmod +x "$T/export-norun"
out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state11-norun" PROMPTS_SYS_EXPORT_CMD="$T/export-norun")"; rc=$?
refused "$T/state11-norun" && pass "11. a tree whose scan cannot run: refused, nothing pushed" || fail "11. no scanner (rc=$rc nb=$(nb)): $out"

# 12. SPL-8365: the worktree's folder is gone, its entry is not: the next run
#     drops that entry only; a live worktree under a closed folder keeps its own
mkdir "$T/fence"; git -C "$T/repo" worktree add -q --detach "$T/fence/live" HEAD
W12="$T/wt12"; git -C "$T/repo" worktree add -q --detach "$W12" HEAD; rm -rf "$W12"; chmod 000 "$T/fence"
out="$(SNIP='_spl_pse_worktree "$PROMPTS_SYS_REPO" "$W12"' run W12="$W12")"; rc=$?
chmod 700 "$T/fence"
[ "$rc" = 0 ] && [ -e "$W12/.git" ] && pass "12. a stale entry of its own is replaced" || fail "12. stale (rc=$rc): $out"
git -C "$T/fence/live" rev-parse HEAD >/dev/null 2>&1 && pass "12. a live worktree behind a closed folder keeps its entry" || fail "12. the fenced worktree lost its entry"

# 13. SPL-9462: the claims come from the remote
top13() { git -C "$T/origin.git" for-each-ref --format='%(refname:lstrip=2)' refs/prompts-sys-claims/ | sort -n | tail -1; }
fresh13() { reset_origin; clean; C13="$(top13)"; printf '# riname\n\nRename it, %s.\n' "$1" >"$T/docs/$CMD"; }
run13() { SNIP="${2:-} do_spl_prompts_sys_export" run DRY_RUN=0 PROMPTS_SYS_NOW=$N8 PROMPTS_SYS_STATE_DIR="$T/state13-$1" PROMPTS_SYS_EXPORT_CMD="${EX13:-$T/export}"; }
nothing13() { [ "$(nb)" = 0 ] && [ "$(sends)" = 0 ] && [ ! -f "$T/state13-$1/last-run" ]; }
printf '#!/bin/bash\n"%s" "$@" && git -C "%s" fetch -q --prune origin\n' "$T/export" "$T/repo" >"$T/export-prune"; chmod +x "$T/export-prune"
fresh13 pruned; out="$(EX13="$T/export-prune" run13 prune)"; rc=$?
[ "$C13" -gt 1 ] && [ -z "$(git -C "$T/repo" for-each-ref refs/remotes/origin/prompts-sys-claims/)" ] && [ "$rc" = 0 ] && [ "$(nb)" = 1 ] && [ "$(sends)" = 1 ] \
  && [ "$(git -C "$T/origin.git" rev-parse "refs/prompts-sys-claims/$((C13 + 1))" 2>/dev/null)" = "$(git -C "$T/origin.git" rev-parse "$(branches)")" ] \
  && pass "13. claims up to $C13 on the remote, the local refs pruned during the run: pushed with claim $((C13 + 1))" || fail "13. prune (rc=$rc nb=$(nb) claims=$C13): $out"
for c in 1 2; do
  fresh13 "read $c"; rm -f "$T/reads"
  out="$(run13 "read$c" "git() { case \" \$* \" in *' ls-remote '*) echo x >>'$T/reads'; [ \$(wc -l <'$T/reads') -lt $c ] || return 128 ;; esac; command git \"\$@\"; };")"; rc=$?
  [ "$rc" = 1 ] && nothing13 "read$c" && [ "$(top13)" = "$C13" ] && grep -q "FATAL prompts-sys-export: cannot read the claims" <<<"$out" \
    && pass "13. read $c of the claims fails: FATAL, nothing pushed" || fail "13. read $c (rc=$rc nb=$(nb)): $out"
done
fresh13 lost; M13="$(git -C "$T/origin.git" rev-parse refs/prompts-sys-claims/1)" # not an ancestor of the run's commit
D13="$(TZ=UTC0 git -C "$T/origin.git" log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd "$M13")"
out="$(run13 lost "git() { case \" \$* \" in *' push '*) command git -C '$T/origin.git' update-ref refs/prompts-sys-claims/$((C13 + 1)) $M13 ;; esac; command git \"\$@\"; };")"; rc=$?
[ "$rc" = 0 ] && nothing13 lost && grep -q "claim refs/prompts-sys-claims/$((C13 + 1)) (commit $M13 of $D13) was taken by a concurrent run" <<<"$out" \
  && pass "13. a claim lost at the push: nothing pushed, its sha and date named" || fail "13. lost (rc=$rc nb=$(nb)): $out"
fresh13 refused; printf '#!/bin/sh\nexit 1\n' >"$T/origin.git/hooks/pre-receive"; chmod +x "$T/origin.git/hooks/pre-receive"
out="$(run13 refused)"; rc=$?; rm -f "$T/origin.git/hooks/pre-receive"
[ "$rc" = 1 ] && nothing13 refused && grep -q "FATAL prompts-sys-export: the push of prompts-sys/.* failed" <<<"$out" && ! grep -q "concurrent" <<<"$out" \
  && pass "13. a push the remote refuses: FATAL, no word of a concurrent run" || fail "13. refused (rc=$rc nb=$(nb)): $out"

# 7. the wiring
MF="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
grep -qE '^prompts-sys-export +\| 37 \* \* \* \* +\| src/bash/scripts/prompts-sys-export-cron.sh +\| prompts-sys-export/cron.log +\| +\| desk$' "$MF" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/prompts-sys-export-cron.sh" ] && pass "7. the manifest row runs the cron script hourly, marked desk" || fail "7. manifest row"
# On, every 2 h (owner go t1 24e0e5f1 msg c89f4d1c, after the supervised run of c-001 ruling 6d7ed409).
[ "$(yq -r '.env.box.prompts_sys_export.interval_hours' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" = 2 ] \
  && pass "7. cnf env.box.prompts_sys_export.interval_hours = 2 (on)" || fail "7. cnf key"
lease $((N6 + 600)); clean; out="$(run DRY_RUN=0 PROMPTS_SYS_NOW=$((N6 + 600)) PROMPTS_SYS_INTERVAL_H=)"
[ ! -f "$T/export.log" ] && [ "$(sends)" = 0 ] && grep -q "not due (last run 10 min ago, every 2 h)" <<<"$out" \
  && pass "7. the shipped cnf, no env override: every 2 h" || fail "7. shipped cnf every 2 h: $out"

[ "$fails" -eq 0 ] && { echo "OK spl-prompts-sys-export"; exit 0; }
echo "FAILED: $fails"; exit 1
