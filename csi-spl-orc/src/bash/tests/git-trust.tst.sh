#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: git_trust_file (git-trust.inc.sh, SPL-7925). git's own test switch
#          GIT_TEST_ASSUME_DIFFERENT_OWNER=1 makes every checkout read as
#          another user's, so the refusal shows on any box and in CI.
#   1. CONTROL: a throwaway HOME with no safe.directory: git refuses
#   2. after git_trust_file "$HOME/.gitconfig" git reads the checkout, and an
#      XDG_CONFIG_HOME / GIT_CONFIG_GLOBAL of the caller is not written
#   3. a file in the passwd home, its .config/git, in /etc or in no
#      directory is refused and nothing is written
#   4. a temp dir deeper under the passwd home (a CI runner's TMPDIR) passes
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=git-trust.inc.sh
source "$TEST_DIR/git-trust.inc.sh"
fails=0
mkdir -p "$T/home" "$T/xdg/git" "$T/pwhome" "$T/stub"
git init -q "$T/repo"
: >"$T/xdg/git/config"; : >"$T/global"
reads() { env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM=1 GIT_TEST_ASSUME_DIFFERENT_OWNER=1 HOME="$T/home" git -C "$T/repo" rev-parse --git-dir 2>&1; }

out="$(reads)"
[[ "$out" == *"dubious ownership"* ]] && pass "1. CONTROL: without it git refuses the checkout" || fail "1. control: $out"

( export XDG_CONFIG_HOME="$T/xdg" GIT_CONFIG_GLOBAL="$T/global"; git_trust_file "$T/home/.gitconfig" )
out="$(reads)"
[[ "$out" == .git ]] && pass "2. git reads the checkout from the throwaway HOME" || fail "2. still refused: $out"
[[ ! -s "$T/xdg/git/config" && ! -s "$T/global" ]] && pass "2. only the named file is written" || fail "2. another git config was written"

# the passwd home is played by a getent stub: the real one is never a target
printf '#!/bin/sh\necho "u:x:1:1::%s:/bin/sh"\n' "$T/pwhome" >"$T/stub/getent"; chmod +x "$T/stub/getent"
mkdir -p "$T/pwhome/.config/git" "$T/pwhome/work/_temp/home"
for f in "$T/pwhome/.gitconfig" "$T/pwhome/.config/git/config" /etc/gitconfig-spl-7925 "$T/none/.gitconfig"; do
  out="$(PATH="$T/stub:$PATH"; git_trust_file "$f")"; rc=$?
  [[ $rc -eq 1 && "$out" == FAIL:* && ! -e "$f" ]] && pass "3. refused, nothing written: ${f#"$T"/}" || fail "3. $f: rc=$rc out=$out"
done

out="$(PATH="$T/stub:$PATH"; git_trust_file "$T/pwhome/work/_temp/home/.gitconfig")"; rc=$?
[[ $rc -eq 0 && "$(git config --file "$T/pwhome/work/_temp/home/.gitconfig" safe.directory)" == '*' ]] \
  && pass "4. a temp dir under the passwd home (CI's TMPDIR) is written" || fail "4. rc=$rc out=$out"

(( fails == 0 )) && echo "git-trust: ALL PASS" || { echo "git-trust: $fails FAIL"; exit 1; }
