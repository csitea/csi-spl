#!/usr/bin/env bash

#------------------------------------------------------------------------------
# @description Terraform destroy for provision using local state.
# @description A dry run unless DRY_RUN=0: by default `plan -destroy` shows
# @description what would go and the saved local state is left as it was;
# @description DRY_RUN=0 runs `destroy` and saves the state it leaves.
# @param ENV (required) - dev or prd
# @param STEP (required) - the terraform step, e.g. 040-cloud-sql-postgres
# @param DRY_RUN 1 (default) plans only, 0 destroys
# @example ENV=dev STEP=<step>-remote-bucket DRY_RUN=0 ./run -a do_tf_destroy_local_step_bucket
#------------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/tf-log-mask.func.sh
declare -F do_tf_log_mask >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/tf-log-mask.func.sh"
do_tf_destroy_local_step_bucket() {

  local dry_run="${DRY_RUN:-1}" verb="destroy -auto-approve"
  : "${ENV:?ENV must be set}" "${STEP:?STEP must be set}"
  [[ "${dry_run}" != 0 ]] && verb="plan -destroy"

  do_log "INFO START ::: tf_destroy for step ${STEP} DRY_RUN=${dry_run}"

  do_tf_init

  tf_destroy_log_fle=$PROJ_PATH/dat/log/tf_destroy.${ORG:-}-${APP:-}-${ENV:-}.${STEP:-}.log
  test -f $tf_destroy_log_fle && rm -f $tf_destroy_log_fle
  do_tf_log_open "$tf_destroy_log_fle" || return 1

  # for do_tf_local_apply $tf_proj is evaluated as step-remote-bucket;
  # strip that marker in-process (no sed fork, SC2001)
  main_step="${tf_proj//-remote-bucket/}"
  # we agree that only s3 states are provisioned locally, any state that is
  # more complex than this should live in an s3.

  do_export_json_section_vars "$APP_PATH/$ORG-$APP-cnf/$ORG-$APP/$ENV.env.json" ".env.aws" || return 1
  do_export_json_section_vars "$APP_PATH/$ORG-$APP-cnf/$ORG-$APP/$ENV.env.json" '.env.steps."'${main_step}'"' || return 1
  #do_export_json_section_vars "$APP_PATH/$ORG-$APP-cnf/$ORG-$APP/$ENV.env.json" '.env.steps."'${tf_proj}'"'

  vars_path="${tf_vars_path:-$APP_PATH/$ORG-$APP-cnf/$ORG-$APP/$ENV/tf/$tf_proj.vars.tfvars}"

  ts=$(date -u +%Y%m%dT%H%M%SZ)
  state_path_to_load="$PROJ_PATH/cnf/terraform/$tf_proj/$ORG.$APP.$ENV.tfstate"
  state_path_bak="$PROJ_PATH/dat/terraform/${tf_proj}/terraform.$ts.bak.tfstate"
  #state_path="$PROJ_PATH/src/terraform/$tf_proj/terraform.tfstate"
  state_path="${tf_run_path}/terraform.tfstate"

  # load the RIGHT previous local state
  test -f "$state_path" && rm -v "$state_path"
  test -d "cnf/terraform/$tf_proj" || mkdir -p "cnf/terraform/$tf_proj"
  test -f "$state_path_to_load" && cp "$state_path_to_load" "$state_path"

  set -e  # Exit on error
  set -o pipefail  # Ensure the entire pipeline fails if any command does

  echo "running: "
  #set -x

  # shellcheck disable=SC2086  # verb is two words on purpose
  {
    terraform -chdir=$tf_run_path init -upgrade 2>&1 &&
    terraform -chdir=$tf_run_path ${verb} -input=false -var-file=$vars_path 2>&1
  } | do_tf_log_mask | tee -a $tf_destroy_log_fle

  set +x
  set +e

  if [[ "${dry_run}" != 0 ]]; then
    do_log "INFO DRY_RUN: nothing destroyed, local state not saved; DRY_RUN=0 destroys"
    return 0
  fi

  # save the applied local state
  mkdir -p "${state_path_bak%/*}"
  test -f "$state_path_to_load" && cp "$state_path_to_load" "$state_path_bak"
  test -f "$state_path" && cp "$state_path" "$state_path_to_load"

  do_log "INFO STOP  ::: tf_destroy for step $tf_proj"
  do_log "INFO ::: terraform destroy log file: $tf_destroy_log_fle"

}
