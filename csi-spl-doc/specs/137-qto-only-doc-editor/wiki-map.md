# Spec 137 addendum: the wiki publish map, built from the Qto tree

Status: **v0.1** (2026-12-08; lane `c-578`; issue `SPL-7511` piece 2; epic `SPL-2398`).
Authority: this file for `do_spl_doctree_wiki_map`; [spec.md](spec.md) for the Qto editor; [macros.md](macros.md) for the index macros (piece 1).

Every page id, folder id and title below is a placeholder; no customer or estate data appears here.

## 1. Why

Before this action the wiki publish map was a snapshot edited by hand: a Qto move, rename, re-order or new page never reached it. With Qto as the master storage the map is rebuilt from the Qto tree on every run, and nothing edits it.

## 2. The action

```bash
cd csi-spl-orc && ENV=prd TENANT_ID=<workspace> DESK_AGENT=<seat> QTO_WIKI_FOLDER=<folder id> QTO_WIKI_OUT=<dir> ./run -a do_spl_doctree_wiki_map
```

- It reads Qto only (`spool doctree nodes`, `head`, `read` through the box desk) and writes nothing to Qto or the wiki.
- `QTO_WIKI_OUT` must be outside the repository; the action refuses a dir inside it.
- `QTO_WIKI_MD=0` builds the map and rows only; by default each page is also exported to `md/<page id>.md` (a new doc to `md/new/<doc id>.md`) with its pictures, the same export as `do_spl_doctree_export_md`.
- `QTO_WIKI_MAP_HEAD=<file>` puts the map's fixed keys (`confluence_base`, `doc_md_base`, ...) on top of the generated rows as they are.

## 3. The tree rule

A Qto folder owned by wiki page P lists P's own doc **first**, then P's children in the wiki's order: a doc for a child with no children, the folder that child owns for one with children. Each imported page's doc keeps its wiki identity on its root item, `attrs.wiki {page_id, version, parent_id, ...}`.

From that, per page:

| map field | from |
|---|---|
| `page_id`, `version` | the doc's `attrs.wiki` |
| `title` | the doc's Qto title (a Qto rename is a wiki rename, piece 3) |
| `parent_id` | the page that owns the folder it is listed in (not `attrs.wiki.parent_id`) |
| `position` | its index among its folder's children (piece 4) |

## 4. Outputs

- `map.yaml`: `publish_pages` (one row per page: `md`, `page_id`, `title`, `version`, `parent_id`, `position`, `doc`) and `new_pages` (a Qto doc with no wiki page yet: its parent page and doc, position, doc), one flow mapping per line, the format doc-hub's publish-map guard reads. Its header line says which folder built it and when.
- `rows.json`: the same rows plus `moved` (a page whose Qto parent is not its `attrs.wiki.parent_id`) and `problems`.
- `tree.json`: the folder listings and each doc's title and `attrs.wiki`, as read.

## 5. Refusals

A page in `problems` is left out of the map, never guessed, and the run exits 4:

- a folder whose first node is not a doc (no owner page);
- one page id on two docs;
- a page with no `attrs.wiki.version`.

A folder listed twice in the tree is FATAL (exit 1), never walked twice.

## 6. First live run (2026-12-08, read-only)

On the master copy picked by the owner (poll `e17f0b8f`, answer A, msg `b948bc41`), `QTO_WIKI_MD=0`: 170 pages, 0 new, 0 moved, 0 problems. The folder layout matches every page's stored wiki parent.

Found by comparing that map with the write log of the pages re-written on the wiki since the import: for each of those 113 pages, Qto still holds the version from before the write. The drift check (piece 6) would therefore refuse every one of them until the stored versions are brought up to date. That write-back changes Qto docs and comes as its own step, dry run first.

## 7. Version log

| version | date | who | change |
|---|---|---|---|
| v0.1 | 2026-12-08 | c-578 | first version: `do_spl_doctree_wiki_map` (SPL-7511 piece 2). |
