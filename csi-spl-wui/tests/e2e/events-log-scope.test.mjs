// Spec 162 B8 (E3, E6; C26, C27 in the page; SPL-6766): the scope switch of
// Monitoring -> Events, Mine | Workspace | System, and the origin links.
//
// The mock bundle, signed in with 4 Mine events, phone 360x800 (touch) and
// desktop 1440x900, each:
//   1 a plain member sees no switch; ?log=system opens Mine, not System
//   2 a workspace admin sees Mine and Workspace, no System; Workspace sets
//     ?log=workspace and shows the workspace rows with their kind label and
//     plain component origin, and no Clear log
//   3 an admin of the operator workspace opens ?log=system: the System rows,
//     a warn row marked, the issue origin links /issues?issue=SPL-12, the
//     topic origin /t/<uuid>, a component origin is plain text
//   4 Delete selected on System asks first; OK removes the row and the log's
//     log.deleted row shows (spec 162 3.1)
//   5 Mine: a /t/<uuid> route links the topic, /settings is plain text (C27)
//   6 no sideways scroll on any of them
//   7 spec 162 T5 (C42; SPL-6819): on System the error group row shows its
//     count, fingerprint (16 hex on hover), first seen, the person and the
//     issue link; the non-error rows show none of them, the failover row
//     although the mock gives it group fields (on a phone those cells are
//     not drawn). Red control: a page that reads the group fields on any row
// The red controls of C26 and C27 are the unit ones
// (tests/unit/event-log-scope.test.mjs, event-origin.test.mjs).
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/events-log-scope.test.mjs   # what CI does
//   OUT=<dir> ... also writes a screenshot per step
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const MOCK_SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'person@example.com', t: 'mock' })
const UUID = '0b4e7c1a-2d3f-4a5b-8c6d-7e8f9a0b1c2d'
const json = (status, body) => ({ status, contentType: 'application/json', body: JSON.stringify(body) })
const MINE = [
  { id: 4, error_id: 'e-4', at: '2026-11-20T08:00:00Z', received_at: '2026-11-20T08:00:01Z', source: 'wui', status: 500, message: 'event 4', route: '/t/' + UUID },
  { id: 3, error_id: 'e-3', at: '2026-11-20T07:00:00Z', received_at: '2026-11-20T07:00:01Z', source: 'wui', status: 404, message: 'event 3', route: '/settings' },
  { id: 2, error_id: 'e-2', at: '2026-11-20T06:00:00Z', received_at: '2026-11-20T06:00:01Z', source: 'api', status: 500, message: 'event 2', route: '/issues/SPL-12' },
  { id: 1, error_id: 'e-1', at: '2026-11-20T05:00:00Z', received_at: '2026-11-20T05:00:01Z', source: 'hub', status: 0, message: 'event 1', route: '/lobby' },
]
function answer(req) {
  const u = new URL(req.url())
  if (!u.pathname.startsWith('/api/v1/auth/')) return null
  const path = u.pathname.slice('/api/v1/auth/'.length)
  if (path === 'session' && req.method() === 'GET') {
    return json(200, {
      v: 1, p: 'password', sub: 'person@example.com', email: 'person@example.com', name: 'FirstName LastName',
      hum: 'HUM-4', t: 't1', iat: 1, exp: 4102444800, preferred_locale: null, diagnostics_enabled: false,
      active_tenant: 't1', tenants: [{ tenant_id: 't1', role: 'owner' }],
    })
  }
  if (path === 'providers') return json(200, { providers: [], native: true })
  if (path === 'events') return json(200, { events: MINE, next_before: 0 })
  return json(404, { error: 'not_found' })
}

/* who reads: the mock /v1/view/me role, and the operator workspace's admin switch */
const MEMBER = { me: { role: 'member', permissions: ['topics.read'] }, operator: false }
const ADMIN = { me: { role: 'admin', permissions: ['topics.read'] }, operator: false }
const OPERATOR = { me: { role: 'admin', permissions: ['topics.read'] }, operator: true }

async function open(browser, base, vp, path, who) {
  const p = await browser.newPage()
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument((session, me, op) => {
    try {
      localStorage.setItem('spool.mock.session', session)
      localStorage.setItem('spool.mock.me', me)
      if (op) localStorage.setItem('spool.mock.operator_admin', '1')
      else localStorage.removeItem('spool.mock.operator_admin')
    } catch { /* first document */ }
  }, MOCK_SESSION, JSON.stringify(who.me), who.operator)
  await p.setViewport({ width: vp.w, height: vp.h, isMobile: vp.mobile, hasTouch: vp.mobile, deviceScaleFactor: 1 })
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    const a = answer(req)
    if (a) req.respond(a).catch(() => {})
    else req.continue().catch(() => {})
  })
  await p.goto(base + path, { waitUntil: 'networkidle2' })
  await p.waitForSelector('[data-test=events-page]', { timeout: 15000 })
  await sleep(1500)
  return p
}

/* what the reader sees */
const seen = (p) => p.evaluate(() => {
  const vis = (e) => {
    if (!e) return false
    const r = e.getBoundingClientRect()
    const cs = getComputedStyle(e)
    return cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 0 && r.height > 0
  }
  const se = document.scrollingElement || document.documentElement
  const cells = (sel) => [...document.querySelectorAll(sel)].map((e) => e.textContent.trim())
  return {
    search: location.search,
    switch: vis(document.querySelector('[data-test=events-scopes]')),
    scopes: [...document.querySelectorAll('[data-test^=events-scope-]')].map((e) => e.getAttribute('data-test').slice('events-scope-'.length)),
    pressed: document.querySelector('[data-test^=events-scope-][aria-pressed=true]')?.getAttribute('data-test') || '',
    rows: document.querySelectorAll('[data-test=events-row]').length,
    mineCells: document.querySelectorAll('[data-test=events-route]').length,
    kinds: cells('[data-test=events-kind]'),
    origins: cells('[data-test=events-origin]'),
    links: [...document.querySelectorAll('[data-test=events-origin-link]')].map((a) => a.getAttribute('href') || ''),
    warn: document.querySelectorAll('tr.events-row--warn').length,
    clear: vis(document.querySelector('[data-test=events-clear]')),
    error: document.querySelector('[data-test=events-error]')?.textContent.trim() || '',
    sideways: se.scrollWidth - innerWidth,
    /* spec 162 T5: each row's group cells, by row id */
    groups: [...document.querySelectorAll('[data-test=events-row]')].map((tr) => {
      const txt = (sel) => tr.querySelector(sel)?.textContent.trim() || ''
      const shown = ['n', 'first', 'person', 'issue'].filter((c) => {
        const td = tr.querySelector('[data-test=events-group-' + c + ']')
        return td && td.textContent.trim() !== '' && vis(td)
      })
      return {
        id: tr.id, kind: txt('[data-test=events-kind]'), n: txt('[data-test=events-group-n]'),
        fp: tr.querySelector('[data-test=events-group-fp]')?.getAttribute('title') || '',
        first: txt('[data-test=events-group-first]'), person: txt('[data-test=events-group-person]'),
        issue: tr.querySelector('[data-test=events-group-issue-link]')?.getAttribute('href') || '', shown,
      }
    }),
  }
})

async function shot(p, name) {
  if (OUT) await p.screenshot({ path: join(OUT, name + '.png'), fullPage: false }).catch(() => {})
}

async function tap(p, sel, phone) {
  if (phone) await p.tap(sel)
  else await p.click(sel)
}

async function member(browser, base, vp, name) {
  const p = await open(browser, base, vp, '/monitoring/events?log=system', MEMBER)
  try {
    const s = await seen(p)
    await shot(p, name + '-1-member')
    ok(`${name} 1: a plain member sees no switch; ?log=system reads Mine`, !s.switch && s.scopes.length === 0 && s.rows === 4 && s.mineCells === 4 && s.kinds.length === 0, s)
    ok(`${name} 6: member, no sideways scroll`, s.sideways <= 0, s.sideways)
    /* C27 in the page: /t/<uuid> and /issues/SPL-12 link, /settings and /lobby are text */
    ok(`${name} 5: Mine links its topic and issue routes, /settings stays text`,
      s.links.length === 2 && s.links.some((h) => h.endsWith('/t/' + UUID)) && s.links.some((h) => h.includes('/issues?issue=SPL-12')), s.links)
  } finally {
    await p.close()
  }
}

async function admin(browser, base, vp, name, phone) {
  const p = await open(browser, base, vp, '/monitoring/events', ADMIN)
  try {
    let s = await seen(p)
    ok(`${name} 2: a workspace admin sees Mine and Workspace, no System`, s.switch && s.scopes.join() === 'mine,workspace' && s.pressed === 'events-scope-mine', s)
    await tap(p, '[data-test=events-scope-workspace]', phone)
    await p.waitForSelector('[data-test=events-kind]', { timeout: 10000 }).catch(() => {})
    await sleep(400)
    s = await seen(p)
    await shot(p, name + '-2-workspace')
    ok(`${name} 2: Workspace sets ?log=workspace and shows its rows, no Clear log`,
      s.search.includes('log=workspace') && s.pressed === 'events-scope-workspace' && s.rows === 3 && s.kinds.includes('Member invited') && !s.clear, s)
    ok(`${name} 2: a component origin is plain text`, s.links.length === 0 && s.origins.includes('members'), s.origins)
    ok(`${name} 6: workspace, no sideways scroll`, s.sideways <= 0, s.sideways)
  } finally {
    await p.close()
  }
}

async function operator(browser, base, vp, name, phone) {
  const p = await open(browser, base, vp, '/monitoring/events?log=system', OPERATOR)
  try {
    await p.waitForSelector('[data-test=events-kind]', { timeout: 10000 }).catch(() => {})
    let s = await seen(p)
    await shot(p, name + '-3-system')
    ok(`${name} 3: an operator admin opens ?log=system: three switches, the System rows`,
      s.scopes.join() === 'mine,workspace,system' && s.pressed === 'events-scope-system' && s.rows === 3 && s.kinds.includes('Role failover') && s.warn === 1, s)
    ok(`${name} 3: issue and topic origins link, a component one is text`,
      s.links.length === 2 && s.links.some((h) => h.includes('/issues?issue=SPL-12')) && s.links.some((h) => h.endsWith('/t/' + UUID)) && s.origins.includes('lease/main/orchestrator'), s)
    ok(`${name} 6: system, no sideways scroll`, s.sideways <= 0, s.sideways)
    const g = s.groups.find((r) => r.id === '22') || {}
    ok(`${name} 7: C42 the group row shows n, its fingerprint, first seen, the person and the issue link`,
      g.n === '1003f9a0c1d' && g.fp === '3f9a0c1d2e4b5a6f' && g.first.startsWith('2026-11-18') && g.person === 'HUM-3'
        && g.issue.includes('/issues?issue=SPL-77') && g.shown.length === 4, g)
    const other = s.groups.filter((r) => r.id !== '22')
    ok(`${name} 7: C42 a non-error row shows no group field, the failover row with group fields included`,
      other.length === 2 && other.every((r) => !r.n && !r.fp && !r.first && !r.person && !r.issue && r.shown.length === 0), other)
    await tap(p, '[data-test=events-row-check]', phone)
    await sleep(300)
    await tap(p, '[data-test=events-bulk-delete]', phone)
    await p.waitForSelector('[data-testid=events-delete-confirm-confirm]', { visible: true, timeout: 5000 }).catch(() => {})
    const asked = Boolean(await p.$('[data-testid=events-delete-confirm-confirm]'))
    if (asked) await tap(p, '[data-testid=events-delete-confirm-confirm]', phone)
    await p.waitForFunction(() => [...document.querySelectorAll('[data-test=events-kind]')].some((e) => e.textContent.includes('Entries deleted')), { timeout: 8000 }).catch(() => {})
    s = await seen(p)
    ok(`${name} 4: Delete selected asks first, the row leaves, log.deleted shows`,
      asked && s.rows === 3 && s.kinds[0] === 'Entries deleted' && !s.kinds.includes('Role failover'), { asked, ...s })
  } finally {
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  for (const [vp, name] of [[{ w: 360, h: 800, mobile: true }, 'phone-360'], [{ w: 1440, h: 900, mobile: false }, 'desktop-1440']]) {
    await member(browser, server.base, vp, name)
    await admin(browser, server.base, vp, name, vp.mobile)
    await operator(browser, server.base, vp, name, vp.mobile)
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
