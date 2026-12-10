#!/bin/bash
#------------------------------------------------------------------------------
# @description Bound the fleet's own cron logs (disk hygiene round row 01,
# @description SPL-2233). Writes two root-owned files: /etc/logrotate.d/csi-spl
# @description rotates the agent user's .cache/csi-spl/tmp-scratch-sweep.log and
# @description the owner's desk-reconcile/cron-prd.out and
# @description box-disk-sweep/box-disk-sweep.log under <SPL_VAR_ORG_DIR>/csi-spl once they
# @description pass 50M (copytruncate: the cron `>>` writers keep their fd; 7
# @description compressed copies; `su` to the user that owns each dir, which
# @description logrotate needs for a dir a non-root user controls), and
# @description /etc/tmpfiles.d/csi-spl.conf ages out the dated
# @description csi-spl-orc.<date>.log files after 14 days (logrotate cannot:
# @description `minage` counts from its own state, not the file's mtime, and
# @description removed a 1-day-old log in a planted test). Users come from cnf
# @description env.steps."060-gcp-vm-satellite".box_owner_user / box_agent_user,
# @description else $USER. Dry run unless DRY_RUN=0: prints each file it would
# @description write, its diff against the box and `logrotate -d` on it. The
# @description real write needs root.
# @description SPL-7633: the same file also rotates the box's /var/log/auth.log
# @description (every fleet `sudo -u` logs pam session lines there, ~0.5 GB a
# @description day): daily or past 200M, compress, delaycompress, 7 copies, the
# @description distro's rsyslog-rotate HUP. The distro's /etc/logrotate.d/rsyslog
# @description names auth.log too, and logrotate refuses a log named twice; the
# @description stanza carries `ignoreduplicates` and csi-spl sorts before rsyslog,
# @description so the rsyslog entry is skipped with no error and the distro file
# @description stays untouched. Auth logging itself stays on. `logrotate -d` checks
# @description the rendered file together with the box's rsyslog file, and a
# @description config it rejects is never written.
# @description SPL-7641: where /mnt/data exists, /etc/tmpfiles.d/csi-spl.conf
# @description also ages out /mnt/data/tmp entries (files and subdirectories)
# @description older than FLEET_LOGROTATE_DATA_TMP_AGE_D days (default 3) using
# @description tmpfiles.d's default abcmABM age-by (sparing freshly extracted
# @description tar/npm/corepack scratch that carries old archive mtimes).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param FLEET_LOGROTATE_ROOT (optional) - prefix for the two /etc files (tests), default none
# @param FLEET_LOGROTATE_OWNER_USER (optional) - default cnf box_owner_user, else $USER
# @param FLEET_LOGROTATE_AGENT_USER (optional) - default cnf box_agent_user, else $USER
# @param FLEET_LOGROTATE_AGENT_HOME (optional) - default the agent user's passwd home
# @param FLEET_LOGROTATE_VAR_DIR (optional) - default <SPL_VAR_ORG_DIR> (<var>/<org>, spl_run_paths); refused when neither is known
# @param FLEET_LOGROTATE_MAXSIZE (optional) - default 50M
# @param FLEET_LOGROTATE_MAX_AGE_D (optional) - dated log age in days, default 14
# @param FLEET_LOGROTATE_BIN (optional) - default logrotate on PATH, else /usr/sbin/logrotate
# @param FLEET_LOGROTATE_AUTH_LOG (optional) - the auth log to rotate, default /var/log/auth.log
# @param FLEET_LOGROTATE_AUTH_MAXSIZE (optional) - rotate the auth log past this size, default 200M
# @param FLEET_LOGROTATE_AUTH_POSTROTATE (optional) - default /usr/lib/rsyslog/rsyslog-rotate
# @param FLEET_LOGROTATE_DATA_DIR (optional) - data mount whose tmp/ subdir is aged out when it exists, default <FLEET_LOGROTATE_ROOT>/mnt/data (/mnt/data on a real box)
# @param FLEET_LOGROTATE_DATA_TMP_AGE_D (optional) - /mnt/data/tmp entry age in days, default 3
# @example ./run -a do_fleet_logrotate_install
# @example sudo DRY_RUN=0 ./run -a do_fleet_logrotate_install
#------------------------------------------------------------------------------
do_fleet_logrotate_install() {
  local dry="${DRY_RUN:-1}" root="${FLEET_LOGROTATE_ROOT:-}"
  local lr_conf="$root/etc/logrotate.d/csi-spl" tf_conf="$root/etc/tmpfiles.d/csi-spl.conf"
  local tmp rc=0
  _fleet_logrotate_resolve || return 1
  if [[ "$dry" == "0" && -z "$root" && "$(id -u)" != "0" ]]; then
    do_log "ERROR DRY_RUN=0 writes /etc: run it as root (sudo DRY_RUN=0 ./run -a do_fleet_logrotate_install)"
    return 1
  fi
  tmp=$(mktemp -d) || return 1
  _fleet_logrotate_render >"$tmp/csi-spl"
  _fleet_tmpfiles_render >"$tmp/csi-spl.conf"
  if ! _fleet_logrotate_debug "$tmp" "$root/etc/logrotate.d/rsyslog"; then
    do_log "ERROR logrotate -d rejects the rendered config: nothing written"
    rm -rf "$tmp"
    return 1
  fi
  _fleet_logrotate_put "$dry" "$tmp/csi-spl" "$lr_conf" || rc=1
  _fleet_logrotate_put "$dry" "$tmp/csi-spl.conf" "$tf_conf" || rc=1
  rm -rf "$tmp"
  return "$rc"
}

# _fleet_logrotate_cnf <key>: one env.steps."060-gcp-vm-satellite" value from
# the <ENV> (default prd) cnf, or nothing.
_fleet_logrotate_cnf() {
  local proj="${PROJ_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}" oa cnf
  oa="$(basename "$proj")"; oa="${oa%-utl}"
  cnf="${FLEET_LOGROTATE_CNF:-$proj/../$oa-cnf/$oa/${ENV:-prd}.env.yaml}"
  [[ -r "$cnf" ]] && command -v yq >/dev/null 2>&1 || return 0
  yq -r ".env.steps.\"060-gcp-vm-satellite\".$1 // \"\"" "$cnf" 2>/dev/null
}

# _fleet_logrotate_resolve: set FL_OWNER/FL_OWNER_GRP/FL_AGENT/FL_AGENT_GRP/
# FL_AGENT_HOME/FL_VAR/FL_MAX/FL_AGE, failing fast on an unknown user or an
# underivable var dir.
_fleet_logrotate_resolve() {
  FL_OWNER="${FLEET_LOGROTATE_OWNER_USER:-$(_fleet_logrotate_cnf box_owner_user)}"
  FL_AGENT="${FLEET_LOGROTATE_AGENT_USER:-$(_fleet_logrotate_cnf box_agent_user)}"
  FL_OWNER="${FL_OWNER:-$USER}"; FL_AGENT="${FL_AGENT:-$USER}"
  FL_OWNER_GRP=$(id -gn "$FL_OWNER" 2>/dev/null) || { do_log "ERROR no OS user $FL_OWNER (owner) on this box"; return 1; }
  FL_AGENT_GRP=$(id -gn "$FL_AGENT" 2>/dev/null) || { do_log "ERROR no OS user $FL_AGENT (agent) on this box"; return 1; }
  FL_AGENT_HOME="${FLEET_LOGROTATE_AGENT_HOME:-$(getent passwd "$FL_AGENT" | cut -d: -f6)}"
  [[ -n "$FL_AGENT_HOME" ]] || { do_log "ERROR no home for $FL_AGENT"; return 1; }
  FL_VAR="${FLEET_LOGROTATE_VAR_DIR:-}"
  if [[ -z "$FL_VAR" ]]; then
    declare -F spl_run_paths >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh"
    spl_run_paths && FL_VAR="${SPL_VAR_ORG_DIR:-}"
    [[ -n "$FL_VAR" ]] || { do_log "ERROR cannot derive the var dir (no tree for spl_run_paths): set FLEET_LOGROTATE_VAR_DIR"; return 1; }
  fi
  FL_MAX="${FLEET_LOGROTATE_MAXSIZE:-50M}"
  FL_AGE="${FLEET_LOGROTATE_MAX_AGE_D:-14}"
  FL_AUTH="${FLEET_LOGROTATE_AUTH_LOG:-/var/log/auth.log}"
  FL_AUTH_MAX="${FLEET_LOGROTATE_AUTH_MAXSIZE:-200M}"
  FL_AUTH_POST="${FLEET_LOGROTATE_AUTH_POSTROTATE:-/usr/lib/rsyslog/rsyslog-rotate}"
  FL_DATA_DIR="${FLEET_LOGROTATE_DATA_DIR:-${FLEET_LOGROTATE_ROOT:-}/mnt/data}"
  FL_DATA_TMP_AGE="${FLEET_LOGROTATE_DATA_TMP_AGE_D:-3}"
  [[ "$FL_DATA_TMP_AGE" =~ ^[1-9][0-9]*$ ]] || { do_log "ERROR FLEET_LOGROTATE_DATA_TMP_AGE_D must be a positive whole number of days, got '$FL_DATA_TMP_AGE'"; return 1; }
}

# _fleet_logrotate_stanza <su-user> <su-group> <path>...: one rotation block.
_fleet_logrotate_stanza() {
  local u=$1 g=$2
  shift 2
  printf '%s {\n' "$*"
  printf '    %s\n' "su $u $g" weekly "maxsize $FL_MAX" "rotate 7" copytruncate compress missingok notifempty
  printf '}\n'
}

_fleet_logrotate_render() {
  printf '%s\n' "# csi-spl fleet cron logs: rotate past $FL_MAX, keep 7 compressed copies." \
    "# Written by csi-spl-utl ./run -a do_fleet_logrotate_install; change it there."
  _fleet_logrotate_stanza "$FL_AGENT" "$FL_AGENT_GRP" "$FL_AGENT_HOME/.cache/csi-spl/tmp-scratch-sweep.log"
  _fleet_logrotate_stanza "$FL_OWNER" "$FL_OWNER_GRP" \
    "$FL_VAR/csi-spl/desk-reconcile/cron-prd.out" "$FL_VAR/csi-spl/box-disk-sweep/box-disk-sweep.log"
  _fleet_logrotate_auth_stanza
}

# The box's auth log (SPL-7633), as root like the distro's rsyslog stanza.
# `ignoreduplicates` makes logrotate skip the later rsyslog entry for the
# same file instead of refusing it; it only works because this file sorts
# before /etc/logrotate.d/rsyslog. No `create` line: the global one in
# logrotate.conf recreates it with the old mode and owner (root:adm 0640).
_fleet_logrotate_auth_stanza() {
  printf '%s\n' "# The box's auth log: daily or past $FL_AUTH_MAX, 7 compressed copies (SPL-7633)." \
    "# It takes the file from the distro's rsyslog stanza (ignoreduplicates; csi-spl sorts first)."
  printf '%s {\n' "$FL_AUTH"
  printf '    %s\n' ignoreduplicates daily "maxsize $FL_AUTH_MAX" "rotate 7" compress delaycompress missingok notifempty postrotate
  printf '        %s\n' "$FL_AUTH_POST"
  printf '    %s\n' endscript
  printf '}\n'
}

# The dir holds only csi-spl-orc.<date>.log; `e` ages every file in it by mtime.
# SPL-7641: when /mnt/data exists, also age out /mnt/data/tmp entries (files
# and subdirectories) older than FL_DATA_TMP_AGE days using tmpfiles.d's
# default abcmABM age-by (never mM alone: tar/npm/corepack preserve old
# archive mtimes on freshly extracted scratch).
_fleet_tmpfiles_render() {
  printf '%s\n' "# csi-spl-orc dated logs: remove after $FL_AGE days (file mtime)." \
    "# Written by csi-spl-utl ./run -a do_fleet_logrotate_install; change it there." \
    "e $FL_VAR/csi-spl-desk-cron/csi-spl-orc/dat/log/bash - - - m:${FL_AGE}d"
  if [[ -n "$FL_DATA_DIR" && -d "$FL_DATA_DIR" ]]; then
    printf '%s\n' "# Scratch under $FL_DATA_DIR/tmp: remove entries older than $FL_DATA_TMP_AGE days (default abcmABM age-by, SPL-7641)." \
      "e $FL_DATA_DIR/tmp - - - ${FL_DATA_TMP_AGE}d"
  fi
}

# _fleet_logrotate_debug <dir> <rsyslog conf>: `logrotate -d` on the rendered
# file, read as the box's /etc/logrotate.d is (csi-spl, then the distro's
# rsyslog file when there is one), so a duplicate auth.log entry shows as an
# error here. A throwaway state file: the box's state is never read or
# written. Only root may switch to another user, so a non-root run checks a
# copy without the `su` lines and says so.
_fleet_logrotate_debug() {
  local bin="${FLEET_LOGROTATE_BIN:-$(command -v logrotate || echo /usr/sbin/logrotate)}" out rc what=
  [[ -x "$bin" ]] || { do_log "WARN no logrotate binary ($bin): config not checked"; return 0; }
  mkdir -p "$1/d" || return 1
  if [[ "$(id -u)" != "0" ]]; then
    what=" (su lines left out: not root)"
    grep -v '^    su ' "$1/csi-spl" >"$1/d/csi-spl"
  else
    cp "$1/csi-spl" "$1/d/csi-spl"
  fi
  if [[ -r "$2" ]]; then cp "$2" "$1/d/rsyslog" && what="$what (with $2)"; fi
  out=$("$bin" -d -s "$1/state" "$1/d" 2>&1); rc=$?
  printf '%s\n' "$out" | grep -E '^(error|rotating pattern|considering log|  log )|duplicate' | sed 's/^/  logrotate -d: /'
  do_log "INFO logrotate -d on the rendered config$what: rc=$rc"
  return "$rc"
}

# _fleet_logrotate_put <dry> <new> <target>: show the file and its diff
# against the box; on DRY_RUN=0 write it 0644 (root:root when root).
_fleet_logrotate_put() {
  local dry=$1 new=$2 dst=$3 cur=/dev/null
  [[ -f "$dst" ]] && cur="$dst"
  if cmp -s "$new" "$cur"; then
    do_log "INFO $dst unchanged"
    return 0
  fi
  do_log "INFO $([[ "$dry" == "0" ]] && echo WRITE || echo PLAN) $dst:"
  sed 's/^/  | /' "$new"
  diff -u --label "$dst (on box)" --label "$dst (new)" "$cur" "$new" | sed 's/^/  /'
  [[ "$dry" == "0" ]] || return 0
  mkdir -p "$(dirname "$dst")" || return 1
  if [[ "$(id -u)" == "0" ]]; then install -o root -g root -m 0644 "$new" "$dst"; else install -m 0644 "$new" "$dst"; fi
}
