#!/usr/bin/env bash
# test-profile-to-basic.sh — scripts/profile-to-basic.py re-seals a profile's
# keyring (v11) rows with Chromium's built-in key (v10) and keeps the
# plaintext; scripts/profiles-to-basic.sh (do_spl_browser_profiles_to_basic)
# runs it over the profiles; src/bash/scripts/browser-profiles-boot-cron.sh
# (the @reboot row) refuses what it must (SPL-9074).
#
# A fixture profile sealed with a known test password; the keyring lookup is
# replaced in-process, so no session bus or keyring is touched. Never a real
# profile.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.inc.sh"
t_sandbox
PY="$T_SCRIPTS/profile-to-basic.py"
P="$MCP_BOT_HOME/cr-fx-c-001"
mkdir -p "$P/Default"

# _py PASSWORD|-|real ARGS... -> runs profile-to-basic.py's main with the keyring
# answering PASSWORD ('-' = locked, 'real' = the real lookup, no keyring stub)
_py() {
  local pw="$1"; shift
  python3 - "$PY" "$pw" "$@" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ptb", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
pw = sys.argv[2]
if pw != "real":
    m._keyring_password = lambda: None if pw == "-" else pw.encode()
sys.exit(m.main(["profile-to-basic.py"] + sys.argv[3:]))
EOF
}
# _fixture PASSWORD -> Cookies (2 v11 rows + 1 v10) and Login Data (1 v11 row)
_fixture() {
  rm -f "$P/Default/Cookies" "$P/Default/Login Data"
  python3 - "$PY" "$1" "$P/Default" <<'EOF'
import importlib.util, sqlite3, sys
spec = importlib.util.spec_from_file_location("ptb", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
k11, k10 = m._key(sys.argv[2].encode()), m._key(b"peanuts")
v11 = lambda p: b"v11" + m._seal(k11, p)[3:]
c = sqlite3.connect(sys.argv[3] + "/Cookies"); c.execute("CREATE TABLE cookies (host_key TEXT, encrypted_value BLOB)")
c.executemany("INSERT INTO cookies VALUES (?, ?)", [("a.example", v11(b"H" * 32 + b"plain-one")),
    ("b.example", v11(b"H" * 32 + b"plain-two-longer-than-a-block")), ("c.example", m._seal(k10, b"plain-three"))])
c.commit()
c = sqlite3.connect(sys.argv[3] + "/Login Data"); c.execute("CREATE TABLE logins (password_value BLOB)")
c.execute("INSERT INTO logins VALUES (?)", (v11(b"plain-pw"),)); c.commit()
EOF
}
# _fixture24 PASSWORD GOOD|BAD -> a Cookies store of meta version 24 (its
# plaintexts start with sha256(host_key)) with one v11 row: GOOD carries the
# right host hash, BAD a block that passes the padding check but not the hash
# (what a wrong key yields about 1 time in 256)
_fixture24() {
  rm -f "$P/Default/Cookies" "$P/Default/Login Data"
  python3 - "$PY" "$1" "$P/Default" "$2" <<'EOF'
import hashlib, importlib.util, sqlite3, sys
spec = importlib.util.spec_from_file_location("ptb", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
k11 = m._key(sys.argv[2].encode())
head = hashlib.sha256(b"a.example").digest() if sys.argv[4] == "GOOD" else b"G" * 32
c = sqlite3.connect(sys.argv[3] + "/Cookies")
c.execute("CREATE TABLE meta (key TEXT, value TEXT)"); c.execute("INSERT INTO meta VALUES ('version', '24')")
c.execute("CREATE TABLE cookies (host_key TEXT, encrypted_value BLOB)")
c.execute("INSERT INTO cookies VALUES ('a.example', ?)", (b"v11" + m._seal(k11, head + b"plain-24")[3:],)); c.commit()
EOF
}
# _plain -> every sealed row unsealed with the built-in key, one per line
_plain() {
  python3 - "$PY" "$P/Default" <<'EOF'
import importlib.util, sqlite3, sys
spec = importlib.util.spec_from_file_location("ptb", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
k = m._key(b"peanuts")
for db, q in (("Cookies", "SELECT encrypted_value FROM cookies ORDER BY host_key"), ("Login Data", "SELECT password_value FROM logins")):
    for (b,) in sqlite3.connect(sys.argv[2] + "/" + db).execute(q):
        b = bytes(b)
        print(b[:3].decode(), m._unseal(k, b).decode() if b[:3] == b"v10" else "-")
EOF
}
_sum() { sha256sum "$P/Default/Cookies" "$P/Default/Login Data" | cut -c1-16 | tr '\n' ' '; }

# ── profile-to-basic.py ────────────────────────────────────────────────────
_fixture test-pass
out=$(_py test-pass "$P"); rc=$?
eq "count only: rc 0" 0 "$rc"
eq "count only: hosts, readable hosts, prefixes of every sealed row" "hosts=3 basic_hosts=1 v10=1 v11=3 migrated=0 failed=0 store=libsecret" "$out"
before=$(_sum)
out=$(_py - "$P" --apply); rc=$?
eq "keyring locked: rc 4" 4 "$rc"; eq "keyring locked: nothing written" "$before" "$(_sum)"
out=$(_py wrong-pass "$P" --apply); rc=$?
eq "wrong key: rc 5" 5 "$rc"; eq "wrong key: nothing written" "$before" "$(_sum)"
has "wrong key: counts the failure" "failed=2" "$out"
out=$(_py test-pass "$P" --apply); rc=$?
eq "re-seal: rc 0" 0 "$rc"
eq "re-seal: counts" "hosts=3 basic_hosts=3 v10=4 v11=0 migrated=3 failed=0 store=basic" "$out"
check "re-seal: no value in the output" bash -c "! grep -q plain <<< '$out'"
eq "re-seal: every row unseals with the built-in key, plaintext kept" \
  "v10 HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHplain-one v10 HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHplain-two-longer-than-a-block v10 plain-three v10 plain-pw" \
  "$(_plain | tr '\n' ' ' | sed 's/ $//')"
eq "re-seal: cookie-store reads basic" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$P")"
out=$(_py test-pass "$P" --apply); rc=$?
eq "again: rc 0, nothing to do" 0 "$rc"; has "again: migrated=0" "migrated=0" "$out"
_fixture test-pass
python3 -c 'import time; time.sleep(30)' "--user-data-dir=$P" & bpid=$!; export T_PIDS="$bpid"  # read by t_cleanup (lib.inc.sh)
ln -sfn "host-$bpid" "$P/SingletonLock"
before=$(_sum)
out=$(_py test-pass "$P" --apply 2>&1); rc=$?
eq "browser runs: rc 2" 2 "$rc"; has "browser runs: says so" "its browser runs" "$out"
eq "browser runs: nothing written" "$before" "$(_sum)"
kill "$bpid" 2>/dev/null; wait "$bpid" 2>/dev/null; rm -f "$P/SingletonLock"
out=$(_py test-pass /nonexistent 2>&1); rc=$?
eq "bad dir: rc 2" 2 "$rc"
# a v11 block that passes the padding check but not sha256(host_key), in a
# meta version 24 store, is a wrong key: rc 5, nothing written (R7 N3)
_fixture24 test-pass BAD; before=$(sha256sum "$P/Default/Cookies")
out=$(_py test-pass "$P" --apply); rc=$?
eq "v24, host hash wrong: rc 5" 5 "$rc"; has "v24, host hash wrong: failed=1" "migrated=0 failed=1" "$out"
eq "v24, host hash wrong: nothing written" "$before" "$(sha256sum "$P/Default/Cookies")"
_fixture24 test-pass GOOD
out=$(_py test-pass "$P" --apply); rc=$?
eq "v24, host hash right: rc 0" 0 "$rc"; has "v24, host hash right: migrated=1" "migrated=1 failed=0 store=basic" "$out"
# cookies all v10 but a v11 Login Data row: still a keyring profile, for both
# scripts, and re-sealed (SPL-9101, the SPL-9074 R7 N1 case)
_fixture_mixed() {
  rm -f "$P/Default/Cookies" "$P/Default/Login Data"
  python3 - "$PY" "$1" "$P/Default" <<'PYEOF'
import importlib.util, sqlite3, sys
spec = importlib.util.spec_from_file_location("ptb", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
k11, k10 = m._key(sys.argv[2].encode()), m._key(b"peanuts")
c = sqlite3.connect(sys.argv[3] + "/Cookies"); c.execute("CREATE TABLE cookies (host_key TEXT, encrypted_value BLOB)")
c.execute("INSERT INTO cookies VALUES ('c.example', ?)", (m._seal(k10, b"plain-three"),)); c.commit()
c = sqlite3.connect(sys.argv[3] + "/Login Data"); c.execute("CREATE TABLE logins (password_value BLOB)")
c.execute("INSERT INTO logins VALUES (?)", (b"v11" + m._seal(k11, b"plain-pw")[3:],)); c.commit()
PYEOF
}
_fixture_mixed test-pass
out=$(_py test-pass "$P"); rc=$?
eq "v11 Login Data, v10 cookies: rc 0" 0 "$rc"
eq "v11 Login Data, v10 cookies: store=libsecret" "hosts=1 basic_hosts=1 v10=1 v11=1 migrated=0 failed=0 store=libsecret" "$out"
eq "v11 Login Data, v10 cookies: cookie-store reads libsecret" libsecret "$(python3 "$T_SCRIPTS/cookie-store.py" "$P")"
out=$(_py test-pass "$P" --apply); rc=$?
eq "v11 Login Data, v10 cookies: re-seal rc 0" 0 "$rc"
eq "v11 Login Data, v10 cookies: re-sealed" "hosts=1 basic_hosts=1 v10=2 v11=0 migrated=1 failed=0 store=basic" "$out"
eq "v11 Login Data, v10 cookies: plaintext kept" "v10 plain-three v10 plain-pw" "$(_plain | tr '\n' ' ' | sed 's/ $//')"
eq "v11 Login Data, v10 cookies: cookie-store reads basic after" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$P")"
rm -f "$P/Default/Cookies"
eq "only Login Data, all v10: cookie-store reads basic" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$P")"
_fixture test-pass

# a missing python module: its own rc 6 and the package to install, never
# "keyring locked" (rc 4, a 4 h boot wait for nothing) or a traceback (rc 1)
# (R7 N2 on b984ab332f); a stub package that raises ImportError shadows each
_nomod() {  # MODULE -> a PYTHONPATH dir where importing MODULE fails
  mkdir -p "$T_TMP/nomod-$1/$1"; echo 'raise ImportError("stub: not installed")' > "$T_TMP/nomod-$1/$1/__init__.py"
  echo "$T_TMP/nomod-$1"
}
_fixture test-pass; before=$(_sum)
out=$(PYTHONPATH=$(_nomod cryptography) _py test-pass "$P" --apply 2>&1); rc=$?
eq "no cryptography: rc 6" 6 "$rc"; has "no cryptography: names the package" "install python3-cryptography" "$out"
eq "no cryptography: nothing written" "$before" "$(_sum)"
out=$(PYTHONPATH=$(_nomod cryptography) _py test-pass "$P" 2>&1); rc=$?
eq "no cryptography, count only: rc 0" 0 "$rc"
out=$(PYTHONPATH=$(_nomod secretstorage) _py real "$P" --apply 2>&1); rc=$?
eq "no secretstorage: rc 6, not 4" 6 "$rc"; has "no secretstorage: names the package" "install python3-secretstorage" "$out"
eq "no secretstorage: nothing written" "$before" "$(_sum)"

# ── profiles-to-basic.sh, the one-shot (stub re-seal) ──────────────────────
export T_LOG="$T_TMP/mig.log"
cat > "$T_TMP/to-basic" <<'EOF'
#!/bin/bash
# stub: counts from cookie-store; --apply logs, answers rc from a file
st=$(python3 "$T_SCRIPTS/cookie-store.py" "$1")
[ "${2:-}" = --apply ] || { echo "hosts=1 store=$st"; exit 0; }
echo "APPLY ${1##*/}" >> "$T_LOG"; rc=$(cat "${T_LOG%/*}/mig.rc"); echo "hosts=1 store=basic"; exit "$rc"
EOF
chmod +x "$T_TMP/to-basic"
export MCP_BOT_TO_BASIC="$T_TMP/to-basic" T_SCRIPTS
OB="$T_SCRIPTS/profiles-to-basic.sh"
mkdir -p "$MCP_BOT_HOME/cr-empty-c-002"
_fixture test-pass
out=$(bash "$OB"); rc=$?
eq "one-shot dry run: rc 0" 0 "$rc"
has "one-shot dry run: plans the v11 one" "PLAN    cr-fx-c-001: would re-seal" "$out"
has "one-shot dry run: counts the empty one" "empty=1" "$out"
check "one-shot dry run: nothing applied" test ! -e "$T_LOG"
echo 0 > "$T_TMP/mig.rc"
out=$(DRY_RUN=0 bash "$OB"); rc=$?
eq "one-shot: rc 0" 0 "$rc"; has "one-shot: MIGRATE with before and after" "MIGRATE cr-fx-c-001 before: hosts=1 store=libsecret | after: hosts=1 store=basic" "$out"
echo 4 > "$T_TMP/mig.rc"
out=$(DRY_RUN=0 PROFILES_ONLY=cr-fx-c-001 bash "$OB"); rc=$?
eq "one-shot, keyring locked: rc 4" 4 "$rc"; has "one-shot, keyring locked: WAIT" "WAIT    cr-fx-c-001" "$out"
echo 5 > "$T_TMP/mig.rc"
out=$(DRY_RUN=0 PROFILES_ONLY=cr-fx-c-001 bash "$OB"); rc=$?
eq "one-shot, no re-seal: rc 1" 1 "$rc"; has "one-shot, no re-seal: SIGNIN" "SIGNIN  cr-fx-c-001" "$out"
echo 1 > "$T_TMP/mig.rc"
out=$(DRY_RUN=0 PROFILES_ONLY=cr-fx-c-001 bash "$OB"); rc=$?
eq "one-shot, re-seal crashed: rc 1" 1 "$rc"; has "one-shot, re-seal crashed: FAIL, not SIGNIN" "FAIL    cr-fx-c-001: the re-seal failed (rc 1)" "$out"
python3 -c 'import time; time.sleep(30)' "--user-data-dir=$P" & bpid=$!; export T_PIDS="$bpid"  # read by t_cleanup (lib.inc.sh)
ln -sfn "host-$bpid" "$P/SingletonLock"; : > "$T_LOG"
out=$(DRY_RUN=0 PROFILES_ONLY=cr-fx-c-001 bash "$OB"); rc=$?
eq "one-shot, browser runs: rc 1" 1 "$rc"; has "one-shot, browser runs: SKIP" "SKIP    cr-fx-c-001: its browser runs (pid $bpid)" "$out"
check "one-shot, browser runs: not applied" test ! -s "$T_LOG"
kill "$bpid" 2>/dev/null; wait "$bpid" 2>/dev/null; rm -f "$P/SingletonLock"
out=$(DRY_RUN=0 PROFILES_ONLY='../x' bash "$OB"); rc=$?
eq "one-shot, bad name: rc 2" 2 "$rc"

# ── browser-profiles-boot-cron.sh (the @reboot row) ────────────────────────
BC="$T_FEAT/../../scripts/browser-profiles-boot-cron.sh"
# a copy under a fixture worktree path (<x>-wt/<id>/csi-spl-orc/...), so the
# refusal runs in every checkout, not only an agent's worktree; its ./run
# exits 0, so a copy that is not refused does not exit 2 either
WT="$T_TMP/x-wt/c-001/csi-spl-orc"
mkdir -p "$WT/src/bash/scripts"; cp "$BC" "$WT/src/bash/scripts/"
printf '#!/bin/sh\nexit 0\n' > "$WT/run"; chmod +x "$WT/run"
out=$(BROWSER_PROFILES_ALLOW_WORKTREE=0 bash "$WT/src/bash/scripts/browser-profiles-boot-cron.sh" 2>&1); rc=$?
eq "boot cron in a worktree: rc 2" 2 "$rc"; has "boot cron in a worktree: refused" "agent worktree" "$out"
out=$(BROWSER_PROFILES_ALLOW_WORKTREE=1 BROWSER_PROFILES_BOOT_WAIT_SEC=4h bash "$BC" 2>&1); rc=$?
eq "boot cron, bad wait: rc 2" 2 "$rc"; has "boot cron, bad wait: says so" "not whole seconds" "$out"
out=$(BROWSER_PROFILES_ALLOW_WORKTREE=1 MCP_BOT_PROFILES="$T_TMP/none.tsv" bash "$BC" 2>&1); rc=$?
eq "boot cron, no registry: rc 0" 0 "$rc"; has "boot cron, no registry: NONE" "NONE" "$out"
has "boot cron: waits 4 h by default" "wait up to 14400s" "$out"

t_done
