// The generate heap check (SPL-8854; spec 016,
// generate-heap-per-page-2026-12-21.md): a reduced `pnpm run generate` with
// the heap probe on (prerender-heap-probe.mjs), which fails when prerendered
// pages stay in memory.
//
// Before SPL-8854 every render's app stayed reachable from a module-level
// listener set (composables/useLive.ts), ~6.5 MB per page, and a full
// generate sat at the edge of its heap, 6144 MB then. Two limits, both counted
// after a forced full GC:
//   - appsHeld at the end: renders not yet collected (<= MAX_HELD, default 10;
//     a few renders are still in flight when the last route lands);
//   - live heap growth per page from the first sample at WARM pages
//     (default 40) to the end (<= MAX_MB_PER_PAGE, default 1).
// Measured 2026-12-21 at LIMIT=120: origin/master 117 apps held, head 2.
//
// Usage (from csi-spl-wui, ~3 min, most of it the build):
//   pnpm run check:generate-heap
//   LIMIT=200 MAX_HELD=10 MAX_MB_PER_PAGE=1 node src/node/heap/generate-heap-check.mjs
import { spawnSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const WUI = join(dirname(fileURLToPath(import.meta.url)), "../../..")
const num = (name, dflt) => Number(process.env[name] || dflt)

/** The probe lines of one reduced generate. */
function runGenerate(limit) {
  const dir = mkdtempSync(join(tmpdir(), "wui-heap-"))
  const out = join(dir, "probe.jsonl")
  const pnpm = process.env.npm_execpath || "pnpm"
  const cmd = pnpm.endsWith(".js") || pnpm.endsWith(".cjs") ? process.execPath : pnpm
  const args = cmd === process.execPath ? [pnpm, "run", "generate"] : ["run", "generate"]
  const r = spawnSync(cmd, args, {
    cwd: WUI,
    stdio: ["ignore", "ignore", "inherit"],
    env: {
      ...process.env,
      NODE_OPTIONS: "--max-old-space-size=3072 --expose-gc",
      WUI_HEAP_PROBE: out, WUI_HEAP_PROBE_LIMIT: String(limit), WUI_HEAP_PROBE_EVERY: "20",
    },
  })
  let lines = []
  try {
    lines = readFileSync(out, "utf8").trim().split("\n").filter(Boolean).map((l) => JSON.parse(l))
  } catch { /* no probe output: reported below */ }
  rmSync(dir, { recursive: true, force: true })
  return { status: r.status, lines }
}

/** The verdict on the probe lines: a list of failures, empty when it passes. */
export function heapVerdict(lines, { warm, maxHeld, maxPerPage }) {
  const done = lines.find((l) => l.done)
  if (!done) return ["no prerender:done sample (did the generate finish with the probe on?)"]
  if (done.heapMB < 0 || done.appsHeld < 0) return ["the probe ran without --expose-gc or without its app counter"]
  const fails = []
  if (done.appsHeld > maxHeld) fails.push(`${done.appsHeld} rendered pages still held after ${done.pages} pages (max ${maxHeld})`)
  const base = lines.find((l) => !l.done && l.pages >= warm)
  if (base && done.pages > base.pages) {
    const per = (done.heapMB - base.heapMB) / (done.pages - base.pages)
    if (per > maxPerPage) fails.push(`live heap grows ${per.toFixed(2)} MB per page from ${base.pages} to ${done.pages} pages (max ${maxPerPage})`)
  }
  return fails
}

function main() {
  const limit = num("LIMIT", 120)
  const { status, lines } = runGenerate(limit)
  const fails = status === 0 ? [] : [`pnpm run generate exited ${status}`]
  fails.push(...heapVerdict(lines, { warm: num("WARM", 40), maxHeld: num("MAX_HELD", 10), maxPerPage: num("MAX_MB_PER_PAGE", 1) }))
  for (const l of lines) console.log(JSON.stringify(l))
  if (fails.length) {
    console.error(`generate heap check FAILED:\n  ${fails.join("\n  ")}`)
    process.exit(1)
  }
  console.log(`generate heap check ok: ${limit} routes`)
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main()
