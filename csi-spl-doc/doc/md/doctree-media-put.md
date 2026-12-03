# Store any file in a Qto doc from a lane: `media-put`

A Qto doc keeps pictures, video, audio and any other file (pdf, office,
svg, csv ...) next to its text ([spec 190](../../specs/190-qto-doc-media/spec.md),
row H1; the user side: [doc-media.md](../help/doc-media.md)). This page is
the lane and operator side: the CLI verb that stores one file, the desk
action that runs it, and the bulk action that stores a directory of them
(spec 190 row L1, SPL-7171).

## 1. One file: `spool doctree media-put`

```bash
spool doctree media-put <doc> --file report.pdf --name "Quarterly report.pdf"
```

- Sends the file's bytes to `POST /v1/workspace/doctree/<doc>/media?filename=<name>`.
  `--name` defaults to the file's base name; it is a base name (no `/`).
- The Content-Type comes from the name's extension: png, jpg, jpeg, gif,
  webp, mp4, webm, mp3, m4a, ogg and wav are sent as their own type (the
  hub sniffs the bytes and keeps them as kind `image`, `video` or `audio`);
  anything else is sent as `application/octet-stream` and kept as kind
  `file`, which the doc offers as a download, never inline.
- Prints the hub's answer: `{"name", "bytes", "kind", "http_path"}`.
- Refused, exit non-zero, the hub's status and code in the message:
  `415: denied_type` (the deny list: exe msi bat cmd com scr ps1 vbs js jar
  apk dmg app sh, or an executable's bytes), `415: bad_media` (a picture,
  video or audio whose bytes are not that type), `413: too_large` (a
  picture over 5 MiB, anything else over the cap).
- Refused before any hub call: an empty file, and a file of 32 MiB or more
  (`over cap`: Cloud Run itself refuses a body of exactly 32 MiB).
- `spool doctree --check media-put ...` runs these local checks only.

## 2. Through the desk: `do_spl_desk_doctree`

A lane has no key of its own; the desk action runs the verb as a desk seat.
The file goes in as `DOCTREE_IN` (it must lie in the caller's worktree,
`/tmp` or `/var/spool-hub/dispatch`). A write is a dry run unless
`DRY_RUN=0`, and a real write runs only for the caller's own seat.

```bash
cd csi-spl-orc && AGENT_ID=<seat> ENV=prd TENANT_ID=<tenant> DESK_AGENT=<seat> DOCTREE_ARGS='media-put <doc-uuid> --name "Quarterly report.pdf"' DOCTREE_IN=/tmp/import/report.pdf DRY_RUN=0 ./run -a do_spl_desk_doctree
```

## 3. Many files: `do_spl_doctree_media_put_bulk`

A directory of files and a map file, one line per file, tab-separated:

```text
<file name>	<qto doc uuid>	[<stored name>]
```

Blank lines and lines starting with `#` are skipped. The action runs
`media-put` through `do_spl_desk_doctree` file by file and logs one line
per file: `imported <file> -> <doc> as <name> (kind <kind>)`,
`refused <status> <code> <file>`, `over cap <file>`, `failed <file>`
(a bad map line, a missing file, any other error), `skip done <file>`, or
in a dry run `would import <file>`.

- Resumable: each imported file is appended to the done-ledger
  (`MEDIA_LEDGER`, default `<MEDIA_MAP>.done`); a re-run skips the lines
  already there, so after a fix only the failed ones are tried again.
- Exit 1 when any file failed, 0 when every line imported or was done.
- `DRY_RUN=1` (the default) checks each line and file with the parse-only
  `--check` and writes nothing, the ledger included.
- Nothing is baked in: the directory, the map, `ENV`, `TENANT_ID` and
  `DESK_AGENT` come from the caller, and the action fails fast without them.

```bash
cd csi-spl-orc && MEDIA_DIR=/tmp/import MEDIA_MAP=/tmp/import/map.tsv ENV=prd TENANT_ID=<tenant> DESK_AGENT=<seat> ./run -a do_spl_doctree_media_put_bulk
```

```bash
cd csi-spl-orc && AGENT_ID=<seat> MEDIA_DIR=/tmp/import MEDIA_MAP=/tmp/import/map.tsv ENV=prd TENANT_ID=<tenant> DESK_AGENT=<seat> DRY_RUN=0 ./run -a do_spl_doctree_media_put_bulk
```

Tests: `go test ./cmd/spool -run TestDocTreeMediaPut` (csi-spl-api),
`csi-spl-orc/src/bash/tests/doctree-media-put-bulk.tst.sh` and
`csi-spl-orc/src/bash/tests/desk-doctree.tst.sh`.
