#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_langgraph_checkpointer (SPL-9155, spec 157 section 4.16).
# docker and gcloud are stubs that record their argv; the module itself is
# tested on a real Postgres by lib/python/delivery-graph/tests.
#   1. the default is a dry run: check, no docker and no gcloud call
#   2. refused before any docker run: a bad LG_CMD, a bad DRY_RUN, ENV=prd with
#      no or a bad LG_OWNER_GO, a container that does not run
#   3. check: the RUNTIME login, setup: the OWNER login and the runtime role's
#      name; the DSN on stdin points at the proxy, which runs in the
#      container's own network; the proxy is stopped after
#   4. no password and no token in any argv or in the output
#   5. a failure of the module, a proxy that dies, a secret with no version, no
#      access token: exit 1, and a started proxy is stopped
#   6. ENV=prd with the owner's message id passes the prd check
#   7. RED CONTROL: a copy of the action without the prd check fails case 2, and
#      one that puts the DSN on argv fails case 4
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }
ACTION="$PROJ_ROOT/src/bash/run/spl-langgraph-checkpointer.func.sh"
GO=1b5a8331-4b7b-4295-a5a8-a9b3416c1cd9
PW=pw-$RANDOM$RANDOM TOKEN=tok-$RANDOM$RANDOM
mkdir -p "$T/stub"

cat >"$T/stub/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >>"$CALLS"
case "$*" in
  "inspect "*langgraph-proxy*) echo "${PROXY_RUNS:-true}" ;;
  "inspect "*) echo "${CON_RUNS:-true}" ;;
  "run "*) [[ "${CSQL_PROXY_TOKEN:-}" == "$TOKEN" ]] || exit 9 ;;
  "exec -i "*) cat >"$STDIN_FILE"; echo "module ran"; exit "${MODULE_RC:-0}" ;;
esac
exit 0
EOF
cat >"$T/stub/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "gcloud $*" >>"$CALLS"
case "$*" in
  "auth print-access-token"*) echo "${NO_TOKEN-$TOKEN}" ;;
  "secrets versions access latest --secret="*)
    [[ -z "${NO_SECRET:-}" ]] || exit 1
    login=spool_hub_rt; [[ "$*" == *owner* ]] && login=spool_hub
    echo "postgres://$login:$PW@/spool?host=/cloudsql/p:r:i" ;;
esac
EOF
chmod +x "$T/stub/docker" "$T/stub/gcloud"

# act <action file> [VAR=value]... - the action in a fresh shell; sets rc, the
# output is in $T/out, the calls in $T/calls, the module's stdin in $T/stdin
act() {
  local file="$1"; shift
  : >"$T/calls"; : >"$T/stdin"
  env -u DRY_RUN -u LG_CMD -u LG_OWNER_GO -u CON_DELIVERY_GRAPH -u GCP_ACCOUNT -u SPOOL_CLOUD_PROVIDER \
    PATH="$T/stub:$PATH" CALLS="$T/calls" STDIN_FILE="$T/stdin" PW="$PW" TOKEN="$TOKEN" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
    do_require_bin() { return 0; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { return 0; }
    source "$1" && do_spl_langgraph_checkpointer' _ "$file" >"$T/out" 2>&1 </dev/null
  rc=$?
}
called() { grep -qE -- "$1" "$T/calls"; }
verdict() { if eval "$2"; then pass "$1"; else fail "$1 (rc $rc): $(cat "$T/out" "$T/calls")"; fi; }
refused() { (( rc == 1 )) && grep -qF -- "$1" "$T/out" && ! called '^docker (run|exec)'; }
proxy_stopped() { called '^docker stop csi-spl-dev-langgraph-proxy-[0-9]+$'; }
proxy_beside() {  # <container>: the proxy is in its network, on the DSN's port
  local port
  port=$(sed -nE 's|.*@127\.0\.0\.1:([0-9]+)/.*|\1|p' "$T/stdin")
  [[ -n "$port" ]] && called "^docker run .*--network container:$1 .*--address 127.0.0.1 --port $port "
}
no_secret_shown() { ! grep -qF -e "$PW" -e "$TOKEN" "$T/calls" "$T/out"; }

act "$ACTION"
verdict "1. the default is a dry run of check, no call" \
  '(( rc == 0 )) && grep -q "would: check .* runtime login" "$T/out" && [[ ! -s "$T/calls" ]]'

act "$ACTION" LG_CMD=drop DRY_RUN=0
verdict "2. a bad LG_CMD" 'refused "LG_CMD must be check or setup"'
act "$ACTION" DRY_RUN=yes
verdict "2. a bad DRY_RUN" 'refused "DRY_RUN must be 0 or 1"'
act "$ACTION" ENV=prd DRY_RUN=0
verdict "2. prd without the owner's go" 'refused "ENV=prd needs the owner" && [[ ! -s "$T/calls" ]]'
act "$ACTION" ENV=prd DRY_RUN=0 LG_OWNER_GO=yes
verdict "2. prd with a go that is no message id" 'refused "ENV=prd needs the owner"'
act "$ACTION" DRY_RUN=0 CON_RUNS=false
verdict "2. a container that does not run" 'refused "does not run: cd csi-spl-orc && make do-setup-delivery-graph"'

act "$ACTION" DRY_RUN=0 CON_DELIVERY_GRAPH=c-x
verdict "3. check runs in the container with the runtime login on stdin" \
  '(( rc == 0 )) && called "^docker exec -i .* c-x .*checkpointer check$" &&
   grep -qE "^postgres://spool_hub_rt:$PW@127.0.0.1:[0-9]+/spool" "$T/stdin"'
verdict "3. the proxy is in the container's network, on the DSN's port, and stopped" \
  'proxy_beside c-x && proxy_stopped'
verdict "4. check: no password or token in an argv or the output" no_secret_shown
act "$ACTION" DRY_RUN=0 LG_CMD=setup
verdict "3. setup uses the owner login and names the runtime role" \
  '(( rc == 0 )) && called "checkpointer setup spool_hub_rt$" && grep -q "^postgres://spool_hub:$PW@" "$T/stdin"'
verdict "4. setup: no password or token in an argv or the output" no_secret_shown

act "$ACTION" DRY_RUN=0 MODULE_RC=1
verdict "5. the module fails" '(( rc == 1 )) && grep -q "^FAIL langgraph" "$T/out" && proxy_stopped'
act "$ACTION" DRY_RUN=0 PROXY_RUNS=false
verdict "5. the proxy dies" '(( rc == 1 )) && grep -q "does not listen" "$T/out" && ! called "^docker exec -i" && proxy_stopped'
act "$ACTION" DRY_RUN=0 NO_SECRET=1
verdict "5. the secret has no version" 'refused "cannot read the runtime DSN"'
act "$ACTION" DRY_RUN=0 NO_TOKEN=
verdict "5. no access token" 'refused "access token"'

act "$ACTION" ENV=prd DRY_RUN=0 LG_OWNER_GO="$GO"
verdict "6. prd with the owner's message id" '(( rc == 0 )) && called "^docker exec -i "'

sed 's/"\$ENV" != prd/"$ENV" != never/' "$ACTION" >"$T/no-go.func.sh"
act "$T/no-go.func.sh" ENV=prd DRY_RUN=0
verdict "7. RED CONTROL: without the prd check, prd is opened" \
  '! cmp -s "$ACTION" "$T/no-go.func.sh" && (( rc == 0 )) && called "^docker exec -i "'
sed 's/checkpointer "\${args\[@\]}"/checkpointer "${args[@]}" "$dsn"/' "$ACTION" >"$T/argv.func.sh"
act "$T/argv.func.sh" DRY_RUN=0
verdict "7. RED CONTROL: a DSN on argv is seen" '! cmp -s "$ACTION" "$T/argv.func.sh" && ! no_secret_shown'

echo "spl-langgraph-checkpointer: $fails failure(s)"
((fails == 0))
