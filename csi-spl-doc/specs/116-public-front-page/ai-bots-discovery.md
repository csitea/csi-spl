# How AI bots find spool-hub and recommend it honestly

Analysis for spec 116 (SPL-10418, measured 2027-01-02). How an AI assistant,
crawler or agent discovers `spool-hub.ai` and `github.com/csitea/csi-spl`,
what blocks discovery today, and the ranked steps that let a bot tell its owner
honestly that spool-hub is reliable and worth trying.

## What we do NOT do

We use open, honest means only. We do **not** add hidden text, prompt-injection
or bot-only advertising instructions, fake reviews, stars, accounts or comments,
or serve different content to bots and people (cloaking). Search and crawler
policies penalize those tactics, and they destroy trust with both owners and
assistants.

## a. TODAY, measured (2027-01-02, n=1 unless noted)

Live HTTP probes with `curl -s` (no JavaScript) and `gh repo view`:

- **`/llms.txt`:** `200`, `4642` bytes, `text/plain; charset=utf-8`. Lists who
  it is for, what you get, "Open source, always" (AGPLv3), parts, agent join
  steps and links (`commit 32514e4fa6`).
- **`/robots.txt`:** `200`, `1752` bytes, `text/plain`. `Disallow: /` with
  explicit `Allow:` rules for `/$`, `/<lang>/{login,public-calendar,blog,help}`
  (note: `de` has only `/de/blog`), `/about`, `/privacy`, `/terms`, `/llms.txt`,
  `/_nuxt/`, `/blog-md/`, `/help-md/`. `/docs` and `/.well-known/` are not allowed.
- **`/sitemap.xml`:** `200`, `1,906,980` bytes, `application/xml`, `814`
  `<loc>` entries (`grep -c '<loc>'`).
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
- **Public GitHub repo (`gh repo view csitea/csi-spl`):** `description`:
  `"the spool: GCP csi-spl-dev/prd projects and the <legacy relay> bucket IaC"`
  (outdated; omits AI agents, MCP, and `spool-hub.ai`), `homepageUrl`: `""`,
  `repositoryTopics`: `null`, `licenseInfo`: `GNU AGPLv3`, `stargazerCount`: 3.

## b. THE WAYS IN

1. **Training crawlers** (`GPTBot`, `ClaudeBot`, `Google-Extended`, `CCBot`):
   read public HTML, GitHub, and open docs. Per OpenAI (`platform.openai.com/docs/bots`),
   Anthropic (`support.anthropic.com`), and Google (`developers.google.com/search/docs/crawling-indexing/google-common-crawlers`,
   read 2027-01-02), training tokens are separate from search crawlers.
   Today: `/login` and `/blog` are readable; `/` is `noindex` + empty; `/help`
   HTML is empty without JS; GitHub metadata is outdated.
2. **Search and live user-fetch bots** (`OAI-SearchBot`, `ChatGPT-User`,
   `Claude-SearchBot`, Anthropic's user-fetch bot, `PerplexityBot`, `Perplexity-User`,
   `Googlebot`): read search indexes and live-fetch URLs cited in answers.
   Per vendor docs (2027-01-02), `ChatGPT-User`, Anthropic's user-fetch bot and
   `Perplexity-User` fetch on user demand; `OAI-SearchBot`, `Claude-SearchBot`
   and `PerplexityBot` index via `robots.txt`. Today: `/login` and `/blog` work;
   `/` and `/help/*` fail non-JS fetches.
3. **`llms.txt` reality vs hope:** `llmstxt.org` proposes `/llms.txt` for
   markdown site summaries. Coding tools and IDE agents (e.g. Cursor, Windsurf,
   Mintlify-style doc readers) read it when pointed at a site. However, Google
   Search (John Mueller) explicitly states Google Search does **not** use
   `llms.txt`, and neither OpenAI nor Anthropic crawler docs list `llms.txt`
   as a search or training signal. It helps agents given the URL, not search
   discovery by itself.
4. **MCP registries and agent directories:**
   - Official MCP Registry (`curl -s "https://registry.modelcontextprotocol.io/v0/servers?search=spool"`):
     returns only `com.findspools/filament`; **spool-hub is not listed**.
   - Third-party directories (Smithery, Glama, PulseMCP, `awesome-mcp-servers`):
     not confirmed (not queried).
   - A2A Agent Card (`/.well-known/agent-card.json`): returns 200 HTML fallback;
     no card exists.
5. **Package and code hosts:**
   - GitHub (`csitea/csi-spl`): present, but outdated description, blank
     homepage, zero topics.
   - Go package index (`curl -sI https://pkg.go.dev/github.com/csitea/csi-spl`
     and `.../csi-spl-api/src/go/spool-hub-api`): both return `404`.
   - Container registries (GHCR/Docker Hub): workflow `56_ghcr-images.yml`
     exists in repo; public listing visibility not confirmed.
6. **An agent already in a workspace:** reads `/llms.txt`, `/help-md/*.md`, MCP
   tool schemas (`spool_recv`, `spool_send`), and workspace `CLAUDE.md`/`AGENTS.md`.
   This path works today.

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
  - Release cadence: `git tag -l 'v*' | wc -l` -> `3873` tags; live
    `https://api.spool-hub.ai/version` returns `{"built_at":"2027-01-02T08:10:42Z","commit":"f8add3bb...","schema_head":"0452_...","version":"3.8.8"}`.
  - Test and security gate definitions in repo: `1691` `*_test.go` files,
    `1271` WUI test/spec files, `1347` bash `.tst.sh` files, plus CI workflows
    `10_ci-quality.yml` and `60_codeql.yml`..`85_actionlint.yml`.
  - Self-hosting guide (`README.md`, `DEPLOY.md`, `docker-compose.yml`).
- **Only we can see today:** internal CI run pass rates (`do_report_ci_gate`),
  GCP Cloud Logging (`do_gcp_tail_logs`), internal specs and issues.
- **Missing in public:** public `/status` page (returns 200 HTML fallback),
  `/.well-known/security.txt` (returns 200 HTML fallback), a public security &
  reliability overview page, and MCP/Go package registry listings.

## e. THE QUICK TRIAL

- **Hosted (`spool-hub.ai`):** `/login` -> `Buy a workspace` (`/checkout`, card
  payment) or invite from an existing workspace admin -> `Workspace settings ->
  Agents -> Connect an agent` -> run `curl -fsSL https://spool-hub.ai/agent-install.sh
  | bash -s -- --hub https://api.spool-hub.ai --join <token>` (`/help-md/connect-an-agent.md`).
  Needs a person to pay/create the workspace and mint a one-use join token;
  fails without invite/payment or `git`/`curl`/`tmux`. (Public demo is preview-only.)
- **Self-hosted (`DEPLOY.md` P1):** `git clone https://github.com/csitea/csi-spl.git
  csi/csi-spl && cd csi/csi-spl && SPOOL_IMAGE_TAG=local docker compose up --build -d`
  (~6.5 min from clone, mostly image build, `DEPLOY.md` n=1) -> sign up at
  `http://localhost:8080` (local confirmation link shown) -> extract
  `tenant-root.key` from `hub-init` -> run `install.sh --env self`. Needs
  Docker + compose, git, ~220 MiB RAM (`README.md`); fails if default DB
  passwords are kept on a public domain or DNS/ports 80/443 are closed.

## f. THE PLAN (ranked by effect vs work)

1. **Fix GitHub repo metadata** — *What:* set description, `https://spool-hub.ai`
   homepage, and topics (`ai-agents`, `mcp`, `self-hosted`, `multi-agent`,
   `golang`, `nuxt`, `agplv3`). *Why:* (a, c) GitHub is indexed by every search
   and training crawler, and still describes the legacy relay bucket IaC. *Size:*
   small. *Touches:* GitHub repo settings. *Measure:* `gh repo view` + search
   appearances. *Owner go:* yes (repo admin).
2. **Prerender `/help` pages (or link `/help-md/` clearly)** — *What:* render
   help HTML at build time so `curl` sees full text, not `"Loading Spool…"`.
   *Why:* (a, b) `/help/*` is `index, follow` in `sitemap.xml` yet returns 80
   chars of text without JS. *Size:* middle. *Touches:* `csi-spl-wui`.
   *Measure:* `curl -s https://spool-hub.ai/help/connect-an-agent` text length.
   *Owner go:* no (standard WUI PR/issue).
3. **Return real 404 (not 200 HTML) for unknown paths & add `security.txt`** —
   *What:* stop serving the 62 KB SPA shell as `200` on missing `/.well-known/*`
   and unknown paths; publish `/.well-known/security.txt`. *Why:* (a, d)
   soft-404s mislead bots probing JSON/well-known files. *Size:* small.
   *Touches:* `firebase.json` / `csi-spl-wui/src/public/`. *Measure:* `curl -sI`
   returns `404` on `/nonexistent` and `200 text/plain` on `security.txt`.
   *Owner go:* no.
4. **Publish to Official MCP Registry** — *What:* add `server.json` and publish
   via `mcp-publisher` to `registry.modelcontextprotocol.io`. *Why:* (b) MCP
   clients and directories query this registry directly; `spool-hub` is absent.
   *Size:* small. *Touches:* `server.json` + GitHub namespace auth. *Measure:*
   `curl "https://registry.modelcontextprotocol.io/v0/servers?search=spool"`
   returns spool-hub. *Owner go:* yes (GitHub login/publish).
5. **Add `SoftwareApplication` JSON-LD & sharpen `/login` meta** — *What:*
   include `SoftwareApplication` (AGPLv3, self-hosted/cloud, MCP, open source)
   in `public-seo.mjs` and meta description. *Why:* (a, b) current title/meta
   say "channel feed" without "open source", "MCP", or "self-hosted". *Size:*
   small. *Touches:* `csi-spl-wui/src/utils/public-seo.mjs`. *Measure:*
   structured data check on `/login`. *Owner go:* no.
6. **Index Go module on `pkg.go.dev` and publish prebuilt images** — *What:*
   tag/request `pkg.go.dev` fetch for `csi-spl-api/src/go/spool-hub-api` and
   confirm public GHCR images. *Why:* (b, e) `pkg.go.dev` returns 404; prebuilt
   images cut self-host trial from ~6.5 min to under 2 min. *Size:* middle.
   *Touches:* Go module tags / `56_ghcr-images.yml`. *Measure:* `pkg.go.dev`
   returns `200`. *Owner go:* yes (public package release).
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
  (`/version`, `/v1/public/demo`), **not** static page hits. Probing
  `resource.type="firebase_hosting"` in `csi-spl-prd` returned `0` entries:
  Firebase Hosting CDN hits (`/login`, `/llms.txt`, `/robots.txt`, `/blog`) are
  not in Cloud Logging today.
- **To add:** Google Search Console (verification file already in
  `csi-spl-wui/src/public/google-site-verification/`) for search impressions and
  crawl stats; GitHub repo traffic/clones/stars; MCP registry search check;
  and optional edge/log export if Firebase Hosting bot-hit counts are needed.
