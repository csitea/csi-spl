#!/usr/bin/env python3
"""Take one site out of steps.021-firebase-hosted-sites.sites (spec 203 B6).

wdel-site-cnf-del.py <dir>/<env>.env.yaml <site>

Edits lines in place, so every other byte of the cnf stays. The site leaves
<env>.env.yaml and <dir>/all.env.yaml. all.env.yaml is merged under every env:
when another env file still lists the site, the keys only all.env.yaml held
move into that entry first, and that env's name is printed (render it too).
"""

import glob
import os
import re
import sys

STEP, SITES, SITE, KEY = "    ", "      ", "        ", "          "


def find(lines, site):
    """(line of `sites:`, first and past-last line of the entry) or Nones."""
    top = [
        i
        for i, l in enumerate(lines)
        if re.match(STEP + r"021-firebase-hosted-sites:\s*$", l)
    ]
    if len(top) > 1:
        sys.exit("ERR 021-firebase-hosted-sites is listed twice")
    head = start = None
    for i in range(top[0] + 1, len(lines)) if top else ():
        line = lines[i]
        if re.match(r" {0,4}\S", line) or (
            start is not None and re.match(r" {0,8}\S", line)
        ):
            return head, start, i
        if re.match(SITES + r"sites:\s*$", line):
            head = i
        elif head is not None and re.match(SITE + re.escape(site) + r":\s*$", line):
            start = i
    return head, start, len(lines)


def cut(lines, site):
    """Removes the entry; returns its key lines."""
    head, start, end = find(lines, site)
    if start is None:
        return []
    while not lines[end - 1].strip():
        end -= 1
    body = lines[start + 1 : end]
    del lines[start:end]
    if not (head + 1 < len(lines) and re.match(SITE + r"\S", lines[head + 1])):
        lines[head] = SITES + "sites: {}"
    return body


def main():
    path, site = sys.argv[1:]
    files = {
        p: open(p, encoding="utf-8").read().split("\n")
        for p in glob.glob(os.path.join(os.path.dirname(path), "*.env.yaml"))
    }
    shared = os.path.join(os.path.dirname(path), "all.env.yaml")
    cut(files[path], site)
    body = cut(files[shared], site) if shared in files else []
    for p, lines in sorted(files.items()):
        _, start, _ = find(lines, site)
        if p in (path, shared) or start is None or not body:
            continue
        have = {l.split(":")[0] for l in lines[start + 1 : find(lines, site)[2]]}
        lines[start + 1 : start + 1] = [
            l
            for l in body
            if re.match(KEY + r"[a-z_]+:", l) and l.split(":")[0] not in have
        ]
        print(os.path.basename(p).split(".")[0])
    for p, lines in files.items():
        with open(p, "w", encoding="utf-8") as f:
            f.write("\n".join(lines))


main()
