# One WUI build for dev and prd (SPL-9773)

Part of [spec 206](spec.md), delivery throughput. Epic SPL-2398, issue
SPL-9773. **Proposal only — no code changed.**

## 1. Measurement (commit `e4f5047e31`, `VER=1.1.3`)

Built `csi-spl-wui` twice on `e4f5047e31` (`NUXT_PUBLIC_USE_MOCK=0`,
`NUXT_PUBLIC_DEFAULT_LOCALE=en`, `NUXT_PUBLIC_APP_VERSION=1.1.3`,
`NUXT_PUBLIC_BUILD_COMMIT=e4f5047e3158a482efcc7f1de3b5a1d933b3f586`), once with
`dev` cnf settings and once with `prd` cnf settings (`n = 1` each):

| env | `NUXT_PUBLIC_SITE_URL` | `NUXT_PUBLIC_AUTH_BASE` | `NUXT_PUBLIC_SEO_INDEX` | local wall time | Nuxt generate (prerender) | wf 30 `52127057609` (`n=1`) |
|---|---|---|---|---|---|---|
| `dev` | `https://dev.spool-hub.ai` | `https://dev.api.spool-hub.ai` | `0` | 96 s | 73 s (45.8 s, 835 routes) | 205 s |
| `prd` | `https://spool-hub.ai` | `https://api.spool-hub.ai` | `1` | 104 s | 77 s (48.3 s, 835 routes) | 207 s |

### File-by-file comparison (`dev`: 2,522 files; `prd`: 2,523 files)

- **1,683 files are byte-identical**: all CSS, all images/icons, all 638
  `blog-md` fragments, all `help-md` files, `pub-cal/events.json`,
  `docs-public/`, all i18n locale chunks, and every JS chunk except the 1
  entry chunk.
- **Only 2 env inputs** produce real differences (`NUXT_PUBLIC_USE_MOCK=0`,
  `NUXT_PUBLIC_DEFAULT_LOCALE=en`, and `NUXT_PUBLIC_APP_VERSION` are identical
  for a given commit): `NUXT_PUBLIC_AUTH_BASE` and the pair
  `NUXT_PUBLIC_SITE_URL` + `NUXT_PUBLIC_SEO_INDEX`.

| file(s) | count | what differs (`dev` vs `prd`) | why |
|---|---|---|---|
| `sitemap.xml` | 1 (`prd` only) | absent in `dev`; generated in `prd` with `https://spool-hub.ai/...` | `NUXT_PUBLIC_SEO_INDEX=1` |
| `robots.txt` | 1 | `dev`: `Disallow: /` only; `prd`: `Allow:` rules + `Sitemap: https://spool-hub.ai/sitemap.xml` | `NUXT_PUBLIC_SEO_INDEX` + `SITE_URL` |
| `_nuxt/<entry>.js` | 1 (`tXs1nFDB.js` vs `D0Fh8tE3.js`) | 2 occurrences of `authBase`: `<link rel="preconnect">` and `buildEarlySessionScript` (`var u="<authBase>/api/v1/auth/session?..."`) | `NUXT_PUBLIC_AUTH_BASE` |
| `*.html` | 835 | `window.__NUXT__.config.public` (`authBase`, `siteUrl`, `seoIndex`), `preconnect` href, inline `buildEarlySessionScript`, `<meta name="robots">` (`noindex, nofollow` on all 835 in `dev`; `index, follow` on 814 public pages + `noindex, nofollow` on 21 non-public pages in `prd`), `canonical`/`hreflang`/`og:url`/JSON-LD, `/login` header host text (19 locales), blog share links (including Viber/X character-budget truncation because `dev.` is 4 chars longer), plus build-stamp noise (`entry` hash, `buildAt`, `__NUXT_DATA__` epoch ms) | `NUXT_PUBLIC_AUTH_BASE`, `NUXT_PUBLIC_SITE_URL`, `NUXT_PUBLIC_SEO_INDEX` |
| `_nuxt/builds/*` | 2 (`latest.json`, `meta/<uuid>.json`) | build UUID and timestamp | per-build metadata |

`config.json` and `build.json` are already written per env after `nuxt generate`
by `_deploy_wui_stamp` (and wf 30), and `firebase.json` is already rendered
per env after `nuxt generate` by `render-wui-firebase-json.sh`.

## 2. What one build saves

- **Machine minutes saved**: **~205 s (~3.4 min)** of `ubuntu-latest` runner
  time per wf 30 deploy (eliminating the second `nuxt generate`), or
  **~96–104 s (~1.6–1.7 min)** on a local box.
- **Waiting time (wall-clock) saved**: **0 s** on the critical path today,
  because `dev` and `prd` run side by side in wf 30's `deploy` matrix
  (`fail-fast: false`, no `max-parallel`). Moving `nuxt generate` into a
  single upstream `build` job adds artifact upload/download of ~2,523 files
  plus job startup overhead (~20–40 s).

## 3. Smallest safe way and its risk

### Build once with `prd` settings, stamp `dev` only

1. **One `build` job** runs `nuxt generate` once with **`prd` settings**
   (`NUXT_PUBLIC_USE_MOCK=0`, `NUXT_PUBLIC_SEO_INDEX=1`,
   `NUXT_PUBLIC_SITE_URL=https://spool-hub.ai`,
   `NUXT_PUBLIC_AUTH_BASE=https://api.spool-hub.ai`) and the minted
   `v<X.Y.Z>` version.
2. **`prd` deploys the build output untouched**, adding only `prd`'s
   `config.json`, `build.json`, and `firebase.json`.
   - **Risk to `prd` and SEO**: **none.** No `dev` address, `noindex`, or
     `dev`-truncated share link can ever reach `prd`; search engines see only
     `https://spool-hub.ai` in `sitemap.xml`, `robots.txt`, `canonical`,
     `hreflang`, `og:url`, and JSON-LD.
3. **`dev` takes the same build output** and applies a small post-build stamp
   before `render-wui-firebase-json.sh`:
   - Overwrite `robots.txt` with `User-agent: *\nDisallow: /` and delete
     `sitemap.xml`.
   - Rewrite `<meta name="robots" content="index, follow">` to
     `content="noindex, nofollow"` in the 814 public HTML files (plus
     `render-wui-firebase-json.sh` already sets `X-Robots-Tag: noindex, nofollow`
     on `dev`).
   - Stamp `https://api.spool-hub.ai` -> `https://dev.api.spool-hub.ai` in the
     1 entry JS chunk and 835 HTML files (`preconnect` + `buildEarlySessionScript`)
     so `dev` never sends its initial `/api/v1/auth/session` probe to `prd`'s
     API before `config.json` loads. (Keeping the entry chunk filename is safe
     because `dev.spool-hub.ai` and `spool-hub.ai` are distinct origins.)
   - Write `dev`'s `config.json` (which already overrides `apiBase`, `authBase`,
     `siteUrl`, `envName`, etc. at runtime), `build.json`, and `firebase.json`.

### Why not build with `dev` settings and stamp `prd`?

Building with `dev` settings and stamping `prd` is unsafe: `sitemap.xml` is
not generated when `SEO_INDEX=0`, 814 HTML files carry `noindex, nofollow`,
and blog share links (e.g. Viber) truncate 4 characters earlier under
`dev.spool-hub.ai` — any missed string replacement would leak a `dev` address
into `prd`.

## 4. Open decision for the holder

Because `dev` and `prd` already run in parallel in wf 30, one build saves
**~3.4 runner-minutes per deploy** and **0 s of wall-clock waiting time**
(while adding artifact transfer + the `dev` stamp). Decide whether to
proceed with the `prd`-first single build + `dev` stamp or keep the two
parallel matrix legs in wf 30.
