// SPL-959: the arrival hops of a tenant host (utils/tenant-host-boot.mjs).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { reactive, ref, nextTick } from 'vue'

import { activeElsewhere, bootTenantHost, hostAnswers } from '../../src/utils/tenant-host-boot.mjs'
import { classifyHref } from '../../src/utils/link-target.mjs'

const SITE = 'https://app.example'
const PUB = { siteUrl: SITE, tenant: 't1', apiBase: 'https://api.app.example' }
const U = '0b8a6a52-6c1e-4f5e-9d1e-2c7b7f5e8a11'
const MEMBER_T1 = { tenants: [{ tenant_id: 't1' }, { tenant_id: 'northwind' }] }

function rig(href, { claims = MEMBER_T1, locateTo = '', locateOk = Boolean(locateTo), state = 'in', down = [], hub = {}, loaded } = {}) {
  const u = new URL(href)
  const replaced = []
  const fetched = []
  const probed = []
  const timers = []
  const hostsDown = new Set(down)
  const hostAsks = []
  const win = {
    location: { href, pathname: u.pathname, search: u.search, hash: u.hash, replace: (x) => replaced.push(x) },
    setTimeout: (fn, ms) => timers.push({ fn, ms }),
  }
  const fetchFn = async (url, opts) => {
    if (url.endsWith('/build.json')) {
      probed.push({ url, opts })
      /* a host that is not provisioned yet: NXDOMAIN / refused by the CSP */
      if (hostsDown.has(new URL(url).hostname)) throw new TypeError('Failed to fetch')
      return { ok: true, type: 'opaque' }
    }
    /* GET /v1/view/host/<t>: `hub` holds what the hub says per workspace of the
       caller; any other name, and everybody signed out, gets a refusal */
    const asked = /\/v1\/view\/host\/([^/]+)$/.exec(url)
    if (asked) {
      hostAsks.push({ url, opts })
      const says = session.state === 'in' ? hub[asked[1]] : ''
      return { ok: Boolean(says), status: says ? 200 : 404, json: async () => (says ? { tenant: asked[1], host: says } : { error: 'not_found' }) }
    }
    fetched.push({ url, opts })
    return { ok: locateOk, status: locateOk ? 200 : 404, json: async () => (locateTo ? { tenant: locateTo } : {}) }
  }
  const session = reactive({ state, claims })
  const notMember = ref({ tenant: '', home: '' })
  const page = u.hostname === 'app.example' ? 't1' : u.hostname.split('.')[0]
  bootTenantHost({ pub: PUB, page, session, notMember, win, fetchFn, href: loaded })
  return { replaced, fetched, probed, hostAsks, hub, timers, hostsDown, notMember, session }
}
const settle = async () => { for (let i = 0; i < 5; i++) { await nextTick(); await new Promise((r) => setTimeout(r, 0)) } }

describe('tenant-host boot', () => {
  it('apex + ?tenant=<t> hops to t with the same path (the sign-in return)', async () => {
    const r = rig(SITE + '/issues?issue=SPL-3&tenant=northwind', { state: 'loading' })
    await settle()
    assert.deepEqual(r.replaced, ['https://northwind.app.example/issues?issue=SPL-3'])
    assert.equal(r.probed[0].url, 'https://northwind.app.example/build.json')
    assert.equal(r.probed[0].opts.mode, 'no-cors')
  })
  it('apex old topic link of another tenant: locate, then that host, same path', async () => {
    const r = rig(`${SITE}/channel/general?topic=${U}`, { locateTo: 'northwind' })
    await settle()
    assert.equal(r.fetched[0].url, `https://api.app.example/v1/view/locate/${U}`)
    assert.equal(r.fetched[0].opts.credentials, 'include')
    assert.deepEqual(r.replaced, [`https://northwind.app.example/channel/general?topic=${U}`])
  })
  it('CONTROL: an apex topic of t1 itself stays; an issue link is never located', async () => {
    const a = rig(`${SITE}/t/${U}`, { locateTo: 't1' })
    const b = rig(`${SITE}/issues?issue=SPL-12`, { locateTo: 'northwind' })
    await settle()
    assert.deepEqual(a.replaced, [])
    assert.deepEqual(b.replaced, [])
    assert.equal(b.fetched.length, 0)
  })
  it('apex, not a member of t1: the last used tenant host', async () => {
    const r = rig(SITE + '/', { claims: { tenants: [{ tenant_id: 'globex' }, { tenant_id: 'northwind', last_active_at: '2026-09-26T10:00:00Z' }] } })
    await settle()
    assert.deepEqual(r.replaced, ['https://northwind.app.example/'])
  })
  it('a tenant host the viewer is not a member of: "not a member", no hop, no data', async () => {
    const r = rig('https://globex.app.example/issues', { claims: { tenants: [{ tenant_id: 't1' }] } })
    await settle()
    assert.deepEqual(r.replaced, [])
    assert.deepEqual(r.notMember.value, { tenant: 'globex', home: 'https://app.example/', pending: '' })
  })
  it('waits for the session: nothing happens while signed out', async () => {
    const r = rig('https://globex.app.example/', { claims: { tenants: [{ tenant_id: 't1' }] }, state: 'out' })
    await settle()
    assert.equal(r.notMember.value.tenant, '')
    r.session.state = 'in'
    await settle()
    assert.equal(r.notMember.value.tenant, 'globex')
  })
  it('047 B5: a paid tenant whose host is not up yet - the sign-in return stays on the apex (login usable)', async () => {
    const r = rig(SITE + '/login?tenant=w1paid1', { state: 'out', claims: {}, down: ['w1paid1.app.example'] })
    await settle()
    assert.deepEqual(r.replaced, [])
    assert.equal(r.notMember.value.tenant, '', 'nothing covers the sign-in page while signed out')
  })
  it('047 B5: signed in, host not up: "being prepared", no hop into NXDOMAIN; it hops once the host answers', async () => {
    const r = rig(SITE + '/login?tenant=w1paid1', { state: 'out', claims: {}, down: ['w1paid1.app.example'] })
    await settle()
    r.session.claims = { tenants: [{ tenant_id: 'w1paid1' }] }
    r.session.state = 'in'
    await settle()
    assert.deepEqual(r.replaced, [])
    assert.deepEqual(r.notMember.value, { tenant: 'w1paid1', home: '', pending: 'w1paid1.app.example' })
    assert.equal(r.timers.length, 1)
    assert.equal(r.timers[0].ms, 30000)
    // still down: the retry schedules the next one
    await r.timers.shift().fn()
    assert.deepEqual(r.replaced, [])
    assert.equal(r.timers.length, 1)
    // the host is provisioned (and the CSP re-deploy admits it)
    r.hostsDown.clear()
    await r.timers.shift().fn()
    assert.deepEqual(r.replaced, ['https://w1paid1.app.example/'])
  })
  it('047 B5: right after a native sign-in the claims name t but no tenants list - t is the home', async () => {
    const r = rig(SITE + '/', { claims: { t: 'b5paid1' }, down: ['b5paid1.app.example'] })
    await settle()
    assert.deepEqual(r.notMember.value, { tenant: 'b5paid1', home: '', pending: 'b5paid1.app.example' })
  })
  /* SPL-9407: a hidden workspace is not in the CSP, so its probe is refused for ever (`down`) */
  const HID = 'ws-hidden-01'
  const HID_HOST = `${HID}.app.example`
  const HID_ONLY = { tenants: [{ tenant_id: HID }] }
  it('SPL-9407: the hub says ready: the hop goes although the page cannot reach the host, and does not try', async () => {
    const r = rig(SITE + '/', { claims: HID_ONLY, down: [HID_HOST], hub: { [HID]: 'ready' } })
    await settle()
    assert.deepEqual(r.replaced, [`https://${HID_HOST}/`])
    assert.equal(r.hostAsks[0].url, `https://api.app.example/v1/view/host/${HID}`)
    assert.equal(r.hostAsks[0].opts.credentials, 'include')
    assert.equal(r.probed.length, 0, 'no probe the CSP would refuse')
    assert.equal(r.notMember.value.tenant, '')
  })
  it('SPL-9407: the hub says waiting: the waiting page; the hop when the hub says ready', async () => {
    const r = rig(SITE + '/', { claims: HID_ONLY, down: [HID_HOST], hub: { [HID]: 'waiting' } })
    await settle()
    assert.deepEqual(r.replaced, [])
    assert.deepEqual(r.notMember.value, { tenant: HID, home: '', pending: HID_HOST })
    await r.timers.shift().fn()
    assert.deepEqual(r.replaced, [])
    r.hub[HID] = 'ready'
    await r.timers.shift().fn()
    assert.deepEqual(r.replaced, [`https://${HID_HOST}/`])
    assert.equal(r.timers.length, 0)
  })
  it('SPL-9407: a mapped host that answers is up even while the hub still says waiting', async () => {
    const r = rig(SITE + '/', { claims: HID_ONLY, hub: { [HID]: 'waiting' } })
    await settle()
    assert.deepEqual(r.replaced, [`https://${HID_HOST}/`])
  })
  for (const [name, path, want] of [
    ['the page asked for', `/issues?issue=SPL-3&tenant=${HID}`, '/issues?issue=SPL-3'],
    ['the sign-in page: its ?redirect=', `/login?tenant=${HID}&redirect=%2Fissues`, '/issues'],
    ['the sign-in page in a locale, no ?redirect=: that home', `/fi/login?tenant=${HID}`, '/fi/'],
    ['CONTROL: a ?redirect= off the site is not followed', `/login?tenant=${HID}&redirect=%2F%2Fevil.example`, '/'],
  ]) {
    it(`SPL-9407: signed out with ?tenant=, then signed in (a member of the apex too): ${name}`, async () => {
      const r = rig(SITE + path, { state: 'out', claims: {}, down: [HID_HOST], hub: { [HID]: 'ready' } })
      await settle()
      assert.deepEqual(r.replaced, [])
      assert.equal(r.notMember.value.tenant, '')
      r.session.claims = { tenants: [{ tenant_id: 't1' }, { tenant_id: HID }] }
      r.session.state = 'in'
      await settle()
      assert.deepEqual(r.replaced, [`https://${HID_HOST}${want}`])
    })
  }
  it('SPL-9407: a prerendered page whose address has lost its query by now: ?tenant= is read from the address as loaded', async () => {
    const claims = { tenants: [{ tenant_id: 't1' }, { tenant_id: HID }] }
    const opts = { claims, down: [HID_HOST], hub: { [HID]: 'ready' } }
    const r = rig(SITE + '/', { ...opts, loaded: `${SITE}/issues?tenant=${HID}#x` })
    const control = rig(SITE + '/', opts)
    await settle()
    assert.deepEqual(r.replaced, [`https://${HID_HOST}/issues#x`])
    assert.deepEqual(control.replaced, [], 'CONTROL: the stripped address alone names no workspace')
  })
  it('SPL-9407: ?tenant= of a workspace the viewer is not in: stays, and says nothing about it', async () => {
    const r = rig(`${SITE}/?tenant=${HID}`, { claims: { tenants: [{ tenant_id: 't1' }] }, down: [HID_HOST] })
    await settle()
    assert.deepEqual(r.replaced, [])
    assert.equal(r.notMember.value.tenant, '')
    assert.equal(r.timers.length, 0)
  })
  it('SPL-9407: the browser\'s own fetch is called as a plain function (Chrome: "Illegal invocation" otherwise), for locate and host', async () => {
    const real = globalThis.fetch
    const urls = []
    globalThis.fetch = async function (url) {
      if (this !== undefined && this !== globalThis) throw new TypeError('Illegal invocation')
      urls.push(url)
      return { ok: true, json: async () => (url.includes('/locate/') ? { tenant: HID } : { tenant: HID, host: 'ready' }) }
    }
    try {
      const replaced = []
      const win = { location: { href: `${SITE}/t/${U}`, pathname: `/t/${U}`, search: '', hash: '', replace: (x) => replaced.push(x) } }
      bootTenantHost({ pub: PUB, page: 't1', session: reactive({ state: 'in', claims: MEMBER_T1 }), notMember: ref({ tenant: '', home: '' }), win })
      await settle()
      assert.deepEqual(urls, [`https://api.app.example/v1/view/locate/${U}`, `https://api.app.example/v1/view/host/${HID}`])
      assert.deepEqual(replaced, [`https://${HID_HOST}/t/${U}`])
    } finally {
      globalThis.fetch = real
    }
  })
  it('activeElsewhere: t only without a tenants list; CONTROL: the page tenant, a list or a bad id give nothing', () => {
    assert.equal(activeElsewhere({ t: 'b5paid1' }, 't1'), 'b5paid1')
    assert.equal(activeElsewhere({ t: 't1' }, 't1'), '')
    assert.equal(activeElsewhere({ t: 'b5paid1', tenants: [{ tenant_id: 't1' }] }, 't1'), '')
    assert.equal(activeElsewhere({ t: 'Bad Id!' }, 't1'), '')
    assert.equal(activeElsewhere(null, 't1'), '')
  })
  it('CONTROL: a hop to the apex tenant is never probed (the apex always answers)', async () => {
    const r = rig('https://globex.app.example/', { claims: { tenants: [{ tenant_id: 't1' }] } })
    await settle()
    assert.equal(r.probed.length, 0)
  })
  it('hostAnswers: a response of any kind is up; a thrown fetch or a bad url is down', async () => {
    assert.equal(await hostAnswers('https://a.app.example/x?y=1', async (u) => { assert.equal(u, 'https://a.app.example/build.json'); return { type: 'opaque' } }), true)
    assert.equal(await hostAnswers('https://a.app.example/', async () => { throw new TypeError('Failed to fetch') }), false)
    assert.equal(await hostAnswers('not a url', async () => ({})), false)
  })
  it('turns the link rule on: a same-env tenant host is internal', () => {
    rig(SITE + '/', { state: 'out' })
    assert.equal(classifyHref('https://northwind.app.example/x', SITE).internal, true)
  })

  it('r34-01: the session goes in, out, in - the hop happens once', async () => {
    const r = rig(SITE + '/', { claims: { tenants: [{ tenant_id: 'northwind' }] } })
    await settle()
    assert.deepEqual(r.replaced, ['https://northwind.app.example/'])
    r.session.state = 'out'
    await settle()
    r.session.state = 'in'
    await settle()
    assert.deepEqual(r.replaced, ['https://northwind.app.example/'], 'a second sign-in does not hop again')
  })
  it('r34-01: a locate that answers 404 is unknown, even when its body names another tenant', async () => {
    const r = rig(`${SITE}/t/${U}`, { locateTo: 'northwind', locateOk: false })
    await settle()
    assert.equal(r.fetched.length, 1)
    assert.deepEqual(r.replaced, [])
  })
  it('r34-01: a locate leaves no probe timer pending', async () => {
    const realSet = globalThis.setTimeout
    const realClear = globalThis.clearTimeout
    const armed = []
    const cleared = new Set()
    globalThis.setTimeout = (fn, ms, ...a) => { const h = realSet(fn, ms, ...a); if (ms === 8000) armed.push(h); return h }
    globalThis.clearTimeout = (h) => { cleared.add(h); return realClear(h) }
    try {
      const r = rig(`${SITE}/t/${U}`, { locateTo: 't1' })
      await settle()
      assert.equal(r.fetched.length, 1)
      assert.equal(armed.length, 1, 'locate arms one probe timer')
      assert.ok(armed.every((h) => cleared.has(h)), 'every probe timer is cleared')
    } finally {
      globalThis.setTimeout = realSet
      globalThis.clearTimeout = realClear
      for (const h of armed) realClear(h)
    }
  })

  it('r3-07: hostAnswers reads a host that never answers as down after timeoutMs', async () => {
    const calls = []
    assert.equal(await hostAnswers('https://a.app.example/', hang(calls), { timeoutMs: 5 }), false)
    assert.ok(calls[0][1].signal, 'the probe carries an abort signal')
  })
})

/* a fetch that never answers, but honours init.signal like the real one */
const hang = (calls = []) => (url, init = {}) => {
  calls.push([url, init])
  return new Promise((_, reject) => {
    if (init.signal) init.signal.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')))
  })
}

/* c7b6e8db option 5: the "being prepared" page shows to a demo visitor and to
   a buyer alike, so it never says "payment" (a demo nobody pays for got
   "about 30 minutes after the payment", prd 2026-10-07 15:39Z), and it keeps
   the time estimate and the {host} slot. Stems of the old payment words, per
   locale. */
const PAY_STEMS = /payment|paid|плащан|πληρωμ|pago|maks[eu]|תשלום|apmokėj|maksāj|плаќањ|betal|płatn|plat[aă]|оплат|platb|plaćan|ödem/i
const LOCALES = new URL('../../i18n/locales/', import.meta.url)
const preparing = (f) => JSON.parse(readFileSync(new URL(f, LOCALES), 'utf8')).tenant_host.preparing
const prepOk = (v) => typeof v === 'string' && v.includes('{host}') && v.includes('30') && !PAY_STEMS.test(v)

describe('tenant_host.preparing in every locale', () => {
  const files = readdirSync(LOCALES).filter((f) => f.endsWith('.json'))
  it('19 locales: {host}, a 30-minute estimate, no payment wording', () => {
    assert.equal(files.length, 19)
    for (const f of files) assert.ok(prepOk(preparing(f)), `${f}: ${preparing(f)}`)
  })
  it('CONTROL: the old paid-only wording fails the guard', () => {
    assert.equal(prepOk('Your workspace address {host} is being prepared — usually about 30 minutes after the payment.'), false)
    assert.equal(prepOk('Адрес вашего рабочего пространства {host} готовится — обычно около 30 минут после оплаты.'), false)
    assert.equal(prepOk('The address is not ready yet, usually within about 30 minutes.'), false, 'no {host}')
  })
})
