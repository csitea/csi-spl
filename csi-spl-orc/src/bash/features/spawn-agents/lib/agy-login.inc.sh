#!/usr/bin/env bash
# agy-login.inc.sh - "is agy signed in in this home", the ONE test and the ONE
# place its login files are named (SPL-7886, spec 060). Sourced, never run.
#
# agy keeps a login in one of two forms; each is a token file plus a companion
# file, relative to the user's home (measured on agy 1.5.30, SPL-7877):
#   unified  the sign-in since 1.5.30: it removes the legacy token file. The
#            companion is an EMPTY session marker; without it the CLI asks for
#            a sign-in, so the token alone is not a login.
#   legacy   the older CLI's sign-in: the token and its user scope.
# With both present the CLI takes the unified one, so it is named first.
# agent-login-cred.sh is sent over ssh on its own and carries a copy of
# spool_agy_login_sh's output; src/bash/tests/agy-login-forms.tst.sh pins it.
SPOOL_AGY_LOGIN_FORMS='.gemini/antigravity-cli/antigravity-oauth-token-unified .gemini/antigravity-unified-session
.gemini/antigravity-cli/antigravity-oauth-token .config/antigravity/credential-user-scope'

# spool_agy_login_files: every file a login may hold, one a line.
# SPOOL_AGY_AUTH_MARKER (one file under the home) replaces both forms.
spool_agy_login_files() {
  if [ -n "${SPOOL_AGY_AUTH_MARKER:-}" ]; then printf '%s\n' "$SPOOL_AGY_AUTH_MARKER"; return 0; fi
  printf '%s\n' "$SPOOL_AGY_LOGIN_FORMS" | tr ' ' '\n'
}

# spool_agy_login_sh: the test as one line of POSIX sh, for a hop to another
# user or box. Run with HOME set, it prints the token file of the login in use
# (relative) and exits 0, or prints nothing and exits 1. It reads no content.
spool_agy_login_sh() {
  local tok comp kw=if
  if [ -n "${SPOOL_AGY_AUTH_MARKER:-}" ]; then
    # shellcheck disable=SC2016  # $HOME is the hop's, expanded there
    printf 'if test -f "$HOME"/%q; then echo %q; else false; fi\n' "$SPOOL_AGY_AUTH_MARKER" "$SPOOL_AGY_AUTH_MARKER"; return 0
  fi
  while read -r tok comp; do
    # shellcheck disable=SC2016  # as above
    printf '%s test -s "$HOME"/%s && test -f "$HOME"/%s; then echo %s; ' "$kw" "$tok" "$comp" "$tok"; kw=elif
  done <<<"$SPOOL_AGY_LOGIN_FORMS"
  printf 'else false; fi\n'
}

# spool_agy_login_file HOME: the token file in use, relative; 1 = signed out.
spool_agy_login_file() { HOME="$1" sh -c "$(spool_agy_login_sh)"; }
