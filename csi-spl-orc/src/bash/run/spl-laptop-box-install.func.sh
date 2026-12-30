#!/bin/bash
#------------------------------------------------------------------------------
# @description Make THIS Debian laptop a fleet worker box, in one line run by
# @description its owner, a member with sudo (SPL-6680, spec 037 "Laptop box";
# @description owner HUM-10, topic 87573eb9: "just oneliners, nothing else").
# @description As root it:
# @description   1. installs the base packages (git, tmux, curl, python3, jq,
# @description      libnotify-bin for the end-of-hours pop-up, ...);
# @description   2. makes the agents' own OS user (LAPTOP_AGENT_USER): no
# @description      sudo, a locked password. The member's account and any
# @description      Claude CLI of hers are never touched or used;
# @description   3. gives that user this checkout and the spool root (cnf
# @description      env.box.spool_root, group env.box.spool_root_group);
# @description   4. writes box.env (box tag, agent user, fleet env + tenant)
# @description      and /etc/spl-laptop-box/laptop-box.env (her hours and their time zone, the agent cap, the
# @description      fleet box her agents move to at the end of her hours);
# @description   5. installs her controls, root-owned (spl-laptop-box: status,
# @description      stop, off, start, continue, remove), the 5-min check
# @description      (spl-laptop-box-tick.timer, do_spl_laptop_box_tick, as the
# @description      agents' user) and the end-of-hours pop-up in her own session
# @description      (a global user timer with ConditionUser=<her>).
# @description Then, as the agent user, spool-install (install.sh --cli claude
# @description --fleet): a current Claude Code from the vendor, the spool CLI,
# @description the fleet hooks, and the box seated with the join token. The
# @description token is read from SPOOL_JOIN_TOKEN or asked on the terminal
# @description without echo; it reaches install.sh through a 0600 file that is
# @description removed at once, never a command line. Last, as that user, the
# @description fleet services that need no GCP key (owner Q6 = MIN): the desk
# @description reconcile (do_spl_desk_install_service, its hub-run sidecar) and
# @description the cross-box spawn receiver (do_spl_spawn_remote_install_cron).
# @description With --mesh 1 (SPL-7797, spec 058 third-box-tunnel-plan.md, row
# @description A4) it first puts the box on the fleet's mesh
# @description (do_spl_box_mesh_join MESH_ROLE=box, named by its box tag), so
# @description the login pull reaches the move box from behind a home NAT;
# @description that runs once, before the timers are written.
# @description Dry run unless DRY_RUN=0.
# @description Exit 0 done, 2 usage, 3 not a Debian box, 1 a step failed,
# @description 4 the mesh waits for the owner's approval (run it again then).
# @param BOX_TAG (required) - the laptop's box tag, e.g. lap-a
# @param HOURS (required) - her working hours, "<days> <HH:MM>-<HH:MM>", e.g. "Mon-Fri 09:00-17:00"
# @param LAPTOP_TZ (optional) - the time zone of HOURS, e.g. Europe/Helsinki; default the laptop's own (/etc/localtime)
# @param TENANT_ID (required) - the workspace the box serves
# @param MOVE_BOX (required) - the fleet box her agents move to at the end of her hours (its tag)
# @param MOVE_SSH (optional) - <user>@<host> of that box, for the read-only login pull (do_spl_laptop_box_login_pull)
# @param LAPTOP_ASK (optional) - how she is asked at the end of her hours: wui (default, a poll form in the web UI) or dsk (a desktop pop-up)
# @param LAPTOP_ASK_CHANNEL (optional) - with wui: the channel the question is posted in
# @param LAPTOP_ASK_FROM (optional) - with wui: the box's desk agent that posts it
# @param LAPTOP_ASK_HUM (optional) - with wui: her HUM-<n>, tagged in it
# @param LAPTOP_MEMBER (optional) - her own OS user (the pop-up's session), default SUDO_USER
# @param LAPTOP_ENV (optional) - dev or prd, default prd
# @param AGENT_MAX (optional) - the most agents at once on this box, default 4
# @param LAPTOP_AGENT_USER (optional) - the agents' OS user, default the satellite's (cnf env.steps.060-gcp-vm-satellite.box_agent_user): the fleet's agent user
# @param SPOOL_JOIN_TOKEN (optional) - the join token; asked on the terminal when unset
# @param MESH (optional) - 1: join the fleet's mesh first (do_spl_box_mesh_join); default 0
# @param DRY_RUN (optional) - 1 (default) or 0
# @param LAPTOP_CHECKOUT / LAPTOP_OS_RELEASE / LAPTOP_LOCALTIME / LAPTOP_TIMEZONE_FILE / LAPTOP_ROOT_RUN / LAPTOP_AS_USER / LAPTOP_INSTALL_SH / LAPTOP_SERVICES_CMD / LAPTOP_MESH_CMD (tests) - the checkout root, the Debian marker file, the localtime link, the zone name file, the root runner, the run-as-user prefix, install.sh, the services step, the mesh join
# @example ./run -a do_spl_laptop_box_install --box-tag lap-a --hours "Mon-Fri 09:00-17:00" --tenant-id t1 --move-box home
# @example sudo ./run -a do_spl_laptop_box_install --box-tag lap-a --hours "Mon-Fri 09:00-17:00" --tenant-id t1 --move-box home --dry-run 0
# @example sudo ./run -a do_spl_laptop_box_install --box-tag lap-a --hours "Mon-Fri 09:00-17:00" --tenant-id t1 --move-box home --mesh 1
#------------------------------------------------------------------------------
do_spl_laptop_box_install() {
  local tag="${BOX_TAG:-}" hours="${HOURS:-}" ten="${TENANT_ID:-}" env="${LAPTOP_ENV:-prd}"
  local max="${AGENT_MAX:-4}" u="${LAPTOP_AGENT_USER:-}" to="${MOVE_BOX:-}" me="${LAPTOP_MEMBER:-${SUDO_USER:-}}" co dry=1 sr g hub
  spl_laptop_install_args_ok "$tag" "$hours" "$ten" "$env" "$max" || return 2
  spl_laptop_box_tag_ok "$to" || { do_log "FATAL MOVE_BOX must be a box tag, got '$to'"; return 2; }
  local ask; ask="$(spl_laptop_install_ask_lines)" || return 2
  [[ -z "${MOVE_SSH:-}" || "$MOVE_SSH" =~ ^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$ ]] || { do_log "FATAL MOVE_SSH must be <user>@<host>, got '$MOVE_SSH'"; return 2; }
  local tz="${LAPTOP_TZ:-$(spl_laptop_tz_detect)}"
  spl_laptop_tz_ok "$tz" || { do_log "FATAL LAPTOP_TZ must be a time zone of this box, e.g. Europe/Helsinki, got '$tz'"; return 2; }
  ask+=" LAPTOP_MOVE_SSH=${MOVE_SSH:-} LAPTOP_TZ=$tz"
  [[ -z "$me" || "$me" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { do_log "FATAL LAPTOP_MEMBER is not a user name: '$me'"; return 2; }
  [[ "${MESH:-0}" =~ ^[01]$ ]] || { do_log "FATAL MESH must be 0 or 1, got '$MESH'"; return 2; }
  [[ -r "${LAPTOP_OS_RELEASE:-/etc/debian_version}" ]] || { do_log "FATAL not a Debian box (no /etc/debian_version): the laptop box is Debian only"; return 3; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 2; dry=0; fi
  co="${LAPTOP_CHECKOUT:-$(cd "$PROJ_PATH/.." && pwd)}"
  # N4 (R7 a-736): the cnf is read with python3, before the root plan installs it
  command -v python3 >/dev/null || { do_log "FATAL no python3 (a minimal Debian): run sudo apt-get install -y python3, then this line again"; return 3; }
  sr="$(spl_laptop_cnf_get "$co" "$env" env.box.spool_root)"; sr="${sr:-/var/spool-hub}"
  g="$(spl_laptop_cnf_get "$co" "$env" env.box.spool_root_group)"; g="${g:-spool-agents}"
  [[ -n "$u" ]] || u="$(spl_laptop_cnf_get "$co" "$env" env.steps.060-gcp-vm-satellite.box_agent_user)"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { do_log "FATAL no agents' OS user: set LAPTOP_AGENT_USER (the $env cnf names none), got '$u'"; return 2; }
  hub="$(spl_laptop_cnf_get "$co" "$env" env.dns.api_fqdn)"
  [[ -n "$hub" ]] || { do_log "FATAL env.dns.api_fqdn is not set in the $env cnf of $co: no hub URL"; return 1; }
  hub="https://$hub"
  local -a cmds=()
  mapfile -t cmds < <(spl_laptop_install_root_cmds "$u" "$co" "$sr" "$g" "$tag" "$env" "$ten" "$hours" "$max" "$to" "$me" "$ask")
  if (( dry )); then
    spl_laptop_install_mesh 1 "$tag" "$co" "$env" || return $?
    do_log "INFO DRY_RUN would run as root:"; printf '    %s\n' "${cmds[@]}"
    do_log "INFO DRY_RUN then as $u: install.sh --cli claude --fleet --env $env --tenant $ten --box $tag (hub $hub, the join token from a 0600 file)"
    do_log "INFO DRY_RUN then as $u: ENV=$env TENANT_ID=$ten do_spl_desk_install_service and do_spl_spawn_remote_install_cron (DRY_RUN=0)"
    do_log "OK DRY_RUN nothing was touched. Re-run with --dry-run 0 (as root: sudo)."
    return 0
  fi
  local tok; tok="$(spl_laptop_read_token)"
  [[ -n "$tok" ]] || { do_log "FATAL no join token: set SPOOL_JOIN_TOKEN or type it when asked (the workspace admin mints it)"; return 2; }
  spl_laptop_install_mesh 0 "$tag" "$co" "$env" || return $?
  "${LAPTOP_ROOT_RUN:-_spool_root_run_as_root}" "${cmds[@]}" || return 1
  spl_laptop_install_as_user "$u" "$co" "$hub" "$env" "$ten" "$tag" "$sr" "$tok" || return 1
  spl_laptop_install_services "$u" "$co" "$env" "$ten" || return 1
  do_log "OK this laptop is box $tag of $ten ($env): agents run as $u, up to $max at once, in $hours; her controls: spl-laptop-box status|stop|off|start|continue"
  local h; h="$(getent passwd "$u" | cut -d: -f6)"
  do_log "OK for the workspace admin, on $to: the login key (do_spl_laptop_box_login_grant BOX_TAG=$tag): $(cat "$h/.ssh/spl-laptop-box.pub" 2>/dev/null || echo "not found")"
  do_log "OK   and the move key (LAPTOP_GRANT_CMD=grant-move): $(cat "$h/.ssh/spl-laptop-box-move.pub" 2>/dev/null || echo "not found")"
  [[ -n "$me" ]] || do_log "WARN no member user (SUDO_USER unset): the end-of-hours pop-up has no session; set LAPTOP_MEMBER and re-run"
}

# spl_laptop_install_mesh <dry> <tag> <checkout> <env>: with MESH=1, the mesh
# join as a pulling box (row A4), once, before the root plan writes the
# timers. Its exit 4 (the owner has not approved the box yet) passes through.
spl_laptop_install_mesh() {
  [[ "${MESH:-0}" == 1 ]] || return 0
  local rc
  MESH_ROLE=box MESH_CMD=join MESH_HOSTNAME="$2" MESH_CHECKOUT="$3" MESH_ENV="$4" DRY_RUN="$1" ${LAPTOP_MESH_CMD:-do_spl_box_mesh_join}
  rc=$?
  (( rc == 0 || rc == 4 )) && return $rc
  do_log "FATAL the mesh join failed (exit $rc): re-run the same line, it is idempotent"
  return 1
}

# spl_laptop_install_ask_lines: the LAPTOP_ASK* lines of laptop-box.env, one
# space-separated word each (exit 2 on a bad value).
spl_laptop_install_ask_lines() {
  local a="${LAPTOP_ASK:-wui}" ch="${LAPTOP_ASK_CHANNEL:-}" fr="${LAPTOP_ASK_FROM:-}" h="${LAPTOP_ASK_HUM:-}"
  [[ "$a" =~ ^(wui|dsk)$ ]] || { do_log "FATAL LAPTOP_ASK must be wui or dsk, got '$a'"; return 2; }
  [[ -z "$ch$fr" || "$ch$fr" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL LAPTOP_ASK_CHANNEL / LAPTOP_ASK_FROM must be single words"; return 2; }
  [[ -z "$h" || "$h" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL LAPTOP_ASK_HUM must be HUM-<n>, got '$h'"; return 2; }
  echo "LAPTOP_ASK=$a LAPTOP_ASK_CHANNEL=$ch LAPTOP_ASK_FROM=$fr LAPTOP_ASK_HUM=$h"
}

# spl_laptop_install_args_ok <tag> <hours> <tenant> <env> <max>: the one-liner's
# values, each refused with the reason (exit 2).
spl_laptop_install_args_ok() {
  spl_laptop_box_tag_ok "$1" || { do_log "FATAL BOX_TAG must be a box tag (^[a-z0-9][a-z0-9-]{0,31}\$), got '$1'"; return 2; }
  spl_laptop_hours_parse "$2" >/dev/null || { do_log "FATAL HOURS must be \"<days> <HH:MM>-<HH:MM>\" with start before end, e.g. \"Mon-Fri 09:00-17:00\", got '$2'"; return 2; }
  [[ "$3" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL TENANT_ID must be a workspace slug, got '$3'"; return 2; }
  [[ "$4" =~ ^(dev|prd)$ ]] || { do_log "FATAL LAPTOP_ENV must be dev or prd, got '$4'"; return 2; }
  [[ "$5" =~ ^[1-9][0-9]?$ ]] || { do_log "FATAL AGENT_MAX must be 1..99, got '$5'"; return 2; }
}

# spl_laptop_install_services <user> <checkout> <env> <tenant>: as the agents'
# user, the desk reconcile cron (its sidecar; no prd probe login on a laptop)
# and the cross-box spawn receiver cron.
spl_laptop_install_services() {
  local u="$1" co="$2" env="$3" ten="$4" rc
  local -a as=(sudo -u "$u" -H)
  [[ -z "${LAPTOP_AS_USER:-}" ]] || read -ra as <<<"$LAPTOP_AS_USER"
  "${as[@]}" env ENV="$env" TENANT_ID="$ten" DESK_CRON_PROBE=0 DRY_RUN=0 CT="${LAPTOP_CRONTAB:-crontab}" \
    bash -c "$(spl_laptop_services_path_sh)${LAPTOP_SERVICES_CMD:-cd '$co/csi-spl-orc' && ./run -a do_spl_desk_install_service && ./run -a do_spl_spawn_remote_install_cron}"
  rc=$?
  (( rc == 0 )) || { do_log "FATAL the fleet services as $u failed (exit $rc): re-run the same line, it is idempotent"; return 1; }
}

# spl_laptop_services_path_sh: the shell head of the services step (W1, R7
# a-736). install.sh puts yq and go under the agents' user's tools dir only:
# that dir goes on PATH for the step, and into the head of its crontab (PATH
# and DESK_CRON_PATH_EXTRA, which desk-reconcile-cron.sh puts first), since a
# cron job reads no profile. Single-quoted: the user's shell expands $HOME.
spl_laptop_services_path_sh() {
  # shellcheck disable=SC2016
  printf '%s' 't="$HOME/.local/share/spool-agent/tools"; export PATH="$HOME/.local/bin:$t/bin:$t/go/bin:$PATH"; ' \
    '{ printf "PATH=%s\nDESK_CRON_PATH_EXTRA=%s\n" "$PATH" "$t/bin:$t/go/bin"; $CT -l 2>/dev/null | grep -vE "^(PATH|DESK_CRON_PATH_EXTRA)="; } | $CT - || exit 1; '
}

# spl_laptop_install_as_user <user> <checkout> <hub> <env> <tenant> <tag>
#   <spool root> <token>: spool-install as the agent user. The token goes in a
# 0600 file of that user, read and removed by the first line of its shell.
spl_laptop_install_as_user() {
  local u="$1" co="$2" hub="$3" env="$4" ten="$5" tag="$6" sr="$7" tok="$8" tf rc
  local sh="${LAPTOP_INSTALL_SH:-$co/csi-spl-orc/src/bash/features/spool-install/install.sh}"
  local -a as=(sudo -u "$u" -H)
  [[ -z "${LAPTOP_AS_USER:-}" ]] || read -ra as <<<"$LAPTOP_AS_USER"
  tf="$(umask 077 && mktemp)" || return 1
  printf '%s' "$tok" >"$tf"
  chown "$u" "$tf" 2>/dev/null || true
  "${as[@]}" env SPOOL_HUB_URL="$hub" SPOOL_ROOT="$sr" SPOOL_AGENT_USER="$u" TOKEN_FILE="$tf" \
    bash -c 'SPOOL_JOIN_TOKEN="$(cat "$TOKEN_FILE")"; rm -f "$TOKEN_FILE"; export SPOOL_JOIN_TOKEN; exec bash "$@"' \
    _ "$sh" --cli claude --fleet --env "$env" --tenant "$ten" --box "$tag"
  rc=$?
  rm -f "$tf"
  (( rc == 0 )) || { do_log "FATAL spool-install as $u failed (exit $rc): re-run the same line, it is idempotent"; return 1; }
}
