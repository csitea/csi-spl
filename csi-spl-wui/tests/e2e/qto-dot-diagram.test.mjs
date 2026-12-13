// SPL-7596 (spec 190 section 10): a ```dot / ```graphviz block of a Qto doc
// renders as an SVG in the read view, through Graphviz (@viz-js/viz, WASM)
// in a dedicated worker; a broken block shows its source and the error.
//
// The bundle is served here with the headers of the Hosting render
// (render-wui-firebase-json.sh), each rule applied to the paths its glob
// matches, the later rule winning, as Firebase Hosting does. So the pages
// run under the deployed CSP, which has no 'wasm-unsafe-eval', and only the
// worker's script gets it (dispatch c-003, msg eeffb898).
//
// Checks:
// - a doc with no diagram starts no Graphviz worker (the engine is lazy);
// - a valid block draws an svg.qto-diagram with a viewBox and its nodes,
//   no script, no foreignObject, no external href;
// - a broken block shows "could not be drawn", Graphviz's error text and the
//   source, never a blank;
// - no CSP violation on the page.
// - SPL-7706 (owner HUM-10, msg 8ef72b3c, "Does not work on mobile"): at
//   390x844 with touch the read view draws the diagram too; one tap on the
//   paragraph leaves it drawn (no editor, no source box) and a double tap
//   edits; on desktop a mouse click on its text still edits at once.
//   Red on master 7084255f9: one tap opens the source box.
// - SPL-7594 (owner HUM-10, msg 36181bd7): a click or one tap on the diagram
//   enlarges it (DocZoom), still no editor; the viewer's Edit opens the text.
// - CONTROL: the same bundle with the worker rule left out (the worker under
//   the pages' policy): the valid block cannot be drawn (WebAssembly refused)
//   and shows its source and an error, so the worker's own policy is what
//   makes it draw, and the pages' policy blocks WebAssembly.
// Red on master 6b2ec9690: no block is drawn (no [data-test=qto-dot]).
//
//   PUBLIC_DIR=<generated mock bundle> node tests/e2e/qto-dot-diagram.test.mjs
//   (default .output/public; BASE_URL is not used: the test serves the bundle
//   itself to apply the per-path headers)
import { createRequire } from 'node:module'
import { spawnSync } from 'node:child_process'
import { createServer } from 'node:http'
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, extname, join, normalize } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const REPO = join(WUI, '..')
const PUBLIC_DIR = process.env.PUBLIC_DIR ?? join(WUI, '.output/public')
const CSP_ENV = process.env.CSP_ENV ?? 'dev'
const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 30000
const WORKER_GLOB = '/_nuxt/graphviz-worker-*.js'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

const VALID = 'digraph G {\n  plan -> build -> ship\n  build -> test\n}'
const BROKEN = 'digraph G {\n  a -> -> b\n'
const PHONE = { width: 390, height: 844, isMobile: true, hasTouch: true }

const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css',
  '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.ico': 'image/x-icon',
  '.woff2': 'font/woff2', '.txt': 'text/plain', '.webmanifest': 'application/manifest+json',
}

/** the Hosting render's header rules for this bundle */
function renderedRules() {
  const dir = mkdtempSync(join(tmpdir(), 'qto-dot-'))
  try {
    const out = join(dir, 'firebase.json')
    const r = spawnSync('bash', [join(REPO, 'csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh')], {
      env: { ...process.env, ENV: CSP_ENV, OUT: out, PUBLIC_DIR }, encoding: 'utf8',
    })
    if (r.status !== 0) throw new Error(`render failed: ${r.stderr}`)
    return JSON.parse(readFileSync(out, 'utf8')).hosting.headers
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

/** a Firebase glob (**, *, @(a|b)) as a RegExp on the URL path */
function globRx(glob) {
  let s = ''
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i]
    if (c === '*' && glob[i + 1] === '*') { s += '.*'; i++; if (glob[i + 1] === '/') { s += '/?'; i++ } }
    else if (c === '*') s += '[^/]*'
    else if (c === '@' && glob[i + 1] === '(') { const j = glob.indexOf(')', i); s += `(?:${glob.slice(i + 2, j)})`; i = j }
    else s += c.replace(/[.+?^${}()|[\]\\]/g, '\\$&')
  }
  return new RegExp(`^/?${s}$`)
}

/** headers of a path: every matching rule in order, a later key replaces an earlier one */
function headersFor(rules, path) {
  const out = {}
  for (const rule of rules) if (globRx(rule.source).test(path)) for (const h of rule.headers) out[h.key] = h.value
  return out
}

function serve(rules) {
  const file = (p) => existsSync(p) && statSync(p).isFile()
  const server = createServer((req, res) => {
    const path = normalize(decodeURIComponent(new URL(req.url, 'http://x').pathname)).replace(/^(\.\.[/\\])+/, '')
    const base = join(PUBLIC_DIR, path)
    const hit = [base, `${base}.html`, join(base, 'index.html')].find(file) ?? join(PUBLIC_DIR, '200.html')
    res.writeHead(200, { ...headersFor(rules, path), 'Content-Type': MIME[extname(hit)] ?? 'application/octet-stream' })
    res.end(readFileSync(hit))
  })
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(server)))
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: { width: 1280, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function page(browser, base, vp) {
  const p = await browser.newPage()
  if (vp) await p.setViewport({ ...vp, deviceScaleFactor: 1 })
  const workers = []
  p.on('request', (r) => { if (/graphviz-worker/.test(r.url())) workers.push(r.url()) })
  await p.evaluateOnNewDocument(() => {
    try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
    window.__cspViolations = []
    document.addEventListener('securitypolicyviolation', (e) => {
      window.__cspViolations.push(`${e.violatedDirective} blocked ${e.blockedURI || 'inline'}`)
    })
  })
  await p.goto(`${base}/workspace/docs`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  if (vp) await applyViewport(p, vp)
  return { p, workers }
}

/** a doc whose two sections hold `bodies`, opened in the read view */
async function openDoc(p, base, title, bodies) {
  const id = await p.evaluate(async (title, bodies) => {
    const call = window.__wsDocTreeCall
    const doc = await call('POST', '', { title })
    let rev = doc.rev
    let anchor = doc.root
    let where = 'child'
    for (const [i, body] of bodies.entries()) {
      const s = await call('POST', `/${doc.id}/items`, { rev, anchor, where, ord: 0, title: `Section ${i + 1}`, body: '' })
      rev = s.rev
      await call('PATCH', `/${doc.id}/items/${s.item}`, { field: 'body', value: body, rev: 1 })
      anchor = s.item
      where = 'sibling'
    }
    return doc.id
  }, title, bodies)
  await p.goto(`${base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP })
}

const settled = (p, n) => p.waitForFunction((n) => {
  const all = [...document.querySelectorAll('[data-test=qto-dot]')]
  return all.length >= n && all.every((e) => e.dataset.state !== 'loading')
}, { timeout: STEP }, n).then(() => true, () => false)

/* the click handler and its nextTick have run: two frames after the input */
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
/* where a mouse click hits the first `sel` once the layout holds still (SPL-7835): every diagram
   settled, the box the same in two frames in a row and the point inside `sel`. On the hosted
   runners the click landed beside the paragraph (10 of 40 on master, trace runs 49128200465 and
   49129891704): its box was read while it was still a textarea, from another paragraph further
   down. null when it never holds still. */
const steadyPoint = (p, sel) => p.waitForFunction((sel) => {
  const el = document.querySelector(sel)
  const busy = [...document.querySelectorAll('[data-test=qto-dot]')].some((e) => e.dataset.state === 'loading')
  if (!el || busy) { window.__steady = ''; return false }
  const r = el.getBoundingClientRect()
  const at = { x: r.x + 8, y: r.y + r.height / 2 }
  const key = [r.x, r.y, r.width, r.height].join()
  const same = window.__steady === key
  window.__steady = key
  return same && r.width > 0 && el.contains(document.elementFromPoint(at.x, at.y)) && at
}, { timeout: STEP, polling: 'raf' }, sel).then((h) => h.jsonValue(), () => null)

/* the section's read paragraph is shown (not its source box) with a drawn diagram */
const readDrawn = (p) => p.evaluate(() => ({
  read: Boolean(document.querySelector('[data-test=ws-doc-para] [data-test=qto-dot] svg')),
  editing: Boolean(document.querySelector('[data-test=ws-doc-text]:not(.wsdoc__body--closed)')),
  focus: document.activeElement?.getAttribute('data-test') ?? '',
}))

const dots = (p) => p.$$eval('[data-test=qto-dot]', (els) => els.map((e) => {
  const svg = e.querySelector('svg')
  return {
    state: e.dataset.state,
    cls: svg?.getAttribute('class') ?? '',
    viewBox: svg?.getAttribute('viewBox') ?? '',
    nodes: [...(svg?.querySelectorAll('g.node title') ?? [])].map((t) => t.textContent),
    unsafe: svg ? svg.querySelectorAll('script, foreignObject, image, use, [onload], [onclick]').length : 0,
    externalHref: svg ? [...svg.querySelectorAll('[href], [*|href]')].map((a) => a.getAttribute('href') || a.getAttribute('xlink:href') || '').filter((h) => !h.startsWith('#')).length : 0,
    error: e.querySelector('[data-test=qto-dot-error-text]')?.textContent?.trim() ?? '',
    errorShown: Boolean(e.querySelector('[data-test=qto-dot-error]')),
    src: e.querySelector('[data-test=qto-dot-src]')?.textContent ?? '',
  }
}))

if (!existsSync(join(PUBLIC_DIR, '200.html'))) throw new Error(`no bundle at ${PUBLIC_DIR}: run nuxt generate first`)
const rules = renderedRules()
const workerRules = rules.filter((r) => r.source === WORKER_GLOB)
ok('the Hosting render has the Graphviz worker rule', workerRules.length === 1, rules.map((r) => r.source))
/* SPL-7596 R7 W1: a prefixed path is answered with the HTML shell, which keeps the page policy */
{
  const csp = (path) => headersFor(rules, path)['Content-Security-Policy'] ?? ''
  const prefixed = csp('/foo/_nuxt/graphviz-worker-x.js')
  ok('a prefixed /foo/_nuxt/graphviz-worker-x.js keeps the page policy (no wasm-unsafe-eval, frame-ancestors kept)',
    !/wasm-unsafe-eval/.test(prefixed) && /frame-ancestors 'none'/.test(prefixed), prefixed)
  ok('the real /_nuxt/graphviz-worker-x.js gets the worker policy', /wasm-unsafe-eval/.test(csp('/_nuxt/graphviz-worker-x.js')))
}
/* SPL-7596 R7 W4: the 490 KB gzip engine is never prefetched by the first screen */
for (const f of ['index.html', '200.html']) {
  const html = readFileSync(join(PUBLIC_DIR, f), 'utf8')
  ok(`${f} prefetches no Graphviz worker`, !/graphviz-worker/.test(html), (html.match(/<link[^>]*graphviz-worker[^>]*>/g) ?? []))
}
const server = await serve(rules)
const control = await serve(rules.filter((r) => r.source !== WORKER_GLOB))
const base = `http://127.0.0.1:${server.address().port}`
const controlBase = `http://127.0.0.1:${control.address().port}`
const browser = await launch()
try {
  {
    const { p, workers } = await page(browser, base)
    await openDoc(p, base, 'E2E no diagram', ['```bash\necho hi\n```', 'Plain text'])
    await p.waitForFunction(() => document.querySelectorAll('[data-test=ws-doc-para] [data-rendered=true]').length >= 2, { timeout: STEP }).catch(() => {})
    ok('a doc with no dot block draws nothing and starts no Graphviz worker',
      (await p.$$('[data-test=qto-dot]')).length === 0 && workers.length === 0, workers)

    await openDoc(p, base, 'E2E diagrams', ['Flow:\n\n```dot\n' + VALID + '\n```', '```graphviz\n' + BROKEN + '\n```'])
    ok('both blocks settle (drawn or failed)', await settled(p, 2))
    const [good, bad] = await dots(p)
    ok('a valid dot block is drawn as svg.qto-diagram with a viewBox',
      good?.state === 'ok' && /\bqto-diagram\b/.test(good.cls) && /^[\d.\s-]+$/.test(good.viewBox), good)
    ok('the drawing holds the graph\'s nodes', ['plan', 'build', 'ship', 'test'].every((n) => good?.nodes.includes(n)), good?.nodes)
    ok('the drawn SVG has no script, foreignObject, handler or external href', good?.unsafe === 0 && good?.externalHref === 0, good)
    ok('a broken block shows the error and its text, never a blank',
      bad?.state === 'error' && bad.errorShown && bad.error.length > 0, bad)
    ok('a broken block shows its source', bad?.src.includes('a -> -> b'), bad?.src)
    ok('the worker was fetched once', workers.length === 1, workers)
    const violations = await p.evaluate(() => window.__cspViolations)
    ok('no CSP violation on the page', violations.length === 0, violations)
    await p.click('[data-test=ws-doc-para] [data-test=qto-dot] svg')
    const zoomed = await p.waitForSelector('[data-test=doc-zoom][data-kind=svg] [data-test=doc-zoom-edit]', { timeout: STEP }).then(() => true, () => false)
    const big = await readDrawn(p)
    ok('desktop: a mouse click on the diagram enlarges it (SPL-7594), no editor', zoomed && big.read && !big.editing, big)
    await p.click('[data-test=doc-zoom-edit]').catch(() => {})
    await p.waitForSelector('[data-test=ws-doc-text]:focus', { timeout: STEP }).catch(() => {})
    const desk = await readDrawn(p)
    ok('desktop: the viewer\'s Edit opens the diagram\'s text for editing', desk.focus === 'ws-doc-text' && !desk.read, desk)
    await p.click('[data-test=ws-doc-text]')
    await p.evaluate(() => document.activeElement?.blur())
    /* the diagram's own paragraph, back in its read view: until it is, the first read paragraph on
       the page is another one further down, and a click there opens nothing (SPL-7835) */
    const text = await steadyPoint(p, '[data-test=ws-doc-para]:has([data-test=qto-dot] svg) [data-test=ws-doc-md] p')
    if (text) await p.mouse.click(text.x, text.y)
    await p.waitForSelector('[data-test=ws-doc-text]:focus', { timeout: STEP }).catch(() => {})
    const deskText = await readDrawn(p)
    ok('desktop: a mouse click on the paragraph\'s text still opens it for editing', Boolean(text) && deskText.focus === 'ws-doc-text', deskText)
    await p.close()
  }
  {
    const { p, workers } = await page(browser, base, PHONE)
    await openDoc(p, base, 'E2E phone diagram', ['Flow:\n\n```dot\n' + VALID + '\n```'])
    ok('phone 390x844: the block settles', await settled(p, 1))
    const [d] = await dots(p)
    ok('phone 390x844: the read view draws the diagram as on desktop',
      d?.state === 'ok' && /\bqto-diagram\b/.test(d.cls) && ['plan', 'build', 'ship', 'test'].every((n) => d.nodes.includes(n)), d)
    ok('phone 390x844: the Graphviz worker was fetched once', workers.length === 1, workers)
    const box = await (await p.$('[data-test=ws-doc-para] [data-test=qto-dot] svg')).boundingBox()
    await p.touchscreen.tap(box.x + box.width / 2, box.y + box.height / 2)
    const zoomed = await p.waitForSelector('[data-test=doc-zoom][data-kind=svg]', { timeout: STEP }).then(() => true, () => false)
    const big = await readDrawn(p)
    ok('phone 390x844: one tap on the diagram enlarges it (SPL-7594), no editor, no source box', zoomed && big.read && !big.editing && big.focus !== 'ws-doc-text', big)
    await p.tap('[data-test=doc-zoom-close]').catch(() => {})
    await p.waitForFunction(() => !document.querySelector('[data-test=doc-zoom]'), { timeout: STEP }).catch(() => {})
    /* SPL-7706 on the paragraph's text, beside the diagram */
    const text = await (await p.$('[data-test=ws-doc-para] [data-test=ws-doc-md] p')).boundingBox()
    const tap = () => p.touchscreen.tap(text.x + 8, text.y + text.height / 2)
    await new Promise((r) => setTimeout(r, 500))
    await tap()
    await frames(p)
    const one = await readDrawn(p)
    ok('phone 390x844: one tap on the paragraph leaves the diagram drawn (no editor, no source box)', one.read && !one.editing && one.focus !== 'ws-doc-text', one)
    /* a second tap after the double tap window is one more single tap: still read */
    await new Promise((r) => setTimeout(r, 500))
    await tap()
    await frames(p)
    const slow = await readDrawn(p)
    ok('phone 390x844: a second tap 500 ms later still leaves it drawn', slow.read && !slow.editing && slow.focus !== 'ws-doc-text', slow)
    /* two quick taps on the same spot, well after the taps above: a double tap */
    await new Promise((r) => setTimeout(r, 500))
    if (slow.read) {
      await tap()
      await tap()
    }
    await p.waitForSelector('[data-test=ws-doc-text]:focus', { timeout: STEP }).catch(() => {})
    const two = await readDrawn(p)
    ok('phone 390x844: a double tap opens the text for editing', two.focus === 'ws-doc-text' && !two.read, two)
    await p.close()
  }
  {
    const { p } = await page(browser, controlBase)
    await openDoc(p, controlBase, 'E2E control', ['```dot\n' + VALID + '\n```'])
    ok('CONTROL: the block settles', await settled(p, 1))
    const [c] = await dots(p)
    ok('CONTROL: under the pages\' policy the worker cannot compile WebAssembly: source + error shown, nothing drawn',
      c?.state === 'error' && c.errorShown && c.src.includes('plan -> build') && !c.cls, c)
    await p.close()
  }
} finally {
  await browser.close()
  server.close()
  control.close()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
