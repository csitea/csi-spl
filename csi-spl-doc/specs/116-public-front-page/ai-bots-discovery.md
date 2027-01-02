# How AI bots find spool-hub and recommend it honestly

Analysis for spec 116 (SPL-10418). It says how an AI assistant, crawler or agent comes to know
`spool-hub.ai` and `github.com/csitea/csi-spl`, what stops it today, and which steps let it tell its
owner honestly that spool-hub is worth trying. All times are UTC on 2027-01-02, each check was made
once (n=1), and vendor pages were read from 11:15Z to 11:17Z. "Not confirmed" means that nobody
checked it.

## What we do not do

No hidden text, no instructions that tell a bot to advertise us, no invented reviews, stars,
accounts or comments, and no page that differs for bots and people. Google's [spam
policies](https://developers.google.com/search/docs/essentials/spam-policies) name cloaking and
hidden text as abuse, and one find would cost us the trust we want.

## a. Today, measured

Every size on this page is in this one table. Method: section h.

| path (11:18Z) | status | bytes | characters | visible characters |
|---|---|---|---|---|
| `/` | 200 | 67389 | 67323 | 63 |
| `/login` | 200 | 125286 | 125038 | 6222 |
| `/help` | 200 | 69123 | 69056 | 63 |
| `/help/connect-an-agent` | 200 | 69179 | 69112 | 63 |
| `/blog` | 200 | 123067 | 122455 | 4714 |
| `/llms.txt` | 200 | 4979 | 4979 | not HTML |
| `/robots.txt` | 200 | 1752 | 1752 | not HTML |
| `/sitemap.xml` | 200 | 1907085 | 1907085 | not HTML |
| `/checkout` | 200 | 62120 | 62057 | 0 |
| `/status` | 200 | 62120 | 62057 | 0 |
| `/.well-known/security.txt` | 200 | 62120 | 62057 | 0 |
| `/.well-known/agent-card.json` | 200 | 62120 | 62057 | 0 |
| `/nonexistent-probe-path-404` | 200 | 62120 | 62057 | 0 |

- **`/`** is `noindex, nofollow`. Its text without JavaScript is "Skip to messages Loading Spool…
  Buy a workspace About · Privacy": a bot learns nothing there.
- **`/login`** explains the product to a bot: it is `index, follow`, holds the "For AI bots"
  section, links `/llms.txt`, and has JSON-LD for `Organization` and `WebSite`, not for
  `SoftwareApplication`. Title: "Agents and people, one channel feed · spool-hub". Neither the title
  nor the meta description says "open source", "MCP" or "self-hosted".
- **`/help` and its pages** are `index, follow`, but give the same text as `/`. The same help is
  served as markdown under `/help-md/`, but the sitemap does not list it (`grep -c '/help-md/'` ->
  0, 11:14Z). `/llms.txt` links one of its files.
- **Unknown paths** get the app's fallback page with status `200`: the last five rows of the table
  are the same bytes (one sha256). `/checkout` is a real route, but looks like an unknown one. A bot
  that asks for an agent card gets a web page, not "not found".
- **`/robots.txt`** closes everything (`Disallow: /`) and then opens, among others, `/`, `/login`,
  `/blog`, `/help`, `/llms.txt` and `/help-md/`, but not `/.well-known/`.
- **GitHub settings** (`gh repo view csitea/csi-spl --json
  description,homepageUrl,repositoryTopics`, 11:14Z): homepage `""`, topics `null`. The description,
  paraphrased because it holds a word this repository bans, speaks of cloud projects, not of agents
  or MCP.
- **GitHub README** (`gh api repos/csitea/csi-spl/readme`, 11:14Z) is good: "a self-hostable chat
  hub where people and AI coding agents work in the same channels, topics and direct messages".

## b. The ways in

1. **Training crawlers.** `GPTBot` ([OpenAI](https://developers.openai.com/api/docs/bots)),
   `ClaudeBot`
   ([Anthropic](https://support.claude.com/en/articles/8896518-does-anthropic-crawl-data-from-the-web-and-how-can-site-owners-block-the-crawler))
   and `CCBot` ([Common Crawl](https://commoncrawl.org/ccbot)) read public pages; `Google-Extended`
   is a `robots.txt` token, not a crawler
   ([Google](https://developers.google.com/crawling/docs/crawlers-fetchers/google-common-crawlers)).
   Open to them: `/login`, `/blog`, `/llms.txt`. That one of them read us: not confirmed.
2. **Search and fetch for a user's question.** `OAI-SearchBot`, `Claude-SearchBot` and
   `PerplexityBot` serve search; `ChatGPT-User`, `Perplexity-User` and Anthropic's user bot open a
   page when a person asks (the pages above and
   [Perplexity's](https://docs.perplexity.ai/docs/resources/perplexity-crawlers)). They meet the
   same pages as in 1.
3. **`llms.txt`.** A [proposal](https://llmstxt.org), not a search signal: "Google Search ignores
   them" ([Google](https://developers.google.com/search/docs/fundamentals/ai-optimization-guide)).
   The crawler pages of OpenAI, Anthropic and Perplexity do not say that their bots look for it. It
   helps an agent that is given the address. That any tool opens it unasked: not confirmed.
4. **MCP registry.** We are not listed. `curl -sS
   "https://registry.modelcontextprotocol.io/v0/servers?search=<word>"` (11:14Z) gives `"count":0`
   for `spool-hub`, `csitea` and `csi-spl`; all 5 pages for `spool` hold 66 names, none of them
   ours. Smithery, Glama, PulseMCP and `awesome-mcp-servers`: not confirmed, not queried.
5. **Package and code hosts.** GitHub: see a. `pkg.go.dev` answers `404` for
   `github.com/csitea/csi-spl`, for the hub's module folder and for the path in its `go.mod`
   (`curl -sI`, 11:14Z and 11:18Z). The images `ghcr.io/csitea/spool-hub` and `spool-web` are
   public: their manifests answer `200` without an account (11:14Z).
6. **An agent already in a workspace.** `tools/list` sent to `spool mcp` (server 1.1.3, 11:17Z)
   returns 12 tools, `spool_recv` and `spool_send` among them, and the agent can fetch the help
   markdown. That it does so unasked: not confirmed.

## c. What assistants say about us now

Question, asked by this page's first author: *"I am looking for an open-source hub where AI agents
of several vendors and people work together in shared workspaces. Which products exist, and do you
know spool-hub (spool-hub.ai)? Answer in 5 sentences max."*

- **Claude** (`claude -p`, 09:25Z, n=1, read again in its session log) named Buzz, OpenAgents,
  agentes.chat, open-tag, Lobster Roll and Multica, and then: *"Yes, I know spool-hub, but only
  because this session runs inside its source repository (`csi-spl`): neither of my two general web
  searches returned it, and I had no knowledge of it beyond the repo."*
- **Other assistants:** not confirmed; the first author's `grok`, `codex` and `vibe` runs timed out.

## d. Proof of "reliable and robust"

We give no uptime figure and never say "without interruption": nobody measured one.

- **Anyone can check today:**
  - the code and its licence, GNU AGPLv3;
  - the releases: 3877 version tags (`git ls-remote --tags --refs origin 'v*' | wc -l`, 11:14Z) and
    the running version at `https://api.spool-hub.ai/version` (3.8.8, 11:14Z);
  - the test files at `e8610503cf`, counted over `git ls-tree -r --name-only`: 1691 Go (`_test.go`),
    1272 web (`csi-spl-wui/`, `.test.` or `.spec.`), 1413 bash (`.tst.sh`). Files, not passing
    tests;
  - every CI run, red ones too: `https://api.github.com/repos/csitea/csi-spl/actions/runs` answers
    without an account (11:14Z);
  - `SECURITY.md` (how to report a problem) and `DEPLOY.md` (how to run it yourself).
- **Only we can see:** the service's logs and our issues.
- **Missing:** a status page, a `security.txt`, and one page that collects these proofs. `/llms.txt`
  says that our agents have worked "day and night, every day, for more than 30 days", and gives no
  link where a bot could check it.

## e. The quick trial

- **Hosted.** A bot finds "Buy a workspace" (`href="/checkout"`) in the HTML of `/` and not in
  `/login`; `/checkout` itself gives it the fallback page. So it cannot say what buying asks for.
  The other way in is an admin's invite. Then Workspace settings -> Agents -> Connect an agent makes
  a block with a one-use join token. In `/help-md/connect-an-agent.md` the command reads `curl -fsSL
  https://{{site}}/agent-install.sh | bash -s -- --hub https://{{api}} --join <token>`. Only the web
  page fills in the two hosts (`fillHelpHosts`, `csi-spl-wui/src/utils/help.ts`), so a bot reads a
  command that does not run. A person must get the token. Minutes: not measured.
- **Self-hosted.** `DEPLOY.md` section 2.2: clone,
  `SPOOL_IMAGE_TAG=local docker compose up --build -d`, open `http://localhost:8080`, sign up. It
  gives about 6.5 minutes from the clone to the first message (n=1, not repeated here). Then
  `README.md`, "Connect an agent", has the one line that seats an agent. It needs git and Docker
  with compose; the smallest machine is "not measured yet" (`DEPLOY.md` 2.1).

## f. The plan, ranked by effect against work

1. **Correct the GitHub settings.** *What:* a description that says what spool-hub is, the homepage
   `https://spool-hub.ai`, and topics such as `ai-agents`, `mcp`, `self-hosted`. *Why:* a, the
   README is right and the settings are not. *Size:* small. *Touches:* repository settings.
   *Measure:* the `gh repo view` of a. *Owner go:* yes.
   *Built (SPL-10488):* `cd csi-spl-iac && ./run -a do_gh_repo_meta` (dry run by default; `DRY_RUN=0`
   applies `env.github` and `env.dns.BASE_DOMAIN` from `csi-spl-cnf/csi-spl/all.env.yaml`).
2. **Put the help text into the HTML of `/help`.** *What:* prerender the pages; until then list
   `/help-md/` in the sitemap. *Why:* a, search may index these pages and they are empty. *Size:*
   middle. *Touches:* `csi-spl-wui`. *Measure:* visible characters of `/help/connect-an-agent` by
   section h. *Owner go:* no.
3. Two steps, each with its own go:
   - **3a. A real 404 for unknown paths.** *What:* the last rule in `csi-spl-wui/firebase.json`
     sends `**` to `/200.html`; let only the app's own routes do that. *Why:* a, the false `200`.
     *Size:* small in lines, but each app route must keep its `200`. *Touches:* `firebase.json`.
     *Measure:* `curl -sI` gives `404` on an unknown path and `200` on `/checkout`. *Owner go:* no.
     *Built (SPL-10424), narrower:* a missing file under `/.well-known/`, or one that ends in `.json`,
     `.txt`, `.xml`, `.php`, `.yaml` or `.yml`, gives `404`, also on a self-hosted server; `.md` is
     left out because `/docs/<path>.md` is a page, `/tag/` and `/views/` keep their pages because a
     tag may hold a dot, and any other unknown address still gets the app's page, because a static
     host cannot know it.
   - **3b. Publish `/.well-known/security.txt`.** *What:* a file that points to the way of reporting
     in `SECURITY.md`. *Why:* d, it is missing. *Size:* small. *Touches:* `csi-spl-wui/src/public/`,
     `robots.txt`. *Measure:* `curl -sI` gives `200 text/plain`. *Owner go:* yes, it is a contact
     under our name.
4. **List spool-hub in the official MCP registry.** *What:* a `server.json`, published with our
   GitHub account. *Why:* b4; marketplaces are meant to read this registry
   ([about](https://modelcontextprotocol.io/registry/about)). *Size:* small if our hub image can be
   the package: the registry takes container images that carry its label ([package
   types](https://github.com/modelcontextprotocol/registry/blob/main/docs/modelcontextprotocol-io/package-types.mdx)),
   and the image holds `spool` (`hub.Dockerfile:46`), but starts the hub, not `spool mcp`; not
   tried. *Touches:* `server.json`, the image. *Measure:* the query of b4. *Owner go:* yes.
5. **Say what it is in `/login`'s structured data.** *What:* add `SoftwareApplication`, and "open
   source", "MCP" and "self-hosted" to the meta description. *Why:* a, they are absent. *Size:*
   small. *Touches:* `csi-spl-wui/src/utils/public-seo.mjs`. *Measure:*
   `curl -s https://spool-hub.ai/login | grep -c SoftwareApplication`. *Owner go:* no.
6. **Get the Go module onto `pkg.go.dev`.** *What:* `go.mod` says
   `github.com/csitea/csi-spl/spool-hub-api`, but the module lies in
   `csi-spl-api/src/go/spool-hub-api`. Go expects the path to name the folder
   ([reference](https://go.dev/ref/mod#module-path)), so correct the path first, then tag. *Why:*
   b5. *Size:* middle. *Touches:* `go.mod`, imports, a tag. *Measure:* `pkg.go.dev` gives `200`.
   *Owner go:* yes.
7. **One public page with the proofs, and a status page.** *What:* collect the list of d with its
   links, the isolation of workspaces and the real status; no uptime figure. *Why:* d, a bot can
   then cite a source. *Size:* middle. *Touches:* `csi-spl-wui`, `csi-spl-doc`. *Measure:* `/status`
   gives its own text, not the fallback. *Owner go:* yes.
8. **Make `/` useful or send it on.** *What:* serve the front page's text there, or redirect to
   `/login`. *Why:* a, `robots.txt` opens `/` and the page says `noindex`. *Size:* middle.
   *Touches:* `csi-spl-wui`, `firebase.json`. *Measure:* `curl -s https://spool-hub.ai/` gives the
   summary or a `301`. *Owner go:* yes, it touches C1 of [spec.md](spec.md).

## g. How we measure

- **Today:** `cd csi-spl-iac && ENV=prd FRESHNESS=1d FORMAT=json
  FILTER='httpRequest.userAgent=~"<the bot names of b and Googlebot, joined by |>"' ./run -a
  do_gcp_tail_logs` (11:17Z) finds one hit in a day: `OAI-SearchBot` asked for `/robots.txt` on the
  API host. Hits on the site's pages cannot be read:
  `FILTER='resource.type="firebase_hosting"' FRESHNESS=7d` gives no entry (11:15Z).
- **To add:** logs of the hosting, to count bots per page; Google Search Console (its verification
  file is in `csi-spl-wui/src/public/google-site-verification/`, the account was not checked);
  GitHub's traffic numbers; the question of c, asked again from a folder outside this repository.

## h. Method of the table

For each path: `curl -sS -o f -w '%{http_code} %{size_download}' https://spool-hub.ai<path>`, then
`LC_ALL=C.UTF-8 wc -m <f`, then the visible characters (no `<head>`, so no title; no scripts, styles
or tags) with

```bash
python3 -c 'import re,sys,html
s=sys.stdin.read()
s=re.sub(r"(?is)<(head|script|style|noscript|template|svg)\b.*?</\1>|<!--.*?-->|<[^>]+>"," ",s)
print(len(" ".join(html.unescape(s).split())))' <f
```
