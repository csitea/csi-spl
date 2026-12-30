#!/usr/bin/env python3
"""The publish map of a wiki copy in Qto, built from the Qto tree (SPL-7511
piece 2). Helper of do_spl_doctree_wiki_map; run by it, never by hand.

The tree is a Qto folder that holds a wiki page tree: a folder owned by page P
lists P's own doc and P's children in the wiki's order, each a doc (a page with
no children) or the folder that child owns. P's own doc is the first node; when
a folder is first, own_doc() finds it by the wiki parents, or names a problem. An imported wiki page's
doc keeps its wiki identity on its root: attrs.wiki {page_id, version,
parent_id, ...}. Parent and position come from the folder listing only, so a
move or a re-order in Qto is what the map says.

  rows <tree.json>
      tree.json = {"root": <folder id>, "folders": {<folder id>: [<node>, ..]},
      "docs": {<doc id>: {"title": t, "wiki": <attrs.wiki or null>}}}, a node
      as `spool doctree nodes` lists it ({kind, id, doc}). Prints one JSON
      object: pages (a doc with a wiki page id: md, page_id, title, version,
      parent_id, position, doc, wiki_parent_id = its attrs.wiki.parent_id,
      the wiki's parent at the last sync), new (a doc with none: md, title, parent_id,
      parent_doc, position, doc), moved (a page whose Qto parent is not its
      attrs.wiki.parent_id) and problems (a folder with no sure own doc, a
      page id on two docs, a page without a version: each such page
      is left out of pages, never guessed).
  yaml <rows.json>
      The publish map's master: qto key and its publish_pages and new_pages
      blocks, one flow mapping per line (the format doc-hub's
      confluence_publish_map_guard.py reads). master: qto makes doc-hub write
      each row's title and parent to the wiki (piece 3).
"""

import json
import sys


def wiki_of(docs, doc):
    w = (docs.get(doc) or {}).get("wiki")
    return w if isinstance(w, dict) and str(w.get("page_id") or "") else None


def own_doc(folders, docs, folder):
    """The doc of the page that owns folder, None when it is not sure.

    A doc listed first is it. Behind a sub-folder (the hub lists a folder in
    the order a person placed it, SPL-10056) it is the one doc that every other
    doc of the folder names as its wiki parent, that at least one other doc or
    sub-folder page there names, and beside which no sub-folder's page names
    another doc of the folder. Anything less is a guess, and a wrong parent
    moves wiki pages.
    """
    kids = folders.get(folder) or []
    if kids and kids[0].get("kind") == "doc":
        return kids[0]["doc"]

    def parent(doc):
        return str((wiki_of(docs, doc) or {}).get("parent_id") or "")

    def is_named(doc):
        w = wiki_of(docs, doc)
        if w is None:
            return False
        pid = str(w["page_id"])
        return any(parent(d) == pid for d in here + subs if d != doc)

    here = [k["doc"] for k in kids if k.get("kind") == "doc"]
    subs = [own_doc(folders, docs, k["id"]) for k in kids if k.get("kind") == "folder"]
    sure = [d for d in here if is_named(d)]
    if len(sure) != 1:
        return None
    page = str(wiki_of(docs, sure[0])["page_id"])
    return sure[0] if all(parent(d) == page for d in here if d != sure[0]) else None


def rows(tree):
    folders, docs = tree["folders"], tree["docs"]
    pages, new, problems = [], [], []

    def row(doc, parent_id, parent_doc, position):
        title = (docs.get(doc) or {}).get("title") or ""
        w = wiki_of(docs, doc)
        if w is None:
            new.append(
                {
                    "md": "new/%s.md" % doc,
                    "title": title,
                    "parent_id": parent_id or "",
                    "parent_doc": parent_doc or "",
                    "position": position,
                    "doc": doc,
                }
            )
            return ""
        page = str(w["page_id"])
        if parent_id is None:
            parent_id = str(w.get("parent_id") or "")
        pages.append(
            {
                "md": "%s.md" % page,
                "page_id": page,
                "title": title,
                "version": w.get("version"),
                "parent_id": parent_id,
                "position": position,
                "doc": doc,
                "wiki_parent_id": str(w.get("parent_id") or ""),
            }
        )
        return page

    def walk(folder, parent_id, parent_doc, position):
        owner = own_doc(folders, docs, folder)
        if owner is None:
            what = "its first node is not its page's doc, and no other surely is"
            problems.append({"folder": folder, "problem": what})
            return
        owner_page = row(owner, parent_id, parent_doc, position)
        kids = [k for k in folders[folder] if k.get("doc") != owner]
        for n, kid in enumerate(kids):
            if kid.get("kind") == "folder":
                walk(kid["id"], owner_page, owner, n)
            else:
                row(kid["doc"], owner_page, owner, n)

    walk(tree["root"], None, None, 0)

    seen = {}
    for p in pages:
        seen.setdefault(p["page_id"], []).append(p["doc"])
    for page, on in seen.items():
        if len(on) > 1:
            problems.append(
                {"page_id": page, "problem": "on %d docs" % len(on), "docs": on}
            )
    for p in pages:
        if not isinstance(p["version"], int) or isinstance(p["version"], bool):
            problems.append(
                {
                    "page_id": p["page_id"],
                    "problem": "no attrs.wiki.version",
                    "docs": [p["doc"]],
                }
            )
    bad = {d for pr in problems for d in pr.get("docs", [])}
    keep = [p for p in pages if p["doc"] not in bad]
    moved = [
        {
            "page_id": p["page_id"],
            "qto_parent_id": p["parent_id"],
            "wiki_parent_id": p["wiki_parent_id"],
        }
        for p in keep
        if p["parent_id"] != p["wiki_parent_id"]
    ]
    return {"pages": keep, "new": new, "moved": moved, "problems": problems}


def flow(row):
    return "  - { %s }" % ", ".join(
        "%s: %s"
        % (k, v if isinstance(v, int) else json.dumps(str(v), ensure_ascii=False))
        for k, v in row.items()
    )


def yaml(r):
    out = ["master: qto", "publish_pages:"] + [flow(p) for p in r["pages"]]
    out += ["new_pages:"] + [flow(p) for p in r["new"]]
    return "\n".join(out) + "\n"


def main(argv):
    if len(argv) == 3 and argv[1] == "rows":
        with open(argv[2], encoding="utf-8") as f:
            print(json.dumps(rows(json.load(f)), ensure_ascii=False))
        return 0
    if len(argv) == 3 and argv[1] == "yaml":
        with open(argv[2], encoding="utf-8") as f:
            sys.stdout.write(yaml(json.load(f)))
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
