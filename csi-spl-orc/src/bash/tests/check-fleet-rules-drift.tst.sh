#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_fleet_rules_drift passes on this tree and on a copy of its
#          rule sources, and turns red on a PLANTED disagreement of each pinned
#          fact (id letters, count regex, ceiling number, data-rule and
#          language-rule pins, commit address, a path / action / make target /
#          spec folder / terraform step named in the repo-root CLAUDE.md or
#          AGENTS.md that is not on the tree, an action a help page names
#          that is not defined, a csi-spl-* dir with no row in
#          the CLAUDE.md dir table, a constitution block that differs from
#          the developer guide, a pause row in fleet-rules-index.md that cites
#          a path or action not on the tree or a spool topic-pause / lane
#          --paused flag the CLI reference and the code disagree on, a rebase
#          rule missing from the repo CLAUDE.md or with another interval), in the
#          tree and in a box's installed copies. The feature page's spec
#          count (case 16) only WARNS: exit 0, no line within the cnf lag. Every
#          control names the fact that broke. The sources are copied into a
#          throwaway tree; nothing outside it is written.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# Run from the throwaway dir, never the caller's: a glob that forgets
# $APP_ROOT is then red wherever the suite runs, not only off the repo root
# (SPL-3719: 24/27 from csi-spl-orc/, 27/27 from the root).
cd "$T" || exit 1
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/check-fleet-rules-drift.func.sh"

FRAG=csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md
CMDS=csi-spl-orc/src/bash/features/spawn-agents/assets/commands
NAME="FirstName LastName" ADDR="first.last@example.com"

# A copy of every source the check reads, its commit line made synthetic, one
# commit by that name and address.
mk_tree() {  # <dir>
  local d="$1"
  mkdir -p "$d"
  (cd "$APP_ROOT" && cp --parents CLAUDE.md AGENTS.md .gitignore csi-spl-doc/doc/md/SPEC-spool-fleet-roles.md \
     csi-spl-doc/doc/md/developer-guide.md csi-spl-doc/.specify/memory/constitution.md \
     csi-spl-doc/doc/md/fleet-rules-index.md csi-spl-doc/doc/md/lane-integration-rules.md \
     csi-spl-doc/doc/md/spool-cli-reference.md \
     csi-spl-api/src/go/spool-hub-api/cmd/spool/topic_pause.go csi-spl-api/src/go/spool-hub-api/cmd/spool/lane.go \
     csi-spl-doc/doc/help/*.md csi-spl-orc/src/bash/scripts/spl-session-prune.sh \
     csi-spl-orc/src/bash/run/spl-orch-load-report.func.sh csi-spl-orc/src/bash/run/spl-lane-mix.func.sh \
     csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh \
     csi-spl-orc/src/bash/features/spool-install/install.sh \
     csi-spl-orc/src/bash/features/spool-install/steps/y4-claude-config.sh \
     "$FRAG"/*.md "$CMDS"/*.md "$d"/)
  sed -i -E "s/^- Commits: \`[^\`]+\`/- Commits: \`$NAME <$ADDR>\`/" "$d/CLAUDE.md"
  stub_refs "$d"
  git -C "$d" init -q && git -C "$d" add -A \
    && git -C "$d" -c user.name="$NAME" -c user.email="$ADDR" commit -q -m base
}
# Every reference the agent docs and the help pages make (_frd_doc_refs: the
# help pages add their actions only) gets a stub in the copy, where the real
# tree has it: a path (file or dir, at the root or under its component), an
# action, a make target, a spec folder.
stub_refs() {  # <dir>
  local d="$1" kind ref c comps=("")
  for c in "$APP_ROOT"/csi-spl-*/; do comps+=("${c#"$APP_ROOT"/}"); done
  while IFS=$'\t' read -r kind ref _; do
    case "$kind" in
      path)
        # a git-ignored path (a sibling clone such as tpl-gen/) stays out of
        # the copy, where the box has it or not, as a dir or a symlink (a lane
        # worktree's): the check counts it ignored. One path per call: "$ref/"
        # beyond a symlink is fatal (rc 128) for the whole call (SPL-5543).
        { git -C "$APP_ROOT" check-ignore -q "$ref" || git -C "$APP_ROOT" check-ignore -q "$ref/"; } 2>/dev/null && continue
        for c in "${comps[@]}"; do [[ -e "$APP_ROOT/$c$ref" ]] && break; c=-; done
        [[ "$c" == - || -e "$d/$c$ref" ]] && continue
        if [[ -d "$APP_ROOT/$c$ref" ]]; then mkdir -p "$d/$c$ref"; else mkdir -p "$(dirname "$d/$c$ref")"; touch "$d/$c$ref"; fi ;;
      action) mkdir -p "$d/csi-spl-orc/src/bash/run"; echo "$ref() { :; }" >>"$d/csi-spl-orc/src/bash/run/stub-actions.sh" ;;
      target) mkdir -p "$d/csi-spl-orc/src/make"; printf '%s:\n' "$ref" >>"$d/csi-spl-orc/src/make/stub.mk" ;;
      spec)   compgen -G "$d/csi-spl-doc/specs/$ref-*" >/dev/null || mkdir -p "$d/csi-spl-doc/specs/$ref-stub" ;;
      tfstep) compgen -G "$d/csi-spl-iac/src/terraform/$ref-*" >/dev/null || mkdir -p "$d/csi-spl-iac/src/terraform/$ref-stub" ;;
    esac
  done < <(cd "$APP_ROOT" && _frd_doc_refs "$APP_ROOT" && _frd_pause_refs "$APP_ROOT")
}
run() { FLEET_RULES_TREE="$1" FLEET_RULES_HOME="${2:-}" do_check_fleet_rules_drift >"$T/out" 2>&1; }
# control <label> <expected FAIL fragment>: the last run must be red and name it
control() {
  if [[ $rc -ne 0 ]] && grep -q "FAIL $2" "$T/out"; then pass "control $1: red, $(grep -m1 "FAIL $2" "$T/out")"
  else fail "control $1 did not turn red on '$2' (rc=$rc)"; sed 's/^/    /' "$T/out"; fi
}

# 1. This tree: the real sources agree.
if FLEET_RULES_TREE="$APP_ROOT" do_check_fleet_rules_drift >"$T/out" 2>&1; then
  pass "1: this tree has no drift ($(grep -c '^OK' "$T/out") OK lines)"
else fail "1: this tree drifts"; sed 's/^/    /' "$T/out"; fi

# 2. The copy is green, so every red below is the plant alone.
mk_tree "$T/base"
run "$T/base"; rc=$?
if [[ $rc -eq 0 ]] && grep -q 'OK commit-address' "$T/out" && grep -q 'OK repo-refs: .* (1 git-ignored, skipped)' "$T/out"; then
  pass "2: the copied tree is green, commit-address compared, $(grep -oE 'repo-refs: [0-9]+ references' "$T/out")"
else fail "2: the copied tree is not green"; sed 's/^/    /' "$T/out"; fi

# 2b. A source tree whose sibling clone is a SYMLINK (a lane worktree's
# tpl-gen -> the main checkout's) copies just as green: still skipped, ignored.
mkdir -p "$T/clone"; cp -a "$T/base" "$T/symsrc"; ln -s "$T/clone" "$T/symsrc/tpl-gen"
(APP_ROOT="$T/symsrc"; mk_tree "$T/sym")
run "$T/sym"; rc=$?
if [[ $rc -eq 0 ]] && [[ ! -e "$T/sym/tpl-gen" ]] && grep -q 'OK repo-refs: .* (1 git-ignored, skipped)' "$T/out"; then
  pass "2b: a symlinked tpl-gen in the source stays git-ignored, $(grep -oE 'repo-refs: [0-9]+ references' "$T/out")"
else fail "2b: a symlinked tpl-gen in the source is not skipped as git-ignored (rc=$rc)"; sed 's/^/    /' "$T/out"; fi

plant() { rm -rf "$T/p"; cp -a "$T/base" "$T/p"; }

# 3. id-letters: a doc counts the old letters.
plant; sed -i 's/\[acgmoqu\]-\[0-9\]{3}/[acgq]-[0-9]{3}/' "$T/p/csi-spl-doc/doc/md/SPEC-spool-fleet-roles.md"
run "$T/p"; rc=$?; control "3 id-letters" "id-letters: csi-spl-doc/doc/md/SPEC-spool-fleet-roles.md has \[acgq\]"

# 4. ceiling-count: one launcher's count regex differs from the home.
plant; sed -i 's/(CLE|GRK|AGY|QWN)-\[0-9\]+/(CLE|GRK)-[0-9]+/' "$T/p/$CMDS/grok-spawn.md"
run "$T/p"; rc=$?; control "4 ceiling-count" "ceiling-count: $CMDS/grok-spawn.md counts"

# 5. ceiling-number: the repo CLAUDE.md says another number.
plant; sed -i 's/Agent ceiling: 40/Agent ceiling: 41/' "$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "5 ceiling-number" "ceiling-number: install.sh=40 y4-claude-config.sh=40 CLAUDE.md=41"

# 6. data-rule: two pins disagree.
plant; sed -i 's/data-rule-vendors: claude grok mistral agy/data-rule-vendors: claude qwen/' "$T/p/$CMDS/spawn-an-agent.md"
run "$T/p"; rc=$?; control "6 data-rule pins" "data-rule: $CMDS/spawn-an-agent.md:[0-9]* pins 'claude qwen'"

# 6b. data-rule: both pins agree, but the prose under them never names a pinned vendor.
plant; sed -i 's/data-rule-vendors: claude grok mistral agy/data-rule-vendors: claude grok mistral agy zvendor/' "$T/p/$FRAG/20-spawn-an-agent.md" "$T/p/$CMDS/spawn-an-agent.md"
run "$T/p"; rc=$?; control "6b data-rule prose" "data-rule: $FRAG/20-spawn-an-agent.md:[0-9]* pins zvendor, the prose under the pin never names it"

# 7. data-rule: the home lost its pin.
plant; sed -i '/fleet-pin data-rule-vendors/d' "$T/p/$FRAG/20-spawn-an-agent.md"
run "$T/p"; rc=$?; control "7 data-rule missing pin" "data-rule: no data-rule-vendors pin in $FRAG/20-spawn-an-agent.md"

# 8. data-rule: the code sends secrets outside the pinned set.
plant; sed -i 's/_spl_lane_mix_pick claude "data rule:/_spl_lane_mix_pick qwen "data rule:/' "$T/p/csi-spl-orc/src/bash/run/spl-lane-mix.func.sh"
run "$T/p"; rc=$?; control "8 data-rule code" "data-rule: do_spl_lane_mix's secret pick is qwen"

# 8b. language-rule: a pin names another check; the code flags i18n for another check.
plant; sed -i 's/language-rule-final: gct/language-rule-final: agy/' "$T/p/$CMDS/spawn-an-agent.md"
run "$T/p"; rc=$?; control "8b language-rule pins" "language-rule: $CMDS/spawn-an-agent.md:[0-9]* pins 'agy'"
plant; sed -i 's/flag=needs_gct_lang_review$/flag=needs_agy_lang_review/' "$T/p/csi-spl-orc/src/bash/run/spl-lane-mix.func.sh"
run "$T/p"; rc=$?; control "8c language-rule code" "language-rule: do_spl_lane_mix's i18n check is agy"

# 9. per-kind-main: a per-kind main vendor is altered.
plant; sed -i 's/(`specs_and_docs`) *| agy *|/(`specs_and_docs`) | mistral |/' "$T/p/$FRAG/20-spawn-an-agent.md"
run "$T/p"; rc=$?; control "9 per-kind-main" "per-kind-main: $FRAG/20-spawn-an-agent.md:[0-9]* defines specs_and_docs main as mistral"
# 9b. the launcher's table sits further down the file (15080ef2e read lines 13..18 only).
plant; sed -i 's/`LANE_MIX_KIND=i18n` *| agy *|/`LANE_MIX_KIND=i18n` | grok |/' "$T/p/$CMDS/spawn-an-agent.md"
run "$T/p"; rc=$?; control "9b per-kind-main launcher" "per-kind-main: $CMDS/spawn-an-agent.md:[0-9]* defines i18n main as grok"

# 10. commit-address: a commit by the same name with another address.
plant; echo x >>"$T/p/x"; git -C "$T/p" add x
git -C "$T/p" -c user.name="$NAME" -c user.email="other@example.com" commit -q -m drift
run "$T/p"; rc=$?; control "9 commit-address" "commit-address: a commit by that author name uses <other@example.com>"

# 10. Installed copies: a current install is green; an old one is red.
H="$T/home"; mkdir -p "$H/.claude/commands"
cat "$T/base/$FRAG"/*.md >"$H/.claude/CLAUDE.md"; cp "$T/base/$CMDS"/*-spawn.md "$H/.claude/commands/"
run "$T/base" "$H"; rc=$?
[[ $rc -eq 0 ]] && pass "10: installed copies that match the sources are green" || { fail "10: a current install is red"; sed 's/^/    /' "$T/out"; }
sed -i 's/\[acgmoqu\]-\[0-9\]{3}/[acgq]-[0-9]{3}/' "$H/.claude/commands/qwen-spawn.md"
run "$T/base" "$H"; rc=$?; control "10 installed launcher" "id-letters: $H/.claude/commands/qwen-spawn.md has \[acgq\]"
cat "$T/base/$FRAG"/*.md | sed '/fleet-pin data-rule-vendors/d' >"$H/.claude/CLAUDE.md"; cp "$T/base/$CMDS"/qwen-spawn.md "$H/.claude/commands/"
run "$T/base" "$H"; rc=$?; control "10 installed CLAUDE.md predates the pin" "data-rule: $H/.claude/CLAUDE.md has no data-rule-vendors pin"

# 12. repo-refs: CLAUDE.md or AGENTS.md names what is not on the tree, one plant per kind.
plant; echo 'See `csi-spl-doc/doc/md/no-such-page.md`.' >>"$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "12a repo-refs path" "repo-refs: CLAUDE.md:[0-9]* names path 'csi-spl-doc/doc/md/no-such-page.md'"
plant; echo 'See [the gone spec](csi-spl-doc/specs/999-gone/spec.md#1-x).' >>"$T/p/AGENTS.md"
run "$T/p"; rc=$?; control "12b repo-refs link" "repo-refs: AGENTS.md:[0-9]* names path 'csi-spl-doc/specs/999-gone/spec.md'"
plant; echo 'Run `./run -a do_no_such_action`.' >>"$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "12c repo-refs action" "repo-refs: CLAUDE.md:[0-9]* names action 'do_no_such_action'"
plant; echo 'Run `make do-no-such-target`.' >>"$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "12d repo-refs target" "repo-refs: CLAUDE.md:[0-9]* names target 'do-no-such-target'"
plant; echo 'Read spec 998 first.' >>"$T/p/AGENTS.md"
run "$T/p"; rc=$?; control "12e repo-refs spec" "repo-refs: AGENTS.md:[0-9]* names spec '998'"
# 12f. a referenced path removed from the tree (not only a new bad line) is red too.
plant; rm -f "$T/p/csi-spl-doc/doc/md/pre-push-gate.md"
run "$T/p"; rc=$?; control "12f repo-refs removed file" "repo-refs: CLAUDE.md:[0-9]* names path 'csi-spl-doc/doc/md/pre-push-gate.md'"
plant; echo 'Served by terraform steps `019`, `998`.' >>"$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "12g repo-refs terraform step" "repo-refs: CLAUDE.md:[0-9]* names tfstep '998'"
# 12h. a top-level csi-spl-* dir with no row in the CLAUDE.md dir table.
plant; sed -i '/^| `csi-spl-rdb` |/d' "$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "12h repo-refs dir table row" "repo-refs: the CLAUDE.md dir table has no row for csi-spl-rdb"
plant; mkdir -p "$T/p/csi-spl-new"
run "$T/p"; rc=$?; control "12i repo-refs new component" "repo-refs: the CLAUDE.md dir table has no row for csi-spl-new"
# 12j..l. a help page (user-facing) names an action: undefined is red with
# file:line, also inside a fenced block; a defined one is green; the old file
# list (agent docs only) misses the plant, the red control of the widening.
HELP=csi-spl-doc/doc/help/zz-planted.md
plant; printf '# Planted\n\n```bash\ncd csi-spl-orc && ./run -a do_no_such_help_action\n```\n' >"$T/p/$HELP"
run "$T/p"; rc=$?; control "12j repo-refs help-page action" "repo-refs: $HELP:4 names action 'do_no_such_help_action'"
saved="$_FRD_ACTION_DOCS"; _FRD_ACTION_DOCS=""
run "$T/p"; rc=$?
[[ $rc -eq 0 ]] && pass "12k: red control, the old file list passes the planted help page" \
  || { fail "12k: the old file list did not pass the plant (rc=$rc)"; sed 's/^/    /' "$T/out"; }
_FRD_ACTION_DOCS="$saved"
plant; printf '# Planted\n\nRun `./run -a do_check_fleet_rules_drift`.\n' >"$T/p/$HELP"
echo 'do_check_fleet_rules_drift() { :; }' >>"$T/p/csi-spl-orc/src/bash/run/stub-actions.sh"
run "$T/p"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK repo-refs' "$T/out" && pass "12l: a help page naming a defined action is green" \
  || { fail "12l: a defined help-page action is red (rc=$rc)"; sed 's/^/    /' "$T/out"; }

# 11. A tree with no git history skips fact 5 and says so; it never passes it silently.
plant; rm -rf "$T/p/.git"
run "$T/p"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'SKIP commit-address' "$T/out" && pass "11: no history = SKIP commit-address, named" \
  || { fail "11: no-history tree"; sed 's/^/    /' "$T/out"; }

# 13. constitution: equal is green; a block that differs, or a check that cannot run, is red.
CON=csi-spl-doc/.specify/memory/constitution.md GUIDE=csi-spl-doc/doc/md/developer-guide.md
in_block() { sed -i "/^<!-- BEGIN CODING STANDARDS/,/^<!-- END CODING STANDARDS/ $1" "$T/p/$CON"; }
run "$T/base"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK constitution' "$T/out" && pass "13a: an equal constitution block is green" \
  || { fail "13a: equal block"; sed 's/^/    /' "$T/out"; }
plant; in_block 's/at most 75 lines/at most 99 lines/'
if grep -q 'at most 99 lines' "$T/p/$CON"; then pass "13b: the plant changed the block"; else fail "13b: the plant did not change the block"; fi
run "$T/p"; rc=$?; control "13c constitution changed block" "constitution: the Coding Standards export check"
grep -q '^+.*at most 75 lines' "$T/out" && pass "13d: the red prints the diff" || fail "13d: no diff in the red output"
# 13e. the guide moved on and the constitution did not: the case the fact exists for.
plant; sed -i 's/A function is at most 75 lines/A function is at most 70 lines/' "$T/p/$GUIDE"
run "$T/p"; rc=$?; control "13e guide changed alone" "constitution: the Coding Standards export check"
# 13f. the caller's DRY_RUN=0 never turns the check into a write.
plant; in_block 's/at most 75 lines/at most 99 lines/'; before=$(sha256sum <"$T/p/$CON")
DRY_RUN=0 run "$T/p"; rc=$?; control "13f DRY_RUN=0 is still a check" "constitution: the Coding Standards export check"
[[ "$(sha256sum <"$T/p/$CON")" == "$before" ]] && pass "13g: the check wrote nothing" || fail "13g: the check rewrote the constitution"
# 13h. a caller's EXPORT_CS_CONSTITUTION cannot point the check at an equal copy.
plant; cp "$T/p/$CON" "$T/equal.md"; in_block 's/at most 75 lines/at most 99 lines/'
EXPORT_CS_CONSTITUTION="$T/equal.md" run "$T/p"; rc=$?; control "13h caller's EXPORT_CS_* ignored" "constitution: the Coding Standards export check"
# 13i..k. a check that cannot run is red, never equal.
plant; rm -f "$T/p/$GUIDE"
run "$T/p"; rc=$?; control "13i no guide" "constitution: the Coding Standards export check"
plant; sed -i '/^<!-- END CODING STANDARDS/d' "$T/p/$CON"
run "$T/p"; rc=$?; control "13j lost marker" "constitution: the Coding Standards export check"
saved="$_FRD_EXPORTER"; _FRD_EXPORTER="$T/no-such-exporter.sh"
run "$T/base"; rc=$?; control "13k exporter missing" "constitution: the Coding Standards export check"
_FRD_EXPORTER="$saved"

# 14. pause-rule (spec 179 row B7): the copy is green; each plant is red.
IDX=csi-spl-doc/doc/md/fleet-rules-index.md CLIREF=csi-spl-doc/doc/md/spool-cli-reference.md
CLIGO=csi-spl-api/src/go/spool-hub-api/cmd/spool
run "$T/base"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK pause-rule: one row' "$T/out" && pass "14: $(grep -oE 'pause-rule: one row.*references on the tree' "$T/out")" \
  || { fail "14: the copied pause row is not green (rc=$rc)"; sed 's/^/    /' "$T/out"; }
# 14a. the brief's red control: a broken path citation in the pause row.
plant; sed -i '/^| a paused discussion frees its agents/ s|spl-paused-seats-free.func.sh|spl-paused-seats-gone.func.sh|' "$T/p/$IDX"
run "$T/p"; rc=$?; control "14a pause-rule broken path" "pause-rule: $IDX:[0-9]* names path 'csi-spl-orc/src/bash/run/spl-paused-seats-gone.func.sh'"
# 14b. a cited file removed from the tree, the row unchanged.
plant; rm -f "$T/p/csi-spl-orc/src/bash/run/spl-topic-pause.func.sh"
run "$T/p"; rc=$?; control "14b pause-rule removed file" "pause-rule: $IDX:[0-9]* names path 'csi-spl-orc/src/bash/run/spl-topic-pause.func.sh'"
# 14c. an action the row names is not defined.
plant; sed -i '/^| a paused discussion frees its agents/ s|do_spl_topic_pause|do_spl_topic_pause_gone|' "$T/p/$IDX"
run "$T/p"; rc=$?; control "14c pause-rule action" "pause-rule: $IDX:[0-9]* names action 'do_spl_topic_pause_gone'"
# 14d. the row lost, or the alias line lost.
plant; sed -i '/^| a paused discussion frees its agents/d' "$T/p/$IDX"
run "$T/p"; rc=$?; control "14d pause-rule no row" "pause-rule: $IDX has 0 rows"
plant; sed -i '/^| a paused discussion frees its agents/ s|`onhold`|on hold|g' "$T/p/$IDX"
run "$T/p"; rc=$?; control "14e pause-rule no onhold" "pause-rule: the $IDX pause row never says"
# 14f. the code grows a topic-pause flag the reference does not document.
plant; sed -i 's|resume := fs.Bool("resume"|reason := fs.String("reason", "", "x")\n\tresume := fs.Bool("resume"|' "$T/p/$CLIGO/topic_pause.go"
run "$T/p"; rc=$?; control "14f pause-rule topic-pause flags" "pause-rule: $CLIREF documents spool topic-pause flags 'as cause resume task', $CLIGO/topic_pause.go defines 'as cause reason resume task'"
# 14g. the reference drops the lane --paused row.
plant; sed -i '/^| `--paused` |/d' "$T/p/$CLIREF"
run "$T/p"; rc=$?; control "14g pause-rule lane --paused" "pause-rule: \`spool lane --paused\` is not both defined"

# 15. rebase-rule (SPL-9914): the repo CLAUDE.md lost the rule, or either copy says another interval.
plant; sed -i '/^- \*\*Rebase every 5 minutes until merged/,/29-rebase-every-5-min.md)\.$/d' "$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "15a rebase-rule missing" "rebase-rule: CLAUDE.md does not say"
plant; sed -i 's/every 5 minutes UNTIL IT IS MERGED/every 30 minutes UNTIL IT IS MERGED/' "$T/p/CLAUDE.md"
run "$T/p"; rc=$?; control "15b rebase-rule CLAUDE.md interval" "rebase-rule: CLAUDE.md says '.* every 30 minutes"
plant; sed -i 's/every 5 minutes UNTIL IT IS MERGED/every 30 minutes UNTIL IT IS MERGED/' "$T/p/$FRAG/29-rebase-every-5-min.md"
run "$T/p"; rc=$?; control "15c rebase-rule home interval" "rebase-rule: CLAUDE.md says '.* every 5 minutes .*the home says '.* every 30 minutes"

# 16. feature-page (SPL-9910): the page's spec count against the numbered spec
# folders. A WARN only: the exit code stays 0, and within the cnf lag nothing.
FP=csi-spl-doc/doc/md/csi-spl.feature.md
fp_tree() {  # <stated count or "none"> <folders>: the base plus a page and that many numbered spec
  # folders; the base's stub spec folders (the agent docs name them) stay and count
  plant; mkdir -p "$T/p/csi-spl-doc/specs" "$(dirname "$T/p/$FP")"
  local i=900
  while (( $(compgen -G "$T/p/csi-spl-doc/specs/[0-9][0-9][0-9]-*" | wc -l) < $2 )); do mkdir -p "$T/p/csi-spl-doc/specs/$i-s"; i=$((i + 1)); done
  touch "$T/p/csi-spl-doc/specs/README.md"; mkdir -p "$T/p/csi-spl-doc/specs/not-numbered"
  if [[ "$1" == none ]]; then echo "| **Total** | no count here |" >"$T/p/$FP"
  else echo "| **Total cataloged features** | Across **1** feature specs (= all **$1** folders in \`csi-spl-doc/specs/\`) | **1** |" >"$T/p/$FP"; fi
}
# the base's own numbered spec folders; the cases below sit on top of them
K="$(compgen -G "$T/base/csi-spl-doc/specs/[0-9][0-9][0-9]-*" | wc -l)"
# fp_case <label> <want: none|warn> <warn fragment>
fp_case() {
  local n; n="$(grep -c 'WARN feature-page' "$T/out")"
  if [[ $rc -ne 0 ]]; then fail "16 $1: exit $rc, want 0"; sed 's/^/    /' "$T/out"
  elif [[ "$2" == none && "$n" == 0 ]]; then pass "16 $1: exit 0, no feature-page line"
  elif [[ "$2" == warn && "$n" == 1 ]] && grep -q "WARN feature-page: $3" "$T/out"; then pass "16 $1: exit 0, $(grep -m1 'WARN feature-page' "$T/out")"
  else fail "16 $1: want $2 '$3', got $n feature-page lines"; sed 's/^/    /' "$T/out"; fi
}
fp_tree "$((K + 20))" "$((K + 20))"; run "$T/p"; rc=$?; fp_case "a equal" none
fp_tree "$((K + 20))" "$((K + 30))"; run "$T/p"; rc=$?; fp_case "b 10 behind" none
fp_tree "$((K + 20))" "$((K + 31))"; run "$T/p"; rc=$?; fp_case "c 11 behind" warn "$FP counts $((K + 20)) spec folders, csi-spl-doc/specs has $((K + 31)) (11 behind, more than 10)"
fp_tree none "$K"; run "$T/p"; rc=$?; fp_case "d no count" warn "$FP states no spec folder count"
: >"$T/p/$FP"; run "$T/p"; rc=$?; fp_case "e empty page" warn "$FP states no spec folder count"
# f. the cnf lag wins over the default, the env var over the cnf.
fp_tree "$((K + 20))" "$((K + 23))"; mkdir -p "$T/p/csi-spl-cnf/csi-spl"; printf 'env:\n  docs:\n    feature_page_spec_lag_max: 2\n' >"$T/p/csi-spl-cnf/csi-spl/all.env.yaml"
run "$T/p"; rc=$?; fp_case "f cnf lag 2" warn "$FP counts $((K + 20)) spec folders, csi-spl-doc/specs has $((K + 23)) (3 behind, more than 2)"
FLEET_RULES_SPEC_LAG_MAX=3 run "$T/p"; rc=$?; fp_case "g env lag 3" none

echo "== $passes/$((passes + fails)) passed"
exit "$fails"
