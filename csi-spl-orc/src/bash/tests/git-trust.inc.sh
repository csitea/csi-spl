#!/usr/bin/env bash
#------------------------------------------------------------------------------
# git_trust_file: git reads this checkout from a test's throwaway HOME
# (SPL-7925, spec 016). A lane runs as the agent user in a worktree another
# user owns; that user's own safe.directory covers it, but a test that sets
# its own HOME loses it and git refuses the checkout ("dubious ownership").
# Shared by the iac and the orc tests, on its own like wait-event.inc.sh:
#   source "$APP_ROOT/csi-spl-orc/src/bash/tests/git-trust.inc.sh"
#   git_trust_file "$HOME/.gitconfig"
# Not a test itself: run-all-tests.sh runs *.tst.sh only.
#------------------------------------------------------------------------------

# git_trust_file <config file> - safe.directory=* in that one file, named by
# path: `git config --global` could follow XDG_CONFIG_HOME or
# GIT_CONFIG_GLOBAL out of the throwaway HOME. Refused (exit 1, the test
# stops): the user's own global config (passwd home, its .gitconfig or
# .config/git/) or a file under /etc, so a test that forgot to set its HOME
# never edits a real git config. A temp dir deeper under the passwd home
# passes: a CI runner's TMPDIR is /home/runner/work/_temp.
git_trust_file() {
  local dir real
  dir="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || { echo "FAIL: git_trust_file: no directory for $1"; exit 1; }
  real="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)"
  real="$(cd "${real:-/nonexistent}" 2>/dev/null && pwd -P)"
  case "$dir/" in
    /etc/* | "${real:-/etc}"/ | "${real:-/etc}"/.config/git/) echo "FAIL: git_trust_file: $1 is a real git config, not a throwaway one"; exit 1 ;;
  esac
  git config --file "$1" safe.directory '*' || { echo "FAIL: git_trust_file: cannot write $1"; exit 1; }
}
