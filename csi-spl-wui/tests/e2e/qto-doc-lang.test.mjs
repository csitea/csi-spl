// Spec 202 row W1, first part (SPL-7156): /<lang>/workspace/docs?doc=<source>
// asks the hub with ?locale=<lang> and shows that translation, else the source
// with a note and its own lang. Red control: a bundle that sends no ?locale=.
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-lang.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const [STEP, N] = [15000, 12]
const [EN, FI, SV] = ['E2E Guide', 'E2E Opas', 'E2E Utkast']
const TITLE = '[data-test=ws-doc-doctitle]'
let failed = 0
const ok = (name, pass, ev) => {
  if (!pass) failed++
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`)
}
const mod = await import(pathToFileURL(process.env.PUPPETEER_CORE || createRequire(import.meta.url).resolve('puppeteer-core')).href)
const server = await startServer()
const browser = await (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: { width: 1440, height: 900 }, args: CHROME_LAUNCH_ARGS })
const p = await browser.newPage()
const hub = (m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)
const go = (path) => p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: 60000 })
const at = (lang, doc, hash = '') => `${lang && '/' + lang}/workspace/docs?doc=${doc}&view=doc${hash}`
const text = (word, n, doc) => `${word} ${n}. `.repeat(40) + (n === 1 ? `\n![Map](/v1/workspace/doctree/${doc}/images/${'0'.repeat(64)}.png)` : '')

/** the source's translation, its picture still the source's file */
async function translate(src, lang, title, word, state) {
  const { doc_id: id } = await hub('POST', `/${src}/translations`, { lang })
  await hub('PATCH', '/' + id, { rev: 0, title })
  for (const it of (await hub('GET', `/${id}/subtree`)).items) {
    await hub('PATCH', `/${id}/items/${it.id}`, { rev: 1, field: 'title', value: `${word} ${it.ord}` })
    await hub('PATCH', `/${id}/items/${it.id}`, { rev: 2, field: 'body', value: text(word, it.ord, src) })
  }
  await hub('PATCH', `/${src}/translations/${lang}`, { state })
  return id
}
/** what the page shows once the title is there */
async function look(title) {
  await p.waitForFunction((s, t) => document.querySelector(s)?.textContent.trim() === t, { timeout: STEP }, TITLE, title).catch(() => null)
  return p.evaluate((title) => {
    const a = document.querySelector('[data-test=ws-doc-doc]')
    return {
      title: document.querySelector(title)?.textContent.trim(), first: a?.querySelector('[data-test=ws-doc-title]')?.value,
      note: document.querySelector('[data-test=ws-docs-untranslated]')?.textContent.trim() ?? '', lang: a?.getAttribute('lang'), dir: a?.getAttribute('dir'),
      pageDir: document.documentElement.dir, url: location.pathname + location.search + location.hash,
      pics: document.querySelectorAll('[data-test=ws-doc-pic]').length, error: Boolean(document.querySelector('[data-test=ws-docs-error]')), calls: window.__wsDocTreeCalls,
    }
  }, TITLE)
}
/** the address loaded fresh */
async function open(path, title) {
  await p.goto('about:blank')
  await go(path)
  return look(title)
}
const isFi = (x) => x.title === FI && x.first === 'Luku 1' && !x.note && x.lang === null
const isSource = (x) => x.title === EN && x.first === 'Section 1' && x.note !== '' && x.lang === 'en' && !x.error

try {
  await p.evaluateOnNewDocument(() => {
    window.__wsDocTreeCalls = []
    Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async (t) => { window.__copied = t } } })
  })
  await go('/workspace/docs')
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: STEP })
  const { id: src, root } = await hub('POST', '', { title: EN })
  for (let i = 1; i <= N; i++) await hub('POST', `/${src}/items`, { rev: 0, anchor: root, where: 'child', ord: 0, title: `Section ${i}`, body: text('English', i, src) })
  const fi = await translate(src, 'fi', FI, 'Luku', 'published')
  await translate(src, 'sv', SV, 'Kapitel', 'draft')
  const last = '#ws-doc-' + (await hub('GET', `/${src}/subtree`)).items.at(-1).id

  const plain = await open(at('', src), EN)
  ok('no prefix: the source, no note, no lang, and no call names a locale',
    plain.title === EN && !plain.note && plain.lang === null && plain.calls.includes('GET /' + src) && !plain.calls.some((c) => c.includes('locale')), plain)

  const f = await open(at('fi', src), FI)
  ok('/fi/: the Finnish text, no note, the picture drawn, the source id in the address', isFi(f) && f.pics === 1 && f.url === at('fi', src), f)

  const swapped = await open(at('fi', fi, last), FI)
  ok('a translation id becomes the source id under the prefix, the section kept', isFi(swapped) && swapped.url === at('fi', src, last), swapped)
  const inView = await p.waitForFunction((h) => {
    const el = document.querySelector(h)
    const r = el?.getBoundingClientRect()
    return r && r.top >= 0 && r.bottom <= innerHeight && el.querySelector('textarea').value
  }, { timeout: STEP }, last).then((h) => h.jsonValue(), () => '')
  ok('the anchor of a source section scrolls to its Finnish section', inView === `Luku ${N}`, inView)

  await (await p.$$('[data-test=ws-doc-menu-btn]')).at(-1).click()
  await p.waitForSelector('[data-testid=ws-doc-menu-copy_link]', { visible: true, timeout: STEP }).then((e) => e.click())
  const copied = await p.waitForFunction(() => window.__copied, { timeout: STEP }).then((h) => h.jsonValue(), () => '')
  ok('a copied section link has the prefix, the source id and the source section', copied === new URL(server.base).origin + at('fi', src, last), copied)

  const he = await open(at('he', src), EN)
  ok('/he/, no translation: the source, the note, lang en and left to right in a right-to-left page', isSource(he) && he.dir === 'ltr' && he.pageDir === 'rtl', he)

  const draft = await open(at('sv', src), SV)
  await p.evaluate(() => sessionStorage.setItem('wsdoc-mock-not-admin', '1'))
  const reader = await open(at('sv', src), EN)
  ok('a draft shows to its editor; a reader gets the source and the note', draft.title === SV && isSource(reader), { draft, reader })

  await p.evaluate(() => sessionStorage.setItem('wsdoc-mock-locale-off', 'fi'))
  const off = await open(at('fi', src), EN)
  ok('a language not turned on: the source and the note, no error', isSource(off), off)
  await p.evaluate(() => sessionStorage.removeItem('wsdoc-mock-locale-off'))

  await open(at('fi', src), FI)
  await p.evaluate(() => [...document.querySelectorAll('#qto-file-tree [data-key^="d:"]')].find((e) => e.textContent.trim() === 'Handbook').click())
  const other = await look('Handbook')
  await p.click(`#qto-file-tree [data-key="d:${src}"]`)
  const back = await look(FI)
  ok('another document has its own language and note', other.title === 'Handbook' && other.note !== '' && isFi(back), { other, back })
} finally {
  await browser.close()
  await server.stop()
}
console.log(failed ? `${failed} FAILED` : 'all passed')
process.exitCode = failed ? 1 : 0
