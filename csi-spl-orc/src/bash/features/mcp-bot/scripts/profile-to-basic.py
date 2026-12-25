#!/usr/bin/env python3
"""profile-to-basic.py - re-seal a Chromium profile's keyring (v11) secrets
with Chromium's built-in key (v10), so the profile opens with
--password-store=basic and keeps its sign-ins (SPL-9074).

Usage: profile-to-basic.py <profile dir> [--apply]
Without --apply it only counts. Prints one line of counts, never a value,
a cookie name or a host:
  hosts=<n> basic_hosts=<n> v10=<n> v11=<n> migrated=<n> failed=<n> store=<basic|libsecret|empty>
(hosts: cookie hosts; basic_hosts: those a basic start can read, i.e. with
a cookie not sealed v11; v10 / v11, migrated and failed count every sealed
row of every file in SEALED under <profile>/Default: Cookies, Login Data and
Login Data For Account. store= is libsecret when any of them holds a v11
row, so a profile whose cookies are v10 but whose Login Data is v11 is
re-sealed too (SPL-9101).)
Exit 0 done (or nothing to do); 2 bad argument or the profile's browser runs;
3 a store cannot be read; 4 v11 rows and the login keyring is locked or has
no session bus; 5 a v11 row did not unseal with the keyring's key (nothing
written for that file); 6 a python module it needs is missing (secretstorage
for the keyring, cryptography for AES: the Debian packages
python3-secretstorage and python3-cryptography); nothing written.

Why: the owner runs every agent profile without the keyring (HUM-10, t1
a5cb0407, msgs ae09d7c9, 600288e5; poll 592e7bbb answer A). A v11 profile
opened with basic DELETES the cookies it cannot unseal (measured 2026-12-22,
n=2). Chromium's Linux seal: AES-128-CBC, IV 16 spaces, key
PBKDF2-HMAC-SHA1(password, "saltysalt", 1 iteration, 16 bytes); v10's
password is the built-in "peanuts", v11's is the keyring item
application=chromium. Re-sealing keeps the plaintext as it is (the 32-byte
host hash Chromium puts in front of a cookie included). A row counts as
unsealed only when its padding is valid AND, in a Cookies store of meta
version 24 or more, its plaintext starts with sha256(host_key): the padding
check alone lets a wrong key through about 1 time in 256.

Each file is changed in one sqlite transaction, only after every v11 row of
it unsealed; no copy of a value is written anywhere else. Run as the desktop
user, with DBUS_SESSION_BUS_ADDRESS pointing at the session bus.
"""

import hashlib
import importlib
import os
import sqlite3
import sys

# file under <profile>/Default -> (table, column) holding sealed values
SEALED = (
    ("Cookies", "cookies", "encrypted_value"),
    ("Login Data", "logins", "password_value"),
    ("Login Data For Account", "logins", "password_value"),
)
IV = b" " * 16
# module -> the Debian package that provides it
MODULES = (
    ("cryptography.hazmat.primitives.ciphers", "python3-cryptography"),
    ("secretstorage", "python3-secretstorage"),
)


class MissingModule(Exception):
    """A python module the re-seal needs is not installed (exit 6)."""


def _need(module):
    """Imports module; raises MissingModule naming its package."""
    try:
        return importlib.import_module(module)
    except ImportError:
        raise MissingModule(dict(MODULES)[module]) from None


def _key(password):
    return hashlib.pbkdf2_hmac("sha1", password, b"saltysalt", 1, 16)


def _keyring_password():
    """The keyring's Chromium password, or None when locked / no bus;
    MissingModule without secretstorage (else every v11 profile would read as
    "keyring locked" and the boot run would wait 4 h for nothing)."""
    secretstorage = _need("secretstorage")
    try:
        bus = secretstorage.dbus_init()
        col = secretstorage.get_default_collection(bus)
        if col.is_locked():
            return None
        for item in col.search_items({"application": "chromium"}):
            return item.get_secret()
    except Exception:  # noqa: BLE001 - no bus, no service: same answer
        return None
    return None


def _cipher(key):
    c = _need("cryptography.hazmat.primitives.ciphers")
    return c.Cipher(c.algorithms.AES(key), c.modes.CBC(IV))


def _unseal(key, blob):
    d = _cipher(key).decryptor()
    raw = d.update(blob[3:]) + d.finalize()
    pad = raw[-1] if raw else 0
    if not 1 <= pad <= 16 or raw[-pad:] != bytes([pad]) * pad:
        raise ValueError("bad padding")
    return raw[:-pad]


def _seal(key, plain):
    pad = 16 - len(plain) % 16
    e = _cipher(key).encryptor()
    return b"v10" + e.update(plain + bytes([pad]) * pad) + e.finalize()


def _browser_runs(profile):
    try:
        pid = os.readlink(os.path.join(profile, "SingletonLock")).rsplit("-", 1)[1]
        with open("/proc/%s/cmdline" % pid, "rb") as f:
            return ("--user-data-dir=" + profile).encode() in f.read().split(b"\0")
    except (OSError, IndexError):
        return False


def _ro(db):
    return sqlite3.connect("file:%s?immutable=1" % db, uri=True)


def _count(con, table, col):
    rows = con.execute(
        "SELECT substr(%s, 1, 3), count(*) FROM %s GROUP BY 1" % (col, table)
    ).fetchall()
    by = {bytes(p or b""): n for p, n in rows}
    return by.get(b"v10", 0), by.get(b"v11", 0)


def _host_hashed(con, table):
    """True when the store's plaintexts start with sha256(host_key): the
    cookies table from meta version 24 on, as Chromium writes it."""
    if table != "cookies":
        return False
    try:
        row = con.execute("SELECT value FROM meta WHERE key = 'version'").fetchone()
    except sqlite3.OperationalError:  # no meta table: an old or a test store
        return False
    return bool(row) and int(row[0]) >= 24


def _unseal_row(key, blob, host, hashed):
    """-> plaintext; ValueError on a wrong key. The padding check alone
    passes a wrong-key block about 1 time in 256; the host hash does not."""
    plain = _unseal(key, blob)
    if hashed and plain[:32] != hashlib.sha256(host.encode()).digest():
        raise ValueError("host hash")
    return plain


def _migrate_file(db, table, col, v11_key):
    """-> (migrated, failed) for one store file; writes only when all unseal."""
    con = sqlite3.connect(db)
    try:
        basic, new = _key(b"peanuts"), []
        hashed = _host_hashed(con, table)
        sel = "SELECT rowid, %s, %s FROM %s WHERE substr(%s, 1, 3) = X'763131'" % (
            col,
            "host_key" if hashed else "''",
            table,
            col,
        )
        for rowid, blob, host in con.execute(sel).fetchall():
            try:
                plain = _unseal_row(v11_key, bytes(blob), host, hashed)
                new.append((_seal(basic, plain), rowid))
            except ValueError:
                return 0, 1
        with con:
            con.executemany("UPDATE %s SET %s = ? WHERE rowid = ?" % (table, col), new)
        return len(new), 0
    finally:
        con.close()


def _files(profile):
    out = [(os.path.join(profile, "Default", f), t, col) for f, t, col in SEALED]
    return [x for x in out if os.path.exists(x[0])]


def _cookie_hosts(profile):
    """-> (cookie hosts, those with a cookie not sealed v11)."""
    db = os.path.join(profile, "Default", "Cookies")
    if not os.path.exists(db):
        return 0, 0
    con = _ro(db)
    try:
        hosts = con.execute("SELECT count(DISTINCT host_key) FROM cookies").fetchone()[
            0
        ]
        basic = con.execute(
            "SELECT count(DISTINCT host_key) FROM cookies"
            " WHERE substr(encrypted_value, 1, 3) <> X'763131'"
        ).fetchone()[0]
        return hosts, basic
    finally:
        con.close()


def _sealed_counts(profile):
    """-> [(db, table, col, v10, v11)] for every sealed file present."""
    out = []
    for db, t, col in _files(profile):
        con = _ro(db)
        try:
            out.append((db, t, col) + _count(con, t, col))
        finally:
            con.close()
    return out


def migrate(profile, apply):
    """-> (exit code, counts dict)."""
    c = {"migrated": 0, "failed": 0}
    todo = [(db, t, col) for db, t, col, _, v11 in _sealed_counts(profile) if v11]
    rc = 0
    if todo and apply:
        _need("cryptography.hazmat.primitives.ciphers")
        pw = _keyring_password()
        if pw is None:
            rc = 4
        else:
            for db, t, col in todo:
                done, failed = _migrate_file(db, t, col, _key(pw))
                c["migrated"] += done
                c["failed"] += failed
                rc = 5 if failed else rc
    c["hosts"], c["basic_hosts"] = _cookie_hosts(profile)
    counts = _sealed_counts(profile)
    c["v10"] = sum(x[3] for x in counts)
    c["v11"] = sum(x[4] for x in counts)
    return rc, c


def main(argv):
    args = [a for a in argv[1:] if a != "--apply"]
    if len(args) != 1 or not os.path.isdir(args[0]):
        print("usage: profile-to-basic.py <profile dir> [--apply]", file=sys.stderr)
        return 2
    profile = os.path.abspath(args[0])
    if "--apply" in argv and _browser_runs(profile):
        print("profile-to-basic: its browser runs: stop it first", file=sys.stderr)
        return 2
    try:
        rc, c = migrate(profile, "--apply" in argv)
    except sqlite3.Error as e:
        print("profile-to-basic: cannot read a store: %s" % e, file=sys.stderr)
        return 3
    except MissingModule as e:
        print(
            "profile-to-basic: a python module is missing: install %s" % e,
            file=sys.stderr,
        )
        return 6
    store = "libsecret" if c["v11"] else ("basic" if c["v10"] else "empty")
    print(
        "hosts=%d basic_hosts=%d v10=%d v11=%d migrated=%d failed=%d store=%s"
        % (
            c["hosts"],
            c["basic_hosts"],
            c["v10"],
            c["v11"],
            c["migrated"],
            c["failed"],
            store,
        )
    )
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
