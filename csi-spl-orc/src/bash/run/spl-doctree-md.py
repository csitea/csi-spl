#!/usr/bin/env python3
"""The Markdown side of the qto doc <-> md file round trip.

Helper of do_spl_doctree_import_md and do_spl_doctree_export_md; run by them,
never by hand. Its verbs:

  split <md> <out dir>
      An md page (an optional YAML front matter, one '# ' title, a preamble,
      then '## ' .. '###### ' sections) cut into what the import writes:
      <out>/title, <out>/preamble.md, <out>/front_matter.yml (only when the
      page has one), <out>/no_title (only when it has no title line, below)
      and per section <out>/NNNN.body.md, plus one TSV line per
      section on stdout: level, outline ('-' = unnumbered; '1.' = the author
      wrote '## 1. x', the qto item gets attrs.outline_dot and the export
      writes the dot back, SPL-1900), title, body file ('' = none), gaps
      ('tight' = no blank line under the heading: attrs.tight; 'tight_end' =
      none after its text: attrs.tight_end; comma-separated, '' = both), own
      (the author's number where it is not the one the qto doc derives, ''
      = the same: a section 0, a gap, a restart; the item keeps it as
      written in attrs.outline_author and is never renumbered, since other
      docs cite it, SPL-2024). A body is the section's lines as written,
      less the one blank line under its heading and the one before the
      next: its other blank lines and its first line's indent stay (the
      export writes them back, SPL-1900), each line newline-ended. A
      "generated from qto doc" line in the preamble (a page that is already
      an export) is dropped: compose writes the new one.
      The page's pictures (gap G6, SPL-2201, spec 137 unified-fs.md section
      7): every '![..](target)' outside code fences and inline code spans
      whose target is a path, not a URL, must be '<doc>.assets/NN-name.ext'
      next to the page and exist; <out>/assets lists each once, in page
      order, as its path TAB its file. Refused (exit 1), naming every bad
      link: a target off that layout, or a missing file.
      A section is numbered ('## 1. x', '### 1.1 y') or not ('## Overview':
      the qto item gets attrs.numbered false and no outline number); a
      heading under an unnumbered one is unnumbered too, its text kept whole
      as the title. A page has a title line when it opens (its first line
      with text) on a '# ' heading, and a later '# ' line is text; else
      (standard md, SPL-2024) the title is the file name, <out>/no_title holds the md
      heading of a top-level section ('#' when the page has '# ' sections,
      else '##'; the root gets attrs.no_title, and attrs.h1_sections for
      '#') and the export writes no title line. Refused (exit 1): a heading
      that skips a level, and a file named <stem>.<lang>.md: it is a
      translation's export, never a source (spec 202 section 7.1).

  compose <head.json> <root read.json> <export.md> <doc id> <workspace> [<source id> <lang>]
      The md file the export writes: the front matter (the hidden root's
      attrs.front_matter), the title, the "generated from" line (it names
      the doc and its workspace, `system` for the repo tree, SPL-3541), then
      `spool doctree export` (which opens with the preamble, the root's body;
      added here when an older spool left it out) with every heading one
      level down (outside code fences), so the sections are '##' under the
      page's '#'. A root with attrs.no_title gets no title line, and with
      attrs.h1_sections its headings stay as exported ('#'). An imported
      wiki page (its root's attrs.wiki.wiki_all_heading_levels, a list of
      levels 1..6, CSI-152) gets its wiki heading levels back instead: the
      k-th heading outside fences is written with the k-th level's '#'s; a
      heading past the list, or a root without a valid list, is shifted as
      above. A wiki macro the import kept on the root
      (attrs.wiki.wiki_macros, each {"at": k, "storage": "<ac:structured-macro
      ...>"}, k = the wiki headings before it, SPL-7774) is written back as
      its one storage line at the end of section k (0 = after the preamble, a
      k past the last section = at the end), so the wiki writer turns it back
      into the macro; a line the export already has is not written twice, and
      an entry that is not one single-line ac:structured-macro at a whole
      k >= 0 is skipped. It ends as
      the md did (SPL-1900): the last section's trailing blank lines, or
      no final newline (attrs.tight_end), come from the read, since the
      export reaches compose with its trailing newlines cut; one newline
      otherwise. Byte-stable. With a source id and a language the doc is
      that source's translation (spec 202 row X1): the generated-from line
      says so, and each anchor is the source item's (attrs.translation_of),
      so a section link lands in every language.

  langs <languages>
      The map's fourth column, comma-separated, as one language code per
      line, each once. Refused (exit 1): a code not in LANGS.

  translations <languages>
      Of the hub's translations answer on stdin (empty = none readable), one
      TSV line per language: the code, the published translation's doc id or
      '-', and why it is left out.

  prompt <export.md>
      The text of a .txt map row (spec 200 section 6.3, SPL-8819): the lines
      of the one fenced code block in the one section titled Prompt, numbered
      or not. Refused (exit 1): no or two such sections, no or two blocks, a
      fence left open. A sub-section's blocks are not read.

  assets <root read.json>
      The picture paths the doc's root names (attrs.assets), one per line,
      each checked against the layout: what the export writes back.

  foreign-assets <root read.json> <own folder/>
      Why a translation may not be exported, '' when it may (spec 202 row X1):
      the pictures its root names that its source's root read (stdin) names
      at the same path with another sha256, or that its source does not name
      and that are not below its own folder (<stem>.<lang>.assets/), one line.

  asset-write <asset-get.json> <dest file>
      One picture as `spool doctree asset-get` printed it (base64, sha256)
      written to dest, byte for byte; dest is left as it is when it holds
      those bytes. Prints "written" or "unchanged". Refused: a sha256 that
      does not match the bytes.

  sections <md> <export md>
      The compare's section check (QTO_CHECK=1, SPL-6758): every heading
      line outside code fences that one file has and the other lacks (a
      heading the page has twice and the export once counts once), one TSV
      line each: "md" or "doc", its line number, the heading line. The diff
      head the compare prints shows only the first hunks; this names a whole
      section the qto doc has no item for, wherever it is on the page.

Code fences are tracked by their opening run (CommonMark): a fence opened by
'````' closes only on a '````' or longer line of the same character, so a
'```' inside it is text.
"""

import base64
import hashlib
import json
import os
import re
import sys

# the hub's languages (cnf env.i18n.locales, internal/i18n Supported)
LANGS = "bg fi ru en sv he tr mk el lt et lv sr ro uk sk pl es nl".split()
TRANSLATION = re.compile(r"\.(%s)\.md$" % "|".join(LANGS))
HEAD = re.compile(r"^(#{1,6}) (.*)$")
# a kept wiki macro's storage XHTML (SPL-7774): one ac:structured-macro, one line
MACRO = re.compile(r"^<ac:structured-macro\b[^\n]*?(?:/>|</ac:structured-macro>)$")
NUM = re.compile(r"^(\d+(?:\.\d+)*)(\.?) +(.+)$")
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
FM_END = ("---", "...")
# compose's generated-from line; split drops it from a page that is an export,
# in its old form (no "Workspace `<ws>`.") too
STAMP = re.compile(r"^> Generated from qto doc `[^`]+`; edit it there\.")
# compose's section anchor (spec 138 G4), the line before each heading: the
# WUI's link #ws-doc-<item id> lands in the md too; split drops it
ANCHOR = re.compile(r'^<a id="ws-doc-[^"]+"></a>$')
# a picture link and its target (an optional <..> and "title" around it)
PIC = re.compile(r'!\[[^\]\n]*\]\(\s*<?([^\s)<>]+)>?(?:\s+"[^"]*")?\s*\)')
# a target that is a URL or an anchor, not a path: left to the reader
URLISH = re.compile(r"^([A-Za-z][A-Za-z0-9+.-]*:|/|#)")
# the layout (unified-fs.md section 7); the hub checks the same (store.DocAssetPath)
ASSET = re.compile(
    r"^([A-Za-z0-9][A-Za-z0-9._-]{0,199})\.assets/[0-9]{2}-[a-z0-9]+(-[a-z0-9]+)*\.(png|jpg|jpeg|gif|webp)$"
)
BACKTICKS = re.compile(r"`+")


class Fences:
    """Whether a line is inside a code fence; feed every line in order."""

    def __init__(self):
        self.open = ""

    def inside(self, line):
        """True when line is in a fence or is one of its fence lines."""
        m = FENCE.match(line)
        if not self.open:
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                self.open = m.group(1)
                return True
            return False
        if (
            m
            and m.group(1)[0] == self.open[0]
            and len(m.group(1)) >= len(self.open)
            and not m.group(2).strip()
        ):
            self.open = ""
        return True


def front_matter(lines):
    """(the YAML between the page's opening '---' and its end line, the rest)."""
    if not lines or lines[0].rstrip() != "---":
        return None, lines
    for i in range(1, len(lines)):
        if lines[i].rstrip() in FM_END:
            return "\n".join(lines[1:i]), lines[i + 1 :]
    return None, lines


def heading_levels(lines):
    """The md levels of the page's headings outside fences, in order."""
    fences = Fences()
    return [
        len(m.group(1))
        for m in (None if fences.inside(line) else HEAD.match(line) for line in lines)
        if m
    ]


def has_title(lines):
    """True when the page opens (its first line with text) on a '# ' line."""
    first = next((line for line in lines if line.strip()), "")
    return bool(HEAD.match(first)) and first.startswith("# ")


def code_spans_out(line):
    """The line with each inline code span (CommonMark: a run of n backticks
    up to the next run of exactly n) blanked, so a picture written as code,
    `![alt](url)`, is text and not a link."""
    out, at = [], 0
    runs = list(BACKTICKS.finditer(line))
    i = 0
    while i < len(runs):
        m = runs[i]
        close = next(
            (
                j
                for j in range(i + 1, len(runs))
                if len(runs[j].group()) == len(m.group())
            ),
            None,
        )
        if close is None:
            i += 1
            continue
        out.append(line[at : m.start()])
        out.append(" " * (runs[close].end() - m.start()))
        at = runs[close].end()
        i = close + 1
    out.append(line[at:])
    return "".join(out)


def pictures(md_path, lines):
    """The page's picture paths, each once in page order, with their files;
    exits with every bad link named when one is off the layout or missing."""
    stem = os.path.splitext(os.path.basename(md_path))[0]
    here = os.path.dirname(os.path.abspath(md_path))
    found, bad, fences = {}, [], Fences()
    for n, line in enumerate(lines, 1):
        if fences.inside(line):
            continue
        for m in PIC.finditer(code_spans_out(line)):
            target = m.group(1)
            if URLISH.match(target) or target in found:
                continue
            a = ASSET.match(target)
            if not a or a.group(1) != stem:
                bad.append(f"line {n}: {target} is not {stem}.assets/NN-name.ext")
            elif not os.path.isfile(os.path.join(here, target)):
                bad.append(f"line {n}: {target} does not exist next to the page")
            else:
                found[target] = os.path.join(here, target)
    if bad:
        sys.exit(
            f"FATAL {md_path}: a picture must be {stem}.assets/NN-name.ext next to the page "
            "(spec 137 unified-fs.md section 7): " + "; ".join(bad)
        )
    return found


def langs(column):
    """The codes of the map's fourth column, each once, in its order."""
    out = [c.strip() for c in column.split(",") if c.strip()]
    for code in out:
        if code not in LANGS:
            raise ValueError(f"{code!r} is not a language code, one of {LANGS}")
    return list(dict.fromkeys(out))


def translations(column):
    raw = sys.stdin.read().strip()
    rows = json.loads(raw)["translations"] if raw else []
    have = {t["lang"]: t for t in rows}
    for lang in langs(column):
        t, why = have.get(lang), ""
        if not raw:
            why = "this caller may not read the document's translations"
        elif not t:
            why = f"there is no {lang} translation this caller may see"
        elif t["state"] != "published":
            why = f"the {lang} translation is a {t['state']}, not published"
        elif not t["on"]:
            why = f"{lang} is turned off for this workspace's documents"
        print(lang, "-" if why else t["doc_id"], why, sep="\t")


def split(md_path, out):
    if TRANSLATION.search(md_path):
        sys.exit(f"FATAL {md_path} is a translation (its name says so), not a source")
    fm, lines = front_matter(open(md_path, encoding="utf-8").read().split("\n"))
    levels = heading_levels(lines)
    # a title line: the page opens on '# '; else its sections start at its
    # top heading ('#' when it has any, else '##')
    titled = has_title(lines)
    top = 2 if titled or 1 not in levels else 1
    title, sections, pre, cur, fences = None, [], [], None, Fences()
    for line in lines:
        m = None if fences.inside(line) else HEAD.match(line)
        if m and titled and title is None and len(m.group(1)) == 1:
            title = m.group(2).strip()
            continue
        if m and len(m.group(1)) >= top:
            body = cur["body"] if cur else pre
            if body and ANCHOR.match(body[-1]):
                body.pop()
            cur = section(m, top)
            sections.append(cur)
            continue
        (cur["body"] if cur else pre).append(line)
    if not titled:
        title = os.path.splitext(os.path.basename(md_path))[0]
    # a page that is already an export (a re-import into another tree, spec
    # 137 T030a) drops its old generated-from line: compose writes the new one
    pre = [line for line in pre if not STAMP.match(line)]
    check_outline(md_path, sections)
    pics = pictures(md_path, lines)
    os.makedirs(out, exist_ok=True)
    if pics:
        write(
            os.path.join(out, "assets"), "".join(f"{p}\t{f}\n" for p, f in pics.items())
        )
    write(os.path.join(out, "title"), title)
    write(os.path.join(out, "preamble.md"), "\n".join(pre).strip() + "\n")
    if fm is not None:
        write(os.path.join(out, "front_matter.yml"), fm)
    if not titled:
        write(os.path.join(out, "no_title"), "#" * top + "\n")
    for i, s in enumerate(sections, 1):
        lines = s["body"]
        tight = not lines or lines[0] != ""
        tight_end = bool("".join(lines).strip()) and lines[-1] != ""
        body, name = section_body(lines, tight), ""
        if body:
            name = os.path.join(out, f"{i:04d}.body.md")
            write(name, body)
        num = s["outline"] + ("." if s["dot"] else "") if s["outline"] else "-"
        gaps = ",".join(
            g for g, on in (("tight", tight), ("tight_end", tight_end)) if on
        )
        own = s["outline"] if s.get("own") else ""
        print("\t".join([str(s["level"]), num, s["title"], name, gaps, own]))


def section_body(lines, tight):
    """A section's body as the qto item stores it (SPL-1900): its lines less
    the blank line under the heading (none when tight) and, when it has text,
    the blank line that closes it, each line newline-ended. The export
    (cmd/spool docTreeBodyLines) frames it with those blank lines again, so a
    blank-line run at either edge and the first line's indent come back."""
    if not tight:
        lines = lines[1:]
    if lines and lines[-1] == "" and "".join(lines).strip():
        lines = lines[:-1]
    return "".join(line + "\n" for line in lines)


def section(m, top=2):
    text = m.group(2).strip()
    n = NUM.match(text)
    return {
        "level": len(m.group(1)) - top + 1,
        "outline": n.group(1) if n else None,
        "dot": bool(n and n.group(2)),
        "title": n.group(3).strip() if n else text,
        "text": text,
        "body": [],
    }


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def check_outline(md_path, sections):
    """Marks own the numbers that are not the outline the doc derives (1,
    1.1, 1.2, 2, ...): the item keeps the author's (attrs.outline_author).
    An unnumbered section is not counted among its siblings, and every
    section under it is unnumbered (the qto doc gives them no number)."""
    counts, numbered = [], [True]
    for s in sections:
        lvl = s["level"]
        if lvl > len(numbered):
            sys.exit(f"FATAL {md_path}: section '{s['text']}' skips a level")
        counts, numbered = counts[:lvl], numbered[:lvl]
        while len(counts) < lvl:
            counts.append(0)
        if s["outline"] is None or not numbered[-1]:
            s["outline"], s["title"], s["dot"] = None, s["text"], False
            numbered.append(False)
            continue
        counts[-1] += 1
        numbered.append(True)
        s["own"] = s["outline"] != ".".join(str(c) for c in counts)


def heading_text(it):
    """The export's heading text for one item, after the '#'s: its outline
    number when it has one ('1.' with attrs.outline_dot), its title."""
    num = it.get("outline") or ""
    if num and (it.get("attrs") or {}).get("outline_dot") is True:
        num += "."
    return (num + " " if num else "") + (it.get("title") or "Untitled")


def first_heading(items):
    """The export's line for the doc's first section (items[1] of the root
    read)."""
    if len(items) < 2:
        return None
    return "# " + heading_text(items[1])


def anchored(lines, items):
    """The export's section lines with '<a id="ws-doc-<item id>"></a>' before
    each heading (spec 138 G4): the headings outside fences are the items
    after the root, in order; one whose text is not the next item's gets
    none. A translation's item has the id of the source item it renders."""
    out, fences, todo = [], Fences(), list(items[1:])
    for line in lines:
        m = None if fences.inside(line) else HEAD.match(line)
        if m and todo and todo[0].get("id") and m.group(2) == heading_text(todo[0]):
            it = todo.pop(0)
            anchor = (it.get("attrs") or {}).get("translation_of") or it["id"]
            out.append(f'<a id="ws-doc-{anchor}"></a>')
        out.append(line)
    return out


def wiki_levels(root):
    """The wiki's heading levels an imported wiki page keeps on its root
    (attrs.wiki.wiki_all_heading_levels, CSI-147), one per heading in page
    order; [] when the root has none or one is not a level 1..6 (CSI-152)."""
    wiki = (root.get("attrs") or {}).get("wiki")
    got = wiki.get("wiki_all_heading_levels") if isinstance(wiki, dict) else None
    ok = isinstance(got, list) and all(type(n) is int and 1 <= n <= 6 for n in got)
    return got if ok else []


def wiki_macros(root):
    """The wiki macros an imported wiki page keeps on its root
    (attrs.wiki.wiki_macros, SPL-7774): {k: [storage line, ...]}, k the
    section they end (0 = the preamble); a bad entry is left out."""
    wiki = (root.get("attrs") or {}).get("wiki")
    got = wiki.get("wiki_macros") if isinstance(wiki, dict) else None
    out = {}
    for m in got if isinstance(got, list) else []:
        at, line = (
            (m.get("at"), m.get("storage")) if isinstance(m, dict) else (None, None)
        )
        if (
            type(at) is int
            and at >= 0
            and isinstance(line, str)
            and MACRO.match(line)
            and line.count("<ac:structured-macro")
            == line.count("</ac:structured-macro>") + line.endswith("/>")
        ):
            out.setdefault(at, []).append(line)
    return out


def with_macros(lines, macros, have):
    """lines with each section k's macros (k >= 1) after its last line, before
    the next heading (outside fences); a k past the last section at the end.
    A line in have is not written again."""
    out, fences, k = [], Fences(), 0

    def put(keys):
        for line in [m for key in keys for m in macros.get(key, []) if m not in have]:
            if out and out[-1] != "":
                out.append("")
            out.extend([line, ""])

    for line in lines:
        if not fences.inside(line) and HEAD.match(line):
            put([k] if k else [])
            k += 1
        out.append(line)
    put(sorted(key for key in macros if key >= max(k, 1)))
    return out


def compose(head_path, root_path, export_path, doc, workspace, source="", lang=""):
    head = json.load(open(head_path, encoding="utf-8"))
    items = json.load(open(root_path, encoding="utf-8")).get("items") or []
    root = items[0] if items and not items[0].get("parent") else {}
    lines = open(export_path, encoding="utf-8").read().split("\n")
    # the export opens with the preamble (the root's body, SPL-1612), kept as
    # it is: only the sections, from the first one's heading on, go one level
    # down. An installed spool older than that starts at that heading and
    # leaves the preamble out, so the root's body is taken then.
    want, cut, fences = first_heading(items), len(lines), Fences()
    if want:
        cut = 0
        for i, line in enumerate(lines):
            if not fences.inside(line) and line == want:
                cut = i
                break
    pre = "\n".join(lines[:cut]).strip() or (root.get("body") or "").strip()
    macros, have = wiki_macros(root), set(lines)
    pre = "\n\n".join(
        [pre] * bool(pre) + [m for m in macros.pop(0, []) if m not in have]
    )
    out, fences = [], Fences()
    keep = (root.get("attrs") or {}).get("h1_sections") is True
    levels, k = wiki_levels(root), 0
    for line in anchored(with_macros(lines[cut:], macros, have), items):
        m = None if fences.inside(line) else HEAD.match(line)
        if m and k < len(levels):
            out.append("#" * levels[k] + " " + m.group(2))
        else:
            down = not keep and m and not line.startswith("######")
            out.append("#" + line if down else line)
        k += 1 if m else 0
    parts = []
    fm = (root.get("attrs") or {}).get("front_matter")
    if isinstance(fm, str):
        parts.append("---\n" + fm + "\n---" if fm else "---\n---")
    if (root.get("attrs") or {}).get("no_title") is not True:
        parts.append("# " + (head.get("title") or "Untitled"))
    of = f"It is the `{lang}` translation of qto doc `{source}`. " if lang else ""
    parts += [
        f"> Generated from qto doc `{doc}`; edit it there. Workspace `{workspace}`. "
        f"{of}This file is its export: "
        "`cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.",
    ]
    for text in (pre, "\n".join(out).strip()):
        if text:
            parts.append(text)
    sys.stdout.write("\n\n".join(parts) + page_end(items))


def page_end(items):
    """What follows the export's last line (SPL-1900): the last section's
    body as stored ends the page as the md did, its trailing blank lines
    kept, no newline when it had none (attrs.tight_end, or a tight empty
    section); one newline otherwise (no section, or a code block or image
    after the body)."""
    it = items[-1] if len(items) > 1 else {}
    attrs, body = it.get("attrs") or {}, it.get("body") or ""
    if not it or attrs.get("src") or attrs.get("img_http_path"):
        return "\n"
    if body.strip():
        return (
            ""
            if attrs.get("tight_end") is True
            else "\n" * (len(body) - len(body.rstrip("\n")))
        )
    if not body:
        return "" if attrs.get("tight") is True else "\n"
    return "\n" * (len(body) + 1)


def headings(path):
    """[(line number, heading line)] of a file's headings outside fences."""
    fences, out = Fences(), []
    for n, line in enumerate(open(path, encoding="utf-8").read().split("\n"), 1):
        if not fences.inside(line) and HEAD.match(line):
            out.append((n, line))
    return out


def sections(md_path, export_path):
    md, doc = headings(md_path), headings(export_path)
    for side, mine, theirs in (("md", md, doc), ("doc", doc, md)):
        left = {}
        for _, line in theirs:
            left[line] = left.get(line, 0) + 1
        for n, line in mine:
            if left.get(line, 0):
                left[line] -= 1
            else:
                print(f"{side}\t{n}\t{line}")


PROMPT = re.compile(r"^#+ +(?:\d+(?:\.\d+)*\.? +)?prompt *$", re.I)


def prompt(export_path):
    """See the module text: the one block of the one Prompt section."""
    lines = open(export_path, encoding="utf-8").read().split("\n")
    heads = headings(export_path)
    at = [n for n, line in heads if PROMPT.match(line)]
    if len(at) != 1:
        sys.exit(f"FATAL the doc has {len(at)} sections titled Prompt, not 1")
    end = min([n - 1 for n, _ in heads if n > at[0]] + [len(lines)])
    fences, blocks = Fences(), []
    for line in lines[at[0] : end]:
        was = fences.open
        if fences.inside(line):
            if not was:
                blocks.append([])
            elif fences.open:
                blocks[-1].append(line)
    if fences.open or len(blocks) != 1:
        why = "an open code fence" if fences.open else f"{len(blocks)} code blocks"
        sys.exit(f"FATAL the Prompt section has {why}, not 1 closed code block")
    sys.stdout.write("".join(line + "\n" for line in blocks[0]))


def root_assets(read):
    """The {picture path: sha256} a root read's root names (attrs.assets)."""
    items = read.get("items") or []
    root = items[0] if items and not items[0].get("parent") else {}
    names = (root.get("attrs") or {}).get("assets") or {}
    if not isinstance(names, dict):
        sys.exit(f"FATAL attrs.assets of the root is not an object: {names!r}")
    return names


def foreign_assets(root_path, own):
    mine = root_assets(json.load(open(root_path, encoding="utf-8")))
    source = root_assets(json.load(sys.stdin))
    bad = [
        p
        for p, sha in mine.items()
        if (
            source[p] != sha
            if p in source
            else not (ASSET.fullmatch(p) and p.startswith(own))
        )
    ]
    if bad:
        print(
            f"its picture {', '.join(bad)} is not its own: only its source's with the same bytes, or a path below {own} its source does not name"
        )


def assets(root_path):
    for p in root_assets(json.load(open(root_path, encoding="utf-8"))):
        if not ASSET.match(p):
            sys.exit(
                f"FATAL attrs.assets names {p!r}, which is not <doc>.assets/NN-name.ext"
            )
        print(p)


def asset_write(got_path, dest):
    got = json.load(open(got_path, encoding="utf-8"))
    data = base64.b64decode(got.get("base64") or "", validate=True)
    if hashlib.sha256(data).hexdigest() != got.get("sha256"):
        sys.exit(f"FATAL {got.get('path')}: the bytes do not match their sha256")
    if os.path.isfile(dest) and open(dest, "rb").read() == data:
        print("unchanged")
        return
    os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
    with open(dest, "wb") as f:
        f.write(data)
    print("written")


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "split":
        split(sys.argv[2], sys.argv[3])
    elif len(sys.argv) in (7, 9) and sys.argv[1] == "compose" and sys.argv[6]:
        compose(*sys.argv[2:])
    elif len(sys.argv) == 4 and sys.argv[1] == "sections":
        sections(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "langs":
        try:
            print("\n".join(langs(sys.argv[2])))
        except ValueError as e:
            sys.exit(str(e))
    elif len(sys.argv) == 3 and sys.argv[1] == "translations":
        translations(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "prompt":
        prompt(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "assets":
        assets(sys.argv[2])
    elif len(sys.argv) == 4 and sys.argv[1] == "foreign-assets":
        foreign_assets(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 4 and sys.argv[1] == "asset-write":
        asset_write(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
