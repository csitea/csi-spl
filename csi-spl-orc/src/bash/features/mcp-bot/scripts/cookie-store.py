#!/usr/bin/env python3
"""cookie-store.py - which key a Chromium profile's cookies are sealed with.

Usage: cookie-store.py <profile dir>
Prints one word: `libsecret` (any cookie sealed with the desktop keyring's
key, prefix v11), `basic` (only v10, Chromium's built-in key) or `empty` (no
cookie store yet, or no cookie). Exit 0; 2 on a bad argument; 3 when the
store cannot be read.

Why (SPL-9074, measured on the box 2026-12-22, n=2): a profile whose cookies
are v11 and that is then opened with --password-store=basic (or with no
desktop session, where Chromium falls back to basic on its own) cannot unseal
them and DELETES them from disk: every sign-in is gone. A v10 cookie is read
under both stores. So a profile holding any v11 cookie is first re-sealed as
v10 (profile-to-basic.py, with the unlocked keyring), then opened with
--password-store=basic; profiles-relaunch.sh starts none whose re-seal
failed, and none whose store this script cannot read (exit 3).

Reads only the 3-byte version prefix of each sealed value, opened read-only
and immutable (a running browser is not disturbed); never a value, name or
host.
"""

import os
import sqlite3
import sys


def store_of(profile):
    db = os.path.join(profile, "Default", "Cookies")
    if not os.path.exists(db):
        return "empty"
    con = sqlite3.connect("file:%s?immutable=1" % db, uri=True)
    try:
        rows = con.execute(
            "SELECT substr(encrypted_value, 1, 3), count(*) FROM cookies GROUP BY 1"
        ).fetchall()
    finally:
        con.close()
    prefixes = {bytes(p or b"")[:3]: n for p, n in rows}
    if prefixes.get(b"v11"):
        return "libsecret"
    return "basic" if rows else "empty"


def main(argv):
    if len(argv) != 2 or not os.path.isdir(argv[1]):
        print("usage: cookie-store.py <profile dir>", file=sys.stderr)
        return 2
    try:
        print(store_of(argv[1]))
    except sqlite3.Error as e:
        print("cookie-store: cannot read the cookie store: %s" % e, file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
