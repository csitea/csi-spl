#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Keep a box from ever sleeping, on AC and on battery, lid open or
# @description closed (SPL-7849, owner HUM-10 msg c138e52d: "configure one",
# @description turn off sleep). Layers it sets, each one undone by NO_SLEEP_CMD=undo:
# @description   1. masks sleep.target suspend.target hibernate.target
# @description      hybrid-sleep.target: no suspend runs, whoever asks
# @description   2. a logind drop-in <root>/etc/systemd/logind.conf.d/
# @description      60-csi-spl-no-sleep.conf: HandleLidSwitch,
# @description      HandleLidSwitchExternalPower, HandleLidSwitchDocked,
# @description      HandleSuspendKey and IdleAction = ignore. It sorts after
# @description      50-csi-spl-sleep-policy.conf (do_box_sleep_policy, SPL-2269)
# @description      and wins over it. logind reads it on its next start or on a
# @description      reload (SIGHUP); this action never restarts logind and
# @description      reloads it only with NO_SLEEP_LOGIND_RELOAD=1. A logind
# @description      that cannot reload (CanReload=no, systemd < 254, e.g.
# @description      Debian 12) is not reloaded even then: a NOTE, the run
# @description      goes on (spl_logind_can_reload, csi-spl-orc lib)
# @description   3. the GDM greeter (login screen) never idle-suspends on AC
# @description      (SPL-7860: the 2026-12-13 02:23Z suspend came from it): a
# @description      dconf keyfile and lock under <root>/etc/dconf/db/gdm.d/,
# @description      the gdm profiles in <root>/etc/dconf/profile/ that read
# @description      that db, then `dconf update`
# @description   4. the desktop user's (the caller's) gsettings
# @description      sleep-inactive-ac-type 'nothing'; the old value is kept for undo
# @description   5. NO_SLEEP_CRITICAL=hybrid keeps sleep.target and hybrid-sleep.target
# @description      unmasked for UPower's critical-battery action only: a polkit
# @description      rule <root>/etc/polkit-1/rules.d/60-csi-spl-no-sleep.rules
# @description      refuses login1 hibernate and hybrid sleep to every caller but
# @description      root (UPower runs as root). Default off: every target masked,
# @description      a drained battery then powers off hard.
# @description   6. NO_SLEEP_LID_BATTERY=suspend: lid closed on battery suspends; AC,
# @description      docked, lid open and idle stay awake (polkit + udev + gsettings).
# @description Never touches the network settings. NO_SLEEP_CMD=show reads every
# @description layer back (the greeter's keys as NO_SLEEP_GDM_USER) and exits 1
# @description when any layer still lets the box sleep.
# @param NO_SLEEP_CMD (optional) - apply (default), undo or show
# @param DRY_RUN (optional) - 1 (default) prints the plan, 0 applies it
# @param NO_SLEEP_CRITICAL (optional) - off (default, every sleep target masked) or hybrid (UPower's critical action may hybrid-sleep)
# @param NO_SLEEP_LID_BATTERY (optional) - off (default, lid never sleeps) or suspend (lid closed on battery suspends)
# @param NO_SLEEP_LOGIND_RELOAD (optional) - 1 reloads logind (SIGHUP) after a drop-in change, default 0
# @param NO_SLEEP_ROOT (optional) - a prefix for /etc, default empty (tests)
# @param NO_SLEEP_SUDO (optional) - the prefix for root commands, default "sudo -n" unless root or NO_SLEEP_ROOT is set
# @param NO_SLEEP_GDM_USER (optional) - the greeter's OS user, default Debian-gdm
# @param NO_SLEEP_STATE_DIR (optional) - where the user's old gsettings value is kept, default ~/.local/state/csi-spl
# @example ./run -a do_box_no_sleep
# @example DRY_RUN=0 ./run -a do_box_no_sleep
# @example NO_SLEEP_CMD=show ./run -a do_box_no_sleep
# @example NO_SLEEP_CRITICAL=hybrid DRY_RUN=0 ./run -a do_box_no_sleep
# @example NO_SLEEP_LID_BATTERY=suspend DRY_RUN=0 ./run -a do_box_no_sleep
# @example NO_SLEEP_CMD=undo DRY_RUN=0 ./run -a do_box_no_sleep
#------------------------------------------------------------------------------

BNS_TARGETS=(sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target)
BNS_CRIT_OPEN=(sleep.target hybrid-sleep.target)
BNS_LID_OPEN=(sleep.target suspend.target)
BNS_LOGIND_KEYS=(HandleLidSwitch HandleLidSwitchExternalPower HandleLidSwitchDocked HandleSuspendKey HandleHibernateKey IdleAction)
BNS_SCHEMA=org.gnome.settings-daemon.plugins.power
BNS_GDM_PROFILES=(gdm Debian-gdm)

do_box_no_sleep() {
  local cmd="${NO_SLEEP_CMD:-apply}" dry="${DRY_RUN:-1}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { echo "FAIL DRY_RUN must be 0 or 1, got '$dry'"; return 2; }
  [[ "$(bns_crit)" == off || "$(bns_crit)" == hybrid ]] ||
    { echo "FAIL NO_SLEEP_CRITICAL must be off or hybrid, got '$(bns_crit)'"; return 2; }
  [[ "$(bns_lid)" == off || "$(bns_lid)" == suspend ]] ||
    { echo "FAIL NO_SLEEP_LID_BATTERY must be off or suspend, got '$(bns_lid)'"; return 2; }
  case "$cmd" in
    show) bns_show; return ;;
    apply | undo) ;;
    *) echo "FAIL NO_SLEEP_CMD must be apply, undo or show, got '$cmd'"; return 2 ;;
  esac
  bns_targets "$cmd" "$dry" || return 1
  bns_logind "$cmd" "$dry" || return 1
  bns_polkit "$cmd" "$dry" || return 1
  bns_udev "$cmd" "$dry" || return 1
  bns_greeter "$cmd" "$dry" || return 1
  bns_user "$cmd" "$dry" || return 1
  if [[ "$dry" == 1 ]]; then echo "DRY_RUN=1: nothing changed; DRY_RUN=0 applies"; return 0; fi
  echo "OK no-sleep $cmd done; read it back with NO_SLEEP_CMD=show"
}

bns_root() { echo "${NO_SLEEP_ROOT:-}"; }
bns_dropin() { echo "$(bns_root)/etc/systemd/logind.conf.d/60-csi-spl-no-sleep.conf"; }
bns_gdm_key() { echo "$(bns_root)/etc/dconf/db/gdm.d/90-csi-spl-no-sleep"; }
bns_gdm_lock() { echo "$(bns_root)/etc/dconf/db/gdm.d/locks/90-csi-spl-no-sleep"; }
bns_polkit_rule() { echo "$(bns_root)/etc/polkit-1/rules.d/60-csi-spl-no-sleep.rules"; }
bns_udev_rule() { echo "$(bns_root)/etc/udev/rules.d/60-csi-spl-no-sleep.rules"; }
bns_crit() { echo "${NO_SLEEP_CRITICAL:-off}"; }
bns_lid() { echo "${NO_SLEEP_LID_BATTERY:-off}"; }
bns_state() { echo "${NO_SLEEP_STATE_DIR:-$HOME/.local/state/csi-spl}/box-no-sleep.user-ac-type"; }
bns_bat_state() { echo "${NO_SLEEP_STATE_DIR:-$HOME/.local/state/csi-spl}/box-no-sleep.user-battery-type"; }

# bns_sudo: the prefix for root commands and /etc writes.
bns_sudo() {
  if [[ -n "${NO_SLEEP_SUDO+x}" ]]; then echo "$NO_SLEEP_SUDO"
  elif [[ -n "${NO_SLEEP_ROOT:-}" || "$(id -u)" == 0 ]]; then echo ""
  else echo "sudo -n"; fi
}

# bns_run <cmd...>: run a root command through the sudo prefix.
bns_run() {
  local su; su="$(bns_sudo)"
  # shellcheck disable=SC2086 # $su is a command prefix: empty or "sudo -n"
  $su "$@"
}

bns_dropin_content() {
  local k v lid="${1:-$(bns_lid)}"
  echo "# csi-spl box no-sleep (SPL-7849): the box never sleeps. Written by"
  echo "# ./run -a do_box_no_sleep; NO_SLEEP_CMD=undo removes it. Wins over 50-*."
  echo "[Login]"
  for k in "${BNS_LOGIND_KEYS[@]}"; do
    v=ignore; [[ "$lid" == suspend && "$k" == HandleLidSwitch ]] && v=suspend; echo "$k=$v"
  done
}

bns_gdm_key_content() {
  echo "# csi-spl box no-sleep (SPL-7849): the greeter never idle-suspends on AC."
  echo "[org/gnome/settings-daemon/plugins/power]"
  echo "sleep-inactive-ac-type='nothing'"
  echo "sleep-inactive-ac-timeout=0"
  [[ "${1:-$(bns_lid)}" == suspend ]] && printf "sleep-inactive-battery-type='nothing'\nsleep-inactive-battery-timeout=0\n" || true
}

bns_gdm_lock_content() {
  echo "/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-type"
  echo "/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-timeout"
  [[ "${1:-$(bns_lid)}" == suspend ]] && printf '/org/gnome/settings-daemon/plugins/power/sleep-inactive-battery-%s\n' type timeout || true
}

# The greeter profiles: Debian ships them in /usr/share with no system-db;
# an /etc copy wins over that one and adds the gdm db.
bns_gdm_profile_content() {
  printf 'user-db:user\nsystem-db:gdm\nfile-db:/var/lib/gdm3/greeter-dconf-defaults\n'
}

bns_polkit_content() {
  local crit="${1:-$(bns_crit)}" lid="${2:-$(bns_lid)}" cond=""
  [[ "$crit" == hybrid ]] && cond='action.id.indexOf("org.freedesktop.login1.hibernate") === 0'
  [[ "$lid" == suspend ]] && cond="${cond:+$cond || }"'action.id.indexOf("org.freedesktop.login1.suspend") === 0'
  [[ "$crit" == hybrid && "$lid" == suspend ]] && cond="($cond)"
  if [[ "$lid" == off ]]; then
    echo "// csi-spl box no-sleep (SPL-7849, NO_SLEEP_CRITICAL=hybrid): hibernate and"
    echo "// hybrid sleep are left to UPower's critical-battery action, which runs as"
    echo "// root; every other caller is refused."
  else
    echo "// csi-spl box no-sleep (SPL-7849, SPL-10485): only root may trigger allowed sleep."
  fi
  echo "polkit.addRule(function(action, subject) {"
  echo "    if ($cond && subject.user !== \"root\") {"
  echo "        return polkit.Result.NO;"
  echo "    }"
  echo "});"
}

bns_udev_content() {
  echo "# csi-spl box no-sleep (SPL-10485, NO_SLEEP_LID_BATTERY=suspend): logind ignores"
  echo "# power_supply udev events; querying LidClosed wakes it so button_recheck runs."
  echo 'ACTION=="change", SUBSYSTEM=="power_supply", ENV{POWER_SUPPLY_TYPE}!="Battery", ENV{POWER_SUPPLY_ONLINE}=="0", RUN+="/usr/bin/busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed"'
  echo 'ACTION=="remove", SUBSYSTEM=="power_supply", ENV{POWER_SUPPLY_TYPE}!="Battery", RUN+="/usr/bin/busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed"'
}

# bns_same <file> <content-fn> [args...]: the file holds what the function prints.
# Read through the sudo prefix: /etc/polkit-1/rules.d is not world-readable.
bns_same() { bns_run test -f "$1" && [[ "$(bns_run cat "$1")" == "$("${@:2}")" ]]; }

# bns_same_ours <file> <content-fn>: matches current mode or any mode this action writes.
bns_same_ours() {
  local f="$1" fn="$2"
  bns_same "$f" "$fn" || bns_same "$f" "$fn" off || bns_same "$f" "$fn" suspend ||
    bns_same "$f" "$fn" hybrid off || bns_same "$f" "$fn" off suspend || bns_same "$f" "$fn" hybrid suspend
}

# bns_put <dry> <file> <content-fn>: write the file when it differs.
# Returns 0 written (or planned), 3 unchanged, 1 failed.
bns_put() {
  local dry="$1" f="$2" fn="$3"
  bns_same "$f" "$fn" && { echo "INFO $f already in place: unchanged"; return 3; }
  if [[ "$dry" == 1 ]]; then echo "PLAN write $f:"; "$fn"; return 0; fi
  { bns_run mkdir -p "$(dirname "$f")" && "$fn" | bns_run tee "$f" >/dev/null; } ||
    { echo "FAIL cannot write $f"; return 1; }
  echo "INFO wrote $f"
}

# bns_del <dry> <file> <content-fn>: remove the file only when it is ours.
# Returns 0 removed (or planned), 3 nothing to remove, 1 failed.
bns_del() {
  local dry="$1" f="$2" fn="$3"
  bns_run test -e "$f" || { echo "INFO $f absent: nothing to remove"; return 3; }
  bns_same_ours "$f" "$fn" || { echo "WARN $f is not this action's: left alone"; return 3; }
  if [[ "$dry" == 1 ]]; then echo "PLAN remove $f"; return 0; fi
  bns_run rm -f "$f" || { echo "FAIL cannot remove $f"; return 1; }
  echo "INFO removed $f"
}

# bns_masked <unit>: systemctl reports the unit masked.
bns_masked() { [[ "$(systemctl is-enabled "$1" 2>/dev/null)" == masked* ]]; }

# bns_want_masked <apply|undo|show> <unit>: the unit should be masked.
bns_want_masked() {
  [[ "$1" == undo ]] && return 1
  [[ "$(bns_crit)" == hybrid && " ${BNS_CRIT_OPEN[*]} " == *" $2 "* ]] && return 1
  [[ "$(bns_lid)" == suspend && " ${BNS_LID_OPEN[*]} " == *" $2 "* ]] && return 1
  return 0
}

# bns_systemctl <dry> <mask|unmask> [unit...]: one systemctl call for the units.
bns_systemctl() {
  local dry="$1" verb="$2"; shift 2
  (( $# )) || return 0
  if [[ "$dry" == 1 ]]; then echo "PLAN systemctl $verb $*"; return 0; fi
  bns_run systemctl "$verb" "$@" || { echo "FAIL systemctl $verb $*"; return 1; }
  echo "INFO systemctl $verb $*"
}

# bns_targets <apply|undo> <dry>: mask or unmask the sleep targets.
bns_targets() {
  local cmd="$1" dry="$2" t mask=() unmask=()
  for t in "${BNS_TARGETS[@]}"; do
    if bns_want_masked "$cmd" "$t"; then bns_masked "$t" || mask+=("$t")
    else bns_masked "$t" && unmask+=("$t"); fi
  done
  (( ${#mask[@]} + ${#unmask[@]} )) || { echo "INFO sleep targets already as wanted: unchanged"; return 0; }
  bns_systemctl "$dry" mask "${mask[@]}" && bns_systemctl "$dry" unmask "${unmask[@]}"
}

# bns_polkit <apply|undo> <dry>: the hybrid-sleep rule, only with NO_SLEEP_CRITICAL=hybrid.
# polkitd reads a changed rules file by itself.
bns_polkit() {
  local rc
  if [[ "$1" == apply && ( "$(bns_crit)" == hybrid || "$(bns_lid)" == suspend ) ]]; then bns_put "$2" "$(bns_polkit_rule)" bns_polkit_content; rc=$?
  else bns_del "$2" "$(bns_polkit_rule)" bns_polkit_content; rc=$?; fi
  (( rc != 1 ))
}

# bns_udev <apply|undo> <dry>: wake logind when AC goes offline while lid is closed.
bns_udev() {
  local cmd="$1" dry="$2" rc
  if [[ "$cmd" == apply && "$(bns_lid)" == suspend ]]; then bns_put "$dry" "$(bns_udev_rule)" bns_udev_content; rc=$?
  else bns_del "$dry" "$(bns_udev_rule)" bns_udev_content; rc=$?; fi
  (( rc == 1 )) && return 1
  (( rc == 0 )) || return 0
  if [[ "$dry" == 1 ]]; then echo "PLAN udevadm control --reload-rules"; return 0; fi
  bns_run udevadm control --reload-rules || { echo "FAIL udevadm control --reload-rules"; return 1; }
  echo "INFO reloaded udev rules"
}

# bns_logind <apply|undo> <dry>: the drop-in; a reload only when asked.
bns_logind() {
  local cmd="$1" dry="$2" rc tail=" The masked targets refuse every suspend meanwhile."
  [[ "$(bns_lid)" == suspend ]] && tail=""
  if [[ "$cmd" == apply ]]; then bns_put "$dry" "$(bns_dropin)" bns_dropin_content; rc=$?
  else bns_del "$dry" "$(bns_dropin)" bns_dropin_content; rc=$?; fi
  (( rc == 1 )) && return 1
  (( rc == 3 )) && return 0
  if [[ "${NO_SLEEP_LOGIND_RELOAD:-0}" != 1 ]]; then
    echo "NOTE logind reads the drop-in on its next start or on 'systemctl reload systemd-logind' (SIGHUP, never a restart); NO_SLEEP_LOGIND_RELOAD=1 does it.${tail}"
    return 0
  fi
  # systemd < 254 has no logind reload (CanReload=no): a restart is never
  # done, so the drop-in waits for logind's next start and the run goes on.
  declare -F spl_logind_can_reload >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-logind-can-reload.func.sh"
  if ! spl_logind_can_reload; then
    echo "NOTE this systemd-logind cannot reload (CanReload=no, systemd < 254): it reads the drop-in on its next start (the next boot), never restarted here.${tail}"
    return 0
  fi
  if [[ "$dry" == 1 ]]; then echo "PLAN systemctl reload systemd-logind (SIGHUP)"; return 0; fi
  bns_run systemctl reload systemd-logind || { echo "FAIL systemctl reload systemd-logind"; return 1; }
  echo "INFO reloaded systemd-logind (SIGHUP, the sessions keep running)"
}

# bns_greeter <apply|undo> <dry>: the gdm dconf keyfile, lock and profiles.
bns_greeter() {
  local cmd="$1" dry="$2" f rc changed=0 op=bns_put
  local -A fns=(["$(bns_gdm_key)"]=bns_gdm_key_content ["$(bns_gdm_lock)"]=bns_gdm_lock_content)
  [[ "$cmd" == undo ]] && op=bns_del
  for f in "${BNS_GDM_PROFILES[@]}"; do fns["$(bns_root)/etc/dconf/profile/$f"]=bns_gdm_profile_content; done
  for f in "${!fns[@]}"; do
    $op "$dry" "$f" "${fns[$f]}"; rc=$?
    (( rc == 1 )) && return 1
    (( rc == 0 )) && changed=1
  done
  (( changed )) || return 0
  if [[ "$dry" == 1 ]]; then echo "PLAN dconf update"; return 0; fi
  bns_run dconf update || { echo "FAIL dconf update"; return 1; }
  echo "INFO dconf update: the greeter db is compiled"
}

# bns_gs <args>: gsettings on the caller's session bus when none is set.
bns_gs() {
  DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}" gsettings "$@"
}

# bns_gdm_gs <key>: one greeter key, read as the greeter user under its profile.
bns_gdm_gs() {
  sudo -n -u "${NO_SLEEP_GDM_USER:-Debian-gdm}" env DCONF_PROFILE=gdm dbus-run-session -- \
    gsettings get "$BNS_SCHEMA" "$1" 2>/dev/null
}

# bns_user <apply|undo> <dry> [key] [state-file]: AC (and in lid-battery mode, battery) idle action.
bns_user() {
  local cmd="$1" dry="$2" key="${3:-sleep-inactive-ac-type}" st="${4:-$(bns_state)}" cur want bcmd=undo
  command -v gsettings >/dev/null || { echo "INFO no gsettings: no desktop idle policy"; return 0; }
  cur="$(bns_gs get "$BNS_SCHEMA" "$key" 2>/dev/null)" ||
    { echo "INFO no $BNS_SCHEMA for $(id -un): no desktop idle policy"; return 0; }
  want="'nothing'"
  if [[ "$cmd" == undo ]]; then
    [[ -s "$st" ]] || { echo "INFO no saved desktop value: $key left at $cur"; return 0; }
    want="$(cat "$st")"
  fi
  if [[ "$cur" == "$want" ]]; then
    echo "INFO desktop $key already $cur: unchanged"
    [[ "$cmd" == undo && "$dry" == 0 ]] && rm -f "$st"
  else
    if [[ "$dry" == 1 ]]; then echo "PLAN gsettings set $BNS_SCHEMA $key ${want//\'/} (now $cur)"
    else
      [[ "$cmd" == apply ]] && { mkdir -p "$(dirname "$st")" && echo "$cur" >"$st"; }
      bns_gs set "$BNS_SCHEMA" "$key" "${want//\'/}" || { echo "FAIL gsettings set $key"; return 1; }
      [[ "$cmd" == undo ]] && rm -f "$st"
      echo "INFO desktop $key: $cur -> $want"
    fi
  fi
  [[ -n "${3:-}" ]] && return 0
  [[ "$cmd" == apply && "$(bns_lid)" == suspend ]] && bcmd=apply
  [[ "$bcmd" == apply || -s "$(bns_bat_state)" ]] && bns_user "$bcmd" "$dry" sleep-inactive-battery-type "$(bns_bat_state)" || true
}

# bns_prop <name>: one live logind Manager property, or "?".
bns_prop() {
  local v
  v="$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager "$1" 2>/dev/null)" || v="?"
  v="${v#s }"; echo "${v//\"/}"
}

# bns_check <1|0> <line>: print the line as OK or RED and count the reds.
bns_check() {
  if [[ "$1" == 1 ]]; then echo "OK  $2"; else echo "RED $2"; BNS_RED=$((BNS_RED + 1)); fi
}

# bns_show_targets: each target masked or open as the mode wants.
bns_show_targets() {
  local t ok want
  for t in "${BNS_TARGETS[@]}"; do
    want=open; bns_want_masked show "$t" && want=masked
    ok=0; if bns_masked "$t"; then [[ "$want" == masked ]] && ok=1; else [[ "$want" == open ]] && ok=1; fi
    bns_check "$ok" "target $t=$(systemctl is-enabled "$t" 2>/dev/null) (want $want)"
  done
}

# bns_show_critical: with NO_SLEEP_CRITICAL=hybrid, the polkit rule and UPower's action.
bns_show_critical() {
  local ok v
  [[ "$(bns_crit)" == hybrid ]] || return 0
  ok=0; bns_same "$(bns_polkit_rule)" bns_polkit_content && ok=1
  bns_check "$ok" "polkit rule $(bns_polkit_rule)"
  v="$(sed -n 's/^CriticalPowerAction=//p' "$(bns_root)/etc/UPower/UPower.conf" 2>/dev/null | tail -n1)"
  ok=0; [[ "$v" == HybridSleep ]] && ok=1
  bns_check "$ok" "upower CriticalPowerAction=${v:-?} (want HybridSleep)"
}

bns_show_lid() {
  local ok v
  [[ "$(bns_lid)" == suspend ]] || return 0
  [[ "$(bns_crit)" != hybrid ]] && { ok=0; bns_same "$(bns_polkit_rule)" bns_polkit_content && ok=1; bns_check "$ok" "polkit rule $(bns_polkit_rule)"; }
  ok=0; bns_same "$(bns_udev_rule)" bns_udev_content && ok=1; bns_check "$ok" "udev rule $(bns_udev_rule)"
  v="$(bns_gdm_gs sleep-inactive-battery-type || echo '?')"; ok=0; [[ "$v" == "'nothing'" ]] && ok=1
  bns_check "$ok" "greeter ${NO_SLEEP_GDM_USER:-Debian-gdm} sleep-inactive-battery-type=$v"
  command -v gsettings >/dev/null || return 0
  v="$(bns_gs get "$BNS_SCHEMA" sleep-inactive-battery-type 2>/dev/null || echo '?')"; ok=0; [[ "$v" == "'nothing'" ]] && ok=1
  bns_check "$ok" "desktop $(id -un) sleep-inactive-battery-type=$v"
}

bns_show() {
  local k v ok want
  BNS_RED=0
  echo "    mode NO_SLEEP_CRITICAL=$(bns_crit) NO_SLEEP_LID_BATTERY=$(bns_lid)"
  bns_show_targets
  bns_show_critical
  bns_show_lid
  ok=0; bns_same "$(bns_dropin)" bns_dropin_content && ok=1
  bns_check "$ok" "logind dropin $(bns_dropin)"
  for k in "${BNS_LOGIND_KEYS[@]}"; do
    want=ignore; [[ "$(bns_lid)" == suspend && "$k" == HandleLidSwitch ]] && want=suspend
    v="$(bns_prop "$k")"; ok=0; [[ "$v" == "$want" ]] && ok=1
    bns_check "$ok" "logind live $k=$v"
  done
  v="$(bns_gdm_gs sleep-inactive-ac-type || echo '?')"; ok=0; [[ "$v" == "'nothing'" ]] && ok=1
  bns_check "$ok" "greeter ${NO_SLEEP_GDM_USER:-Debian-gdm} sleep-inactive-ac-type=$v"
  echo "    greeter sleep-inactive-ac-timeout=$(bns_gdm_gs sleep-inactive-ac-timeout || echo '?')"
  if command -v gsettings >/dev/null; then
    v="$(bns_gs get "$BNS_SCHEMA" sleep-inactive-ac-type 2>/dev/null || echo '?')"; ok=0; [[ "$v" == "'nothing'" ]] && ok=1
    bns_check "$ok" "desktop $(id -un) sleep-inactive-ac-type=$v"
  fi
  if (( BNS_RED )); then echo "RED $BNS_RED layer(s) still let the box sleep"; return 1; fi
  echo "OK every layer keeps the box awake"
}
