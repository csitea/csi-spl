#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_ready_e2e (spec 158 row E1), offline: the operator
# route, the readiness route, the proxy, git and the engine are stubs.
#   1. the happy path: U1..U6 PASS in order with their times; the create's
#      root key is never kept; the slug is synthetic (rdy-<8 hex>); the
#      invitee is a plus-address of the cnf mailbox; teardown deletes the
#      row, waits for the remove, drops ONLY its overlay line, marks the
#      reserve unpublished and forgets only its own dispatch
#   2. RED CONTROL, the reserve cron off: the host waits with no placeholder
#      -> FAIL at U3 naming the readiness reason (what V2 shows), no later
#      leg runs, the teardown still deletes the row and closes its host
#   3. controls: the invite not mailed -> FAIL U1; the answer 200 s after
#      the post -> FAIL U6; no answer at all with a desk seated -> FAIL
#      U6; the engine's sign-in on the address fails -> U3
#   4. refusals before any call: ENV=prd, another box, DRY_RUN=1, a
#      teardown with no run id, a bad run id, no E1_ADMIN_PW_FILE, one open
#      to its group; the admin sign-in refused -> stop before U1, no create
#   6. the engine's U3 leg (workspace-ready-e2e.py signin-host) on a fake
#      hub: the page on the address, then the sign-in at the API origin
#      with Origin: <address>; CONTROL: CORS does not admit the address ->
#      not ok; a page that hops to another host -> not ok
#   5. the operator calls carry the admin's session, the password is in no
#      output, argv, state file or log
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
IAC_LIB="$APP_ROOT/csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh"

cat >"$T/cnf.yaml" <<'Y'
env:
  mail:
    env:
      SPOOL_HUB_MAIL_SMTP_USER: relay@example.com
      SPOOL_HUB_MAIL_SMTP_HOST: smtp.example.com
  dns:
    api_fqdn: api.dev.example.com
  box:
    join_check_email: sys+admin@example.com
    join_check_tenant: t1
Y
( umask 077; echo 'adm-pw-s3cret' >"$T/pw-admin" )
# fake_ready <n> <state dir>: the readiness body of the n-th read
cat >"$T/ready.sh" <<'SH'
#!/usr/bin/env bash
n="$1"; st="$2"; now=$(date -u +%s)
host=waiting; hd="placeholder reserved 2026-11-30T03:00:00Z (ws-hidden-07)"
if [[ "${RESERVE_OFF:-0}" == 1 ]]; then hd="no placeholder in the private overlay yet (made on the overlay master box sat, or TENANT_VISIBLE=1)"
elif (( n >= 3 )); then host=ready; hd=""; fi
docs=waiting; [[ $host == ready ]] && docs=ok
pin=no_post; fa=no_post; fat=null
if [[ -f "$st/post.json" ]]; then pin=ok; fa=answered; fat="\"$(date -u -d "@$(( $(jq -r .posted_at "$st/post.json") + ${ANSWER_AFTER:-40} ))" +%FT%TZ)\""; fi
[[ "${NO_ANSWER:-0}" == 1 && $fa == answered ]] && { fa=waiting; fat=null; }
seats=waiting; (( n >= 2 )) && seats=seated
cat <<J
{"workspace":"x","steps":[
 {"step":"invite","u":"U2","state":"$([[ -f "$st/accept.json" ]] && echo accepted || echo sent)","detail":""},
 {"step":"host","u":"U3","state":"$host","detail":"$hd"},
 {"step":"docs","u":"U4","state":"$docs","detail":""},
 {"step":"pin","u":"U5","state":"$pin","detail":"box-wui pinned"},
 {"step":"seats","u":"U6","state":"$seats","detail":"1 of 1 listed desk boxes pinned here, 3 agents in the roster"},
 {"step":"first_answer","u":"U6","state":"$fa","detail":"","at":$fat}]}
J
SH
chmod +x "$T/ready.sh"

SNIPPET='
  spl_desk_box_default() { echo "${BOX:-sat}"; }
  do_spl_cloud_cnf() { SPL_CNF="$CNF"; SPL_FQDN=dev.example.com; SPL_ORG_APP=csi-spl; }
  spl_hub_operator_url() { SPL_HUB_URL=https://api.dev.example.com; }
  do_gcp_pin_account() { GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; echo pin >>"$STUB_LOG"; }
  do_gcp_require_live_account() { :; }
  spl_th_private_lib() { source "$IAC_LIB"; }
  spl_m3_imap_pass() { ( umask 077; echo relay-pw-s3cret >"$1" ); }
  sleep() { :; }
  spl_hub_operator_call() { echo "SA-CALL $*" >>"$STUB_LOG"; return 1; }
  spl_e1_op_call() {
    local st="$1"; shift
    echo "hub $1 $2 ${3:-} cookie=$(cat "$st/cookie-admin")" >>"$STUB_LOG"
    if [[ "$1" == POST ]]; then
      SPL_HUB_OP_STATUS=201
      SPL_HUB_OP_BODY="{\"root_private_key\":\"cm9vdC1zM2NyZXQ=\",\"invite\":{\"status\":\"invited\",\"mail\":\"${FAKE_MAIL:-sent}\"},\"box_wui_pin\":{\"status\":\"pinned\"}}"
      return 0
    fi
    local n; n=$(( $(cat "$T/n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$T/n"
    SPL_HUB_OP_STATUS=200; SPL_HUB_OP_BODY="$("$T/ready.sh" "$n" "$M3_STATE")"
  }
  python3() {
    [[ "$1" == *workspace-ready-e2e.py ]] || { command python3 "$@"; return; }
    echo "engine $2 $M3_TENANT $M3_HUMAN_EMAIL $E1_HOST_URL pass=$(stat -c %a "$M3_IMAP_PASS_FILE")" >>"$STUB_LOG"
    case "$2" in
      admin-login) [[ "${ADMIN_RC:-0}" == 0 ]] || { echo "{\"ok\":false,\"login_status\":401}"; return 1; }
        echo "spool_session=adm-cookie" >"$M3_STATE/cookie-admin"; echo "admin $E1_ADMIN_EMAIL $E1_ADMIN_TENANT $E1_ADMIN_PW_FILE" >>"$STUB_LOG"; echo "{\"ok\":true,\"login_status\":200}" ;;
      accept) echo "{\"ok\":true,\"mail_after_s\":12.5}" ;;
      signin-host) [[ "${SIGNIN_RC:-0}" == 0 ]] && echo "{\"ok\":true}" || { echo "{\"ok\":false,\"why\":\"no sign-in on the web address\"}"; return 1; } ;;
      docs) echo "{\"ok\":true,\"docs_status\":200}" ;;
      post) echo "{\"ok\":true,\"ack\":\"ack\",\"posted_at\":$(date +%s)}" ;;
    esac
  }
  od() { echo " 0a 1b 2c 3d"; }
  spl_via_proxy() { echo "proxy $*" >>"$STUB_LOG"; [[ "$1" == _spl_e1_delete_sql ]] && touch "$T/deleted"; [[ "$1" == _spl_e1_host_sql ]] && echo "host removed"; return 0; }
  trunk() { if [[ -e "$T/deleted" && -e "$T/trunk-after.yaml" ]]; then cat "$T/trunk-after.yaml"; else cat "$T/trunk-cnf.yaml"; fi; }
  git() {
    case "$*" in
      *" fetch "*) return 0 ;;
      *" show "*) trunk ;;
      *" grep -qE "*) trunk | grep -E "$5" >/dev/null ;;
      *" rev-parse --show-toplevel"*) echo "$T/cron-co" ;;
      *" symbolic-ref "*) echo "${CRON_BRANCH:-master}" ;;
      *" status "*) return 0 ;;
      *" merge "*) [[ "${CRON_FF:-1}" == 1 ]] && rm -f "$T/cron-co/csi-spl-cnf/csi-spl/dev.env.yaml" ;;
    esac
  }
  do_spl_workspace_ready_e2e'

# the reserve cron: no line (CRON_LINE unset), or one that cds into $T/cron-co
cat >"$T/fake-crontab" <<'SH'
#!/usr/bin/env bash
[[ -n "${CRON_LINE:-}" ]] && echo "* * * * * cd $T/cron-co && ./run -a do_spl_tenant_host_reserve # csi-spl:tenant-host-reserve"
exit 0
SH
chmod +x "$T/fake-crontab"
overlay() {  # the synthetic overlay: two other workspaces around the run's line, filled once the slug is known
  printf 'workspaces:\n  ws-hidden-01: other-one\n  ws-hidden-07: %s  # reserved 2026-11-30T03:00:00Z\n  ws-hidden-08: other-two\nforms_only:\n  - x\n' "${1:-zzz}" >"$T/overlay.yaml"
  chmod 600 "$T/overlay.yaml"
}
# run_e1 <case> [VAR=value]...: one run on its own state dir and stub log
run_e1() {
  local c="$1"; shift
  rm -f "$T/n" "$T/calls.log" "$T/deleted"; : >"$T/calls.log"; mkdir -p "$T/rs-$c"
  printf 'dev ws-hidden-03\ndev ws-hidden-07\nprd ws-hidden-07\n' >"$T/rs-$c/dispatched"
  in_orc SNIPPET="$SNIPPET" IN_ORC_RUN="spl-workspace-ready-e2e spl-m3-e2e spl-private-overlay-drop spl-box-update-install-cron" \
    CNF="$T/cnf.yaml" IAC_LIB="$IAC_LIB" T="$T" PRIVATE_OVERLAY_CRONTAB="$T/fake-crontab" \
    SPL_PRIVATE_CNF="$T/overlay.yaml" RESERVE_STATE_DIR="$T/rs-$c" SPL_STATE_DIR="$T/state-$c" \
    E1_RUN_ID="r-$c" E1_POLL=0 E1_HOST_WAIT=3 E1_STEP_WAIT=3 E1_ANSWER_WAIT=180 E1_TEARDOWN_WAIT=3 E1_ADMIN_PW_FILE="$T/pw-admin" DRY_RUN=0 SPL_PRIVATE_MASTER_BOX=sat "$@" \
    >"$T/out-$c" 2>&1
}
st_of() { echo "$T/state-$1/workspace-ready-e2e/r-$1"; }

# --- 1. the happy path ----------------------------------------------------------------
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n      - ws-hidden-07\n' >"$T/trunk-cnf.yaml"
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n' >"$T/trunk-after.yaml"
overlay rdy-0a1b2c3d
run_e1 ok; rc=$?
s="$(st_of ok)"; slug="$(sed -n 's/^slug=//p' "$s/run.env" 2>/dev/null)"
[[ $rc == 0 && "$slug" == rdy-0a1b2c3d ]] && pass "1. exit 0; the slug is synthetic: rdy-<8 hex of urandom>" || fail "1. slug '$slug': $(cat "$T/out-ok")"
for u in U1 U2 U3 U4 U5 U6; do
  grep -q "^PASS $u +[0-9]*s " "$T/out-ok" && pass "1. $u PASS with its time" || fail "1. $u: $(cat "$T/out-ok")"
done
[[ "$(cut -f1,2 "$s/results.tsv" | tr '\t\n' ': ')" == "U1:PASS U2:PASS U3:PASS U4:PASS U5:PASS U6:PASS " ]] \
  && pass "1. results.tsv: U1..U6 in order" || fail "1. results.tsv: $(cat "$s/results.tsv")"
grep -q 'within the 60 min target' "$T/out-ok" && grep -q 'answered 40s after the post; seats seated at +' "$T/out-ok" \
  && pass "1. U3 against the 60 min target, U6's answer and seats times" || fail "1. times: $(cat "$T/out-ok")"
! grep -q root_private_key "$s/create.json" && ! grep -rqs 'cm9vdC1zM2NyZXQ=\|s3cret' "$s" "$T/out-ok" \
  && pass "1. the root key and the relay password are kept nowhere" || fail "1. a secret was kept: $(ls "$s")"
jq -e '.id | test("^rdy-[0-9a-f]{8}$")' <<<"$(grep '^hub POST' "$T/calls.log" | cut -d' ' -f4- | sed 's/ cookie=.*//')" >/dev/null \
  && grep -q "^engine accept $slug relay+rdy-r-ok@example.com https://$slug.dev.example.com pass=600" "$T/calls.log" \
  && pass "1. the create names the slug; the invitee is relay+rdy-r-ok@; the engine has a 0600 password file" || fail "1. create: $(cat "$T/calls.log")"
grep -q "^proxy _spl_e1_delete_sql $slug 1$" "$T/calls.log" && grep -q "^proxy _spl_e1_host_sql $slug$" "$T/calls.log" \
  && pass "1. teardown: the row deleted (mapped=1), the remove read" || fail "1. teardown calls: $(cat "$T/calls.log")"

grep -q 'OK teardown: wf 40 removed the host' "$T/out-ok" && grep -q 'ws-hidden-07 dropped from the private overlay' "$T/out-ok" \
  && [[ "$(cat "$T/overlay.yaml")" == $'workspaces:\n  ws-hidden-01: other-one\n  ws-hidden-08: other-two\nforms_only:\n  - x' ]] \
  && [[ "$(stat -c %a "$T/overlay.yaml")" == 600 ]] && pass "1. teardown waits for the remove, then drops ONLY its overlay line (mode 600)" || fail "1. overlay: $(cat "$T/out-ok" "$T/overlay.yaml")"
[[ -e "$T/rs-ok/unpublished" && "$(cat "$T/rs-ok/dispatched")" == 'dev ws-hidden-03' ]] \
  && pass "1. the reserve is marked unpublished; ws-hidden-07 is forgotten (spl_private_overlay_drop, SPL-7243)" || fail "1. reserve state: $(cat "$T/rs-ok/dispatched")"

# E1_CMD=teardown resumes a kept run; trunk no longer maps it: the host row closes with the delete
s2="$T/state-td/workspace-ready-e2e/r-td"; mkdir -p "$s2"; printf 'slug=rdy-0a1b2c3d\nemail=x\nt0=1\n' >"$s2/run.env"
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n' >"$T/trunk-cnf.yaml"
overlay rdy-0a1b2c3d
run_e1 td E1_CMD=teardown; rc=$?
[[ $rc == 0 ]] && grep -q "^proxy _spl_e1_delete_sql rdy-0a1b2c3d 0$" "$T/calls.log" \
  && pass "1. E1_CMD=teardown resumes: the row deleted, a host trunk no longer maps closed with it" || fail "1. teardown: rc=$rc $(cat "$T/out-td" "$T/calls.log")"
! grep -q 'rdy-0a1b2c3d' "$T/overlay.yaml" && pass "1. resume: its overlay line is dropped too" || fail "1. resume overlay: $(cat "$T/overlay.yaml")"

# SPL-7243: the reserve cron's checkout still names the placeholder
mkdir -p "$T/cron-co/csi-spl-cnf/csi-spl"
# ... on master, clean: fast-forwarded, then the line goes
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-07\n' >"$T/cron-co/csi-spl-cnf/csi-spl/dev.env.yaml"
overlay rdy-0a1b2c3d; s3="$T/state-ff/workspace-ready-e2e/r-ff"; mkdir -p "$s3"; cp "$s2/run.env" "$s3/run.env"
run_e1 ff E1_CMD=teardown CRON_LINE=1; rc=$?
[[ $rc == 0 ]] && grep -q 'checkout no longer names ws-hidden-07 (fast-forwarded)' "$T/out-ff" && ! grep -q 'rdy-0a1b2c3d' "$T/overlay.yaml" \
  && pass "1. the cron checkout names it, on master: fast-forwarded, then the line is dropped" || fail "1. ff: rc=$rc $(cat "$T/out-ff")"
# ... CONTROL: on another branch: refused, the line kept, the teardown fails
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-07\n' >"$T/cron-co/csi-spl-cnf/csi-spl/dev.env.yaml"
overlay rdy-0a1b2c3d; s4="$T/state-nf/workspace-ready-e2e/r-nf"; mkdir -p "$s4"; cp "$s2/run.env" "$s4/run.env"
run_e1 nf E1_CMD=teardown CRON_LINE=1 CRON_BRANCH=feature; rc=$?
[[ $rc != 0 ]] && grep -q "is on 'feature', not master" "$T/out-nf" && grep -q 'ws-hidden-07: rdy-0a1b2c3d' "$T/overlay.yaml" \
  && pass "1. CONTROL: the cron checkout names it off master: the teardown fails, the line is kept" || fail "1. CONTROL nf: rc=$rc $(cat "$T/out-nf")"
rm -rf "$T/cron-co"

# --- 2. RED CONTROL: the reserve cron off ------------------------------------------------
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n' >"$T/trunk-cnf.yaml"
overlay
run_e1 off RESERVE_OFF=1; rc=$?
s="$(st_of off)"
cat "$T/out-off" | grep -E '^(PASS|FAIL) U' | sed 's/^/    /'
[[ $rc != 0 ]] && grep -q '^FAIL U3 +[0-9]*s host: waiting; no placeholder in the private overlay yet (made on the overlay master box sat' "$T/out-off" \
  && pass "2. CONTROL reserve off: stops at U3, naming the readiness reason the operator page shows" || fail "2. CONTROL: rc=$rc $(cat "$T/out-off")"
[[ "$(cut -f1,2 "$s/results.tsv" | tr '\t\n' ': ')" == "U1:PASS U2:PASS U3:FAIL " ]] && ! grep -qE '^engine (signin-host|docs|post) ' "$T/calls.log" \
  && pass "2. CONTROL: no leg after U3 ran" || fail "2. CONTROL legs: $(cat "$s/results.tsv" "$T/calls.log")"
grep -q '^proxy _spl_e1_delete_sql rdy-0a1b2c3d 0$' "$T/calls.log" && grep -q 'no overlay line to drop' "$T/out-off" \
  && pass "2. CONTROL: the teardown still deletes the row and closes its never-mapped host" || fail "2. CONTROL teardown: $(cat "$T/calls.log")"

# --- 3. controls --------------------------------------------------------------------------
run_e1 nomail FAKE_MAIL=not_configured; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U1 .*mail not_configured' "$T/out-nomail" && ! grep -qE '^engine (accept|signin-host|docs|post) ' "$T/calls.log" \
  && pass "3. CONTROL invite not mailed: FAIL U1, nothing after it" || fail "3. nomail: rc=$rc $(cat "$T/out-nomail")"
printf 'env:\n  dns:\n    mapped_tenants: []\n' >"$T/trunk-cnf.yaml"
run_e1 late ANSWER_AFTER=200; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U6 .*answered 200s after the post, over 180s' "$T/out-late" \
  && pass "3. CONTROL answer after 200 s: FAIL U6 (R4)" || fail "3. late: rc=$rc $(cat "$T/out-late")"
run_e1 mute NO_ANSWER=1 E1_ANSWER_WAIT=2; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U6 .*first_answer: waiting; .*seats: seated; 1 of 1 listed desk boxes pinned here' "$T/out-mute" \
  && grep -q '^PASS U5 ' "$T/out-mute" && ! grep -q '^PASS U6 ' "$T/out-mute" \
  && pass "3. CONTROL no answer, a desk seated: FAIL U6, naming both states" || fail "3. mute: rc=$rc $(cat "$T/out-mute")"
run_e1 nosign SIGNIN_RC=1; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U3 .*host ready, sign-in: .*no sign-in on the web address' "$T/out-nosign" \
  && pass "3. CONTROL no sign-in on the address: FAIL U3" || fail "3. nosign: rc=$rc $(cat "$T/out-nosign")"

# --- 5. the admin's session, never its password ------------------------------------------
grep -qx "admin sys+admin@example.com t1 $T/pw-admin" "$T/calls.log" 2>/dev/null || run_e1 ok5
grep -qx "admin sys+admin@example.com t1 $T/pw-admin" "$T/calls.log" \
  && [[ "$(grep -c '^hub ' "$T/calls.log")" -gt 1 && "$(grep '^hub ' "$T/calls.log" | grep -vc 'cookie=spool_session=adm-cookie$')" == 0 ]] \
  && ! grep -q '^SA-CALL' "$T/calls.log" \
  && pass "5. the cnf join-check admin signs in once; the create and every readiness read carry its session, none the SA" || fail "5. session: $(cat "$T/calls.log")"
! grep -rqs 'adm-pw-s3cret' "$T"/out-* "$T"/calls.log "$T"/state-* && pass "5. the admin password is in no output, log or state file" || fail "5. the password leaked"

# --- 4. refusals before any call ------------------------------------------------------------
refused() {  # <case> <needle> <label> [VAR=value]...
  local c="$1" n="$2" l="$3"; shift 3
  run_e1 "$c" "$@"; local rc=$?
  [[ $rc != 0 && ! -s "$T/calls.log" ]] && grep -q "$n" "$T/out-$c" && pass "4. $l: refused before any call" || fail "4. $l: rc=$rc $(cat "$T/out-$c" "$T/calls.log")"
}
refused prd 'dev only' "ENV=prd" ENV=prd
refused box 'does not hold the master private overlay' "another box" BOX=desk-b
refused nomaster 'SPL_PRIVATE_MASTER_BOX is not set' "no master box named" SPL_PRIVATE_MASTER_BOX=
refused tdid 'needs E1_RUN_ID' "a teardown with no run id" E1_CMD=teardown E1_RUN_ID=
refused badid 'must be \[a-z0-9-\]' "a bad run id" E1_RUN_ID=Bad_Id
refused nopw 'E1_ADMIN_PW_FILE is not set' "no E1_ADMIN_PW_FILE" E1_ADMIN_PW_FILE=
cp "$T/pw-admin" "$T/pw-open"; chmod 640 "$T/pw-open"
refused openpw 'open to its group or others (mode 640)' "a password file open to its group" E1_ADMIN_PW_FILE="$T/pw-open"
run_e1 noadmin ADMIN_RC=1; rc=$?
[[ $rc != 0 ]] && grep -q 'FATAL the operator admin did not sign in ({"ok":false,"login_status":401}): stop; no password reset' "$T/out-noadmin" \
  && ! grep -q '^hub POST' "$T/calls.log" && pass "4. the admin sign-in refused: stops before U1, no create, no reset" || fail "4. noadmin: rc=$rc $(cat "$T/out-noadmin" "$T/calls.log")"
run_e1 dry DRY_RUN=1; rc=$?
[[ $rc == 0 && ! -s "$T/calls.log" ]] && grep -q 'OK DRY_RUN nothing was called' "$T/out-dry" \
  && pass "4. DRY_RUN=1: says what it would do, calls nothing" || fail "4. dry: rc=$rc $(cat "$T/out-dry" "$T/calls.log")"

# --- 6. the engine's U3 leg on a fake hub -----------------------------------------------------
cat >"$T/fakehub.py" <<'PY2'
import http.server, json, os
CORS = os.environ.get("FAKE_CORS", "1") == "1"
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body, ctype="application/json", hdrs=()):
        raw = (json.dumps(body) if ctype == "application/json" else body).encode()
        self.send_response(code); self.send_header("Content-Type", ctype)
        o = self.headers.get("Origin")
        if CORS and o: self.send_header("Access-Control-Allow-Origin", o); self.send_header("Access-Control-Allow-Credentials", "true")
        for k, v in hdrs: self.send_header(k, v)
        self.send_header("Content-Length", str(len(raw))); self.end_headers(); self.wfile.write(raw)
    def do_GET(self):
        if self.path == "/hop/": self.send_response(302); self.send_header("Location", "http://localhost:%d/" % self.server.server_address[1]); self.end_headers(); return
        if self.path in ("/", "/hop/x"): return self.out(200, "<html>wui</html>", "text/html; charset=utf-8")
        if self.path == "/api/v1/auth/session":
            ok = "spool_session=fake" in (self.headers.get("Cookie") or "")
            return self.out(200 if ok else 401, {"hum": "HUM-9", "t": "rdy-0a1b2c3d"} if ok else {})
        self.out(404, {})
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path == "/api/v1/auth/login": return self.out(200, {"hum": "HUM-9"}, hdrs=[("Set-Cookie", "spool_session=fake; Path=/")])
        self.out(404, {})
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); print(s.server_address[1], flush=True); s.serve_forever()
PY2
leg() {  # <case> <FAKE_CORS> <host path>: sets out6, rc6
  local d="$T/leg-$1"; mkdir -p "$d"; ( umask 077; echo pw-x >"$d/pw-invitee" )
  coproc FH { FAKE_CORS="$2" exec python3 -u "$T/fakehub.py" 2>/dev/null; }
  local pid=$FH_PID port; read -r port <&"${FH[0]}"
  out6=$(M3_HUB_URL="http://127.0.0.1:$port" M3_AUTH_URL="http://127.0.0.1:$port" M3_TENANT=rdy-0a1b2c3d M3_STATE="$d" \
    M3_HUMAN_EMAIL=x@example.com E1_HOST_URL="http://127.0.0.1:$port$3" python3 -B "$PROJ_ROOT/src/bash/scripts/workspace-ready-e2e.py" signin-host 2>&1); rc6=$?
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
}
leg ok 1 ""
[[ $rc6 == 0 ]] && jq -e '.ok and .login_cors and .session_cors and .session_names_workspace and .no_hop' <<<"$out6" >/dev/null \
  && pass "6. U3 leg: page on the address, sign-in at the API origin admitted by CORS, session names the workspace" || fail "6. U3 leg: rc=$rc6 $out6"
leg nocors 0 ""
[[ $rc6 != 0 ]] && jq -e '(.ok | not) and (.login_cors | not)' <<<"$out6" >/dev/null \
  && pass "6. CONTROL CORS does not admit the address: not ok" || fail "6. nocors: rc=$rc6 $out6"
leg hop 1 "/hop"
[[ $rc6 != 0 ]] && jq -e '(.ok | not) and (.no_hop | not)' <<<"$out6" >/dev/null \
  && pass "6. CONTROL the page hops to another host: not ok" || fail "6. hop: rc=$rc6 $out6"
grep -q 'pw-x' <<<"$out6" && fail "6. the password reached the output" || pass "6. the password is not in the engine's output"

echo "--- $fails failure(s)"
[[ $fails -eq 0 ]]
