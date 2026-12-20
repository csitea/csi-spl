#!/bin/bash
# Service delivery-graph (docker-compose-tf-infra.yaml, spec 211 section 3.3)
# runs this, then sleep infinity. Modeled on docker-init-conf-validator.sh:
# poetry installs the module into its .venv (the named volume
# delivery-graph-venv) unless .venv/.installed holds the sha256 of the
# current poetry.lock: an earlier install of this lock finished (bin/activate
# alone exists as soon as the venv is created, before the packages are in,
# and says nothing of a lock that changed since). A poetry install failure exits before the keep-alive,
# so the container stops and `make do-setup-delivery-graph` reports it.
set -uo pipefail

: "${ORC_PROJ_PATH:?ORC_PROJ_PATH must be set (compose environment)}"

mod_path="$ORC_PROJ_PATH/lib/python/delivery-graph"
venv_path="$mod_path/.venv"

lock_sum=$(sha256sum "$mod_path/poetry.lock" | cut -d' ' -f1)
if [[ "$(cat "$venv_path/.installed" 2>/dev/null)" != "$lock_sum" ]]; then
  rm -f "$venv_path/.installed"
  cd "$mod_path" && poetry install --no-interaction || { echo "FATAL poetry install"; exit 1; }
  echo "$lock_sum" >"$venv_path/.installed"
fi

echo "source $venv_path/bin/activate" >>~/.bashrc
echo "cd $mod_path" >>~/.bashrc

trap : TERM INT
sleep infinity &
wait
