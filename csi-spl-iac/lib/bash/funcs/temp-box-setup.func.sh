#!/bin/bash
#------------------------------------------------------------------------------
# @description The parts of do_temp_box (src/bash/run/temp-box.func.sh) that
# @description change no cloud resource: keygen (this box), playbook and check
# @description (the machine, over ansible in the tf-runner). They read the
# @description caller's locals step and vm.
# @example TEMP_BOX_CMD=check ./run -a do_temp_box
#------------------------------------------------------------------------------
# shellcheck disable=SC2154 # step and vm are do_temp_box's locals

_temp_box_keygen() {
  local pub key
  pub=$(do_satellite_cnf ssh_public_key_file "$step") || return 1
  pub="${pub/#\~/$HOME}" key="${pub%.pub}"
  [[ -f "$key" && -f "$pub" ]] && { do_log "OK the key pair exists: $pub"; return 0; }
  [[ ! -e "$key" && ! -e "$pub" ]] || { do_log "FATAL only one half of the pair exists ($key / $pub): move it aside"; return 1; }
  mkdir -p "$(dirname "$key")" && chmod 700 "$(dirname "$key")" || return 1
  ssh-keygen -q -t ed25519 -N '' -C "$(basename "$key")" -f "$key" || { do_log "FATAL ssh-keygen failed"; return 1; }
  do_log "OK minted $pub"
}

# _temp_box_exec <command...>: in the tf-runner; $inner = its csi-spl-iac
_temp_box_exec() { docker exec -i "$TF_RUNNER" "$@"; }

_temp_box_inner() {
  do_resolve_oap ORG >&2; do_resolve_oap APP >&2
  TF_RUNNER="${TF_RUNNER:-con-${ORG}-${ORG}-${APP#"${ORG}"-}-tf-runner}"
  inner="$(_temp_box_exec bash -c 'printf %s "$APP_PATH"')/csi-spl-iac"
  _temp_box_exec test -f "$inner/src/terraform/$step/inventory.prd.ini" \
    || { do_log "FATAL no inventory of $step in $TF_RUNNER: the apply writes it (provision, in that tree)"; return 1; }
}

_temp_box_playbook() {
  local inner
  _temp_box_inner || return 1
  _temp_box_exec bash "$inner/src/bash/scripts/run-ansible-csi-spl-prd-$step.sh" \
    || { do_log "FATAL the playbook failed (its PLAY RECAP is above)"; return 1; }
  do_log "OK $vm is set up; next: TEMP_BOX_CMD=check"
}

# what must not be on a fresh box; runs there as root, one FOUND line each
_temp_box_probe() {
  cat <<'P'
ps -eo user=,args= | awk '$2 ~ /(^|\/)(claude|grok|agy|codex|qwen|vibe|mistral)$/ || / hub-run( |$)/ && !/awk/ {print "FOUND process " $0}'
for f in /var/spool/cron/crontabs/*; do [ -f "$f" ] && grep -vE '^[[:space:]]*(#|$)' "$f" | sed "s|^|FOUND cron ${f##*/} |"; done
for h in /mnt/data/home/*; do for u in "$h"/.config/systemd/user/*.service "$h"/.config/systemd/user/*.timer; do
  [ -e "$u" ] && [ "${u##*/}" != tmux-main.service ] && echo "FOUND unit $u"; done; done
echo "PROBED $(hostname -s)"
P
}

_temp_box_check() {
  local inner out tag
  tag=$(do_satellite_cnf box_tag "$step") && _temp_box_inner || return 1
  out=$(_temp_box_exec ansible satellite -b -i "$inner/src/terraform/$step/inventory.prd.ini" -m ansible.builtin.shell -a "$(_temp_box_probe)" 2>&1)
  grep -qx "PROBED $tag" <<<"$out" || { do_log "FATAL the box $tag did not answer the check: $(tail -n 3 <<<"$out")"; return 1; }
  if grep '^FOUND' <<<"$out"; then do_log "FAIL $tag is not quiet (above)"; return 3; fi
  do_log "OK $tag: no agent, no timer, no desk"
}
