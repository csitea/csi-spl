// A member without notes.send (the visitor role, specs/025 section 14,
// SPL-9220) sends nothing from the message box; search in the same box works.
// Against the mock bundle. CONTROL: the same page with notes.send sends.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e visitor-composer
import { createRequire } from 'node:module'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const puppeteer = createRequire(import.meta.url)('puppeteer-core')
const results = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const BOX = '[data-test=top-bar-omnibox] textarea'
const SEND = '[data-test=top-bar-omnibox] [data-testid=send]'
const setRole = (p, role, permissions) => p.evaluate((role, permissions) => {
  const access = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('access')
  access.me = { humanId: 'HUM-1', role, roles: [role], tenantOwner: false, permissions, channelOrder: null }
}, role, permissions)
const blocked = (p) => p.waitForFunction((sel) => document.querySelector(sel)?.getAttribute('aria-disabled') === 'true', { timeout: 3000 }, SEND).then(() => true, () => false)

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: { width: 1400, height: 900 }, args: CHROME_LAUNCH_ARGS })
try {
  const p = await browser.newPage()
  await p.goto(server.base + '/channel/general', { waitUntil: 'networkidle2', timeout: Number(process.env.NAV_TIMEOUT ?? 60000) })
  await p.waitForSelector(BOX, { visible: true, timeout: 15000 })
  await p.type(BOX, 'visitor-probe')
  await setRole(p, 'tester', ['topics.read', 'docs.read', 'notes.send'])
  ok('CONTROL a tester can send', !(await blocked(p)))
  await setRole(p, 'visitor', ['topics.read', 'docs.read'])
  ok('a visitor cannot send', await blocked(p))
  await p.focus(BOX)
  await p.keyboard.press('Enter')
  await new Promise((r) => setTimeout(r, 500))
  const after = await p.evaluate((sel) => ({ box: document.querySelector(sel).value, posted: [...document.querySelectorAll('main *')].some((e) => !e.children.length && e.textContent.includes('visitor-probe')) }), BOX)
  ok('Enter posts nothing and keeps the text', after.box.includes('visitor-probe') && !after.posted, after)
  for (const [role, perms] of [['tester', ['topics.read', 'docs.read', 'notes.send']], ['visitor', ['topics.read', 'docs.read']]]) {
    await setRole(p, role, perms)
    await p.$eval(BOX, (el) => { el.focus(); el.select() })
    await p.keyboard.press('Backspace')
    await p.type(BOX, '/search hello')
    const open = await p.waitForSelector('[data-test=omnibox-search]:not([disabled])', { visible: true, timeout: 5000 }).then(() => true, () => false)
    const seen = await p.evaluate((sel) => ({ box: document.querySelector(sel)?.value, mode: Boolean(document.querySelector('[data-test=omnibox-mode]')), go: document.querySelector('[data-test=omnibox-search]')?.outerHTML.slice(0, 160) }), BOX)
    ok(`${role === 'tester' ? 'CONTROL ' : ''}a ${role} searches in the same box`, open, seen)
  }
} finally {
  await browser.close()
  await server.stop()
}
process.exit(results.length === 5 && results.every(Boolean) ? 0 : 1)
