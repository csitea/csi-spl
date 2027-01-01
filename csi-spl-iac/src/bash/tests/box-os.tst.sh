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
#          9. H4 (SPL-7329): the groups + fstab kinds on a fake /etc/group,
#             /etc/passwd, /etc/fstab and /proc/mounts: dry run changes
#             nothing; the fstab file alone is refused while a member lacks
#             spool-agents, and while a workspace or CI runner user is in it;
#             an apply naming fstab first still runs the group first; the gid
#             is the box's, the other fstab lines stay; drift reads the live
#             options; the seat check's hidepid probe passes after it
#         10. W1 (R7 of 5697ddec2): a member that joins in the run but whose
#             running process lacks the gid stops the remount (the group is
#             written, the fstab line is not); a process in another pid
#             namespace, (sd-pam) and a setuid sudo (effective root) are
#             left out; an unreadable namespace
#             refuses; after the session restarts, the fstab file applies
#
#         11. SPL-8055: the hang-restart files. The watchdog drop-in is n/a
#             without /dev/watchdog0 (apply and drift, nothing written), and
#             with it an older drop-in is DRIFT, backed up and replaced; a
#             `-key` sysctl the kernel lacks is n/a, a plain one is missing;
#             every sysctl file sets exactly the keys it checks
#
#         12. SPL-7885: the hub units: n/a on a pc that does not name
#             BOX_OS_HUB_TENANT, silent on a satellite; named: missing, applied,
#             ok, drift. The two scripts on a fake spool: one hub-run each
#
#          CONTROLS: case 7 must go red when one byte of an installed file
#          changes, when a sysctl is reset and when a token is unset (drift
#          caught); cases 1 and 3 go red against an apply that ignores
#          DRY_RUN or BOX_OS_FILES; case 9 goes red without the member gate,
#          the forbidden gate, the groups-first order or the live check, and
#          case 10 without the process census (red
#          runs in the landing commit body).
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
# yq: the cnf's env.box.workspace_user_prefix (the forbidden-member prefix)
cat >"$tmp/stub/yq" <<'STUB'
#!/usr/bin/env bash
[[ "$2" == *workspace_user_prefix* ]] && printf '%s\n' "${STUB_WS_PREFIX-ws-}"
exit 0
STUB
chmod +x "$tmp/stub/dpkg-query" "$tmp/stub/logrotate" "$tmp/stub/yq"
: >"$tmp/cnf.yaml"
export PATH="$tmp/stub:$PATH" PROJ_PATH="$IAC_DIR" SPOOL_BOX_ENV="$tmp/box.env" BOX_OS_CNF="$tmp/cnf.yaml"
export BOX_OS_DESK_USER=desk-user-x BOX_OS_DESK_HOME=/home-x/desk-user-x
export BOX_OS_BOX_USER=box-user-x BOX_OS_AGENT_USER=agent-user-x
unset BOX_OS_HUB_TENANT BOX_OS_HUB_SKIP BOX_OS_REPO_DIR
unset BOX_OS_FILES DRY_RUN BOX_OS_DIR AGENT_ID
printf 'BOX_CLASS=pc\n' >"$SPOOL_BOX_ENV"

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
newroot() { R="$tmp/root-$1"; rm -rf "$R"; mkdir -p "$R"; export BOX_OS_ROOT="$R"; }
nfiles() { find "$1" -type f | wc -l; }
HARD=/etc/sysctl.d/60-spl-hardening.conf
# h4seed: a fake /etc/group (spool-agents gid 977 holds only the box user),
# /etc/passwd, /etc/fstab and a /proc/mounts without hidepid
h4seed() {
  mkdir -p "$R/etc" "$R/proc"
  printf 'root:x:0:\nspool-agents:x:977:box-user-x\npolkitd:x:966:\n' >"$R/etc/group"
  printf '%s\n' 'root:x:0:0::/root:/bin/sh' 'box-user-x:x:1500:1500::/h:/bin/sh' \
    'agent-user-x:x:1501:1501::/h:/bin/sh' 'polkitd:x:966:966::/:/bin/false' \
    'ws-acme:x:1600:1600::/h:/bin/sh' 'ghrunner:x:1700:1700::/h:/bin/sh' >"$R/etc/passwd"
  printf 'UUID=r / ext4 defaults 0 1\nproc /proc proc defaults 0 0\n' >"$R/etc/fstab"
  printf 'sysfs /sys sysfs rw 0 0\nproc /proc proc rw,nosuid,nodev,noexec,relatime 0 0\n' >"$R/proc/mounts"
}
# hangseed: a watchdog device and the kernel's defaults of the hang switches
hangseed() {
  local k
  mkdir -p "$R/dev" "$R/proc/sys/kernel"; : >"$R/dev/watchdog0"
  for k in panic softlockup_panic hardlockup_panic panic_on_oops hung_task_panic hung_task_check_interval_secs; do echo 0 >"$R/proc/sys/kernel/$k"; done
  echo 10 >"$R/proc/sys/kernel/watchdog_thresh"; echo 120 >"$R/proc/sys/kernel/hung_task_timeout_secs"
}
# hanglive: the live values after the hang files' `sysctl -p`
hanglive() {
  local f k v
  for f in sysctl-hang-restart.conf sysctl-hung-task.conf; do
    while read -r k _ v; do echo "$v" >"$R/proc/sys/${k//.//}"; done < <(grep -v '^#' "$IAC_DIR/cnf/box-os/$f")
  done
}
rootsum() { find "$R" -type f -exec md5sum {} + | sort | md5sum; }
FST=fstab-proc-hidepid.conf GRP=group-spool-agents.tsv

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
h4seed; hangseed
sum0="$(find "$R" -type f -exec md5sum {} + | sort | md5sum)"
out="$(STUB_PKGS=unattended-upgrades do_box_os_drift 2>&1)"; rc=$?
expect "7 bare box rc 3" '[[ $rc == 3 ]]'
expect "7 missing file + drift sysctl + drift mode lines" '[[ "$out" == *"missing file $HARD"* && "$out" == *"drift sysctl kernel.yama.ptrace_scope want=2 have=0"* && "$out" == *"drift mode /var/tmp/csi-spl-gate-slots want=2770"* && "$out" == *"ok sysctl fs.suid_dumpable"* ]]'
expect "7 n/a for an absent if-pkg" '[[ "$out" == *"n/a file /etc/systemd/coredump.conf.d/60-spl-nocore.conf"* ]]'
expect "7 drift is read-only" '[[ "$(find "$R" -type f -exec md5sum {} + | sort | md5sum)" == "$sum0" ]]'
all="$(box_os_files | tr '\n' ',')"
STUB_PKGS="unattended-upgrades systemd-coredump" DRY_RUN=0 BOX_OS_FILES="${all%,}" do_box_os_apply >/dev/null 2>&1; rc=$?
expect "7 apply of every pc file rc 0" '[[ $rc == 0 ]]'
echo 2 >"$R/proc/sys/kernel/yama/ptrace_scope"; echo 10 >"$R/proc/sys/vm/swappiness"; hanglive
printf 'proc /proc proc rw,nosuid,nodev,noexec,relatime,hidepid=invisible,gid=977 0 0\n' >"$R/proc/mounts"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"; rc=$?
expect "7 baseline box: rc 0, every line ok" '[[ $rc == 0 && -z "$(grep -v -E "^(ok |n/a file hub-)" <<<"$out")" ]]'
expect "7 no token value printed" '[[ "$out" != *desk-user-x* && "$out" != *box-user-x* && "$out" != *agent-user-x* && "$out" == *"spl-pre-push"* ]]'
printf '# x\n' >>"$R$HARD"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"; rc=$?
expect "7 CONTROL one changed byte -> drift, rc 3" '[[ $rc == 3 && "$out" == *"drift file $HARD (sysctl-hardening.conf): content"* ]]'
echo 0 >"$R/proc/sys/kernel/yama/ptrace_scope"
out="$(STUB_PKGS="unattended-upgrades systemd-coredump" do_box_os_drift 2>&1)"
expect "7 CONTROL reset sysctl -> drift" '[[ "$out" == *"drift sysctl kernel.yama.ptrace_scope want=2 have=0"* ]]'
out="$(env -u BOX_OS_DESK_HOME STUB_PKGS=unattended-upgrades bash -c "source '$TEST_DIR/../run/box-os-drift.func.sh'; do_box_os_drift" 2>&1)"; rc=$?
expect "7 CONTROL unset token -> missing token, rc 3" '[[ $rc == 3 && "$out" == *"missing token BOX_OS_DESK_HOME (logrotate-pre-push.conf)"* ]]'

# 9. H4: groups first, then the /proc mount line
newroot 9; h4seed
sum0="$(rootsum)"
out="$(BOX_OS_FILES=$FST,$GRP do_box_os_apply 2>&1)"; rc=$?
expect "9 dry run rc 0, nothing changed" '[[ $rc == 0 && "$(rootsum)" == "$sum0" ]]'
expect "9 dry run shows the member to add, the fstab line and the remount with the box gid" '[[ "$out" == *"MISSING spool-agents member \${BOX_OS_AGENT_USER}"* && "$out" == *"+ baseline: proc /proc proc defaults,nosuid,nodev,noexec,hidepid=invisible,gid=977 0 0"* && "$out" == *"would run: mount -o remount,hidepid=invisible,gid=977 /proc"* ]]'
expect "9 dry run lists the groups file before the fstab file" '[[ "${out%%"== $FST"*}" == *"== $GRP"* ]]'
out="$(DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "9 CONTROL fstab alone while a member lacks the group: rc 3, nothing written" '[[ $rc == 3 && "$out" == *"not in it (apply $GRP first)"* && "$(rootsum)" == "$sum0" ]]'
sed -i 's/^spool-agents:x:977:.*/spool-agents:x:977:box-user-x,agent-user-x,polkitd,ws-acme/' "$R/etc/group"; sum1="$(rootsum)"
out="$(DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "9 CONTROL a workspace user in the group: rc 3, nothing written" '[[ $rc == 3 && "$out" == *"forbidden members: 1"* && "$out" != *ws-acme* && "$(rootsum)" == "$sum1" ]]'
out="$(DRY_RUN=0 BOX_OS_FILES=$GRP do_box_os_apply 2>&1)"; rc=$?
expect "9 CONTROL the groups file is refused too" '[[ $rc == 3 && "$(rootsum)" == "$sum1" ]]'
sed -i 's/,ws-acme$/,ghrunner/' "$R/etc/group"
out="$(DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "9 CONTROL the CI runner user in the group: rc 3" '[[ $rc == 3 && "$out" == *"forbidden members: 1"* ]]'
sed -i 's/,ghrunner$//' "$R/etc/group"; sum1="$(rootsum)"
out="$(STUB_WS_PREFIX='' DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "9 CONTROL an unresolved workspace prefix refuses, nothing written" '[[ $rc == 3 && "$out" == *"forbidden members: unresolved"* && "$(rootsum)" == "$sum1" ]]'
h4seed
out="$(DRY_RUN=0 BOX_OS_FILES=$FST,$GRP do_box_os_apply 2>&1)"; rc=$?
expect "9 apply naming fstab first: rc 0" '[[ $rc == 0 ]]'
expect "9 CONTROL the group is applied before the fstab line" '[[ "${out%%"applied: /etc/fstab"*}" == *"applied: \${BOX_OS_AGENT_USER} joined spool-agents"* ]]'
expect "9 members added, polkitd too" 'grep -qx "spool-agents:x:977:box-user-x,agent-user-x,polkitd" "$R/etc/group"'
expect "9 the /proc line set, the other fstab lines kept" '[[ "$(cat "$R/etc/fstab")" == "UUID=r / ext4 defaults 0 1"$'"'"'\n'"'"'"proc /proc proc defaults,nosuid,nodev,noexec,hidepid=invisible,gid=977 0 0" ]]'
expect "9 backups + two journal lines" '[[ -f "$(ls -d "$R"/var/lib/csi-spl/box-os/backup/*/etc/fstab | head -n1)" && $(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv") == 2 ]]'
expect "9 after-commands skipped on a fake root" '[[ "$out" == *"after skipped (fake root): systemctl try-restart polkit.service"* && "$out" == *"after skipped (fake root): mount -o remount,hidepid=invisible,gid=977 /proc"* ]]'
out="$(BOX_OS_FILES=$GRP,$FST do_box_os_drift 2>&1)"; rc=$?
expect "9 CONTROL drift: fstab ok but the live mount lacks hidepid, rc 3" '[[ $rc == 3 && "$out" == *"ok fstab /proc ($FST)"* && "$out" == *"drift mount /proc want=nosuid,nodev,noexec,hidepid=invisible,gid=977 have=rw,nosuid,nodev,noexec,relatime ($FST)"* ]]'
printf 'proc /proc proc rw,nosuid,nodev,noexec,relatime,gid=977,hidepid=2 0 0\n' >"$R/proc/mounts"
out="$(do_box_os_drift 2>&1)"
expect "9 drift after the remount: group + fstab + mount ok (hidepid=2 = invisible)" '[[ -z "$(grep -E "spool-agents|/proc" <<<"$out" | grep -v -E "^(ok|n/a) ")" && "$out" == *"ok mount /proc"* && "$out" == *"ok group spool-agents member polkitd"* && "$out" != *agent-user-x* ]]'
jl="$(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv")"
out="$(DRY_RUN=0 BOX_OS_FILES=$FST,$GRP do_box_os_apply 2>&1)"; rc=$?
expect "9 second apply: rc 0, nothing new" '[[ $rc == 0 && $(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv") == "$jl" && "$out" != *applied* && "$out" != *"would run"* ]]'
sed -i 's/,polkitd$//' "$R/etc/group"
out="$(do_box_os_drift 2>&1)"; rc=$?
expect "9 CONTROL a member dropped -> drift, rc 3" '[[ $rc == 3 && "$out" == *"missing group spool-agents member polkitd ($GRP)"* ]]'
sed -i '/^proc /d' "$R/etc/fstab"
out="$(do_box_os_drift 2>&1)"
expect "9 CONTROL the fstab line removed -> missing fstab" '[[ "$out" == *"missing fstab /proc ($FST)"* ]]'
# shellcheck disable=SC1091
if source "$IAC_DIR/../csi-spl-orc/src/bash/run/spl-box-seat-check.func.sh" 2>/dev/null; then
  out="$(spl_bsc_probe "$R" 0 2>/dev/null)"
  expect "9 the seat check's hidepid probe passes after the apply" '[[ "$out" == *"check=hidepid verdict=pass"* ]]'
  printf 'proc /proc proc rw,nosuid,relatime 0 0\n' >"$R/proc/mounts"
  out="$(spl_bsc_probe "$R" 0 2>/dev/null)"
  expect "9 CONTROL the seat check fails without it" '[[ "$out" == *"check=hidepid verdict=fail"* ]]'
else bad "9 cannot source the seat check"; fi

# 10. W1: the members' running processes carry the gid before the remount
newroot 10; h4seed
HNS='pid:[4026531836]'
# fakeproc <pid> <uid> <groups> <pid ns link> <name>
fakeproc() {
  mkdir -p "$R/proc/$1/ns"; ln -sfn "$4" "$R/proc/$1/ns/pid"
  printf 'Name:\t%s\nUid:\t%s\t%s\t%s\t%s\nGid:\t%s\t%s\t%s\t%s\nGroups:\t%s \n' "$5" "$2" "$2" "$2" "$2" "$2" "$2" "$2" "$2" "$3" >"$R/proc/$1/status"
}
fakeproc 1 0 "" "$HNS" systemd
fakeproc 200 1500 "977 1500" "$HNS" tmux
fakeproc 201 1501 "1501" "$HNS" claude
fakeproc 202 1500 "1500" 'pid:[4026532999]' sh
fakeproc 203 1501 "1501" "$HNS" '(sd-pam)'
# a sudo of the agent user: real uid 1501, effective root (sees all anyway)
fakeproc 204 1501 "0" "$HNS" sudo; sed -i 's/^Uid:.*/Uid:\t1501\t0\t0\t0/' "$R/proc/204/status"
out="$(DRY_RUN=0 BOX_OS_FILES=$GRP,$FST do_box_os_apply 2>&1)"; rc=$?
expect "10 CONTROL a member joined in this run, its process lacks the gid: rc 3, census out=1" '[[ $rc == 3 && "$out" == *"census in=1 out=1 unknown=0"* ]]'
expect "10 the group is written, the fstab line and the remount are not" 'grep -q "^spool-agents:x:977:.*agent-user-x" "$R/etc/group" && grep -qx "proc /proc proc defaults 0 0" "$R/etc/fstab" && [[ "$out" != *"after skipped (fake root): mount"* ]]'
rm -f "$R/proc/201/ns/pid"
out="$(DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "10 CONTROL an unreadable pid namespace refuses" '[[ $rc == 3 && "$out" == *"unknown=1"* ]] && grep -qx "proc /proc proc defaults 0 0" "$R/etc/fstab"'
fakeproc 201 1501 "977 1501" "$HNS" claude
out="$(DRY_RUN=0 BOX_OS_FILES=$FST do_box_os_apply 2>&1)"; rc=$?
expect "10 after the session restart the fstab file applies alone" '[[ $rc == 0 ]] && grep -qx "proc /proc proc defaults,nosuid,nodev,noexec,hidepid=invisible,gid=977 0 0" "$R/etc/fstab"'
expect "10 the fstab rewrite leaves no temp file" '[[ -z "$(find "$R/etc" -name "fstab.box-os.*")" ]]'

# 11. SPL-8055: a box that hangs restarts by itself
WD=systemd-watchdog.conf WDT=/etc/systemd/system.conf.d/60-spl-watchdog.conf HR=sysctl-hang-restart.conf
newroot 11; hangseed; rm "$R/dev/watchdog0"; sum0="$(rootsum)"
out="$(BOX_CLASS=satellite DRY_RUN=0 BOX_OS_FILES=$WD do_box_os_apply 2>&1)"; rc=$?
expect "11 no watchdog device: apply says n/a, rc 0, nothing written" '[[ $rc == 0 && "$out" == *"$WDT: n/a (no /dev/watchdog0 on this box)"* && "$(rootsum)" == "$sum0" ]]'
out="$(BOX_CLASS=satellite do_box_os_drift 2>&1)"
expect "11 no watchdog device: drift says n/a, not missing" '[[ "$out" == *"n/a file $WDT (no /dev/watchdog0 on this box)"* && "$out" != *"missing file $WDT"* ]]'
hangseed; mkdir -p "$R${WDT%/*}"; printf '[Manager]\nRuntimeWatchdogSec=30\n' >"$R$WDT"
out="$(BOX_OS_FILES=$WD do_box_os_apply 2>&1)"
expect "11 an older drop-in: DRIFT, both values, the reload" '[[ "$out" == *"$WDT: DRIFT"* && "$out" == *"-RuntimeWatchdogSec=30"* && "$out" == *"+RuntimeWatchdogSec=5min"* && "$out" == *"would run: systemctl daemon-reload"* ]]'
DRY_RUN=0 BOX_OS_FILES=$WD do_box_os_apply >/dev/null 2>&1; rc=$?
expect "11 applied, the older one backed up" '[[ $rc == 0 ]] && grep -qx "RuntimeWatchdogSec=5min" "$R$WDT" && grep -qx "RuntimeWatchdogSec=30" "$R"/var/lib/csi-spl/box-os/backup/*"$WDT"'
out="$(DRY_RUN=0 BOX_OS_FILES=$WD do_box_os_apply 2>&1)"
expect "11 a second run prints OK, writes nothing" '[[ "$out" == *"$WDT: OK"* && $(wc -l <"$R/var/lib/csi-spl/box-os/journal.tsv") == 1 ]]'
rm "$R/proc/sys/kernel/hardlockup_panic" "$R/proc/sys/kernel/softlockup_panic"
out="$(do_box_os_drift 2>&1)"
expect "11 an optional key the kernel lacks is n/a" '[[ "$out" == *"n/a sysctl kernel.hardlockup_panic want=1 have=absent"* ]]'
expect "11 CONTROL a plain key the kernel lacks is missing" '[[ "$out" == *"missing sysctl kernel.softlockup_panic want=1 have=absent"* ]]'
for f in "$IAC_DIR"/cnf/box-os/sysctl-*.conf; do
  expect "11 ${f##*/} sets exactly the keys it checks" '[[ "$(box_os_meta "$f" sysctl | sed "s/^-//")" == "$(grep -v "^#" "$f" | sed "s/ = /=/")" ]]'
done

# 12. SPL-7885: the hub units, only on a box that names its own workspace
newroot 12; HUB=hub-own.sh,hub-ws.sh,hub-own.service,hub-ws.service SD=/etc/systemd/system
drift12() { do_box_os_drift 2>&1 | grep -E 'hub-|HUB|REPO_DIR'; }
out="$(drift12)"
expect "12 not named on a pc: 4 n/a, no drift, no token asked" '[[ $(grep -c "^n/a file hub-.*(no BOX_OS_HUB_TENANT on this box)" <<<"$out") == 4 && $(wc -l <<<"$out") == 4 ]]'
DRY_RUN=0 BOX_OS_FILES=$HUB do_box_os_apply >/dev/null 2>&1; rc=$?
expect "12 not named: an apply writes nothing" '[[ $rc == 0 && $(nfiles "$R") == 0 ]]'
printf 'BOX_CLASS=pc\nBOX_OS_HUB_TENANT=w1\nBOX_OS_HUB_SKIP="skipme x2"\n' >"$SPOOL_BOX_ENV"
expect "12 a satellite never lists them, named or not" '[[ -z "$(BOX_CLASS=satellite drift12)" ]]'
expect "12 CONTROL an unset token is named" '[[ "$(drift12)" == *"missing token BOX_OS_REPO_DIR (hub-ws.service)"* ]]'
export BOX_OS_REPO_DIR=/repo-x
expect "12 named, not installed: 4 missing" '[[ $(drift12 | grep -c "^missing file") == 4 ]]'
out="$(DRY_RUN=0 BOX_OS_FILES=$HUB do_box_os_apply 2>&1)"; rc=$?
expect "12 applied, then 4 ok" '[[ $rc == 0 && $(drift12 | grep -c "^ok file") == 4 && "$out" == *"systemctl enable --now spool-w1-hub.service"* ]]'
expect "12 the units: agent user, own script, skip list" 'grep -qx "User=agent-user-x" "$R$SD/spool-w1-hub.service" && grep -qx "ExecStart=/usr/local/bin/spool-w1-hub" "$R$SD/spool-w1-hub.service" && grep -qx "Environment=\"WS_HUBS_SKIP=skipme x2\"" "$R$SD/spool-ws-hubs.service"'
# the scripts, on a fake spool that logs its workspace and pid, then stays up
H="$tmp/home" C="$tmp/home/.local/share/csi-spl/cloud/prd" LOG="$tmp/hubs.log"; mkdir -p "$H/.spool" "$H/bin" "$C/bin"; : >"$LOG"
mkfifo "$tmp/hold"; exec 8<>"$tmp/hold"; printf '#!/bin/bash\necho "$SPOOL_TENANT $$ $SPOOL_ROOT" >>"%s"\nread -r _ <"%s"\n' "$LOG" "$tmp/hold" >"$H/bin/spool"
chmod +x "$H/bin/spool"; cp "$H/bin/spool" "$C/bin/"
printf 'export SPOOL_HUB_URL=https://hub.example SPOOL_TENANT=w1 SPOOL_BOX_ID=box1 SPOOL_ROOT=${SR:-%s} PATH=%s:$PATH\n' "$tmp/spool" "$H/bin" >"$H/.spool/env"
for w in w1 w2 skipme nopin nokey; do mkdir -p "$C/desk/$w/box1/keys"; echo 1 | tee "$C/desk/$w/box1/pinned" >"$C/desk/$w/box1/keys/box-box1.key"; done
rm "$C/desk/nopin/box1/pinned" "$C/desk/nokey/box1/keys/box-box1.key"
hub() { HOME="$H" SPOOL_BOX_USER="$(id -un)" WS_HUBS_SKIP="skipme x2" WS_HUBS_ONCE=1 bash "$R/usr/local/bin/$1" 2>&1; }
logged() { for _ in {1..100}; do [[ $(wc -l <"$LOG") -ge $1 ]] && return 0; read -rt 0.1 _ <> <(:); done; return 1; }
hub spool-w1-hub >/dev/null & logged 1
expect "12 the own hub-run is up, its pid in hub-run.pid" '[[ "$(cat "$LOG")" == "w1 $(cat "$tmp/spool/.hub/hub-run.pid") $tmp/spool" ]]'
out="$(hub spool-w1-hub)"; rc=$?
expect "12 no second one while it is up" '[[ $rc == 1 && "$out" == *"not starting a second one"* ]]'
hub spool-ws-hubs >/dev/null; logged 2; hub spool-ws-hubs >/dev/null
expect "12 only the pinned desk with a key, once" '[[ "$(sed 1d "$LOG")" == "w2 $(cat "$C/desk/w2/box1/spool/.hub/hub-run.pid") $C/desk/w2/box1/spool" ]]'
# SPL-10354: a pid file names a live process that is not this desk's connection
w3="$C/desk/w3/box1" ownpid="$(cat "$tmp/spool/.hub/hub-run.pid")"
mkdir -p "$w3/keys" "$w3/spool/.hub"; echo 1 | tee "$w3/pinned" >"$w3/keys/box-box1.key"
env -i bash -c 'read -r _ <"$1"; :' _ "$tmp/hold" hub-run & noroot=$!
sleep 0 & dead=$!; wait "$dead"
for c in "$ownpid another desk's hub-run" "$noroot a hub-run that names no desk" "$$ no hub-run" "$dead a dead pid" "x no number" " an empty file"; do
  echo "${c%% *}" >"$w3/spool/.hub/hub-run.pid"; n=$(($(wc -l <"$LOG") + 1)); hub spool-ws-hubs >/dev/null; logged $n
  expect "12 pid file, ${c#* }: w3 is connected" '[[ $(wc -l <"$LOG") == "$n" && "$(tail -n 1 "$LOG")" == "w3 $(cat "$w3/spool/.hub/hub-run.pid") $w3/spool" ]]'
done
n=$(wc -l <"$LOG"); hub spool-ws-hubs >/dev/null; ln -s "$tmp/spool" "$tmp/link"
for r in "$tmp/spool/" "$tmp/link"; do
  out="$(SR="$r" hub spool-w1-hub)"; rc=$?
  expect "12 CONTROL the own live one, root spelled ${r#"$tmp"}: left alone" '[[ $rc == 1 && "$out" == *"(pid $ownpid)"* && $(wc -l <"$LOG") == "$n" ]] && kill -0 "$ownpid"'
done
mkdir -p "$tmp/spoo/.hub"; echo "$ownpid" >"$tmp/spoo/.hub/hub-run.pid"
SR="$tmp/spoo" hub spool-w1-hub >/dev/null & logged $((n + 1))
expect "12 own: the pid of a root that only begins alike: connected" '[[ "$(tail -n 1 "$LOG")" == "w1 $(cat "$tmp/spoo/.hub/hub-run.pid") $tmp/spoo" ]]'
printf '\n%.0s' {1..20} >&8; wait; rm "$H/.spool/env"
expect "12 both fail fast without the env file" '! hub spool-w1-hub >/dev/null && ! hub spool-ws-hubs >/dev/null'
echo "# x" >>"$R/usr/local/bin/spool-ws-hubs"
expect "12 CONTROL one changed byte is drift" '[[ "$(drift12)" == *"drift file /usr/local/bin/spool-ws-hubs (hub-ws.sh): content"* ]]'

# 8. no class
rm -f "$SPOOL_BOX_ENV"
do_box_os_apply >/dev/null 2>&1; rc1=$?
do_box_os_drift >/dev/null 2>&1; rc2=$?
expect "8 no BOX_CLASS rc 1" '[[ $rc1 == 1 && $rc2 == 1 ]]'

if [[ $fails -gt 0 ]]; then echo "box-os: $fails FAILED"; exit 1; fi
echo "box-os: all passed"
