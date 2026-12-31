# Spec 202: Qto docs in several languages, `/<lang>/` URLs, English the default

Version **v0.3** (2026-12-07), lane c-351 (claude; agy, the
specs_and_docs main, is out of weekly quota until about 2026-12-10). Issue
SPL-7156, epic SPL-2403, parent spec
[113](../113-workspace-docs-qto/spec.md). Docs only: this spec builds
nothing. The owner answered all six questions of section 10 (section 0.1);
the build rows are in section 9.

## 0. The owner's words (HUM-10, t1 topic e78be654)

- 2026-12-03 11:15Z: "add in-build multi-language support for the qto docs"
- 11:16Z: "the qto docs must be able to suppport multiple lanaguages , inbuild
  means that the url scheme should suppor tthe /<<lang>>/ format"
- 11:16Z: "and the default will be english , which is the default language
  for the spool-hub 's spool-hub workspace"
- 2026-12-05 20:22Z, msg e708ee48, poll 71ef5622 "Start multi-language Qto
  docs (SPL-7156)?": "GO — Go: queue its spec lane"

The two questions of c-003's scope proposal (msg 9014384f, 2026-12-03
11:17:40Z) are Q1 and Q2 of section 10, worded verbatim.

### 0.1 The answers to section 10 (decided)

The dispatch holder posted section 10 of v0.2 as two forms in t1 e78be654.
The owner's answers, verbatim:

- poll fd5f8096, msg dc72b0d0 (Q1, Q2, Q4, Q6): "Answer 1: B — Only the
  languages each workspace turns on Answer 2: C — Machine draft (Google
  Cloud Translation), marked until a person confirms it Answer 4: A — It
  follows the /<lang>/ prefix of the UI, plus a language menu on the doc
  Answer 6: A — Only the languages listed per row in qto-docs.tsv, none by
  default"
- poll 5f4c50a7, msg b7565ddd (Q3, Q5; that form asked Q3 then Q5, so its
  "Answer 1" is Q3 and its "Answer 2" is Q5): "Answer 1: E — Readers too,
  marked "machine translated, not yet confirmed", once the GCT check passes
  Answer 2: A — The workspace's language (Tenant settings), English when
  unset"

| Q | answer | what it decides here |
|---|---|---|
| Q1 | B | a workspace turns languages on (`tenants.doc_locales`, Tenant settings); a translation into a language not turned on is refused (sections 3.1, 4.2, rows L1, L2, S1, W2) |
| Q2 | C | a new translation starts as a Google Cloud Translation draft, marked until a person confirms it (sections 6.1, 6.2, rows T1, T2) |
| Q3 | E | readers see a published machine translation once its GCT check passes, marked "machine translated, not yet confirmed" (section 6.2) |
| Q4 | A | the document's language is the UI's `/<lang>/` prefix, plus a language menu on the doc (section 4.1, row W1) |
| Q5 | A | a document's source language is the workspace's language (Tenant settings), English when unset (sections 2, 5) |
| Q6 | A | the md export writes only the languages listed per row in `qto-docs.tsv`, none by default (section 7.1, row X1) |

## 1. Today, measured on `origin/master` `a6888cdf41`

Every reference below was read on `a6888cdf41` (2026-12-07).

### 1.1 The WUI already has `/<lang>/` routes, for its UI text only

| fact | where |
|---|---|
| 19 locales (the `I18N_LOCALES` array, `:257-277`, one object per locale at `:258-276`); `en` is the default and has no prefix | `csi-spl-wui/nuxt.config.ts:257-277` (the list), `:278-282` (`NUXT_PUBLIC_DEFAULT_LOCALE`, else `en`) |
| Routing strategy `prefix_except_default`, no browser detection in the module | `csi-spl-wui/nuxt.config.ts:764` (`strategy`), `:767` (`detectBrowserLanguage: false`) |
| Every page gets its `/<code>/...` copy: on the server when the router is made; in the browser the router starts with the default and the URL's locale and adds the rest later | `csi-spl-wui/src/app/router.options.ts:14` (server, `expandLocaleRoutes`), `:15-17` (browser, `splitLocaleRoutes` + `deferLocaleRoutes`), `csi-spl-wui/src/plugins/locale-routes.client.ts` (adds the deferred ones) |
| The cnf holds the same set and default | `csi-spl-cnf/csi-spl/all.env.yaml:1100-1102` (`env.i18n.default_locale: en`, `locales`) |
| A workspace has its own language, NULL = the hub default | `csi-spl-rdb/src/sql/postgres/spool-hub/0074_tenant_settings.sql:25-28` (`tenants.default_locale`, CHECK on the 19 codes) |
| The Qto page is one route, `/workspace/docs`, a thin shell | `csi-spl-wui/src/pages/workspace/docs.vue:1-15` |
| The page reads `?doc=`, `?in=`, `?view=` and `?q=` | `csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue:134` (`doc`), `:138` (`in`), `:140` (`view`), `:86` (`q`, the grid filter) |

So `/fi/workspace/docs?doc=<id>` works today: Finnish UI text around the
document's one text. "In-build" support (section 0) means the same prefix
also picks the document's text.

### 1.2 Prior art: the blog already serves per-locale text with an English fallback

- A post with no copy in the reader's locale is shown in English, marked
  `lang="en"`, with a "pending" note: `csi-spl-wui/src/pages/blog.vue:66, 80, 143`.
- Blog-only locales are path-read: `csi-spl-wui/nuxt.config.ts:377-384`.
- The hub's locale precedence for a label (`?locale=`, else `X-Locale`, else
  `Accept-Language`; fallback to the master locale, then the entry's own
  text): `csi-spl-api/src/go/spool-hub-api/internal/hub/cost_labels.go:32-39`,
  normalised by `internal/i18n/i18n.go:49` (`Normalize`).

### 1.3 The Qto store has no language anywhere

- `workspace_doc` and `workspace_doc_item` have no language column:
  `csi-spl-rdb/src/sql/postgres/spool-hub/0157_workspace_docs.sql:33-57`.
- **`attrs.lang` is taken**: a code section keeps its source language there
  (`{"kind":"code","src":"make deploy","lang":"sh"}`,
  `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_media_test.go:91`).
  A document's language must never be stored under `attrs.lang`.
- A document has at most one place in a tree:
  `0165_workspace_doc_node.sql:77` (`workspace_doc_node_one_place ON (doc_id)`).
  A document with no node row is legal and has no place in any namespace
  subtree or outline (spec 137
  [namespace-toc.md](../137-qto-only-doc-editor/namespace-toc.md):104-105).
- Every document belongs to one namespace: `0349_workspace_doc_namespace.sql:219, 261`
  (`workspace_doc.namespace_id`, then `SET NOT NULL`).
- The doc list reads every `workspace_doc` row of the tenant with its hidden
  root, no node join; when namespace ids are passed (`$5`) it keeps only
  theirs: `csi-spl-api/src/go/spool-hub-api/internal/store/wsdoc_hub.go:50-56`
  (`wsDocHeadSQL`; the namespace filter is `:55`).
- A document only one person may read: `workspace_doc.restricted_to_human`
  (`0256_workspace_doc_restricted_to_human.sql`); the hub marks a request
  with the caller's human only for a signed-in member who is not an act-as
  clone, never for an agent token (`internal/hub/wsdoc_lock.go:27-37`,
  `docTreeHuman`).

### 1.4 The hub doctree API

- Routes: `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go:123-151`
  (list, create, search, nodes, folders, `{doc}` head, children, subtree,
  grid, items, topic, lock, `images/{name}`, media, `assets/{path...}`). No
  route reads a language.
- `?fs=` is the one tree selector: `wsdoc_tree.go:178-182` (`docTreeCaller`;
  anything other than `workspace` or `repo` is `400 bad_query`).
- The CLI picks the tree with `$SPOOL_DOCTREE_FS`, checked in
  `csi-spl-api/src/go/spool-hub-api/cmd/spool/doctree.go:109-115` (`dtFS`).
- The namespace HTTP routes of spec 137
  [namespaces.md](../137-qto-only-doc-editor/namespaces.md) are not on
  master yet (`git grep -n 'HandleFunc.*namespace' origin/master --
  csi-spl-api` -> no line); NS-2b (`4b561be16`) landed the store side only.

### 1.5 Permalinks, export, search, the language check

- A Qto permalink is built without the locale prefix:
  `csi-spl-wui/src/components/workspace-docs/-doc-anchor.ts:39-40`
  (`docLink`, path `/workspace/docs`, through `router.resolve`; callers
  `QtoFileTree.vue:463`, `composables/useDocPermalink.ts:28`). A link copied
  on `/fi/...` opens in English UI.
- The search result link has no prefix either:
  `csi-spl-wui/src/utils/search-results.mjs:302`.
- md export: `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh:3-56`
  (its header), one md file per mapped doc, the map
  `csi-spl-doc/doc/md/qto-docs.tsv` (doc id, md path, workspace; 342 rows on
  `a6888cdf41`, `wc -l`).
- Wiki: a namespace's `publish.mode` may be `wiki`
  (`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_namespace.go:191`).
  No wiki publisher exists on master: `git grep -l -i wiki origin/master --
  csi-spl-api/src/go/spool-hub-api/internal csi-spl-orc/src/bash/run` finds
  four files, none a publisher: that store file and its
  `workspace_doc_namespace_test.go` (the `wiki` mode value),
  `spl-doctree-export-md.func.sh` and `spl-doctree-md.py` (the heading
  levels of an imported wiki page).
- Search is language-neutral: one text search configuration, `simple` plus
  `unaccent` (`0048_search_spool_search.sql:30-34`), on stored generated
  columns: `workspace_doc_item.search_tsv` (title and body,
  `0227_workspace_doc_search.sql:37`) and `workspace_doc.search_tsv` (the
  doc title, `:41`). The doc search joins `workspace_doc_item` to
  `workspace_doc` and filters by namespace, not by tree node
  (`internal/store/search_docs_postgres.go:96-112`).
- The language check of the fleet language rule,
  `do_spl_lang_review_gct` (`csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh:3-36`,
  its script `csi-spl-orc/src/bash/scripts/lang-review-gct.py`, its test
  `csi-spl-orc/src/bash/tests/spl-lang-review-gct.tst.sh`), reads WUI
  locale JSON files only (`LANG_GCT_FILES`, `:9, 39`): it has no input for a
  Qto document today. Its identity path (the env's project SA key, a
  throwaway `CLOUDSDK_CONFIG`, the token on fd 3) is `:28-34`.

## 2. Terms

- **Source document**: the document as written, in its **source language**.
- **Translation**: a copy of a source document in one other language.
- **Workspace language**: `tenants.default_locale`, else cnf
  `env.i18n.default_locale` (`en`). For the spool-hub workspace that is
  English (section 0). A document's source language defaults to it (Q5 = A).
- **Turned-on languages**: the languages a workspace's admin turns on for
  its documents on Tenant settings (`tenants.doc_locales`, Q1 = B). Only
  these may have translations.
- **Reading language**: the language the reader asked for, i.e. the
  `/<lang>/` prefix of the WUI URL (no prefix = the default locale), or
  `?locale=` on the hub API.
- **Machine-made**: a translation whose text a machine wrote
  (`made_by` `gct` or `agent`), as opposed to one a person wrote (`human`).
- **Confirmed**: a person (a signed-in member, never an agent or an act-as
  clone) has confirmed a machine-made translation.

## 3. Storage: one document per language, linked to its source

### 3.1 Decision

A translation is its own `workspace_doc` with its own items, `rev`, lock and
rev log, linked to its source by a new table:

```sql
CREATE TABLE workspace_doc_translation (
    tenant_id       text        NOT NULL,
    source_doc_id   uuid        NOT NULL,
    lang            text        NOT NULL,
    doc_id          uuid        NOT NULL,
    source_rev      bigint      NOT NULL,  -- source workspace_doc.rev when made
    source_item_rev bigint      NOT NULL,  -- sum of the source item revs when made
    made_by         text        NOT NULL CHECK (made_by IN ('gct', 'agent', 'human')),
    state           text        NOT NULL DEFAULT 'draft' CHECK (state IN ('draft', 'published')),
    check_run       text        NOT NULL DEFAULT '',  -- the gct run id, section 6.2
    check_rev       bigint      NOT NULL DEFAULT 0,   -- translation doc rev the check read
    check_item_rev  bigint      NOT NULL DEFAULT 0,   -- sum of its item revs the check read
    confirmed_by    text        NOT NULL DEFAULT '',  -- 'HUM-<n>'; '' = not confirmed
    confirmed_at    timestamptz NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, source_doc_id, lang),
    UNIQUE (doc_id),
    FOREIGN KEY (tenant_id, source_doc_id) REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant_id, doc_id)        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);
```

plus, in the same migration:

- `workspace_doc.lang text NULL`: the source language; NULL = the workspace
  language. CHECK on the 19 codes as `0074_tenant_settings.sql:26-28`.
- `tenants.doc_locales text[] NOT NULL DEFAULT '{}'`: the workspace's
  turned-on languages (Q1 = B), each one of the 19 codes (CHECK
  `doc_locales <@ ARRAY[<the 19 codes>]`). Empty = no translations; that is
  every workspace until its admin turns one on.

Tenant RLS ENABLE and FORCE, `tenant_scope` + `operator_scope`, and the
`system` read policy of `0191`, as every Qto table (spec 113 section 2.2).
A translation's `lang` is never the source's own language, and a
translation is never itself a source (a trigger refuses a row whose
`source_doc_id` is some row's `doc_id`).

Rules that follow:

1. **A translation has no tree node.** It never shows in the file tree, a
   namespace outline or the export map of its own; the tree shows the source
   (`0165:77` stays one place per document; `namespace-toc.md:104-105`
   already treats a node-less doc as outside every outline).
2. **It shares its source's namespace** (`namespace_id` copied at creation,
   and kept equal to the source's; spec 137 Q4=A keeps a document inside one
   namespace) and its `restricted_to_human` (copied at creation, kept equal).
3. **Reading rights are the source's.** `workspace_doc_acl_effect` walks the
   node ancestry (`0192_workspace_doc_acl.sql:58-70`), which a translation
   does not have, so every read of a translation is checked against its
   source: namespace readers, the doc ACL, and `restricted_to_human`
   (`0256`). A translation is never readable where its source is not. Red
   control in row L2.
4. **The doc list excludes translations** (`wsdoc_hub.go:50-56` reads every
   `workspace_doc` row today):
   `NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = d.id)`.
5. **Sections map to the source's**: every translation item keeps the
   source item it renders in `attrs.translation_of` (the source item id;
   never `attrs.lang`, section 1.3). That keeps section links
   (`#ws-doc-<item id>`) working across languages (section 4.4) and lets a
   re-translation touch only the changed sections (section 6.3).
6. **A language turned off keeps its translations but does not serve
   them.** Removing a code from `doc_locales` deletes nothing; a read in that
   language falls back to the source (section 5), and editors see the
   translation listed with `on: false`. Turning the language on again serves
   it as it was.

### 3.2 Why not one document with per-language variants

The alternative, per-language text on each item (`title` / `body` per
language in a side table keyed by item), was weighed and not chosen:

- every structural op of spec 113 section 3.3 and every rev-log entry would
  have to know about languages; with one doc per language they stay as they
  are, and a translation is edited, locked and exported by the code that
  exists;
- a translator could not add or split a section where the language needs it;
- the `412` on a stale `rev` would make an English edit conflict with a
  Finnish one on the same item.

The cost of the chosen model is drift: the structures may part. Section 6.3
measures it (stale marks) rather than forbidding it.

## 4. The URL scheme

### 4.1 WUI routes

The document's language follows the UI's `/<lang>/` prefix (Q4 = A):

| URL | shows |
|---|---|
| `/workspace/docs?doc=<source id>` | the source text (unchanged: every link of today keeps working) |
| `/<lang>/workspace/docs?doc=<source id>` | the `<lang>` translation if one is visible to the reader (section 6.2), else the source with a "not translated yet" note and `lang="<source lang>"` on the article (the blog's pattern, `pages/blog.vue:66, 80`) |
| `/<lang>/workspace/docs/<ns path>?doc=<source id>` | the same inside a namespace, once spec 137's `docs/[[...ns]].vue` route lands (`namespaces.md` section 3.1 already allows the optional locale prefix) |
| `/<lang>/workspace/docs?doc=<translation id>` | redirects (`router.replace`) to the source id under that prefix; a translation id never stays in a URL |
| `?view=`, `?q=`, `?in=`, `#ws-doc-<item>` | unchanged |

`<lang>` is one of the 19 codes of `nuxt.config.ts:257-277`; the router
already makes every prefix (`router.options.ts:14-17`), so no new page file
is needed. The default locale has no prefix (`prefix_except_default`).

A language menu on the doc header (the "plus" of Q4 = A) lists the source
and each translation in a turned-on language (those visible to readers, to
readers; drafts too, to those who may edit them), each a link to the same
doc under that prefix. Choosing one changes the UI prefix, so the menu and
the UI language never disagree.

### 4.2 Hub API

- Every doctree read of one document (`GET /v1/workspace/doctree/{doc}` and
  its `/children`, `/subtree`, `/grid`, `/images/{name}`,
  `/assets/{path...}`) takes `?locale=<code>`, normalised by
  `i18n.Normalize`: the parameter name `cost_labels.go:39` already reads. No
  `Accept-Language` or `X-Locale` fallback here: the doc text is chosen by
  the URL only, so a shared link always shows the same language.
- `{doc}` is the source id in links; the head returns `doc_id` (the
  document actually served), `source_doc_id`, `lang`, `fallback` (true when
  the asked language has no translation visible to the caller), `stale`
  (section 6.3), `machine` (true for a machine-made translation not yet
  confirmed: the WUI shows the mark) and
  `translations: [{lang, state, made_by, confirmed, stale, on}]`.
- Writes take the served `doc_id` (a translation is edited as a document);
  its structural ops and edits are the spec 113 section 3.3 ops unchanged.
- New:
  - `GET /v1/workspace/doctree/{doc}/translations`: the list above.
  - `POST /v1/workspace/doctree/{doc}/translations` `{lang, made_by}` (the
    language is in the body: a `POST .../{doc}/translations/{lang}` overlaps
    `POST .../nodes/{node}/move`, which Go's ServeMux refuses to register):
    creates the translation, a copy of the source's structure with
    `attrs.translation_of` set and empty text, `state = draft`. The text is
    then written as for any document: by `do_spl_doctree_translate` (the
    machine draft of section 6.1, `made_by = gct`) or by a person.
  - `PATCH /v1/workspace/doctree/{doc}/translations/{lang}`, one of: `{state}` (publish or unpublish, section
    6.2), `{check_run, check_rev, check_item_rev}` (recorded by the check,
    section 6.2), `{confirm: true}` (section 6.2).
  - `DELETE` of the same.
- Permission: the source's write permission. Errors: `400 bad_locale` for a
  code outside the 19 or equal to the source language; `400
  locale_not_on` for a code not in the workspace's `doc_locales`; `409
  translation_exists`; `409 check_stale` (publish without a check of the
  current text); `403 confirm_needs_human` (a confirm from an agent token or
  an act-as clone).
- `?locale=` on a list, nodes or search call does not change which
  documents are listed; it only picks the title shown (the title of the
  translation visible to the caller).

### 4.3 The CLI

- `spool doctree` passes `$SPOOL_DOCTREE_LOCALE` as `?locale=` on every read
  verb, as it passes `$SPOOL_DOCTREE_FS` as `?fs=` today
  (`cmd/spool/doctree.go:109-115`); a value `i18n.Normalize` rejects is an
  error before any call, as `dtFS` does.
- Three verbs for the routes of section 4.2: `spool doctree translations
  <doc>`, `spool doctree translation-add <doc> <lang> [made_by]`, `spool
  doctree translation-set <doc> <lang> state=<s> | check=<run id>:<rev>:<item
  rev> | confirm`. `translation-set ... confirm` from a desk or an agent
  token gets the hub's `403 confirm_needs_human`. Row C1.

### 4.4 Permalinks and old URLs

- `docLink` (`-doc-anchor.ts:39-40`) keeps the source doc id and adds the
  reader's current prefix (through `localePath`, as
  `pages/help/[[page]].vue:65, 71` does), so a link copied on `/fi/` opens in
  Finnish.
- A section link `#ws-doc-<item>` names the **source** item. Opened on a
  translation, the WUI scrolls to the item whose `attrs.translation_of` is
  that id; a link copied from a translation's section writes the source
  item id. No section has two anchors, and every link of today still lands.
- The `~<8hex>` short anchors of spec 138 follow the same mapping.
- Old URLs: every `/workspace/docs?doc=...` and `/<lang>/workspace/docs?doc=...`
  of today keeps opening (the first as now, the second now with the
  translated text where one is visible). The spec 137 namespace redirects
  (alias table, legacy doc link) are kept and carry the prefix through.

## 5. Default and fallback

1. The reading language is the URL prefix; no prefix = the default locale
   (`en`, cnf `env.i18n.default_locale`).
2. If the document has a translation in it that the reader may see
   (section 6.2) and the language is turned on, that is served.
3. Else the source is served with `fallback: true`, the "not translated yet"
   note and the source's `lang` on the article; the UI chrome stays in the
   reading language.
4. A source written in a language other than English, read with no prefix,
   is served as written: there is no English of it until someone makes one.
5. A document's source language is the workspace language (section 2), English
   when the workspace sets none (Q5 = A); for the spool-hub workspace that is
   English (section 0). A writer may set another one (`workspace_doc.lang`).

## 6. Making and checking translations

### 6.1 Who makes them

- **Machine draft** (Q2 = C), the way a new translation starts: a new box
  action `do_spl_doctree_translate` (`DOC=<source id> DOC_LANG=<code>
  ENV=<env>`; not `LANG`, the shell's own locale) creates the translation (`spool doctree translation-add`,
  `made_by = gct`), reads the source through `do_spl_desk_doctree`, sends
  each section's title and body to Google Cloud Translation v3 under the
  env's project service account (the identity path of
  `spl-lang-review-gct.func.sh:28-34`: the key's `client_email`, a
  throwaway `CLOUDSDK_CONFIG`, the token on a file descriptor, never the
  owner account), keeps code blocks, inline code, link targets,
  `{placeholders}` and section anchors untranslated (`translate="no"`
  spans, as the gct check already does for placeholders), and writes the
  text into the translation, `state = draft`. It then runs the check of
  section 6.2 and, when the check passes, publishes it.
- **Agent**: an agent lane that writes or fixes the text by hand sets
  `made_by = agent`. Still machine-made: it shows the mark until a person
  confirms it.
- **Human**: a person may create a translation with empty text
  (`made_by = human`) and write it in Qto like any document; it carries no
  mark.
- The hub never calls the translation API: no new key in Cloud Run, and the
  repo's "service accounts only, per environment" rule holds unchanged.

### 6.2 How they are checked, published and confirmed

The language rule (global CLAUDE.md "Spawn an agent", owner msg 36b3ff7f)
says no user-facing text in several languages ships without a Google Cloud
Translation check. For a Qto translation that check is a doc mode of
`do_spl_lang_review_gct`: `LANG_GCT_DOC=<translation id>` back-translates
each section to the source language and compares it with the source as the
action compares keys today (exact after normalisation: `match` or
`differs`; a changed placeholder or code block is a failure), writes the
report to `LANG_GCT_OUT_DIR/<run id>.json` and, only when no row failed,
records the run id with the translation's `rev` and the sum of its item
`rev`s it read (`check_run`, `check_rev`, `check_item_rev`). This check applies to
every translation, whoever wrote it.

| state | who sees it | mark |
|---|---|---|
| `draft` | those who may edit the source | "draft" |
| `published`, machine-made, not confirmed | every reader of the source (Q3 = E) | "machine translated, not yet confirmed" |
| `published`, confirmed or `made_by = human` | every reader of the source | none |

- **Publish** (`state = published`) is refused (`409 check_stale`) unless
  `check_rev` and `check_item_rev` equal the translation's current ones,
  i.e. the check read the text as it is now. So readers see a published
  machine translation only once its GCT check passed (Q3 = E).
- An edit of a published translation keeps it published; its next check
  runs on the next `do_spl_doctree_translate` or by hand. (Unpublishing on
  every edit would hide a whole translation for a typo fix.)
- **Confirm** (`{confirm: true}`) sets `confirmed_by` to the caller's human
  and `confirmed_at`; it needs a person (`docTreeHuman` non-empty,
  `wsdoc_lock.go:27-37`), else `403 confirm_needs_human`. Q2 = C: the mark
  stays on "until a person confirms it".
- A machine pass (`do_spl_doctree_translate`) that changes any section of a
  confirmed translation clears `confirmed_by`: the new text is the
  machine's again.

### 6.3 Staleness

- A translation records the source `rev` and the sum of the source's item
  `rev`s it was made from (`source_rev`, `source_item_rev`). The head
  reports `stale: true` when the source has moved past either (structural
  ops bump the doc rev, text edits only the item rev: spec 113 section 5
  says why both count).
- `source_item_rev` and `check_item_rev` hold the sum of the item revs, the hidden root's included, not
  the highest one (SPL-7156): an edit of any other item leaves the highest
  as it was. The sum alone would miss a deleted section made up for by
  edits; the doc rev, always compared with it, covers that. A row that still
  holds a highest rev reads as stale and needs a new check. An edit of the
  root's attrs (`topic_id`, `assets`, `goal`) counts as an edit too.
- The WUI shows a stale translation with a note ("the original changed
  after this translation") and a link to the source.
- `do_spl_doctree_translate` on an existing translation re-translates only
  the sections whose source item rev is newer, adds new sections and marks
  removed ones, through `attrs.translation_of`; a section a human edited
  after the last machine pass is left alone and listed in the report.

## 7. Export

### 7.1 md export (Q6 = A)

- The map `qto-docs.tsv` gains an optional fourth column: the languages to
  export, comma-separated, default none. A row without it exports as today,
  so all 342 rows and the files they write stay byte-identical (red control
  in row X1).
- A listed language writes the published translation to the sibling path
  `<dir>/<stem>.<lang>.md`; its generated-from line names the translation
  id, its source id, its language and, for a machine-made translation not
  yet confirmed, the mark of section 6.2. A missing or unpublished
  translation writes nothing and is listed in the action's output.
- `do_spl_doctree_import_md` never reads a `.<lang>.md` file into a source
  document.
- The public-repo guard of spec 137 `publish.md` section 2.4 applies to a
  translation as to its source.

### 7.2 Wiki

No wiki publisher is on master (section 1.5). This spec sets only the rule:
a namespace's `publish` rule gains `langs` (default: the source language
only); a wiki publisher writes each listed language's published translation
to its own wiki page or branch, named by the wiki connector spec. Its build
is not a row here; it belongs to the wiki connector lane named in spec 137
`namespaces.md` section 0.2.

## 8. Search

- No index change: the `spool_search` configuration is language-neutral
  (`0048_search_spool_search.sql:30-34`), and a translation's items get the
  same generated column (`0227_workspace_doc_search.sql:37`; its title the
  doc column of `:41`), so a Finnish word matches a Finnish section with
  the code that exists.
- The doc search (`search_docs_postgres.go:96-112`) returns a translation's
  hit under its **source** doc id, with the hit's `lang`; hits of one source
  in several languages fold into one, the reading language's first, then
  the source's. Reading rights are the source's (section 3.1 rule 3), and a
  translation in a language turned off is not searched.
- The WUI search link (`search-results.mjs:302`) opens the hit under the
  hit's language prefix, so a Finnish match opens the Finnish text. A hit of
  a document with no translation this reader may find (`has_translation`
  false or not sent) keeps the prefix of the page the reader is on.
- Drafts are found only by those who may edit them.

## 9. Build rows (final; disjoint files)

Each row is one lane; the kind follows the fleet table. A row starts when
every row in its last column has landed. No file is in two rows; paths
under `internal/` and `cmd/` are in `csi-spl-api/src/go/spool-hub-api/`.

| row | files | red-control test | kind | after |
|---|---|---|---|---|
| L1 store | new migration `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_doc_translation.sql` (number from `do_rdb_migration_next`: the table, `workspace_doc.lang`, `tenants.doc_locales`); new `internal/store/workspace_doc_translation.go` + `workspace_doc_translation_test.go` (create, list, state, check, confirm, and the `doc_locales` read the hub checks) | Postgres: a tenant-a session cannot insert a row naming tenant b's doc; a translation of a translation is refused; deleting the source deletes its translations; a `doc_locales` code outside the 19 is refused. Red: with the composite FK, the trigger or the CHECK removed, the test fails | complex_coding | - |
| L2 hub | `internal/store/wsdoc_hub.go` (list excludes translations, head resolves `?locale=`); `internal/hub/wsdoc_tree.go` (the route lines `:123-151`, `?locale=` on the reads); new `internal/hub/wsdoc_translation.go` + `wsdoc_translation_test.go` | a reader denied the source (ACL, namespace readers, `restricted_to_human`) gets `404` on its translation; the list holds the source once; a language not in `doc_locales` is `400 locale_not_on`; publish without a check of the current revs is `409 check_stale`; an agent's confirm is `403 confirm_needs_human`; a reader sees a published unconfirmed gct translation with `machine: true` and never a draft. Red: with the source check removed the read returns 200 | complex_coding | L1 |
| L3 search | `internal/store/search_docs_postgres.go` + `internal/store/search_docs_test.go` | a Finnish-only word finds the source id with `lang: fi`; one source matched in two languages is one hit; a draft is not found by a reader. Red: without the fold, two hits | simple_coding | L2 |
| S1 tenant setting, hub | `internal/hub/tenant_settings.go` + `tenant_settings_test.go`; `internal/store/tenant_settings.go` | `GET /v1/tenant/settings` returns `doc_locales`; `PATCH` sets it under the permission the route already checks (`rbac.TenantSettings`, `tenant_settings.go:130`), a caller without it is `403`, a code outside the 19 is `400 bad_setting`. Red: with the permission check removed a member's PATCH succeeds | simple_coding | L1 |
| C1 CLI | `cmd/spool/doctree.go` (`$SPOOL_DOCTREE_LOCALE` as `?locale=`), `cmd/spool/doctree_help.go`; new `cmd/spool/doctree_translation.go` + `doctree_translation_test.go` (the three verbs of section 4.3) | with a stub hub: `SPOOL_DOCTREE_LOCALE=fi` sends `?locale=fi` on every read verb and a bad code fails before any call; each verb sends its route and body. Red: with the env read removed, no `?locale=` | simple_coding | L2 |
| W1 WUI read | `csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue`, `-doctree-api.ts`, `-doc-anchor.ts`, new `DocLangMenu.vue`; `csi-spl-wui/src/utils/search-results.mjs`; `csi-spl-wui/i18n/locales/*.json` (every new key of W1, `Lang-review: gct <run id>`); new e2e `csi-spl-wui/tests/e2e/qto-doc-lang.test.mjs` | mock tenant e2e: `/fi/workspace/docs?doc=<src>` shows the Finnish text; a published unconfirmed one shows the mark; with no translation, the source, the note and `lang="en"`; `#ws-doc-<source item>` scrolls to its Finnish section; a copied permalink keeps `/fi/`; the menu lists only turned-on languages. Red: the same e2e with `?locale=` not sent fails | complex_coding | L2 |
| W2 WUI tenant setting | `csi-spl-wui/src/pages/tenant-settings/general.vue`, `csi-spl-wui/src/utils/tenant-settings.mjs`, `csi-spl-wui/src/utils/tenant-settings-mock.mjs`, `csi-spl-wui/tests/unit/tenant-settings.test.mjs`; its two keys in `csi-spl-wui/i18n/locales/*.json`; new e2e `csi-spl-wui/tests/e2e/doc-locales-setting.test.mjs` | a member allowed Tenant settings turns `fi` on and the PATCH carries `doc_locales: ["fi"]`; one without it keeps the page's no-access line: no control and no read the hub refuses. Red: with that guard removed the control shows for both. Left for a row of its own: the list read-only for that member, which needs a hub read of `doc_locales` open to members | simple_coding | W1, S1 |
| T2 doc check | `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh` (doc mode, `LANG_GCT_DOC`), `csi-spl-orc/src/bash/scripts/lang-review-gct.py`, `csi-spl-orc/src/bash/tests/spl-lang-review-gct.tst.sh` | with a stub API: a translation whose back translation drops a placeholder is a failure row and no check is recorded; a clean one records `check_run` with the revs it read. Red: the same doc with the placeholder kept passes | secret | C1 |
| T1 translate action | new `csi-spl-orc/src/bash/run/spl-doctree-translate.func.sh`; new `csi-spl-orc/src/bash/tests/spl-doctree-translate.tst.sh` | with a stub API: code blocks, anchors and `{placeholders}` come back untouched; a passing check publishes, a failing one leaves a draft; a second run touches only the changed section and clears a confirm. Red: a stub that translates a code block fails the test | secret | C1, T2 |
| X1 md export | `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh`, `csi-spl-orc/src/bash/run/spl-doctree-md.py`, `csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh` | a row with `fi` in column 4 writes `<stem>.fi.md`; a 3-column row writes output byte-identical to `origin/master`'s. Red: with the column check dropped a 3-column row writes a `.fi.md` | simple_coding | C1 |
| D1 docs | `csi-spl-doc/doc/help/docs.md` (the readers' help page: the language menu, the marks, Tenant settings' languages); this spec's version log | review only | specs_and_docs | W1, W2, T1 |

T1 and T2 are `secret` because they handle the project service account's
token (the data rule of the global CLAUDE.md). The wiki publisher (section
7.2) is not a row. W1 and W2 both add keys to the locale files, W2 after W1.
Order for a planner: L1; then L2 and S1; then L3, C1 and W1; then
W2, T2 and X1; then T1; then D1.

## 10. The questions (answered)

The dispatch holder posted this form in t1 e78be654 as two polls
(fd5f8096: Q1, Q2, Q4, Q6; 5f4c50a7: Q3, Q5). The owner's answers are in
section 0.1; each question below names its answer.

| Q | question | options | answer |
|---|---|---|---|
| Q1 | Which languages should a Qto doc support? | (B) Only the languages each workspace turns on; (A) All 19 WUI languages | **B** (msg dc72b0d0) |
| Q2 | How should a new language version start? | (C) Machine draft (Google Cloud Translation), marked until a person confirms it; (D) Empty: people write each language by hand | **C** (msg dc72b0d0) |
| Q3 | Only if Q2 is C (it is, see Q2): who sees a machine draft before a person confirms it? | (E) Readers too, marked "machine translated, not yet confirmed", once the GCT check passes; (F) Only its editors, until a person confirms it | **E** (msg b7565ddd) |
| Q4 | How does a reader pick the document's language? | (A) It follows the /<lang>/ prefix of the UI, plus a language menu on the doc; (B) Its own selector, independent of the UI language | **A** (msg dc72b0d0) |
| Q5 | What is a document's default (source) language? | (A) The workspace's language (Tenant settings), English when unset; (B) Always English | **A** (msg b7565ddd) |
| Q6 | Are translations exported to md files in git? | (A) Only the languages listed per row in qto-docs.tsv, none by default; (B) Never: the md export stays in the source language only | **A** (msg dc72b0d0) |

Q1 and Q2 are 9014384f's two questions, verbatim, with the keys it used.

## 11. Version log

- v0.1 (2026-12-06, c-484): first draft, on `origin/master` `4b561be16`.
- v0.2 (2026-12-06, c-484): send-back of the dispatch holder c-003 (msg
  f5b5a98f): Q1 and Q2 are 9014384f's questions verbatim, unanswered; the
  draft publish policy becomes Q3, asked only if Q2 = C; every part that
  holds for one answer only is marked [Q1] or [Q2].
- v0.3 (2026-12-07, c-351): the owner's six answers (section 0.1: Q1 B,
  Q2 C, Q3 E, Q4 A, Q5 A, Q6 A; msgs dc72b0d0, b7565ddd) are decided and
  every [Q1]/[Q2] alternative they ruled out is gone; the grok panel seat
  g-010's notes N1-N13 (msg eed72639) are folded; every cite re-read on
  `a6888cdf41`; the build rows are final and disjoint (S1, C1, W2 added).
  Changes per answer:
  - Q1 B: `tenants.doc_locales`, `400 locale_not_on`, rule 6 of 3.1 (a
    language turned off), rows S1 and W2.
  - Q2 C: the machine draft is how a translation starts; `made_by` keeps
    `gct` with no condition; the confirm (`confirmed_by`, `403
    confirm_needs_human`).
  - Q3 E: section 6.2's table: a published machine draft is visible to
    readers with the mark, publish needs a check of the current revs
    (`check_rev`, `check_item_rev`, `409 check_stale`).
  - Q4 A: section 4.1 states it; the menu changes the UI prefix.
  - Q5 A: sections 2 and 5 state it as decided.
  - Q6 A: section 7.1 states it.
  N1 nuxt cites `:257-277`, `:278-282`, `:764`, `:767`; N2 `?q=` at
  `WorkspaceDocsPage.vue:86`, the others per line; N3 `router.options.ts`
  server `:14`, browser `:15-17` and `plugins/locale-routes.client.ts`;
  N4 `0227:37` item column, `:41` doc title column; N5 the wiki grep lists
  all four files; N6 Q5 decided; N7 the CHECK has no condition left; N8 the
  CLI env is row C1 (section 4.3); N9 section 10 is a decided table, no
  conditional form left; N10 rows S1 and W2 name their files; N11
  `wsdoc_hub.go:55` namespace filter named; N12 no change (the owner's
  words stay verbatim); N13 T2 names `spl-lang-review-gct.tst.sh`.
- Row L1 built (2026-12-21, c-325, SPL-8868; owner msg dfbfb823): rdb
  `0410_workspace_doc_translation.sql` and
  `internal/store/workspace_doc_translation.go` (create, list, get, by doc,
  state, check, confirm, delete, `DocLocales`). Built beyond the section 3.1
  sketch: an AFTER DELETE trigger drops the translation's document with its
  row, so deleting the source deletes its translations; `human_lock` on the
  source (0256); the copy leaves out the root's operational attrs. Red
  controls in `workspace_doc_translation_test.go`.
- Row L2 built (2026-12-30, c-623, SPL-7156): `internal/hub/wsdoc_translation.go`
  and the reads of `wsdoc_tree.go`, `wsdoc_nodes.go`, `wsdoc_media.go` and
  `wsdoc_assets.go`. What a later row needs to know:
  - The create is `POST .../{doc}/translations` with `lang` in the body
    (section 4.2, changed above); row C1's `translation-add` sends that.
  - `docTreeCaller` checks the source for every route with a `{doc}`, so a
    translation's own id is `404` where its source is not readable, and for a
    reader while it is a draft or its language is off. The doc ACL (0192) and
    the namespace readers (spec 137) are checked for translations only: no
    route checks them for the source document itself yet (spec 137 NS-2).
  - The write right is the source's too: the translation of a `/prompts/sys`
    document is written by the workspace's admins only (spec 200 section 6.3).
  - Locking or unlocking the source does the same to its translations; a lock
    on a translation itself is `422 refused`.
  - Beside the list, the folder tree, the doctree search over all documents
    and the prompt lookup by title leave translations out. The global search
    (`search_docs_postgres.go`) does not yet: until row L3 lands it can return
    a draft, once a workspace has turned a language on.
  - `made_by: human` is a signed-in member's only (`403 confirm_needs_human`);
    left out, it is the caller's kind. `{confirm: false}` clears a confirm:
    row T1 sends it after a machine pass changed the text.
  - An image or asset the translation does not hold is served from its source.
- Row L3 built (2026-12-30, c-226, SPL-7156): `search_docs_postgres.go`. A
  match in a translation is a hit on its source document and source section,
  with `Lang`. What a later row needs to know:
  - Matches of one source in several languages keep one language: the reading
    language, else the source's, else the first by code. Several sections
    matching in that language stay several hits, as in an untranslated
    document.
  - The store reads the viewer's roles and `docs.write` itself, so drafts,
    turned-off languages and a source the viewer may not read are closed with
    no hub change. A draft of a `/prompts/sys` document is found by nobody.
  - Not built, `internal/hub/search.go` is in no row: the hub has to pass the
    reading language (`store.WithDocSearchLang`) and put `lang` on the docs
    hit. Until then the source's language is preferred and the wire has no
    `lang`; row W1's link needs it.
- Row S1 built (2026-12-30, c-850, SPL-7156): `doc_locales` on
  `GET` and `PATCH /v1/tenant/settings`. What a later row needs to know:
  - The PATCH replaces the whole list; a code given twice is kept once, in
    the order given. `[]` turns every language off; left out or `null`, the
    list stays as it is.
  - A code is one of the 19, exactly as written (`FI`, `sv-SE` and `""` are
    `400 bad_setting`), checked before anything of that PATCH is written.
  - `GET` needs `tenant.settings` too, as before: a member without it gets
    `403`, so row W2's read-only list needs another source for that member.
- Row W2 built (2026-12-31, c-044, SPL-7156): Tenant settings -> General lists
  the 19 languages, each on or off and saved at once. A hub that sends no
  `doc_locales` shows no list. The read-only list for a member without
  `tenant.settings` is not built: the hub answers that member `403` (row S1),
  so it waits for a hub read open to members.
