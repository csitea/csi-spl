// SPL-9355 (spec 135 section 14.6, row P2-06d): the open issue shows its 11
// fields, read only, apart from the description, at 360 px and on a computer.
// An issue with text only in attr_context and dod_ac shows both; an unset one
// shows the unset text; an epic and a feature show none; a long word, a wide
// table and a link stay inside the page; right to left mirrors the block.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-fields
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const LONG = `${'x'.repeat(600)}\n\n| ${'column | '.repeat(14)}\n|${'---|'.repeat(14)}\n| ${'value | '.repeat(14)}`
/* the mock numbers them SPL-2 .. SPL-5, after its own SPL-1 */
const ROWS = [
  { title: 'two fields', attr_context: '**why** it [exists](https://example.com/a)', attr_scope: 'to be defined', dod_ac: 'seen green' },
  { title: 'long', attr_scope: LONG },
  { title: 'an epic', kind: 'epic', attr_context: 'not shown' },
  { title: 'a feature', kind: 'feature', attr_context: 'not shown' },
]
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function look(browser, base, { width, key, lang = 'en', shot }) {
  const vp = { width, height: 844, isMobile: width < 800, hasTouch: width < 800 }
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await setPageViewport(p, vp)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((rows) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
    localStorage.setItem('spool.mock.issues-due', rows)
  }, JSON.stringify(ROWS))
  await p.goto(`${base}${lang === 'en' ? '' : `/${lang}`}/issues?issue=${key}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=issues-detail-rendered]', { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForNetworkIdle({ idleTime: 500, timeout: NAV_TIMEOUT })
  const m = await p.evaluate(() => {
    const block = document.querySelector('[data-test=issues-fields]')
    const box = document.querySelector('[data-test=issues-detail]').getBoundingClientRect()
    const rows = [...(block?.querySelectorAll('[data-field]') || [])].map((r) => ({
      f: r.dataset.field, name: r.querySelector('dt').textContent.trim(), value: r.querySelector('dd').textContent.trim(),
      inside: r.getBoundingClientRect().left >= box.left - 1 && r.getBoundingClientRect().right <= box.right + 1,
    }))
    return {
      rows, inputs: block?.querySelectorAll('input, textarea, select, [contenteditable]').length ?? -1,
      bold: block?.querySelector('[data-field=attr_context] strong')?.textContent, href: block?.querySelector('[data-field=attr_context] a')?.getAttribute('href'),
      desc: document.querySelector('[data-test=issues-description]').textContent, xScroll: document.documentElement.scrollWidth > window.innerWidth,
      dir: document.documentElement.dir || 'ltr',
      boxScroll: [...document.querySelectorAll('[data-test=issues-detail], .issues-detail-cols, [data-test=issues-fields]')].some((e) => e.scrollWidth > e.clientWidth + 1),
    }
  })
  await (await p.$('[data-test=issues-fields]'))?.evaluate((e) => e.scrollIntoView())
  await p.screenshot({ path: `${shot}/issue-fields-${key}-${width}-${lang}.png` })
  await ctx.close()
  return { ...m, errors }
}

async function widthCase(browser, base, width, shot) {
  const a = await look(browser, base, { width, key: 'SPL-2', shot })
  const row = (m, f) => m.rows.find((r) => r.f === f) || {}
  ok(`1 ${width}: text only in attr_context and dod_ac is on the page, by name, not in the description`,
    row(a, 'attr_context').value === 'why it exists' && row(a, 'attr_context').name === 'Context / Why' && row(a, 'dod_ac').value === 'seen green' && !a.desc.includes('seen green'), a.rows)
  ok(`2 ${width}: 11 fields, the other nine unset, nothing to type in`, a.rows.length === 11 && a.rows.filter((r) => r.value === 'To be defined').length === 9 && a.inputs === 0, { n: a.rows.length, inputs: a.inputs })
  ok(`3 ${width}: a value's markdown and link render`, a.bold === 'why' && a.href === 'https://example.com/a', { bold: a.bold, href: a.href })
  const b = await look(browser, base, { width, key: 'SPL-3', shot })
  ok(`4 ${width}: a long word and a wide table do not make the page scroll sideways`, row(b, 'attr_scope').value?.length > 600 && !b.xScroll && !b.boxScroll && b.rows.every((r) => r.inside), { xScroll: b.xScroll, boxScroll: b.boxScroll })
  const tops = [await look(browser, base, { width, key: 'SPL-4', shot }), await look(browser, base, { width, key: 'SPL-5', shot })]
  ok(`5 ${width}: an epic and a feature show none`, tops.every((m) => m.rows.length === 0 && m.inputs === -1))
  const r = await look(browser, base, { width, key: 'SPL-3', lang: 'he', shot })
  ok(`6 ${width}: right to left, all inside`, r.dir === 'rtl' && r.rows.length === 11 && !r.xScroll && !r.boxScroll && r.rows.every((x) => x.inside), { dir: r.dir, xScroll: r.xScroll, boxScroll: r.boxScroll })
  const errors = [a, b, r, ...tops].flatMap((m) => m.errors)
  ok(`7 ${width}: no page errors`, errors.length === 0, errors)
}

const shot = process.env.SHOT_DIR || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const w of [360, 1280]) await widthCase(browser, server.base, w, shot)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
