#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: terraform runs only through the csi-rel make -> tf-runner path
#          (csi-spl-doc/specs/007-spool-hub-api-infra/csi-rel-flow-map.md).
#          Static checks, no container is started:
#          1. `make -n do-tf-plan / do-provision / do-deprovision` exec into
#             con-<org>-<app>-tf-runner and run the iac ./run action there,
#             with APP handed over in its short form.
#          2. the container name tf-tasks execs into (do_resolve_oap) is the
#             one docker-compose-tf-infra.yaml creates, for this tree.
#          3. the compose project and image names are csi-spl's own, so
#             `make do-setup-app-inf` (down --rmi all) cannot reach another
#             app's stack or its img-tf-runner tag.
#          4. tpl-gen, conf-validator and delivery-graph (spec 211, SPL-8628)
#             keep their poetry venvs in named volumes, not in the host trees
#             they mount.
#          5. to 7. below: what the plans forward, and what one make call costs.
#          CONTROLS: a compose config with the csi-rel image name planted, and
#          one without the venv volume, are refused by the same check.
#          Needs make + docker compose v2 (config only); FAILS without them.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

cd "$ORC" || exit 1
for pair in do-tf-plan:do_tf_plan do-provision:do_provision do-deprovision:do_divest; do
  tgt=${pair%%:*} act=${pair##*:}
  out=$(ENV=dev STEP=000-gcp-remote-bucket GITHUB_TOKEN=x make --no-print-directory -n "$tgt" 2>/dev/null)
  if grep -q 'docker exec' <<<"$out" && grep -q 'con-$ORG-$APP-tf-runner' <<<"$out" \
     && grep -q -- "./run -a $act" <<<"$out" && grep -q -- '-e APP=${APP#\*-}' <<<"$out"; then
    pass "make $tgt -> docker exec con-<org>-<app>-tf-runner ./run -a $act"
  else
    fail "make $tgt does not exec $act in the tf-runner: $(tail -4 <<<"$out" | tr '\n' ' ')"
  fi
done

want=$(APP_PATH="$(cd "$ORC/.." && pwd)" PROJ_PATH="$ORC" bash -c \
  'source lib/bash/funcs/resolve-oap.func.sh; unset ORG APP; do_resolve_oap ORG; do_resolve_oap APP; echo "con-$ORG-$APP-tf-runner"')
cfg=$(GITHUB_TOKEN=x make --no-print-directory --eval 'zz-cfg: ; @$(DOCKER_COMPOSE_CMD) -f $(DOCKER_COMPOSE_FILE_WUI_INF) config' zz-cfg 2>&1)
check_cfg() {  # <compose config> -> problems, one per line
  local c="$1" img
  grep -q "container_name: $want\$" <<<"$c" || echo "no container named $want"
  grep -q '^name: con-csi-csi-spl-tf-infra$' <<<"$c" || echo "compose project is not con-csi-csi-spl-tf-infra"
  for img in $(awk '/^    image:/{print $2}' <<<"$c"); do
    [[ "$img" == img-csi-spl-* ]] || echo "image $img is not csi-spl's own"
  done
  [[ $(grep -c '^    image:' <<<"$c") -eq 4 ]] || echo "expected 4 images (tf-runner, tpl-gen, conf-validator, delivery-graph)"
  # the tpl-gen init rm -r's + poetry-installs its in-project .venv; on the
  # bind mount that is the HOST venv of do_tpl_gen and the iac tests
  grep -q 'source: tpl-gen-venv' <<<"$c" || echo "tpl-gen .venv is not a named volume (the container would clobber the host venv)"
  grep -q 'source: conf-validator-venv' <<<"$c" || echo "conf-validator .venv is not a named volume (the container would share the host venv)"
  grep -q 'source: delivery-graph-venv' <<<"$c" || echo "delivery-graph .venv is not a named volume (the container would share the host venv)"
}
if [[ -z "$cfg" || "$cfg" != *services:* ]]; then
  fail "docker compose config did not render (make + docker compose v2 needed): $(head -2 <<<"$cfg")"
else
  probs=$(check_cfg "$cfg")
  [[ -z "$probs" ]] && pass "compose: $want, project con-csi-csi-spl-tf-infra, images img-csi-spl-*" \
    || fail "compose: $(tr '\n' ';' <<<"$probs")"
  novol=$(sed 's/source: tpl-gen-venv/source: gone/' <<<"$cfg")
  [[ "$(check_cfg "$novol")" == *"not a named volume"* ]] && pass "control: a tpl-gen without its venv volume is refused" \
    || fail "control: a tpl-gen writing the host venv passed"
  novol=$(sed 's/source: conf-validator-venv/source: gone/' <<<"$cfg")
  [[ "$(check_cfg "$novol")" == *"conf-validator .venv is not"* ]] && pass "control: a conf-validator without its venv volume is refused" \
    || fail "control: a conf-validator sharing the host venv passed"
  novol=$(sed 's/source: delivery-graph-venv/source: gone/' <<<"$cfg")
  [[ "$(check_cfg "$novol")" == *"delivery-graph .venv is not"* ]] && pass "control: a delivery-graph without its venv volume is refused" \
    || fail "control: a delivery-graph sharing the host venv passed"
  bad=$(sed 's/image: img-csi-spl-tf-runner/image: img-tf-runner/' <<<"$cfg")
  [[ "$(check_cfg "$bad")" == *"img-tf-runner is not"* ]] && pass "control: a shared img-tf-runner tag is refused" \
    || fail "control: a planted img-tf-runner passed"
fi

# 5. step 061 forwards tester identity into the tf-runner only when the var is set.
#    docker is a stub: it records its argv and exits. The value stays in the
#    environment, so the log must not contain it.
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
DOCKER_LOG="$T/docker.args"
export DOCKER_LOG
mkdir -p "$T/bin"
cat >"$T/bin/docker" <<'EOF'
#!/bin/bash
{
  printf '%s\n' "$*"
  if [[ " $* " == *" -e TF_VAR_iap_members "* ]]; then
    if [[ -n "${TF_VAR_iap_members:-}" ]]; then echo iap-env=nonempty; else echo iap-env=empty; fi
  fi
  if [[ " $* " == *" -e TF_VAR_desktop_user_ssh_public_keys "* ]]; then
    if [[ -n "${TF_VAR_desktop_user_ssh_public_keys:-}" ]]; then echo keys-env=nonempty; else echo keys-env=empty; fi
  fi
} >"${DOCKER_LOG:?}"
exit 0
EOF
chmod +x "$T/bin/docker"
run_plan() { # STEP
  rm -f "$DOCKER_LOG"
  PATH="$T/bin:$PATH" ENV=dev STEP="$1" GITHUB_TOKEN=x make --no-print-directory do-tf-plan >/dev/null
  cat "$DOCKER_LOG"
}
member='["user:tester@example.com"]'
pubkey='["ssh-ed25519 TESTKEY"]'
out=$(TF_VAR_iap_members="$member" TF_VAR_desktop_user_ssh_public_keys='' run_plan 061-gcp-vm-wine-box)
if grep -q -- '-e TF_VAR_iap_members' <<<"$out" && grep -q 'iap-env=nonempty' <<<"$out" \
   && ! grep -q -- '-e TF_VAR_desktop_user_ssh_public_keys' <<<"$out" \
   && ! grep -q 'tester@example.com' <<<"$out" \
   && grep -q -- '-e TF_VAR_billing_account_id=' <<<"$out"; then
  pass "061 plan forwards iap members only when that var is set"
else
  fail "061 plan member forward: $(tr '\n' ' ' <<<"$out")"
fi
out=$(TF_VAR_iap_members='' TF_VAR_desktop_user_ssh_public_keys="$pubkey" run_plan 061-gcp-vm-wine-box)
if grep -q -- '-e TF_VAR_desktop_user_ssh_public_keys' <<<"$out" && grep -q 'keys-env=nonempty' <<<"$out" \
   && ! grep -q -- '-e TF_VAR_iap_members' <<<"$out" && ! grep -q 'TESTKEY' <<<"$out"; then
  pass "061 plan forwards desktop keys only when that var is set"
else
  fail "061 plan key forward: $(tr '\n' ' ' <<<"$out")"
fi
out=$(env -u TF_VAR_iap_members -u TF_VAR_desktop_user_ssh_public_keys PATH="$T/bin:$PATH" \
  ENV=dev STEP=061-gcp-vm-wine-box GITHUB_TOKEN=x make --no-print-directory do-tf-plan >/dev/null
  cat "$DOCKER_LOG")
if ! grep -q 'TF_VAR_iap_members' <<<"$out" && ! grep -q 'TF_VAR_desktop_user_ssh_public_keys' <<<"$out"; then
  pass "061 plan with both vars unset adds neither flag"
else
  fail "061 plan unset vars still forwarded: $(tr '\n' ' ' <<<"$out")"
fi
out=$(TF_VAR_iap_members="$member" TF_VAR_desktop_user_ssh_public_keys="$pubkey" run_plan 056-gcs-box-state)
if ! grep -q 'TF_VAR_iap_members' <<<"$out" && ! grep -q 'TF_VAR_desktop_user_ssh_public_keys' <<<"$out" \
   && grep -q -- '-e TF_VAR_billing_account_id=' <<<"$out"; then
  pass "a non-061 plan does not forward the wine-box vars"
else
  fail "non-061 plan forwarded wine-box vars: $(tr '\n' ' ' <<<"$out")"
fi
prov=$(ENV=dev STEP=061-gcp-vm-wine-box GITHUB_TOKEN=x make --no-print-directory -n do-provision 2>/dev/null)
if grep -q '061-gcp-vm-wine-box)' <<<"$prov" && grep -q 'TF_VAR_iap_members:-' <<<"$prov" \
   && grep -q 'TF_VAR_desktop_user_ssh_public_keys:-' <<<"$prov" \
   && grep -q -- '-e TF_VAR_iap_members' <<<"$prov" \
   && grep -q -- '-e TF_VAR_desktop_user_ssh_public_keys' <<<"$prov"; then
  pass "do-provision carries the same 061-only forward"
else
  fail "do-provision recipe has no 061 forward"
fi
for tgt in do-deprovision do-tf-plan-destroy; do
  rec=$(ENV=dev STEP=061-gcp-vm-wine-box GITHUB_TOKEN=x make --no-print-directory -n "$tgt" 2>/dev/null)
  if grep -q 'TF_VAR_iap_members' <<<"$rec" || grep -q 'TF_VAR_desktop_user_ssh_public_keys' <<<"$rec"; then
    fail "make $tgt forwards wine-box tester vars"
  else
    pass "make $tgt does not forward wine-box tester vars"
  fi
done

# 6. step 002's billing account ids (SPL-5506, owner a508c121) reach the
#    tf-runner as TF_VAR_billing_account_ids from GCP_BILLING_ACCOUNT_IDS, on
#    every target that plans, applies or destroys; unset, it is passed empty
#    so the step's validation refuses it (no prompt, no default).
ids=0A1B2C-3D4E5F-678901,ABCDEF-012345-6789AB
out=$(GCP_BILLING_ACCOUNT_IDS="$ids" run_plan 002-gcp-billing-sa)
grep -qF -- "-e TF_VAR_billing_account_ids=$ids " <<<"$out" \
  && pass "002 plan forwards GCP_BILLING_ACCOUNT_IDS as TF_VAR_billing_account_ids" || fail "002 plan ids forward: $(tr '\n' ' ' <<<"$out")"
out=$(unset GCP_BILLING_ACCOUNT_IDS; run_plan 002-gcp-billing-sa)
grep -qF -- "-e TF_VAR_billing_account_ids= " <<<"$out" \
  && pass "002 plan with GCP_BILLING_ACCOUNT_IDS unset passes it empty" || fail "002 plan unset ids: $(tr '\n' ' ' <<<"$out")"
for tgt in do-provision do-deprovision do-tf-plan-destroy do-tf-plan-pending; do
  rec=$(ENV=prd STEP=002-gcp-billing-sa GITHUB_TOKEN=x make --no-print-directory -n "$tgt" 2>/dev/null)
  grep -qF -- '-e TF_VAR_billing_account_ids="${GCP_BILLING_ACCOUNT_IDS:-}"' <<<"$rec" \
    && pass "make $tgt forwards GCP_BILLING_ACCOUNT_IDS" || fail "make $tgt does not forward GCP_BILLING_ACCOUNT_IDS"
done

# 7. the cost of one make call (SPL-10288): make exports every variable, so one
#    set with `?= $(shell ...)` runs its shell again for every shell make
#    starts (92 lock lookups and 10 `docker compose version` in one dry run).
#    Each is read once; a value from outside wins, an empty one too, and then
#    nothing is looked up. Counted with PATH stubs, never timed.
CNT="$T/starts"; export CNT
mkdir -p "$T/count"
printf '#!/bin/sh\n[ "$*" = "compose version" ] && echo docker >>"$CNT"\nexit 0\n' >"$T/count/docker"
printf '#!/bin/bash\n[[ "$2" == *spl_var_app_subdir* && "$2" != *"bash -c"* ]] && echo lock >>"$CNT"\nexec /bin/bash "$@"\n' >"$T/count/bash"
chmod +x "$T/count/docker" "$T/count/bash"
cost() { # [VAR=value of the environment...] -- [make args...] -> "<lock lookups> <compose lookups> <lock>|<compose>"
  local e=() out
  while [[ "$1" != -- ]]; do e+=("$1"); shift; done; shift
  : >"$CNT"
  out=$(env -u TF_RUNNER_RESTART_LOCK -u DOCKER_COMPOSE_CMD PATH="$T/count:$PATH" "${e[@]}" make --no-print-directory "$@" \
    --eval $'zz-cost:\n\t@true;\n\t@true;\n\t@echo "$(TF_RUNNER_RESTART_LOCK)|$(DOCKER_COMPOSE_CMD)"' zz-cost 2>/dev/null)
  echo "$(grep -c lock "$CNT") $(grep -c docker "$CNT") $out"
}
lock=$(env -u TF_RUNNER_RESTART_LOCK APP_PATH="$(cd "$ORC/.." && pwd)" bash -c \
  'source lib/bash/funcs/spl-run-paths.func.sh && spl_var_app_subdir f infra/tf-runner-restart.lock && printf %s "$f"' 2>/dev/null)
out=$(cost --)
[[ -n "$lock" && "$out" == "1 1 $lock|docker compose" ]] && pass "one make call looks the restart lock and the compose command up once each" \
  || fail "one make call: '$out', want '1 1 $lock|docker compose' (lock lookups, compose lookups, values)"
out=$(cost TF_RUNNER_RESTART_LOCK=/x/lock DOCKER_COMPOSE_CMD='my compose' --)
[[ "$out" == "0 0 /x/lock|my compose" ]] && pass "both values from the environment win, nothing is looked up" || fail "values from the environment: '$out'"
out=$(cost TF_RUNNER_RESTART_LOCK= DOCKER_COMPOSE_CMD= --)
[[ "$out" == "0 0 |" ]] && pass "both values set empty in the environment stay empty" || fail "empty values from the environment: '$out'"
out=$(cost -- TF_RUNNER_RESTART_LOCK=/x/lock DOCKER_COMPOSE_CMD='my compose')
[[ "$out" == "0 0 /x/lock|my compose" ]] && pass "both values from the command line win, nothing is looked up" || fail "values from the command line: '$out'"
read -r nl _ < <(cost DOCKER_COMPOSE_CMD=x -- --eval 'TF_RUNNER_RESTART_LOCK = $(shell bash -c ": spl_var_app_subdir")')
read -r _ nd _ < <(cost TF_RUNNER_RESTART_LOCK=x -- --eval 'DOCKER_COMPOSE_CMD = $(shell docker compose version)')
[[ "$nl" -gt 1 && "$nd" -gt 1 ]] && pass "control: a value read on every use is counted each time ($nl and $nd lookups)" || fail "control: the counter missed repeated lookups: $nl and $nd"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
