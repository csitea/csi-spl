#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no tf-runner Dockerfile instruction calls ansible-galaxy (SPL-10066).
# On 2026-12-29 galaxy.ansible.com answered 503, so the image could not be
# built and a new workspace got no address (wf 40 run 52661788396). The
# collections the playbooks use come with the apt package `ansible`.
#   1. every Dockerfile of src/docker/tf-runner: no ansible-galaxy outside a
#      comment, continuation lines included
# TF_RUNNER_DOCKER_DIR (optional) - the directory under test, default this
#   tree's; a red control points it at a copy that calls ansible-galaxy.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
DIR="${TF_RUNNER_DOCKER_DIR:-$PROJ_ROOT/src/docker/tf-runner}"

seen=0
for df in "$DIR"/Dockerfile*; do
  [[ -f "$df" ]] || continue
  seen=$((seen + 1))
  hits=$(grep -n 'ansible-galaxy' "$df" | grep -vE '^[0-9]+:[[:space:]]*#')
  if [[ -z "$hits" ]]; then
    pass "1. ${df##*/} does not call ansible-galaxy"
  else
    fail "1. ${df##*/} calls ansible-galaxy, so its build needs galaxy.ansible.com: $hits"
  fi
done
[[ $seen -gt 0 ]] || fail "1. no Dockerfile in $DIR"

if [[ $fails -eq 0 ]]; then echo "ALL PASS"; else echo "$fails FAIL(S)"; exit 1; fi
