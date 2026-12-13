#!/bin/bash
#------------------------------------------------------------------------------
# @description Install the two systemd system units that hold this box's hub
# @description connections, so they start at boot with nobody logged in and
# @description come back after a crash (SPL-7885; Restart=always, no limit):
# @description   spool-<tenant>-hub.service  the box's own workspace
# @description   spool-ws-hubs.service       every other workspace it is pinned in
# @description The scripts they run are copies of features/box-hub-units in
# @description <prefix>/bin, root-owned, so a moving checkout cannot break a
# @description boot. The tenant, the users and the checkout come from the box
# @description config (box.env). Nothing running is restarted: a changed unit
# @description counts from its next start, and a running connection is kept.
# @description BOX_HUB_UNITS_CMD:
# @description   check (default)  read-only: one OK / MISSING / DRIFT line per
# @description                    file, one per unit; rc 3 when one is not OK
# @description   apply            write what differs, enable, start what is not
# @description                    running (a plan unless DRY_RUN=0)
# @param BOX_HUB_UNITS_CMD (optional) - check (default) | apply
# @param DRY_RUN (optional) - 1 (default) or 0
# @param WS_HUBS_SKIP (optional) - workspaces the second unit never touches,
# @param   space separated; unset keeps the value of the installed unit
# @param BOX_HUB_SOCKET (optional) - the agents' tmux socket, default the box
# @param   user's /tmp/tmux-<uid>/default
# @param BOX_HUB_ROOT, BOX_HUB_SUDO (optional) - tests: a fake root, no sudo
# @example ./run -a do_install_box_hub_units
# @example BOX_HUB_UNITS_CMD=apply DRY_RUN=0 ./run -a do_install_box_hub_units
#------------------------------------------------------------------------------
do_install_box_hub_units() {
  local cmd="${BOX_HUB_UNITS_CMD:-check}" dry="${DRY_RUN:-1}" r="${BOX_HUB_ROOT:-}"
  local sudo="${BOX_HUB_SUDO-sudo}" src="$PROJ_PATH/src/bash/features/box-hub-units"
  local tenant agent box home sock skip co rc=0 u tmp
  [[ "$cmd" == check || "$cmd" == apply ]] || { do_log "FATAL BOX_HUB_UNITS_CMD must be check or apply, got: '$cmd'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  command -v systemctl >/dev/null || { do_log "FATAL systemctl is required"; return 1; }
  tenant="${SPOOL_FLEET_TENANT:-$(spl_box_key SPOOL_FLEET_TENANT)}"
  agent="${SPOOL_AGENT_USER:-$(spl_box_key SPOOL_AGENT_USER)}"
  co="$(cd "$PROJ_PATH/.." && pwd)"
  box="${SPOOL_BOX_USER:-$(stat -c %U "$co")}"
  [[ "$tenant" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || { do_log "FATAL no SPOOL_FLEET_TENANT in the box config"; return 1; }
  [[ "$agent" =~ ^[a-z_][a-z0-9_-]*$ && "$agent" != root ]] || { do_log "FATAL no SPOOL_AGENT_USER in the box config"; return 1; }
  [[ "$co" =~ ^[A-Za-z0-9/._-]+$ ]] || { do_log "FATAL the checkout path does not fit a unit file: $co"; return 1; }
  home="$(getent passwd "$agent" | cut -d: -f6)"
  [[ -n "$home" ]] || { do_log "FATAL OS user $agent does not exist"; return 1; }
  sock="${BOX_HUB_SOCKET:-/tmp/tmux-$(id -u "$box" 2>/dev/null)/default}"
  [[ "$sock" =~ ^/[A-Za-z0-9/._-]+$ && "$sock" != */tmux-/* ]] || { do_log "FATAL no tmux socket for box user '$box'"; return 1; }
  u="$r/etc/systemd/system/spool-ws-hubs.service"
  skip="${WS_HUBS_SKIP-$(sed -n 's/^Environment="WS_HUBS_SKIP=\(.*\)"$/\1/p' "$u" 2>/dev/null)}"
  [[ "$skip" =~ ^[a-z0-9\ -]*$ ]] || { do_log "FATAL WS_HUBS_SKIP must be workspace names, got: '$skip'"; return 1; }
  # the hand-made unit keeps its skip list in its script: never drop it silently
  if [[ -f "$u" && -z "${WS_HUBS_SKIP+x}" ]] && ! grep -q '^Environment="WS_HUBS_SKIP=' "$u"; then
    do_log "FATAL $u was not written by this action: name the workspaces it must not touch in WS_HUBS_SKIP (empty for none)"; return 1
  fi

  tmp="$(mktemp -d)" || return 1
  _bhu_unit "Spool hub connection of this box to its workspace $tenant" "spool-$tenant-hub" "" >"$tmp/own"
  _bhu_unit "Spool hub connections of this box to its other workspaces" spool-ws-hubs "$skip" >"$tmp/ws"
  _bhu_file "$src/spool-tenant-hub.sh" "/usr/local/bin/spool-$tenant-hub" 0755 || rc=$?
  _bhu_file "$src/spool-ws-hubs.sh" /usr/local/bin/spool-ws-hubs 0755 || rc=$?
  _bhu_file "$tmp/own" "/etc/systemd/system/spool-$tenant-hub.service" 0644 || rc=$?
  _bhu_file "$tmp/ws" /etc/systemd/system/spool-ws-hubs.service 0644 || rc=$?
  rm -rf "$tmp"
  [[ "$rc" != 1 ]] || return 1
  if [[ "$cmd" == apply && "$dry" == 0 ]]; then
    $sudo systemctl daemon-reload || { do_log "FATAL systemctl daemon-reload failed"; return 1; }
  fi
  for u in "spool-$tenant-hub.service" spool-ws-hubs.service; do _bhu_state "$u" || rc=$?; done
  [[ "$rc" != 1 ]] || return 1
  [[ "$cmd" == apply ]] || return "$rc"
  [[ "$dry" == 1 ]] && do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0."
  return 0
}

# _bhu_unit <description> <script> <skip list>: one unit file on stdout. Reads
# agent, box, home, sock, co of the caller.
_bhu_unit() {
  cat <<UNIT
# Installed by do_install_box_hub_units (csi-spl-orc); a hand edit is drift.
[Unit]
Description=$1
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
User=$agent
WorkingDirectory=$home
Environment=HOME=$home LANG=C.UTF-8 SPOOL_BOX_USER=$box SPOOL_AGENT_USER=$agent SPOOL_POKE=1
Environment=PATH=$home/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
Environment=SPOOL_TMUX_SOCKET=$sock
Environment=SPOOL_NOTIFY_CMD=$co/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh
Environment="WS_HUBS_SKIP=$3"
ExecStart=/usr/local/bin/$2
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
}

# _bhu_file <wanted file> <target> <mode>: compare, and on a real apply write.
# install(1) makes a new inode, so a script that is running keeps its old text.
# rc 3 = differs (check), 1 = the write failed.
_bhu_file() {
  local t="$r$2" st=MISSING
  if [[ -f "$t" ]]; then
    cmp -s "$1" "$t" && [[ "$(stat -c %a "$t")" == "${3#0}" ]] && { echo "OK file $2"; return 0; }
    st=DRIFT
  fi
  [[ "$cmd" == apply ]] || { echo "$st file $2"; return 3; }
  [[ "$dry" == 0 ]] || { echo "PLAN file $2 ($st)"; return 0; }
  $sudo install -D -m "$3" "$1" "$t" || { do_log "FATAL cannot write $t"; return 1; }
  echo "DONE file $2 ($st)"
}

# _bhu_state <unit>: enabled and active, or make it so on a real apply
_bhu_state() {
  local en ac
  en="$(systemctl is-enabled "$1" 2>/dev/null)"
  ac="$(systemctl is-active "$1" 2>/dev/null)"
  [[ "$en" == enabled && "$ac" == active ]] && { echo "OK unit $1 enabled and active"; return 0; }
  [[ "$cmd" == apply ]] || { echo "DRIFT unit $1 ${en:-unknown}, ${ac:-unknown}"; return 3; }
  [[ "$dry" == 0 ]] || { echo "PLAN unit $1: enable --now"; return 0; }
  $sudo systemctl enable --now "$1" || { do_log "FATAL systemctl enable --now $1 failed"; return 1; }
  echo "DONE unit $1 enabled and started"
}
