#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 193 row B5 (i18n): the two i18n skills, locale-fit-at-360 (L1)
# and native-word-order-pass (L2), are valid skills and render through the
# install renderer, hermetic. The renderer is install.sh's own step-5b python
# (read out of it at run time, as do_spl_skills_refresh does), run on a copy of
# this checkout's spawn-agents/assets into a throwaway HOME.
#   1. each SKILL.md opens with YAML frontmatter: `name:` = its directory,
#      a non-empty `description:`, a closing `---`
#   2. each uses only the renderer's known tokens ({{HARNESS_DIR}},
#      {{SPOOL_ROOT}}, {{AGENT_CEILING}}, {{ORCHESTRATOR_ID}})
#   3. each names do_spl_lang_review_gct, the required language check
#      (owner rule 2026-11-21), which the skill never replaces
#   4. the renderer writes both into ~/.claude/skills with its sha256 marker,
#      no token left, the frontmatter still first
#   5. control: a skill with broken frontmatter fails check 1
#   6. control: a skill with an unknown {{TOKEN}} fails check 2 and the
#      renderer refuses it
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SKILLS=(locale-fit-at-360 native-word-order-pass)
ASSETS="$PROJ_ROOT/src/bash/features/spawn-agents/assets"
INST="$PROJ_ROOT/src/bash/features/spool-install/install.sh"
KNOWN='HARNESS_DIR|SPOOL_ROOT|AGENT_CEILING|ORCHESTRATOR_ID'

# frontmatter_ok <SKILL.md> <name>: line 1 is ---, then name: <name> and a
# non-empty description: before the closing ---
frontmatter_ok() {
  awk -v want="$2" '
    NR == 1 { if ($0 != "---") exit 1; on = 1; next }
    on && $0 == "---" { closed = 1; exit }
    on && $0 == "name: " want { name = 1 }
    on && fold && /^  +[^ ]/ { desc = 1 }
    on { fold = 0 }
    on && /^description: *[>|]-? *$/ { fold = 1; next }
    on && /^description: *[^ >|]/ { desc = 1 }
    END { exit !(closed && name && desc) }' "$1"
}
# tokens_ok <file>: every {{TOKEN}} is one the renderer knows
tokens_ok() { local tok; tok="$(grep -oE '\{\{[^}]*\}\}' "$1")"; [ -z "$(grep -vxE "\{\{($KNOWN)\}\}" <<<"$tok")" ]; }
# render <assets> <home>: install.sh's step-5b renderer, as do_spl_skills_refresh runs it
render() {
  local py
  py="$(awk '/<<.EOF_PY./ { on = 1; next } on && /^EOF_PY$/ { exit } on' "$INST")"
  [ -n "$py" ] || { echo "no EOF_PY renderer in $INST"; return 1; }
  python3 - "$1" "$2" 0 0 /harness /spool-root 40 orchestrator 0 0 0 <<<"$py" 2>&1
}

# 1-3. the skills as written
for n in "${SKILLS[@]}"; do
  f="$ASSETS/skills/$n/SKILL.md"
  [ -f "$f" ] || { fail "1. $n: $f is missing"; continue; }
  frontmatter_ok "$f" "$n" && pass "1. $n: frontmatter name: $n, description:, closing ---" \
    || fail "1. $n: frontmatter ($(head -3 "$f" | tr '\n' '|'))"
  tokens_ok "$f" && pass "2. $n: only known tokens" || fail "2. $n: unknown token ($(grep -oE '\{\{[^}]*\}\}' "$f" | sort -u | tr '\n' ' '))"
  grep -q 'do_spl_lang_review_gct' "$f" && pass "3. $n: names do_spl_lang_review_gct" || fail "3. $n: no do_spl_lang_review_gct"
done

# 4. render through the installer
out="$(render "$ASSETS" "$T/home")"; rc=$?
[ "$rc" -eq 0 ] && pass "4. the renderer runs ($(tail -1 <<<"$out"))" || fail "4. render rc $rc: $out"
for n in "${SKILLS[@]}"; do
  r="$T/home/.claude/skills/$n/SKILL.md"
  [ -f "$r" ] && grep -qE '^<!-- spool-install: sha256=[0-9a-f]{64} -->$' "$r" && ! grep -q '{{' "$r" && frontmatter_ok "$r" "$n" \
    && pass "4. $n: rendered with its marker, no token left, frontmatter first" || fail "4. $n: rendered file ($r)"
done

# 5-6. controls on planted copies: the same checks must go red
mkdir -p "$T/bad/fm" "$T/bad/tok"
sed '1d' "$ASSETS/skills/${SKILLS[0]}/SKILL.md" >"$T/bad/fm/SKILL.md"
! frontmatter_ok "$T/bad/fm/SKILL.md" "${SKILLS[0]}" && pass "5. control: no opening --- fails check 1" || fail "5. control: broken frontmatter passed"
sed 's/^name: .*/name: other-name/' "$ASSETS/skills/${SKILLS[0]}/SKILL.md" >"$T/bad/fm/SKILL.md"
! frontmatter_ok "$T/bad/fm/SKILL.md" "${SKILLS[0]}" && pass "5. control: a wrong name: fails check 1" || fail "5. control: wrong name passed"
awk '/^description:/ { print "description: >"; skip = 1; next } skip && /^  / { next } { skip = 0; print }' \
  "$ASSETS/skills/${SKILLS[0]}/SKILL.md" >"$T/bad/fm/SKILL.md"
! frontmatter_ok "$T/bad/fm/SKILL.md" "${SKILLS[0]}" && pass "5. control: an empty description: fails check 1" || fail "5. control: empty description passed"
{ cat "$ASSETS/skills/${SKILLS[1]}/SKILL.md"; echo 'Run {{SPOOL_HOST}}.'; } >"$T/bad/tok/SKILL.md"
! tokens_ok "$T/bad/tok/SKILL.md" && pass "6. control: {{SPOOL_HOST}} fails check 2" || fail "6. control: unknown token passed"
mkdir -p "$T/a2/commands" "$T/a2/skills/planted"
cp "$T/bad/tok/SKILL.md" "$T/a2/skills/planted/SKILL.md"
out="$(render "$T/a2" "$T/home2")"; rc=$?
[ "$rc" -ne 0 ] && grep -q "KeyError: 'SPOOL_HOST'" <<<"$out" && pass "6. control: the renderer refuses the unknown token" \
  || fail "6. control: the renderer took it (rc $rc: $(tail -2 <<<"$out"))"

[ "$fails" -eq 0 ] && { echo "OK spl-skills-i18n-render"; exit 0; }
echo "FAIL spl-skills-i18n-render: $fails"; exit 1
