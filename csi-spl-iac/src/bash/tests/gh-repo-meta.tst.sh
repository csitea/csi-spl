#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_gh_repo_meta (SPL-10488, gh stubbed; no real GitHub write):
#   1. DRY_RUN default: prints diff for description, homepage and topics; no write
#   2. DRY_RUN=0 writes description, homepage and topics and reads them back
#   3. second run is a no-op ("metadata unchanged", 0 writes)
#   4. empty description, empty topics, >160 char description, >5 topics refused
#   5. no permission / gh failure is reported plainly (FATAL), no partial write
#   6. RED CONTROL: a copy whose dry run does not stop fails case 1
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/gh-repo-meta.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v jq >/dev/null && command -v yq >/dev/null || { echo "FAIL: jq and yq required"; exit 1; }
require_action "$FUNC"

mkdir -p "$T/bin" "$T/gh"
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh|$*" >>"$GH_STUB_LOG"
[[ "${GH_FAIL_READ:-0}" == 1 && "$1 $2" == "repo view" ]] && { echo "HTTP 403: Resource not accessible"; exit 1; }
[[ "${GH_FAIL_WRITE:-0}" == 1 && "$1 $2" == "api -X" ]] && { echo "HTTP 403: Must have admin rights"; exit 1; }
case "$1 $2 $3" in
  "repo view o/r") cat "$GH_STUB_DIR/repo.json" ;;
  "api -X PATCH") body="$(cat)"; jq --argjson b "$body" '.description = $b.description | .homepageUrl = $b.homepage' "$GH_STUB_DIR/repo.json" >"$GH_STUB_DIR/tmp.json" && mv "$GH_STUB_DIR/tmp.json" "$GH_STUB_DIR/repo.json" ;;
  "api -X PUT") body="$(cat)"; jq --argjson b "$body" '.repositoryTopics = [$b.names[] | {name: .}]' "$GH_STUB_DIR/repo.json" >"$GH_STUB_DIR/tmp.json" && mv "$GH_STUB_DIR/tmp.json" "$GH_STUB_DIR/repo.json" ;;
  *) echo "gh stub: unexpected $*" >&2; exit 3 ;;
esac
STUB
chmod +x "$T/bin/gh"

write_cnf() { printf 'env:\n  dns:\n    BASE_DOMAIN: example.invalid\n  github:\n    description: "%s"\n    topics: %s\n' "$1" "$2" >"$T/cnf.yaml"; }
reset_state() {
  printf '%s\n' '{"description":"old desc","homepageUrl":"","repositoryTopics":null}' >"$T/gh/repo.json"
  write_cnf "Open-source channel feed for AI agents and people." "[ai-agents, mcp]"
}
act() {
  local file="$1"; shift; : >"$T/calls.log"
  env -u GH_REPO -u GH_META_CNF -u DRY_RUN -u GH_FAIL_READ -u GH_FAIL_WRITE \
    PATH="$T/bin:$PATH" GH_STUB_LOG="$T/calls.log" GH_STUB_DIR="$T/gh" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/no-app" ORG=csi APP=spl \
    GH_REPO=o/r GH_META_CNF="$T/cnf.yaml" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }; do_require_bin() { :; }
    source "$1" && do_gh_repo_meta' _ "$file" >"$T/out" 2>&1; rc=$?
}
writes() { grep -cE '^gh\|api -X (PATCH|PUT)' "$T/calls.log" || true; }

reset_state
act "$FUNC"
((rc == 0 && $(writes) == 0)) && grep -qF "would update o/r metadata" "$T/out" && grep -qF "https://example.invalid" "$T/out" \
  && pass "1. DRY_RUN default prints plan with cnf homepage and writes nothing" || fail "1. dry run (rc=$rc): $(cat "$T/out")"

act "$FUNC" DRY_RUN=0
((rc == 0 && $(writes) == 2)) && grep -qF "OK o/r metadata updated" "$T/out" && [[ "$(jq -r .homepageUrl "$T/gh/repo.json")" == "https://example.invalid" ]] \
  && pass "2. DRY_RUN=0 writes description, homepage and topics and reads back" || fail "2. apply (rc=$rc): $(cat "$T/out")"

act "$FUNC" DRY_RUN=0
((rc == 0 && $(writes) == 0)) && grep -qF "OK o/r metadata unchanged" "$T/out" \
  && pass "3. second run is a no-op (0 writes)" || fail "3. idempotent (rc=$rc): $(cat "$T/out")"

write_cnf "" "[ai-agents]"; act "$FUNC" DRY_RUN=0
((rc == 1 && $(writes) == 0)) && grep -qF "description is empty" "$T/out" && pass "4a. empty description refused" || fail "4a: $(cat "$T/out")"
write_cnf "ok" "[]"; act "$FUNC" DRY_RUN=0
((rc == 1 && $(writes) == 0)) && grep -qF "topics must have 1..5" "$T/out" && pass "4b. empty topics refused" || fail "4b: $(cat "$T/out")"
write_cnf "$(printf 'x%.0s' {1..161})" "[ai-agents]"; act "$FUNC" DRY_RUN=0
((rc == 1 && $(writes) == 0)) && grep -qF "exceeds 160 chars" "$T/out" && pass "4c. >160 char description refused" || fail "4c: $(cat "$T/out")"
write_cnf "ok" "[a, b, c, d, e, f]"; act "$FUNC" DRY_RUN=0
((rc == 1 && $(writes) == 0)) && grep -qF "topics must have 1..5" "$T/out" && pass "4d. >5 topics refused" || fail "4d: $(cat "$T/out")"

reset_state
act "$FUNC" DRY_RUN=0 GH_FAIL_READ=1
((rc == 1 && $(writes) == 0)) && grep -qF "FATAL cannot read o/r via gh: HTTP 403" "$T/out" && pass "5a. read error reported plainly" || fail "5a: $(cat "$T/out")"
act "$FUNC" DRY_RUN=0 GH_FAIL_WRITE=1
((rc == 1)) && grep -qF "FATAL cannot update o/r description/homepage: HTTP 403" "$T/out" && pass "5b. write error reported plainly" || fail "5b: $(cat "$T/out")"

reset_state
sed 's/\[\[ "$dry" == 1 \]\]/[[ "$dry" == never ]]/' "$FUNC" >"$T/planted.func.sh"
act "$T/planted.func.sh"
if cmp -s "$FUNC" "$T/planted.func.sh"; then fail "6. RED CONTROL: nothing planted"
elif ((rc == 0 && $(writes) == 0)); then fail "6. RED CONTROL: dry run that writes was not caught"
else pass "6. RED CONTROL: dry run that writes fails case 1"; fi

echo "gh-repo-meta: $fails failure(s)"
((fails == 0))
