// SPL-9261 (spec 208 section 1.3): the golden-path templates of a web UI
// component and its test (csi-spl-doc/doc/templates/wui-component.*) pass our
// own gates, so a template cannot go stale.
//   1. the fill-in commands of the template's own header, run in a temp copy
//      of src/, make both files, no placeholder left
//   2. with its keys in every locale file the filled-in test passes; RED
//      CONTROL: without them it fails
//   3. cleancode, i18n-no-raw-text, font-size and focus-tokens, the real
//      files, pass on that tree
//   4. RED CONTROL: each of them fails once its defect is planted in the
//      filled-in component, and names it
// The copy lives in a temp dir: nothing here reaches the shipped bundle.
// The ./run pair: csi-spl-iac/src/bash/tests/golden-templates.tst.sh.
//
// Run: node tests/unit/golden-templates.test.mjs
import { after, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const COMPONENT = 'csi-spl-doc/doc/templates/wui-component.vue.tmpl'
const TEST = 'csi-spl-doc/doc/templates/wui-component.test.mjs.tmpl'
const GATES = ['cleancode', 'i18n-no-raw-text', 'font-size', 'focus-tokens']

const T = mkdtempSync(join(tmpdir(), 'golden-tpl-'))
after(() => rmSync(T, { recursive: true, force: true }))
const W = join(T, 'csi-spl-wui')
mkdirSync(join(W, 'tests/unit'), { recursive: true })
mkdirSync(join(T, dirname(COMPONENT)), { recursive: true })
for (const f of [COMPONENT, TEST]) cpSync(join(WUI, '..', f), join(T, f))
for (const d of ['src', 'i18n']) cpSync(join(WUI, d), join(W, d), { recursive: true })
for (const g of GATES) cpSync(join(WUI, `tests/unit/${g}.test.mjs`), join(W, `tests/unit/${g}.test.mjs`))
symlinkSync(join(WUI, 'node_modules'), join(W, 'node_modules'))

// the header's commands, and the names they fill in
const fill = [...readFileSync(join(T, COMPONENT), 'utf8').matchAll(/^ *TEMPLATE: {3}(.*)$/gm)].map((m) => m[1]).join('\n')
const [, name, css] = fill.match(/ N=(\w+) C=([a-z-]+)$/m)
const key = css.replaceAll('-', '_')
const vue = join(W, `src/components/${name}.vue`)

// NODE_TEST_CONTEXT is the parent runner's: inherited, a child's red is lost
const { NODE_TEST_CONTEXT: _, ...env } = process.env
const run = (cmd, ...args) => {
  const r = spawnSync(cmd, args, { cwd: W, env, encoding: 'utf8' })
  return { rc: r.status, out: `${r.stdout}${r.stderr}` }
}
const unit = (stem) => run(process.execPath, `tests/unit/${stem}.test.mjs`)

function addKeys() {
  const dir = join(W, 'i18n/locales')
  for (const f of readdirSync(dir)) {
    const o = JSON.parse(readFileSync(join(dir, f), 'utf8'))
    o[key] = { text: '{n} x', dismiss: 'x' }
    writeFileSync(join(dir, f), JSON.stringify(o))
  }
}

describe('the web UI templates', () => {
  it('1. the header\'s commands make both files, no placeholder left', () => {
    const r = run('bash', '-euc', fill)
    assert.equal(r.rc, 0, r.out)
    for (const f of [vue, join(W, `tests/unit/${css}.test.mjs`)]) {
      assert.ok(existsSync(f), f)
      assert.doesNotMatch(readFileSync(f, 'utf8'), /TEMPLATE|__(Name|css|key)__/)
    }
  })
  it('2. the filled-in test fails without the locale keys, passes with them', () => {
    const red = unit(css)
    assert.equal(red.rc, 1, red.out)
    assert.match(red.out, new RegExp(`${key}\\.dismiss`))
    addKeys()
    const green = unit(css)
    assert.equal(green.rc, 0, green.out)
  })
  for (const g of GATES) {
    it(`3. ${g} passes`, () => {
      const r = unit(g)
      assert.equal(r.rc, 0, r.out)
    })
  }

  const PLANTS = {
    'cleancode': (s) => s.replace('</script>', `function long() {\n${'  void 0\n'.repeat(90)}}\n</script>`),
    'i18n-no-raw-text': (s) => s.replace('</p>', '<b>Hello there</b></p>'),
    'font-size': (s) => s.replace('font-size: 0.875rem', 'font-size: 14px'),
    'focus-tokens': (s) => s.replace(/outline: var[^;]*;/, 'outline: none;'),
  }
  for (const g of GATES) {
    it(`4. RED CONTROL: ${g} fails on its planted defect`, () => {
      const good = readFileSync(vue, 'utf8')
      const planted = PLANTS[g](good)
      assert.notEqual(planted, good, 'nothing was planted')
      writeFileSync(vue, planted)
      const r = unit(g)
      writeFileSync(vue, good)
      assert.equal(r.rc, 1, r.out)
      assert.ok(r.out.includes(`${name}.vue`), r.out)
    })
  }
})
