---
name: numbered-id-claim
description: >
  Before you add a spec folder number, a spec section number (`### 3.17`), a
  case id (`| C71 |`) or a plan row id (`| B4 |`), ask for the next free one
  with do_spl_numbered_id_check NUMBERED_ID_CMD=next; before every review
  push, run its check and renumber on a COLLISION. Migration numbers are not
  this skill: do_rdb_migration_next claims them.
---

# numbered-id-claim: take an id nobody else is taking

> Generated from qto doc `78b0ee2b-d012-4798-93ae-1a3293e0d9ce`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Two lanes that each pick "the next number" from trunk pick the same one:
spec section 3.17 and cases C71-C72 landed twice (spec 193 S2/X1). Trunk
alone does not show what the other lanes hold; this action also reads every
origin `review/*` and `wip/*` branch and every live worktree head.

<a id="ws-doc-7f683f1b-56e0-4862-ab4f-2160c9ba5c7b"></a>
## 1. Before you write the id: take the next free one

```bash
cd csi-spl-orc && NUMBERED_ID_CMD=next NUMBERED_ID_KIND=spec ./run -a do_spl_numbered_id_check
cd csi-spl-orc && NUMBERED_ID_CMD=next NUMBERED_ID_KIND=section NUMBERED_ID_FILE=csi-spl-doc/specs/<NNN-slug>/spec.md NUMBERED_ID_PARENT=3 ./run -a do_spl_numbered_id_check
cd csi-spl-orc && NUMBERED_ID_CMD=next NUMBERED_ID_KIND=row NUMBERED_ID_FILE=csi-spl-doc/specs/<NNN-slug>/spec.md NUMBERED_ID_PREFIX=C ./run -a do_spl_numbered_id_check
```

It prints `TAKEN <id> <ref>` for each id in use and `NEXT <id>`. Use the
NEXT id. FETCH first: it never fetches (offline), it reads the local refs
as of your last fetch.

<a id="ws-doc-5baaccad-eeb8-4431-bcc4-310da47aa95c"></a>
## 2. Before every review push: check

```bash
cd csi-spl-orc && ./run -a do_spl_numbered_id_check
```

It lists the ids your branch adds over its merge base (`MINE ...`), reads
the trunk side from `git merge-tree --write-tree origin/master HEAD`, and the
other refs (tips under 14 days; `NUMBERED_ID_MAX_AGE_DAYS`). Exit 1 prints
`COLLISION <id>: <ref> adds "<line>"`: take a NEXT id, renumber every
mention of yours (the cross-references too), commit, re-run. An id the
trunk already holds (also after your rebase) that you add with another line
collides with the trunk; rewording the trunk's own line does not.

Shallow clone: no merge base of the trunk and HEAD is exit 2 (`git fetch
--deepen` or `--unshallow`); another ref with no merge base is read over the
trunk tip and printed as a `NOTE`, never skipped.

<a id="ws-doc-82d76a9c-3f48-4f06-859f-2c91cac4dd25"></a>
## 3. Green before the push

Re-run until it prints `OK`, exit 0, and put that line in your R7 request.
It is not in the pre-push hook yet (spec 193 5.3): you run it.
