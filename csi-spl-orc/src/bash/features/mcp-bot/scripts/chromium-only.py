#!/usr/bin/env python3
"""chromium-only.py - an agent's browser MCP config runs Chromium, never Google Chrome.

Owner HUM-10, msg 80caa015 (2026-12-21): "YOU MUST USE ONLY CHROMIUM MCP
INSTANCES NOT CHROME" (focus stealing; fleet-rules-index.md section 2).

  chromium-only.py [--apply] [--require-bin] --bin BIN FILE...

For each @playwright/mcp config FILE whose browser.browserName is chromium (or
unset): a Google Chrome or Edge launchOptions.channel (chrome, chrome-beta,
msedge, ...) is dropped, and an executablePath that is missing or names Google
Chrome becomes BIN. A config already on Chromium is left byte for byte.

  --apply        write the file; without it nothing is written (PLAN lines)
  --require-bin  the executablePath each FILE ends with must be an executable
                 file (the launcher, before a start); else nothing is written

One line per change: PLAN|FIX <file> <what>. Exit 0 done, 8 BIN is Google
Chrome (refused, nothing written), 9 the Chromium binary is missing (with
--require-bin), 1 a file could not be read or written.
"""

import argparse
import json
import os
import sys

CHROME_CHANNELS = ("chrome", "msedge")


def is_google_chrome(path):
    """True when path is, or resolves to, a Google Chrome binary.

    Google Chrome lives under /opt/google/ or is named google-chrome*. A bare
    "chrome" is NOT Google Chrome by its name alone: Chromium's own builds
    name their binary chrome too (the GitHub runner's /usr/bin/chromium ->
    /usr/local/share/chromium/chrome-linux/chrome, Playwright's
    chromium-*/chrome-linux/chrome), so it counts only under /opt/google/.
    """
    if not path:
        return False
    for p in (path, os.path.realpath(path)):
        if "/opt/google/" in p or os.path.basename(p).startswith("google-chrome"):
            return True
    return False


def fix(cfg, bin_path):
    """Make cfg run bin_path; return the list of changes (empty = already Chromium)."""
    b = cfg.setdefault("browser", {})
    if b.get("browserName", "chromium") != "chromium":
        return []
    lo = b.setdefault("launchOptions", {})
    changes = []
    ch = str(lo.get("channel", ""))
    if ch.startswith(CHROME_CHANNELS):
        del lo["channel"]
        changes.append("drop channel %s" % ch)
    exe = lo.get("executablePath")
    if not exe or is_google_chrome(exe):
        lo["executablePath"] = bin_path
        changes.append("executablePath %s -> %s" % (exe or "<none>", bin_path))
    return changes


def runnable(path):
    return os.path.isfile(path) and os.access(path, os.X_OK)


def write_atomic(path, cfg):
    tmp = "%s.tmp-%d" % (path, os.getpid())
    with open(tmp, "w") as f:
        json.dump(cfg, f, indent=2)
        f.write("\n")
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--require-bin", action="store_true")
    ap.add_argument("files", nargs="+")
    a = ap.parse_args()
    if is_google_chrome(a.bin):
        print(
            "REFUSED %s is Google Chrome: agent browsers run Chromium only"
            " (owner msg 80caa015)" % a.bin
        )
        return 8
    verb = "FIX" if a.apply else "PLAN"
    rc = 0
    for p in a.files:
        try:
            with open(p) as f:
                cfg = json.load(f)
            changes = fix(cfg, a.bin)
            exe = cfg["browser"].get("launchOptions", {}).get("executablePath", "")
            if a.require_bin and exe and not runnable(exe):
                print(
                    "REFUSED no Chromium at %s: install chromium, never fall back"
                    " to Google Chrome (owner msg 80caa015)" % exe
                )
                return 9
            for c in changes:
                print("%s %s %s" % (verb, p, c))
            if a.apply and changes:
                write_atomic(p, cfg)
        except (OSError, ValueError) as e:
            print("SKIP %s %s" % (p, type(e).__name__))
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main())
