#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the tf-runner image installs firebase-tools by a pinned major, never
# @latest (SPL-8295). On 2026-12-17 @latest turned v16, which refuses the
# image's Node 20, so every tf-runner build failed (wf 40 run 50051488113).
#   1. the Dockerfile installs firebase-tools@<major>, no @latest, no bare name
#   2. that major is the one the WUI deploy runs (deploy-wui.func.sh)
# TF_RUNNER_DOCKERFILE (optional) - the Dockerfile under test, default this
#   tree's; a red control points it at a copy that says @latest.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
DF="${TF_RUNNER_DOCKERFILE:-$PROJ_ROOT/src/docker/tf-runner/Dockerfile}"

# --- 1. a pinned major -------------------------------------------------------
line=$(grep -m1 -E 'npm install -g firebase-tools' "$DF")
pin=$(sed -nE 's/.*firebase-tools@([0-9]+)( |\\|$).*/\1/p' <<<"$line")
if [[ -n "$pin" ]]; then
  pass "1. tf-runner installs firebase-tools@$pin"
else
  fail "1. tf-runner firebase-tools is not pinned to a major: '${line:-no install line}'"
fi

# --- 2. the same major as the WUI deploy -------------------------------------
wui=$(grep -m1 -oE 'dlx firebase-tools@[0-9]+' "$PROJ_ROOT/src/bash/run/deploy-wui.func.sh")
if [[ -n "$pin" && "$wui" == "dlx firebase-tools@$pin" ]]; then
  pass "2. the WUI deploy runs the same major ($wui)"
else
  fail "2. tf-runner pin '${pin:-none}' differs from the WUI deploy '${wui:-none}'"
fi

if [[ $fails -eq 0 ]]; then echo "ALL PASS"; else echo "$fails FAIL(S)"; exit 1; fi
