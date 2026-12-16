#!/bin/bash
#------------------------------------------------------------------------------
# @description Refresh and restart the box's t1 hub sidecar (SPL-8112, the
# @description SPL-7909 follow-up): the one `spool hub-run` to workspace t1 that
# @description runs under systemd (SPL_T1_SIDECAR_UNIT), not as a desk sidecar,
# @description so do_spl_desk_up_tenants never restarts it. Run it as the unit's
# @description User (it refuses another user; no User= is root), from a checkout at trunk:
# @description   1. do_spl_spool_refresh: the binary to trunk (its own DRY_RUN)
# @description   2. the refreshed tools copy must carry trunk (go version -m),
# @description      else nothing is linked and nothing restarted
# @description   3. SPL_T1_SIDECAR_BIN, the spool the unit runs, becomes a link
# @description      to that copy (install.sh leaves a real file there alone): a
# @description      real file is kept as <bin>.bak (an existing .bak is never
# @description      overwritten: <bin>.bak.<UTC>), a link's old target is
# @description      printed; any failure from here to the restart puts the
# @description      previous file or link back
# @description   4. `sudo -n systemctl restart <unit>`
# @description   5. do_spl_hub_run_build_check SHA=<trunk> on the unit's NEW
# @description      MainPID (a pid equal to the one before the restart fails)
# @description A box with no such unit is refused with one line (rc 2), before
# @description anything runs. Dry run unless DRY_RUN=0: prints the plan.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPL_T1_SIDECAR_UNIT (optional) - the unit, default spool-t1-hub.service
# @param SPL_T1_SIDECAR_BIN (optional) - the spool it runs, default $HOME/.local/bin/spool
# @param SPL_T1_SIDECAR_WAIT (optional) - seconds to wait for the new hub-run, default 30
# @param SPOOL_INSTALL_PREFIX (optional) - as do_spl_spool_refresh, default $HOME/.local
# @param SPOOL_REFRESH_TRUNK (optional) - the trunk ref, default origin/master
# @param SPL_T1_SIDECAR_SYSTEMCTL (optional, tests) - default systemctl
# @param SPL_T1_SIDECAR_SUDO (optional, tests) - the root hop, default "sudo -n"
# @param SPL_T1_SIDECAR_REFRESH (optional, tests) - the refresh step, default do_spl_spool_refresh
# @example ./run -a do_spl_t1_sidecar_refresh
# @example DRY_RUN=0 ./run -a do_spl_t1_sidecar_refresh
#------------------------------------------------------------------------------
do_spl_t1_sidecar_refresh() {
  local dry="${DRY_RUN:-1}" unit="${SPL_T1_SIDECAR_UNIT:-spool-t1-hub.service}"
  local bin="${SPL_T1_SIDECAR_BIN:-$HOME/.local/bin/spool}" sc="${SPL_T1_SIDECAR_SYSTEMCTL:-systemctl}"
  local tools="${SPOOL_INSTALL_PREFIX:-$HOME/.local}/share/spool-agent/tools/bin/spool"
  local trunk uuser rev
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$unit" =~ ^[A-Za-z0-9@._-]+\.service$ ]] || { do_log "FATAL SPL_T1_SIDECAR_UNIT must be a <name>.service, got: '$unit'"; return 1; }
  "$sc" cat -- "$unit" >/dev/null 2>&1 ||
    { echo "REFUSE no systemd unit $unit on this box: no t1 sidecar to refresh"; return 2; }
  uuser="$("$sc" show -p User --value -- "$unit" 2>/dev/null)" ||
    { do_log "FATAL cannot read the User of $unit ($sc show failed)"; return 1; }
  uuser="${uuser:-root}"
  [[ "$uuser" == "$USER" ]] || { do_log "FATAL $unit runs as '$uuser', this is '$USER': run it as $uuser"; return 1; }
  trunk="$(git -C "$APP_PATH" rev-parse -q --verify "${SPOOL_REFRESH_TRUNK:-origin/master}^{commit}" 2>/dev/null)" ||
    { do_log "FATAL cannot resolve ${SPOOL_REFRESH_TRUNK:-origin/master} in $APP_PATH"; return 1; }

  echo "T1-SIDECAR unit=$unit user=$uuser bin=$bin trunk=$trunk DRY_RUN=$dry"
  echo "STEP 1 refresh the spool binary (do_spl_spool_refresh)"
  DRY_RUN="$dry" "${SPL_T1_SIDECAR_REFRESH:-do_spl_spool_refresh}" ||
    { do_log "FAIL the refresh failed: $unit not restarted"; return 1; }
  if [[ "$dry" == 1 ]]; then
    echo "STEP 2 PLAN check $tools carries $trunk"
    spl_t1_sidecar_link 1 "$bin" "$tools"
    echo "STEP 4 PLAN ${SPL_T1_SIDECAR_SUDO:-sudo -n} $sc restart $unit"
    echo "STEP 5 PLAN SHA=$trunk do_spl_hub_run_build_check on the new MainPID of $unit"
    do_log "OK DRY_RUN nothing was restarted. Re-run with DRY_RUN=0."
    return 0
  fi
  rev="$(spl_hub_run_built_sha "$tools")"
  [[ "$rev" == "$trunk" ]] ||
    { do_log "FAIL $tools carries '${rev:-no commit}', want $trunk: nothing linked, $unit not restarted"; return 1; }
  echo "STEP 2 OK $tools carries $trunk"
  spl_t1_sidecar_link 0 "$bin" "$tools" || return 1
  rev="$(spl_hub_run_built_sha "$bin")"
  if [[ "$rev" != "$trunk" ]]; then
    spl_t1_sidecar_restore "$bin"
    do_log "FAIL $bin carries '${rev:-no commit}', want $trunk: put back, $unit not restarted"; return 1
  fi
  spl_t1_sidecar_restart "$sc" "$unit" "$trunk" "$bin"
}

# spl_t1_sidecar_link <dry> <bin> <tools>: step 3. A <bin> that already
# resolves to <tools> is left. Else the previous file (kept as a free .bak
# name) or link target is recorded in SPL_T1_PREV_KIND / SPL_T1_PREV for
# spl_t1_sidecar_restore, and <bin> is linked; a failed link is put back.
spl_t1_sidecar_link() {
  local dry="$1" bin="$2" tools="$3" bak
  SPL_T1_PREV_KIND=none SPL_T1_PREV=""
  if [[ -L "$bin" && -e "$tools" && "$(readlink -f "$bin")" == "$(readlink -f "$tools")" ]]; then
    echo "STEP 3 OK $bin -> $tools"; return 0
  fi
  bak="$bin.bak"
  [[ -e "$bak" || -L "$bak" ]] && bak="$bin.bak.$(date -u +%Y%m%dT%H%M%SZ).$$"
  if [[ "$dry" == 1 ]]; then
    if [[ -L "$bin" ]]; then echo "STEP 3 PLAN the link $bin -> $(readlink "$bin") is replaced (printed, put back on a failure)"
    elif [[ -e "$bin" ]]; then echo "STEP 3 PLAN keep the real file $bin as $bak"; fi
    echo "STEP 3 PLAN link $bin -> $tools"; return 0
  fi
  if [[ -L "$bin" ]]; then
    SPL_T1_PREV_KIND=link SPL_T1_PREV="$(readlink "$bin")"
    echo "STEP 3 the link $bin -> $SPL_T1_PREV is replaced"
  elif [[ -e "$bin" ]]; then
    mv -- "$bin" "$bak" || { do_log "FAIL cannot keep $bin as $bak: nothing changed"; return 1; }
    SPL_T1_PREV_KIND=file SPL_T1_PREV="$bak"
    echo "STEP 3 kept $bin as $bak"
  fi
  if ! ln -sfn -- "$tools" "$bin"; then
    spl_t1_sidecar_restore "$bin"
    do_log "FAIL cannot link $bin -> $tools: put back"; return 1
  fi
  echo "STEP 3 OK linked $bin -> $tools"
}

# spl_t1_sidecar_restore <bin>: put back what spl_t1_sidecar_link replaced
spl_t1_sidecar_restore() {
  local bin="$1"
  case "${SPL_T1_PREV_KIND:-none}" in
    file)
      rm -f -- "$bin"
      if mv -- "$SPL_T1_PREV" "$bin"; then echo "RESTORED $bin from $SPL_T1_PREV"
      else do_log "FAIL cannot put $SPL_T1_PREV back as $bin: do it by hand"; fi ;;
    link)
      if ln -sfn -- "$SPL_T1_PREV" "$bin"; then echo "RESTORED $bin -> $SPL_T1_PREV"
      else do_log "FAIL cannot put the link $bin -> $SPL_T1_PREV back: do it by hand"; fi ;;
    *) rm -f -- "$bin"; echo "RESTORED $bin (it did not exist)" ;;
  esac
}

# spl_t1_sidecar_restart <systemctl> <unit> <trunk> <bin>: steps 4 and 5.
# A failed restart puts the previous binary back. Waits (a bounded poll,
# SPL_T1_SIDECAR_WAIT) for a NEW MainPID that is the hub-run, then proves it.
spl_t1_sidecar_restart() {
  local sc="$1" unit="$2" trunk="$3" bin="$4" old pid i
  local -a hop
  read -r -a hop <<<"${SPL_T1_SIDECAR_SUDO:-sudo -n}"
  old="$("$sc" show -p MainPID --value -- "$unit" 2>/dev/null)"
  echo "STEP 4 ${hop[*]} $sc restart $unit (MainPID before: ${old:-none})"
  if ! "${hop[@]}" "$sc" restart -- "$unit"; then
    spl_t1_sidecar_restore "$bin"
    do_log "FAIL $sc restart $unit failed: $bin put back"; return 1
  fi
  for ((i = 0; i < ${SPL_T1_SIDECAR_WAIT:-30}; i++)); do
    pid="$("$sc" show -p MainPID --value -- "$unit" 2>/dev/null)"
    [[ "$pid" =~ ^[1-9][0-9]*$ && "$pid" != "$old" ]] && spl_hub_run_is_hub_run "${HUB_RUN_PROC:-/proc}/$pid" && break
    pid=""; sleep 1
  done
  [[ -n "$pid" ]] || { do_log "FAIL $unit has no new hub-run MainPID after ${SPL_T1_SIDECAR_WAIT:-30} s (before: ${old:-none})"; return 1; }
  echo "STEP 5 prove pid $pid"
  SHA="$trunk" HUB_RUN_PIDS="$pid" do_spl_hub_run_build_check ||
    { do_log "FAIL $unit (pid $pid) does not run $trunk"; return 1; }
  do_log "OK $unit restarted, pid $pid runs $trunk"
}
