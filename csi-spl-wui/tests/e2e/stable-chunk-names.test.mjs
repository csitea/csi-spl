// SPL-9967: the generated bundle starts from its merged import map, and a tab
// that is open during a release still recovers. Real browser, mock tenant, HTTP
// cache on. A server in front of the bundle plays the release: the roadmap
// page's file gets a new name in the map and its old name answers 404.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/stable-chunk-names.test.mjs
import { createServer } from 'node:http'
import puppeteer from 'puppeteer-core'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
const BASE = (process.env.BASE_URL || '').replace(/\/+$/, '')
if (!BASE) throw new Error('stable-chunk-names: set BASE_URL to a generated bundle')
let failed = 0
const ok = (name, pass, ev) => { if (!pass) failed++; console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}`, pass ? '' : JSON.stringify(ev)) }
const get = async (path) => (await fetch(BASE + path)).text()

const { imports } = JSON.parse(/<script type="importmap">(.*?)<\/script>/.exec(await get('/200.html'))[1])
const files = [...new Set(Object.values(imports))].filter((f) => f.endsWith('.js'))
ok('200.html maps every script, "#entry" too', files.length > 300 && imports['#entry'], files.length)
const texts = await Promise.all(files.map(async (f) => [f, await get(f)]))
const OLD = texts.find(([, t]) => t.includes('"roadmap-page"') || t.includes('`roadmap-page`'))?.[0]
if (!OLD) throw new Error('no script file holds the roadmap page')
const NEW = OLD.replace(/\.js$/, 'R2.js')

const site = { release: 1, asked: [] }
const server = createServer(async (req, res) => {
  const path = req.url.split('?')[0]
  site.asked.push([site.release, path])
  // the old name fails from the start: the tab did not fetch it before the release
  if (path === OLD) return res.writeHead(404).end()
  const up = await fetch(BASE + (path === NEW ? OLD : req.url))
  const type = up.headers.get('content-type') || ''
  let body = Buffer.from(await up.arrayBuffer())
  if (site.release === 2 && /html/.test(type)) body = Buffer.from(body.toString().replaceAll(OLD, NEW))
  const keep = path.startsWith('/_nuxt/') && up.status === 200 && !path.startsWith('/_nuxt/builds/')
  res.writeHead(up.status, { 'content-type': type, 'cache-control': keep ? 'public, max-age=31536000, immutable' : 'public, max-age=0, must-revalidate' })
  res.end(body)
})
await new Promise((r) => server.listen(0, '127.0.0.1', r))
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  const p = await browser.newPage()
  await p.evaluateOnNewDocument(() => { try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* about:blank */ } })
  const go = (to) => p.evaluate((t) => { document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(t).catch(() => {}) }, to)
  await p.goto(`http://127.0.0.1:${server.address().port}/channel/general`)
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: 60000 })
  await p.waitForNetworkIdle({ idleTime: 1000, timeout: 30000 })
  await p.evaluate(() => { window.__tab = 1 })
  site.release = 2
  await go('/lobby')
  await p.waitForFunction(() => location.pathname === '/lobby', { timeout: 30000 })
  ok('after the release the open tab goes on', await p.evaluate(() => window.__tab === 1))
  await go('/roadmap')
  await p.waitForFunction(() => window.__tab === undefined && document.querySelector('[data-testid=sidebar-rail]'), { timeout: 30000 })
  await go('/roadmap')
  await p.waitForSelector('[data-test=roadmap-page]', { timeout: 30000 })
  ok('a file the release replaced reloads the tab, then opens', site.asked.some(([r, f]) => r === 2 && f === NEW))
  const first = new Set(site.asked.filter(([r]) => r === 1).map(([, f]) => f))
  const again = site.asked.filter(([r, f]) => r === 2 && f !== OLD && /^\/_nuxt\/[^/]+$/.test(f) && first.has(f))
  ok('no file the release kept is downloaded again', again.length === 0, again.slice(0, 5))
} finally {
  await browser.close()
}
process.exit(failed ? 1 : 0)
