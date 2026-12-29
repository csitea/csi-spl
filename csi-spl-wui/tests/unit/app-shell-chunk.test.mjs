// SPL-9968: the app frame (the default layout with the bars and the channel
// list) is ONE script file. Numbers: csi-spl-doc/specs/027-spool-performance/app-frame-file.md
//
// 1. The "app-frame" group of nuxt.config.ts, run by the repo's own Vite on a
//    small app: always runs, so CI's unit job holds the rule.
// 2. A generated bundle, when one is on disk (pnpm run generate) or named:
//    FIRST_SCREEN_BUNDLE=<dir> node tests/unit/app-shell-chunk.test.mjs
import { after, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const CONFIG = join(WUI, 'nuxt.config.ts')
const need = createRequire(import.meta.url)
const nuxt = createRequire(need.resolve('nuxt/package.json'))
const { build } = await import(pathToFileURL(createRequire(nuxt.resolve('@nuxt/vite-builder')).resolve('vite')).href)
const tmp = mkdtempSync(join(tmpdir(), 'app-shell-chunk-'))
after(() => rmSync(tmp, { recursive: true, force: true }))

/** The group as nuxt.config.ts has it, or null. */
function frameGroup() {
  const line = /^\s*(\{ name: "app-frame",.*\}),$/m.exec(readFileSync(CONFIG, 'utf8'))
  return line ? new Function(`return ${line[1]}`)() : null
}

const APP = {
  'entry.js': 'import { base } from "./base.js"\nimport("./layouts/default.vue")\nimport("./pages/home.js")\nimport("./pages/lazy.js")\nconsole.log(base)',
  'base.js': 'export const base = "IN_ENTRY"',
  'layouts/default.vue': 'import { base } from "../base.js"\nimport { bar } from "../bar.js"\nimport { list } from "../list.js"\nconsole.log(base, bar, list)\nexport const open = () => import("../dialog.js")',
  'bar.js': 'import { icon } from "./icon.js"\nexport const bar = "IN_BAR" + icon',
  'list.js': 'export const list = document.title + "IN_LIST"',
  'icon.js': 'export const icon = document.title + "IN_ICON"',
  'dialog.js': 'import { icon } from "./icon.js"\nconsole.log("IN_DIALOG", icon)',
  'pages/home.js': 'import { list } from "../list.js"\nimport { pages } from "../two-pages.js"\nconsole.log("IN_HOME", list, pages)',
  'pages/lazy.js': 'import { icon } from "../icon.js"\nimport { pages } from "../two-pages.js"\nconsole.log("IN_LAZY", icon, pages)',
  'two-pages.js': 'export const pages = document.title + "IN_TWO_PAGES"',
}

/** Build the small app; returns marker -> name of the chunk that holds it. */
async function chunkOf(groups) {
  const root = join(tmp, 'src')
  for (const [f, body] of Object.entries(APP)) {
    mkdirSync(dirname(join(root, f)), { recursive: true })
    writeFileSync(join(root, f), body)
  }
  const { output } = await build({
    root, configFile: false, logLevel: 'silent',
    build: { write: false, rolldownOptions: { input: join(root, 'entry.js'), output: { codeSplitting: { groups } } } },
  })
  const js = output.filter((o) => o.type === 'chunk')
  return (marker) => js.filter((o) => o.code.includes(marker)).map((o) => o.fileName).join(' ')
}
const FRAME = ['IN_BAR', 'IN_LIST', 'IN_ICON']

describe('the app-frame group of nuxt.config.ts', () => {
  it('RED control: without it the frame is several files', async () => {
    const at = await chunkOf([])
    assert.ok(new Set(FRAME.map(at)).size > 1, FRAME.map(at).join(', '))
  })
  it('one file holds what the layout imports; the entry, lazy parts and page code stay outside', async () => {
    const group = frameGroup()
    assert.ok(group, 'nuxt.config.ts has no one-line { name: "app-frame", ... } group')
    const at = await chunkOf([{ name: 'app-initial', tags: ['$initial'], priority: 1 }, group])
    const frame = at('IN_BAR')
    assert.match(frame, /app-frame/)
    for (const m of FRAME) assert.equal(at(m), frame, `${m} is in the frame file`)
    for (const m of ['IN_ENTRY', 'IN_DIALOG', 'IN_HOME', 'IN_LAZY', 'IN_TWO_PAGES']) {
      assert.ok(at(m), `${m} is in the build`)
      assert.notEqual(at(m), frame, `${m} moved into the frame file`)
    }
  })
})

// A default bundle older than nuxt.config.ts skips; one the caller named fails.
const named = process.env.FIRST_SCREEN_BUNDLE
const bundle = named || join(WUI, '.output/public')
const index = join(bundle, 'index.html')
const why = !existsSync(index)
  ? `no generated bundle at ${bundle}`
  : statSync(index).mtimeMs < statSync(CONFIG).mtimeMs && `stale bundle at ${bundle}: run pnpm run generate`

describe('the generated bundle', { skip: named ? false : why }, () => {
  it('index.html names at most 12 script files, and both first downloads are in their limits', () => {
    assert.ok(!why, String(why))
    const size = JSON.parse(execFileSync(process.execPath, [join(WUI, 'src/node/test/bundle-size.mjs'), bundle, '--json'], { encoding: 'utf8' }))
    const { ceilings } = JSON.parse(readFileSync(join(WUI, '../csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json'), 'utf8'))
    assert.ok(size.home.chunks > size.initial.chunks, `index.html names ${size.home.chunks} script files, 200.html ${size.initial.chunks}`)
    assert.ok(size.home.chunks <= 12, `index.html names ${size.home.chunks} script files`)
    assert.ok(size.home.gzipKB <= ceilings.ci_home_gzip_kb, `home ${size.home.gzipKB} KB`)
    assert.ok(size.initial.gzipKB <= ceilings.ci_initial_gzip_kb, `initial ${size.initial.gzipKB} KB`)
  })
})
