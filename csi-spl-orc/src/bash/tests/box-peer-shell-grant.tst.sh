#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8170 (owner t1 65548771) - named users of a peer box get a FULL
#          shell on this box through the reverse tunnel. Hermetic: temp HOME,
#          ssh is a stub that plays the peer box in its own temp home.
#   1. refusals: bad command, box, user names, no users, DRY_RUN=2
#   2. DRY_RUN is the default: no ssh, authorized_keys untouched
#   3. grant over ssh: one plain line per peer user (no command=, no
#      restrict), tagged spl-<peer>-shell:<user>, other lines kept, backup,
#      the key made ON the peer, its Host <me>-shell block with the recorded
#      tunnel port, no private key in any output
#      (User = the same name when it is a local user here)
#   4. idempotent: a second grant changes nothing, writes no new backup
#      (the old backups are removed first, so a same-second name cannot hide one)
#   4b. a begin marker without its end marker in the peer's config: refused,
#      the config left as it was (it would drop the rest of the file)
#   5. a changed peer key replaces its line, never adds a second one
#   6. PEER_SHELL_KEYS_DIR: keys from files, no ssh; a bad key is refused
#   7. revoke: the tagged lines go, the others stay
#   8. CONTROL: a line written without the tag is NOT replaced by the grant
#      (the tag is what makes it idempotent)
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # AK, PUB1 and rc are read inside the check strings (eval)
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v ssh-keygen >/dev/null || { echo "SKIP: no ssh-keygen"; exit 0; }

ME="$(id -un)"
mkdir -p "$T/stub/remote-bin" "$T/rt" "$T/home/.ssh" "$T/peer" "$T/spool" "$T/keys"
printf 'SPOOL_BOX_TAG=hub1\nSPOOL_AGENT_USER=%s\n' "$ME" >"$T/spool/box.env"
printf 'dest=satellite\nport=2223\n' >"$T/rt/sat.conf"
OTHER="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYOTHERKEYOTHERKEYOTHERKEYOTHERK owner"
echo "$OTHER" >"$T/home/.ssh/authorized_keys"
AK="$T/home/.ssh/authorized_keys"

# ssh <-o x> <dest> <command>: plays the peer box, sudo runs in its temp home
cat >"$T/stub/ssh" <<'EOF'
#!/usr/bin/env bash
while [[ "$1" == -o ]]; do shift 2; done
printf 'ssh %s %.40s\n' "$1" "$2" >>"$STUB_LOG"
PATH="$FAKE_STUB_DIR/remote-bin:$PATH" eval "$2"
EOF
cat >"$T/stub/remote-bin/sudo" <<'EOF'
#!/usr/bin/env bash
u=""
while [[ "$1" == -* ]]; do case "$1" in -u) u="$2"; shift 2 ;; *) shift ;; esac; done
mkdir -p "$FAKE_PEER_HOME/$u"
HOME="$FAKE_PEER_HOME/$u" exec "$@"
EOF
chmod +x "$T/stub/ssh" "$T/stub/remote-bin/sudo"

g() {
  SNIPPET=do_box_peer_shell_grant IN_ORC_RUN="box-peer-ssh-grant box-peer-shell-grant" in_orc \
    SPOOL_ROOT="$T/spool" HOME="$T/home" REVERSE_TUNNEL_STATE_DIR="$T/rt" \
    FAKE_STUB_DIR="$T/stub" FAKE_PEER_HOME="$T/peer" "$@" >"$T/o" 2>&1
}
check() { if eval "$2"; then pass "$1"; else fail "$1"; sed 's/^/    /' "$T/o"; fi; }
nbak() { find "$T/home/.ssh" -name 'authorized_keys.bak-spl-shell-*' | wc -l; }

# --- 1. refusals ------------------------------------------------------------------------------
: >"$T/calls.log"
for bad in "PEER_SHELL_CMD=open" "FROM_BOX=../x" "PEER_SHELL_USERS=Bad;id" "PEER_SHELL_USERS=" "DRY_RUN=2" "FROM_BOX=hub1"; do
  check "1. refused: $bad" '! g PEER_SHELL_USERS="agent own" "$bad" && grep -q FATAL "$T/o"'
done
check "1. no ssh on a refusal, keys untouched" '[[ ! -s $T/calls.log ]] && [[ $(wc -l <"$AK") == 1 ]]'

# --- 2. dry run -------------------------------------------------------------------------------
g PEER_SHELL_USERS="agent own"
check "2. dry run by default: no ssh, keys untouched" 'grep -q "DRY_RUN would" "$T/o" && grep -q "port 2223" "$T/o" && [[ ! -s $T/calls.log && $(wc -l <"$AK") == 1 ]]'

# --- 3. grant over ssh ------------------------------------------------------------------------
g PEER_SHELL_USERS="agent own" DRY_RUN=0
check "3. grant: OK per user" '[[ $(grep -c "^OK .*has a shell here" "$T/o") == 2 ]]'
PUB1="$(cut -d" " -f2 "$T/peer/agent/.ssh/id_ed25519_spl_shell_hub1.pub" 2>/dev/null)"
check "3. the key was made on the peer" '[[ -n "$PUB1" && -f $T/peer/own/.ssh/id_ed25519_spl_shell_hub1 ]]'
check "3. one plain line per user, tagged" '[[ $(grep -c " spl-sat-shell:agent\$" "$AK") == 1 && $(grep -c " spl-sat-shell:own\$" "$AK") == 1 ]] && grep -qx "ssh-ed25519 $PUB1 spl-sat-shell:agent" "$AK"'
check "3. no forced command, no restrict" '! grep -qE "command=|restrict" "$AK"'
check "3. the other line kept" 'grep -qxF "$OTHER" "$AK"'
check "3. a backup written" '[[ $(nbak) -ge 1 ]]'
check "3. peer Host hub1-shell block on the recorded port" 'grep -q "^Host hub1-shell\$" "$T/peer/agent/.ssh/config" && grep -q "^  Port 2223\$" "$T/peer/agent/.ssh/config" && grep -q "^  User $ME\$" "$T/peer/agent/.ssh/config"'
check "3. no private key in any output" '! grep -q "PRIVATE KEY" "$T/o" "$T/calls.log"'

check "3. a peer user that is also a local user logs in as itself" '''g PEER_SHELL_USERS="$ME" SHELL_GRANT_LOCAL_USERS="$ME" DRY_RUN=0 && grep -q "^  User $ME\$" "$T/peer/$ME/.ssh/config"'''
g PEER_SHELL_USERS="$ME" PEER_SHELL_CMD=revoke DRY_RUN=0

# --- 4. idempotent ----------------------------------------------------------------------------
# the old backups go first: a backup name has one-second resolution, so a
# rewrite in the same second as step 3 would reuse a name and keep the count
find "$T/home/.ssh" -name 'authorized_keys.bak-spl-shell-*' -delete; cp "$AK" "$T/ak.before"
g PEER_SHELL_USERS="agent own" DRY_RUN=0
check "4. second grant: same file, no backup at all, one Host block" 'cmp -s "$AK" "$T/ak.before" && [[ $(nbak) == 0 && $(grep -c "^Host hub1-shell" "$T/peer/agent/.ssh/config") == 1 ]]'

# --- 4b. a begin marker with no end marker on the peer: refused, config kept --
printf '# csi-spl:peer-shell:hub1 begin\nHost hub1-shell\n  Port 1\nHost keep-me\n  HostName example.com\n' >"$T/peer/own/.ssh/config"
cp "$T/peer/own/.ssh/config" "$T/cfg.before"
check "4b. a half block in the peer config is refused, the config kept" '! g PEER_SHELL_USERS="own" DRY_RUN=0 && grep -q "FATAL on satellite: no key for own" "$T/o" && cmp -s "$T/peer/own/.ssh/config" "$T/cfg.before"'
printf '# csi-spl:peer-shell:hub1 begin\nHost hub1-shell\n# csi-spl:peer-shell:hub1 end\n' >"$T/peer/own/.ssh/config"

# --- 5. a changed key replaces its line -------------------------------------------------------
rm -f "$T/peer/agent/.ssh/id_ed25519_spl_shell_hub1" "$T/peer/agent/.ssh/id_ed25519_spl_shell_hub1.pub"
g PEER_SHELL_USERS="agent" DRY_RUN=0
check "5. new key: still one line for agent, the old key gone" '[[ $(grep -c " spl-sat-shell:agent\$" "$AK") == 1 ]] && ! grep -qF "$PUB1" "$AK"'

# --- 6. keys from files -----------------------------------------------------------------------
: >"$T/calls.log"
ssh-keygen -q -t ed25519 -N "" -C x -f "$T/keys/k1" </dev/null >/dev/null
cp "$T/keys/k1.pub" "$T/keys/filed.pub"
g PEER_SHELL_USERS="filed" PEER_SHELL_KEYS_DIR="$T/keys" DRY_RUN=0
check "6. keys dir: line written, no ssh" 'grep -q " spl-sat-shell:filed\$" "$AK" && [[ ! -s $T/calls.log ]]'
echo "not a key" >"$T/keys/junk.pub"
check "6. a bad key file is refused" '! g PEER_SHELL_USERS="junk" PEER_SHELL_KEYS_DIR="$T/keys" DRY_RUN=0 && grep -q "FATAL no ed25519 public key for junk" "$T/o" && ! grep -q "spl-sat-shell:junk" "$AK"'

# --- 7. revoke --------------------------------------------------------------------------------
g PEER_SHELL_USERS="agent own filed" PEER_SHELL_CMD=revoke DRY_RUN=0
check "7. revoke: tagged lines gone, the other kept" '! grep -q "spl-sat-shell:" "$AK" && grep -qxF "$OTHER" "$AK"'

# --- 8. control -------------------------------------------------------------------------------
echo "$(cut -d" " -f1,2 "$T/keys/k1.pub") untagged" >>"$AK"
g PEER_SHELL_USERS="filed" PEER_SHELL_KEYS_DIR="$T/keys" DRY_RUN=0
check "8. CONTROL: an untagged line of the same key is not the grant's to replace" 'grep -q " untagged\$" "$AK" && [[ $(grep -c " spl-sat-shell:filed\$" "$AK") == 1 ]]'

echo "box-peer-shell-grant: $fails failed"
exit $((fails > 0))
