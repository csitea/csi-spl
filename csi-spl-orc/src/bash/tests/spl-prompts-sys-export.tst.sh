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
#   7. The manifest row runs the cron script hourly, marked desk; the cnf key.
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
printf 'aaaa0001\t%s\tt1\nbbbb0002\t%s\tt1\ncccc0003\tcsi-spl-doc/doc/md/guide.md\tt1\ndddd0004\t%s\tcsitea\n' \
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

# 7. the wiring
MF="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
grep -qE '^prompts-sys-export +\| 37 \* \* \* \* +\| src/bash/scripts/prompts-sys-export-cron.sh +\| prompts-sys-export/cron.log +\| +\| desk$' "$MF" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/prompts-sys-export-cron.sh" ] && pass "7. the manifest row runs the cron script hourly, marked desk" || fail "7. manifest row"
[ "$(yq -r '.env.box.prompts_sys_export.interval_hours' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" = 2 ] \
  && pass "7. cnf env.box.prompts_sys_export.interval_hours = 2" || fail "7. cnf key"

[ "$fails" -eq 0 ] && { echo "OK spl-prompts-sys-export"; exit 0; }
echo "FAILED: $fails"; exit 1
