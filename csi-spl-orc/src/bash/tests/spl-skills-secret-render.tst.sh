#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the three secret-kind skills of spec 193 row B6 (K1
#          secret-off-argv-and-env, K2 secret-teardown-on-disable, K3
#          parse-boundary-cases) render with valid frontmatter and the
#          renderer's known tokens only, and carry no credential.
#   1. each SKILL.md exists, opens with `---`, closes its frontmatter, has
#      `name: <its dir>` and a non-empty `description:`, and is short
#   2. each `{{TOKEN}}` is one install.sh substitutes (HARNESS_DIR,
#      SPOOL_ROOT, AGENT_CEILING, ORCHESTRATOR_ID); no stray `{{`
#   3. no credential shape: private key block, a GitHub, Slack, Google or
#      OpenAI token, a gcp key file path, a literal home dir
#   4. the real renderer (install.sh step 5b, read out of the file as
#      do_spl_skills_refresh does) writes all three into a sandbox HOME, each
#      with its spool-install marker and no `{{` left
#   5. red controls, each planted on a sandbox copy: an unknown token, a
#      name that is not the dir, no closing `---`, a token-shaped value: the
#      check refuses each, and the renderer refuses the unknown token
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
SKILLS="${SECRET_SKILLS_DIR:-$PROJ_ROOT/src/bash/features/spawn-agents/assets/skills}"
INSTALL="$PROJ_ROOT/src/bash/features/spool-install/install.sh"
NAMES=(secret-off-argv-and-env secret-teardown-on-disable parse-boundary-cases)
KNOWN='HARNESS_DIR SPOOL_ROOT AGENT_CEILING ORCHESTRATOR_ID'
MAX_LINES=80

# skill_errs FILE NAME: print one line per defect, nothing when the file is good
skill_errs() {
  local f="$1" name="$2" close tok n
  [[ -f "$f" ]] || { echo "missing $f"; return; }
  [[ "$(head -n1 "$f")" == "---" ]] || echo "$name: line 1 is not ---"
  close=$(awk 'NR>1 && /^---$/ {print NR; exit}' "$f")
  [[ -n "$close" ]] || { echo "$name: frontmatter never closes"; return; }
  head -n "$close" "$f" | grep -x "name: $name" >/dev/null || echo "$name: no 'name: $name' in the frontmatter"
  head -n "$close" "$f" | awk '/^description:/ {d=1; sub(/^description:[ >|]*/, ""); if ($0 != "") t=1; next}
    d && /^  +[^ ]/ {t=1} END {exit !t}' || echo "$name: empty or missing description"
  n=$(wc -l <"$f"); (( n <= MAX_LINES )) || echo "$name: $n lines, more than $MAX_LINES"
  while read -r tok; do
    [[ -z "$tok" ]] && continue
    [[ " $KNOWN " == *" $tok "* ]] || echo "$name: unknown token {{$tok}}"
  done < <(grep -o '{{[A-Z_]*}}' "$f" | tr -d '{}' | sort -u)
  sed 's/{{[A-Z_]*}}//g' "$f" | grep '{{' >/dev/null && echo "$name: a stray {{"
  grep -nE -- '-----BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{20,}|xox[abposr]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,}|sk-[A-Za-z0-9]{20,}|\.gcp/[^ `]*\.json|/home/[a-z]|/mnt/data/home/' "$f" |
    sed "s/^/$name: credential shape at line /"
}

# render_into ASSETS HOME: run install.sh's own 5b renderer, as do_spl_skills_refresh does
render_into() {
  local py
  py=$(awk '/<<.EOF_PY./ { on = 1; next } on && /^EOF_PY$/ { exit } on' "$INSTALL")
  [[ -n "$py" ]] || { echo "cannot read the renderer out of $INSTALL"; return 2; }
  python3 -c "$py" "$1" "$2" 0 0 "/harness" "/spool" 40 orchestrator 0 0 0 2>&1
}

# 1-3: the shipped files
for n in "${NAMES[@]}"; do
  errs=$(skill_errs "$SKILLS/$n/SKILL.md" "$n")
  [[ -z "$errs" ]] && pass "1-3. $n: frontmatter, known tokens, short, no credential shape" || fail "1-3. $errs"
done

# 4: the real renderer
A="$T/assets"; H="$T/home"; mkdir -p "$A/commands" "$A/skills" "$H"
for n in "${NAMES[@]}"; do [[ -d "$SKILLS/$n" ]] && cp -r "$SKILLS/$n" "$A/skills/"; done
out=$(render_into "$A" "$H"); rc=$?
for n in "${NAMES[@]}"; do
  r="$H/.claude/skills/$n/SKILL.md"
  if [[ "$rc" == 0 && -f "$r" ]] && grep -q '^<!-- spool-install: sha256=[0-9a-f]\{64\} -->$' "$r" && ! grep -q '{{' "$r"; then
    pass "4. $n renders: marker present, no token left"
  else
    fail "4. $n does not render (rc $rc): $out"
  fi
done

# 5: red controls, each on a sandbox copy of K1
src="$SKILLS/${NAMES[0]}/SKILL.md"
plant() { local d="$T/plant-$1"; mkdir -p "$d/${NAMES[0]}"; cp "$src" "$d/${NAMES[0]}/SKILL.md"; echo "$d/${NAMES[0]}/SKILL.md"; }
p=$(plant tok); printf '\nsee {{NOT_A_TOKEN}}\n' >>"$p"
[[ "$(skill_errs "$p" "${NAMES[0]}")" == *"unknown token {{NOT_A_TOKEN}}"* ]] &&
  pass "5. red control: an unknown token is refused" || fail "5. an unknown token passed the check"
mkdir -p "$T/ra/commands" "$T/ra/skills" "$T/rh"; cp -r "$(dirname "$p")" "$T/ra/skills/"
out=$(render_into "$T/ra" "$T/rh"); rc=$?
[[ "$rc" != 0 && "$out" == *NOT_A_TOKEN* ]] && pass "5. red control: the renderer refuses an unknown token" ||
  fail "5. the renderer took an unknown token (rc $rc): $out"
p=$(plant name); sed -i "s/^name: .*/name: not-the-dir/" "$p"
[[ "$(skill_errs "$p" "${NAMES[0]}")" == *"no 'name: ${NAMES[0]}'"* ]] &&
  pass "5. red control: a name that is not the dir is refused" || fail "5. a wrong name passed the check"
p=$(plant close); sed -i '2,12{/^---$/d}' "$p"
[[ "$(skill_errs "$p" "${NAMES[0]}")" == *"frontmatter never closes"* ]] &&
  pass "5. red control: frontmatter with no closing --- is refused" || fail "5. an open frontmatter passed the check"
p=$(plant cred); printf '\nexport X=ghp_%s\n' "$(printf 'A%.0s' {1..36})" >>"$p"
[[ "$(skill_errs "$p" "${NAMES[0]}")" == *"credential shape"* ]] &&
  pass "5. red control: a token-shaped value is refused" || fail "5. a token-shaped value passed the check"

[[ "$fails" == 0 ]] && echo "ALL PASS" || { echo "FAILED: $fails"; exit 1; }
