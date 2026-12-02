#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_gcp_hub_unrouted_check (SPL-7025, SPL-6957, spec 146), offline:
#          gcloud is a stub that records every call and serves a fixture
#          shaped like the prd 2026-12-01 09:2x 429 streak: instance A's last
#          routed request at 09:27:00, its liveness probe (GET /healthz on
#          127.0.0.1) every 30 s on, one socket held to 09:31:00, 429s at
#          09:29:30 and instance B starting at 09:31:02.
#   1. Bad UNROUTED_AFTER_S / MARGIN_S / READ_PAD_S / SINCE / UNTIL /
#      HUB_UNROUTED_LIMIT -> refused before any gcloud call.
#   2. Read-only: every non-auth call pinned --account=<env SA>, in a private
#      gcloud config, no mutating verb; the filter names the service, the
#      window padded by READ_PAD_S and the four sources.
#   3. The incident: A's last routed is 09:27:00 (the probes are not routed),
#      held 240 s > W+margin with B starting and 429s -> FAIL, rc 3.
#   4. The fixed hub: A closes its socket 60 s after (hub unrouted line) ->
#      OK, rc 0, the unrouted close shown.
#   5. A failing read -> rc 1, FATAL, no table.
#   CONTROL: the same long hold with nothing waiting (no start, no 429) is a
#   quiet instance, not a held slot -> OK.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
F="$PROJ_ROOT/src/bash/run/gcp-hub-unrouted-check.func.sh"
H="$PROJ_ROOT/src/bash/run/gcp-hub-instance-health.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v jq >/dev/null || { echo "SKIP: no jq"; exit 0; }
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }

require_action "$F"
bash -n "$F" && pass "bash -n $(basename "$F")" || fail "bash -n $(basename "$F")"

DEV_SA=csi-spl-dev@csi-spl-dev.iam.gserviceaccount.com
mkdir -p "$T/home/.gcp/.csi" "$T/stub"
printf '{"type":"service_account","client_email":"%s"}\n' "$DEV_SA" >"$T/home/.gcp/.csi/key-csi-spl-dev.json"
printf 'env:\n  hub:\n    service_name: hub-svc-dev\n' >"$T/cnf.yaml"

A=00e8a408aaaaaaaaaaaaaaaaaaaaaaaa8e126b72
B=00e8a408bbbbbbbbbbbbbbbbbbbbbbbbe79a9782
REV=hub-svc-dev-00900-abc
# http <instance> <mm:ss end> <path> <host> <dur ms>
http() {
  printf '{"timestamp":"2026-12-01T09:%s.123456Z","resource":{"labels":{"revision_name":"%s"}},"labels":{"instanceId":"%s"},"jsonPayload":{"message":"http","path":"%s","host":"%s","dur":%s}},\n' "$2" "$REV" "$1" "$3" "$4" "$5"
}
# line <instance> <mm:ss> <message>
line() {
  printf '{"timestamp":"2026-12-01T09:%s Z","resource":{"labels":{"revision_name":"%s"}},"labels":{"instanceId":"%s"},"jsonPayload":{"message":"%s"}},\n' "$2" "$REV" "$1" "$3" | sed 's/ Z"/Z"/'
}
start() {
  printf '{"timestamp":"2026-12-01T09:%s.359Z","resource":{"labels":{"revision_name":"%s"}},"labels":{"instanceId":"%s"},"textPayload":"STARTUP HTTP probe succeeded after 3 attempts"},\n' "$2" "$REV" "$1"
}
e429() {
  printf '{"timestamp":"2026-12-01T09:%s.5Z","resource":{"labels":{"revision_name":"%s"}},"httpRequest":{"status":429}},\n' "$1" "$REV"
}
# fixture <socket end mm:ss> <socket dur ms> <pressure 0|1> <unrouted line 0|1>
fixture() {
  local s
  {
    echo '['
    http "$A" 26:59 /v1/pins api.example.com 12
    http "$A" 27:00 /v1/wui/revision api.example.com 3
    for s in 27:16 27:46 28:16 28:46 29:16 29:46 30:16 30:46; do http "$A" "$s" /healthz 127.0.0.1 1; done
    http "$A" "$1" /v1/ws api.example.com "$2"
    [[ "$4" == 1 ]] && line "$A" 28:00 "hub unrouted: closing sockets"
    line "$A" "$1" "hub draining"
    if [[ "$3" == 1 ]]; then
      e429 29:30; e429 29:31
      start "$B" 31:02
    fi
    http "$B" 31:05 /v1/pins api.example.com 9
    echo '{"timestamp":"2026-12-01T09:31:06Z","labels":{"instanceId":"'"$B"'"},"jsonPayload":{"message":"box beat"}}'
    echo ']'
  } >"$5"
}
fixture 31:00 270000 1 0 "$T/incident.json"
fixture 28:00 210000 1 1 "$T/fixed.json"
fixture 31:00 270000 0 0 "$T/quiet.json"

cat >"$T/stub/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "${CLOUDSDK_CONFIG-<unset>}|$*" >>"$STUB_LOG"
arg() { local a; for a in "${@:2}"; do [[ "$a" == "$1="* ]] && { echo "${a#*=}"; return; }; done; }
case "$*" in
  "auth activate-service-account"*) jq -r .client_email "$(arg --key-file "$@")" >"$CLOUDSDK_CONFIG/active" ;;
  "auth list"*) cat "$CLOUDSDK_CONFIG/active" 2>/dev/null ;;
  "logging read"*) [[ "${READ_FAIL:-}" == 1 ]] && { echo "ERROR: PERMISSION_DENIED" >&2; exit 1; }; cat "$ENTRIES" ;;
  *) : ;;
esac
exit 0
EOF
chmod +x "$T/stub/gcloud"

act() {
  : >"$T/calls.log"
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u SINCE -u UNTIL -u UNROUTED_AFTER_S -u MARGIN_S -u READ_PAD_S -u HUB_UNROUTED_LIMIT \
    HOME="$T/home" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" CNF="$T/cnf.yaml" SINCE=2026-12-01T09:20:00Z \
    ENTRIES="$T/incident.json" ORG=csi APP=spl PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" ENV=dev "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }; quit_on() { :; }; do_require_bin() { :; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "'"$H"'" "'"$F"'"; do source "$f"; done
    do_spl_merged_cnf() { cp "$CNF" "$3"; }
    do_gcp_hub_unrouted_check' >"$T/out" 2>&1
}
MUT='(add-iam-policy-binding|remove-iam-policy-binding|set-iam-policy| create | delete | update | deploy |sinks |buckets )'
# row <instance_8> -> its table row's fields 3..10
row() { awk -F'\t' -v i="$1" '$2 == i {print $3, $4, $5, $6, $7, $8, $9, $10}' "$T/out"; }

# --- 1. input guards -----------------------------------------------------------
for bad in UNROUTED_AFTER_S=0 UNROUTED_AFTER_S=x MARGIN_S=-1 READ_PAD_S=1m SINCE=abc UNTIL=30m HUB_UNROUTED_LIMIT=0; do
  act "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "FATAL ${bad%%=*}" "$T/out" && pass "1. $bad refused before gcloud" || fail "1. $bad: rc=$rc $(cat "$T/out")"
done

# --- 2. read-only, pinned --------------------------------------------------------
act UNTIL=2026-12-01T09:35:00Z; rc=$?
n=$(grep -vE '\|auth ' "$T/calls.log" | wc -l); na=$(grep -vE '\|auth ' "$T/calls.log" | grep -c -- "--account=$DEV_SA")
[[ $n -eq 1 && $na -eq 1 ]] && pass "2. the one gcloud read is pinned --account=$DEV_SA" || fail "2. $na of $n calls pinned: $(cat "$T/calls.log")"
grep -q '<unset>|' "$T/calls.log" && fail "2. a call ran under the shared config" || pass "2. every call ran in a private gcloud config"
grep -qE "$MUT" "$T/calls.log" && fail "2. a mutating verb: $(grep -E "$MUT" "$T/calls.log")" || pass "2. no mutating gcloud verb"
rd=$(grep 'logging read' "$T/calls.log")
grep -q 'service_name="hub-svc-dev"' <<<"$rd" && grep -q 'timestamp>="2026-12-01T09:20:00Z" AND timestamp<="2026-12-01T09:45:00Z"' <<<"$rd" \
  && grep -q '"hub unrouted: closing sockets"' <<<"$rd" && grep -q 'STARTUP HTTP probe succeeded' <<<"$rd" && grep -q 'httpRequest.status=429' <<<"$rd" \
  && pass "2. the filter names the service, the window + READ_PAD_S 600 s and the four sources" || fail "2. filter: $rd"

# --- 3. the incident -----------------------------------------------------------------
[[ $rc -eq 3 ]] && pass "3. the incident: rc=3" || fail "3. incident rc=$rc $(cat "$T/out")"
[[ "$(row 8e126b72)" == "- 2026-12-01T09:27:00Z 2026-12-01T09:31:00Z 240 - 2026-12-01T09:31:00Z 2026-12-01T09:31:00Z 3" ]] \
  && pass "3. A: last routed 09:27:00 (8 probes after it not routed), held to 09:31:00 = 240 s, 2 x 429 + B's start" || fail "3. A row: '$(row 8e126b72)' $(cat "$T/out")"
grep -q "^FAIL instance $A held a request 240 s after" "$T/out" && pass "3. A FAILs (full id)" || fail "3. no FAIL for A: $(cat "$T/out")"
grep -q "^FAIL instance $B" "$T/out" && fail "3. B, which only started, was blamed" || pass "3. B is listed, not blamed"
[[ "$(row e79a9782 | cut -d' ' -f1)" == 2026-12-01T09:31:02Z ]] && pass "3. B's start is its STARTUP line" || fail "3. B row: '$(row e79a9782)'"
grep -q '^VERDICT FAIL 1 of 2' "$T/out" && pass "3. verdict FAIL 1 of 2" || fail "3. verdict: $(tail -1 "$T/out")"

# --- 4. the fixed hub ---------------------------------------------------------------
act ENTRIES="$T/fixed.json" UNTIL=2026-12-01T09:35:00Z; rc=$?
[[ $rc -eq 0 ]] && grep -q '^VERDICT OK 2 instance' "$T/out" && ! grep -q '^FAIL' "$T/out" && pass "4. the fixed hub: rc=0, OK" || fail "4. fixed: rc=$rc $(cat "$T/out")"
[[ "$(row 8e126b72 | cut -d' ' -f3-5)" == "2026-12-01T09:28:00Z 60 2026-12-01T09:28:00Z" ]] && pass "4. A held 60 s, its unrouted close shown" || fail "4. A row: '$(row 8e126b72)'"

# --- 5. failing read ----------------------------------------------------------------
act READ_FAIL=1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'FATAL gcloud logging read failed' "$T/out" && ! grep -q '^revision' "$T/out" && pass "5. a failing read: rc=1, FATAL, no table" || fail "5. read fail: rc=$rc $(tail -3 "$T/out")"

# --- CONTROL ------------------------------------------------------------------------
act ENTRIES="$T/quiet.json" UNTIL=2026-12-01T09:35:00Z; rc=$?
[[ $rc -eq 0 && "$(row 8e126b72 | cut -d' ' -f4)" == 240 ]] && grep -q '^VERDICT OK' "$T/out" \
  && pass "CONTROL: the same 240 s hold with nothing waiting -> OK (a quiet instance is not a held slot)" || fail "CONTROL: rc=$rc $(cat "$T/out")"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
