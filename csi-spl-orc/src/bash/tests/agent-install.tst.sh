#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the one-line agent installer csi-spl-wui/src/public/agent-install.sh
# (SPL-7293, spec 037; served as /agent-install.sh on the workspace host), on
# a sandbox HOME, a file:// source repo, a file:// Go release list and stub
# go / spool / claude / sudo; nothing reaches the network or the real HOME.
#   0. --help is rc 0; an unknown option and a malformed join token are rc 2
#   1. no git on PATH and no passwordless sudo: rc 3, one line naming git and
#      its package line, nothing installed (CONTROL: with git, the same run
#      gets past the check)
#   2. --dry-run on an empty HOME: the table shows go missing with the
#      go.mod version, PLAN lines, and the HOME stays empty
#   3. a real run with no Go: Go is installed under the HOME from the
#      release list with its sha256 checked, the source is cloned, spool is
#      built, ~/.spool/env and the mailbox are written, the seat is pending
#   4. the second run changes nothing and says so
#   5. a Go archive whose sha256 differs from the list: rc 6, no Go installed
#   6. --join seats the box with the token in the env (never argv), starts
#      hub-run once, adds the claude MCP server once; a re-run keeps all three
#   7. a new commit upstream with no new tag: the re-run changes nothing (the
#      clone is pinned to the newest stable-* tag, never the trunk); a new
#      stable-* tag: the re-run updates the clone and rebuilds; --ref master
#      builds the trunk (opt-in)
#   8. a too-old Go on PATH: the row says too-old, the installer installs one
#   9. a source with no stable-* tag: rc 4, it names --ref; a plain http hub
#      other than localhost: rc 2
#  10. SPL-7851: --join seats the box DEDICATED to its workspace (a workspace
#      whose box_join switch is on refuses a shared box, box_mode_shared):
#      the claim ~/.spool/ws/claim names the token's workspace; a machine
#      with its own claim (SPL_WS_BASE, or the system claim file) keeps it
#  11. SPL-7851: hub-run comes back after a reboot. With a systemd user
#      session: a user unit spool-hub-run.service runs it (enable --now), no
#      nohup copy; a re-run finds it active and keeps it
#  12. SPL-7851: no systemd user session: a crontab @reboot line, written
#      once; with neither, one NOTE says to run the line again after a restart
#  13. SPL-7851: no tmux and no passwordless sudo (a stock desktop) does not
#      stop the run: nothing on this path uses tmux; its row says optional
#      (CONTROL: a missing git still stops, case 1)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$TEST_DIR/../../../../csi-spl-wui/src/public/agent-install.sh"
PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS $*"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
has() { grep -qF -- "$2" <<<"$1" && pass "$3" || { fail "$3"; printf '%s\n' "$1" | sed 's/^/    | /'; }; }
hasnt() { grep -qF -- "$2" <<<"$1" && { fail "$3"; printf '%s\n' "$1" | sed 's/^/    | /'; } || pass "$3"; }

T=$(mktemp -d)
PIDS=()
cleanup() {
  local p
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  rm -rf "$T"
}
trap cleanup EXIT

OS=linux; [ "$(uname -s)" = Darwin ] && OS=darwin
ARCH=amd64; case "$(uname -m)" in aarch64|arm64) ARCH=arm64 ;; esac
# newlog <case>: the stubs of the runs that follow write to that case's own log
# (SPL-9451). A case leaves its nohup'd `spool hub-run` stub running, and on a
# loaded box that stub wrote its line after the next case had emptied the one
# shared log: case 11 then read case 10's hub-run as its own.
newlog() { export STUB_LOG="$T/stub.$1.log"; : >"$STUB_LOG"; }
newlog 0

# --- the tool box: every command the installer runs, but no go -------------
TOOLS="$T/tools"; mkdir -p "$TOOLS"
for c in bash sh curl git tar tmux sed awk grep sort head tail tr cut cat mkdir rm mv cp ln \
  printf hostname uname id dirname readlink env nohup sleep kill mktemp sha256sum shasum gzip \
  ls chmod basename date wc touch; do
  # the system's own binaries, never a guard shim earlier on this PATH
  p=$(PATH=/usr/local/bin:/usr/bin:/bin command -v "$c" 2>/dev/null) && ln -s "$p" "$TOOLS/$c"
done
# git's helpers (git-remote-*, upload-pack) are found from its exec path, not PATH
STUBS="$T/stubs"; mkdir -p "$STUBS"
cat >"$STUBS/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"; exit 1
EOF
cat >"$STUBS/claude" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "--version ") echo "9.9.9 (stub)" ;;
  "mcp get") [ -f "$HOME/.stub-mcp" ] ;;
  "mcp add") echo "claude $*" >>"$STUB_LOG"; touch "$HOME/.stub-mcp" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$STUBS/sudo" "$STUBS/claude"

# --- a Go toolchain archive and its release list ---------------------------
# goroot <dir> <version>: a GOROOT whose bin/go builds a stub spool
goroot() {
  mkdir -p "$1/bin"
  echo "go$2" >"$1/VERSION"
  cat >"$1/bin/go" <<EOF
#!/usr/bin/env bash
[ "\$1" = version ] && { echo "go version go$2 $OS/$ARCH"; exit 0; }
[ "\$1" = build ] && [ "\$2" = -o ] || exit 2
echo "go build \$(pwd)" >>"\$STUB_LOG"
cat >"\$3" <<'SPOOL'
#!/usr/bin/env bash
case "\$1" in
  keygen) echo "ed25519:STUBPUB" ;;
  join) echo "spool join \$* env-join=\${SPOOL_JOIN_TOKEN:-none} tenant=\$SPOOL_TENANT" >>"\$STUB_LOG"
        echo "claim base=\${SPL_WS_BASE:-unset} names=\$(cat "\${SPL_WS_BASE:-/nonexistent}/claim" 2>/dev/null || echo none)" >>"\$STUB_LOG"; echo "seated" ;;
  hub-pin) echo "spool hub-pin \$*" >>"\$STUB_LOG" ;;
  hub-run) echo "spool hub-run" >>"\$STUB_LOG"; exec sleep 300 ;;
esac
SPOOL
chmod +x "\$3"
EOF
  chmod +x "$1/bin/go"
}
GOFX="$T/gofx"; mkdir -p "$GOFX/dl" "$GOFX/build"
goroot "$GOFX/build/go" 1.99.2
GOFILE="go1.99.2.$OS-$ARCH.tar.gz"
tar -czf "$GOFX/dl/$GOFILE" -C "$GOFX/build" go
GOSHA=$(sha256sum "$GOFX/dl/$GOFILE" 2>/dev/null | awk '{print $1}')
[ -n "$GOSHA" ] || GOSHA=$(shasum -a 256 "$GOFX/dl/$GOFILE" | awk '{print $1}')
golist() {
  cat <<EOF
[
 {
  "version": "go1.99.2",
  "stable": true,
  "files": [
   {
    "filename": "go1.99.2.src.tar.gz", "os": "", "arch": "", "version": "go1.99.2",
    "sha256": "$(printf '0%.0s' {1..64})", "size": 1, "kind": "source"
   },
   {
    "filename": "$GOFILE",
    "os": "$OS",
    "arch": "$ARCH",
    "version": "go1.99.2",
    "sha256": "$1",
    "size": 1,
    "kind": "archive"
   }
  ]
 }
]
EOF
}
golist "$GOSHA" >"$GOFX/list.json"
golist "$(printf 'f%.0s' {1..64})" >"$GOFX/bad.json"

# --- the source repo ---------------------------------------------------------
REPO="$T/repo"; MOD="$REPO/csi-spl-api/src/go/spool-hub-api"
mkdir -p "$MOD/cmd/spool"
printf 'module example.com/spool-hub-api\n\ngo 1.99.1\n' >"$MOD/go.mod"
echo 'package main' >"$MOD/cmd/spool/main.go"
git -C "$REPO" init -q -b master
git -C "$REPO" -c user.name=t -c user.email=t@example.com add -A
git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -qm one
git -C "$REPO" tag stable-2026-01-01
TAG1=stable-2026-01-01

# run <home> [args...]: the installer on the tool box + stubs, as a pipe would run it
run() {
  local h="$1"; shift
  env -i HOME="$h" PATH="$STUBS:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
    SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
    SPOOL_AGENT_INSTALL_GO_JSON="${GO_JSON:-file://$GOFX/list.json}" \
    SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" SPOOL_AGENT_INSTALL_CLAUDE_URL="file://$T/none" \
    SPOOL_AGENT_INSTALL_WS_CLAIM="${WS_CLAIM_FIX:-$T/nosys/claim}" ${SPL_WS_BASE_FIX:+SPL_WS_BASE="$SPL_WS_BASE_FIX"} \
    bash -s -- "$@" <"$SCRIPT" 2>&1
}

echo "--- 0. options"
out=$(run "$T/h0" --help); rc=$?
[ "$rc" = 0 ] && pass "0 --help rc 0" || fail "0 --help rc $rc"
has "$out" "--join <token>" "0 --help names --join"
out=$(run "$T/h0" --bogus); rc=$?
[ "$rc" = 2 ] && pass "0 unknown option rc 2" || fail "0 unknown option rc $rc: $out"
out=$(run "$T/h0" --join nope --cli none); rc=$?
[ "$rc" = 2 ] && pass "0 malformed token rc 2" || fail "0 malformed token rc $rc: $out"
has "$out" "spj1.<workspace>.<secret>" "0 malformed token names the form"

echo "--- 1. a missing git and no passwordless sudo stop the run"
NOGIT="$T/nogit"; cp -a "$TOOLS" "$NOGIT"; rm -f "$NOGIT/git"
out=$(env -i HOME="$T/h1" PATH="$STUBS:$NOGIT" STUB_LOG="$STUB_LOG" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  bash -s -- --cli none <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 3 ] && pass "1 rc 3" || fail "1 rc $rc"
has "$out" "git      missing" "1 the table says git missing"
has "$out" "FATAL missing git: install it, then run this again:" "1 one line says what to install"
[ ! -e "$T/h1/.spool" ] && pass "1 nothing installed" || fail "1 $T/h1/.spool exists"
out=$(GO_JSON='' run "$T/h1c" --dry-run --cli none); rc=$?
[ "$rc" = 0 ] && pass "1 CONTROL: with git the same run gets past the check" || fail "1 CONTROL rc $rc: $out"

echo "--- 2. --dry-run on an empty HOME"
mkdir -p "$T/h2"
out=$(run "$T/h2" --dry-run --cli none --hub https://hub.example.com --join spj1.acme.fixture); rc=$?
[ "$rc" = 0 ] && pass "2 rc 0" || fail "2 rc $rc"
has "$out" "TOOL     STATUS    VERSION" "2 one table"
has "$out" "go       missing" "2 go missing"
has "$out" "PLAN clone file://$REPO ($TAG1)" "2 plans the clone of the newest stable-* tag"
has "$out" "PLAN download the newest stable Go" "2 plans the Go download"
has "$out" "PLAN seat box" "2 plans the seat"
has "$out" "Dry run: nothing changed." "2 says nothing changed"
[ -z "$(ls -A "$T/h2")" ] && pass "2 HOME untouched" || fail "2 HOME has $(ls -A "$T/h2" | tr '\n' ' ')"

echo "--- 3. a real run with no Go"
out=$(run "$T/h3" --cli none --box box-test); rc=$?
[ "$rc" = 0 ] && pass "3 rc 0" || fail "3 rc $rc"
has "$out" "go       missing   - (needs >= the go.mod line, read after the clone" "3 go missing, its need read after the clone"
has "$out" "DONE installed Go 1.99.2 into $T/h3/.local/share/spool/go (sha256 $GOSHA checked)" "3 Go installed, sha256 checked"
has "$out" "DONE cloned file://$REPO ($TAG1)" "3 cloned the newest stable-* tag"
has "$out" "DONE built spool from" "3 built"
[ -x "$T/h3/.local/bin/spool" ] && pass "3 spool is in ~/.local/bin" || fail "3 no spool"
grep -qx "export SPOOL_BOX_ID='box-test'" "$T/h3/.spool/env" 2>/dev/null && pass "3 env written" || fail "3 env: $(cat "$T/h3/.spool/env" 2>&1)"
[ -d "$T/h3/.spool/root/c-001" ] && pass "3 mailbox made" || fail "3 no mailbox"
has "$out" "SEAT pending" "3 seat pending without a hub and a token"
has "$out" "1. seat the box: run the same line again" "3 the next step is the seat"
hasnt "$out" "press Add to #lobby" "3 no Add-to-#lobby step before the seat"

echo "--- 4. the second run changes nothing"
out=$(run "$T/h3" --cli none); rc=$?
[ "$rc" = 0 ] && pass "4 rc 0" || fail "4 rc $rc"
has "$out" "go       present   1.99.2 (needs >= 1.99.1)" "4 go present, version from go.mod"
has "$out" "Nothing changed: this machine is already installed and current." "4 says nothing changed"
hasnt "$out" "DONE" "4 no DONE line"

echo "--- 5. a Go archive with the wrong sha256 is refused"
out=$(GO_JSON="file://$GOFX/bad.json" run "$T/h5" --cli none); rc=$?
[ "$rc" = 6 ] && pass "5 rc 6" || fail "5 rc $rc"
has "$out" "refused, nothing installed" "5 says refused"
[ ! -e "$T/h5/.local/share/spool/go" ] && pass "5 no Go installed" || fail "5 Go installed"

echo "--- 6. --join seats once, hub-run and the claude MCP server once"
newlog 6
out=$(run "$T/h3" --cli claude --hub https://hub.example.com/ --join spj1.acme.fixture); rc=$?
[ "$rc" = 0 ] && pass "6 rc 0" || fail "6 rc $rc: $out"
PID=$(cat "$T/h3/.spool/hub-run.pid" 2>/dev/null); [ -n "$PID" ] && PIDS+=("$PID")
grep -qx "spool join join --box box-test https://hub.example.com env-join=spj1.acme.fixture tenant=acme" "$STUB_LOG" &&
  pass "6 joined with the token in the env, tenant from the token" || fail "6 join: $(cat "$STUB_LOG")"
hasnt "$out" "fixture" "6 the token is not printed"
grep -q "^claude mcp add --scope user spool" "$STUB_LOG" && pass "6 claude MCP added" || fail "6 no mcp add"
grep -qx "export SPOOL_TENANT='acme'" "$T/h3/.spool/env" && pass "6 env names the workspace" || fail "6 env"
out=$(run "$T/h3" --cli claude); rc=$?
[ "$rc" = 0 ] && pass "6 re-run rc 0" || fail "6 re-run rc $rc"
has "$out" "Nothing changed" "6 re-run changes nothing"
[ "$(grep -c '^spool join' "$STUB_LOG")" = 1 ] && pass "6 joined once" || fail "6 joins: $(grep -c '^spool join' "$STUB_LOG")"
[ "$(grep -c '^claude mcp add' "$STUB_LOG")" = 1 ] && pass "6 MCP added once" || fail "6 mcp adds"
has "$out" "spool hub-run is running (pid $PID)" "6 hub-run kept"

echo "--- 7. upstream moves: a trunk commit is not built, a new stable-* tag is"
echo '// two' >>"$MOD/cmd/spool/main.go"
git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -qam two
out=$(run "$T/h3" --cli none); rc=$?
[ "$rc" = 0 ] && pass "7 trunk commit rc 0" || fail "7 trunk commit rc $rc"
has "$out" "source $T/h3/.spool/src is current ($TAG1 at" "7 a trunk commit leaves the clone on the tag"
has "$out" "Nothing changed" "7 a trunk commit changes nothing"
git -C "$REPO" tag stable-2026-01-02
out=$(run "$T/h3" --cli none); rc=$?
[ "$rc" = 0 ] && pass "7 new tag rc 0" || fail "7 new tag rc $rc"
has "$out" "DONE updated $T/h3/.spool/src to stable-2026-01-02 at $(git -C "$REPO" rev-parse --short=9 HEAD)" "7 updated to the new tag"
has "$out" "DONE built spool from $(git -C "$REPO" rev-parse --short=9 HEAD)" "7 rebuilt"
echo '// three' >>"$MOD/cmd/spool/main.go"
git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -qam three
out=$(run "$T/h3" --cli none --ref master); rc=$?
[ "$rc" = 0 ] && pass "7 --ref master rc 0" || fail "7 --ref master rc $rc"
has "$out" "DONE updated $T/h3/.spool/src to master at $(git -C "$REPO" rev-parse --short=9 HEAD)" "7 --ref master builds the trunk"

echo "--- 8. a too-old Go on PATH"
goroot "$T/oldgo" 1.20.1
mkdir -p "$T/h8/.spool" && git clone -q "file://$REPO" "$T/h8/.spool/src"
out=$(env -i HOME="$T/h8" PATH="$STUBS:$T/oldgo/bin:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
  SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
  SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  bash -s -- --cli none <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 0 ] && pass "8 rc 0" || fail "8 rc $rc"
has "$out" "go       too-old   1.20.1" "8 the row says too-old"
has "$out" "DONE installed Go 1.99.2" "8 installs a newer Go"

echo "--- 9. no stable-* tag; a plain http hub"
NOTAG="$T/notag"; git clone -q "file://$REPO" "$NOTAG" && git -C "$NOTAG" tag -l | xargs -r git -C "$NOTAG" tag -d >/dev/null
out=$(env -i HOME="$T/h9" PATH="$STUBS:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
  SPOOL_AGENT_INSTALL_REPO="file://$NOTAG" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
  SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  bash -s -- --cli none --dry-run <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 4 ] && pass "9 no stable-* tag rc 4" || fail "9 no stable-* tag rc $rc: $out"
has "$out" "no stable-* release tag at file://$NOTAG: pass --ref <tag>" "9 it names --ref"
out=$(run "$T/h9" --cli none --dry-run --hub http://hub.example.com --join spj1.acme.fixture); rc=$?
[ "$rc" = 2 ] && pass "9 plain http hub rc 2" || fail "9 plain http hub rc $rc"
has "$out" "is not an https address" "9 says https"
out=$(run "$T/h9" --cli none --dry-run --hub http://localhost:8080 --join spj1.acme.fixture); rc=$?
[ "$rc" = 0 ] && pass "9 CONTROL: http://localhost is allowed" || fail "9 CONTROL http://localhost rc $rc: $out"

echo "--- 10. the join seats the box dedicated to its workspace (SPL-7851)"
newlog 10
out=$(run "$T/h10" --cli none --box box-ten --hub https://hub.example.com --join spj1.acme.fixture); rc=$?
[ "$rc" = 0 ] && pass "10 rc 0" || fail "10 rc $rc: $out"
PID=$(cat "$T/h10/.spool/hub-run.pid" 2>/dev/null); [ -n "$PID" ] && PIDS+=("$PID")
grep -qx "claim base=$T/h10/.spool/ws names=acme" "$STUB_LOG" && pass "10 the join reads a claim naming the token's workspace" ||
  fail "10 claim: $(grep '^claim' "$STUB_LOG")"
newlog 10b
out=$(SPL_WS_BASE_FIX="$T/own-ws" run "$T/h10b" --cli none --box box-tenb --hub https://hub.example.com --join spj1.acme.fixture); rc=$?
PID=$(cat "$T/h10b/.spool/hub-run.pid" 2>/dev/null); [ -n "$PID" ] && PIDS+=("$PID")
grep -qx "claim base=$T/own-ws names=none" "$STUB_LOG" && [ ! -e "$T/h10b/.spool/ws" ] &&
  pass "10 a machine with its own claim base keeps it, no claim written" || fail "10 own base: $(grep '^claim' "$STUB_LOG") rc $rc"
newlog 10c; mkdir -p "$T/sysws"; echo other >"$T/sysws/claim"
out=$(WS_CLAIM_FIX="$T/sysws/claim" run "$T/h10c" --cli none --box box-tenc --hub https://hub.example.com --join spj1.acme.fixture); rc=$?
PID=$(cat "$T/h10c/.spool/hub-run.pid" 2>/dev/null); [ -n "$PID" ] && PIDS+=("$PID")
grep -qx "claim base=unset names=none" "$STUB_LOG" && [ ! -e "$T/h10c/.spool/ws" ] &&
  pass "10 a machine with the system claim keeps it, no claim written" || fail "10 system claim: $(grep '^claim' "$STUB_LOG") rc $rc"

echo "--- 11. hub-run after a reboot: a systemd user unit (SPL-7851)"
SYSD="$T/sysd"; mkdir -p "$SYSD"
cat >"$SYSD/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
[ "$1" = --user ] || exit 1; shift
case "$1" in
  show-environment|daemon-reload) exit 0 ;;
  is-active) [ -f "$HOME/.stub-unit-active" ] ;;
  enable) [ "$2" = --now ] && touch "$HOME/.stub-unit-active"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$SYSD/systemctl"
newlog 11
out=$(env -i HOME="$T/h11" PATH="$SYSD:$STUBS:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
  SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
  SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  SPOOL_AGENT_INSTALL_CLAUDE_URL="file://$T/none" SPOOL_AGENT_INSTALL_WS_CLAIM="$T/nosys/claim" \
  bash -s -- --cli none --box box-eleven --hub https://hub.example.com --join spj1.acme.fixture <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 0 ] && pass "11 rc 0" || fail "11 rc $rc: $out"
U="$T/h11/.config/systemd/user/spool-hub-run.service"
grep -qx "ExecStart=$T/h11/.local/bin/spool hub-run" "$U" 2>/dev/null && grep -qx "Environment=SPOOL_BOX_ID=box-eleven" "$U" &&
  grep -qx "WantedBy=default.target" "$U" && grep -qx "Restart=on-failure" "$U" &&
  pass "11 the user unit runs spool hub-run for this box" || fail "11 unit: $(cat "$U" 2>&1)"
grep -qx "systemctl --user enable --now spool-hub-run.service" "$STUB_LOG" && pass "11 the unit is enabled and started" || fail "11 enable: $(grep systemctl "$STUB_LOG")"
[ ! -e "$T/h11/.spool/hub-run.pid" ] && ! grep -q '^spool hub-run' "$STUB_LOG" && pass "11 no nohup copy beside the unit" || fail "11 a nohup hub-run ran too"
newlog 11b
out=$(env -i HOME="$T/h11" PATH="$SYSD:$STUBS:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
  SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
  SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  SPOOL_AGENT_INSTALL_CLAUDE_URL="file://$T/none" SPOOL_AGENT_INSTALL_WS_CLAIM="$T/nosys/claim" \
  bash -s -- --cli none --hub https://hub.example.com --join spj1.acme.fixture <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 0 ] && pass "11 re-paste of the same line rc 0" || fail "11 re-paste rc $rc: $out"
has "$out" "Nothing changed" "11 re-paste changes nothing"
has "$out" "spool hub-run runs as the user unit spool-hub-run.service" "11 re-paste keeps the unit"
! grep -q '^spool join' "$STUB_LOG" && pass "11 re-paste does not join again (the token is spent)" || fail "11 joined again"

echo "--- 12. hub-run after a reboot without systemd: crontab @reboot (SPL-7851)"
CRON="$T/cron"; mkdir -p "$CRON"
cat >"$CRON/crontab" <<'EOF'
#!/usr/bin/env bash
f="$HOME/.stub-crontab"
case "$1" in -l) [ -f "$f" ] && cat "$f" || { echo "no crontab for user" >&2; exit 1; } ;; -) cat >"$f" ;; *) exit 2 ;; esac
EOF
chmod +x "$CRON/crontab"
cronrun() {
  env -i HOME="$T/h12" PATH="$CRON:$STUBS:$TOOLS" STUB_LOG="$STUB_LOG" LC_ALL=C \
    SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
    SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
    SPOOL_AGENT_INSTALL_CLAUDE_URL="file://$T/none" SPOOL_AGENT_INSTALL_WS_CLAIM="$T/nosys/claim" \
    bash -s -- --cli none --box box-twelve --hub https://hub.example.com --join spj1.acme.fixture <"$SCRIPT" 2>&1
}
out=$(cronrun); rc=$?
PID=$(cat "$T/h12/.spool/hub-run.pid" 2>/dev/null); [ -n "$PID" ] && PIDS+=("$PID")
[ "$rc" = 0 ] && pass "12 rc 0" || fail "12 rc $rc: $out"
[ "$(grep -c '^@reboot .*spool-hub-run' "$T/h12/.stub-crontab" 2>/dev/null)" = 1 ] &&
  grep -q "SPOOL_BOX_ID=box-twelve .*$T/h12/.local/bin/spool hub-run" "$T/h12/.stub-crontab" &&
  pass "12 one @reboot line starts hub-run for this box" || fail "12 crontab: $(cat "$T/h12/.stub-crontab" 2>&1)"
out=$(cronrun); rc=$?
[ "$(grep -c '^@reboot .*spool-hub-run' "$T/h12/.stub-crontab" 2>/dev/null)" = 1 ] && pass "12 a re-run keeps one line" || fail "12 lines: $(cat "$T/h12/.stub-crontab")"
has "$out" "Nothing changed" "12 a re-run changes nothing"
out=$(run "$T/h3" --cli none); rc=$?
has "$out" "NOTE no systemd user session and no crontab here: after a restart, run the same line again" "12 neither: one NOTE"

echo "--- 13. no tmux, no passwordless sudo: the run goes on (SPL-7851)"
NOTMUX="$T/notmux"; cp -a "$TOOLS" "$NOTMUX"; rm -f "$NOTMUX/tmux"
out=$(env -i HOME="$T/h13" PATH="$STUBS:$NOTMUX" STUB_LOG="$STUB_LOG" LC_ALL=C \
  SPOOL_AGENT_INSTALL_REPO="file://$REPO" SPOOL_AGENT_INSTALL_GO_URL="file://$GOFX" \
  SPOOL_AGENT_INSTALL_GO_JSON="file://$GOFX/list.json" SPOOL_AGENT_INSTALL_SUDO="$STUBS/sudo" \
  SPOOL_AGENT_INSTALL_CLAUDE_URL="file://$T/none" SPOOL_AGENT_INSTALL_WS_CLAIM="$T/nosys/claim" \
  bash -s -- --cli none --box box-thirteen <"$SCRIPT" 2>&1); rc=$?
[ "$rc" = 0 ] && pass "13 rc 0 without tmux" || fail "13 rc $rc: $out"
has "$out" "tmux     optional" "13 the tmux row says optional"
hasnt "$out" "FATAL missing tmux" "13 no stop for tmux"

echo "agent-install: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
