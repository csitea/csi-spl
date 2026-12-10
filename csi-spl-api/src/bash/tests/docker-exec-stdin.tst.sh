#!/usr/bin/env bash
# SPL-7670 (after SPL-7664): every `docker exec -i` under csi-spl-api/src/bash
# either reads a pipe on purpose (`-f -`) or takes stdin from /dev/null on its
# line. docker exec -i forwards the caller's stdin; run from a background
# process group (a gate under a pty, inside timeout) the read raises SIGTTIN
# and stops the whole gate (STAT T) until its timeout. No Postgres, no docker.
# The one exemption: hub-live-stack.sh's psql_su wrapper passes "$@", so its
# callers redirect; hub-live-stack.tst.sh's SPL-7664 case proves each -c call
# site gets /dev/null.
# Usage: bash csi-spl-api/src/bash/tests/docker-exec-stdin.tst.sh [root]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$HERE/..}"
# shellcheck disable=SC2016 # a literal regex: the $ signs are the script's own text, not expansions
EXEMPT='hub-live-stack\.sh:[0-9]+:  if \[ -n "\$PG_CTR" \]; then docker exec -i "\$PG_CTR" psql .* "\$@"$'
hits="$(grep -rnE --include='*.sh' --exclude=docker-exec-stdin.tst.sh -- 'docker[[:space:]]+exec[[:space:]]+(-[a-zA-Z]*i[a-zA-Z]*[[:space:]]|--interactive)' "$ROOT" \
  | sed "s|^$ROOT/||" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
bad="$(printf '%s\n' "$hits" | grep -v '^$' | grep -vE '</dev/null|-f -([[:space:]]|;|$)' | grep -vE -- "$EXEMPT" || true)"
if [ -n "$bad" ]; then
  echo "FAIL - SPL-7670 docker exec -i reads the caller's stdin (add </dev/null, or pipe it on purpose with -f -):"
  echo "$bad"
  exit 1
fi
echo "ok   - SPL-7670 every docker exec -i under $(basename "$(cd "$ROOT" && pwd)")/ takes stdin from /dev/null or a pipe ($(printf '%s\n' "$hits" | grep -c . || true) call(s))"
