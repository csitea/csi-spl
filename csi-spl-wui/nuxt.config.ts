// https://nuxt.com/docs/api/configuration/nuxt-config
//
// Shape follows the donor WUI: srcDir 'src/', '@' alias, CSP and
// security headers as routeRules, long-lived vendor chunks, @nuxtjs/i18n.
// The spool keeps its own runtimeConfig (tenant host template, mock mode,
// lobby task id) and the lde auth devProxy (spec 010).
import { readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"
import type { Rollup } from "vite"
import type { NuxtPage } from "@nuxt/schema"
import { addTemplate, addTypeTemplate, addVitePlugin } from "@nuxt/kit"
import { buildRootLocaleRedirectScript } from "./src/utils/rootLocaleRedirect.mjs"
import { buildEarlySessionScript } from "./src/utils/early-session-script.mjs"
import { buildEarlyConfigScript } from "./src/utils/runtime-config.mjs"
import { buildEarlyThemeScript } from "./src/utils/theme.mjs"
import { buildSignedOutRedirectScript } from "./src/utils/signed-out-redirect-script.mjs"
import { buildStaleLoginHideScript } from "./src/utils/stale-login-hide-script.mjs"
import { expandLocaleRoutes, isLocaleRouteCopy } from "./src/utils/locale-routes.mjs"
import { STATIC_PUBLIC_PAGES, buildRobotsTxt, buildSitemapXml, injectPublicHead, isPublicSeoPath, publicPageHead, robotsContent, sitemapEntries } from "./src/utils/public-seo.mjs"
import { plainStatics, writeSplitCatalogues } from "./src/node/i18n/split-catalogue.mjs"
import { llmsBlocks } from "./src/node/landing/llms-blocks.mjs"
import { writePublicCalendar } from "./src/node/pubcal/public-calendar-data.mjs"
import { blogExtraLocales } from "./src/node/blog/sync-blog.mjs"
import { appFrameGroups } from "./src/node/chunks/app-frame-groups.mjs"
import { addHelpArticle, helpArticleHtml } from "./src/node/help/help-document"
import { helpPageListed } from "./src/utils/rail-order"
import { prerenderHeapProbeModule } from "./src/node/heap/prerender-heap-probe.mjs"
import { testBuildWritesBlog, testPagesOnly } from "./src/node/test/test-build-pages.mjs"
import { oneEntryCssPlugin } from "./src/node/css/one-entry-css.mjs"
import {
  addFirstScreenHints, deferDocumentPrefetch, firstScreenChunkGraph, firstScreenFiles, firstScreenPageLayout,
  firstScreenRoutePage,
} from "./src/utils/first-screen-hints.mjs"

// ── Environment detection ─────────────────────────────────────────────────
// nuxt.config.ts is loaded by jiti BEFORE Nuxt injects `import.meta.dev`, so
// NODE_ENV (set by the Nuxt CLI: `nuxt dev` -> development, `nuxt generate`
// -> production) is the only reliable signal at this scope.
const isDev = process.env.NODE_ENV !== "production"

// Single source of truth is csi-spl-wui/.version (bare semver). CI may topic
// NUXT_PUBLIC_APP_VERSION=v<version>; lde falls back to the file so the stamp
// is never invented. Shape: vMAJOR.MINOR.PATCH.
function wuiAppVersion(): string {
  const fromEnv = (process.env.NUXT_PUBLIC_APP_VERSION || process.env.APP_VERSION || "").trim()
  if (fromEnv) return fromEnv.startsWith("v") ? fromEnv : ("v" + fromEnv)
  try {
    const raw = readFileSync(
      join(dirname(fileURLToPath(import.meta.url)), ".version"),
      "utf8",
    ).trim()
    if (/^[0-9]+\.[0-9]+\.[0-9]+$/.test(raw)) return "v" + raw
  } catch {
    /* missing marker */
  }
  return "v0.1.0-dev"
}

// "1" = the in-browser mock tenant (lde default), "0" = a real hub.
function wuiUseMock(): string {
  return process.env.NUXT_PUBLIC_USE_MOCK === undefined ? (isDev ? "1" : "0") : process.env.NUXT_PUBLIC_USE_MOCK
}

// dev / prd: the api host (https://api.<fqdn>); the hub resolves the tenant
// from identity (specs/026, internal/hub/resolve.go). lde / legacy: a template
// whose {tenant} is replaced at runtime (src/utils/tenant.mjs apiBaseFor).
// Spec 072 A3: a deployed page takes it from the served /config.json
// (src/utils/runtime-config.mjs), so this is only the lde default. A
// production build with none set bakes "" (never localhost): the page's own
// origin, unless its config.json names one.
const apiBase = (process.env.NUXT_PUBLIC_API_BASE || (isDev ? "http://{tenant}.localhost:58080" : "")).replace(/\/+$/, "")

/**
 * The hub origin as a CSP source: `{tenant}` becomes `*`, so
 * `https://{tenant}.<fqdn>` admits every tenant host and nothing else.
 * Returns [http(s) source, ws(s) source], or [] for a relative/empty base.
 */
function hubCspSources(base: string): string[] {
  const m = /^(https?):\/\/([^/]+)/i.exec(base)
  if (!m) return []
  const host = m[2].replace("{tenant}", "*")
  const ws = m[1].toLowerCase() === "https" ? "wss" : "ws"
  return [`${m[1].toLowerCase()}://${host}`, `${ws}://${host}`]
}
// The hub's API origin for /api/v1/auth/** (spec 010 auth-v1 §1): the WUI host
// is not the hub host in any deployed env, so sign-in, the session probe and
// the native forms go there cross-origin with credentials. "" = same-origin
// (lde: the devProxy below). A build sets it per env, e.g. https://api.<domain>.
const authBase = (process.env.NUXT_PUBLIC_AUTH_BASE || "").replace(/\/+$/, "")
const HUB_SOURCES = [...new Set([...hubCspSources(apiBase), ...hubCspSources(authBase)])].join(" ")

/**
 * The store host of a Qto doc's signed media URLs (spec 190 C9, row W2): the
 * browser reads a doc's video, audio and pictures straight from the bucket
 * with a 5-minute signed URL, so media-src and img-src name its host. In a
 * deployed env the Hosting render takes it from cnf env.hub.media.signed_url_host;
 * `nuxt preview` from MEDIA_SIGNED_URL_HOST. A bare host only, served over
 * https; "" = none.
 */
function mediaCspSource(host: string): string {
  const h = host.trim().toLowerCase()
  return /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/.test(h) ? `https://${h}` : ""
}
const MEDIA_SOURCES = mediaCspSource(process.env.MEDIA_SIGNED_URL_HOST || "")

// ── The lobby task id ─────────────────────────────────────────────────────
// wui-live-ws.md §LOBBY_TASK_ID: defined ONCE, in cnf (env.hub.env.
// SPOOL_HUB_LOBBY_TASK_ID); the hub publishes it in `welcome`. A deployed page
// reads it from /config.json (spec 072 A3: the deploy writes it from cnf, so
// /lobby can read a row before the socket has said welcome); the build no
// longer reads our cnf path (research 06 W8). NUXT_PUBLIC_LOBBY_TASK_ID is the
// lde default, and welcome still wins at runtime.
function lobbyTaskIdDefault(): string {
  return (process.env.NUXT_PUBLIC_LOBBY_TASK_ID || "").trim()
}

// ── Preconnect to the hub ─────────────────────────────────────────────────
// Every screen's first read is a credentialed cross-origin call to the API
// host, and it only starts once the app code has run. A preconnect in the
// document opens that connection (DNS + TCP + TLS, three round trips) while
// the JS downloads. `use-credentials` matches the fetches' credentials mode,
// so the warmed connection is the one they use. Absolute https bases only
// (lde's `{tenant}` template and same-origin "" have nothing to warm).
function preconnectLinks(bases: string[]) {
  const origins = new Set<string>()
  for (const b of bases) {
    const m = /^(https:\/\/[^/{}]+)/i.exec(b)
    if (m) origins.add(m[1].toLowerCase())
  }
  return [...origins].map((href) => ({ rel: "preconnect" as const, href, crossorigin: "use-credentials" as const }))
}

// ── Content-Security-Policy ───────────────────────────────────────────────
// These strings apply only when Nitro is the runtime (lde / preview). The WUI
// ships via `nuxt generate` to Firebase Hosting, so in every deployed env the
// authoritative CSP comes from firebase.json's hosting.headers, rendered by
// csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh. KEEP BOTH IN SYNC:
// the prod list below is that script's list with the hub origin taken from
// NUXT_PUBLIC_API_BASE instead of cnf.
//
// Both policies are written out in full rather than composed from a shared
// array: the question asked of a policy is "what does THIS env allow", which
// a literal answers and a .map() does not.
//
// connect-src is the one that matters: the viewer reads, and the live pane
// opens its WebSocket, on the tenant host (<tenant>.<fqdn>), never anywhere
// else. In every DEPLOYED env script-src / style-src carry no 'unsafe-inline'
// (spec 017 FR-SEC-005): the Hosting render hashes the inline <script> and
// <style> blocks of the generated bundle. CSP_PROD below is `nuxt preview`
// only and keeps 'unsafe-inline' — no render step runs there to hash.
// tests/unit/csp-policy.test.mjs pins every other directive to the render.
// The card step's vendor origins (cnf env.payment.wui_csp) exist only in the
// Hosting render: preview has no card rail, so frame-src stays 'self' here.
//
// lde additions over CSP_PROD, and ONLY these: Vite evaluates modules at
// runtime ('unsafe-eval') and runs its HMR client from a blob: Worker; ws:/wss:
// is the HMR socket; localhost/127.0.0.1 are the lde hub and auth-demo;
// frame-src data: is the `nuxt dev` error overlay, which renders the dev
// error/404 page inside a data: URL iframe (without it every lde 404 logs a
// CSP violation instead of showing the error); img-src and media-src take the
// lde hub too, because a Dir store's signed media URL is a hub path (spec 190
// row W2), and blob:, the mock tenant's stand-in for a signed URL.
const CSP_DEV = [
  "default-src 'self' blob:",
  "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:",
  "worker-src 'self' blob:",
  "frame-src 'self' data:",
  `img-src 'self' data: blob: http://localhost:* http://*.localhost:* http://127.0.0.1:* ${MEDIA_SOURCES}`.trim(),
  `media-src 'self' blob: http://localhost:* http://*.localhost:* http://127.0.0.1:* ${MEDIA_SOURCES}`.trim(),
  "style-src 'self' 'unsafe-inline'",
  "font-src 'self' data:",
  "base-uri 'self'",
  "form-action 'self'",
  "object-src 'none'",
  `connect-src 'self' ws: wss: http://localhost:* http://*.localhost:* http://127.0.0.1:* ${HUB_SOURCES}`.trim(),
  "frame-ancestors 'none'",
].join("; ")

const CSP_PROD = [
  "default-src 'self'",
  "script-src 'self' 'unsafe-inline'",
  "style-src 'self' 'unsafe-inline'",
  `img-src 'self' data: ${MEDIA_SOURCES}`.trim(),
  `media-src 'self' ${MEDIA_SOURCES}`.trim(),
  "font-src 'self' data:",
  `connect-src 'self' ${HUB_SOURCES}`.trim(),
  "frame-src 'self'",
  "frame-ancestors 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  "object-src 'none'",
].join("; ")

// ── Long-lived vendor chunks ──────────────────────────────────────────────
// Split the framework out of the app chunks so a spool-only change does not
// invalidate the browser cache of code that changes only on a dependency
// bump.
const VENDOR_CHUNKS: Array<[string, RegExp]> = [
  // Vue core + Router + Pinia runtime. Changes only on a dependency bump.
  ["vendor-vue", /^(?:vue|vue-router|pinia|@vue\/(?:shared|reactivity|runtime-core|runtime-dom))$/],
  // Translation ENGINE only; locale messages keep their own lazy chunk.
  ["vendor-i18n", /^(?:vue-i18n|@intlify\/.+)$/],
]

// ── Circular-import guard (CLE-77804) ─────────────────────────────────────
// A circular import between two of OUR modules is how a code-split chunk gets
// a temporal-dead-zone crash in the minified build: the browser evaluates one
// chunk, reaches a top-level reference into a second chunk that has not run
// yet, and throws `ReferenceError: Cannot access 'X' before initialization`
// (surfaced to the error journal as source "vue"). Rollup sees these cycles at
// build time but only warns; make an app-source cycle FAIL the build so the
// class never reaches production again. node_modules-only cycles stay warnings
// (we do not own them).
function isAppModule(id: string): boolean {
  return !id.includes("node_modules") && (id.includes("/src/") || id.includes("/.nuxt/"))
}
const onwarnFailAppCycles: Rollup.WarningHandlerWithDefault = (warning, warn) => {
  if (warning.code === "CIRCULAR_DEPENDENCY") {
    const ids = (warning as { ids?: readonly string[], cycle?: readonly string[] }).ids
      ?? (warning as { cycle?: readonly string[] }).cycle
      ?? []
    if (ids.some(isAppModule)) {
      const where = ids.map((p) => p.replace(/.*\/(src|\.nuxt)\//, "$1/")).join(" -> ")
      throw new Error(`Circular import in app code (TDZ risk, CLE-77804): ${where}`)
    }
  }
  warn(warning)
}

/** A module only mock mode loads (src/utils/<name>-mock.mjs or mock-<name>.mjs). */
function isMockOnlyModule(src: string): boolean {
  return /(?:^|\/)utils\/(?:[^/]+-mock|mock-[^/]+)\.mjs$/.test(src)
}

/** Map a module id to its long-lived vendor chunk, or undefined to let Rollup decide. */
function vendorChunk(id: string): string | undefined {
  if (!id.includes("node_modules")) return undefined
  const tail = id.split("node_modules/").pop() || ""
  const seg = tail.split("/")
  const pkg = seg[0]?.startsWith("@") ? `${seg[0]}/${seg[1]}` : seg[0]
  for (const [chunk, re] of VENDOR_CHUNKS) {
    if (pkg && re.test(pkg)) return chunk
  }
  return undefined
}

// Rolldown tags a module "$initial" from the entry's static import graph
// BEFORE tree-shaking, so modules the entry reaches only through a barrel
// (#imports -> nuxt/dist/app/composables/index.js, components/index.js) and
// that only lazy pages use would land in the "app-initial" chunk: NuxtLink
// and useAsyncData, ~13 KB raw (SPL-5070). Left out, rolldown splits them
// like Rollup did under Nuxt 3; anything the entry really uses stays in it.
const BARREL_ONLY_INITIAL = /\/nuxt\/dist\/app\/(components\/nuxt-link|composables\/asyncData)\.js$/

// ── i18n locale set ───────────────────────────────────────────────────────
// Shared by the i18n module config and the root redirect script (app.head)
// so the two can never disagree on what ships. Default from cnf
// (env.i18n.default_locale -> NUXT_PUBLIC_DEFAULT_LOCALE). Owner 2026-09-19
// (spec 021 OQ-1): English; the fallback matches when the env is unset.
type SpoolLocaleCode =
  | "bg" | "fi" | "ru" | "en" | "sv" | "he" | "tr" | "mk" | "el"
  | "lt" | "et" | "lv" | "sr" | "ro" | "uk" | "sk" | "pl" | "es" | "nl"
const I18N_LOCALES = [
  { code: "bg", language: "bg-BG", name: "Български", file: "bg.json" },
  { code: "fi", language: "fi-FI", name: "Suomi", file: "fi.json" },
  { code: "ru", language: "ru-RU", name: "Русский", file: "ru.json" },
  { code: "en", language: "en-GB", name: "English", file: "en.json" },
  { code: "sv", language: "sv-SE", name: "Svenska", file: "sv.json" },
  { code: "he", language: "he-IL", name: "עברית", file: "he.json", dir: "rtl" as const },
  { code: "tr", language: "tr-TR", name: "Türkçe", file: "tr.json" },
  { code: "mk", language: "mk-MK", name: "Македонски", file: "mk.json" },
  { code: "el", language: "el-GR", name: "Ελληνικά", file: "el.json" },
  { code: "lt", language: "lt-LT", name: "Lietuvių", file: "lt.json" },
  { code: "et", language: "et-EE", name: "Eesti", file: "et.json" },
  { code: "lv", language: "lv-LV", name: "Latviešu", file: "lv.json" },
  { code: "sr", language: "sr-RS", name: "Srpski", file: "sr.json" },
  { code: "ro", language: "ro-RO", name: "Română", file: "ro.json" },
  { code: "uk", language: "uk-UA", name: "Українська", file: "uk.json" },
  { code: "sk", language: "sk-SK", name: "Slovenčina", file: "sk.json" },
  { code: "pl", language: "pl-PL", name: "Polski", file: "pl.json" },
  { code: "es", language: "es-ES", name: "Español", file: "es.json" },
  { code: "nl", language: "nl-NL", name: "Nederlands", file: "nl.json" },
]
const _envDefaultLocale = (process.env.NUXT_PUBLIC_DEFAULT_LOCALE || "en").trim()
if (!I18N_LOCALES.some((l) => l.code === _envDefaultLocale)) {
  throw new Error(`NUXT_PUBLIC_DEFAULT_LOCALE=${_envDefaultLocale} is not one of the shipped locales`)
}
const DEFAULT_LOCALE = _envDefaultLocale as SpoolLocaleCode

// ── Catalogue split (perf round 3, P3-06) ─────────────────────────────────
// A build ships each locale as two catalogues: the messages the first screen
// can show (core: the i18n module's locale file, loaded with the entry) and
// the rest (src/plugins/i18n-more.client.ts loads it before any other page or
// ?settings=, and when the browser is idle). i18n/locales/<code>.json stays
// the one source: src/node/i18n/split-catalogue.mjs writes the split copies
// to i18n/.split/ (git-ignored). lde (`nuxt dev`) loads whole catalogues,
// and so does a build with NUXT_I18N_SPLIT=0 (the A/B and rollback switch).
const I18N_SPLIT = !isDev && process.env.NUXT_I18N_SPLIT !== "0"
if (I18N_SPLIT) writeSplitCatalogues(I18N_LOCALES.map((l) => l.file))
const I18N_CATALOGUE_FILES = I18N_SPLIT
  ? I18N_LOCALES.map((l) => ({ code: l.code, file: `../.split/${l.file}` }))
  : I18N_LOCALES.map((l) => ({ code: l.code, file: l.file }))
// i18n/client-loaders.ts, second and uncached: it makes every locale
// "dynamic" for @nuxtjs/i18n 10.6, so the client loads the precompiled
// catalogues, never the raw /_i18n/.../messages.json (SPL-5070; that file says why)
const I18N_MODULE_LOCALES = I18N_LOCALES.map(({ file: _file, ...l }, i) => ({
  ...l,
  files: [I18N_CATALOGUE_FILES[i]!.file, { path: "../client-loaders.ts", cache: false }],
}))
/**
 * The client copy of #internal/i18n-options lists i18n/client-loaders.ts once
 * per locale: 19 loader rows in the entry chunk (+0.4 KB gzip) and one more
 * chunk request per locale load, for a loader that returns {} (SPL-5070).
 * The locale stays "dynamic" through the module's build-time defines, so the
 * client still takes its loaders without the rows; drop them there. The
 * server copy keeps them. A build that finds none fails: the file the rows
 * come from changed shape and this needs a look.
 */
const CLIENT_LOADER_ROW_RE = /,?\s*\{\s*key:\s*"locale_client_45loaders_46ts_[0-9a-f]+",\s*load:[^\n]*?,\s*cache:\s*false\s*\}/g
function i18nClientLoaderRowsModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  if (nuxt.options.dev) return
  addVitePlugin({
    name: "spool:i18n-client-loader-rows",
    enforce: "post",
    transform(code: string, id: string) {
      if (!id.split("?")[0]!.endsWith("i18n-options.mjs")) return null
      const out = code.replace(CLIENT_LOADER_ROW_RE, "")
      if (out === code) this.error("spool:i18n-client-loader-rows: no client-loaders.ts row in " + id)
      return { code: out, map: null }
    },
  }, { server: false })
}
const I18N_SPLIT_CORE = join(dirname(fileURLToPath(import.meta.url)), "i18n/.split/")
/**
 * Never hint the second catalogues as prefetch: a page needs one of the 19,
 * which the plugin fetches itself when the browser is idle. And ship the core
 * ones' static messages as plain strings, as the second ones are (P3-20,
 * plainStatics; src/plugins/0.i18n-plain-messages.ts registers
 * src/utils/i18n-plain-messages.mjs, which compiles them back).
 */
function i18nSplitModule(_options: unknown, nuxt: { hook: (name: "build:manifest", fn: (m: Record<string, { prefetch?: boolean }>) => void) => void }) {
  if (!I18N_SPLIT) return
  addVitePlugin({
    name: "spool:i18n-plain-statics",
    enforce: "post",
    transform(code: string, id: string) {
      const file = id.split("?")[0]
      return file.startsWith(I18N_SPLIT_CORE) && file.endsWith(".json") ? { code: plainStatics(code), map: null } : null
    },
  })
  nuxt.hook("build:manifest", (manifest) => {
    for (const [src, chunk] of Object.entries(manifest)) {
      if (src.includes("i18n/.split/more/")) chunk.prefetch = false
    }
  })
}
// Locale preference cookie (strictly necessary). Written by
// src/plugins/locale-cookie.client.ts, read by the root redirect script.
const LOCALE_COOKIE = "i18n_redirected"
// Pages prerendered per locale (the rest is the 200.html SPA fallback).
// /login and /public-calendar are public (spec 116 T7): own head, in sitemap.xml
const PRERENDER_PAGES = ["/", "/login", "/public-calendar"]

// ── The blog (spec 111 T003) ──────────────────────────────────────────────
// /blog, /blog/page/<n> and /blog/<id>, in every locale, prerendered from the
// copy sync-blog.mjs writes before `nuxt generate` (pnpm run generate). A
// locale without its copy of a post still gets the page: the en text with
// lang="en" (pages/blog/[...slug].vue). No copy (lde, typecheck) = /blog only.
const BLOG_PAGE_SIZE = 20
type BlogIndex = { locales?: Record<string, Array<{ id: string, date?: string, published?: string }>> }
function blogIndex(): BlogIndex | null {
  try {
    return JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), "src/public/blog-md/index.json"), "utf8"))
  } catch {
    return null /* no copy yet */
  }
}
function blogPages(): string[] {
  const ids = (blogIndex()?.locales?.en || []).map((e) => e.id)
  const pages = Math.max(1, Math.ceil(ids.length / BLOG_PAGE_SIZE))
  return ["/blog", ...Array.from({ length: pages - 1 }, (_, i) => `/blog/page/${i + 2}`), ...ids.map((id) => `/blog/${id}`)]
}
// Blog-only locales (cnf env.blog.extra_locales, owner poll 6bace52f B: German):
// /<code>/blog/** pages with the default locale's chrome and no UI catalogue.
// One route record each (blogDocumentsModule), a name with no `___<locale>`
// suffix, so the router makes no locale copies of it; pages/blog.vue reads
// the post language from the path.
const BLOG_EXTRA_LOCALES: string[] = blogExtraLocales()
/** A blog route or document, in any locale (`/blog`, `/fi/blog/<id>`, `/blog/index.html`). */
const BLOG_ROUTE_RE = /^\/(?:[a-z]{2,3}\/)?blog(?:\/|\.html$|$)/

// ── Locale route copies at runtime (CLE-77925) ───────────────────────────
// i18n writes every page once per locale into the generated routes module
// (589 records: 78 KB raw / 2.5 KB gzip of initial JS, all parsed on every
// first load). This module is listed after @nuxtjs/i18n, so its pages:resolved
// hook runs after i18n localized the pages; it keeps the default-locale
// records only, and
// src/app/router.options.ts rebuilds the rest when the router is made. The
// build FAILS unless expandLocaleRoutes(kept) is exactly what i18n made, so
// an i18n upgrade or a custom localized path cannot silently drop a route.
const LOCALE_CODES = I18N_LOCALES.map((l) => l.code)
function routeShape(p: NuxtPage): unknown {
  return {
    name: p.name, path: p.path, file: p.file, alias: p.alias, redirect: p.redirect, mode: p.mode,
    meta: p.meta ? JSON.stringify(p.meta) : undefined,
    children: (p.children || []).map(routeShape),
  }
}
function localeRouteCopiesModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  const body = `export const localeCodes = ${JSON.stringify(LOCALE_CODES)}\nexport const defaultLocale = ${JSON.stringify(DEFAULT_LOCALE)}\n`
  addTemplate({ filename: "locale-route-codes.mjs", getContents: () => body })
  addTypeTemplate({
    filename: "types/locale-route-codes.d.ts",
    getContents: () => `declare module "#build/locale-route-codes.mjs" {\n  export const localeCodes: string[]\n  export const defaultLocale: string\n}\n`,
  })
  // i18n localizes in pages:resolved on nuxt 4 (scanPageMeta "after-resolve"),
  // a hook it adds in its own modules:done: hook ours there too, so it runs after.
  nuxt.hook("modules:done", () => void nuxt.hook("pages:resolved", (pages) => {
    const kept = pages.filter((p) => !isLocaleRouteCopy(p, LOCALE_CODES, DEFAULT_LOCALE))
    if (kept.length === pages.length) {
      throw new Error("locale route copies (CLE-77925): i18n made no locale copies; is the module order still i18n first?")
    }
    const want = JSON.stringify(pages.map(routeShape))
    const got = JSON.stringify(expandLocaleRoutes(kept, LOCALE_CODES, DEFAULT_LOCALE).map(routeShape))
    if (want !== got) {
      throw new Error("locale route copies (CLE-77925): expandLocaleRoutes does not rebuild i18n's routes; fix src/utils/locale-routes.mjs")
    }
    pages.length = 0
    pages.push(...kept)
  }))
}

// The app.head scripts a blog document must not run: the signed-out redirect,
// the session probe and the /config.json fetch, built as app.head builds them.
const BLOG_STRIPPED_SCRIPTS: string[] = wuiUseMock() === "0"
  ? [
      buildSignedOutRedirectScript({ locales: I18N_LOCALES.map((l) => l.code), defaultLocale: DEFAULT_LOCALE }),
      buildEarlySessionScript({ authBase }),
      buildEarlyConfigScript(),
    ]
  : []

// ── The blog's documents are public (spec 111 3.1, T003) ────────────────
// A /blog/** document makes no API call: prerender:generate takes out
// BLOG_STRIPPED_SCRIPTS and the hub preconnects. Then it checks: a blog
// document still naming the auth path or config.json fails the whole
// generate (a throw inside the hook only drops that one document, so
// collect). Its robots meta is the page's own, checked by publicSeoModule.
const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
function blogDocumentsModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  const scripts = BLOG_STRIPPED_SCRIPTS.map((body) => new RegExp(`<script\\b[^>]*>${escapeRe(body)}</script>`, "g"))
  const failed: string[] = []
  // ONE record for /blog, /blog/page/<n> and /blog/<id>, its path set here
  // (after localeRouteCopiesModule kept the default-locale records; the
  // router derives the /<lang> copies from it) rather than in the page's
  // definePageMeta, whose meta object ships in the initial JS.
  nuxt.hook("modules:done", () => void nuxt.hook("pages:resolved", (pages) => {
    const blog = pages.find((p) => p.path === "/blog" && (p.file || "").endsWith("/pages/blog.vue"))
    if (!blog) throw new Error("blog (spec 111 T003): no /blog record for pages/blog.vue")
    blog.path = "/blog/:slug(.*)*"
    for (const code of BLOG_EXTRA_LOCALES) pages.push({ ...blog, name: `blog-${code}`, path: `/${code}/blog/:slug(.*)*` })
  }))
  nuxt.hook("nitro:init", (nitro) => {
    nitro.hooks.hook("prerender:generate", (route) => {
      if (!BLOG_ROUTE_RE.test(route.route) || typeof route.contents !== "string" || !(route.fileName || "").endsWith(".html")) return
      let html = route.contents
      for (const re of scripts) html = html.replace(re, "")
      html = html.replace(/<link\b[^>]*\brel="preconnect"[^>]*>/g, "")
      const bad = [
        /\/api\/v1\/auth\//.test(html) && "the auth path",
        /config\.json/.test(html) && "config.json",
      ].filter(Boolean)
      if (bad.length) failed.push(`${route.route}: still holds ${bad.join(", ")}`)
      route.contents = html
    })
    nitro.hooks.hook("prerender:done", () => {
      if (failed.length) throw new Error(`blog documents (spec 111 T003) are not public-clean, ${failed.length}:\n${failed.join("\n")}`)
    })
  })
}

// ── The public calendar's data (HUM-10 t1 ef57739c) ──────────────────────
// /public-calendar reads one static file, src/public/pub-cal/events.json,
// written here from the release tags and the blog copy (sync-blog.mjs runs
// before `nuxt generate`), never from a tenant API. The mock bundle shows the
// mock tenant's releases (a CI clone is shallow and has no tags).
function publicCalendarModule() {
  const n = writePublicCalendar({ mock: wuiUseMock() === "1" })
  console.info(`public calendar: ${n} events`)
}

// ── The landing page's section for AI bots (spec 116 section 9) ─────────
// src/public/llms.txt is the one source: served as it is at /llms.txt, and
// parsed here for components/LoginForBots.vue, so the two cannot differ.
function llmsSectionModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  const file = join(nuxt.options.rootDir, "src/public/llms.txt")
  addTemplate({ filename: "llms-blocks.mjs", getContents: () => `export const blocks = ${JSON.stringify(llmsBlocks(readFileSync(file, "utf8")))}\n` })
}

// ── The public pages search engines index (spec 116 T7) ────────────────
// /login, /public-calendar, /help/** and /blog/** (public-seo.mjs) are `index,
// follow` with an apex canonical on an indexable build: cnf
// env.wui.seo_index (prd) -> NUXT_PUBLIC_SEO_INDEX=1 (wf 30). Every other
// document stays noindex, and on any other build every document does. The
// help pages prerender in the default locale (their text is one language;
// the /<lang>/help copies canonicalise there). prerender:done fails the
// generate on a document that breaks that, then writes robots.txt and, when
// indexable, sitemap.xml from the same routes (dev: Disallow: /, no sitemap).
// The served X-Robots-Tag is render-wui-firebase-json.sh's, from the same cnf.
const SEO_INDEX = process.env.NUXT_PUBLIC_SEO_INDEX === "1"
const SITE_URL = (process.env.NUXT_PUBLIC_SITE_URL || "").replace(/\/+$/, "")
if (SEO_INDEX && !/^https:\/\/[^/]+$/.test(SITE_URL)) {
  throw new Error("NUXT_PUBLIC_SEO_INDEX=1 needs NUXT_PUBLIC_SITE_URL = the apex https://<fqdn> (canonical, hreflang, sitemap)")
}
const HELP_MD = join(dirname(fileURLToPath(import.meta.url)), "src/public/help-md")
function helpPages(): Array<{ slug: string, title: string }> {
  try {
    const list = JSON.parse(readFileSync(join(HELP_MD, "pages.json"), "utf8"))
    return (list?.pages || []).map((p: { slug?: string, title?: string }) => ({ slug: String(p?.slug || ""), title: String(p?.title || "") }))
      .filter((p: { slug: string }) => /^[a-z0-9][a-z0-9-]*$/.test(p.slug))
  } catch {
    return []
  }
}
const helpSlugs = () => helpPages().map((p) => p.slug)

// ── The help text in the document (SPL-10421) ──────────────────────────
// /help/** holds its article without JavaScript (src/node/help/help-document.ts).
// No help-md copy = the app's empty frame, as before; a listed page with no
// text fails the generate. The api host is the auth base's: the build bakes
// no api base (spec 072 A3), and both are the one api host (specs/026).
function helpArticlesModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  const failed: string[] = []
  const site = {
    apiBase: apiBase || authBase, siteUrl: SITE_URL,
    repoWebUrl: process.env.NUXT_PUBLIC_REPO_WEB_URL || "", repoHelpPath: process.env.NUXT_PUBLIC_REPO_HELP_PATH || "",
  }
  nuxt.hook("nitro:init", (nitro) => {
    nitro.hooks.hook("prerender:generate", (route) => {
      const m = /^\/help(?:\/([a-z0-9-]+))?$/.exec(route.route)
      const pages = helpPages()
      if (!m || !pages.length || typeof route.contents !== "string") return
      try {
        const labels = JSON.parse(readFileSync(join(nuxt.options.rootDir, "i18n/locales", `${DEFAULT_LOCALE}.json`), "utf8")).help
        const md = readFileSync(join(HELP_MD, `${m[1] || "index"}.md`), "utf8")
        route.contents = addHelpArticle(route.contents, helpArticleHtml(m[1] || "", md, pages.filter((p) => helpPageListed(p.slug)), site, labels))
      } catch (e) {
        failed.push(`${route.route}: ${e}`)
      }
    })
    nitro.hooks.hook("prerender:done", () => {
      if (failed.length) throw new Error(`help articles (SPL-10421) failed for ${failed.length} documents:\n${failed.join("\n")}`)
    })
  })
}
// a /de/blog document is public too: strip a blog-only prefix like a locale's
const SEO_CODES = [...LOCALE_CODES, ...BLOG_EXTRA_LOCALES]
// Every blog page in every language; the test-only mock bundle
// (WUI_TEST_PAGES=1, SPL-9772) leaves out the posts no e2e file opens.
function blogRoutes(): string[] {
  const testOnly = testPagesOnly(process.env, wuiUseMock())
  const opts = { locales: blogIndex()?.locales || {}, defaultLocale: DEFAULT_LOCALE, blogOnly: BLOG_EXTRA_LOCALES }
  return blogPages().flatMap((p) => SEO_CODES
    .filter((code) => !testOnly || testBuildWritesBlog(p, code, opts))
    .map((code) => (code === DEFAULT_LOCALE ? p : `/${code}${p}`)))
}
function publicSeoModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  nuxt.hook("nitro:init", (nitro) => {
    const failed: string[] = []
    nitro.hooks.hook("prerender:generate", (route) => {
      const name = route.fileName || ""
      if (!name.endsWith(".html") || /^\/(200|404)\.html$/.test(name) || typeof route.contents !== "string") return
      // /help renders client-only (layouts/default.vue): its head is written here
      const seg = route.route.split("/")[1] || ""
      const own = publicPageHead({ path: route.route, locale: LOCALE_CODES.includes(seg) ? seg : DEFAULT_LOCALE, codes: LOCALE_CODES, defaultLocale: DEFAULT_LOCALE, siteUrl: SITE_URL })
      if (own) route.contents = injectPublicHead(route.contents, own, robotsContent(route.route, LOCALE_CODES, SEO_INDEX))
      const html = route.contents
      const pub = SEO_INDEX && isPublicSeoPath(route.route, SEO_CODES)
      const robots = html.match(/<meta\b[^>]*\bname="robots"[^>]*>/g) || []
      const want = pub ? 'content="index, follow"' : 'content="noindex, nofollow"'
      const bad = [
        robots.length !== 1 && `${robots.length} robots metas`,
        robots.length === 1 && !robots[0].includes(want) && `robots is not ${want}`,
        pub && !new RegExp(`<link\\b[^>]*\\brel="canonical"[^>]*\\bhref="${escapeRe(SITE_URL)}/`).test(html) && "no apex canonical",
        pub && !/<meta\b[^>]*\bproperty="og:title"/.test(html) && "no og:title",
        pub && !/<meta\b[^>]*\bname="description"/.test(html) && "no description",
      ].filter(Boolean)
      if (bad.length) failed.push(`${route.route}: ${bad.join(", ")}`)
    })
    nitro.hooks.hook("prerender:done", () => {
      if (failed.length) throw new Error(`public SEO (spec 116 T7) failed for ${failed.length} documents:\n${failed.join("\n")}`)
      const out = nitro.options.output.publicDir
      writeFileSync(join(out, "robots.txt"), buildRobotsTxt({ siteUrl: SITE_URL, codes: LOCALE_CODES, blogOnly: BLOG_EXTRA_LOCALES, defaultLocale: DEFAULT_LOCALE, indexOn: SEO_INDEX }))
      if (!SEO_INDEX) return
      const entries = sitemapEntries({
        codes: LOCALE_CODES, blogOnly: BLOG_EXTRA_LOCALES, defaultLocale: DEFAULT_LOCALE, help: helpSlugs(), pageSize: BLOG_PAGE_SIZE,
        pages: PRERENDER_PAGES.filter((p) => isPublicSeoPath(p, LOCALE_CODES)), staticPages: STATIC_PUBLIC_PAGES,
        blog: blogIndex(), today: new Date().toISOString().slice(0, 10),
      })
      writeFileSync(join(out, "sitemap.xml"), buildSitemapXml({ siteUrl: SITE_URL, defaultLocale: DEFAULT_LOCALE, entries }))
    })
  })
}

// ── First-screen hints (perf round 3 P3-01) ─────────────────────────────
// Each prerendered document modulepreloads the scripts and preloads the CSS
// its first screen runs before the rail (page + layout + locale catalogue and
// their static imports), straight from the client build's chunk graph, and
// stops prefetching those files. The rail no longer waits for ~6 import
// waves (src/utils/first-screen-hints.mjs). 200.html is not touched: it is
// every non-prerendered route, so it cannot know its page (and it is the
// document perf-budget's ci_initial_gzip_kb reads).
// the catalogue file i18n loads per locale (P3-06: the split first-screen one),
// read at config load: @nuxtjs/i18n later rewrites each locale's `file` in place
const LOCALE_FILES: Record<string, string> = Object.fromEntries(I18N_CATALOGUE_FILES.map((l) => [l.code, l.file]))
// Rolldown puts every module the entry reaches through a static import into
// the entry's chunk, used or not, BEFORE tree-shaking (Rollup decided after).
// @nuxtjs/i18n and @pinia/nuxt import from the "#app" barrel, which re-exports
// NuxtLink and useAsyncData, so both (~13 KB raw) moved into the first-screen
// JS under Nuxt 4 although only lazy pages use them (SPL-5070). Rewrite those
// imports to the file each name lives in, from the map Nuxt writes to
// imports.d.ts; a name the map lacks keeps the barrel.
const APP_BARREL_IMPORT = /import\s*\{([^}]*)\}\s*from\s*["']#app["'];?/g
const APP_BARREL_IMPORTERS = /\/node_modules\/(?:@nuxtjs\/i18n|@pinia\/nuxt)\/dist\/runtime\//
function directAppImportsModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  let where: Map<string, string> | null = null
  const sourceOf = () => {
    if (where) return where
    where = new Map()
    const dts = readFileSync(join(nuxt.options.buildDir, "imports.d.ts"), "utf8")
    for (const m of dts.matchAll(/export \{([^}]*)\} from '(#app\/[^']+)'/g)) {
      for (const name of m[1]!.split(",").map((n) => n.trim()).filter(Boolean)) where.set(name, m[2]!)
    }
    return where
  }
  addVitePlugin({
    name: "spool:direct-app-imports",
    enforce: "pre",
    transform(code, id) {
      if (!APP_BARREL_IMPORTERS.test(id) || !code.includes("#app")) return null
      const map = sourceOf()
      const out = code.replace(APP_BARREL_IMPORT, (whole, list: string) => {
        const names = list.split(",").map((n) => n.trim()).filter(Boolean)
        if (!names.length || names.some((n) => !map.has(n))) return whole
        const byFile = new Map<string, string[]>()
        for (const n of names) byFile.set(map.get(n)!, [...(byFile.get(map.get(n)!) || []), n])
        return [...byFile].map(([file, ns]) => `import { ${ns.join(", ")} } from "${file}";`).join(" ")
      })
      return out === code ? null : { code: out, map: null }
    },
  })
}

// Nuxt 3 generated #build/error-component.mjs as defineAsyncComponent; Nuxt 4
// exports src/error.vue statically, so the error page (and what it imports)
// joined the entry chunk of every page (SPL-5070). Load it on demand again:
// it only renders after an error.
function asyncErrorComponentModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  let page = ""
  const wrapper = addTemplate({
    filename: "spool-error-component.mjs",
    getContents: () => `import { defineAsyncComponent } from "vue"\nexport default defineAsyncComponent(() => import(${JSON.stringify(page)}).then((r) => r.default || r))\n`,
  })
  nuxt.hook("app:resolve", (app) => {
    if (!app.errorComponent || app.errorComponent === wrapper.dst) return
    page = app.errorComponent
    app.errorComponent = wrapper.dst
  })
}

function firstScreenHintsModule(_: unknown, nuxt: import("@nuxt/schema").Nuxt) {
  let graph: ReturnType<typeof firstScreenChunkGraph> | null = null
  let pages: NuxtPage[] = []
  nuxt.hook("modules:done", () => void nuxt.hook("pages:resolved", (resolved) => {
    pages = resolved.filter((p) => !isLocaleRouteCopy(p, LOCALE_CODES, DEFAULT_LOCALE))
  }))
  addVitePlugin({
    name: "spool:first-screen-graph",
    apply: "build",
    generateBundle(_opts, bundle) {
      graph = firstScreenChunkGraph(bundle)
    },
  }, { server: false })
  nuxt.hook("nitro:init", (nitro) => {
    // Rollup's fileName already carries the assets dir ("_nuxt/x.js")
    const base = nuxt.options.app.baseURL.replace(/\/*$/, "/")
    const homePage = join(nuxt.options.srcDir, "pages", "index.vue")
    const failed: string[] = []
    nitro.hooks.hook("prerender:generate", (route) => {
      const name = route.fileName || ""
      if (!name.endsWith(".html") || typeof route.contents !== "string") return
      // p20-07: 200.html, the shell every route that is not prerendered boots
      // from, cannot know its page (no first-screen hints), but it holds its
      // app prefetch until the app is ready, as the sign-in screen does
      if (name === "/200.html") route.contents = deferDocumentPrefetch(route.contents).html
      if (/^\/(200|404)\.html$/.test(name)) return
      // the blog is a read-only page with no app frame (blogDocumentsModule)
      if (BLOG_ROUTE_RE.test(route.route)) return
      const hit = firstScreenRoutePage(route.route, pages, LOCALE_CODES, DEFAULT_LOCALE)
      if (!graph || !hit || !hit.file) {
        failed.push(`${route.route}: no ${graph ? "page" : "client chunk graph"}`)
        return
      }
      const layout = firstScreenPageLayout(readFileSync(hit.file, "utf8"))
      // `layout: false` (/public-calendar) runs no layout: no layout chunk to preload
      const roots = [
        hit.file,
        ...(layout ? [join(nuxt.options.srcDir, "layouts", `${layout}.vue`)] : []),
        join(nuxt.options.rootDir, "i18n", "locales", LOCALE_FILES[hit.locale]),
      ]
      const files = firstScreenFiles(graph, roots)
      if (files.scripts.length < roots.length) {
        failed.push(`${route.route}: roots ${roots.join(" ")} map to ${files.scripts.length} chunks`)
        return
      }
      route.contents = addFirstScreenHints(route.contents, files, base).html
      // P3-04: a signed-out screen holds its app prefetch until it is ready
      // (plugins/prefetch-on-ready.client.ts puts the links back); p20-07:
      // so does the signed-in home (index.html, in every locale)
      if (layout === "login" || hit.file === homePage) route.contents = deferDocumentPrefetch(route.contents).html
    })
    // A throw inside prerender:generate only drops that document (and nitro
    // still exits 0), so collect and fail the whole generate here instead.
    nitro.hooks.hook("prerender:done", () => {
      if (failed.length) throw new Error(`first-screen hints (P3-01) failed for ${failed.length} documents:\n${failed.join("\n")}`)
    })
  })
}

// ── Entities in the browser (perf round 3 P3-19) ─────────────────────────
// markdown-it decodes named entities through the browser's own parser, not
// the 21 KB `entities` table (utils/entities-browser.mjs). Client build only:
// node (unit tests, prerender) keeps the real package.
const ENTITIES_BROWSER = fileURLToPath(new URL("./src/utils/entities-browser.mjs", import.meta.url))
function entitiesBrowserModule() {
  addVitePlugin({
    name: "spool:entities-browser",
    enforce: "pre",
    resolveId(id) {
      return id === "entities" ? ENTITIES_BROWSER : null
    },
  }, { server: false })
}

// SPL-9682: a chunk kept from an earlier build never adds that build's main
// stylesheet to the page (src/node/css/one-entry-css.mjs). Client build only.
function oneEntryCssModule() {
  addVitePlugin(oneEntryCssPlugin(), { server: false })
}

export default defineNuxtConfig({
  srcDir: "src/",
  // SPL-5601: the workspace is this dir. Unpinned, nuxt asks pkg-types
  // findWorkspaceDir, which in a git worktree (`.git` is a file) falls back
  // to the FURTHEST lockfile above, so a stray one in a parent dir became the
  // workspace (its node_modules joined modulesDir, the build cache went
  // there). tests/unit/workspace-dir.test.mjs builds that case.
  workspaceDir: ".",
  // nuxt 4 moved two defaults: the public dir to <rootDir>/public (ours is
  // src/public, nuxt 3's <srcDir>/public; absolute, so both read it) and, with
  // a custom srcDir, the app dir to srcDir itself, which hid
  // src/app/router.options.ts (the locale route copies, CLE-77925).
  dir: { app: "app", public: fileURLToPath(new URL("./src/public", import.meta.url)) },
  compatibilityDate: "2026-09-18",
  devtools: { enabled: isDev },
  ssr: true,
  // the painted app-frame outline 200.html shows until the app
  // mounts (every non-prerendered route boots from 200.html); see the file.
  spaLoadingTemplate: "spa-loading-template.html",

  experimental: {
    // only pages/blog.vue and components/LoginFeatures.vue call
    // useAsyncData (no useFetch), so most prerendered routes' _payload.json
    // is `data: {}` - yet a client-side move to one (/, /login,
    // /channel/general) waited for that fetch before the page's own read
    // started: one more round trip per click (~150-300 ms on 4G).
    // Off = the payload is inlined in the prerendered document.
    payloadExtraction: false,
    // No .server/.island component exists. Nuxt 4's default "auto" is truthy,
    // so it registers the island-link-navigation client plugin anyway, and
    // that plugin pulls NuxtLink into the entry chunk (SPL-5070).
    componentIslands: false,
    // The app never calls useCookie (only @nuxtjs/i18n detection does, and it
    // does not need cookie-change events). Nuxt 4 defaults this on, which
    // ships a CookieStore listener in the first-screen JS (SPL-5070).
    cookieStore: false,
  },

  typescript: {
    strict: true,
    typeCheck: false,
    shim: false,
  },

  alias: {
    "@": fileURLToPath(new URL("./src", import.meta.url)),
  },

  css: ["@/assets/css/main.css", "@/assets/css/tap-anim.css"],

  modules: ["@nuxtjs/i18n", "@pinia/nuxt", localeRouteCopiesModule, i18nClientLoaderRowsModule, i18nSplitModule, firstScreenHintsModule, entitiesBrowserModule, oneEntryCssModule, blogDocumentsModule, publicCalendarModule, llmsSectionModule, publicSeoModule, helpArticlesModule, asyncErrorComponentModule, directAppImportsModule, prerenderHeapProbeModule],

  hooks: {
    // Nuxt hints EVERY lazy chunk as <link rel="prefetch">, and Chrome fetches
    // them all before the left rail shows. Keep that (CLE-77933, 94f46ac6): 89
    // of the 101 are chunks the first screen's import waterfall needs anyway,
    // and without the hints the rail came later. But never hint a mock-only
    // module (utils/*-mock.mjs, mock-*.mjs): a live build never loads one, so
    // its prefetch is pure waste (5 requests, 12.5 KB of prd's cold first
    // load, do_spl_wui_perf_first_load_net). Mock mode loads it on first use.
    // Nor the Graphviz worker of a Qto diagram (SPL-7596 R7 W4): 490 KB gzip
    // of WASM that only a doc with a ```dot block starts; the home page's
    // MarkdownBlock reaches it through DotDiagram, so Nuxt would hint it.
    "build:manifest"(manifest) {
      for (const [src, chunk] of Object.entries(manifest)) {
        if (isMockOnlyModule(src)) chunk.prefetch = false
      }
      for (const [src, chunk] of Object.entries(manifest)) {
        if (/graphviz-worker/.test(src) || /graphviz-worker/.test(chunk.file ?? "")) chunk.prefetch = false
      }
    },
  },

  // Donor i18n, copied (spec 021): 19 locales, prefix_except_default, lazy
  // catalogues (always lazy in v10), browser detection done by the root redirect script
  // (cookie -> Accept-Language -> default) instead of the module, so the
  // prerendered `/` never hydrates with a mismatch.
  i18n: {
    // Absolute base for hreflang alternates; empty = relative links. The WUI
    // is noindex and serves many tenant hosts, so no base is pinned here.
    baseUrl: process.env.NUXT_PUBLIC_SITE_URL || "",
    strategy: "prefix_except_default",
    defaultLocale: DEFAULT_LOCALE,
    locales: I18N_MODULE_LOCALES,
    detectBrowserLanguage: false,
    // Runtime-only vue-i18n, no message compiler (CLE-35075): the catalogues
    // are JSON the build precompiles, so the ~5 KB gzip compiler never ran in
    // the browser. tests/unit/i18n-runtime-only.test.mjs refuses runtime messages.
    // @nuxtjs/i18n 10 always sets optimizeTranslationDirective: false and
    // dropped experimental.generatedLocaleFilePathFormat, so neither is set.
    bundle: { runtimeOnly: true, dropMessageCompiler: true },
    // @nuxtjs/i18n 10.6 defaults this on: the server build then takes each
    // catalogue as JSON.parse(<raw source>) and expects a message compiler,
    // which dropMessageCompiler removes, so every prerendered page printed
    // "Powered by {link}" and "{n} online" (SPL-5070). Off, the build
    // precompiles the server's catalogues as it does the client's.
    experimental: { optimizeMessageBundling: false },
  },

  runtimeConfig: {
    public: {
      apiBase,
      authBase,
      tenant: process.env.NUXT_PUBLIC_TENANT || (isDev ? "t1" : ""),
      // SPL-959 tenant hosts: the apex (https://<fqdn>) is `tenant` above and
      // every other tenant is https://<tenant>.<fqdn> (src/utils/tenant-host.mjs).
      // "1" = on; off (lde, and until cnf turns it on) keeps specs/026 as is.
      siteUrl: process.env.NUXT_PUBLIC_SITE_URL || "",
      // spec 116 T7: "1" = the public pages are indexable (cnf
      // env.wui.seo_index, prd only, via wf 30); a build value, never config.json
      seoIndex: SEO_INDEX ? "1" : "0",
      tenantHosts: process.env.NUXT_PUBLIC_TENANT_HOSTS || "0",
      // spec 066: the real-user timing collector, cnf env.perf via wf30.
      // "1" = on; off (lde, and until cnf turns it on) collects nothing.
      // perfSampleRate is the share of sessions that collect (0..1).
      perfRum: process.env.NUXT_PUBLIC_PERF_RUM || "0",
      perfSampleRate: process.env.NUXT_PUBLIC_PERF_SAMPLE_RATE || "1",
      // #lobby is a well-known task_id (003 wui-live-ws.md / cnf LOBBY_TASK_ID);
      // the hub welcome frame overrides this when it names one.
      lobbyTaskId: lobbyTaskIdDefault(),
      // HUM-10: the source repository's url pieces, cnf env.wui.repo_* via
      // /config.json (wf 30). No default: "" hides commit links, the /help
      // repo links and the connect-agent clone block.
      repoWebUrl: process.env.NUXT_PUBLIC_REPO_WEB_URL || "",
      repoCloneUrl: process.env.NUXT_PUBLIC_REPO_CLONE_URL || "",
      repoCommitPath: process.env.NUXT_PUBLIC_REPO_COMMIT_PATH || "",
      repoHelpPath: process.env.NUXT_PUBLIC_REPO_HELP_PATH || "",
      // SPL-1994: cnf env.wui.await_reply_minutes via /config.json (wf 30):
      // the hourglass spins this long, then turns into a calm "waiting" mark
      awaitReplyMinutes: process.env.NUXT_PUBLIC_AWAIT_REPLY_MINUTES || "10",
      useMock: wuiUseMock(),
      appVersion: wuiAppVersion(),
      // SPL-1006: the commit this bundle was built from, so an open tab can
      // tell that /build.json names a newer deploy (plugins/build-watch).
      // GITHUB_SHA is set in every Actions step; empty in lde = watch off.
      buildCommit: (process.env.NUXT_PUBLIC_BUILD_COMMIT || process.env.GITHUB_SHA || "").trim(),
      buildRun: (process.env.NUXT_PUBLIC_BUILD_RUN || process.env.GITHUB_RUN_ID || "").trim(),
      buildAt: process.env.NUXT_PUBLIC_BUILD_COMMIT || process.env.GITHUB_SHA ? new Date().toISOString().replace(/\.\d+Z$/, "Z") : "",
      // Named env of this build (dev / prd); empty or lde = not deployed.
      envName: process.env.NUXT_PUBLIC_ENV_NAME || "",
      // Name of the locale preference cookie (see LOCALE_COOKIE).
      localeCookie: LOCALE_COOKIE,
      defaultLocale: DEFAULT_LOCALE,
    },
  },

  app: {
    head: {
      title: "spool-hub",
      // lang/dir come from useLocaleHead in app.vue.
      script: [
        {
          // Decide the root locale BEFORE any markup is parsed. Only acts on
          // the exact path `/`, never for crawlers, and only when the
          // resolved locale is not the default already in hand.
          innerHTML: buildRootLocaleRedirectScript({
            supported: I18N_LOCALES.map((l) => l.code),
            defaultLocale: DEFAULT_LOCALE,
            cookieKey: LOCALE_COOKIE,
          }),
          tagPosition: "head",
          tagPriority: "critical",
        },
        // The stored theme (the palette picker's, the sign-in page's too) is
        // on <html> before the first paint: a prerendered page never shows
        // dark first to a visitor who picked another theme.
        { innerHTML: buildEarlyThemeScript(), tagPosition: "head", tagPriority: "critical" },
        // SPL-4624: Back onto a reloaded /login never paints the sign-in card.
        { innerHTML: buildStaleLoginHideScript(), tagPosition: "head", tagPriority: "critical" },
        // P3-02: a signed-out reader (this browser's hint) goes to /login
        // before any JS loads; P3-03: the session probe leaves at parse time
        // and the app adopts it. Redirect first: the probe stays home when the
        // document leaves. A mock build has no sign-in and never probes.
        // The blog strips all three (BLOG_STRIPPED_SCRIPTS).
        ...(wuiUseMock() === "0"
          ? [
              { innerHTML: buildSignedOutRedirectScript({ locales: I18N_LOCALES.map((l) => l.code), defaultLocale: DEFAULT_LOCALE }), tagPosition: "head" as const, tagPriority: "critical" as const },
              { innerHTML: buildEarlySessionScript({ authBase }), tagPosition: "head" as const, tagPriority: "critical" as const },
              // spec 072 A3: /config.json leaves at parse time, beside the probe
              { innerHTML: buildEarlyConfigScript(), tagPosition: "head" as const, tagPriority: "critical" as const },
            ]
          : []),
      ],
      meta: [
        { charset: "utf-8" },
        // SPL-990: cover = draw under the notch / status bar (the top bar and
        // the shell pad env(safe-area-inset-*), --top-bar-h carries the top
        // one); resizes-content = the on-screen keyboard shrinks the layout
        // viewport on Android, so the docked composer rides above it.
        // SPL-2829 (owner, t1 d8ede89a): no page zoom - a drag on the phone
        // zoomed the whole app and the dock fell under the nav bar; the
        // Appearance and font settings are the app's own resize.
        // maximum-scale=1 + user-scalable=no: Android Chrome honours them.
        { name: "viewport", content: "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover, interactive-widget=resizes-content" },
        { name: "robots", content: "noindex, nofollow" },
        { name: "theme-color", content: "#060912" },
        { name: "description", content: "spool-hub — tenant channel feed for agents and humans" },
        // PWA install (public/manifest.webmanifest + public/sw.js): iOS reads
        // these instead of the manifest for a home-screen app. The manifest
        // link itself is added once the first page is ready
        // (src/plugins/pwa.client.ts, CLE-77933).
        { name: "mobile-web-app-capable", content: "yes" },
        { name: "apple-mobile-web-app-capable", content: "yes" },
        { name: "apple-mobile-web-app-title", content: "spool-hub" },
        { name: "apple-mobile-web-app-status-bar-style", content: "black" },
      ],
      link: [
        ...preconnectLinks([apiBase, authBase]),
        { rel: "icon", type: "image/png", sizes: "64x64", href: "/icons/favicon-64.png" },
        { rel: "apple-touch-icon", href: "/icons/apple-touch-icon.png" },
      ],
    },
  },

  vite: {
    // P3-21: no component in src/ or in a client dependency uses the Options
    // API (only Vue core's own applyOptions matches data()/methods/mixins in
    // the bundle), so Vue drops that code path from vendor-vue
    vue: { features: { optionsAPI: false } },
    $client: {
      build: {
        rolldownOptions: {
          // Rolldown reports CIRCULAR_DEPENDENCY only with this check on
          // (default off); without it the guard above never fires.
          checks: { circularDependency: true },
          // asyncData.js runs `const useAsyncData = _createUseAsyncData()` at
          // top level with no @__PURE__ mark, so rolldown keeps the module
          // wherever the barrel reaches it. Both modules only define things.
          treeshake: { moduleSideEffects: [{ test: BARREL_ONLY_INITIAL, sideEffects: false }] },
          onwarn: onwarnFailAppCycles,
          output: {
            // Vite 8 (rolldown) splits the first screen into ~36 small shared
            // chunks that each gzip worse on their own (+23 KB initial JS,
            // SPL-5070). Keep the two vendor chunks, and put every other
            // module the entry loads statically into one chunk, like Rollup's
            // entry chunk under Nuxt 3. Lazy chunks keep automatic splitting.
            // The app frame (bars, channel list) is one file, and what also runs
            // without it two more: src/node/chunks/app-frame-groups.mjs (SPL-9968).
            codeSplitting: {
              groups: [
                { name: (id: string) => vendorChunk(id) ?? null, priority: 4 },
                { name: "app-initial", tags: ["$initial"], test: (id: string) => !BARREL_ONLY_INITIAL.test(id), priority: 3 },
                ...appFrameGroups(),
              ],
            },
          },
        },
        // Oxc (Vite 8's default) minifies the first-screen chunks to 157.0 KB
        // gzip, terser to 153.2 and esbuild to 161.5 (same input, n=1,
        // SPL-5070); the ci_initial_gzip_kb budget is 155 (spec 178 A3).
        // ecma 2020 (Vite 8's default target is newer) and 3 passes: -0.5 KB.
        minify: "terser",
        terserOptions: { ecma: 2020, compress: { passes: 3 } },
        sourcemap: process.env.NUXT_CLIENT_SOURCEMAP === "true",
      },
    },
    server: {
      // Bind-mounted source in the lde container does not deliver inotify.
      watch: process.env.NUXT_VITE_POLL === "true"
        ? { usePolling: true, interval: 250 }
        : undefined,
    },
  },

  routeRules: {
    "/**": {
      headers: {
        "X-Frame-Options": "DENY",
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "strict-origin-when-cross-origin",
        "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
        "Strict-Transport-Security": "max-age=31536000; includeSubDomains; preload",
        "Content-Security-Policy": isDev ? CSP_DEV : CSP_PROD,
        "X-Robots-Tag": "noindex, nofollow",
        "Cache-Control": "public, max-age=0, must-revalidate",
      },
    },
    "/_nuxt/**": {
      headers: { "Cache-Control": "public, max-age=31536000, immutable" },
    },
    "/channel/**": { prerender: false },
    "/dm/**": { prerender: false },
    "/t/**": { prerender: false },
    "/lobby": { prerender: false },
    // spec 111 3.1: no /blog rule here on purpose. Every rule ships in the
    // client's route-rules matcher, in the initial JS that ci_home_gzip_kb
    // and ci_initial_gzip_kb count, and these headers only reach `nuxt
    // preview`. The blog is indexable through its robots meta
    // (blogDocumentsModule checks every document) and the deployed header
    // (render-wui-firebase-json.sh).
  },

  nitro: {
    // lde: same-origin /api/v1/auth/** like the Hosting rewrite (spec 010 auth-v1 §1),
    // and /api/v1/checkout/** (spec 006 checkout-v1 §1, served from the apex).
    // NUXT_DEV_AUTH_PROXY = the hub origin, e.g. the auth-demo hub. Unset = no proxy.
    devProxy: process.env.NUXT_DEV_AUTH_PROXY
      ? {
          "/api/v1/auth": { target: process.env.NUXT_DEV_AUTH_PROXY.replace(/\/+$/, "") + "/api/v1/auth", changeOrigin: true },
          "/api/v1/checkout": { target: process.env.NUXT_DEV_AUTH_PROXY.replace(/\/+$/, "") + "/api/v1/checkout", changeOrigin: true },
        }
      : {},
    prerender: {
      crawlLinks: false,
      routes: [
        ...PRERENDER_PAGES.flatMap((p) =>
          I18N_LOCALES.map((l) => (l.code === DEFAULT_LOCALE ? p : `/${l.code}${p === "/" ? "" : p}`)),
        ),
        "/channel/general", "/channel/tasks", "/channel/alerts",
        ...blogRoutes(),
        // spec 116 T7: the public help pages, default locale only
        "/help", ...helpSlugs().map((s) => `/help/${s}`),
      ],
    },
  },
})
