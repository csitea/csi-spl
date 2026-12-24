#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the BOX_DEPLOY_PKGS=1 path of do_spl_box_deploy's prerequisites
# (specs/071 section 9, SPL-6238): box_deploy_prereqs calls the package
# installer only for install with BOX_DEPLOY_PKGS=1, box_deploy_install_pkgs
# picks the package manager and maps tool -> package names, and a missing
# spool root is provisioned. Nothing real is installed: sudo,
# do_provision_spool_root and the missing-tool measure are shell stubs, the
# package managers are empty scripts on a PATH that holds no real one.
#   a. install, DRY_RUN=1, crontab flock go missing, only apt-get:
#      one PLAN line "sudo apt-get install -y cron util-linux golang-go", no sudo
#   b. the same with only dnf: cronie util-linux golang; setsid + flock give
#      util-linux once
#   c. install, DRY_RUN=0: sudo gets "apt-get install -y ..." once, and the
#      tools are measured again after it (PREREQ tools ok)
#   d. no package manager on PATH: FATAL naming the tools, rc non-zero
#   e. check, and install without BOX_DEPLOY_PKGS=1, never call the installer
#   f. a missing spool root with BOX_DEPLOY_PKGS=1 install: DRY_RUN=1 prints
#      PLAN spool-root, DRY_RUN=0 calls do_provision_spool_root once
# RED CONTROLS: every case runs again on a mutant of spl-box-deploy.func.sh
# with the code path it tests broken (sourced over the real one), and must
# FAIL there; a mutant that changes no byte fails the test.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

LIB="$PROJ_ROOT/src/bash/run/spl-box-deploy.func.sh"
APP="$T/app"
git init -q -b master "$APP" && git -C "$APP" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
mkdir -p "$T/spool" "$T/state/dev"
printf 'K\n' >"$T/key.json"

# a PATH with every system tool but the package managers and sudo
mkdir -p "$T/sys"
for d in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
  for f in "$d"/*; do
    b="${f##*/}"
    case "$b" in apt-get|dnf|yum|apk|zypper|sudo) continue ;; esac
    [[ -x "$f" && ! -e "$T/sys/$b" ]] && ln -s "$f" "$T/sys/$b"
  done
done
# pm_dir <pm>...: only these package managers are on the PATH
pm_dir() { rm -rf "$T/pm"; mkdir -p "$T/pm"; local p; for p in "$@"; do printf '#!/bin/sh\nexit 0\n' >"$T/pm/$p"; chmod +x "$T/pm/$p"; done; }

STUBS='
[[ -n "${MUTANT:-}" ]] && source "$MUTANT"
box_deploy_missing_tools() { local t; for t in $1; do grep -qx "$t" "$T/missing" 2>/dev/null && printf "%s " "$t"; done; }
sudo() { echo "sudo $*" >>"$STUB_LOG"; [[ "${STUB_SUDO_NOOP:-0}" == 1 ]] || : >"$T/missing"; }
do_provision_spool_root() { echo "provision" >>"$STUB_LOG"; mkdir -p "$SPOOL_ROOT"; }
do_spl_cloud_cnf() { SPL_ORG_APP=csi-spl; SPL_CNF="$SPL_STATE_DIR/dev.env.yaml"; }
PATH="$T/pm:$T/sys"
box_deploy_prereqs "$CMD" "$DRY"
'
# pre <cmd> <dry> [VAR=value]...: box_deploy_prereqs with the stubs
pre() {
  local cmd="$1" dry="$2"; shift 2
  : >"$T/calls.log"
  SNIPPET="$STUBS" in_orc CMD="$cmd" DRY="$dry" APP_PATH="$APP" T="$T" SPOOL_TEST=1 SPOOL_ROOT="$T/spool" \
    BOX_DEPLOY_KEY="$T/key.json" USER=tester "$@" 2>&1
}
missing() { if [ "$#" -gt 0 ]; then printf '%s\n' "$@" >"$T/missing"; else : >"$T/missing"; fi; }
n_calls() { grep -c "^$1" "$T/calls.log" 2>/dev/null; }

# mutant <name> <sed expr>: a copy of the lib with one code path broken
mutant() {
  sed "$2" "$LIB" >"$T/mut-$1.sh"
  cmp -s "$LIB" "$T/mut-$1.sh" && fail "mutant $1 changed no byte: its red control would be vacuous"
  echo "$T/mut-$1.sh"
}

# check <label> <mutant-file> <case fn>: green on head, red on the mutant
check() {
  local label="$1" mut="$2" fn="$3"
  if MUT="" "$fn"; then pass "$label"; else fail "$label (head)"; fi
  if MUT="$mut" "$fn" 2>/dev/null; then fail "$label: red control PASSED on the mutant"; else pass "$label: red control fails on the mutant"; fi
}

case_a() {
  pm_dir apt-get; missing crontab flock go
  out="$(pre install 1 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab flock go" MUTANT="$MUT")"; rc=$?
  [ "$rc" -eq 0 ] && [ "$(grep -c '^PLAN tools:' <<<"$out")" = 1 ] \
    && grep -qx 'PLAN tools: sudo apt-get install -y cron util-linux golang-go' <<<"$out" \
    && [ "$(n_calls sudo)" = 0 ] || { echo "  a: rc $rc: $out" >&2; return 1; }
}
case_b() {
  pm_dir dnf; missing crontab setsid flock go
  out="$(pre install 1 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab setsid flock go" MUTANT="$MUT")"; rc=$?
  [ "$rc" -eq 0 ] && grep -qx 'PLAN tools: sudo dnf install -y cronie util-linux golang' <<<"$out" \
    && [ "$(n_calls sudo)" = 0 ] || { echo "  b: rc $rc: $out" >&2; return 1; }
}
case_c() {
  pm_dir apt-get; missing crontab flock go
  out="$(pre install 0 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab flock go" MUTANT="$MUT")"; rc=$?
  grep -qx 'DO tools: sudo apt-get install -y cron util-linux golang-go' <<<"$out" \
    && [ "$(n_calls sudo)" = 1 ] && grep -qx 'sudo apt-get install -y cron util-linux golang-go' "$T/calls.log" \
    && grep -qx 'PREREQ tools ok bash crontab flock go' <<<"$out" || { echo "  c: rc $rc: $out" >&2; return 1; }
}
case_c_recheck() {
  # the stub sudo installs nothing: the second measure must still name them
  pm_dir apt-get; missing crontab flock go
  out="$(pre install 0 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab flock go" STUB_SUDO_NOOP=1 MUTANT="$MUT")"; rc=$?
  [ "$rc" -ne 0 ] && grep -qx 'PREREQ tools missing crontab flock go (BOX_DEPLOY_PKGS=1 installs them)' <<<"$out" \
    || { echo "  c2: rc $rc: $out" >&2; return 1; }
}
case_d() {
  pm_dir; missing crontab flock
  out="$(pre install 1 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab flock" MUTANT="$MUT")"; rc=$?
  [ "$rc" -ne 0 ] && grep -q 'FATAL no package manager found (apt-get dnf yum apk zypper): install crontab flock by hand' <<<"$out" \
    && ! grep -q '^PLAN tools' <<<"$out" && [ "$(n_calls sudo)" = 0 ] || { echo "  d: rc $rc: $out" >&2; return 1; }
}
case_e() {
  pm_dir apt-get; missing crontab flock go
  local o1 o2 o3 r1 r3 s1 s3 o want='PREREQ tools missing crontab flock go (BOX_DEPLOY_PKGS=1 installs them)'
  o1="$(pre check 1 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash crontab flock go" MUTANT="$MUT")"; r1=$?; s1="$(n_calls sudo)"
  o2="$(pre install 1 BOX_DEPLOY_TOOLS="bash crontab flock go" MUTANT="$MUT")"
  o3="$(pre install 0 BOX_DEPLOY_TOOLS="bash crontab flock go" MUTANT="$MUT")"; r3=$?; s3="$(n_calls sudo)"
  for o in "$o1" "$o2" "$o3"; do
    grep -qx "$want" <<<"$o" && ! grep -q '^\(PLAN\|DO\) tools' <<<"$o" || { echo "  e: $o" >&2; return 1; }
  done
  [ "$r1" -eq 0 ] && [ "$r3" -ne 0 ] && [ "$s1" = 0 ] && [ "$s3" = 0 ] || { echo "  e: rc $r1/$r3 sudo $s1/$s3" >&2; return 1; }
}
case_f() {
  pm_dir apt-get; missing; rm -rf "$T/spool"
  local o1 o2 c1
  o1="$(pre install 1 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash" MUTANT="$MUT")"; c1="$(n_calls provision)"
  grep -qx 'PLAN spool-root: ./run -a do_provision_spool_root' <<<"$o1" && [ "$c1" = 0 ] && [ ! -d "$T/spool" ] \
    || { echo "  f dry: $o1" >&2; mkdir -p "$T/spool"; return 1; }
  o2="$(pre install 0 BOX_DEPLOY_PKGS=1 BOX_DEPLOY_TOOLS="bash" MUTANT="$MUT")"
  mkdir -p "$T/spool"
  [ "$(n_calls provision)" = 1 ] && grep -q "^PREREQ spool-root ok $T/spool " <<<"$o2" || { echo "  f: $o2" >&2; return 1; }
}
case_f_off() {
  # without BOX_DEPLOY_PKGS=1 the missing root is only named
  pm_dir apt-get; missing; rm -rf "$T/spool"
  local o rc=0
  o="$(pre install 0 BOX_DEPLOY_TOOLS="bash" MUTANT="$MUT")"
  [ "$(n_calls provision)" = 0 ] && ! grep -q 'PLAN spool-root' <<<"$o" \
    && grep -q "^PREREQ spool-root missing $T/spool " <<<"$o" || rc=1
  mkdir -p "$T/spool"; [ "$rc" = 0 ] || { echo "  f-off: $o" >&2; return 1; }
}

m_map="$(mutant map '/crontab:apt-get) t=cron ;;/d')"
m_dedup="$(mutant dedup 's/\[\[ " \$pkgs " == \*" \$t "\* \]\] || pkgs+=" \$t"/pkgs+=" $t"/')"
m_sudo="$(mutant sudo 's/^  sudo "\$pm" install -y \$pkgs ||/  sudo "$pm" install -y $pkgs; sudo "$pm" install -y $pkgs ||/')"
m_recheck="$(mutant recheck '/\[\[ "\$dry" == 0 \]\] && missing="\$(box_deploy_missing_tools/d')"
m_assume="$(mutant assume 's/\[\[ "\$dry" == 0 \]\] && missing="\$(box_deploy_missing_tools "\$tools")"/[[ "$dry" == 0 ]] \&\& missing=""/')"
m_nopm="$(mutant nopm '/\[\[ -n "\$pm" \]\] || { do_log "FATAL no package manager/d')"
m_gate="$(mutant gate 's/if \[\[ -n "\$missing" && "\${BOX_DEPLOY_PKGS:-0}" == 1 && "\$cmd" == install \]\]/if [[ -n "$missing" ]]/')"
m_root="$(mutant root 's/if \[\[ ! -d "\$root" && "\${BOX_DEPLOY_PKGS:-0}" == 1 && "\$cmd" == install \]\]/if false/')"
m_rootgate="$(mutant rootgate 's/if \[\[ ! -d "\$root" && "\${BOX_DEPLOY_PKGS:-0}" == 1 && "\$cmd" == install \]\]/if [[ ! -d "$root" ]]/')"

check "a. apt-get, DRY_RUN=1: one PLAN line cron util-linux golang-go, no sudo" "$m_map" case_a
check "b. dnf: cronie util-linux golang, setsid + flock give util-linux once" "$m_dedup" case_b
check "c. DRY_RUN=0: sudo apt-get install -y ... once, tools ok after" "$m_sudo" case_c
check "c. ...the tools are measured again after the install" "$m_recheck" case_c
check "c. ...and that measure is real: an install that adds nothing still names them" "$m_assume" case_c_recheck
check "d. no package manager: FATAL naming the tools, rc non-zero" "$m_nopm" case_d
check "e. check, and install without BOX_DEPLOY_PKGS=1, never call the installer" "$m_gate" case_e
check "f. missing spool root: PLAN on DRY_RUN=1, provision once on DRY_RUN=0" "$m_root" case_f
check "f. ...and without BOX_DEPLOY_PKGS=1 it is only named" "$m_rootgate" case_f_off

[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
