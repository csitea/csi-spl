// SPL-9968: the app frame (the default layout with the bars and the channel
// list) is ONE script file, and a page without the frame never loads it.
// Numbers: csi-spl-doc/specs/027-spool-performance/app-frame-file.md
//
// 1. The groups of src/node/chunks/app-frame-groups.mjs, run by the repo's own
//    Vite on a small app: always runs, so CI's unit job holds the rule.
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
import { appFrameGroups } from '../../src/node/chunks/app-frame-groups.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const CONFIG = join(WUI, 'nuxt.config.ts')
const need = createRequire(import.meta.url)
const nuxt = createRequire(need.resolve('nuxt/package.json'))
const { build } = await import(pathToFileURL(createRequire(nuxt.resolve('@nuxt/vite-builder')).resolve('vite')).href)
const tmp = mkdtempSync(join(tmpdir(), 'app-shell-chunk-'))
after(() => rmSync(tmp, { recursive: true, force: true }))

const page = (layout, body) => `/* definePageMeta({ layout: ${layout} }) */\n${body}`
const text = (name, ...uses) => uses.map((u) => `import { v as ${u} } from "@/${u}.js"\n`).join('') + `export const v = document.title + "IN_${name}"${uses.map((u) => ` + ${u}`).join('')}`
const APP = {
  'entry.js': 'import { v } from "@/base.js"\nimport("@/layouts/default.vue")\nimport("@/layouts/login.vue")\nimport("@/pages/home.vue")\nimport("@/pages/login.vue")\nimport("@/pages/blog.vue")\nimport("@/watch.js")\nconsole.log(v)',
  'base.js': text('ENTRY'),
  'layouts/default.vue': 'import { v as a } from "@/bar.js"\nimport { v as b } from "@/list.js"\nconsole.log(a, b)\nexport const open = () => import("@/dialog.js")',
  'layouts/login.vue': 'console.log("IN_LOGIN_LAYOUT")\nexport const pick = () => import("@/theme.js")',
  'pages/home.vue': 'import { v } from "@/list.js"\nconsole.log("IN_HOME", v)',
  'pages/login.vue': page("'login'", 'import { v } from "@/link.js"\nconsole.log("IN_LOGIN", v)'),
  'pages/blog.vue': page('false', 'import { v } from "@/link.js"\nconsole.log("IN_BLOG", v)'),
  'bar.js': text('BAR', 'base', 'icon', 'link', 'clock', 'colour'),
  'list.js': text('LIST', 'icon'),
  'icon.js': text('ICON'),
  'link.js': text('LINK'),
  'clock.js': text('CLOCK'),
  'colour.js': text('COLOUR'),
  'watch.js': 'import { v } from "@/clock.js"\nconsole.log("IN_WATCH", v)',
  'theme.js': 'import { v } from "@/colour.js"\nconsole.log("IN_THEME", v)',
  'dialog.js': 'import { v } from "@/icon.js"\nconsole.log("IN_DIALOG", v)',
}

/** Build the small app; returns marker -> the file that holds it, and the files a module's file loads. */
async function app(groups) {
  const src = join(tmp, 'src')
  for (const [f, body] of Object.entries(APP)) {
    mkdirSync(dirname(join(src, f)), { recursive: true })
    writeFileSync(join(src, f), body)
  }
  const { output } = await build({
    root: src, configFile: false, logLevel: 'silent', resolve: { alias: { '@': src } },
    build: { write: false, minify: false, rolldownOptions: { input: join(src, 'entry.js'), output: { codeSplitting: { groups } } } },
  })
  const js = new Map(output.filter((o) => o.type === 'chunk').map((o) => [o.fileName, o]))
  const at = (marker) => [...js.values()].filter((o) => o.code.includes(marker)).map((o) => o.fileName).join(' ')
  const loads = (marker) => {
    const files = new Set([at(marker)])
    for (const f of files) js.get(f).imports.forEach((dep) => files.add(dep))
    return files
  }
  return { at, loads }
}
const GROUPS = () => [{ name: 'app-initial', tags: ['$initial'], priority: 3 }, ...appFrameGroups()]

describe('the app frame groups', () => {
  it('one file holds the frame; the entry, lazy parts and page code stay outside', async () => {
    const { at } = await app(GROUPS())
    const frame = at('IN_BAR')
    assert.match(frame, /app-frame/)
    for (const m of ['IN_LIST', 'IN_ICON']) assert.equal(at(m), frame, `${m} is in the frame file`)
    for (const m of ['IN_ENTRY', 'IN_DIALOG', 'IN_HOME']) {
      assert.ok(at(m), `${m} is in the build`)
      assert.notEqual(at(m), frame, `${m} moved into the frame file`)
    }
  })
  it('RED control: with the frame group alone, sign-in and the blog load the frame', async () => {
    const { at, loads } = await app([GROUPS()[0], GROUPS().at(-1)])
    for (const m of ['IN_LOGIN"', 'IN_BLOG', 'IN_WATCH', 'IN_THEME']) assert.ok(loads(m).has(at('IN_BAR')), m)
  })
  it('a page without the frame, and what it or the entry loads later, never loads the frame', async () => {
    const { at, loads } = await app(GROUPS())
    for (const m of ['IN_LOGIN"', 'IN_BLOG', 'IN_WATCH', 'IN_THEME']) {
      assert.ok(at(m), `${m} is in the build`)
      assert.ok(!loads(m).has(at('IN_BAR')), `${m} loads the frame`)
    }
    assert.match(at('IN_LINK'), /app-shared/)
    assert.match(at('IN_CLOCK'), /app-late/)
  })
  it('nuxt.config.ts uses them, below the vendor and app-initial groups', () => {
    assert.match(readFileSync(CONFIG, 'utf8'), /\{ name: "app-initial",.* priority: 3 \},\n\s*\.\.\.appFrameGroups\(\),/)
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
  it('sign-in and the public calendar name no script file that holds the frame', () => {
    const files = (doc) => [...readFileSync(join(bundle, doc), 'utf8').matchAll(/<link\b[^>]*rel="modulepreload"[^>]*href="\/(_nuxt\/[\w-]+\.js)"/g)].map((m) => m[1])
    const holds = (doc) => files(doc).filter((f) => readFileSync(join(bundle, f), 'utf8').includes('spool-shell'))
    assert.equal(holds('index.html').length, 1, 'index.html names the frame')
    for (const doc of ['login/index.html', 'public-calendar/index.html']) {
      assert.ok(files(doc).length > 0, `${doc} names its files`)
      assert.deepEqual(holds(doc), [], doc)
    }
  })
})
