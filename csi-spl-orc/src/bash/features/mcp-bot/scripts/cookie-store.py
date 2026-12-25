#!/usr/bin/env python3
"""cookie-store.py - which key a Chromium profile's secrets are sealed with.

Usage: cookie-store.py <profile dir>
Counts the sealed rows of every file profile-to-basic.py re-seals, under
<profile>/Default: Cookies, Login Data and Login Data For Account (SPL-9101:
a profile with v10 cookies but a v11 Login Data row read basic before and
was never re-sealed). Prints one word: `libsecret` (any row of them sealed
with the desktop keyring's key, prefix v11), `basic` (only v10, Chromium's
built-in key) or `empty` (none of the files yet, or no row). Exit 0; 2 on a
bad argument; 3 when a store cannot be read.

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


# file under <profile>/Default -> (table, column) holding sealed values; the
# same list as profile-to-basic.py's SEALED
SEALED = (
    ("Cookies", "cookies", "encrypted_value"),
    ("Login Data", "logins", "password_value"),
    ("Login Data For Account", "logins", "password_value"),
)


def store_of(profile):
    any_row = False
    for name, table, col in SEALED:
        db = os.path.join(profile, "Default", name)
        if not os.path.exists(db):
            continue
        con = sqlite3.connect("file:%s?immutable=1" % db, uri=True)
        try:
            rows = con.execute(
                "SELECT substr(%s, 1, 3), count(*) FROM %s GROUP BY 1" % (col, table)
            ).fetchall()
        finally:
            con.close()
        if {bytes(p or b"")[:3]: n for p, n in rows}.get(b"v11"):
            return "libsecret"
        any_row = any_row or bool(rows)
    return "basic" if any_row else "empty"


def main(argv):
    if len(argv) != 2 or not os.path.isdir(argv[1]):
        print("usage: cookie-store.py <profile dir>", file=sys.stderr)
        return 2
    try:
        print(store_of(argv[1]))
    except sqlite3.Error as e:
        print("cookie-store: cannot read a store: %s" % e, file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
