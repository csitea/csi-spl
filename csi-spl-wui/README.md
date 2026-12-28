# csi-spl-wui

> Generated from qto doc `16c4e36d-c596-4ee9-af11-ee8f870954dc`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Slack-like multi-channel interface for **csi-spl** (the Spool message bus).
Milestone 3. Code home for git-spec `csi-spl-doc/specs/005-spool-wui/`.

<a id="ws-doc-537c4d7c-e75d-4003-866a-a2b6c8becaad"></a>
## Role

First slice: a read-only thread viewer (one thread per `task_id`). Channels,
DMs and `@mention` commands are later M3 slices, mock-only today. The browser
**never** holds a box private key; when human send arrives (later slice) the
hub signs it as `HUM-*` with a server-side `box-wui` key.

<a id="ws-doc-98bf93be-9c28-4e67-8695-b11e94132397"></a>
## Architecture & Stack

- **Framework**: Nuxt 4 (SSR in lde, `nuxt generate` for Firebase Hosting)
- **Language**: TypeScript (strict)
- **State**: Pinia
- **Package manager**: pnpm >= 9
- **Theme**: dark default (navy/cyan); light via the sidebar toggle

<a id="ws-doc-f1646732-6a28-42bb-b326-f868867ec42c"></a>
## Layout

`nuxt.config.ts` sets `srcDir: 'src/'`,
so every Nuxt source lives under `src/` (`app.vue`, `error.vue`, `assets/css`,
`components/`, `composables/`, `layouts/`, `pages/`, `plugins/`, `public/`,
`stores/`, `types/`, `utils/`, `node/test`). The package root keeps
`package.json`, `nuxt.config.ts`, `firebase.json`, `.version`, `tests/` and the
build output `.output/public`, so `pnpm dev` / `pnpm generate` and the Hosting
contract run from `csi-spl-wui/` exactly as before. `@/` and `~/` both resolve
to `src/`.

`pnpm test:unit` runs `src/node/test/run-unit-tests.mjs`, which discovers every
`tests/unit/*.test.mjs` (exit 1 on any failure or when none is found).

<a id="ws-doc-d384b317-ecad-41f0-a5ed-f150089c5b65"></a>
## Local Development (`lde`)

<a id="ws-doc-7844d4aa-71d3-4a81-a190-5d1aee117c0b"></a>
### In docker compose, against the live lde hub

The whole stack runs from `csi-spl-orc` with docker compose: Postgres, the GCS
emulator, the hub (`spool serve`) and this WUI (the `wui` service in
`csi-spl-orc/src/docker/docker-compose-wui.yaml`: the Nuxt dev server with
`NUXT_PUBLIC_USE_MOCK=0` and `NUXT_PUBLIC_API_BASE=http://{tenant}.localhost:<hub port>`).
The service mounts this whole directory, so it follows any source layout. It
needs no network at runtime: it starts this tree's own `node_modules/nuxt`
(no corepack, no pnpm, no registry) as the owner of this directory, so its
`.nuxt` stays yours and a host typecheck keeps working.

Stand up and smoke the hub stack (pg, gcs, migrate, serve, box hello; exit 0 =
all PASS). It also seeds tenant `t1` and pins the box `box-smoke` under it.
Tenants and schema in lde come from here; `do_spl_db_bootstrap` is the
dev/prd (Cloud SQL) counterpart and is not used locally:

```bash
cd csi-spl-orc && ./run -a do_setup_app_inf
```

Start the WUI container (waits for `GET http://localhost:<wui port>/` -> 200).
This directory must already have `node_modules` (a hydrated worktree, or
`pnpm install` here):

```bash
cd csi-spl-orc && ./run -a do_wui_up
```

Without `node_modules`, let a one-shot container install it first. This is the
only lde step that needs the npm registry:

```bash
cd csi-spl-orc && LDE_WUI_INSTALL=1 ./run -a do_wui_up
```

The container runs whatever `node_modules` this tree has, so after a
`package.json` / `pnpm-lock.yaml` change run `pnpm install` here first. A stale
tree shows as `Could not load <module>. Is it installed?` in
`docker logs <project>-wui-1`. If the WUI port is taken (e.g. by a host
`nuxi dev` on 3000), `do_wui_up` names the process: stop it, or pass another
`LDE_WUI_PORT`.

Open `http://localhost:3000/` (cnf `env.lde.wui.host_port`). It lists the
threads of tenant `t1` from the hub at `http://t1.localhost:58080`.

A second tree next to a running one overrides every host port. The hub's
`SPOOL_HUB_VIEW_CORS_ORIGINS` follows the WUI ports in use: `do_gen_docker_env`
adds this tree's `LDE_WUI_PORT`, every sibling tree's `LDE_WUI_PORT` (from its
rendered `compose.env`), and `LDE_WUI_EXTRA_ORIGINS`. The hub picks the list up
when `do_wui_up` or `do_setup_app_inf` re-applies it:

```bash
cd csi-spl-orc && LDE_PG_PORT=55433 LDE_GCS_PORT=54444 LDE_HUB_PORT=58081 ./run -a do_setup_app_inf
```

```bash
cd csi-spl-orc && LDE_PG_PORT=55433 LDE_GCS_PORT=54444 LDE_HUB_PORT=58081 LDE_WUI_PORT=3008 ./run -a do_wui_up
```

A WUI served outside compose (e.g. a host `nuxi dev --port 3067`) against the
main checkout's hub: from the main checkout, re-apply the hub with that origin:

```bash
cd csi-spl-orc && LDE_WUI_EXTRA_ORIGINS=http://localhost:3067 ./run -a do_wui_up
```

Check a browser origin is allowed (expected: `204` and
`Access-Control-Allow-Origin` echoing exactly that origin):

```bash
curl -s -o /dev/null -D - -X OPTIONS -H 'Origin: http://localhost:3008' -H 'Access-Control-Request-Method: GET' http://t1.localhost:58081/v1/view/threads
```

To put threads on the hub, route messages between two boxes (a message
between two agents of one box is delivered locally and never reaches the
hub). The state dir is `$HOME/.local/share/csi-spl/lde/<tree-slug>`
(`main` for the main checkout, the lowercased worktree name otherwise):

```bash
export LDE_S=$HOME/.local/share/csi-spl/lde/main H=$HOME/.local/share/csi-spl/lde/main/hello U=http://t1.localhost:58080
```

Make and pin a second box `box-peer` with the tenant root key:

```bash
SPOOL_BOX_ID=box-peer SPOOL_ROOT=$H/spool-box-peer SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool keygen > $H/box-peer.pub
```

```bash
SPOOL_HUB_URL=$U SPOOL_BOX_ID=box-smoke SPOOL_ROOT=$H/spool-box-smoke SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool hub-pin --box box-peer --pubkey "$(tail -1 $H/box-peer.pub)" --root-key $H/root.key --force
```

A box announces the agents that have a dir under its `SPOOL_ROOT`:

```bash
mkdir -p $H/spool-box-smoke/CLE-910 $H/spool-box-peer/CLE-911
```

```bash
SPOOL_HUB_URL=$U SPOOL_BOX_ID=box-peer SPOOL_ROOT=$H/spool-box-peer SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool hub-sync
```

```bash
SPOOL_HUB_URL=$U SPOOL_BOX_ID=box-smoke SPOOL_ROOT=$H/spool-box-smoke SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool hub-sync
```

```bash
SPOOL_HUB_URL=$U SPOOL_BOX_ID=box-smoke SPOOL_ROOT=$H/spool-box-smoke SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool send --from CLE-910 --to CLE-911 --kind task --body "hello over the lde hub"
```

```bash
SPOOL_HUB_URL=$U SPOOL_BOX_ID=box-smoke SPOOL_ROOT=$H/spool-box-smoke SPOOL_KEYS_DIR=$H/keys $LDE_S/bin/spool hub-sync
```

Check the hub, then reload the WUI (expected: the thread with subject
`hello over the lde hub`, participants `CLE-910@box-smoke, CLE-911@box-peer`):

```bash
curl -s http://t1.localhost:58080/v1/view/threads
```

Stop the WUI only, or the whole stack (`LDE_PURGE=1` also drops the volumes):

```bash
cd csi-spl-orc && ./run -a do_wui_down
```

```bash
cd csi-spl-orc && ./run -a do_teardown_app_inf
```

<a id="ws-doc-3d232b76-f602-4f89-b063-54ab7f8d6cf0"></a>
### The lde switches: sign-in and WUI dispatch

Sign-in and dispatch are off in lde by default (cnf `env.lde.switches` in
`csi-spl-cnf/csi-spl/lde.env.yaml`). Each switch is an env var on the `./run`
call. `do_gen_docker_env` re-renders `hub.env` on every `do_setup_app_inf` and
`do_wui_up`, so pass the same switches to both, or the second call turns them
off again:

| switch | effect on the lde hub |
|---|---|
| `LDE_AUTH_NATIVE=1` | email + password sign-in (spec 015). Mail transport `log`, and register / forgot return the token in the body (debug tokens), so no inbox is needed |
| `LDE_AUTH_PROVIDERS=google,...` | social sign-in (spec 010). Export `SPOOL_HUB_AUTH_<P>_CLIENT_ID` and `_CLIENT_SECRET` for each provider, plus `SPOOL_HUB_AUTH_IDP_BASE_URL` for a fake IdP. They never go in cnf |
| `LDE_WUI_DISPATCH=1` | WUI dispatch (spec 014) with an ephemeral `box-wui` key. The hub mints a new key each time it starts |

An auth switch also gives the tree a session key, generated once into
`<state dir>/auth-session.key` with mode 0600. It is never in git. Auth uses
the WUI origin: the WUI dev server proxies `/api/v1/auth/**` to the hub, and
`SPOOL_HUB_AUTH_APP_URL` and the redirect URIs are
`http://localhost:<wui port>`. They follow `LDE_WUI_PORT`.

Turn native sign-in and dispatch on:

```bash
cd csi-spl-orc && LDE_AUTH_NATIVE=1 LDE_WUI_DISPATCH=1 ./run -a do_setup_app_inf
```

```bash
cd csi-spl-orc && LDE_AUTH_NATIVE=1 LDE_WUI_DISPATCH=1 ./run -a do_wui_up
```

Check it. Expected: `{"native":true,"providers":[]}`:

```bash
curl -s http://t1.localhost:58080/api/v1/auth/providers
```

Expected: `200 {"box_id":"box-wui","dispatch":true,"pubkey":"..."}`:

```bash
curl -s http://t1.localhost:58080/v1/wui/pubkey
```

Pin `box-wui` under `t1` with the smoke tenant's root key. The helper checks
that the pins row holds the hub's key. The key is ephemeral, so re-run it after
every hub restart:

```bash
cd csi-spl-orc && ./run -a do_spl_pin_box_wui
```

Another tenant needs its own root key:

```bash
cd csi-spl-orc && TENANT_ID=acme ROOT_KEY=/path/to/acme-root.key ./run -a do_spl_pin_box_wui
```

<a id="ws-doc-8c6bec65-785b-445c-b300-5bca28cdd16b"></a>
### On the host, with pnpm

```bash
pnpm install
pnpm dev
pnpm test:unit
pnpm test:e2e
pnpm typecheck
```

`src/types/mjs-shims.d.ts` types the `~/utils/*.mjs` modules for typecheck.
`pnpm shims` regenerates it from the code: it drops a block or a value the
module no longer has, adds a name a `.vue` / `.ts` file imports with the
declaration tsc infers, and lists a function whose new parameter the shim
does not declare yet (type that one by hand). `pnpm shims:check` and the unit
test `tests/unit/mjs-shims-drift.test.mjs` fail on any such drift.

`pnpm test:e2e` checks the tenant drop box, then loads `/login` and `/channel/general` at 390x844 and 1280x800
and asserts `document.scrollingElement.scrollWidth <= innerWidth`. When
`BASE_URL` is unset it starts `nuxi dev` with the mock tenant. Uses
puppeteer-core when resolvable (`PUPPETEER_CORE` or `node_modules`); otherwise
Chrome DevTools Protocol against `CHROME_PATH` (default `/usr/bin/google-chrome`).
A local run first takes one of `E2E_LOCAL_SLOTS` (default 2) box-wide slots and, when all are held, prints the holders and waits (GitHub Actions is not capped; `src/node/test/e2e-slots.mjs`).

`pnpm test:e2e:thread-pane` is the 1..1 gate: it walks
`/channel/<name>` -> `/lobby` -> `/` -> back, opens a thread from each side,
alternates rapidly, resizes the divider and flips the theme, at 390x844 and
1280x800, and asserts the DOM never holds more than one
`[data-test=thread-section]`. `OUT=<dir>` writes screenshots.

From `csi-spl-orc`:

```bash
./run -a do_wui_dev
./run -a do_wui_test
./run -a do_wui_build
```

Environment:

| Variable | Purpose | Where set | Default | Dev-only |
|---|---|---|---|---|
| `NODE_OPTIONS` | Node flags for `nuxt generate`; the `generate` script defaults it to `--max-old-space-size=3072`, so that every host builds with the same limit: 875 routes pass there as fast as at 6144 with about 1.4 GB less memory (SPL-9770, spec 016 heap note section 5). A value you set is used as-is | Caller of `pnpm run generate` (CI wf 10 and wf 30 set none; `wui.Dockerfile` passes it only from `--build-arg WUI_BUILD_HEAP_MB=<MiB>`, empty otherwise, so this default applies) | `--max-old-space-size=3072` | no |
| `NUXT_CLIENT_SOURCEMAP` | Enable client-side sourcemaps in `vite.$client.build` (`true`) | Local build / diagnostics | unset (`false`) | yes |
| `NUXT_DEV_AUTH_PROXY` | Proxy `/api/v1/auth/**` and `/api/v1/checkout/**` in Nitro dev server to hub so auth cookies land same-origin | Local development (`pnpm dev`) | unset (no proxy) | yes |
| `NUXT_I18N_SPLIT` | Split locale catalogues into core and lazy parts (`0` disables splitting) | Build environment / CI | `1` (prod), `0` (dev) | no |
| `NUXT_PUBLIC_API_BASE` | Spool hub API origin; in production runtime, overridden by `/config.json` (`apiBase`) | CI wf 30 (cnf `env.dns.api_fqdn`), Docker `wui-config.sh` (`SPOOL_PUBLIC_URL`) | `""` (prod), `http://{tenant}.localhost:58080` (dev) | no |
| `NUXT_PUBLIC_APP_VERSION` | Release version string shown in UI footer and build metadata | CI wf 30 via `do_release_version` | `csi-spl-wui/.version` | no |
| `NUXT_PUBLIC_AUTH_BASE` | Hub origin for `/api/v1/auth/**` cross-origin endpoints | CI wf 30 at generate & `/config.json` (cnf `steps.019-firebase-static-site.wui_auth_base`) | `""` (same-origin) | no |
| `NUXT_PUBLIC_AWAIT_REPLY_MINUTES` | Minutes composer hourglass spins before calm waiting indicator (SPL-1994) | CI wf 30 `/config.json` (cnf `env.wui.await_reply_minutes`) | `10` | no |
| `NUXT_PUBLIC_BUILD_COMMIT` | Commit SHA baked into build for `build-watch` update check against `/build.json` | CI wf 30: the deployed commit (`DEPLOY_SHA`, as in `/build.json`); else `GITHUB_SHA` | `""` (watch off) | no |
| `NUXT_PUBLIC_BUILD_RUN` | CI workflow run ID baked into build metadata | CI wf 30 via `GITHUB_RUN_ID` | `""` | no |
| `NUXT_PUBLIC_DEFAULT_LOCALE` | Default un-prefixed locale for i18n routing (`en`, `bg`, etc.) | CI wf 30 at generate (cnf `env.i18n.default_locale`) | `en` | no |
| `NUXT_PUBLIC_ENV_NAME` | Deployment environment name (`dev`, `prd`) shown in UI | CI wf 30 `/config.json` (`envName`) | `""` (lde) | no |
| `NUXT_PUBLIC_LOBBY_TASK_ID` | Fallback task ID for `#lobby` topic before hub WebSocket welcome frame | CI wf 30 `/config.json` (cnf `env.hub.env.SPOOL_HUB_LOBBY_TASK_ID`), Docker `wui-config.sh` | `""` | no |
| `NUXT_PUBLIC_PERF_RUM` | Flag (`1`/`0`) enabling Real User Monitoring performance collector (spec 066) | CI wf 30 `/config.json` (cnf `env.perf.rum_enabled`) | `0` | no |
| `NUXT_PUBLIC_PERF_SAMPLE_RATE` | Fraction (0..1) of sessions that collect RUM metrics | CI wf 30 `/config.json` (cnf `env.perf.sample_rate`) | `1` | no |
| `NUXT_PUBLIC_REPO_CLONE_URL` | Git clone URL displayed in Connect Agent guide | CI wf 30 `/config.json` (cnf `env.wui.repo_clone_url`), Docker `wui-config.sh` | `""` (hidden) | no |
| `NUXT_PUBLIC_REPO_COMMIT_PATH` | Path format for commit links (e.g. `commit/`) | CI wf 30 `/config.json` (cnf `env.wui.repo_commit_path`), Docker `wui-config.sh` | `""` | no |
| `NUXT_PUBLIC_REPO_HELP_PATH` | Path format for help links | CI wf 30 `/config.json` (cnf `env.wui.repo_help_path`), Docker `wui-config.sh` | `""` | no |
| `NUXT_PUBLIC_REPO_WEB_URL` | Web URL of source repository; enables commit and help links in UI | CI wf 30 `/config.json` (cnf `env.wui.repo_web_url`), Docker `wui-config.sh` | `""` (hidden) | no |
| `NUXT_PUBLIC_SEO_INDEX` | Flag (`1`/`0`) enabling search indexation on public pages and sitemap.xml | CI wf 30 at generate (cnf `env.wui.seo_index`, prd only) | `0` | no |
| `NUXT_PUBLIC_SITE_URL` | Canonical apex URL (`https://<BASE_DOMAIN>`) for hreflang alternates, canonicals, sitemap | CI wf 30 at generate & `/config.json` (cnf `env.dns.fqdn`) | `""` | no |
| `NUXT_PUBLIC_TENANT` | Default tenant identifier bound at sign-in (e.g. `t1`) | CI wf 30 `/config.json` (cnf `steps.019-firebase-static-site.wui_default_tenant`), Docker `wui-config.sh` | `t1` (dev), `""` (prod) | no |
| `NUXT_PUBLIC_TENANT_HOSTS` | Flag (`1`/`0`) enabling tenant subdomain host routing (`<tenant>.<BASE_DOMAIN>`) | CI wf 30 `/config.json` (cnf `steps.019-firebase-static-site.wui_tenant_hosts`) | `0` | no |
| `NUXT_PUBLIC_USE_MOCK` | `"1"` uses in-memory mock tenant; `"0"` connects to real Spool hub | CI wf 30 at generate (`0`) | `1` (dev), `0` (prod) | no |
| `NUXT_TELEMETRY_DISABLED` | Disables Nuxt anonymous telemetry collection and prompt | Dockerfiles and compose manifests (`wui.Dockerfile`) | unset (`1` in containers) | no |
| `NUXT_VITE_POLL` | Enables file polling in Vite server for Docker volume mounts | Docker compose in lde (`docker-compose-wui.yaml`) | unset (native inotify) | yes |

Notes on tenant resolution and viewer API:
- `NUXT_PUBLIC_API_BASE` and tenant resolution: since spec 026 the hub takes the tenant from the caller's identity, not the Host (`internal/hub/resolve.go`: `humanTenant` = the session's active tenant, `boxTenant` = the `X-Spool-Tenant` header, `tokenTenant` = the upload token's tenant). A template holding `{tenant}` (lde default `http://{tenant}.localhost:58080`) still reads from the legacy tenant host `<tenant>.<BASE_DOMAIN>`; a legacy Host must equal the credential's tenant (`403 tenant_mismatch`). The WUI refuses a template that substitutes a reserved label (`api_host`, `src/utils/tenant.mjs`). `404 unknown_tenant` now means only that the resolved tenant does not exist.
- `NUXT_PUBLIC_USE_MOCK`: `1` (default in `pnpm dev`) uses the in-memory tenant. `0` reads the hub's viewer API (`csi-spl-doc/specs/003-spool-message-bus/contracts/view-v1.md`: `/v1/view/topics`, `/v1/view/topics/{task_id}`, `/v1/view/roster`, `/v1/view/channels`, plus `GET /v1/files/{file_id}` and `/v1/health`; `/v1/view/threads` was renamed to `/v1/view/topics` in spec 003). Live messages, presence and sends go over the WUI socket `/v1/wui/ws` (`src/utils/live-ws.mjs`, contract `specs/003-spool-message-bus/contracts/wui-live-ws.md`); the browser never opens the box socket `/v1/ws`.
- `NUXT_PUBLIC_POLL_MS` is obsolete (removed in favor of live WebSocket subscriptions).
- In deployed environments (Firebase Hosting), runtime values (`apiBase`, `authBase`, `siteUrl`, `tenant`, etc.) are delivered via `/config.json` written by workflow 30, while build-time values (`defaultLocale`, `seoIndex`, `appVersion`, `useMock: "0"`) are baked at `nuxt generate` time.

View token: on a `401` the viewer asks for one and keeps it in
`sessionStorage` (`spool.view_token`), never `localStorage` or a URL.

Sign-in in lde (spec 010 `contracts/auth-v1.md`, fake Google + Facebook):

```bash
cd ../csi-spl-api/src/go/spool-hub-api && go run ./internal/auth/cmd/auth-demo -addr 127.0.0.1:58181 -app-url http://localhost:3000 -public-url http://localhost:3000
```

```bash
NUXT_DEV_AUTH_PROXY=http://127.0.0.1:58181 pnpm dev
```

Open `http://localhost:3000/login` (use `localhost`, matching `-app-url`, so the
session cookie lands on the same origin). `NUXT_DEV_AUTH_PROXY` forwards
`/api/v1/auth/**` same-origin, as the Hosting rewrite does in dev/prd.

Live chat against a real hub (two WUI sockets, lobby exchange, persistence,
file round trip; skipped without `HUB_URL`):

```bash
HUB_URL=http://t1.localhost:58080 pnpm test:live
```

Two browser sessions: open `/lobby?as=HUM-1` and `/lobby?as=HUM-2` in two
windows (`as` must be a v:1 agent id; omit it and the hub assigns one).

Checkout (spec 006 T021w, `contracts/checkout-v1.md`): `/checkout` reads the
plan and rail, and `/checkout/success` polls until the checkout is paid, then
claims the root private key ONCE and shows it once, with copy and download.
`/checkout/claim#checkout=<id>&token=<t>` is the page the one email links to
(checkout-v1 1.2 §1.8). It reads the fragment, clears it from the address bar,
claims once and shows the key the same way. The key is never emailed.
`NUXT_DEV_AUTH_PROXY` also forwards `/api/v1/checkout/**` to the hub. The claim
token is kept in `sessionStorage` (`spool.checkout.claim`) and dropped after
the claim. The key is held only in the page's memory. A reload shows "already
claimed". The unit rules are in `tests/unit/checkout-client.test.mjs`.

Pages: `/` thread list, `/t/<task_id>` one thread oldest first. The mock
channel / DM pages remain for the later M3 slices (spec 005 §1, Planned).

<!-- last-edit: 2026-09-18T22:10:00Z -->
