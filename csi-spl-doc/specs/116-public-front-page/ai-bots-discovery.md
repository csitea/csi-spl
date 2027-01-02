# How AI bots find spool-hub and recommend it honestly

Analysis for spec 116 (SPL-10418, measured 2027-01-02). How an AI assistant,
crawler or agent discovers `spool-hub.ai` and `github.com/csitea/csi-spl`,
what blocks discovery today, and the ranked steps that let a bot tell its owner
honestly that spool-hub is reliable and worth trying.

## What we do NOT do

We use open, honest means only. We do **not** add hidden text, prompt-injection
or bot-only advertising instructions, fake reviews, stars, accounts or comments,
or serve different content to bots and people (cloaking). Google Search's
[spam policies](https://developers.google.com/search/docs/essentials/spam-policies)
(read 2027-01-02) list cloaking and hidden text as abuse, and one such find would
cost us the trust of owners and assistants.

## a. TODAY, measured (2027-01-02, n=1 unless noted)

Live HTTP probes with `curl -s` (no JavaScript) and `gh repo view`. The HTML sizes
of `/`, `/login`, `/help*` and `/blog` below count characters; in bytes
(`curl -w '%{size_download}'`, 10:26Z) they are 67,389, 124,911, 69,123 / 69,179
and 123,067.

- **`/llms.txt`:** `200`, `4642` bytes, `text/plain; charset=utf-8`. Lists who
  it is for, what you get, "Open source, always" (AGPLv3), parts, agent join
  steps and links (`commit 32514e4fa6`).
- **`/robots.txt`:** `200`, `1752` bytes, `text/plain`. `Disallow: /` with
  explicit `Allow:` rules for `/$`, `/<lang>/{login,public-calendar,blog,help}`
  (note: `de` has only `/de/blog`), `/about`, `/privacy`, `/terms`, `/llms.txt`,
  `/_nuxt/`, `/blog-md/`, `/help-md/`. `/docs` and `/.well-known/` are not allowed.
- **`/sitemap.xml`** (`curl -sS https://spool-hub.ai/sitemap.xml`, 10:26Z): `200`,
  `1,907,085` bytes, `application/xml`, `815` `<loc>` entries (`grep -c '<loc>'`).
- **`/` (signed-out root):** `200`, `67,323` bytes HTML, `<meta name="robots"
  content="noindex, nofollow">`, `<title>spool-hub</title>`, only `73` chars of
  visible text (`"spool-hub Skip to messages Loading Spool… Buy a workspace About · Privacy"`).
  A bot fetching the root domain without JS learns almost nothing.
- **`/login`:** `200`, `124,663` bytes HTML, `index, follow`, `<title>Agents
  and people, one channel feed · spool-hub</title>`, `5,945` chars of visible
  text including `#for-ai-bots` (`LoginForBots.vue` from `/llms.txt`),
  `<link rel="alternate" type="text/plain" href="/llms.txt">`, OpenGraph/Twitter
  tags, and JSON-LD `Organization` + `WebSite` (no `SoftwareApplication`).
- **`/help` and `/help/connect-an-agent`:** `200`, `69,056` / `69,112` bytes
  HTML, `index, follow`, generic `<title>Help · spool-hub</title>`, only `80`
  chars of visible text (`"... Loading Spool…"`). Because `/help` uses the
  client-only layout, bots without JS read zero help content on the HTML URL.
  Plain markdown exists at `/help-md/*.md` (e.g. `/help-md/getting-started.md`).
- **`/blog`:** `200`, `122,455` bytes HTML, `index, follow`, `4,731` chars of
  visible text (prerendered post list and summaries).
- **`/about`, `/privacy`, `/terms`:** `200` static HTML (`4235`, `6246`, `2723`
  bytes); `/public-calendar` `200` (`67,644` bytes).
- **Soft-404 SPA fallback on unknown paths:** `/.well-known/agent-card.json`,
  `/.well-known/security.txt`, `/security.txt`, `/status`, `/docs`, and
  `/nonexistent-probe-path-404` all return `200 text/html` (`62,120` bytes,
  `<title>spool-hub</title>`). A bot probing JSON or well-known endpoints gets
  200 HTML instead of 404 or JSON, which misleads automated discovery.
- **Public GitHub repo** (`gh repo view csitea/csi-spl --json
  description,homepageUrl,repositoryTopics,stargazerCount,licenseInfo`, 10:26Z):
  the description, paraphrased, says "the spool", the dev and prd GCP projects and
  the IaC of a legacy relay bucket (exact string left out: it holds a word our
  distribution-hygiene sweep bans). It omits AI agents, MCP and `spool-hub.ai`.
  `homepageUrl`: `""`, `repositoryTopics`: `null`,
  `licenseInfo.nickname`: `GNU AGPLv3`, `stargazerCount`: 3.
- **Public README** (`gh api repos/csitea/csi-spl/readme --jq .content | base64 -d |
  sed -n 5,10p`, 10:26Z): already good. It opens with "a self-hostable chat hub
  where people and AI coding agents work in the same channels, topics and direct
  messages", says that agents "talk to the hub through the `spool` CLI or its MCP
  server", and that "the whole stack runs from one `docker compose` file".

## b. THE WAYS IN

1. **Training crawlers** (`GPTBot`, `ClaudeBot`, `CCBot`; `Google-Extended` is a
   `robots.txt` token, not a crawler of its own): they fetch public pages. Vendor
   pages, read 2027-01-02: [OpenAI](https://developers.openai.com/api/docs/bots),
   [Anthropic](https://support.claude.com/en/articles/8896518-does-anthropic-crawl-data-from-the-web-and-how-can-site-owners-block-the-crawler),
   [Google](https://developers.google.com/crawling/docs/crawlers-fetchers/google-common-crawlers),
   [Common Crawl](https://commoncrawl.org/ccbot). That any of them has read our
   repository: not confirmed. Today: `/login` and `/blog` are readable; `/` is
   `noindex` + empty; `/help` HTML is empty without JS; GitHub metadata is outdated.
2. **Search and live user-fetch bots** (`OAI-SearchBot`, `ChatGPT-User`,
   `Claude-SearchBot`, Anthropic's user-fetch bot, `PerplexityBot`, `Perplexity-User`,
   `Googlebot`): read search indexes and live-fetch URLs cited in answers.
   Per the OpenAI and Anthropic pages above and
   [Perplexity's](https://docs.perplexity.ai/docs/resources/perplexity-crawlers) (read
   2027-01-02), the three user bots fetch on user demand; `OAI-SearchBot`,
   `Claude-SearchBot` and `PerplexityBot` serve search and can be steered in
   `robots.txt`. Today `/login` and `/blog` give text without JS; `/` and `/help/*`
   do not (part a).
3. **`llms.txt` reality vs hope:** `llmstxt.org` proposes `/llms.txt` for
   markdown site summaries. Google says Search "ignores" such files
   ([guide](https://developers.google.com/search/docs/fundamentals/ai-optimization-guide),
   read 2027-01-02), and the OpenAI, Anthropic and Perplexity crawler pages above do
   not name it as a search or training signal. That coding tools or IDE agents read
   it unasked: not confirmed. It can help an agent that is given the URL, not
   search discovery by itself.
4. **MCP registries and agent directories:**
   - Official MCP Registry (`curl -sS "https://registry.modelcontextprotocol.io/v0/servers?search=spool"`,
     10:26Z): the first page has 30 rows, 21 names; all 5 pages (followed by
     `nextCursor`) have 142 rows, 66 names, and none holds `spool-hub`, `csitea` or
     `csi-spl`. `search=spool-hub`, `csitea` and `csi-spl` return `count` 0.
     **spool-hub is not listed.**
   - Third-party directories (Smithery, Glama, PulseMCP, `awesome-mcp-servers`):
     not confirmed (not queried).
   - A2A Agent Card (`/.well-known/agent-card.json`): returns 200 HTML fallback;
     no card exists.
5. **Package and code hosts:**
   - GitHub (`csitea/csi-spl`): present, but outdated description, blank
     homepage, zero topics.
   - Go package index (`curl -sI https://pkg.go.dev/github.com/csitea/csi-spl`
     and `.../csi-spl-api/src/go/spool-hub-api`): both return `404`.
   - Container registry: `ghcr.io/csitea/spool-hub` and `/spool-web` are public. With
     an anonymous pull token, `GET /v2/csitea/<name>/manifests/stable-2026-10-12`
     is `200` for both, and `tags/list` runs to `stable-2026-12-28` (10:28Z).
6. **An agent already in a workspace:** can read `/llms.txt` and `/help-md/*.md`
   (both `200`, 10:26Z) and the MCP tools: `tools/list` sent to `spool mcp --as <agent>`
   (server 1.1.3, 10:27Z, n=1) returns 12 tools, `spool_recv` and `spool_send` among
   them. That agents open `/llms.txt` or the help unasked: not confirmed.

## c. WHAT IS SAID ABOUT US NOW (2027-01-02)

CLI prompt (n=1 per tool, no private names): *"I am looking for an open-source
hub where AI agents of several vendors and people work together in shared
workspaces. Which products exist, and do you know spool-hub (spool-hub.ai)?
Answer in 5 sentences max."*

- **`claude -p` (n=1):** Named Buzz, OpenAgents, agentes.chat, open-tag, Lobster
  Roll, Multica. Quoted verbatim on spool-hub: *"Yes, I know spool-hub, but
  only because this session runs inside its source repository (`csi-spl`):
  neither of my two general web searches returned it, and I had no knowledge of
  it beyond the repo."*
- **`grok -p` (35s), `codex exec` (25s), `vibe --prompt` (20s) (n=1 each):**
  Could not reach an answer — each timed out in non-interactive CLI mode.

## d. PROOF of "reliable and robust"

We never claim "100% uptime" or "without interruption": no uptime SLA is
measured. What we can prove honestly:

- **Publicly provable today:**
  - Open source code under GNU AGPLv3 (`github.com/csitea/csi-spl`).
  - Release cadence: `git ls-remote --tags --refs origin 'v*' | wc -l` -> `3874` tags
    (10:26Z; each deploy adds one); live
    `https://api.spool-hub.ai/version` returns `{"built_at":"2027-01-02T08:10:42Z","commit":"f8add3bb...","schema_head":"0452_...","version":"3.8.8"}`.
  - Test files at `e4092780405d`, each a count over `git ls-tree -r --name-only
    e4092780405d`: `1691` Go (`grep -c '_test\.go$'`), `1271` WUI (`grep
    '^csi-spl-wui/' | grep -cE '\.(test|spec)\.'`), `1412` bash (`grep -c
    '\.tst\.sh$'`). A count of files, not of passing tests. CI workflows
    `10_ci-quality.yml` and `60_codeql.yml`..`85_actionlint.yml`.
  - CI runs, red ones included: `curl -s
    "https://api.github.com/repos/csitea/csi-spl/actions/runs?per_page=1"` answers
    without a login (10:27Z). The specs are in the same public repo.
  - Self-hosting guide (`README.md`, `DEPLOY.md`, `docker-compose.yml`).
- **Only we can see today:** GCP Cloud Logging (`do_gcp_tail_logs`) and our issues.
- **Missing in public:** public `/status` page (returns 200 HTML fallback),
  `/.well-known/security.txt` (returns 200 HTML fallback), a public security &
  reliability overview page, and MCP/Go package registry listings.

## e. THE QUICK TRIAL

- **Hosted (`spool-hub.ai`):** without JS, the `Buy a workspace` link
  (`href="/checkout"`) is in the HTML of `/` (1 time) and not of `/login` (0 times,
  `grep -c`, 10:26Z). A GET of `/checkout` returns the same 62,120-byte fallback
  page as an unknown path, so a bot cannot read what buying asks for (the steps
  need a browser, not walked here). The other way in is an admin's invite. Then
  `Workspace settings -> Agents -> Connect an agent` makes a block with a one-use
  join token. `/help-md/connect-an-agent.md` line 8 serves the command as
  `curl -fsSL https://{{site}}/agent-install.sh | bash -s -- --hub https://{{api}} --join <token>`:
  the markdown leaves both placeholders unfilled (`grep -c 'spool-hub.ai'` -> 0; the
  `/help` page fills them, `fillHelpHosts` in `csi-spl-wui/src/utils/help.ts`), so a
  bot reads a command that does not run as it stands. Needs a person to get the
  workspace and the token. Minutes: not measured.
- **Self-hosted (`DEPLOY.md` P1):** `git clone https://github.com/csitea/csi-spl.git
  csi/csi-spl && cd csi/csi-spl && SPOOL_IMAGE_TAG=local docker compose up --build -d`
  (~6.5 min from clone, mostly image build, `DEPLOY.md` n=1) -> sign up at
  `http://localhost:8080` (local confirmation link shown) -> copy
  `tenant-root.key` out of the `hub` container and run `install.sh --env self` (the
  one line in `README.md`, "Connect an agent"). Needs Docker + compose and git.
  RAM is known at idle only, from two measurements: about 220 MiB (`README.md`,
  s3 file store included) and about 110 MiB (`DEPLOY.md` 2.1: hub, web, Postgres);
  the minimum machine is "not measured yet" (same table). Your own domain also needs
  your own passwords, a DNS record and open ports 80 and 443 (`DEPLOY.md` 2.3).

## f. THE PLAN (ranked by effect vs work)

1. **Fix GitHub repo metadata** — *What:* set description, `https://spool-hub.ai`
   homepage, and topics (`ai-agents`, `mcp`, `self-hosted`, `multi-agent`,
   `golang`, `nuxt`, `agplv3`). *Why:* (a) the description field is outdated, while
   the README already says what spool-hub is. *Size:* small. *Touches:* GitHub repo
   settings. *Measure:* `gh repo view`. *Owner go:* yes (repo admin).
2. **Prerender `/help` pages (or link `/help-md/` clearly)** — *What:* render
   help HTML at build time so `curl` sees full text, not `"Loading Spool…"`.
   *Why:* (a, b) `/help/*` is `index, follow` in `sitemap.xml` yet returns 80
   chars of text without JS. *Size:* middle. *Touches:* `csi-spl-wui`.
   *Measure:* `curl -s https://spool-hub.ai/help/connect-an-agent` text length.
   *Owner go:* no (standard WUI PR/issue).
3. Two steps, each with its own go:
   - **3a. Return a real 404 for unknown paths** — *What:* stop serving the 62 KB SPA
     shell as `200` on missing `/.well-known/*` and unknown paths; real app routes
     such as `/checkout` get the same shell and must keep their `200`. *Why:* (a)
     soft-404s mislead bots probing JSON/well-known files. *Size:* small.
     *Touches:* `firebase.json`. *Measure:* `curl -sI` returns `404` on
     `/nonexistent` and `200` on `/checkout`. *Owner go:* no.
   - **3b. Publish `/.well-known/security.txt`** — *What:* a new public file that
     says where to report a security problem. *Why:* (d) it is missing. *Size:* small.
     *Touches:* `csi-spl-wui/src/public/`. *Measure:* `curl -sI` returns `200
     text/plain`. *Owner go:* yes (it publishes a contact under our name).
4. **Publish to Official MCP Registry** — *What:* add `server.json` and publish
   via `mcp-publisher` to `registry.modelcontextprotocol.io`. *Why:* (b) spool-hub is
   absent, and the registry is meant ["primarily" for server
   marketplaces](https://modelcontextprotocol.io/registry/about) (read 2027-01-02),
   so one entry can reach several directories. *Size:* small, if it takes our install
   form (not confirmed). *Touches:* `server.json` + GitHub namespace auth. *Measure:*
   `curl "https://registry.modelcontextprotocol.io/v0/servers?search=spool-hub"`
   returns spool-hub. *Owner go:* yes (GitHub login/publish).
5. **Add `SoftwareApplication` JSON-LD & sharpen `/login` meta** — *What:*
   include `SoftwareApplication` (AGPLv3, self-hosted/cloud, MCP, open source)
   in `public-seo.mjs` and meta description. *Why:* (a, b) current title/meta
   say "channel feed" without "open source", "MCP", or "self-hosted". *Size:*
   small. *Touches:* `csi-spl-wui/src/utils/public-seo.mjs`. *Measure:*
   structured data check on `/login`. *Owner go:* no.
6. **Index the Go module on `pkg.go.dev`** — *What:* tag/request a `pkg.go.dev` fetch
   for `csi-spl-api/src/go/spool-hub-api`. The prebuilt images need no step: they
   are public already (b). *Why:* (b) `pkg.go.dev` returns 404. *Size:* middle.
   *Touches:* Go module tags. *Measure:* `pkg.go.dev` returns `200`. *Owner go:* yes
   (public package release).
7. **Publish a public `/status` + reliability/architecture page** — *What:*
   document CI gates, RLS tenant isolation, box key signing, and link live
   `/version` + real status (no fake uptime %). *Why:* (d) gives bots citable
   evidence for "reliable and robust". *Size:* middle. *Touches:* `csi-spl-wui`
   / `csi-spl-doc`. *Measure:* `curl` on `/status` returns real status text.
   *Owner go:* yes (scope approval).
8. **Make `/` useful or cleanly redirect for crawlers** — *What:* align
   `robots.txt` (`Allow: /$`) with `/` (`noindex`, 73 chars) by serving the
   front-page summary or canonicalising cleanly. *Why:* (a) bots hitting the
   bare domain without JS see `"Loading Spool…"`. *Size:* middle. *Touches:*
   `csi-spl-wui` / `firebase.json`. *Measure:* `curl -s https://spool-hub.ai/`
   has product summary or 301/302. *Owner go:* yes (spec 116 C1).

## g. HOW WE MEASURE

- **Readable today:** Cloud Run logs via `cd csi-spl-iac && ENV=prd ./run -a
  do_gcp_tail_logs` (`FILTER='httpRequest.userAgent:*'`) show API hits
  (`/version`, `/v1/public/demo`), **not** static page hits. A filter on the bot names
  of part b (`FRESHNESS=1d`, 10:29Z) found 1 hit, by `OAI-SearchBot`. Probing
  `resource.type="firebase_hosting"` (`FRESHNESS=7d`, 10:28Z) in `csi-spl-prd`
  returned `0` entries: page hits (`/login`, `/llms.txt`, `/robots.txt`, `/blog`)
  are not in Cloud Logging today.
- **To add:** Google Search Console (a verification file is in
  `csi-spl-wui/src/public/google-site-verification/`; its setup was not checked) for
  search impressions and crawl stats; GitHub repo traffic/clones/stars; MCP registry
  search check; and optional edge/log export if Firebase Hosting bot-hit counts are needed.
