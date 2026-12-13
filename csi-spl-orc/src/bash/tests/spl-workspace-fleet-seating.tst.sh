#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_fleet_seating (spec 058 / spec 158 4.2.1),
#          driven against a stub hub: a local HTTP server that answers
#          GET and PATCH /v1/operator/workspaces/{id} and records every
#          request with its body. The real spl_hub_operator_call runs (curl,
#          the -K header file); only gcloud and the cnf are stubbed.
#   1. the dry run (the default) GETs the workspace, prints the PATCH and
#      sends no write
#   2. bad input (WS, FLEET_SEATING, FLEET_SEATING_FORCE, DRY_RUN) and csitea without
#      FLEET_SEATING_FORCE=1 are refused before any request; a generic FORCE=1
#      alone opens nothing (it is ignored)
#   3. csitea with FLEET_SEATING_FORCE=1 passes the guard (dry run)
#   4. an unknown workspace (404) is refused, dry run and DRY_RUN=0 alike,
#      and no PATCH is sent
#   5. DRY_RUN=0 PATCHes {"fleet_seating":<bool>} with the bearer token and
#      reads the stored value back from the answer: true and false
#   6. RED CONTROL of the read back: a hub answering another value fails;
#      a 500 on the PATCH fails; a 403 names the operator allowlist
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

cat >"$T/hub.py" <<'PY'
import http.server, json, sys
log, portfile = sys.argv[1], sys.argv[2]
KNOWN = {"demo", "csitea", "liar", "broke"}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, code, body, sent=""):
        with open(log, "a") as f:
            f.write("%s %s %s %s\n" % (self.command, self.path, self.headers.get("Authorization", "-"), sent or "-"))
        raw = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)
    def ws(self):
        return self.path.rsplit("/", 1)[-1]
    def do_GET(self):
        ws = self.ws()
        if ws == "not-sa":
            return self.answer(403, {"error": "not_operator"})
        if ws not in KNOWN:
            return self.answer(404, {"error": "not_found", "detail": "no such workspace"})
        self.answer(200, {"workspace": {"id": ws}, "audit": []})
    def do_PATCH(self):
        ws, raw = self.ws(), self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        want = json.loads(raw).get("fleet_seating")
        if ws == "broke":
            return self.answer(500, {"error": "internal", "detail": "fleet seating not saved"}, raw)
        got = False if ws == "liar" else want
        self.answer(200, {"workspace": {"id": ws}, "fleet_seating": got}, raw)
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(portfile, "w").write(str(s.server_address[1]))
s.serve_forever()
PY
# --pdeathsig: the stub dies with this shell, even a SIGKILLed one that runs
# no EXIT trap (SPL-7136, test-stub-leak.tst.sh)
setpriv --pdeathsig KILL python3 "$T/hub.py" "$T/reqs" "$T/port" &
hub_pid=$!
trap '{ kill "$hub_pid"; wait "$hub_pid"; } 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 1 50); do [[ -s "$T/port" ]] && break; sleep 0.1; done
[[ -s "$T/port" ]] || { echo "FAIL: the stub hub did not start"; exit 1; }
HUB="http://127.0.0.1:$(cat "$T/port")"

run() {
  : >"$T/reqs"
  env -u WS -u FLEET_SEATING -u FORCE -u FLEET_SEATING_FORCE -u DRY_RUN PROJ_PATH="$PROJ_ROOT" ENV=prd HUB="$HUB" STATE="$T" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { SPL_CNF=/dev/null SPL_PROJECT=csi-spl-prd SPL_STATE_DIR="$STATE"; }
    spl_hub_operator_url() { SPL_HUB_URL="$HUB"; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; }
    do_gcp_require_live_account() { :; }
    gcloud() { echo stub-id-token; }
    do_spl_workspace_fleet_seating' >"$T/o" 2>&1
}
no_patch() { ! grep -q '^PATCH ' "$T/reqs"; }

# --- 1. dry run ---------------------------------------------------------------
run WS=demo FLEET_SEATING=true; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'GET /v1/operator/workspaces/demo Bearer stub-id-token -' "$T/reqs" && no_patch \
  && grep -q "DRY_RUN would PATCH $HUB/v1/operator/workspaces/demo {\"fleet_seating\":true} (prd workspace demo" "$T/o" \
  && pass "1. the dry run GETs the workspace, prints the PATCH, sends no write" || fail "1. dry: rc=$rc $(cat "$T/reqs" "$T/o")"

# --- 2. refusals before any request ---------------------------------------------
for bad in "WS=Demo_X FLEET_SEATING=true" "WS= FLEET_SEATING=true" "WS=demo FLEET_SEATING=yes" \
  "WS=demo FLEET_SEATING=true FLEET_SEATING_FORCE=2" "WS=demo FLEET_SEATING=true DRY_RUN=2" \
  "WS=csitea FLEET_SEATING=true DRY_RUN=0" "WS=csitea FLEET_SEATING=false" \
  "WS=csitea FLEET_SEATING=true FORCE=1" "WS=csitea FLEET_SEATING=true FORCE=1 DRY_RUN=0"; do
  # shellcheck disable=SC2086 # word-split on purpose: one case is several VAR=value words
  run $bad; rc=$?
  [[ $rc -ne 0 && ! -s "$T/reqs" ]] && pass "2. $bad refused before any request" || fail "2. $bad: rc=$rc $(cat "$T/reqs" "$T/o")"
done
run WS=csitea FLEET_SEATING=true; grep -q 'csitea is the operator workspace' "$T/o" \
  && pass "2. the csitea refusal says why" || fail "2. csitea text: $(cat "$T/o")"

# --- 3. csitea with FLEET_SEATING_FORCE=1 ---------------------------------------
run WS=csitea FLEET_SEATING=true FLEET_SEATING_FORCE=1; rc=$?
[[ $rc -eq 0 ]] && grep -q '^GET /v1/operator/workspaces/csitea ' "$T/reqs" && no_patch && grep -q 'DRY_RUN would PATCH' "$T/o" \
  && pass "3. FLEET_SEATING_FORCE=1 lets csitea through the guard" || fail "3. force: rc=$rc $(cat "$T/reqs" "$T/o")"

# --- 4. unknown workspace ---------------------------------------------------------
for d in 1 0; do
  run WS=gone FLEET_SEATING=true DRY_RUN=$d; rc=$?
  [[ $rc -eq 1 ]] && no_patch && grep -q "no workspace 'gone' in prd (404): nothing sent" "$T/o" \
    && pass "4. an unknown workspace is refused (DRY_RUN=$d), no PATCH" || fail "4. unknown DRY_RUN=$d: rc=$rc $(cat "$T/reqs" "$T/o")"
done

# --- 5. the write and its read back -------------------------------------------------
for v in true false; do
  run WS=demo FLEET_SEATING=$v DRY_RUN=0; rc=$?
  [[ $rc -eq 0 ]] && grep -qx "PATCH /v1/operator/workspaces/demo Bearer stub-id-token {\"fleet_seating\":$v}" "$T/reqs" \
    && grep -q "^OK prd workspace demo fleet_seating=$v (read back" "$T/o" \
    && pass "5. DRY_RUN=0 PATCHes fleet_seating=$v and reads it back" || fail "5. write $v: rc=$rc $(cat "$T/reqs" "$T/o")"
done

# --- 6. red controls ------------------------------------------------------------------
run WS=liar FLEET_SEATING=true DRY_RUN=0; rc=$?
[[ $rc -eq 1 ]] && grep -q "read back of liar fleet_seating in prd is 'false', not true" "$T/o" \
  && pass "6. RED CONTROL: a read back other than the value asked fails" || fail "6. liar: rc=$rc $(cat "$T/o")"
run WS=broke FLEET_SEATING=true DRY_RUN=0; rc=$?
[[ $rc -eq 1 ]] && grep -q 'failed (http 500): fleet seating not saved' "$T/o" \
  && pass "6. a 500 on the PATCH fails with the hub's detail" || fail "6. 500: rc=$rc $(cat "$T/o")"
run WS=not-sa FLEET_SEATING=true; rc=$?
[[ $rc -eq 1 ]] && no_patch && grep -q 'SPOOL_HUB_OPERATOR_EMAILS' "$T/o" \
  && pass "6. a 403 names the operator allowlist" || fail "6. 403: rc=$rc $(cat "$T/o")"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
