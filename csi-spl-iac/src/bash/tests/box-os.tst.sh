#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7323 (spec 071, the owner's H1) -- do_box_os_apply and
#          do_box_os_drift over the REAL baseline of cnf/box-os/. Hermetic: a
#          fake BOX_OS_ROOT (no real /etc read or written), stubbed dpkg-query
#          and logrotate, a temp box config.
#          1. dry run (the default): rc 0, prints MISSING + the diff + the
#             commands, and writes nothing under the root
#          2. DRY_RUN=0 without BOX_OS_FILES -> rc 3, nothing written
#          3. DRY_RUN=0 BOX_OS_FILES=<one file> writes ONLY that file (mode,
#             content, one journal line); the next dry run says OK and a
#             second apply writes nothing new (idempotent)
#          4. wrong box: a pc-only file on a satellite -> rc 3; with a good
#             file in the same list nothing at all is written (preflight)
#          5. a missing required package or a failing check -> rc 3, nothing
#             written; with the package the file is written
#          6. modes: the 0777 gate-slot dir -> dry run DRIFT, unchanged; the
#             apply sets 2770
#          7. drift: a bare root -> missing/drift lines, rc 3, read-only (root
#             checksum unchanged); after all pc files are applied and the
#             live sysctls set -> every line ok, rc 0; no box-local token
#             value is printed
#          8. no BOX_CLASS -> rc 1 for both actions
#
#          CONTROLS: case 7 must go red when one byte of an installed file
#          changes, when a sysctl is reset and when a token is unset (drift
#          caught); cases 1 and 3 go red against an apply that ignores
#          DRY_RUN or BOX_OS_FILES (red runs in the landing commit body).
#------------------------------------------------------------------------------
# shellcheck disable=SC2034  # rc, out, sum0, rc1, rc2 are read by expect's eval
set -uo pipefail
TEST_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IAC_DIR=$(cd "$TEST_DIR/../../.." && pwd)
# shellcheck disable=SC1091
source "$TEST_DIR/../run/box-os-apply.func.sh" || { echo "FAIL: cannot source box-os-apply.func.sh"; exit 1; }
# shellcheck disable=SC1091
source "$TEST_DIR/../run/box-os-drift.func.sh" || { echo "FAIL: cannot source box-os-drift.func.sh"; exit 1; }
fails=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/stub"
# dpkg-query: installed = the names in STUB_PKGS
cat >"$tmp/stub/dpkg-query" <<'STUB'
#!/usr/bin/env bash
for p in ${STUB_PKGS:-}; do [[ "$p" == "${*: -1}" ]] && { printf 'ii '; exit 0; }; done
exit 1
STUB
cat >"$tmp/stub/logrotate" <<'STUB'
#!/usr/bin/env bash
[[ "${STUB_LR_FAIL:-0}" == 1 ]] && { echo "error: bad config"; exit 1; }
exit 0
STUB
chmod +x "$tmp/stub/dpkg-query" "$tmp/stub/logrotate"
export PATH="$tmp/stub:$PATH" PROJ_PATH="$IAC_DIR" SPOOL_BOX_ENV="$tmp/box.env"
export BOX_OS_DESK_USER=desk-user-x BOX_OS_DESK_HOME=/home-x/desk-user-x
unset BOX_OS_FILES DRY_RUN BOX_OS_DIR AGENT_ID
printf 'BOX_CLASS=pc\n' >"$SPOOL_BOX_ENV"

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
newroot() { R="$tmp/root-$1"; rm -rf "$R"; mkdir -p "$R"; export BOX_OS_ROOT="$R"; }
nfiles() { find "$1" -type f | wc -l; }
HARD=/etc/sysctl.d/60-spl-hardening.conf

# 1. dry run
newroot 1
out="$(do_box_os_apply 2>&1)"; rc=$?
expect "1 dry run rc 0" '[[ $rc == 0 ]]'
expect "1 MISSING + diff + command shown" '[[ "$out" == *"sysctl-hardening.conf -> $HARD: MISSING"* && "$out" == *"+kernel.yama.ptrace_scope = 2"* && "$out" == *"would run: sysctl -p $HARD"* ]]'
expect "1 class reads the box config" '[[ "$out" == *"class pc"* ]]'
expect "1 nothing written" '[[ $(nfiles "$R") == 0 ]]'

# 2. apply needs the file list
out="$(DRY_RUN=0 do_box_os_apply 2>&1)"; rc=$?
expect "2 DRY_RUN=0 without BOX_OS_FILES rc 3" '[[ $rc == 3 && "$out" == *"needs BOX_OS_FILES"* ]]'
expect "2 nothing written" '[[ $(nfiles "$R") == 0 ]]'

# 3. one named file only, idempotent
out="$(DRY_RUN=0 BOX_OS_FILES=sysctl-hardening.conf do_box_os_apply 2>&1)"; rc=$?
expect "3 apply rc 0" '[[ $rc == 0 ]]'
expect "3 the named file is installed as the baseline" 'cmp -s "$IAC_DIR/cnf/box-os/sysctl-hardening.conf" "$R$HARD"'
expect "3 mode 644" '[[ $(stat -c %a "$R$HARD") == 644 ]]'
expect "3 nothing else under /etc" '[[ $(find "$R/etc" -type f | wc -l) == 1 ]]'
expect "3 one journal line" '[[ $(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv") == 1 ]]'
expect "3 after-command skipped on a fake root" '[[ "$out" == *"after skipped (fake root): sysctl -p"* ]]'
out="$(BOX_OS_FILES=sysctl-hardening.conf do_box_os_apply 2>&1)"
expect "3 second dry run says OK, no diff" '[[ "$out" == *"$HARD: OK"* && "$out" != *"would run"* ]]'
DRY_RUN=0 BOX_OS_FILES=sysctl-hardening.conf do_box_os_apply >/dev/null 2>&1
expect "3 second apply writes nothing new" '[[ $(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv") == 1 && ! -d "$R/var/lib/csi-spl/box-os/backup" ]]'

# 4. wrong box
newroot 4
out="$(BOX_CLASS=satellite DRY_RUN=0 BOX_OS_FILES=sysctl-vm.conf do_box_os_apply 2>&1)"; rc=$?
expect "4 pc-only file on a satellite rc 3" '[[ $rc == 3 && "$out" == *"REFUSED"* && "$out" == *"not satellite"* ]]'
out="$(BOX_CLASS=satellite DRY_RUN=0 BOX_OS_FILES=sysctl-hardening.conf,sysctl-vm.conf do_box_os_apply 2>&1)"; rc=$?
expect "4 mixed list rc 3, nothing written" '[[ $rc == 3 && $(nfiles "$R") == 0 ]]'
out="$(BOX_CLASS=satellite do_box_os_apply 2>&1)"
expect "4 dry run on a satellite skips the pc files" '[[ "$out" == *"sysctl-vm.conf: skip (not for class satellite)"* ]]'
out="$(DRY_RUN=0 BOX_OS_FILES=no-such.conf do_box_os_apply 2>&1)"; rc=$?
expect "4 unknown file rc 3" '[[ $rc == 3 ]]'

# 5. package and check gates
newroot 5
out="$(DRY_RUN=0 BOX_OS_FILES=apt-auto-upgrades.conf do_box_os_apply 2>&1)"; rc=$?
expect "5 missing package rc 3, nothing written" '[[ $rc == 3 && "$out" == *"BOX_PKG=unattended-upgrades"* && $(nfiles "$R") == 0 ]]'
STUB_PKGS=unattended-upgrades DRY_RUN=0 BOX_OS_FILES=apt-auto-upgrades.conf do_box_os_apply >/dev/null 2>&1; rc=$?
expect "5 with the package it is written" '[[ $rc == 0 && -f "$R/etc/apt/apt.conf.d/20auto-upgrades" ]]'
out="$(STUB_LR_FAIL=1 DRY_RUN=0 BOX_OS_FILES=logrotate-pre-push.conf do_box_os_apply 2>&1)"; rc=$?
expect "5 failing check rc 3, nothing written" '[[ $rc == 3 && ! -e "$R/etc/logrotate.d/spl-pre-push" ]]'
DRY_RUN=0 BOX_OS_FILES=logrotate-pre-push.conf do_box_os_apply >/dev/null 2>&1
expect "5 tokens rendered into the installed file" 'grep -q "^/home-x/desk-user-x/.cache/csi-spl/pre-push.log {" "$R/etc/logrotate.d/spl-pre-push" && grep -q "su desk-user-x desk-user-x" "$R/etc/logrotate.d/spl-pre-push"'

# 6. modes
newroot 6
mkdir -p "$R/var/tmp/csi-spl-gate-slots"; chmod 0777 "$R/var/tmp/csi-spl-gate-slots"
out="$(BOX_OS_FILES=file-modes.tsv do_box_os_apply 2>&1)"
expect "6 dry run DRIFT, unchanged" '[[ "$out" == *"DRIFT /var/tmp/csi-spl-gate-slots"* && "$out" == *"would run: chmod 2770"* && $(stat -c %a "$R/var/tmp/csi-spl-gate-slots") == 777 ]]'
DRY_RUN=0 BOX_OS_FILES=file-modes.tsv do_box_os_apply >/dev/null 2>&1; rc=$?
expect "6 apply sets 2770" '[[ $rc == 0 && $(stat -c %a "$R/var/tmp/csi-spl-gate-slots") == 2770 ]]'
out="$(BOX_OS_FILES=file-modes.tsv do_box_os_apply 2>&1)"
expect "6 then OK" '[[ "$out" == *"OK /var/tmp/csi-spl-gate-slots 2770"* ]]'

# 7. drift
newroot 7
mkdir -p "$R/proc/sys/kernel/yama" "$R/proc/sys/fs" "$R/proc/sys/vm" "$R/var/tmp/csi-spl-gate-slots"
echo 0 >"$R/proc/sys/kernel/yama/ptrace_scope"; echo 0 >"$R/proc/sys/fs/suid_dumpable"; echo 60 >"$R/proc/sys/vm/swappiness"
chmod 0777 "$R/var/tmp/csi-spl-gate-slots"
sum0="$(find "$R" -type f -exec md5sum {} + | sort | md5sum)"
out="$(STUB_PKGS=unattended-upgrades do_box_os_drift 2>&1)"; rc=$?
expect "7 bare box rc 3" '[[ $rc == 3 ]]'
expect "7 missing file + drift sysctl + drift mode lines" '[[ "$out" == *"missing file $HARD"* && "$out" == *"drift sysctl kernel.yama.ptrace_scope want=2 have=0"* && "$out" == *"drift mode /var/tmp/csi-spl-gate-slots want=2770"* && "$out" == *"ok sysctl fs.suid_dumpable"* ]]'
expect "7 n/a for an absent if-pkg" '[[ "$out" == *"n/a file /etc/systemd/coredump.conf.d/60-spl-nocore.conf"* ]]'
expect "7 drift is read-only" '[[ "$(find "$R" -type f -exec md5sum {} + | sort | md5sum)" == "$sum0" ]]'
all="$(box_os_files | tr '\n' ',')"
STUB_PKGS="unattended-upgrades systemd-coredump" DRY_RUN=0 BOX_OS_FILES="${all%,}" do_box_os_apply >/dev/null 2>&1; rc=$?
expect "7 apply of every pc file rc 0" '[[ $rc == 0 ]]'
echo 2 >"$R/proc/sys/kernel/yama/ptrace_scope"; echo 10 >"$R/proc/sys/vm/swappiness"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"; rc=$?
expect "7 baseline box: rc 0, every line ok" '[[ $rc == 0 && -z "$(grep -v -E "^ok " <<<"$out")" ]]'
expect "7 no token value printed" '[[ "$out" != *desk-user-x* && "$out" == *"spl-pre-push"* ]]'
printf '# x\n' >>"$R$HARD"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"; rc=$?
expect "7 CONTROL one changed byte -> drift, rc 3" '[[ $rc == 3 && "$out" == *"drift file $HARD (sysctl-hardening.conf): content"* ]]'
echo 0 >"$R/proc/sys/kernel/yama/ptrace_scope"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"
expect "7 CONTROL reset sysctl -> drift" '[[ "$out" == *"drift sysctl kernel.yama.ptrace_scope want=2 have=0"* ]]'
out="$(env -u BOX_OS_DESK_HOME STUB_PKGS=unattended-upgrades bash -c "source '$TEST_DIR/../run/box-os-drift.func.sh'; do_box_os_drift" 2>&1)"; rc=$?
expect "7 CONTROL unset token -> missing token, rc 3" '[[ $rc == 3 && "$out" == *"missing token BOX_OS_DESK_HOME (logrotate-pre-push.conf)"* ]]'

# 8. no class
rm -f "$SPOOL_BOX_ENV"
do_box_os_apply >/dev/null 2>&1; rc1=$?
do_box_os_drift >/dev/null 2>&1; rc2=$?
expect "8 no BOX_CLASS rc 1" '[[ $rc1 == 1 && $rc2 == 1 ]]'

if [[ $fails -gt 0 ]]; then echo "box-os: $fails FAILED"; exit 1; fi
echo "box-os: all passed"
