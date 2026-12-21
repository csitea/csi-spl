// The live heap of `nuxt generate`, per prerendered page (SPL-8854; spec 016,
// generate-heap-per-page-2026-12-21.md).
//
// A no-op unless WUI_HEAP_PROBE names an output file (JSON lines). Then:
//   - every WUI_HEAP_PROBE_EVERY (default 50) prerendered routes, and once at
//     prerender:done, it forces a full GC and appends
//     {"pages":<n>,"heapMB":<live heap after gc>,"appsHeld":<renders not yet collected>}
//     (the GC needs node --expose-gc; without it heapMB is -1);
//   - it adds the server plugin prerender-heap-plugin.ts, which counts each
//     render's app as made and as freed once collected: appsHeld = made - freed;
//   - WUI_HEAP_PROBE_LIMIT=<n> keeps the first n routes only, so a check can
//     run a reduced generate (src/node/heap/generate-heap-check.mjs).
// Nitro prerenders in this same process (nitropack imports its server entry),
// so this process's heap is the renderer's.
import { appendFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import { addPlugin } from "@nuxt/kit"

const PLUGIN = fileURLToPath(new URL("./prerender-heap-plugin.ts", import.meta.url))

/** Live heap in MB after a forced full GC; -1 when gc is not exposed. */
export function liveHeapMB() {
  const gc = /** @type {undefined | (() => void)} */ (globalThis.gc)
  if (typeof gc !== "function") return -1
  gc()
  gc()
  return Math.round(process.memoryUsage().heapUsed / 1048576)
}

/** Renders still held: made - freed (the plugin's counter), -1 without it. */
function appsHeld() {
  const p = /** @type {{ made: number, freed: number } | undefined} */ (globalThis.__wuiHeapProbe)
  return p ? p.made - p.freed : -1
}

/** One sample line: gc, let the finalizers run, gc again, read. */
async function sample(out, pages, done) {
  liveHeapMB()
  await new Promise((r) => setTimeout(r, 50))
  const line = { pages, heapMB: liveHeapMB(), appsHeld: appsHeld(), ...(done ? { done: true } : {}) }
  appendFileSync(out, JSON.stringify(line) + "\n")
}

/** Keep the first `limit` routes of nitro's prerender set. */
function limitRoutes(routes, limit) {
  const keep = [...routes].slice(0, limit)
  routes.clear()
  for (const r of keep) routes.add(r)
}

/** Nuxt module: a no-op unless WUI_HEAP_PROBE names the output file. */
export function prerenderHeapProbeModule(_options, nuxt) {
  const out = process.env.WUI_HEAP_PROBE
  if (!out || nuxt.options.dev) return
  const every = Number(process.env.WUI_HEAP_PROBE_EVERY || 50) || 50
  const limit = Number(process.env.WUI_HEAP_PROBE_LIMIT || 0)
  addPlugin({ src: PLUGIN, mode: "server" })
  nuxt.hook("nitro:init", (nitro) => {
    let pages = 0
    nitro.hooks.hook("prerender:routes", (routes) => {
      if (limit > 0) limitRoutes(routes, limit)
    })
    nitro.hooks.hook("prerender:route", async () => {
      pages += 1
      if (pages % every === 0) await sample(out, pages, false)
    })
    nitro.hooks.hook("prerender:done", () => sample(out, pages, true))
  })
}
