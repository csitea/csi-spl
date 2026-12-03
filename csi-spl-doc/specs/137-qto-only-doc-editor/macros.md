# Spec 137 addendum: wiki macros in Qto (heading anchors, inline TOC, live children list)

Status: **Draft v0.1** (2026-12-03; lane `a-396`; issue `SPL-7170`; epic `SPL-2398`).
Context keys (epic `CSI-140`): `CSI-149` (heading anchors + links), `CSI-150` (inline TOC element), `CSI-151` (live children / page-tree list).
Authority: this file for the three wiki macros in Qto; [spec.md](spec.md) for the parent Qto editor specification. Docs only: this spec builds nothing (`../README.md` §2.4).
Source: owner HUM-10 (via seat `c-376`, msg `538be7f7`; workspace `csitea` topic `ef232b15`, msgs `a4a90adf`, `976bca89`, and topic `283e1d2c`, msg `fab4a0de`).

Builds on, and does not repeat:
- [040 markdown compat](../040-spool-markdown-compat/spec.md) (allow-listed node tree, `markdown.mjs`, `MarkdownBlock.vue`, zero `v-html`)
- [113 workspace docs Qto](../113-workspace-docs-qto/spec.md) (`workspace_doc`, `workspace_doc_item`, rev locks)
- [114 workspace doc privacy and sharing](../114-workspace-doc-privacy-sharing/spec.md) (tenant isolation, privacy)
- [120 Qto doc tree](../120-qto-doc-tree/spec.md) (`workspace_doc_node` nested set, folders, tree order)
- [137 Qto as the only doc editor](spec.md) (§2 F22 fragment/anchor links, §4.3 permissions, §5.1–§5.3 export/publish)
- [138 Qto section links](../138-qto-section-links/spec.md) (canonical `#ws-doc-<item-uuid>` form A and `~<8-hex>` form D, sticky-bar scroll settle)
- [190 media in Qto docs](../190-qto-doc-media/spec.md) (`paraRuns` run-splitting pattern for non-markdown elements in paragraphs)

`<doc_uuid>`, `<item_uuid>`, `<folder_uuid>`, `<workspace>`, and `<anchor_id>` are placeholders. Every example in this document is synthetic; no customer or estate data appears here. Per the owner's wording rule, **workspace** is used throughout the prose; **tenant** appears only when citing existing database columns, SQL policies, or Go/TS identifiers.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/internal/`, `cmd/` = `csi-spl-api/src/go/spool-hub-api/cmd/spool/`, `wui/` = `csi-spl-wui/src/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `orc/` = `csi-spl-orc/src/bash/`. Every `file:line` citation was verified on `origin/master` `a3f777a201` (2026-12-03).

---

## 0. Owner's ask and binding constraints

Owner HUM-10 (via `c-376` `538be7f7`, workspace `csitea` topics `ef232b15` & `283e1d2c`):
- `a4a90adf`: replicate in Qto the wiki macros the import drops.
- `976bca89`: "so create more lanes and assign more agents if needed for this one".
- `fab4a0de`: "the work on this discussion is enormous and it must be delivered today": draft first, polish later.

What this binds:
- **M1 (Heading anchors & links — `CSI-149`)**: every heading in a Qto document gets a deterministic slug ID; explicit named anchors work mid-paragraph and before headings; intra-doc `[text](#id)` and cross-doc `[text](qto:<doc_uuid>#id)` links jump to their target without breaking Spec 138's `#ws-doc-<item_uuid>` links.
- **M2 (Inline TOC element — `CSI-150`)**: a single portable markdown macro renders the document's headings live inside a paragraph, obeys depth bounds, prints cleanly, and round-trips through Markdown and wiki export.
- **M3 (Live children / page-tree list — `CSI-151`)**: a single portable markdown macro renders a folder's or page's children live in Qto tree order with configurable depth, hides restricted documents per reader under PostgreSQL RLS (`0256` `human_lock`), and never leaks restricted titles into exports or shared caches.
- **M4 (Allow-listed rendering, zero `v-html`, zero SQL migrations)**: every macro renders through Vue components / `h()` (never `v-html` of user text), preserves `markdown.mjs`'s `md-` DOM-clobbering prefix, and requires **zero new database tables or SQL migrations**.

---

## 1. Ground truth on `origin/master` (`a3f777a201`)

Checked directly against `origin/master` `a3f777a201`:

| area | what exists today | gap for this spec |
|---|---|---|
| Qto section headings | `wui/components/workspace-docs/WorkspaceDocView.vue:97` renders `<h3 :id="anchor(it.id)">` (`ws-doc-<item_uuid>`) | No slug map over section titles; bare `#slug` links do not resolve |
| Anchor resolver | `wui/components/workspace-docs/-doc-anchor.ts:19-35` resolves form A (`#ws-doc-<uuid>`) and form D (`#<text>~<8-hex>`) only; unknown anchors scroll to top + status line (`wui/composables/useDocLanding.ts:84-90`) | Does not resolve explicit `<a id="...">` anchors or heading `#slug` targets |
| In-paragraph markdown | `WorkspaceDocView.vue:462` mounts `<MarkdownBlock :text="r.text" :bare="true" />` **without** `anchors: true` | In-body headings get no `id`; `#slug` links in paragraphs do not jump |
| Markdown slugifier | `wui/utils/markdown.mjs:417,461-463,622-664` has `ANCHOR_PREFIX = 'md-'`, `headingSlug()` (Unicode lowercase, punctuation stripped, `\s` -> `-`), duplicate suffix `-1`, `-2` (`csi-spl-wui/tests/unit/markdown.test.mjs:84-90`) | Runs per-paragraph (duplicate counters reset per section); unconditionally prefixes `#foo` to `#md-foo` (`:654-657`), which would corrupt `#ws-doc-<uuid>` if enabled directly; no empty-slug fallback |
| Link scheme gate | `wui/utils/link-target.mjs:125-134` permits only `http:`, `https:`, `mailto:`, `tel:`, `viber:`, `sgnl:` and safe relative URLs | `qto:<doc_uuid>` and `qto:<doc_uuid>#<id>` are rejected and stripped to plain text |
| Paragraph run splitter | `wui/components/workspace-docs/-doc-pics.ts:114-126` (`paraRuns`) splits section bodies into `text`, `pic`, `asset`, `media`, and `file` runs rendered by dedicated Vue components (`WorkspaceDocView.vue:155-182`) | Ready-made extension point for `toc` and `children` macro runs |
| Sidebar & print TOC | `WorkspaceDocView.vue:289-314` renders a collapsible right-hand sidebar TOC (`#ws-doc-toc`); `WorkspaceDocPrint.vue:16-25` prints a top TOC | No inline in-body TOC macro with `min_depth`/`max_depth` |
| Document tree schema | `rdb/0165_workspace_doc_node.sql:58,67-68` enforces `kind = 'doc'` as a leaf (`rgt = lft + 1`; `parent_kind IN ('root', 'folder')`) | Documents cannot own child nodes directly; a wiki parent page with children maps to a folder + overview doc |
| Node listing API | `api/hub/wsdoc_nodes.go:33-49` (`GET /v1/workspace/doctree/nodes?parent=`) lists **one** level (cap 200, folders first then docs by `n.lft`, `api/store/workspace_doc_nodes.go:250-263`), filtering restricted docs via `LEFT JOIN workspace_doc` under `rdb/0256_workspace_doc_restricted_to_human.sql` `human_lock` RLS | Single-level only (multi-level page tree would cause N+1 requests); `DocHead` (`api/store/wsdoc_hub.go:49-54`, `api/hub/wsdoc_tree.go:296-308`) does not return the doc's containing `parent_node_id` |
| Export & round-trip | `cmd/doctree_export.go:188-228`, `wui/components/workspace-docs/-doctree-export.ts:33-55`, `orc/run/spl-doctree-md.py:97` (`ANCHOR` strips only `<a id="ws-doc-..."></a>`) | Bodies pass verbatim; no TOC/children expansion on `.md` export; no wiki importer lives in `csi-spl` (`git grep -iE 'structured-macro\|pagetree'` over `csi-spl-{api,wui,orc}` -> 0 matches) |
| Existing macro specs | `git grep -iE 'table of contents\|live children\|page.tree'` over `csi-spl-doc/specs/{120,137,190}*` -> 0 files | None existed before this file |

---

## 2. Macro 1: Heading anchors, explicit anchors, and links (`CSI-149`)

### 2.1 Stable heading slug rules

Every heading in a Qto document — both Qto section headings (`workspace_doc_item.title`, rendered as `<h3>` in `WorkspaceDocView.vue:97`) and any ATX heading (`#`..`######`) written inside a section body — receives a deterministic slug computed by one pure function `qtoHeadingSlug(text)` (mirrored in WUI JS, Go CLI export, and Python import/export):

1. **Input**:
   - For a Qto section item: `it.title` **alone**, never `it.outline`. Because Qto stores `title` separately from the derived outline number (`1.2.3`), renumbering or moving a section never changes its slug.
   - For an in-body markdown heading: the heading's rendered plain text (inline formatting such as `` `code` ``, `**bold**`, `[label](url)` unwrapped to its text, matching `plainText()` in `markdown.mjs:465-467`).
2. **Normalization** (recommended default — see Owner Question **Q1 A**):
   - Trim leading and trailing whitespace.
   - Unicode normalize to **NFC** (so composed `ä` and decomposed `a + U+0308` produce the exact same slug).
   - Unicode lowercase (`.toLowerCase()`).
   - Drop every character outside `[\p{L}\p{M}\p{N}\s_-]` (Unicode letters, combining marks, digits, whitespace, underscore, hyphen). This matches existing `headingSlug()` in `markdown.mjs:461-463` and GitHub's GFM slugger, preserving Cyrillic, Greek, Finnish/German umlauts, and CJK instead of erasing them to empty strings.
   - Replace each whitespace character `\s` with `-` (matching `markdown.mjs:462` and `markdown.test.mjs:89`: `' A  b_c-d? '` -> `'a--b_c-d'`).
   - **Empty-slug fallback**: if the result is `""` (e.g. a heading consisting solely of punctuation or emoji such as `???` or `🚀`), use `'section'`.
3. **Duplicate heading disambiguation (document-wide)**:
   - Walk the entire document **once** in document order: preamble body headings first, then for each `it` in `items` in tree order: first `it.title`, then any in-body headings in `it.body`.
   - Maintain a document-wide `counts: Map<string, number>` and `used: Set<string>` (never reset per paragraph):
     - First occurrence of `base`: if `!used.has(base)`, allocate `base`, set `counts.set(base, 1)`.
     - Subsequent occurrence: increment `n = counts.get(base)` until `!used.has(base + '-' + n)`, allocate `${base}-${n}`, set `counts.set(base, n + 1)`.
   - Using `-1`, `-2` matches existing `markdown.mjs:625-629` (`markdown.test.mjs:87`) and GitHub's `github-slugger`. Checking `used.has(...)` prevents a literal heading `Setup 1` (`setup-1`) from colliding with a second `Setup` heading (which skips to `setup-2`).
4. **Non-ASCII URL encoding & matching**:
   - In `href` attributes, fragments are percent-encoded with `encodeURIComponent(slug)` when needed; matching always runs `decodeURIComponent(raw).normalize('NFC').toLowerCase()` (catching malformed `%` escapes cleanly, as `-doc-anchor.ts:21-23` already does), so `#käyttäjät`, `#K%C3%A4ytt%C3%A4j%C3%A4t`, and `#преглед` all resolve identically.
5. **DOM clobbering isolation**:
   - Qto section headings KEEP their canonical Spec 138 attribute `id="ws-doc-<item_uuid>"` (`WorkspaceDocView.vue:97`) and gain a non-clobbering data attribute `data-slug="<slug>"`.
   - In-body markdown headings and explicit anchors KEEP `ANCHOR_PREFIX = 'md-'` (`id="md-<slug>"`), so a heading titled `location`, `window`, or `ws-doc-toc` can never clobber a global or an application DOM ID.
6. **Rename stability**:
   - **Canonical permalink unchanged**: Spec 138 §3 ("Copy link to section" writes `#ws-doc-<item_uuid>`) remains the rename-, renumber-, and move-proof anchor.
   - **Slug links**: `[Setup](#setup)` resolves dynamically against the current headings' slugs. If `Setup` is renamed to `Installation`, `#setup` stops matching unless the author keeps an explicit anchor `<a id="setup"></a>` at the renamed section (or updates the link to `#ws-doc-<item_uuid>`).

### 2.2 Explicit named anchors

Wiki pages frequently place named anchors mid-paragraph or above headings (`{anchor:legacy-id}`) to preserve inbound links across heading renames.

- **Markdown syntax**: `<a id="<anchor_id>"></a>` (self-contained empty anchor tag, on its own line or inline).
- **Why `<a id="..."></a>` over `{#id}` or `<!-- qto:anchor -->`**:
  - Works both above a heading **and** mid-paragraph (exact 1:1 match for Confluence's `{anchor}` macro, unlike `{#id}` which attaches only to headings and renders as literal text on GitHub).
  - Works natively as a jump target on GitHub and standard Markdown renderers (unlike HTML comments, which cannot be jumped to on GitHub).
  - `orc/run/spl-doctree-md.py:97` strips only `^<a id="ws-doc-[^"]+"></a>$`, so author/imported `<a id="..."></a>` anchors already survive Qto import/export verbatim.
- **Strict allow-list parsing (no raw HTML, no `v-html`)**:
  - `markdown.mjs` recognizes `<a id="([^"]+)"></a>` via a strict pass (outside code fences and inline code spans) ONLY when the tag carries the single `id` attribute matching `^[A-Za-z0-9\p{L}\p{N}][A-Za-z0-9\p{L}\p{N}._-]{0,127}$` (Unicode-aware, length 1..128) and does **not** start with the reserved `ws-doc-` or `md-` prefix.
  - Any other attribute (e.g. `onclick`, `href`, `style`, `class`) or inner content fails the matcher and stays plain text.
  - Emits an allow-listed tree node `{ tag: 'span', attrs: { id: 'md-' + normId, 'data-anchor': rawId }, children: [] }` (`span` added to `TAGS` with `ATTRS.span = new Set(['id', 'data-anchor'])`, rendered through Vue `h()`, zero `v-html`). Duplicate explicit IDs within one document are deduplicated with the same document-wide allocator (`-1`, `-2`) so DOM IDs stay unique.

### 2.3 Intra-document `[text](#id)` and cross-document `[text](qto:<doc_uuid>#id)` links

#### Intra-document `#<fragment>` resolution order

When a reader opens `/workspace/docs?doc=<doc_uuid>&view=doc#<frag>` or clicks `[text](#<frag>)` inside a Qto document, resolution runs in strict precedence order:

1. **Spec 138 form A**: `#ws-doc-<item_uuid>` -> Qto section item `<item_uuid>` (`-doc-anchor.ts:26-29`, unchanged).
2. **Spec 138 form D**: `#<anything>~<8-hex>` -> unique Qto section item whose UUID starts with `<8-hex>` (`-doc-anchor.ts:30-34`, unchanged).
3. **Footnote / prefixed markdown target**: `#md-fn-<id>` / `#md-fnref-<id>` -> `document.getElementById(frag)` (preserves T018 footnotes).
4. **Explicit named anchor**: normalized `<frag>` matches an explicit `<a id="..."></a>` in the document -> scroll to `document.getElementById('md-' + normFrag)`.
5. **Document heading slug** (subject to Owner Question **Q2** for URL hash on open): normalized `<frag>` matches a Qto section heading's allocated slug -> scroll to `ws-doc-<item_uuid>`; else matches an in-body heading's allocated slug -> scroll to `md-<slug>`.
6. **Unknown anchor**: on page open, scroll to top and show status `t('ws_doctree.anchor_unknown')` (Spec 138 §4, unchanged); on in-doc click, show status `t('ws_doctree.anchor_unknown')` without leaving the scroll position.

Every successful jump uses `useDocLanding.ts`'s sticky-bar-aware scroller (clearing `--wsdoc-bar-h`, `ResizeObserver` settle for 2 s on open) and stops click propagation (`@click.stop`) so clicking a link inside a read paragraph never opens the paragraph textarea.

**Crucial regression guard in `markdown.mjs:654-657`**: when `anchors: true` is active in a Qto document, `#ws-doc-<uuid>` and `#<text>~<8-hex>` links MUST NOT be rewritten with the `md-` prefix; `MarkdownBlock.vue` delegates fragment clicks to an optional prop `onAnchor(rawFrag)` handler when hosted inside `WorkspaceDocView.vue`, falling back to `document.getElementById(decodeURIComponent(href.slice(1)))` on standalone `/docs` pages.

#### Cross-document `qto:` links

- **Syntax**:
  - `[label](qto:<doc_uuid>)` -> opens document `<doc_uuid>` in the current workspace.
  - `[label](qto:<doc_uuid>#<anchor>)` -> opens document `<doc_uuid>` and lands on `<anchor>` (which may be `ws-doc-<item_uuid>`, an explicit anchor id, or a heading slug).
- **Strict validation (fail closed)**:
  - Matched by `^qto:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?:#([^\s#\\]+))?$` (case-insensitive UUID, optional fragment with no whitespace, `#`, `\`, or ASCII control characters `U+0000..U+001F`/`U+007F`).
  - Rewritten inside `markdown.mjs` (before `classifyHref`) to the internal relative route `/workspace/docs?doc=<lowercase-uuid>&view=doc` plus optional `#<encoded-anchor>`, so `link-target.mjs` classifies it as **internal** (same-tab Vue router navigation, no new tab).
  - Any malformed `qto:...` URI (non-UUID target, `qto:javascript:...`, path traversal, control chars) is rejected and renders as plain text.
- **Permission & RLS safety**:
  - Rendering a `qto:` link performs **zero** hub lookups and leaks nothing about whether `<doc_uuid>` exists.
  - Clicking it navigates to `/workspace/docs?doc=<doc_uuid>&view=doc`, where `GET /v1/workspace/doctree/{doc}` enforces `rbac.DocsRead`, `tenant_scope` RLS, and `0256` `human_lock` RLS. A deleted, cross-workspace, or restricted-to-another-human document answers 404 (standard not-found / load-failed view).
- **Export**:
  - Qto -> `.md` export preserves `[label](qto:<doc_uuid>#<anchor>)` verbatim for byte-stable round-trip.
  - Qto -> wiki export rewrites `qto:<doc_uuid>#<anchor>` via the exporter's reverse `doc_id -> wiki page` map back to `<ac:link ac:anchor="..."><ri:page .../></ac:link>`.

### 2.4 Wiki import mapping (`CSI-149`)

| Confluence storage format / wiki source | Qto markdown output | notes |
|---|---|---|
| `<ac:structured-macro ac:name="anchor"><ac:parameter ac:name="">my-id</ac:parameter></ac:structured-macro>` | `<a id="my-id"></a>` | Importer sanitizes `my-id` to the allowed charset (via `qtoHeadingSlug` if it contains spaces/punctuation) and records `raw -> sanitized` in a per-page map |
| `<ac:link ac:anchor="my-id"><ac:plain-text-link-body>Jump</ac:plain-text-link-body></ac:link>` (same page) | `[Jump](#my-id)` | Uses the per-page sanitized anchor map |
| `<ac:link ac:anchor="my-id"><ri:page ri:content-title="Target"/><ac:plain-text-link-body>See Target</ac:plain-text-link-body></ac:link>` | `[See Target](qto:<target_doc_uuid>#my-id)` | Two-pass import: pass 1 creates docs and builds `wiki_page_id/title -> doc_uuid`; pass 2 writes bodies with resolved `qto:` links |
| `<ac:link><ri:page ri:content-title="Target"/><ac:plain-text-link-body>Target</ac:plain-text-link-body></ac:link>` (no anchor) | `[Target](qto:<target_doc_uuid>)` | Same two-pass resolution |
| Legacy heading link `#PageTitle-HeadingText` (Confluence auto-anchor) | `#<qtoHeadingSlug(HeadingText)>` (or `qto:<target_doc_uuid>#<slug>`) | Importer strips `<PageTitle>-` prefix when matching a known heading on that page |
| Unresolved cross-page link (target outside imported subtree) | Plain text label + import warning log (never a broken `qto:` UUID) | Logged with source page ID and target title for post-import review |

---

## 3. Macro 2: Inline Table of Contents element (`CSI-150`)

### 3.1 Markdown form choice

**Picked form**: a CommonMark fenced directive block tagged `qto-toc`:

````markdown
```qto-toc
min_depth: 1
max_depth: 3
```
````

An empty body (` ```qto-toc\n``` `) is valid and uses all defaults.

**Why a fenced directive block (`qto-toc`) instead of `[[toc]]`**:
1. **Matches established `csi-spl` precedent**: interactive UI blocks in this codebase already use fenced blocks — `poll` (`wui/utils/poll.mjs`, `csi-spl-doc/doc/help/how-to-post.md` §7) and `mermaid` (spec 137 F18). Every parser in the repo (`orc/run/spl-doctree-md.py`'s `Fences`, `markdown.mjs`, `id-links.mjs`'s `PROTECT_RE`) already isolates fenced blocks cleanly.
2. **Clean option grammar**: depth bounds, scope, and title sit as plain `key: value` lines (strict allow-list, no YAML dependency), avoiding an ad-hoc bracket attribute grammar like `[[toc min=2 max=4 scope=branch]]`.
3. **One macro family**: pairing `qto-toc` with `qto-children` gives authors, agents, exporters, and toolbar buttons one consistent `qto-<name>` fenced-block pattern.
4. **Safe degradation & round-trip**: `spl-doctree-md.py` already round-trips fenced blocks byte-for-byte; plain Markdown viewers never misparse it as a broken wiki-link `[[...]]`.

(See Owner Question **Q3** to confirm `qto-toc` fenced block vs `[[toc]]`.)

### 3.2 Options and strict grammar

Each non-blank line inside `qto-toc` must match `^([a-z_]+)\s*:\s*(.+)$`. Unknown keys are ignored (never executed or copied to DOM attributes); malformed values fall back to their default.

| key | type | default | semantics |
|---|---|---|---|
| `min_depth` | integer `1..6` | `1` | Shallowest heading depth included (`1` = top-level Qto section, `it.depth === 1`; the document title `wsdoc__doctitle` is never listed) |
| `max_depth` | integer `1..6` or `all` (`6`) | `3` | Deepest heading depth included; clamped so `max_depth >= min_depth` |
| `scope` | `doc` \| `branch` | `doc` | `doc` lists headings across the whole document; `branch` lists only descendant headings under the section that hosts this macro (falls back to `doc` when placed in the preamble) |
| `title` | plain string (max 120 chars) \| `none` | localized `t('ws_doctree.toc')` | Optional heading above the inline TOC box; `none` hides the header |

### 3.3 Live rendering, interaction, and print

- **Run splitting**: `-doc-pics.ts` (`paraRuns`) splits `qto-toc` fences (outside outer 4-backtick code fences) into `{ kind: 'toc', opts, raw }` runs — the exact mechanism already used for `pic`, `asset`, `media`, and `file` runs.
- **Zero extra network calls**: `DocTocMacro.vue` receives the reactive `items` array (and optional hosting `itemId` for `scope: branch`) already loaded in `WorkspaceDocView.vue`. Adding, renaming, reordering, indenting, outdenting, or deleting any section updates the inline TOC instantaneously.
- **Heading inclusion**: includes every Qto section item in `scope` whose `depth` (or relative depth in `branch` mode) lies in `[min_depth, max_depth]`, plus any in-body ATX headings whose effective depth (`item.depth + headingLevelOffset`) lies in `[min_depth, max_depth]`.
- **Click behaviour**:
  - Clicking an entry calls `goTo(item.id)` (or scrolls to `md-<slug>` for in-body headings) with `@click.stop` so it never enters paragraph edit mode.
  - A small edit button (icon-only, `aria-label="t('ws_doctree.macro_edit')"`) on the macro header (or clicking the surrounding paragraph text) opens the paragraph textarea so the author can edit the `qto-toc` options.
- **Coexistence with sidebar TOC**: the collapsible right-hand sidebar TOC (`#ws-doc-toc`, `WorkspaceDocView.vue:289-314`) stays unchanged; inline `qto-toc` renders wherever the author or importer placed it.
- **Empty state**: if zero headings match `[min_depth, max_depth]`, shows muted `t('ws_doctree.macro_toc_empty')` ("No headings in range").
- **Print (`WorkspaceDocPrint.vue`)**: expands each `toc` run into a static indented `<ol>` of matching headings (no interactive buttons, clean print typography).

### 3.4 Export to `.md` and to wiki

- **PostgreSQL source of truth**: `workspace_doc_item.body` ALWAYS stores the concise `qto-toc` fence, never stale generated links.
- **Qto -> `.md` export** (`cmd/doctree_export.go`, `-doctree-export.ts`, `orc/run/spl-doctree-md.py`) — see Owner Question **Q4**:
  - **Recommended (Q4 A — lossless delimited expansion)**: on `.md` export, emit a static clickable Markdown list wrapped in sentinel comments:
    ```markdown
    <!-- qto:toc:begin min_depth=1 max_depth=3 scope=doc -->
    - [1 Overview](#overview)
      - [1.1 Setup](#setup)
    <!-- qto:toc:end -->
    ```
    GitHub and offline Markdown readers render a real clickable Table of Contents (matching §2.1 heading slugs). On re-import, `spl-doctree-md.py split` collapses `<!-- qto:toc:begin ... -->...<!-- qto:toc:end -->` cleanly back into the `qto-toc` fence so round-trip stays lossless.
  - **Alternative (Q4 B — raw passthrough)**: emit the `qto-toc` fence verbatim (simpler, zero drift, but GitHub shows a code block instead of a clickable list).
- **Qto -> Wiki (Confluence Storage Format) export**:
  ```xml
  <ac:structured-macro ac:name="toc">
    <ac:parameter ac:name="minLevel">1</ac:parameter>
    <ac:parameter ac:name="maxLevel">3</ac:parameter>
  </ac:structured-macro>
  ```

### 3.5 Wiki import mapping (`CSI-150`)

| Confluence `toc` parameter | Qto `qto-toc` option | notes |
|---|---|---|
| `minLevel` (default `1`) | `min_depth` | Clamped to `1..6` |
| `maxLevel` (default `7` in Confluence) | `max_depth` | Clamped to `1..6` (default `3` when omitted) |
| `style`, `type` (`list` / `flat`) | omitted | Always rendered as nested list in v0.1; `flat` logged as minor import note |
| `outline` (`true` / `false`) | omitted | Qto headings already carry their own `outline` flag (`attrs.numbered`) |
| `include`, `exclude` (regex) | omitted | Not supported in v0.1 (avoids ReDoS in browser); logged as import note |

---

## 4. Macro 3: Live children / page-tree list (`CSI-151`)

### 4.1 Markdown form and Qto tree-model mapping

**Picked form**: a CommonMark fenced directive block tagged `qto-children`:

````markdown
```qto-children
target: self
depth: 2
```
````

An empty body (` ```qto-children\n``` `) defaults to `target: self`, `depth: 1`, `sort: tree`, `show_description: false`.

**How "a folder's / page's children" maps to `workspace_doc_node` with zero schema changes**:
In `rdb/0165_workspace_doc_node.sql:58,67-68`, a Qto document (`kind = 'doc'`) is strictly a leaf (`rgt = lft + 1`) and only `root` and `folder` nodes have children. Therefore:
- When a wiki page `P` has child pages `C1, C2`, the wiki importer represents `P` as a **folder** `P/` holding an overview document `P` (inside `P/`, or as a sibling beside `P/`):
  - **Overview-inside-folder layout**: the overview doc `P` sits inside folder `P/` and carries `target: self`. `target: self` resolves to the current document's containing folder (`parent_node_id`) and **automatically excludes the current document itself**, listing every child folder and sibling document under `P/`.
  - **Sibling-folder layout** (or listing any arbitrary folder): the doc carries `target: <folder_uuid>` (pointing directly at folder `P/`'s node UUID), or `target: root` for the workspace's root folder.
- Both layouts require **zero changes** to `workspace_doc_node` constraints, triggers, or migrations.

### 4.2 Options and strict grammar

| key | type | default | semantics |
|---|---|---|---|
| `target` | `self` \| `root` \| `<folder_uuid>` | `self` | `self` = containing folder of current doc (excluding current doc); `root` = workspace root; `<folder_uuid>` = specific folder node UUID in the same workspace |
| `depth` | integer `1..5` | `1` | Levels below target (`1` = direct children; `2..5` = nested page-tree); hard-capped at `5` |
| `sort` | `tree` \| `title` | `tree` | `tree` = exact Qto tree order (folders first, then docs, each by `n.lft` ascending, matching `workspace_doc_nodes.go:242-263`); `title` = alphabetical by display title (folders first, then docs) |
| `show_description` | `true` \| `false` | `false` | Show each child's 1-line `description` metadata (`workspace_doc.description` / `workspace_doc_node.description`) under its link |
| `title` | plain string (max 120 chars) \| `none` | localized `t('ws_doctree.macro_children_title')` | Optional header above the list; `none` hides the header |

### 4.3 Hub API contract (bounded subtree read, zero N+1)

Fetching `depth > 1` by recursing `GET /v1/workspace/doctree/nodes?parent=` from the WUI would trigger N+1 round trips per document open. Instead, the hub adds ONE small read-only endpoint and one field on `DocHead`:

1. **Additive field on `GET /v1/workspace/doctree/{doc}`** (`api/store/wsdoc_hub.go`, `api/hub/wsdoc_tree.go`):
   - `DocHead` gains `parent_node_id` (UUID string of the doc's parent folder in `workspace_doc_node`, `""` for legacy node-less docs) via `LEFT JOIN workspace_doc_node n ON n.doc_id = d.id AND n.tenant_id = d.tenant_id`.
2. **New endpoint `GET /v1/workspace/doctree/nodes/subtree`** (`api/hub/wsdoc_nodes.go`, registered next to `GET /v1/workspace/doctree/nodes` at `wsdoc_tree.go:126` — no ServeMux conflict):
   - **Query parameters**:
     - `parent`: `<folder_uuid>` or `root` (or omitted = `root`); mutually exclusive with `of_doc` (`400 bad_query` if both set).
     - `of_doc`: `<doc_uuid>` — resolves the containing folder of `of_doc` server-side (requiring `of_doc` itself to be readable by the caller under `DocHeadOf` + `human_lock` RLS, else `404 not_found`) and excludes `of_doc` from the returned list.
     - `depth`: integer `1..5` (default `1`; outside `1..5` -> `400 bad_query`).
     - `sort`: `tree` (default) or `title` (anything else -> `400 bad_query`).
     - `fs`: `workspace` (default) or `repo` (handled by `docTreeCaller`, `wsdoc_tree.go:178-205`).
   - **Single PostgreSQL query** (`api/store/workspace_doc_node_subtree.go`):
     - Bounded `WITH RECURSIVE` starting at the resolved root/folder node `p` (`depth = 0`), stepping via `workspace_doc_node_children (tenant_id, parent_id, lft)` (`0165:80`) while `depth < $depth`.
     - Joins `LEFT JOIN workspace_doc d ON d.id = n.doc_id` with `AND (n.doc_id IS NULL OR d.id IS NOT NULL)` — **identical** to `docNodeSelect` (`workspace_doc_nodes.go:255-256`).
     - Returns at most `201` rows (`LIMIT 201`) so the store sets `truncated = len(rows) > 200` and slices to `200` (`DocNodeListMax`, `workspace_doc_nodes.go:39`).
   - **Response (`200 OK`, `Cache-Control: private, no-store`)**:
     ```json
     {
       "parent": "<folder_uuid>",
       "depth": 2,
       "truncated": false,
       "nodes": [
         {
           "id": "<node_uuid>",
           "parent_id": "<folder_uuid>",
           "kind": "folder",
           "name": "guides",
           "title": "Guides",
           "description": "Operational guides",
           "doc": "",
           "depth": 1,
           "child_count": 2
         },
         {
           "id": "<node_uuid>",
           "parent_id": "<guides_node_uuid>",
           "kind": "doc",
           "name": "",
           "title": "Onboarding",
           "description": "First-day checklist",
           "doc": "<doc_uuid>",
           "depth": 2,
           "child_count": 0
         }
       ]
     }
     ```
   - **Errors**: `400 bad_query` (invalid `depth`, `sort`, `fs`, or both `parent` and `of_doc`), `400 parent_is_document` (`parent` names a doc node), `403` (missing `docs.read`), `404 not_found` (unknown `parent`/`of_doc`, another workspace's node, or `of_doc` locked to another human).

### 4.4 Privacy and restricted-children hiding

1. **Per-reader RLS enforcement (`rdb/0256_workspace_doc_restricted_to_human.sql`)**:
   - `handleDocTreeNodeSubtree` calls `docTreeCaller(w, r, rbac.DocsRead)` first, which invokes `docTreeHuman()` (`wsdoc_lock.go:32-42`) to set `app.doc_human_id` only for signed-in non-act-as humans.
   - Because `workspace_doc` enforces `AS RESTRICTIVE POLICY human_lock`, any document locked to another human joins as `d.id IS NULL` and is **never returned in `nodes`** and **never counted in any folder's `child_count`**.
   - Agents (box tokens) and act-as clones run with `app.doc_human_id` unset and see **zero** restricted documents.
   - Cross-workspace isolation: `tenant_scope` RLS + explicit `n.tenant_id = $1` guarantee another workspace's folder UUID answers `404 not_found` (identical to a nonexistent UUID — zero existence oracle).
2. **No cross-user caching**: the endpoint always sets `Cache-Control: private, no-store`.
3. **Layer 2 ACL readiness (`rdb/0192_workspace_doc_acl.sql`)**: `workspace_doc_acl` is currently inert (empty). When Layer 2 folder/node ACLs are activated, `DocNodeSubtree` filters each step using `COALESCE(workspace_doc_acl_effect(tenant, n.id, subjects, 'read'), 'allow') <> 'deny'`, pruning denied folders and their entire subtrees in the same recursive CTE.
4. **Empty folders holding only hidden docs**: `workspace_doc_node` holds folder names without `restricted_to_human` (`0256:33-37`), so an empty-to-this-reader folder renders with `child_count: 0` (matching `QtoFileTree.vue` today) and never reveals whether hidden docs exist inside it.

### 4.5 WUI rendering, interaction, and print

- `paraRuns` splits `qto-children` fences into `{ kind: 'children', opts, raw }` -> rendered by `DocChildrenMacro.vue` (Vue template / `h()`, never `v-html`).
- Loads `client.nodeSubtree(...)` on mount (passing `of_doc: props.session.doc` for `target: self`, or `parent` for `root` / `<folder_uuid>`), and re-fetches when `props.changed` ticks (so dragging/renaming/deleting a node in `QtoFileTree` refreshes the list live).
- Renders a semantic nested `<ul>` tree:
  - Folders show a folder icon (`UiIcon name="folder"`), display `node.title || node.name`, and expand/collapse children inline.
  - Documents show a doc icon (`UiIcon name="file-text"`) and render `<a href="/workspace/docs?doc=<doc>&view=doc" @click.stop.prevent="openDoc(doc)">` (same-tab router navigation, never triggers paragraph editing).
  - If `truncated === true`, shows a muted footer `t('ws_doctree.macro_children_truncated', { n: 200 })`.
  - If `nodes.length === 0`, shows `t('ws_doctree.macro_children_empty')`.
  - On `404` (deleted or inaccessible target folder), shows `t('ws_doctree.macro_children_missing')` — never a crash or blank page.
- **Print (`WorkspaceDocPrint.vue`)**: uses the visible snapshot resolved at print time (never raw restricted docs); prints as a static indented list.

### 4.6 Export to `.md` and to wiki

- **Qto -> `.md` export** (see Owner Question **Q5**):
  - **Privacy invariant**: NO export path may EVER write a document with `restricted_to_human IS NOT NULL` into an exported `.md` file.
  - **Recommended (Q5 A)**:
    - In **WUI local "Export to Markdown"** (`-doctree-export.ts`): keep `qto-children` verbatim so a human exporting a doc never accidentally leaks their own private/restricted sibling titles into a shared file.
    - In **`fs=repo` / Publish export** (`do_spl_doctree_export_md`, where `wsdoc_lock.go:47-48` forbids locking repo docs) or CLI export (agent token, where `human_lock` hides all restricted docs): optionally expand non-restricted children inside `<!-- qto:children:begin ... --> ... <!-- qto:children:end -->` using relative links / `qto:` links, collapsed back to `qto-children` on re-import.
- **Qto -> Wiki (Confluence Storage Format) export**:
  - `depth: 1` -> `<ac:structured-macro ac:name="children">` with `depth=1`, `sort`, `excerpt`.
  - `depth > 1` -> `<ac:structured-macro ac:name="pagetree">` (or `children` with `depth=<N>`) with `root`, `startDepth`, `sort`, `excerpt`.

### 4.7 Wiki import mapping (`CSI-151`)

| Confluence macro & parameters | Qto `qto-children` option | notes |
|---|---|---|
| `<ac:structured-macro ac:name="children">` (no `page` param) | `target: self` (if overview doc sits inside its folder) or `target: <folder_uuid>` (if sibling folder) | Importer picks consistently with its folder layout |
| `children`: `page="Other Page"` | `target: <mapped_folder_uuid>` | Resolved in pass 2; if target has no folder, logs warning and omits or leaves `target: self` |
| `children`: `depth="N"` / `all="true"` | `depth: <clamped 1..5>` (`all=true` -> `depth: 5`) | Hard cap 5 |
| `children`: `sort="title"` vs `position`/omitted | `sort: title` vs `sort: tree` | `creation`/`modified` fall back to `tree` with import note |
| `children`: `excerpt="simple"\|"rich"` | `show_description: true` | `none`/omitted -> `false` |
| `<ac:structured-macro ac:name="pagetree">` (`root="@self"`, `"@home"`, or page title) | `target: self` / `root` / `<mapped_folder_uuid>` | `startDepth` -> `depth` (clamped `1..5`, default `2`) |
| `pagetree`: `searchBox`, `expandCollapseAll` | omitted | Not in v0.1; logged as minor import note |

---

## 5. Hub vs WUI vs CLI/Export split

| macro | Hub (Go + Postgres) | WUI (Vue + TS/mjs) | CLI / Export (`cmd/spool`, `orc`, `-doctree-export.ts`) | Wiki importer (external / import lane) |
|---|---|---|---|---|
| **1. Heading anchors & links (`CSI-149`)** | **None** (existing `DocHeadOf` + `human_lock` RLS already guards cross-doc `qto:` navigation) | `qto-anchors.mjs` slugger + doc-wide allocator; `markdown.mjs` `<a id="...">` span + `qto:` rewrite; `-doc-anchor.ts` + `useDocLanding.ts` resolution; `MarkdownBlock.vue` click hook | Mirror `qtoHeadingSlug` for TOC/link export; preserve `<a id="...">` (non-`ws-doc-*`) and `qto:` links verbatim | Map `{anchor}` -> `<a id="..."></a>`; map same-page & cross-page `<ac:link>` -> `#id` / `qto:<uuid>#id` (two-pass) |
| **2. Inline TOC (`CSI-150`)** | **None** (zero network calls; derived live from loaded `items`) | `-doc-macros.ts` parser + toolbar helper; `-doc-pics.ts` `paraRuns` `toc` run; `DocTocMacro.vue`; `WorkspaceDocView.vue` & `WorkspaceDocPrint.vue` mount | Expand `qto-toc` inside `<!-- qto:toc:begin/end -->` on `.md` export (Q4 A) and collapse back in `spl-doctree-md.py split` | Map `<ac:structured-macro ac:name="toc">` -> `qto-toc` fence |
| **3. Live children (`CSI-151`)** | Add `parent_node_id` to `DocHead`; add `GET /v1/workspace/doctree/nodes/subtree` (bounded CTE depth `1..5`, cap 200, `human_lock` RLS, `Cache-Control: private, no-store`) | `-doc-macros.ts` parser + toolbar helper; `-doctree-api.ts` `nodeSubtree()` + mock; `DocChildrenMacro.vue`; `WorkspaceDocView.vue` & `WorkspaceDocPrint.vue` mount | Keep `qto-children` raw on WUI export; optionally expand non-restricted repo children in `<!-- qto:children:begin/end -->` (Q5 A); never export restricted docs | Map `children` / `pagetree` macros -> `qto-children` fence with resolved folder `target` |

---

## 6. Build rows (B-rows) and Test rows (T-rows)

Each B-row owns a **disjoint file set** so parallel code lanes do not collide (check `lane-map.sh --check` before editing shared files `WorkspaceDocView.vue` / `WorkspaceDocPrint.vue`).

### 6.1 Build rows

| row | scope | owns (exact paths) | depends on | test row(s) |
|---|---|---|---|---|
| **B1** | Pure slugger, explicit `<a id="...">` allow-list span, `qto:<uuid>[#frag]` link rewrite, `#ws-doc-*` prefix preservation | `wui/utils/qto-anchors.mjs` (new), `wui/utils/markdown.mjs` | Q1 | T1, T2 |
| **B2** | Qto anchor resolver (explicit anchor + heading slug after A/D) and sticky-bar scroll / `MarkdownBlock` fragment callback | `wui/components/workspace-docs/-doc-anchor.ts`, `wui/composables/useDocLanding.ts`, `wui/components/MarkdownBlock.vue` | B1, Q2 | T3 |
| **B3** | Macro fence parser (`qto-toc`, `qto-children`), strict option allow-list, `paraRuns` run splitting, toolbar block inserts | `wui/components/workspace-docs/-doc-macros.ts` (new), `wui/components/workspace-docs/-doc-pics.ts`, `wui/composables/useDocInsert.ts` | Q3 | T4 |
| **B4** | Hub `DocHead.parent_node_id` + `GET /v1/workspace/doctree/nodes/subtree` (bounded CTE depth `1..5`, cap 200, `human_lock` RLS, `private, no-store`) | `api/store/workspace_doc_node_subtree.go` (new), `api/store/wsdoc_hub.go`, `api/hub/wsdoc_nodes.go`, `api/hub/wsdoc_tree.go` | none | T5 |
| **B5** | Inline TOC component + `WorkspaceDocView` / `WorkspaceDocPrint` macro wiring (anchors prop, doc-wide slug map, TOC & children slot mounts, optional toolbar buttons per Q6) | `wui/components/workspace-docs/DocTocMacro.vue` (new), `wui/components/workspace-docs/WorkspaceDocView.vue`, `wui/components/workspace-docs/WorkspaceDocPrint.vue` | B1, B2, B3, B6, Q6 | T6 |
| **B6** | Live children component + client `nodeSubtree()` + mock handler | `wui/components/workspace-docs/DocChildrenMacro.vue` (new), `wui/components/workspace-docs/-doctree-api.ts`, `wui/components/workspace-docs/-doctree-mock.ts` | B3, B4 (API contract only) | T7 |
| **B7** | Markdown export & round-trip parity (`qto-toc`, `qto-children`, `<a id="...">`, `qto:` links) in Go CLI, Python round-trip, and WUI browser export | `cmd/doctree_export.go`, `orc/run/spl-doctree-md.py`, `wui/components/workspace-docs/-doctree-export.ts` | B1, B3, Q4, Q5 | T8 |
| **B8** | i18n keys across every locale (GCT checked) + user help documentation | `csi-spl-wui/i18n/locales/*.json`, `csi-spl-doc/doc/help/docs.md` (via Qto), this file (build status) | B5, B6 | T9 |
| **B9** | Wiki importer macro adapter (`anchor`, `ac:link`, `toc`, `children`, `pagetree` -> Qto markdown, two-pass UUID map) | Wiki importer tool (outside `csi-spl`; owned by import lane) | B1, B3, B4 contracts, Q1–Q5 | T10 |

**Parallel waves**:
- **Wave 1 (immediate after owner answers Q1–Q6)**: **B1**, **B3**, **B4**, and **B9** (4 parallel lanes, zero file overlap).
- **Wave 2**: **B2**, **B6**, and **B7** (3 parallel lanes, zero file overlap).
- **Wave 3**: **B5** (wires `WorkspaceDocView.vue` and `WorkspaceDocPrint.vue` once), then **B8** (i18n + help).

### 6.2 Test rows (each with a red control per Developer Guide §2.12.1)

| row | target | test file(s) | what it proves | red control |
|---|---|---|---|---|
| **T1** | B1 (slugs & explicit anchors) | `csi-spl-wui/tests/unit/qto-anchors.test.mjs` (new) | NFC + Cyrillic/umlaut slugs, empty-slug fallback (`section`), doc-wide duplicate counter (`setup`, `setup-1`, collision with literal `Setup 1` -> `setup-2`), `<a id="ok"></a>` -> `span#md-ok`, `<a id="x" onclick="alert(1)"></a>` stays text, `#ws-doc-<uuid>` not double-prefixed | Removing `used` set makes the `Setup 1` collision test FAIL; dropping `ANCHOR_PREFIX` makes the DOM-clobbering (`location`) test FAIL |
| **T2** | B1 (`qto:` links & hostile inputs) | `csi-spl-wui/tests/unit/qto-anchors.test.mjs`, `csi-spl-wui/tests/unit/markdown-hostile.test.mjs` | `[x](qto:<uuid>)` and `[x](qto:<uuid>#setup)` rewrite to internal `/workspace/docs?doc=<uuid>&view=doc#setup`; `qto:javascript:alert(1)`, `qto:../etc`, `qto:bad` stay plain text | Accepting non-UUID after `qto:` makes the hostile-URI test FAIL |
| **T3** | B2 (Qto anchor resolution & landing) | `csi-spl-wui/tests/unit/doc-anchor.test.mjs`, `csi-spl-wui/tests/e2e/workspace-doctree.test.mjs` | Precedence A > D > explicit `<a id>` > heading slug; unknown anchor scrolls to top + status line; Chrome e2e clicks `[Jump](#legacy)` and `[See](qto:<doc2>#setup)` and lands with heading below sticky bar without entering edit mode | Disabling the slug/explicit fallback makes the `#legacy` jump test FAIL; removing `@click.stop` opens the textarea and fails |
| **T4** | B3 (macro block parser & `paraRuns`) | `csi-spl-wui/tests/unit/doc-macros.test.mjs` (new), `csi-spl-wui/tests/unit/doc-para-runs.test.mjs` | Parses `qto-toc` / `qto-children` fences, clamps depths (`min_depth <= max_depth`, `depth 1..5`), ignores unknown keys, does not parse inside 4-backtick outer fences, inserts clean blank-line-framed blocks | Removing outer-fence tracking misparses a documented example inside a 4-backtick fence and fails |
| **T5** | B4 (hub subtree + RLS + `human_lock`) | `api/store/workspace_doc_node_subtree_test.go` (new, Postgres), `api/hub/wsdoc_node_subtree_test.go` (new, Postgres) | Depth `1..5` (depth 0/6 -> 400), `tree` vs `title` order, `of_doc` resolves parent folder and excludes self, cap 200 + `truncated: true`, `Cache-Control: private, no-store`, **restricted doc hidden from another human, admin, agent, and act-as clone** (also excluded from `child_count`), cross-tenant folder -> 404 | Dropping the `LEFT JOIN workspace_doc` / `human_lock` check leaks the restricted doc to another human and FAILS the test |
| **T6** | B5 (WUI inline TOC + print) | `csi-spl-wui/tests/e2e/workspace-doc-macros.test.mjs` (new, Chrome) | Live TOC updates when a heading is added/renamed/indented; obeys `min_depth`/`max_depth` and `scope: branch`; clicking scrolls to target without opening edit mode; `emulateMedia({ media: 'print' })` renders static `<ol>` | Breaking reactivity (snapshotting `items` once on mount) fails the live-rename assertion |
| **T7** | B6 (WUI live children + print) | `csi-spl-wui/tests/e2e/workspace-doc-macros.test.mjs` (Chrome, mock hub) | Renders nested folders/docs in tree order; clicking doc navigates same-tab; hidden/restricted doc absent; 404 target shows missing-folder message; empty folder shows empty message; `props.changed` triggers refresh; print renders static list | Returning a restricted mock doc fails the visibility assertion; removing `@click.stop` opens edit mode and fails |
| **T8** | B7 (export & round-trip parity) | `cmd/doctree_fidelity_test.go`, `orc/tests/doctree-export-md.tst.sh`, `csi-spl-wui/tests/unit/doctree-export.test.mjs` | Round-trip `import -> export -> import` preserves `<a id="...">`, `qto:` links, `qto-toc` (expanded per Q4 A and collapsed back), and `qto-children`; restricted doc never appears in exported `.md` | Corrupting `<!-- qto:toc:begin/end -->` collapse fails the byte-stable round-trip assertion |
| **T9** | B8 (i18n + docs drift) | `csi-spl-wui/tests/unit/i18n-{parity,untranslated,no-raw-text}.test.mjs`, `do_check_fleet_rules_drift` | All new macro UI strings translated in every locale (0 raw-text regression, GCT checked); help docs and spec links valid | Dropping one key from one locale fails `i18n-parity.test.mjs` |
| **T10** | B9 (wiki import fixtures) | Importer test suite (synthetic Confluence XML fixtures, zero customer data) | `{anchor}`, same-page/cross-page `<ac:link>`, `{toc}`, `{children}`, and `{pagetree}` XML transform cleanly to §2–§4 Qto markdown with valid two-pass `qto:<uuid>` links | Leaving raw `<ac:structured-macro>` in output fails the fixture assertion |

---

## 7. Open owner questions (one form)

The dispatch holder posts this form to the owner. Option **(A)** is the recommendation on every question.

Recommended: **Q1 A, Q2 A, Q3 A, Q4 A, Q5 A, Q6 A**.

```poll
Q1. How should non-ASCII headings become anchor slugs?
(A) Keep Unicode letters in lowercase NFC (e.g. "Преглед" -> "преглед", "Käyttäjät" -> "käyttäjät"), matching GitHub and existing markdown.mjs
(B) Fold Latin diacritics to ASCII ("Käyttäjät" -> "kayttajat") while keeping non-Latin scripts as Unicode
(C) ASCII-only transliteration (needs per-language transliteration tables)
Q2. Should bare heading #slug anchors resolve on URL open as well as in-doc clicks (extending Spec 138)?
(A) Yes: resolve #ws-doc-<uuid>, then ~<8-hex>, then explicit <a id> anchors, then heading #slug everywhere; Copy link still writes #ws-doc-<uuid>
(B) In-doc clicks resolve #slug; URL hash on page open stays Spec 138 form A/D plus explicit <a id> anchors only
(C) Resolve #slug everywhere and also change Copy link to #slug~<8-hex>
Q3. Which markdown syntax should the inline TOC and live children macros use?
(A) Fenced directive blocks (qto-toc and qto-children), matching poll and mermaid fences, with key: value options
(B) Bracket markers ([[toc max_depth=3]] and [[children depth=2]])
Q4. How should qto-toc export to .md files (GitHub / repo docs)?
(A) Expand into clickable Markdown links inside <!-- qto:toc:begin ... --> / <!-- qto:toc:end --> so GitHub renders a real TOC and re-import restores the macro
(B) Keep the raw qto-toc block verbatim in exported .md (no static list on GitHub)
Q5. How should qto-children export to .md files (protecting restricted docs)?
(A) Keep qto-children raw in WUI local downloads (no private-title leak risk); expand non-restricted children in <!-- qto:children:begin/end --> for repo / Publish exports
(B) Keep qto-children raw in every .md export
(C) Expand visible non-restricted children in every .md export (always omitting restricted docs)
Q6. Should the Qto paragraph toolbar gain Insert TOC and Insert children list buttons in v1?
(A) Yes: add Insert TOC and Insert children list next to Insert picture, Insert table, and Insert quote
(B) No: keep the toolbar as-is in v1 (insert macros by typing the fence or via wiki import)
```

### Rationale for recommendations

- **Q1 A**: Already implemented and tested in `markdown.mjs:461-463` (`markdown.test.mjs:88`); matches GitHub so exported `.md` links work without divergence, and handles Cyrillic/Finnish/German cleanly with zero transliteration tables.
- **Q2 A**: Keeps Spec 138's rename-proof `#ws-doc-<uuid>` as the canonical Copy link and top-precedence resolver while letting imported cross-doc `qto:<doc>#heading-slug` URLs land directly on their heading.
- **Q3 A**: Reuses `csi-spl`'s existing fenced-widget convention (`poll`), needs no bracket-escape hacks, and round-trips through `spl-doctree-md.py`'s `Fences` untouched.
- **Q4 A**: Gives GitHub readers a real clickable TOC while keeping `workspace_doc_item.body` concise and round-trips 100% lossless via sentinel comments.
- **Q5 A**: Prevents a human's local Markdown export from accidentally leaking their own `restricted_to_human` sibling titles while still rendering useful directory indexes for public repo docs (which cannot be locked per `wsdoc_lock.go:47-48`).
- **Q6 A**: Follows the exact precedent of Spec 137 T010/T011 (`Insert table` / `Insert quote`, `useDocInsert.ts:86-87`), making macros discoverable without memorizing fence syntax.

---

## 8. Out of scope (v0.1)

- Changing `workspace_doc_node` so documents can directly own child rows (stays folder + overview doc, zero migration).
- Arbitrary Confluence macros beyond `anchor`, `toc`, `children`, and `pagetree` (e.g. `status`, `info`/`panel` boxes, `include`/`excerpt-include`, Jira issue lists).
- Cross-workspace `qto:` links (`qto:<workspace>/<doc_uuid>`) — single-workspace `qto:<doc_uuid>` only, preserving strict RLS tenant isolation.
- Regex `include`/`exclude` filters on `qto-toc` (deferred to avoid browser ReDoS).

---

## 9. Version log

| Version | Date | Author | Description |
|---|---|---|---|
| v0.1 | 2026-12-03 | a-396 | Initial draft covering heading anchors + explicit `<a id>` + `qto:<doc>#id` links (`CSI-149`), inline `qto-toc` macro (`CSI-150`), and live `qto-children` macro with bounded hub subtree API & RLS privacy (`CSI-151`), hub/WUI/export split, disjoint B1–B9 / T1–T10 rows, wiki import mappings, and owner poll Q1–Q6 (`SPL-7170`). |

<!-- version: 0.1.0 · updated: 2026-12-03 · last-edit: 2026-12-03T12:18:00Z -->
