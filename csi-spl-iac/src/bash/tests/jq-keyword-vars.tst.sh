#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no jq variable is named after a jq keyword (SPL-8594, developer
#          guide 2.4.3). jq 1.6 refuses `$def`, `$end`, `$and` ... as a
#          variable ("syntax error, unexpected def, expecting IDENT"); jq 1.7
#          takes them, so the code passes on a 1.7 box and breaks every caller
#          on a 1.6 one (2026-12-19: test-topic-status-card.sh 65 pass / 64
#          FAIL on a jq 1.6 box over one `--arg def`).
#   1. no tracked file (docs left out) passes `--arg`, `--argjson`,
#      `--slurpfile` or `--rawfile` with a keyword name;
#   2. no tracked file binds one with `... as $<keyword> |` or
#      `reduce|foreach ... as $<keyword> (`.
# The keywords: jq 1.6's lexer (src/lexer.l) plus `not`, which the brief that
# filed this lists (a builtin, legal as a name, refused here all the same).
# JQ_KW_TREE=<rev> scans that commit instead of the work tree (the red control
# on a base that still has the defect: JQ_KW_TREE=origin/master).
# Red controls in a mktemp git repo: one line of each form goes red, the
# same lines with a plain name stay green, and a bash `as $as (` log line
# (no jq) stays green.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
APP_ROOT=$(cd "$TEST_DIR/../../../.." && pwd)
KW='def|end|if|then|else|elif|as|reduce|foreach|try|catch|label|import|include|and|or|not|__loc__'

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

# kw_hits <repo> [rev] -> every offending line, as path:line:text.
kw_hits() {
  local repo="$1" rev="${2:-}" d='\$' s='[[:space:]]'
  local opt="--(arg|argjson|slurpfile|rawfile)${s}+[\"']?(${KW})[\"']?(${s}|\$)"
  local bind="\\bas${s}+${d}(${KW})${s}*\\|"
  local fold="\\b(reduce|foreach)\\b.*\\bas${s}+${d}(${KW})${s}*\\("
  git -C "$repo" grep -nIE -e "$opt" -e "$bind" -e "$fold" ${rev:+"$rev"} -- . ':(exclude)*.md' 2>/dev/null
}

# --- red controls in a throwaway repo -----------------------------------------
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
git -C "$T" init -q
a='--arg'; aj='--argjson'; v='$'
printf 'jq -n %s def "x" %s.\n' "$a" "'${v}def'" >"$T/a.sh"
printf 'jq -n %s end 1 .\n' "$aj" >"$T/b.sh"
printf "jq '.[] as %sand | %sand'\n" "$v" "$v" >"$T/c.sh"
printf "jq 'reduce .[] as %slabel (0; . + %slabel)'\n" "$v" "$v" >"$T/d.sh"
git -C "$T" add . && git -C "$T" -c user.name=t -c user.email=t@t commit -qm red
red="$(kw_hits "$T")"
for f in a.sh b.sh c.sh d.sh; do
  if grep -q "^$f:" <<<"$red"; then pass "red control: $f is caught"; else fail "red control: $f is NOT caught"; fi
done
printf 'jq -n %s dflt "x" %s.\n' "$a" "'${v}dflt'" >"$T/a.sh"
printf 'jq -n %s tend 1 .\n' "$aj" >"$T/b.sh"
printf "jq '.[] as %sx | %sx'\n" "$v" "$v" >"$T/c.sh"
printf "jq 'reduce .[] as %sn (0; . + %sn)'\n" "$v" "$v" >"$T/d.sh"
printf 'do_log "DRY_RUN would: as %sas (%sENV) send"\n' "$v" "$v" >"$T/e.sh"
git -C "$T" add . && git -C "$T" -c user.name=t -c user.email=t@t commit -qm green
green="$(kw_hits "$T")"
if [[ -z "$green" ]]; then pass "green control: plain names and a bash log line pass"; else fail "green control: $green"; fi

# --- the tree -----------------------------------------------------------------
hits="$(kw_hits "$APP_ROOT" "${JQ_KW_TREE:-}")"
if [[ -z "$hits" ]]; then
  pass "no jq variable is named after a jq keyword (${JQ_KW_TREE:-work tree})"
else
  fail "jq variables named after a jq keyword (jq 1.6 refuses them; rename them):"
  printf '  %s\n' "$hits"
fi

if ((fails)); then echo "$fails FAIL"; exit 1; fi
echo "ALL PASS"
