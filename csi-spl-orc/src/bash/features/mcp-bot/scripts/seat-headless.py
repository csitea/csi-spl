#!/usr/bin/env python3
"""seat-headless.py - make the live browser MCP configs of agent seats headless.

SPL-8422 (owner, 2026-12-18: "WHY YOU KEEP STEALING MY FOCUS"). The launchers
now write every seat config headless; this rewrites the configs already on a
box, the way do_spl_mcp_seat_headless runs it:

  --run-dir DIR   @playwright/mcp configs (DIR/mcp-config*.json): set
                  browser.launchOptions.headless = true where it is not
  --base FILE     a base config (mcp-config.json, mcp-config-chrome.json): same
  --seat FILE     an agent CLI's MCP config (claude, agy, qwen): drop every
                  mcpServers entry that drives the owner's browser, i.e. runs
                  @playwright/mcp --extension, the extension launcher
                  mcp-start-chromium-ext.sh, or names the owner's Chrome or
                  Chromium profile (.config/google-chrome, .config/chromium)
  --apply         write; without it nothing is written (dry run)

One line per finding (PLAN or FIX), then the before / after counts. Values
(args, env, tokens) are never printed: an entry is named by its server key.
A dropped seat entry is kept in FILE.bak-<ts>, same mode as FILE.
Exit 0 on success, 1 when a file could not be read or written.
"""

import argparse
import glob
import json
import os
import sys
import time

OWNER_PROFILES = ("/.config/google-chrome", "/.config/chromium")


def load(path):
    with open(path) as f:
        return json.load(f)


def write_atomic(path, data, backup=False):
    st = os.stat(path)
    if backup:
        bak = "%s.bak-%s" % (path, time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()))
        with open(path, "rb") as src, open(bak, "wb") as dst:
            dst.write(src.read())
        os.chmod(bak, st.st_mode & 0o777)
    tmp = "%s.tmp-%d" % (path, os.getpid())
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.chmod(tmp, st.st_mode & 0o777)
    os.replace(tmp, path)


def is_headed(cfg):
    lo = (
        cfg.get("browser", {}).get("launchOptions", {}) if isinstance(cfg, dict) else {}
    )
    return lo.get("headless") is not True


def owner_browser(entry):
    """True when an MCP server entry drives the owner's browser."""
    if not isinstance(entry, dict):
        return False
    words = [str(entry.get("command", ""))] + [
        str(a) for a in entry.get("args", []) or []
    ]
    for w in words:
        if w == "--extension" or w.endswith("mcp-start-chromium-ext.sh"):
            return True
        if any(p in w for p in OWNER_PROFILES):
            return True
    return False


def server_maps(d):
    """Every mcpServers dict in d, top level and nested (claude projects)."""
    if isinstance(d, dict):
        for k, v in d.items():
            if k == "mcpServers" and isinstance(v, dict):
                yield v
            else:
                yield from server_maps(v)
    elif isinstance(d, list):
        for v in d:
            yield from server_maps(v)


def browser_configs(run_dir, bases):
    files = (
        sorted(glob.glob(os.path.join(run_dir, "mcp-config*.json"))) if run_dir else []
    )
    return files + [b for b in bases if os.path.exists(b)]


def count(run_dir, bases, seats):
    headed = ext = 0
    for p in browser_configs(run_dir, bases):
        try:
            headed += is_headed(load(p))
        except (OSError, ValueError):
            pass
    for p in seats:
        try:
            ext += sum(
                owner_browser(e) for m in server_maps(load(p)) for e in m.values()
            )
        except (OSError, ValueError):
            pass
    return headed, ext


def fix_browser(p, apply, verb):
    cfg = load(p)
    if not is_headed(cfg):
        return 0
    print("%s headed %s" % (verb, p))
    if apply:
        cfg.setdefault("browser", {}).setdefault("launchOptions", {})["headless"] = True
        write_atomic(p, cfg)
    return 1


def fix_seat(p, apply, verb):
    d = load(p)
    dropped = 0
    for m in server_maps(d):
        for name in [n for n, e in m.items() if owner_browser(e)]:
            print("%s drop-owner-browser %s %s" % (verb, p, name))
            del m[name]
            dropped += 1
    if apply and dropped:
        write_atomic(p, d, backup=True)
    return dropped


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-dir")
    ap.add_argument("--base", action="append", default=[])
    ap.add_argument("--seat", action="append", default=[])
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
    verb = "FIX" if a.apply else "PLAN"
    seats = [s for s in a.seat if os.path.exists(s)]
    before = count(a.run_dir, a.base, seats)
    rc = 0
    planned = [0, 0]
    for p in browser_configs(a.run_dir, a.base):
        try:
            planned[0] += fix_browser(p, a.apply, verb)
        except (OSError, ValueError) as e:
            print("SKIP %s %s" % (p, type(e).__name__))
            rc = 1
    for p in seats:
        try:
            planned[1] += fix_seat(p, a.apply, verb)
        except (OSError, ValueError) as e:
            print("SKIP %s %s" % (p, type(e).__name__))
            rc = 1
    after = (
        count(a.run_dir, a.base, seats)
        if a.apply
        else (before[0] - planned[0], before[1] - planned[1])
    )
    print(
        "headed: before=%d after=%d%s"
        % (before[0], after[0], "" if a.apply else " (planned)")
    )
    print(
        "owner-browser seat entries: before=%d after=%d%s"
        % (before[1], after[1], "" if a.apply else " (planned)")
    )
    return rc


if __name__ == "__main__":
    sys.exit(main())
