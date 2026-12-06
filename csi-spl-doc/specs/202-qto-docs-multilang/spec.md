# Spec 202: Qto docs in several languages, `/<lang>/` URLs, English the default

Version **v0.2** (2026-12-06), draft by lane c-484 (claude; agy, the
specs_and_docs main, is out of weekly quota until about 2026-12-10). Issue
SPL-7156, epic SPL-2403, parent spec
[113](../113-workspace-docs-qto/spec.md). Docs only: this spec builds
nothing. The build rows are in section 9; the open questions are the one
form in section 10.

## 0. The owner's words (HUM-10, t1 topic e78be654)

- 2026-12-03 11:15Z: "add in-build multi-language support for the qto docs"
- 11:16Z: "the qto docs must be able to suppport multiple lanaguages , inbuild
  means that the url scheme should suppor tthe /<<lang>>/ format"
- 11:16Z: "and the default will be english , which is the default language
  for the spool-hub 's spool-hub workspace"
- 2026-12-05 20:22Z, msg e708ee48, poll 71ef5622 "Start multi-language Qto
  docs (SPL-7156)?": "GO - Go: queue its spec lane"

The scope proposal of c-003 (msg 9014384f, 2026-12-03 11:17:40Z) asked two
questions the owner never answered; the owner's only later answer is the GO
of poll 71ef5622 above. This spec assumes no answer to either. They are Q1
and Q2 of section 10, worded verbatim as 9014384f (relayed by the dispatch
holder c-003, msg f5b5a98f, 2026-12-06):

- "Which languages should a Qto doc support? (A) All 19 WUI languages (B)
  Only the languages each workspace turns on"
- "How should a new language version start? (C) Machine draft (Google Cloud
  Translation), marked until a person confirms it (D) Empty: people write
  each language by hand"

Every part of this spec that holds only for one answer says so: **[Q1]**
marks what depends on the language set (a per-workspace switch exists only
with Q1 = B), **[Q2]** marks what exists only with machine drafts (Q2 = C).

## 1. Today, measured on `origin/master` `4b561be16`

Every reference below was read on `4b561be16` (2026-12-06).

### 1.1 The WUI already has `/<lang>/` routes, for its UI text only

| fact | where |
|---|---|
| 19 locales; `en` is the default and has no prefix | `csi-spl-wui/nuxt.config.ts:256-275` (the list), `:276-281` (`NUXT_PUBLIC_DEFAULT_LOCALE`, else `en`) |
| Routing strategy `prefix_except_default`, no browser detection in the module | `csi-spl-wui/nuxt.config.ts:764-767` |
| Every page gets its `/<code>/...` copy when the router is made | `csi-spl-wui/src/app/router.options.ts:9, 14` (`expandLocaleRoutes`) |
| The cnf holds the same set and default | `csi-spl-cnf/csi-spl/all.env.yaml:1094-1102` (`env.i18n.default_locale: en`) |
| A workspace has its own language, NULL = the hub default | `csi-spl-rdb/src/sql/postgres/spool-hub/0074_tenant_settings.sql:25-28` (`tenants.default_locale`, CHECK on the 19 codes) |
| The Qto page is one route, `/workspace/docs`, a thin shell | `csi-spl-wui/src/pages/workspace/docs.vue:1-15` |
| The page reads `?doc=`, `?view=`, `?q=`, `?in=` | `csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue:131-137` |

So `/fi/workspace/docs?doc=<id>` works today: Finnish UI text around the
document's one text. "In-build" support (section 0) means the same prefix
also picks the document's text.

### 1.2 Prior art: the blog already serves per-locale text with an English fallback

- A post with no copy in the reader's locale is shown in English, marked
  `lang="en"`, with a "pending" note: `csi-spl-wui/src/pages/blog.vue:66, 80, 143`.
- Blog-only locales are path-read: `csi-spl-wui/nuxt.config.ts:377-385`.
- The hub's locale precedence for a label (`?locale=`, else `X-Locale`, else
  `Accept-Language`; fallback to the master locale, then the entry's own
  text): `csi-spl-api/src/go/spool-hub-api/internal/hub/cost_labels.go:32-40`,
  normalised by `internal/i18n/i18n.go:49` (`Normalize`).

### 1.3 The Qto store has no language anywhere

- `workspace_doc` and `workspace_doc_item` have no language column:
  `csi-spl-rdb/src/sql/postgres/spool-hub/0157_workspace_docs.sql:33-55`.
- **`attrs.lang` is taken**: a code section keeps its source language there
  (`{"kind":"code","src":"make deploy","lang":"sh"}`,
  `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_media_test.go:91`).
  A document's language must never be stored under `attrs.lang`.
- A document has at most one place in a tree:
  `0165_workspace_doc_node.sql:77` (`workspace_doc_node_one_place ON (doc_id)`).
  A document with no node row is legal and has no place in any namespace
  subtree or outline (spec 137 `namespace-toc.md:104-105`).
- Every document belongs to one namespace: `0349_workspace_doc_namespace.sql:219, 261`
  (`workspace_doc.namespace_id`, then `SET NOT NULL`).
- The doc list reads every `workspace_doc` row of the tenant with its hidden
  root, no node join: `csi-spl-api/src/go/spool-hub-api/internal/store/wsdoc_hub.go:51-54`.

### 1.4 The hub doctree API

- Routes: `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go:123-151`
  (list, create, search, nodes, folders, `{doc}` head, children, subtree,
  grid, items, topic, lock, images, media, assets). No route reads a language.
- `?fs=` is the one tree selector: `wsdoc_tree.go:178-205` (`docTreeCaller`;
  anything other than `workspace` or `repo` is `400 bad_query`).
- The namespace HTTP routes of spec 137 `namespaces.md` are not on master
  yet; NS-2b (`4b561be16`) landed the store side only.

### 1.5 Permalinks, export, search, the language check

- A Qto permalink is built without the locale prefix:
  `csi-spl-wui/src/components/workspace-docs/-doc-anchor.ts:39-40`
  (`docLink`, path `/workspace/docs`, through `router.resolve`; callers
  `QtoFileTree.vue:435`, `composables/useDocPermalink.ts:28`). A link copied
  on `/fi/...` opens in English UI.
- The search result link has no prefix either:
  `csi-spl-wui/src/utils/search-results.mjs:302`.
- md export: `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh:3-27`,
  one md file per mapped doc, the map `csi-spl-doc/doc/md/qto-docs.tsv`
  (doc id, md path, workspace; 342 rows on `4b561be16`, `wc -l`).
- Wiki: a namespace's `publish.mode` may be `wiki`
  (`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_namespace.go:191`);
  no wiki publisher exists on master (`grep -rlni wiki` over
  `csi-spl-api/src/go/spool-hub-api/internal` and `csi-spl-orc/src/bash/run`
  finds only that store file and the md export's heading-level note).
- Search is language-neutral: one text search configuration, `simple` plus
  `unaccent` (`0048_search_spool_search.sql:30-34`), on stored generated
  columns of the items (`0227_workspace_doc_search.sql:37, 41`). The doc
  search joins `workspace_doc_item` to `workspace_doc` and filters by
  namespace, not by tree node (`internal/store/search_docs_postgres.go:96-112`).
- The language check of the fleet language rule,
  `do_spl_lang_review_gct` (`csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh:3-35`),
  reads WUI locale JSON files only (`LANG_GCT_FILES`, `:9`): it has no
  input for a Qto document today.

## 2. Terms

- **Source document**: the document as written, in its **source language**.
- **Translation**: a copy of a source document in one other language.
- **Workspace language**: `tenants.default_locale`, else cnf
  `env.i18n.default_locale` (`en`). For the spool-hub workspace that is
  English (section 0). Q5 asks whether a workspace's language or always
  English is the default.
- **Reading language**: the language the reader asked for, i.e. the
  `/<lang>/` prefix of the WUI URL (no prefix = the default locale), or
  `?locale=` on the hub API.

## 3. Storage: one document per language, linked to its source

### 3.1 Decision (recommended; the review may change it)

A translation is its own `workspace_doc` with its own items, `rev`, lock and
rev log, linked to its source by a new table:

```sql
CREATE TABLE workspace_doc_translation (
    tenant_id       text        NOT NULL,
    source_doc_id   uuid        NOT NULL,
    lang            text        NOT NULL,
    doc_id          uuid        NOT NULL,
    source_rev      bigint      NOT NULL,  -- source workspace_doc.rev when made
    source_item_rev bigint      NOT NULL,  -- highest source item rev when made
    made_by         text        NOT NULL CHECK (made_by IN ('gct', 'agent', 'human')),  -- 'gct' only with Q2 = C
    state           text        NOT NULL CHECK (state IN ('draft', 'published')),
    check_run       text        NOT NULL DEFAULT '',  -- the gct run id, section 6.2
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, source_doc_id, lang),
    UNIQUE (doc_id),
    FOREIGN KEY (tenant_id, source_doc_id) REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant_id, doc_id)        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);
```

plus `workspace_doc.lang text NULL` (the source language; NULL = the
workspace language), CHECK on the 19 codes as `0074_tenant_settings.sql:26-28`.
**[Q1]** With Q1 = B the workspace's turned-on languages are a new tenant
setting (`tenants.doc_locales text[]`, each one of the 19 codes, set on
Tenant settings by its admin), and a translation into a language not in it
is refused; with Q1 = A there is no such setting and every one of the 19
codes is allowed.
Tenant RLS ENABLE and FORCE, `tenant_scope` + `operator_scope`, and the
`system` read policy of `0191`, as every Qto table (spec 113 section 2.2).
A translation's `lang` is never the source's own language, and a translation
is never itself a source (a trigger refuses a row whose `source_doc_id` is
some row's `doc_id`).

Rules that follow:

1. **A translation has no tree node.** It never shows in the file tree, a
   namespace outline or the export map of its own; the tree shows the source
   (`0165:77` stays one place per document; `namespace-toc.md:104-105`
   already treats a node-less doc as outside every outline).
2. **It shares its source's namespace** (`namespace_id` copied at creation,
   and kept equal to the source's; spec 137 Q4=A keeps a document inside one
   namespace).
3. **Reading rights are the source's.** `workspace_doc_acl_effect` walks the
   node ancestry (`0192_workspace_doc_acl.sql:58-70`), which a translation
   does not have, so every read of a translation is checked against its
   source: namespace readers, the doc ACL, and `restricted_to_human`
   (`0256`). A translation is never readable where its source is not. Red
   control in row L2.
4. **The doc list excludes translations** (`wsdoc_hub.go:51-54` reads every
   `workspace_doc` row today):
   `NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = d.id)`.
5. **Sections map to the source's**: every translation item keeps the
   source item it renders in `attrs.translation_of` (the source item id;
   never `attrs.lang`, section 1.3). That keeps section links
   (`#ws-doc-<item id>`) working across languages (section 4.3) and lets a
   re-translation touch only the changed sections (section 6.3).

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

| URL | shows |
|---|---|
| `/workspace/docs?doc=<source id>` | the source text (unchanged: every link of today keeps working) |
| `/<lang>/workspace/docs?doc=<source id>` | the `<lang>` translation if one is published, else the source with a "not translated yet" note and `lang="<source lang>"` on the article (the blog's pattern, `pages/blog.vue:66, 80`) |
| `/<lang>/workspace/docs/<ns path>?doc=<source id>` | the same inside a namespace, once spec 137's `docs/[[...ns]].vue` route lands (`namespaces.md` section 3.1 already allows the optional locale prefix) |
| `/<lang>/workspace/docs?doc=<translation id>` | redirects (`router.replace`) to the source id under that prefix; a translation id never stays in a URL |
| `?view=`, `?q=`, `?in=`, `#ws-doc-<item>` | unchanged |

`<lang>` is one of the 19 codes of `nuxt.config.ts:256-275`; the router
already makes every prefix (`router.options.ts:14`), so no new page file is
needed. The default locale has no prefix (`prefix_except_default`). Q4 asks
whether the document follows the UI prefix (recommended) or has its own
selector.

A language menu on the doc header lists the source and each translation
(published ones to readers; drafts to those who may edit them), each a link
to the same doc under that prefix.

### 4.2 Hub API

- Every doctree read of one document (`GET /v1/workspace/doctree/{doc}` and
  its `/children`, `/subtree`, `/grid`, `/images`, `/assets`) takes
  `?locale=<code>`, normalised by `i18n.Normalize`: the parameter name
  `cost_labels.go:32` already uses. No `Accept-Language` or `X-Locale`
  fallback here: the doc text is chosen by the URL only, so a shared link
  always shows the same language.
- `{doc}` is the source id in links; the head returns `doc_id` (the
  document actually served), `source_doc_id`, `lang`, `fallback` (true when
  the asked language has no published translation), `stale` (section 6.3)
  and `translations: [{lang, state, stale}]`.
- Writes take the served `doc_id` (a translation is edited as a document);
  its structural ops and edits are the spec 113 section 3.3 ops unchanged.
- New: `GET /v1/workspace/doctree/{doc}/translations`,
  `POST /v1/workspace/doctree/{doc}/translations/{lang}` (create: a copy of
  the source's structure with `attrs.translation_of` set; the text is empty,
  or **[Q2]** with Q2 = C the machine draft of section 6.1), `PATCH` of the
  same (`state`), and `DELETE`. Permission: the source's write permission.
  `400 bad_locale` for a code outside the 19 or equal to the source
  language, and **[Q1]** with Q1 = B for a code the workspace has not
  turned on; `409 translation_exists`.
- `?locale=` on a list, nodes or search call does not change which
  documents are listed; it only picks the title shown (the published
  translation's title).
- The CLI (`spool doctree`) passes `$SPOOL_DOCTREE_LOCALE` as `?locale=`,
  as it passes `$SPOOL_DOCTREE_FS` as `?fs=` today.

### 4.3 Permalinks and old URLs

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
  translated text where one exists). The spec 137 namespace redirects
  (alias table, legacy doc link) are kept and carry the prefix through.

## 5. Default and fallback

1. The reading language is the URL prefix; no prefix = the default locale
   (`en`, cnf `env.i18n.default_locale`).
2. If the document has a published translation in it, that is served.
3. Else the source is served with `fallback: true`, the "not translated yet"
   note and the source's `lang` on the article; the UI chrome stays in the
   reading language.
4. A source written in a language other than English, read with no prefix,
   is served as written: there is no English of it until someone makes one.
5. A document's source language defaults to the workspace language (section
   2); for the spool-hub workspace that is English (section 0).

## 6. Making and checking translations

### 6.1 Who makes them

- **Human**: creates the translation (section 4.2) and writes it in Qto like
  any document. `made_by = human`.
- **Machine draft, [Q2] only with Q2 = C** (with Q2 = D a translation
  starts empty and people write it, `made_by = human` or `agent`; the
  action below, row T1 and the `gct` value are not built): a new box action
  `do_spl_doctree_translate`
  (`DOC=<source id> LANG=<code> ENV=<env>`) reads the source through
  `do_spl_desk_doctree`, sends each section's title and body to Google Cloud
  Translation v3 under the env's project service account (the identity path
  of `spl-lang-review-gct.func.sh:28-34`: the key's `client_email`, a
  throwaway `CLOUDSDK_CONFIG`, the token on a file descriptor, never the
  owner account), keeps code blocks, inline code, link targets,
  `{placeholders}` and section anchors untranslated (`translate="no"`
  spans, as the gct check already does for placeholders), and writes the
  result as a translation with `made_by = gct`, `state = draft`. An agent
  lane that writes or fixes the text by hand sets `made_by = agent`.
- The hub never calls the translation API: no new key in Cloud Run, and the
  repo's "service accounts only, per environment" rule holds unchanged.

### 6.2 How they are checked (the fleet language rule)

The language rule (global CLAUDE.md "Spawn an agent", owner msg 36b3ff7f)
says no user-facing text in several languages ships without a Google Cloud
Translation check. For a Qto translation that check is a doc mode of
`do_spl_lang_review_gct`: `LANG_GCT_DOC=<translation id>` back-translates
each section to the source language and compares it with the source as the
action compares keys today (exact after normalisation: `match` or
`differs`; a changed placeholder or code block is a failure), writes the
report to `LANG_GCT_OUT_DIR/<run id>.json`, and records the run id in
`workspace_doc_translation.check_run`. Moving a translation from `draft` to
`published` is refused without a check run newer than its last edit and
with no failure row. This check applies to every translation, whoever wrote
it. **[Q2]** With Q2 = C, 9014384f's C says a machine draft is "marked until
a person confirms it": the mark ("machine translated, not yet confirmed")
stays on until a person confirms the translation. Whether readers see a
marked draft before that, or only its editors do, is Q3 of section 10,
asked only if the answer to Q2 is C.

### 6.3 Staleness

- A translation records the source `rev` and highest item `rev` it was made
  from (`source_rev`, `source_item_rev`). The head reports `stale: true`
  when the source has moved past either (structural ops bump the doc rev,
  text edits only the item rev: spec 113 section 5 says why both count).
- The WUI shows a stale translation with a note ("the original changed
  after this translation") and a link to the source.
- **[Q2]** `do_spl_doctree_translate` on an existing translation re-translates only
  the sections whose source item rev is newer, adds new sections and marks
  removed ones, through `attrs.translation_of`; a section a human edited
  after the last machine pass is left alone and listed in the report.

## 7. Export

### 7.1 md export

- The map `qto-docs.tsv` gains an optional fourth column: the languages to
  export, comma-separated, default none. A row without it exports as today,
  so all 342 rows and the files they write stay byte-identical (red control
  in row X1).
- A listed language writes the published translation to the sibling path
  `<dir>/<stem>.<lang>.md`; its generated-from line names the translation
  id, its source id and its language. A missing or unpublished translation
  writes nothing and is listed in the action's output.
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
  same generated columns (`0227_workspace_doc_search.sql:37, 41`), so a
  Finnish word matches a Finnish section with the code that exists.
- The doc search (`search_docs_postgres.go:96-112`) returns a translation's
  hit under its **source** doc id, with the hit's `lang`; hits of one source
  in several languages fold into one, the reading language's first, then
  the source's. Reading rights are the source's (section 3.1 rule 3).
- The WUI search link (`search-results.mjs:302`) opens the hit under the
  hit's language prefix, so a Finnish match opens the Finnish text.
- Drafts are found only by those who may edit them.

## 9. Build rows (disjoint files)

Each row is one lane; the kind follows the fleet table. A row starts when
the row in its last column has landed.

| row | files | red-control test | kind | after |
|---|---|---|---|---|
| L1 store | new migration `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_doc_translation.sql` (number from `do_rdb_migration_next`); new `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_translation.go` + `_test.go` | Postgres: a tenant-a session cannot insert a row naming tenant b's doc; a translation of a translation is refused; deleting the source deletes its translations. Red: with the composite FK or the trigger removed, the test fails | complex_coding | - |
| L2 reads | `internal/store/wsdoc_hub.go` (list excludes translations, head resolves `?locale=`); new `internal/hub/wsdoc_translation.go` + `_test.go`; the route lines of `internal/hub/wsdoc_tree.go:123-151` | a reader denied the source (ACL, namespace readers, `restricted_to_human`) gets `404` on its translation; the list holds the source once; publish without a fresh check run is refused. Red: with the source check removed the read returns 200 | complex_coding | L1 |
| L3 search | `internal/store/search_docs_postgres.go` + `search_docs_test.go` | a Finnish-only word finds the source id with `lang: fi`; one source matched in two languages is one hit. Red: without the fold, two hits | simple_coding | L2 |
| W1 WUI read | `csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue`, `-doctree-api.ts`, `-doc-anchor.ts`, new `DocLangMenu.vue`; `csi-spl-wui/src/utils/search-results.mjs`; `csi-spl-wui/i18n/locales/*.json` (new keys, `Lang-review: gct <run id>`); a new e2e | mock tenant e2e: `/fi/workspace/docs?doc=<src>` shows the Finnish text; with no translation, the source, the note and `lang="en"`; `#ws-doc-<source item>` scrolls to its Finnish section; a copied permalink keeps `/fi/`. Red: the same e2e with `?locale=` not sent fails | complex_coding | L2 |
| T1 translate action, **[Q2]** only with Q2 = C | new `csi-spl-orc/src/bash/run/spl-doctree-translate.func.sh`; new `csi-spl-orc/src/bash/tests/spl-doctree-translate.tst.sh` | with a stub API: code blocks, anchors and `{placeholders}` come back untouched; a second run touches only the changed section. Red: a stub that translates a code block fails the test | secret | L2 |
| T2 doc check | `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh` (doc mode) and its test | a translation whose back translation drops a placeholder is a failure row and its `check_run` is not recorded. Red: the same doc with the placeholder kept passes | secret | L2 (and T1 with Q2 = C) |
| X1 md export | `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh`, `spl-doctree-md.py`, `csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh` | a row with `fi` in column 4 writes `<stem>.fi.md`; a 3-column row writes output byte-identical to `origin/master`'s. Red: with the column check dropped a 3-column row writes a `.fi.md` | simple_coding | L2 |
| D1 docs | `csi-spl-doc/doc/help/docs.md` (the readers' help page); this spec's version log | review only | specs_and_docs | W1 |

T1 and T2 are `secret` because they handle the project service account's
token (the data rule of the global CLAUDE.md). The wiki publisher (section
7.2) is not a row. **[Q1]** With Q1 = B, row L1's migration also adds
`tenants.doc_locales` and its CHECK, L2 refuses a language not in it, and
one more row adds the setting to Tenant settings (WUI, `complex_coding`,
after L2); with Q1 = A none of that is built.

## 10. Open questions (one form)

The dispatch holder posts this form in t1 e78be654; the first option of each
question is the recommended one.

```poll
Q1 Which languages should a Qto doc support?
(B) Only the languages each workspace turns on
(A) All 19 WUI languages
Q2 How should a new language version start?
(C) Machine draft (Google Cloud Translation), marked until a person confirms it
(D) Empty: people write each language by hand
Q3 Only if Q2 is C: who sees a machine draft before a person confirms it?
(E) Readers too, marked "machine translated, not yet confirmed", once the GCT check passes
(F) Only its editors, until a person confirms it
Q4 How does a reader pick the document's language?
(A) It follows the /<lang>/ prefix of the UI, plus a language menu on the doc
(B) Its own selector, independent of the UI language
Q5 What is a document's default (source) language?
(A) The workspace's language (Tenant settings), English when unset
(B) Always English
Q6 Are translations exported to md files in git?
(A) Only the languages listed per row in qto-docs.tsv, none by default
(B) Never: the md export stays in the source language only
```

Q1 and Q2 are 9014384f's two questions, verbatim, with the keys it used; the
recommended option is listed first (B before A in Q1). Q3 is asked only when
Q2 is answered C.

## 11. Version log

- v0.1 (2026-12-06, c-484): first draft, on `origin/master` `4b561be16`.
- v0.2 (2026-12-06, c-484): send-back of the dispatch holder c-003 (msg
  f5b5a98f): Q1 and Q2 are 9014384f's questions verbatim, unanswered; the
  draft publish policy becomes Q3, asked only if Q2 = C; every part that
  holds for one answer only is marked [Q1] or [Q2].
