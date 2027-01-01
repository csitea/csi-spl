#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_ready_e2e (spec 158 row E1), offline: gcloud, curl
# (the operator and readiness routes), the proxy, git and the engine are stubs.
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
#      U6; an answer with no time, or one before the post -> FAIL U6; the
#      engine's sign-in on the address fails -> U3; the accept, the docs read
#      or the pin fails -> U2, U4, U5
#   4. refusals before any call: ENV=prd, another box, DRY_RUN=1, a
#      teardown with no run id, a bad run id; the dry run names no
#      administrator and no password file
#   6. the engine's U3 leg (workspace-ready-e2e.py signin-host) on a fake
#      hub: the page on the address, then the sign-in at the API origin
#      with Origin: <address>; CONTROL: CORS does not admit the address ->
#      not ok; a page that hops to another host -> not ok
#   5. the create and every readiness read carry the service account's Bearer,
#      a fresh token per call, and no cookie; no password file is needed and an
#      old E1_ADMIN_PW_FILE is never read; the token is in no output, state
#      file or curl argument; the create's root key is in no jq argument;
#      CONTROLS: 401, 403, 503 or no token at the create -> FAIL U1, one call;
#      401 or 403 at a read -> FAIL at once; 503 at a read -> read again, FAIL
#      when the budget ends
#   7. the teardown's guards: another workspace's slug or none, a trunk that
#      does not read, a failed delete, a host wf 40 has not removed: rc != 0,
#      the overlay line kept; the host row is closed only with no placeholder;
#      the delete's SQL names the run's tenant in every statement
#   8. the run's secrets: gone after a run, a TERM, an INT and an exit in the
#      middle, and first thing in E1_CMD=teardown; E1_KEEP=1; a used run id
#   9. spl_e1_guard alone: however it ends, the EXIT trap it found runs once,
#      after the secrets are gone, and the exit code stays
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
Y
( umask 077; echo 'adm-pw-s3cret' >"$T/pw-admin" )
# fake_ready <n> <state dir>: the readiness body of the n-th read
cat >"$T/ready.sh" <<'SH'
#!/usr/bin/env bash
n="$1"; st="$2"; now=$(date -u +%s)
host=waiting; hd="placeholder reserved 2026-11-30T03:00:00Z (ws-hidden-07)"
if [[ "${RESERVE_OFF:-0}" == 1 ]]; then hd="no placeholder in the private overlay yet (made on the overlay master box box-m, or TENANT_VISIBLE=1)"
elif (( n >= 3 )); then host=ready; hd=""; fi
docs=waiting; [[ $host == ready ]] && docs=ok
pin=no_post; fa=no_post; fat=null
if [[ -f "$st/post.json" ]]; then pin=ok; fa=answered; fat="\"$(date -u -d "@$(( $(jq -r .posted_at "$st/post.json") + ${ANSWER_AFTER:-40} ))" +%FT%TZ)\""; fi
[[ "${BAD:-}" == pin && $pin == ok ]] && pin=unsigned
[[ "${NO_AT:-0}" == 1 ]] && fat='""'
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
  spl_desk_box_default() { echo "${BOX:-box-m}"; }
  do_spl_cloud_cnf() { SPL_CNF="$CNF"; SPL_FQDN=dev.example.com; SPL_ORG_APP=csi-spl; }
  spl_hub_operator_url() { SPL_HUB_URL=https://api.dev.example.com; }
  do_gcp_pin_account() { GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; echo pin >>"$STUB_LOG"; }
  do_gcp_require_live_account() { :; }
  spl_th_private_lib() { source "$IAC_LIB"; }
  spl_m3_imap_pass() { ( umask 077; echo relay-pw-s3cret >"$1" ); }
  sleep() { case "${BAD:-}" in exit) exit 7 ;; TERM | INT) kill -s "$BAD" $$ ;; esac; }  # the first wait is U3, signed in
  do_wait_tees() { echo "tees waited"; }  # run.sh main sets this EXIT trap
  trap do_wait_tees EXIT
  jq() { printf "%s\n" "$*" >>"$T/jq-argv.log"; command jq "$@"; }
  # the real spl_e1_op_call and spl_hub_operator_call run on these two
  gcloud() {
    echo "gcloud $*" >>"$STUB_LOG"
    [[ "${NO_TOKEN:-0}" == 0 ]] || return 1
    local k; k=$(( $(cat "$T/tok" 2>/dev/null || echo 0) + 1 )); echo "$k" >"$T/tok"; echo "tok-$k-s3cret"
  }
  # CREATE_ST / READ_ST: what the hub answers; READ_ST from the READ_FROM-th read on, for READ_TIMES reads
  curl() {
    printf "%s\n" "$*" >>"$T/curl-argv.log"
    local m="" b="" u="" hdr="" st=200 n
    while (( $# )); do
      case "$1" in
        -K) hdr="$(cat "$2")"; shift ;;
        -X) m="$2"; shift ;;
        --data-binary) b="$(cat)"; shift ;;
        -m | -o | -w | -H) shift ;;
        http*) u="${1#https://api.dev.example.com}" ;;
      esac
      shift
    done
    if [[ "$m" == POST ]]; then st="${CREATE_ST:-201}"
    else
      n=$(( $(cat "$T/n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$T/n"
      (( n < ${READ_FROM:-1} || n >= ${READ_FROM:-1} + ${READ_TIMES:-9999} )) || st="${READ_ST:-200}"
    fi
    echo "hub $m $u $b auth=$hdr st=$st" >>"$STUB_LOG"
    case "$st" in
      201) printf "%s" "{\"root_private_key\":\"cm9vdC1zM2NyZXQ=\",\"invite\":{\"status\":\"invited\",\"mail\":\"${FAKE_MAIL:-sent}\"},\"box_wui_pin\":{\"status\":\"pinned\"}}" ;;
      200) "$T/ready.sh" "$n" "$M3_STATE" ;;
      *) printf "%s" "{\"error\":\"refused_$m\",\"detail\":\"x\"}" | tr A-Z a-z ;;
    esac
    printf "%s" "$st"
  }
  python3() {
    [[ "$1" == *workspace-ready-e2e.py ]] || { command python3 "$@"; return; }
    [[ -z "${E1_ADMIN_EMAIL:-}${E1_ADMIN_TENANT:-}" ]] || echo "ADMIN-ENV $2" >>"$STUB_LOG"
    echo "engine $2 $M3_TENANT $M3_HUMAN_EMAIL $E1_HOST_URL pass=$(stat -c %a "$M3_IMAP_PASS_FILE")" >>"$STUB_LOG"
    case "$2" in
      accept) ( umask 077; echo inv-pw-s3cret >"$M3_STATE/pw-invitee"; echo c >"$M3_STATE/cookie-api" )
        [[ "${BAD:-}" != accept ]] || { echo "{\"ok\":false}"; return 1; }
        echo "{\"ok\":true,\"mail_after_s\":12.5}" ;;
      signin-host) [[ "${SIGNIN_RC:-0}" == 0 ]] && echo "{\"ok\":true}" || { echo "{\"ok\":false,\"why\":\"no sign-in on the web address\"}"; return 1; } ;;
      docs) [[ "${BAD:-}" != docs ]] || { echo "{\"ok\":false,\"docs_status\":503}"; return 1; }
        echo "{\"ok\":true,\"docs_status\":200}" ;;
      post) echo "{\"ok\":true,\"ack\":\"ack\",\"posted_at\":$(date +%s)}" ;;
    esac
  }
  od() { echo " 0a 1b 2c 3d"; }
  # HOST_ST: what the host reads give, one after the other, the last one stays
  spl_via_proxy() {
    echo "proxy $*" >>"$STUB_LOG"
    case "$1" in
      _spl_e1_delete_sql) [[ "${DEL_RC:-0}" == 0 ]] || return "$DEL_RC"; touch "$T/deleted" ;;
      _spl_e1_host_sql) local -a h; read -ra h <<<"${HOST_ST:-removed}"; local i; i=$(cat "$T/hn" 2>/dev/null || echo 0)
        (( i < ${#h[@]} )) || i=$(( ${#h[@]} - 1 )); echo $((i + 1)) >"$T/hn"; echo "host ${h[i]}" ;;
    esac
  }
  trunk() { if [[ -e "$T/deleted" && -e "$T/trunk-after.yaml" ]]; then cat "$T/trunk-after.yaml"; else cat "$T/trunk-cnf.yaml"; fi; }
  git() {
    case "$*" in
      *" fetch "*) return "${FETCH_RC:-0}" ;;
      *" show "*) [[ "${SHOW_RC:-0}" == 0 ]] || return "$SHOW_RC"; trunk ;;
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
# env --default-signal: a shell started with INT ignored (a background job, as CI starts each file) cannot trap it
run_e1() {
  local c="$1"; shift
  rm -f "$T/n" "$T/tok" "$T/hn" "$T/calls.log" "$T/deleted"; : >"$T/calls.log"; mkdir -p "$T/rs-$c"
  printf 'dev ws-hidden-03\ndev ws-hidden-07\nprd ws-hidden-07\n' >"$T/rs-$c/dispatched"
  in_orc SNIPPET="$SNIPPET" IN_ORC_RUN="spl-workspace-ready-e2e spl-m3-e2e spl-private-overlay-drop spl-box-update-install-cron" \
    CNF="$T/cnf.yaml" IAC_LIB="$IAC_LIB" T="$T" PRIVATE_OVERLAY_CRONTAB="$T/fake-crontab" \
    SPL_PRIVATE_CNF="$T/overlay.yaml" RESERVE_STATE_DIR="$T/rs-$c" SPL_STATE_DIR="$T/state-$c" \
    E1_RUN_ID="r-$c" E1_POLL=0 E1_HOST_WAIT=3 E1_STEP_WAIT=3 E1_ANSWER_WAIT=180 E1_TEARDOWN_WAIT=3 DRY_RUN=0 SPL_PRIVATE_MASTER_BOX=box-m "$@" \
    env --default-signal=INT,TERM >"$T/out-$c" 2>&1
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
jq -e '.id | test("^rdy-[0-9a-f]{8}$")' <<<"$(grep '^hub POST' "$T/calls.log" | cut -d' ' -f4- | sed 's/ auth=.*//')" >/dev/null \
  && grep -q "^engine accept $slug relay+rdy-r-ok@example.com https://$slug.dev.example.com pass=600" "$T/calls.log" \
  && pass "1. the create names the slug; the invitee is relay+rdy-r-ok@; the engine has a 0600 password file" || fail "1. create: $(cat "$T/calls.log")"
grep -q "^proxy _spl_e1_delete_sql $slug keep$" "$T/calls.log" && grep -q "^proxy _spl_e1_host_sql $slug$" "$T/calls.log" \
  && pass "1. teardown: the row deleted, its host row left to wf 40, the remove read" || fail "1. teardown calls: $(cat "$T/calls.log")"

grep -q 'OK teardown: wf 40 removed the host' "$T/out-ok" && grep -q 'ws-hidden-07 dropped from the private overlay' "$T/out-ok" \
  && [[ "$(cat "$T/overlay.yaml")" == $'workspaces:\n  ws-hidden-01: other-one\n  ws-hidden-08: other-two\nforms_only:\n  - x' ]] \
  && [[ "$(stat -c %a "$T/overlay.yaml")" == 600 ]] && pass "1. teardown waits for the remove, then drops ONLY its overlay line (mode 600)" || fail "1. overlay: $(cat "$T/out-ok" "$T/overlay.yaml")"
[[ -e "$T/rs-ok/unpublished" && "$(cat "$T/rs-ok/dispatched")" == 'dev ws-hidden-03' ]] \
  && pass "1. the reserve is marked unpublished; ws-hidden-07 is forgotten (spl_private_overlay_drop, SPL-7243)" || fail "1. reserve state: $(cat "$T/rs-ok/dispatched")"

# E1_CMD=teardown resumes a kept run; trunk no longer maps it
s2="$T/state-td/workspace-ready-e2e/r-td"; mkdir -p "$s2"; printf 'slug=rdy-0a1b2c3d\nemail=x\nt0=1\n' >"$s2/run.env"
printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n' >"$T/trunk-cnf.yaml"
overlay rdy-0a1b2c3d
run_e1 td E1_CMD=teardown; rc=$?
[[ $rc == 0 ]] && grep -q "^proxy _spl_e1_delete_sql rdy-0a1b2c3d keep$" "$T/calls.log" \
  && pass "1. E1_CMD=teardown resumes: the row deleted, the host row left to wf 40" || fail "1. teardown: rc=$rc $(cat "$T/out-td" "$T/calls.log")"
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
[[ $rc != 0 ]] && grep -q '^FAIL U3 +[0-9]*s host: waiting; no placeholder in the private overlay yet (made on the overlay master box box-m' "$T/out-off" \
  && pass "2. CONTROL reserve off: stops at U3, naming the readiness reason the operator page shows" || fail "2. CONTROL: rc=$rc $(cat "$T/out-off")"
[[ "$(cut -f1,2 "$s/results.tsv" | tr '\t\n' ': ')" == "U1:PASS U2:PASS U3:FAIL " ]] && ! grep -qE '^engine (signin-host|docs|post) ' "$T/calls.log" \
  && pass "2. CONTROL: no leg after U3 ran" || fail "2. CONTROL legs: $(cat "$s/results.tsv" "$T/calls.log")"
grep -q '^proxy _spl_e1_delete_sql rdy-0a1b2c3d close$' "$T/calls.log" && grep -q 'no overlay line to drop' "$T/out-off" \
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
run_e1 noat NO_AT=1; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U6 .*names no time that reads' "$T/out-noat" \
  && pass "3. CONTROL answered with an empty at: FAIL U6" || fail "3. noat: rc=$rc $(cat "$T/out-noat")"
run_e1 early ANSWER_AFTER=-30; rc=$?
[[ $rc != 0 ]] && grep -q "^FAIL U6 .*the answer's time is 30s before the post" "$T/out-early" \
  && pass "3. CONTROL an answer before the post: FAIL U6" || fail "3. early: rc=$rc $(cat "$T/out-early")"
for x in accept:U2 docs:U4 pin:U5; do
  c="bad-${x%:*}"; run_e1 "$c" BAD="${x%:*}" E1_STEP_WAIT=1; rc=$?
  [[ $rc != 0 && "$(tail -1 "$(st_of "$c")/results.tsv" | cut -f1,2)" == "${x#*:}"$'\tFAIL' ]] \
    && pass "3. CONTROL ${x%:*} fails: FAIL ${x#*:}, nothing after it" || fail "3. $c: rc=$rc $(cat "$T/out-$c")"
done

# --- 5. dev's service account, never the test administrator ------------------------------
hubs() { grep -c "^hub ${1:-}" "$T/calls.log"; }
leaked() { grep -rlE 'tok-[0-9]+-s3cret|adm-pw-s3cret' "$T"/out-* "$T"/state-* "$T/curl-argv.log" "$T/jq-argv.log"; }
printf 'env:\n  dns:\n    mapped_tenants: []\n' >"$T/trunk-cnf.yaml"; overlay
run_e1 sa; rc=$?
n5=$(hubs); fresh="$(grep '^hub ' "$T/calls.log" | grep -oE 'auth=header = "Authorization: Bearer tok-[0-9]+-s3cret" st=' | sort -u | wc -l)"
[[ $rc == 0 && $n5 -gt 5 && "$(hubs POST)" == 1 && "$fresh" == "$n5" ]] && ! grep -qi 'cookie' "$T/calls.log" \
  && pass "5. no password file: the run passes; the create and every readiness read carry the service account's Bearer, a fresh token each, no cookie" || fail "5. bearer: rc=$rc hub=$n5 fresh=$fresh $(cat "$T/out-sa" "$T/calls.log")"
[[ "$(grep '^gcloud ' "$T/calls.log" | sort -u)" == 'gcloud auth print-identity-token --audiences=https://api.dev.example.com --account=sa@example.iam.gserviceaccount.com' ]] \
  && pass "5. every token is minted as the pinned service account, for the hub's own address" || fail "5. mint: $(grep '^gcloud' "$T/calls.log" | sort -u)"
( umask 077; mkfifo "$T/pw-fifo" )  # reading it would hang the run
run_e1 oldpw E1_ADMIN_PW_FILE="$T/pw-admin"; rc=$?; run_e1 oldfifo E1_ADMIN_PW_FILE="$T/pw-fifo"; rc2=$?
[[ $rc == 0 && $rc2 == 0 ]] && ! grep -qF "$T/pw-" "$T/out-oldpw" "$T/out-oldfifo" && ! grep -qE '^ADMIN-ENV|admin-login' "$T/calls.log" \
  && pass "5. an old E1_ADMIN_PW_FILE in the environment: ignored, never read, not named" || fail "5. old pw: rc=$rc,$rc2 $(cat "$T/out-oldpw")"
for x in 401 403 503; do
  run_e1 "c$x" CREATE_ST=$x; rc=$?
  [[ $rc != 0 && "$(hubs)" == 1 ]] && grep -q "^FAIL U1 .*status $x (refused_post), invite none" "$T/out-c$x" && ! grep -q '^engine ' "$T/calls.log" \
    && pass "5. CONTROL $x at the create: FAIL U1 naming it, one call, no later leg" || fail "5. create $x: rc=$rc $(cat "$T/out-c$x" "$T/calls.log")"
done
run_e1 notok NO_TOKEN=1; rc=$?
[[ $rc != 0 && "$(hubs)" == 0 ]] && grep -q '^FAIL U1 .*no answer from the operator route' "$T/out-notok" && ! grep -q '^engine ' "$T/calls.log" \
  && pass "5. CONTROL no token is minted: FAIL U1, the hub is not called, no fall-back" || fail "5. notok: rc=$rc $(cat "$T/out-notok" "$T/calls.log")"
for x in 401 403; do
  run_e1 "r$x" READ_ST=$x READ_FROM=2 E1_HOST_WAIT=600; rc=$?
  [[ $rc != 0 && "$(hubs GET)" == 2 ]] && grep -q "^FAIL U3 .*host: the readiness read failed: status $x (refused_get); before it: waiting; " "$T/out-r$x" \
    && pass "5. CONTROL $x at a readiness read: FAIL at once, not read again" || fail "5. read $x: rc=$rc gets=$(hubs GET) $(tail -20 "$T/out-r$x")"
done
run_e1 r503 READ_ST=503 READ_FROM=2 READ_TIMES=2; rc=$?
[[ $rc == 0 && "$(grep -c 'WARN the readiness read failed: status 503 (refused_get); read again' "$T/out-r503")" == 2 ]] \
  && pass "5. 503 at two reads: read again, the run passes" || fail "5. r503: rc=$rc $(cat "$T/out-r503")"
run_e1 r503on READ_ST=503 READ_FROM=2 E1_HOST_WAIT=1; rc=$?
[[ $rc != 0 ]] && grep -q '^FAIL U3 .*the readiness read failed: status 503 (refused_get)' "$T/out-r503on" \
  && pass "5. CONTROL 503 for the whole budget: FAIL U3 naming it" || fail "5. r503on: rc=$rc $(tail -5 "$T/out-r503on")"
[[ -s "$T/curl-argv.log" && -z "$(leaked)" ]] && pass "5. the token and the old password are in no output, state file, curl or jq argument" || fail "5. leaked in: $(leaked)"
grep -q 'try fromjson' "$T/jq-argv.log" && ! grep -q 'cm9vdC1zM2NyZXQ' "$T/jq-argv.log" \
  && pass "5. the create's root key is in no jq argument" || fail "5. the root key is on jq's command line"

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
run_e1 dry DRY_RUN=1; rc=$?
[[ $rc == 0 && ! -s "$T/calls.log" ]] && grep -q 'OK DRY_RUN nothing was called' "$T/out-dry" \
  && grep -q "as dev's service account" "$T/out-dry" && ! grep -qiE 'admin|password|E1_ADMIN' "$T/out-dry" \
  && pass "4. DRY_RUN=1: says what it would do, names no administrator and no password file, calls nothing" || fail "4. dry: rc=$rc $(cat "$T/out-dry" "$T/calls.log")"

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
        b = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or "{}")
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
  kill -KILL "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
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

# --- 7. the teardown's guards --------------------------------------------------------------------
rm -f "$T/trunk-after.yaml"
unmapped() { printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n' >"$T/trunk-cnf.yaml"; }
mapped() { printf 'env:\n  dns:\n    mapped_tenants:\n      - ws-hidden-01\n      - ws-hidden-07\n' >"$T/trunk-cnf.yaml"; }
td() {  # <case> <run.env slug> [VAR=value]...: E1_CMD=teardown on a kept run; sets rc
  local c="$1" s="$2" seen="${SEEN:-}"; shift 2
  mkdir -p "$(st_of "$c")"; printf 'slug=%s\nemail=x\nt0=1\n' "$s" >"$(st_of "$c")/run.env"; printf '%s' "$seen" >"$(st_of "$c")/seen.tsv"
  cp "$T/overlay.yaml" "$T/overlay.before"; run_e1 "$c" E1_CMD=teardown E1_TEARDOWN_WAIT=1 "$@"; rc=$?
}
kept() { [[ $rc != 0 ]] && cmp -s "$T/overlay.yaml" "$T/overlay.before"; }  # refused, the overlay byte-identical
del() { grep -c "^proxy _spl_e1_delete_sql ${1:-}" "$T/calls.log"; }
shows() { echo "rc=$rc $(cat "$T/out-$1" "$T/calls.log" "$T/overlay.yaml")"; }
unmapped; overlay rdy-0a1b2c3d
td foreign other-one; kept && [[ "$(del)" == 0 ]] && pass "7. another workspace's slug: refused, no delete, the overlay as it was" || fail "7. foreign: $(shows foreign)"
td empty ""; kept && [[ "$(del)" == 0 ]] && pass "7. an empty slug: refused, no delete, the overlay as it was" || fail "7. empty: $(shows empty)"
SEEN=$'host\t1284\n' td nofetch rdy-0a1b2c3d FETCH_RC=1; kept && [[ "$(del)" == 0 ]] && grep -q "trunk's cnf is unread" "$T/out-nofetch" \
  && pass "7. the fetch fails, a stale trunk copy: nothing deleted, no removed write, the line kept" || fail "7. nofetch: $(shows nofetch)"
mapped
SEEN=$'host\t1284\n' td noshow rdy-0a1b2c3d SHOW_RC=128; kept && [[ "$(del)" == 0 ]] && grep -q "trunk's cnf is unread" "$T/out-noshow" \
  && pass "7. the show fails: nothing deleted, no removed write, the line kept" || fail "7. noshow: $(shows noshow)"
for bad in 'env: [' 'env: {dns: {}}' ''; do
  printf '%s\n' "$bad" >"$T/trunk-cnf.yaml"
  td noparse rdy-0a1b2c3d; kept && [[ "$(del)" == 0 ]] && pass "7. trunk's cnf reads '$bad', no list: nothing deleted, the line kept" || fail "7. noparse '$bad': $(shows noparse)"
done
unmapped
td delfail rdy-0a1b2c3d DEL_RC=1; kept && [[ "$(del)" == 1 ]] && pass "7. the delete fails: the line kept" || fail "7. delfail: $(shows delfail)"
td inflight rdy-0a1b2c3d HOST_ST=removing; kept && [[ "$(del 'rdy-0a1b2c3d keep$')" == 1 && "$(del)" == 1 ]] && grep -q 'wf 40 has not removed the host yet' "$T/out-inflight" \
  && pass "7. a placeholder trunk does not name yet, wf 40 not done: no removed write, the line kept" || fail "7. inflight: $(shows inflight)"
mapped; td stuck rdy-0a1b2c3d; kept && [[ "$(del '.* close$')" == 0 ]] && grep -q 'wf 40 has not removed the host yet' "$T/out-stuck" \
  && pass "7. the row reads removed, trunk still maps it: the wait goes on, the line kept" || fail "7. stuck: $(shows stuck)"
unmapped
td third rdy-0a1b2c3d HOST_ST="removing removing removed"; [[ $rc == 0 && "$(grep -c _spl_e1_host_sql "$T/calls.log")" == 3 ]] && ! grep -q rdy-0a1b2c3d "$T/overlay.yaml" \
  && pass "7. wf 40 marks it removed at the third read: only then the line goes" || fail "7. third: $(shows third)"
overlay rdy-0a1b2c3d
td requeue rdy-0a1b2c3d HOST_ST="removing ready removed"; [[ $rc == 0 && "$(del 'rdy-0a1b2c3d keep$')" == 2 ]] && ! grep -q rdy-0a1b2c3d "$T/overlay.yaml" \
  && pass "7. a wf 40 run in flight marks it ready after the delete: queued again, then removed" || fail "7. requeue: $(shows requeue)"
overlay
SEEN=$'host\t1284\n' td seenhost rdy-0a1b2c3d HOST_ST=removing; [[ $rc != 0 && "$(del '.* close$')" == 0 ]] \
  && pass "7. no placeholder, but the run saw the host ready: never closed here" || fail "7. seenhost: $(shows seenhost)"
echo 'workspaces: {' >"$T/overlay.yaml"; echo '  bad line' >>"$T/overlay.yaml"
td badoverlay rdy-0a1b2c3d; kept && [[ "$(del)" == 0 ]] && pass "7. an overlay that does not parse is not 'no placeholder': nothing deleted" || fail "7. badoverlay: $(shows badoverlay)"
# the SQL itself: every write names the run's tenant, removed only on close
q="$(in_orc IN_ORC_RUN=spl-workspace-ready-e2e SPL_PROXY_DSN=x SNIPPET='spl_pg_env() { echo "ARGS $*;"; cat; }; _spl_e1_delete_sql rdy-0a1b2c3d keep' | tr '\n' ' ' | tr ';' '\n')"
w="$(grep -E 'DELETE|UPDATE|INSERT|TRUNCATE' <<<"$q")"
[[ "$(wc -l <<<"$w")" == 3 && "$(grep -cE "WHERE tenant_id = :'t'( AND |\$)" <<<"$w")" == 3 ]] && grep -q -- '-v t=rdy-0a1b2c3d -v host=keep' <<<"$q" \
  && grep -q "status = 'removed'.*AND :'host' = 'close' AND" <<<"$w" \
  && pass "7. the delete's SQL: each of its 3 writes is scoped to the slug, removed only on close" || fail "7. SQL: $q"

# --- 8. the run's secrets, E1_KEEP, a used run id ---------------------------------------------------
left() { find "$(st_of "$1")" \( -name 'cookie-*' -o -name 'pw-*' -o -name imap-pass -o -name 'op.*' \) -printf '%f '; }
overlay; run_e1 keep E1_KEEP=1; rc=$?
[[ $rc == 0 && "$(del)" == 0 && -z "$(left keep)" ]] && grep -q 'E1_KEEP=1: the workspace stays; tear it down with: .*E1_RUN_ID=r-keep ' "$T/out-keep" && [[ "$(grep -c 'tees waited' "$T/out-keep")" == 1 ]] \
  && pass "8. E1_KEEP=1: no teardown, the resume named, no secret left, run.sh's EXIT trap back" || fail "8. keep: rc=$rc left '$(left keep)' $(cat "$T/out-keep")"
cp -r "$(st_of keep)" "$T/keep.before"; run_e1 keep; rc=$?
[[ $rc != 0 ]] && grep -q 'FATAL run r-keep exists' "$T/out-keep" && ! grep -qE '^(hub|engine|proxy) ' "$T/calls.log" && diff -r "$(st_of keep)" "$T/keep.before" >/dev/null \
  && pass "8. a used run id: refused, its state as it was" || fail "8. reuse: rc=$rc $(cat "$T/out-keep" "$T/calls.log")"
for x in TERM:143 INT:130 exit:7; do
  c="stop-${x%:*}"; c="${c,,}"; run_e1 "$c" BAD="${x%:*}"; rc=$?
  [[ $rc == "${x#*:}" && -s "$(st_of "$c")/run.env" && -z "$(left "$c")" && "$(del)" == 0 && "$(grep -c 'tees waited' "$T/out-$c")" == 1 ]] \
    && pass "8. the run ends by ${x%:*} in the middle: rc $rc, no session or password left, run.sh's EXIT trap ran" || fail "8. $c: rc=$rc left '$(left "$c")' $(cat "$T/out-$c")"
done
s8="$(st_of killed)"; mkdir -p "$s8"; for f in cookie-admin cookie-api pw-invitee imap-pass op.cfg op.body; do echo x >"$s8/$f"; done
unmapped; overlay rdy-0a1b2c3d; td killed rdy-0a1b2c3d DEL_RC=1
[[ $rc != 0 && -z "$(left killed)" && -s "$s8/run.env" ]] && pass "8. E1_CMD=teardown of a killed run: its six secret files go first, whatever comes after" || fail "8. killed: left '$(left killed)' $(shows killed)"

# --- 9. the guard keeps the EXIT trap it finds ------------------------------------------------------
# is9 <what> <rc> <log> <EXIT trap or ""> <body>: <body> in a shell with that trap and a secret in $st;
# `earlier <word>` logs the word, the status the trap is given and whether the secret is still there
is9() {
  local rc; mkdir -p "$T/g9"; echo x >"$T/g9/pw-x"; : >"$T/g9.log"
  env --default-signal=INT,TERM bash -c '
    st="$1"; source "$2"; do_log() { :; }
    earlier() { local s=$?; echo "$1 $s $([[ -e "$st/pw-x" ]] && echo secret || echo clean)" >>"$st.log"; }
    guard() { spl_e1_guard "$st" r; }
    [[ -z "$3" ]] || trap "$3" EXIT
    eval "$4"' _ "$T/g9" "$APP_ROOT/csi-spl-orc/lib/bash/funcs/spl-e1-secrets.func.sh" "$4" "$5" >"$T/out-g9" 2>&1; rc=$?
  [[ $rc == "$2" && "$(cat "$T/g9.log")" == "$3" && ! -e "$T/g9/pw-x" ]] && pass "9. $1" ||
    fail "9. $1: rc=$rc log '$(cat "$T/g9.log")' left '$(ls "$T/g9")' $(cat "$T/out-g9")"
}
is9 "a plain exit: the earlier trap ran once, after the secrets went" 7 "gcp 7 clean" 'earlier gcp' 'guard; exit 7'
is9 "set -e ends it: the same" 1 "gcp 1 clean" 'earlier gcp' 'set -e; guard; false; exit 7'
is9 "an earlier trap with quotes in its body" 7 "it's \"q\" 7 clean" "earlier \"it's \\\"q\\\"\"" 'guard; exit 7'
is9 "no earlier trap: the secrets go, the exit code stays" 7 "" "" 'guard; exit 7'
is9 "an exit in a subshell runs no trap, the shell's own exit does" 3 $'sub 5 secret\ngcp 3 clean' 'earlier gcp' 'guard; (exit 5); earlier sub; exit 3'
is9 "the guard called twice: the earlier trap ran once" 7 "gcp 7 clean" 'earlier gcp' 'guard; guard; exit 7'
is9 "the guard called twice, one unguard: the earlier trap is back" 7 "gcp 7 secret" 'earlier gcp; rm "$st/pw-x"' 'guard; guard; spl_e1_unguard; exit 7'
is9 "TERM: the earlier trap ran once" 143 "gcp 143 clean" 'earlier gcp' 'guard; kill -s TERM $$; exit 7'
is9 "TERM while the EXIT trap runs: the earlier trap ran to its end, once" 7 $'a 7 clean\nb 0 clean' \
  'earlier a; kill -s TERM $$; earlier b' 'guard; exit 7'

echo "--- $fails failure(s)"
[[ $fails -eq 0 ]]
