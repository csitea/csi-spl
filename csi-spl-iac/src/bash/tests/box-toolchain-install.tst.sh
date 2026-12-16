#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 142 section 5.7 (SPL-8002) -- do_box_toolchain_install, the
#          box toolchain floor. Hermetic: no network, no root. curl, sudo,
#          apt-get, dpkg-query, getent and the spool send are stubs; the
#          release files are fixture tarballs whose sha256 a fixture cnf pins;
#          the prefix, the bin dir, the journal and the backup dir are temp
#          paths. Every stub appends to one call log.
#          1. check on a box below the floor (old node, old jq, no gawk):
#             BELOW, BELOW, MISSING, rc 3
#          2. the default (DRY_RUN unset): the plan names each pinned version,
#             gawk through do_box_pkg_install's simulation; nothing fetched,
#             installed, linked or journaled; the re-run line
#          3. DRY_RUN=0: each release fetched and its sha256 checked, the bin
#             links replaced (the old ones saved first in prev.tsv), gawk by
#             apt, journal intent + ok lines, AFTER: every tool OK, rc 0
#          4. idempotent: a second DRY_RUN=0 run fetches and installs nothing
#          5. a sha256 mismatch -> rc 7, nothing linked, no journal line
#          6. undo restores the saved link, removes the new ones, the
#             <tool>-<version> dirs it created and gawk; check is BELOW again; undo without a backup dir -> rc 1
#          7. DRY_RUN=0 without AGENT_ID -> refused, nothing fetched
#          9. (SPL-8160) a failed gawk prev.tsv save stops before any
#             install: rc 4, no apt-get, no journal line
#         10. (SPL-8160) a <tool>-<version> dir that was there before the
#             install gets no home row and survives undo
#         11. (SPL-8160) undo skips each unsafe home row (outside the prefix,
#             a subpath, a symlink, relative, .., empty) and deletes nothing
#          8. the real cnf: both arches pinned with a 64-hex sha256, each
#             version at or above its floor, the floors the brief names
#
#          CONTROLS: cases 1..3 must go red against a no-op action, and case
#          3/6 against a copy that saves the old links AFTER linking (the undo
#          would restore the new link), and case 11 against a copy whose home
#          guard always passes: a check that cannot fail proves nothing.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
RUN_DIR="$TEST_DIR/../run"
CNF="$TEST_DIR/../../../../csi-spl-cnf/csi-spl/all.env.yaml"
[[ -r "$RUN_DIR/box-toolchain-install.func.sh" && -r "$RUN_DIR/box-pkg-install.func.sh" ]] ||
  { echo "FAIL: cannot read box-toolchain-install.func.sh / box-pkg-install.func.sh"; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "FAIL: yq is needed (the cnf reader)"; exit 1; }
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CALLS="$tmp/calls" FIX="$tmp/fix"
mkdir -p "$tmp/stub" "$tmp/old" "$FIX/node-v99.0.0-linux-x64/bin"

# the release fixtures: a node tarball and a jq binary of version 99.0.0
for n in node npm npx corepack; do
  printf '#!/usr/bin/env bash\necho v99.0.0\n' > "$FIX/node-v99.0.0-linux-x64/bin/$n"
done
chmod +x "$FIX/node-v99.0.0-linux-x64/bin/"*
tar -cJf "$FIX/node-v99.0.0-linux-x64.tar.xz" -C "$FIX" node-v99.0.0-linux-x64
printf '#!/usr/bin/env bash\necho jq-99.0.0\n' > "$FIX/jq-linux-amd64"
node_sum=$(sha256sum "$FIX/node-v99.0.0-linux-x64.tar.xz" | cut -d ' ' -f 1)
jq_sum=$(sha256sum "$FIX/jq-linux-amd64" | cut -d ' ' -f 1)
# fixture_cnf <node sha256>: the toolchain block, release files on file:// urls
fixture_cnf() {
  cat > "$tmp/cnf.yaml" <<YAML
env:
  box:
    toolchain:
      node: {floor: 20.19.0, version: 99.0.0, url: "https://rel.example.com/v{version}/node-v{version}-linux-{arch}.tar.xz",
             assets: {x86_64: {arch: x64, sha256: $1}}}
      jq: {floor: 1.7.0, version: 99.0.0, url: "https://rel.example.com/jq-{version}/jq-linux-{arch}",
           assets: {x86_64: {arch: amd64, sha256: $jq_sum}}}
      gawk: {floor: 5.2.1, version: 5.2.1}
YAML
}

# the box below the floor: node 20.18.1, jq 1.6, no gawk. The host may have its
# own gawk (a CI runner does): one is always planted last on PATH, and the stub
# in old/ hides it (it answers like a missing command), so the cases read the
# same on every host
mkdir -p "$tmp/host"
printf '#!/usr/bin/env bash\necho "GNU Awk 5.2.1, API 3.2"\n' > "$tmp/host/gawk"
printf '#!/usr/bin/env bash\nexit 127\n' > "$tmp/old/gawk"
printf '#!/usr/bin/env bash\necho v20.18.1\n' > "$tmp/old/node"
printf '#!/usr/bin/env bash\necho jq-1.6\n' > "$tmp/old/jq"
cat > "$tmp/stub/curl" <<'STUB'
#!/usr/bin/env bash
out=""; prev=""
for a in "$@"; do [[ "$prev" == -o ]] && out="$a"; prev="$a"; done
echo "curl ${*: -1}" >>"$CALLS"
[[ -n "$out" ]] || exit 0
cp "$FIX/$(basename "${*: -1}")" "$out"
STUB
cat > "$tmp/stub/sudo" <<'STUB'
#!/usr/bin/env bash
exec "$@"
STUB
cat > "$tmp/stub/apt-get" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == -s ]]; then echo "sim ${*:3}" >>"$CALLS"; echo "Inst gawk (1:5.2.1-2 Debian:12.15/oldstable [amd64])"; exit 0; fi
echo "apt-get $*" >>"$CALLS"
case "$1 ${*: -1}" in
  "install gawk") printf '#!/usr/bin/env bash\necho "GNU Awk 5.2.1, API 3.2"\n' > "$STUB_DIR/gawk"; chmod +x "$STUB_DIR/gawk" ;;
  "remove gawk") rm -f "$STUB_DIR/gawk" ;;
esac
STUB
cat > "$tmp/stub/dpkg-query" <<'STUB'
#!/usr/bin/env bash
[[ -x "$STUB_DIR/gawk" ]] && printf 'install ok installed' || exit 1
STUB
cat > "$tmp/stub/getent" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat > "$tmp/send" <<'STUB'
#!/usr/bin/env bash
echo "send $*" >>"$CALLS"
STUB
chmod +x "$tmp/stub/"* "$tmp/old/"* "$tmp/host/"* "$tmp/send"
export STUB_DIR="$tmp/stub" TOOLCHAIN_ARCH=x86_64 TOOLCHAIN_CNF="$tmp/cnf.yaml"
export TOOLCHAIN_PREFIX="$tmp/prefix" TOOLCHAIN_BIN_DIR="$tmp/bin"
export BOX_PKG_JOURNAL="$tmp/var/journal.tsv" BOX_PKG_BACKUP_DIR="$tmp/backups"
export BOX_PKG_SEND="$tmp/send" BOX_PKG_BOX=box-a BOX_PKG_HUB_HOST=hub.example.com
export BOX_PKG_SERVICES='dns: systemd-resolved' SPOOL_TEST=1 SPOOL_ROOT="$tmp/spool"
export PATH="$tmp/stub:$tmp/bin:$tmp/old:$PATH:$tmp/host"
unset DRY_RUN AGENT_ID TOOLCHAIN_CMD TOOLCHAIN_TOOLS TOOLCHAIN_UNDO_DIR BOX_PKG_ISSUE

# reset_box: the box below the floor, the bin dir holding one old npm link
reset_box() {
  rm -rf "${tmp:?}/bin" "${tmp:?}/prefix" "${tmp:?}/var" "${tmp:?}/backups" "$tmp/stub/gawk"
  mkdir -p "$tmp/bin"
  ln -s ../lib/node_modules/npm/bin/npm-cli.js "$tmp/bin/npm"
  fixture_cnf "$node_sum"
}
# run_tc: one action run in a fresh shell; FUNC: a control copy
run_tc() {
  : >"$CALLS"
  # shellcheck disable=SC1090,SC1091  # the files under test
  ( source "$RUN_DIR/box-pkg-flag.func.sh"; source "$RUN_DIR/box-pkg-install.func.sh"
    source "${FUNC:-$RUN_DIR/box-toolchain-install.func.sh}"; do_box_toolchain_install ) 2>&1
}

# case_check: 1
case_check() {
  local out rc=0
  reset_box
  out=$(TOOLCHAIN_CMD=check run_tc) || rc=$?
  [[ "$rc" == 3 ]] && grep -qx 'BELOW node 20.18.1 floor 20.19.0' <<<"$out" &&
    grep -qx 'BELOW jq 1.6 floor 1.7.0' <<<"$out" && grep -qx 'MISSING gawk - floor 5.2.1' <<<"$out" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_dry: 2
case_dry() {
  local out rc=0
  reset_box
  out=$(run_tc) || rc=$?
  [[ "$rc" == 0 ]] || { echo "rc $rc: $out"; return 1; }
  grep -q '^would install node 99.0.0: .*sha256 '"$node_sum" <<<"$out" &&
    grep -q '^would install jq 99.0.0: ' <<<"$out" &&
    grep -q 'Inst gawk (1:5.2.1-2' <<<"$out" &&
    grep -qx "DRY_RUN=0 AGENT_ID='<id>' ./run -a do_box_toolchain_install" <<<"$out" &&
    ! grep -q '^curl\|^apt-get' "$CALLS" && [[ ! -e "$BOX_PKG_JOURNAL" && ! -e "$tmp/bin/node" ]] &&
    [[ "$(readlink "$tmp/bin/npm")" == ../lib/node_modules/npm/bin/npm-cli.js ]] ||
    { echo "rc $rc: $out"; return 1; }
}
# case_real: 3
case_real() {
  local out rc=0 bak
  reset_box
  out=$(DRY_RUN=0 AGENT_ID=c-t run_tc) || rc=$?
  [[ "$rc" == 0 ]] || { echo "rc $rc: $out"; return 1; }
  bak=$(find "$tmp/backups" -maxdepth 1 -name "*-c-t-toolchain" 2>/dev/null | sed -n 1p)
  [[ "$(grep -c '^curl https://rel.example.com/' "$CALLS")" == 2 ]] && grep -q '^apt-get install -y gawk' "$CALLS" &&
    [[ "$(readlink "$tmp/bin/node")" == "$tmp/prefix/node-99.0.0/bin/node" ]] &&
    [[ "$(readlink "$tmp/bin/jq")" == "$tmp/prefix/jq-99.0.0/bin/jq" ]] &&
    grep -qx $'npm\tlink\t../lib/node_modules/npm/bin/npm-cli.js' "$bak/prev.tsv" &&
    grep -qx $'node\tabsent\t' "$bak/prev.tsv" && grep -qx $'gawk\tapt\t0' "$bak/prev.tsv" &&
    [[ "$(cut -f 5,6 "$BOX_PKG_JOURNAL" | paste -sd ' ')" == \
      "toolchain-install	node=99.0.0 toolchain-install-ok	node=99.0.0 toolchain-install	jq=99.0.0 toolchain-install-ok	jq=99.0.0 install	gawk install-ok	gawk" ]] &&
    grep -qx 'OK node 99.0.0 floor 20.19.0' <<<"$(sed -n '/^AFTER:/,$p' <<<"$out")" &&
    grep -qx 'OK gawk 5.2.1 floor 5.2.1' <<<"$out" && echo "$bak" > "$tmp/bak" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_again: 4 (after 3)
case_again() {
  local out rc=0
  out=$(DRY_RUN=0 AGENT_ID=c-t run_tc) || rc=$?
  [[ "$rc" == 0 ]] && grep -qx 'NOTHING TO DO: every tool is at its floor' <<<"$out" && ! grep -q '^curl\|^apt-get' "$CALLS" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_mismatch: 5
case_mismatch() {
  local out rc=0
  reset_box
  fixture_cnf "$(printf '0%.0s' {1..64})"
  out=$(DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_TOOLS=node run_tc) || rc=$?
  [[ "$rc" == 7 && ! -e "$tmp/bin/node" && ! -s "$BOX_PKG_JOURNAL" ]] && grep -q 'sha256 of .* nothing installed' <<<"$out" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_gawk_save_fail: 9, a tee that cannot write prev.tsv
case_gawk_save_fail() {
  local out rc=0
  reset_box
  mkdir -p "$tmp/badtee"
  printf '#!/usr/bin/env bash\n[[ "${*: -1}" == */prev.tsv ]] && exit 1\nexec /usr/bin/tee "$@"\n' > "$tmp/badtee/tee"
  chmod +x "$tmp/badtee/tee"
  out=$(PATH="$tmp/badtee:$PATH" DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_TOOLS=gawk run_tc) || rc=$?
  [[ "$rc" == 4 && ! -e "$tmp/stub/gawk" && ! -s "$BOX_PKG_JOURNAL" ]] && ! grep -q '^apt-get\|^sim' "$CALLS" &&
    grep -q 'prev.tsv.*nothing installed' <<<"$out" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_home_kept: 10, the node home already there before the install
case_home_kept() {
  local out rc=0 bak
  reset_box
  mkdir -p "$tmp/prefix/node-99.0.0/keep"
  out=$(DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_TOOLS=node run_tc) || rc=$?
  bak=$(find "$tmp/backups" -maxdepth 1 -name "*-c-t-toolchain" 2>/dev/null | sed -n 1p)
  [[ "$rc" == 0 && -n "$bak" ]] && ! grep -q $'\thome\t' "$bak/prev.tsv" || { echo "rc $rc: $out"; return 1; }
  out=$(DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR="$bak" run_tc) || rc=$?
  [[ "$rc" == 0 && -d "$tmp/prefix/node-99.0.0/keep" && ! -e "$tmp/bin/node" ]] || { echo "rc $rc: $out"; return 1; }
}
# case_home_unsafe: 11, hand-made home rows undo must refuse
case_home_unsafe() {
  local out rc=0 d="$tmp/unsafe" p
  reset_box
  mkdir -p "$d" "$tmp/outside/node-data" "$tmp/prefix/node-1.0.0/sub" "$tmp/prefix/real"
  ln -s "$tmp/prefix/real" "$tmp/prefix/node-link"
  : >"$d/prev.tsv"
  for p in "$tmp/outside/node-data" "$tmp/prefix/node-1.0.0/sub" "$tmp/prefix/node-link" "$tmp/prefix/node-link/" \
    "$tmp/prefix/node-../real" "prefix/node-1.0.0" "$tmp/prefix/node-" ""; do
    printf 'node\thome\t%s\n' "$p" >>"$d/prev.tsv"
  done
  out=$(DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR="$d" run_tc) || rc=$?
  [[ "$rc" == 0 && -d "$tmp/outside/node-data" && -d "$tmp/prefix/node-1.0.0/sub" && -L "$tmp/prefix/node-link" ]] &&
    [[ -d "$tmp/prefix/real" && "$(grep -c '^skip home row' <<<"$out")" == 8 ]] && ! grep -q '^remove ' <<<"$out" ||
    { echo "rc $rc: $out"; return 1; }
}
# case_undo: 6 (after 3)
case_undo() {
  local out rc=0 bak
  bak=$(cat "$tmp/bak" 2>/dev/null) || { echo "no backup: case 3 did not pass"; return 1; }
  out=$(TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR="$bak" run_tc) || rc=$?
  [[ "$rc" == 0 && -L "$tmp/bin/node" ]] || { echo "undo dry run changed the box: $out"; return 1; }
  out=$(DRY_RUN=0 AGENT_ID=c-t TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR="$bak" run_tc) || rc=$?
  [[ "$rc" == 0 && ! -e "$tmp/bin/node" && ! -e "$tmp/bin/jq" && ! -e "$tmp/stub/gawk" ]] &&
    [[ -d "$tmp/prefix" && ! -e "$tmp/prefix/node-99.0.0" && ! -e "$tmp/prefix/jq-99.0.0" ]] &&
    [[ "$(readlink "$tmp/bin/npm")" == ../lib/node_modules/npm/bin/npm-cli.js ]] &&
    grep -q '^apt-get remove -y gawk' "$CALLS" && grep -q $'\ttoolchain-undo\t' "$BOX_PKG_JOURNAL" &&
    [[ "$(TOOLCHAIN_CMD=check run_tc | sed -n 1p)" == 'BELOW node 20.18.1 floor 20.19.0' ]] &&
    { out=$(TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR="$tmp/none" run_tc); [[ $? == 1 ]]; } ||
    { echo "rc $rc: $out"; return 1; }
}

if case_check; then pass "1: check below the floor -> BELOW, BELOW, MISSING, rc 3"; else fail "1: check"; fi
if case_dry; then pass "2: the default is a dry run: plan + pins, nothing fetched, linked or journaled"; else fail "2: dry run"; fi
if case_real; then pass "3: DRY_RUN=0 fetches, checks, saves the old links, links, journals, gawk by apt, AFTER OK"; else fail "3: real install"; fi
if case_again; then pass "4: at the floor a second run does nothing"; else fail "4: idempotent"; fi
if case_undo; then pass "6: undo restores the saved link, removes the new ones, the <tool>-<version> dirs and gawk; check BELOW again"; else fail "6: undo"; fi
if case_gawk_save_fail; then pass "9: a failed gawk prev.tsv save -> rc 4, no apt-get, no journal line"; else fail "9: gawk save fail"; fi
if case_home_kept; then pass "10: a <tool>-<version> dir there before the install gets no home row and survives undo"; else fail "10: home kept"; fi
if case_home_unsafe; then pass "11: undo skips 8 unsafe home rows and deletes nothing"; else fail "11: unsafe home rows"; fi
if case_mismatch; then pass "5: sha256 mismatch -> rc 7, nothing linked or journaled"; else fail "5: sha256 mismatch"; fi
reset_box
out=$(DRY_RUN=0 run_tc); rc=$?
if [[ "$rc" != 0 ]] && ! grep -q '^curl' "$CALLS" && [[ ! -e "$tmp/bin/node" ]]; then
  pass "7: DRY_RUN=0 without AGENT_ID is refused, nothing fetched"
else fail "7: no AGENT_ID (rc $rc): $out"; fi

# 8: the real cnf pins
ok8=1
for t in node jq; do
  for a in x86_64 aarch64; do
    s=$(yq -r ".env.box.toolchain.$t.assets.$a.sha256 // \"\"" "$CNF")
    [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "  $t $a sha256 '$s'"; ok8=0; }
  done
done
for t in node jq gawk; do
  f=$(yq -r ".env.box.toolchain.$t.floor // \"\"" "$CNF"); v=$(yq -r ".env.box.toolchain.$t.version // \"\"" "$CNF")
  [[ -n "$f" && -n "$v" && "$(printf '%s\n%s\n' "$v" "$f" | sort -V | sed -n 1p)" == "$f" ]] || { echo "  $t version '$v' < floor '$f'"; ok8=0; }
done
[[ "$(yq -r '.env.box.toolchain.node.floor' "$CNF")" == 20.19.0 && "$(yq -r '.env.box.toolchain.jq.floor' "$CNF")" == 1.7.0 ]] || ok8=0
if [[ "$ok8" == 1 ]]; then pass "8: the real cnf pins both arches, versions at or above the floors"; else fail "8: real cnf pins"; fi

# CONTROL 1: a no-op action -> cases 1..3 red
printf 'do_box_toolchain_install() { :; }\n' > "$tmp/noop.func.sh"
if FUNC="$tmp/noop.func.sh" case_check >/dev/null || FUNC="$tmp/noop.func.sh" case_dry >/dev/null ||
  FUNC="$tmp/noop.func.sh" case_real >/dev/null; then
  fail "control: a no-op action passed case 1, 2 or 3"
else pass "control: a no-op action turns cases 1..3 red"; fi
# CONTROL 2: the old links saved AFTER linking -> case 3 red
awk '/^  _btc_save "\$t" "\$2" "\$home" \|\|/ { held = $0; next }
  /^  _btc_place "\$t" "\$tmp\/\$t.dl" "\$home" \|\| rc=\$\?$/ { print; print held; next } { print }' \
  "$RUN_DIR/box-toolchain-install.func.sh" > "$tmp/late-save.func.sh"
if ! diff -q "$RUN_DIR/box-toolchain-install.func.sh" "$tmp/late-save.func.sh" >/dev/null &&
  ! FUNC="$tmp/late-save.func.sh" case_real >/dev/null; then
  pass "control: case 3 red with the old links saved after linking"
else fail "control: case 3 stayed green with the old links saved after linking"; fi

# CONTROL 3: a home guard that always passes -> case 11 red
sed 's/^  \[\[ "\$2" == "\$pre\/\$1-"\* \]\] || return 1$/  return 0/' \
  "$RUN_DIR/box-toolchain-install.func.sh" > "$tmp/open-guard.func.sh"
if ! diff -q "$RUN_DIR/box-toolchain-install.func.sh" "$tmp/open-guard.func.sh" >/dev/null &&
  ! FUNC="$tmp/open-guard.func.sh" case_home_unsafe >/dev/null; then
  pass "control: case 11 red with a home guard that always passes"
else fail "control: case 11 stayed green with a home guard that always passes"; fi

if (( fails )); then echo "box-toolchain-install: $fails FAILED"; exit 1; fi
echo "box-toolchain-install: all PASSED"
