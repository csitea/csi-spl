// SPL-1991 (owner HUM-10, t1 dbf2f39b, A on Q1-Q4): the Monitoring section's
// tabs - one list for the tab bar and these tests; each tab its own path.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  MONITORING_TABS,
  MONITORING_DEFAULT_PATH,
  monitoringLandingPath,
  visibleMonitoringTabs,
  monitoringTabFor,
  legacyMonitoringPath,
  monitoringStaff,
  monitoringMeWait,
  MONITORING_ME_WAIT_MS,
} from '../../src/utils/monitoring-tabs.mjs'
import { BOOT_READ_TIMEOUT_MS } from '../../src/utils/fetch-timeouts.mjs'
import { normalizeMe } from '../../src/utils/access.mjs'
import { importTs } from './lib/load-ts.mjs'
const { RAIL_TABS, RAIL_RETIRED, DEFAULT_RAIL_ORDER } = await importTs('src/utils/rail-order.ts')
import { MONITORING_TAB, routeForTab, tabForPath } from '../../src/utils/sidebar-tabs.mjs'
import { isSectionPage } from '../../src/utils/section-strip.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('monitoring tabs', () => {
  it('Lanes first (spec 153 3.35, SPL-6995), then Agents, Boxes, Events (SPL-3250), Tokens (spec 140), Topics (spec 153 3.10, SPL-4421); no Costs (SPL-3986)', () => {
    assert.deepEqual(MONITORING_TABS.map((t) => t.id), ['lanes', 'agents', 'boxes', 'events', 'tokens', 'topics', 'file-streams', 'invoices'])
    assert.deepEqual(MONITORING_TABS.map((t) => t.path), ['/monitoring/lanes', '/monitoring/agents', '/monitoring/boxes', '/monitoring/events', '/monitoring/tokens', '/monitoring/topics', '/monitoring/file-streams', '/monitoring/invoices'])
    /* the tab every reader sees, the landing of a reader with no rights known */
    assert.equal(MONITORING_DEFAULT_PATH, '/monitoring/agents')
    for (const t of MONITORING_TABS) {
      assert.equal(t.path, '/monitoring/' + t.id, 'a tab is its own path (D4)')
      assert.equal(t.labelKey, 'monitoring.tab.' + t.id.replace(/-/g, '_'), 'a key has no hyphen: file-streams -> file_streams')
      assert.equal(typeof t.operatorsOnly, 'boolean')
    }
  })
  it('Tokens (spec 140 4.1, SPL-2322) shows beside Agents and Boxes for an operator admin, never for anyone else', () => {
    assert.deepEqual(visibleMonitoringTabs({ operator: true }).map((t) => t.id), ['lanes', 'agents', 'boxes', 'events', 'tokens', 'topics', 'invoices'])
    /* CONTROL: a member who is not an operator admin, or not known yet, never sees it */
    assert.deepEqual(visibleMonitoringTabs().map((t) => t.id), ['agents', 'boxes', 'events'])
    assert.deepEqual(visibleMonitoringTabs({ operator: false }).map((t) => t.id), ['agents', 'boxes', 'events'])
  })
  it('no Costs tab (SPL-3986, owner HUM-10, t1 e0fec998, msg ed506f41): Costs lives in Reporting alone', () => {
    /* "The cost tab should be removed from the monitoring section, as it does exist already in the reporting section." */
    assert.ok(!visibleMonitoringTabs({ can: () => true, operator: true, staff: true }).some((t) => t.id === 'costs'), 'the bar never draws it')
    assert.ok(!MONITORING_TABS.some((t) => t.id === 'costs' || t.path === '/monitoring/costs'), 'not even a hidden row')
    const holds = (perms) => (p) => perms.includes(p)
    assert.deepEqual(visibleMonitoringTabs({ can: holds(['costs.read']) }).map((t) => t.id), ['agents', 'boxes', 'events'])
    assert.deepEqual(visibleMonitoringTabs({ operator: true, can: holds(['costs.read']) }).map((t) => t.id), ['lanes', 'agents', 'boxes', 'events', 'tokens', 'topics', 'invoices'])
    /* the old link still lands on Reporting -> Costs: the page is the redirect, off the bar */
    assert.match(read('src/pages/monitoring/costs/index.vue'), /<LegacyMonitoringRedirect \/>/)
    assert.equal(monitoringTabFor('/monitoring/costs'), null)
  })
  it('case 2: Events (SPL-3250) shows to everyone who saw the Event log rail section: every reader, operator or not, any permission', () => {
    const events = MONITORING_TABS.find((t) => t.id === 'events')
    assert.deepEqual({ ...events }, { id: 'events', path: '/monitoring/events', labelKey: 'monitoring.tab.events', operatorsOnly: false, ready: true })
    /* the rail tab it replaces had no gate (RAIL_TABS draws every tab to everyone), so neither has this one */
    for (const who of [undefined, {}, { operator: false }, { operator: true }, { can: () => false }, { operator: true, can: () => true }]) {
      assert.ok(visibleMonitoringTabs(who).some((t) => t.id === 'events'), JSON.stringify(who))
    }
    assert.equal(monitoringTabFor('/monitoring/events'), 'events')
    assert.equal(monitoringTabFor('/fi/monitoring/events'), 'events')
    assert.equal(isSectionPage('/monitoring/events'), true, 'a phone shows the section strip above it')
    /* case 3: the tab is the event log page itself, rows and Clear log, its own chunk */
    const page = read('src/pages/monitoring/events/index.vue')
    for (const tid of ['events-page', 'events-table', 'events-row', 'events-clear', 'events-load-more']) assert.match(page, new RegExp(`data-test="${tid}"`), tid)
    assert.match(page, /client\.clear\(\)/)
    assert.doesNotMatch(page, /<MobileBack|<SectionClose|feed-header/, 'the Monitoring page holds the header and the tab bar')
  })
  it('File streams (spec 160 3.5, SPL-3888, C18): staff only, never an operator who is neither owner nor admin', () => {
    const fs = MONITORING_TABS.find((t) => t.id === 'file-streams')
    assert.deepEqual({ ...fs }, { id: 'file-streams', path: '/monitoring/file-streams', labelKey: 'monitoring.tab.file_streams',
      operatorsOnly: false, staff: true, staffOnly: true, ready: true })
    const ids = (who) => visibleMonitoringTabs(who).map((t) => t.id)
    assert.ok(ids({ staff: true }).includes('file-streams'), 'owner or admin')
    assert.ok(ids({ operator: true, staff: true }).includes('file-streams'), 'an operator who is also staff')
    /* C18 CONTROL: an operator who is not staff sees Lanes (its operator rule) but not File streams */
    assert.ok(ids({ operator: true, staff: false }).includes('lanes'))
    for (const who of [undefined, { operator: true }, { operator: true, staff: false }, { staff: false }, { operator: false, can: () => true }]) {
      assert.equal(ids(who).includes('file-streams'), false, JSON.stringify(who))
    }
    assert.equal(monitoringTabFor('/monitoring/file-streams'), 'file-streams')
    assert.equal(monitoringTabFor('/fi/monitoring/file-streams'), 'file-streams')
  })
  it('Lanes (spec 153 3.2, SPL-3215, C15-C16) is ready; operator admins and, since row B6, a workspace\'s staff', () => {
    const lanes = MONITORING_TABS.find((t) => t.id === 'lanes')
    assert.deepEqual({ ...lanes }, { id: 'lanes', path: '/monitoring/lanes', labelKey: 'monitoring.tab.lanes', operatorsOnly: false, staff: true, operatorReader: true, ready: true })
    /* C16 CONTROL: not an operator admin nor staff, or not known yet, never sees it, costs.read or not */
    for (const who of [undefined, { operator: false }, { operator: false, can: () => true }, { operator: false, staff: false }]) {
      assert.ok(!visibleMonitoringTabs(who).some((t) => t.id === 'lanes'), JSON.stringify(who))
    }
    assert.equal(monitoringTabFor('/monitoring/lanes'), 'lanes')
    assert.equal(monitoringTabFor('/fi/monitoring/lanes'), 'lanes')
    /* Reporting keeps its own history tab (2.4): a different path and label key */
    assert.notEqual(lanes.labelKey, 'reporting.tab.lanes')
  })
  it('Topics (spec 153 3.10, SPL-4421, C45) is ready, after Lanes and Tokens (3.35), for the same readers as Lanes', () => {
    const topics = MONITORING_TABS.find((t) => t.id === 'topics')
    assert.deepEqual({ ...topics }, { id: 'topics', path: '/monitoring/topics', labelKey: 'monitoring.tab.topics', operatorsOnly: false, staff: true, ready: true })
    const ids = MONITORING_TABS.map((t) => t.id)
    assert.equal(ids.indexOf('topics'), ids.indexOf('tokens') + 1, 'right after Tokens (3.35: Lanes moved first)')
    /* C45 CONTROL: whoever sees Lanes sees Topics, and nobody else */
    for (const who of [undefined, {}, { operator: false }, { operator: true }, { staff: true }, { staff: false }, { operator: true, staff: false }, { operator: false, can: () => true }]) {
      const v = visibleMonitoringTabs(who).map((t) => t.id)
      assert.equal(v.includes('topics'), v.includes('lanes'), JSON.stringify(who))
    }
    assert.equal(monitoringTabFor('/monitoring/topics'), 'topics')
    assert.equal(monitoringTabFor('/fi/monitoring/topics'), 'topics')
  })
  it('Lanes (spec 153 3.6, row B6, SPL-3229, C26): a workspace owner or admin sees the tab, a plain member does not', () => {
    /* C26: staff false has no lanes; twin: staff true has it, and Tokens stays the operator's */
    assert.deepEqual(visibleMonitoringTabs({ staff: false }).map((t) => t.id), ['agents', 'boxes', 'events'])
    assert.deepEqual(visibleMonitoringTabs({ staff: true }).map((t) => t.id), ['lanes', 'agents', 'boxes', 'events', 'topics', 'file-streams'])
    assert.deepEqual(visibleMonitoringTabs({ operator: true, staff: false }).map((t) => t.id), ['lanes', 'agents', 'boxes', 'events', 'tokens', 'topics', 'invoices'])
    /* who is staff: the hub's pair, TenantOwner || Has(admin) anywhere in the role set (C25b, C26b) */
    const me = (body) => normalizeMe(body)
    assert.equal(monitoringStaff(me({ role: 'biz_owner', roles: ['biz_owner'], tenant_owner: true })), true, 'the owner')
    assert.equal(monitoringStaff(me({ role: 'admin', roles: ['admin'] })), true, 'an admin')
    assert.equal(monitoringStaff(me({ role: 'developer', roles: ['developer', 'admin'] })), true, 'C26b: admin as a second role')
    assert.equal(monitoringStaff(me({ role: 'developer', roles: ['developer'] })), false, 'C26: a plain developer')
    assert.equal(monitoringStaff(me({ role: 'developer' })), false, 'an old hub with no roles: the primary only')
    assert.equal(monitoringStaff(null), false, 'not known yet')
    /* the bar passes the rule (monitoring.vue) */
    assert.match(read('src/pages/monitoring.vue'), /staff: monitoringStaff\(access\.me\)/)
  })
  it('/monitoring lands on the first tab THIS reader sees (spec 153 3.35, SPL-6995): Lanes, else Agents', () => {
    /* owner HUM-10, t1 b9e4d0f4, msg 84c89759: "the first tab when opening of the monitoring should be the lanes tab" */
    const me = (body) => normalizeMe(body)
    const owner = { staff: monitoringStaff(me({ role: 'biz_owner', roles: ['biz_owner'], tenant_owner: true })) }
    assert.equal(monitoringLandingPath(owner), '/monitoring/lanes', 'a workspace owner')
    assert.equal(monitoringLandingPath({ staff: true }), '/monitoring/lanes', 'a workspace admin')
    assert.equal(monitoringLandingPath({ operator: true, staff: false }), '/monitoring/lanes', 'an operator admin')
    assert.equal(monitoringLandingPath({ operatorReader: true }), '/monitoring/lanes', "the operator workspace's product owner")
    /* CONTROL: a plain member does not see Lanes, so lands on Agents, never on a tab it cannot see */
    for (const who of [undefined, {}, { staff: false }, { operator: false, staff: false, operatorReader: false }, { can: () => true }]) {
      const at = monitoringLandingPath(who)
      assert.equal(at, '/monitoring/agents', JSON.stringify(who))
      assert.ok(visibleMonitoringTabs(who).some((t) => t.path === at), 'a tab this reader sees')
    }
    /* for every reader, the landing is the bar's own first tab */
    for (const who of [{}, { staff: true }, { operator: true }, { operatorReader: true }, { operator: true, staff: true }]) {
      assert.equal(monitoringLandingPath(who), visibleMonitoringTabs(who)[0].path, JSON.stringify(who))
    }
    /* the page lands after /v1/view/me answered (meRead), with the bar's own reader */
    const page = read('src/pages/monitoring.vue')
    assert.match(page, /watch\(\[\(\) => route\.path, meRead\], \(\[p, read\]\) => \{\n\s+if \(read && productPath\(p\) === '\/monitoring'\) void navigateTo\(localePath\(monitoringLandingPath\(who\.value\)\), \{ replace: true \}\)/)
    assert.match(page, /const tabs = computed\(\(\) => visibleMonitoringTabs\(who\.value\)\)/)
    assert.doesNotMatch(page, /MONITORING_DEFAULT_PATH/, 'no fixed landing tab')
  })
  it('an operator-only ready tab shows to operators only (Q3 A)', () => {
    const tokens = MONITORING_TABS.find((t) => t.id === 'tokens')
    assert.equal(tokens.operatorsOnly, true)
    assert.equal(tokens.ready, true)
    /* the filter rule itself: CONTROL that operator gates, and that ready gates */
    const rule = (tab, who) => tab.ready && (!tab.operatorsOnly || who.operator === true)
    assert.equal(rule(tokens, { operator: true }), true)
    assert.equal(rule(tokens, { operator: false }), false)
    assert.equal(rule({ ...tokens, ready: false }, { operator: true }), false)
  })
  it('monitoringTabFor: the tab a route is on, locale prefix or not; a detail page keeps its tab', () => {
    assert.equal(monitoringTabFor('/monitoring/agents'), 'agents')
    assert.equal(monitoringTabFor('/fi/monitoring/boxes'), 'boxes')
    assert.equal(monitoringTabFor('/monitoring/boxes/box-desk'), 'boxes')
    assert.equal(monitoringTabFor('/monitoring/agents/c-1%40tnk?x=1'), 'agents')
    assert.equal(monitoringTabFor('/monitoring'), null)
    assert.equal(monitoringTabFor('/monitoring/agentsx'), null)
    assert.equal(monitoringTabFor('/agents'), null)
  })
  it('each ready tab has its own page (its own chunk), and the parent holds a NuxtPage', () => {
    for (const t of visibleMonitoringTabs({ can: () => true })) assert.ok(existsSync(join(WUI, 'src/pages' + t.path + '/index.vue')), t.path)
    const parent = read('src/pages/monitoring.vue')
    assert.match(parent, /<NuxtPage \/>/)
    assert.match(parent, /data-test="monitoring-summary"/, 'the summary strip slot')
    assert.match(parent, /visibleMonitoringTabs\(/, 'the bar reads the one list')
  })
  it('every tab label, the title and the rail name are in every locale', () => {
    const dir = join(WUI, 'i18n/locales')
    const locales = ['bg', 'el', 'en', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']
    for (const loc of locales) {
      const cat = JSON.parse(readFileSync(join(dir, loc + '.json'), 'utf8'))
      const get = (key) => key.split('.').reduce((o, k) => (o == null ? o : o[k]), cat)
      for (const key of [...MONITORING_TABS.map((t) => t.labelKey), 'monitoring.title', 'monitoring.tabs_label', 'sidebar.monitoring']) {
        assert.equal(typeof get(key), 'string', loc + ': ' + key)
      }
    }
  })
})

describe('the Monitoring rail entry', () => {
  it('one rail tab, its own icon, opening /monitoring; Agents and Boxes went into it (SPL-2075)', () => {
    const tab = RAIL_TABS.find((t) => t.id === 'monitoring')
    assert.deepEqual({ ...tab }, { id: 'monitoring', icon: 'activity', labelKey: 'sidebar.monitoring' })
    /* owner fd5a2bf4: no Agents and no Boxes icon; the hub keeps both ids */
    assert.ok(!RAIL_TABS.some((t) => t.id === 'agents'))
    assert.ok(!RAIL_TABS.some((t) => t.id === 'boxes'))
    assert.ok(RAIL_RETIRED.includes('agents') && RAIL_RETIRED.includes('boxes'))
    assert.match(read('src/utils/uiIcons.ts'), /\n {2}activity: \[/)
    assert.equal(MONITORING_TAB, 'monitoring')
    assert.equal(routeForTab('monitoring'), '/monitoring')
    assert.equal(DEFAULT_RAIL_ORDER.at(-4), 'monitoring', 'before Reporting (spec 143 1.1), Expenses (SPL-4382) and Archive')
  })
  it('every Monitoring path selects the Monitoring rail tab and is a section page', () => {
    for (const p of ['/monitoring', '/monitoring/agents', '/monitoring/boxes', '/monitoring/costs', '/sv/monitoring/boxes', '/monitoring/boxes/box-desk', '/monitoring/agents/c-001%40box-a']) {
      assert.equal(tabForPath(p), 'monitoring', p)
    }
    for (const p of ['/monitoring', '/monitoring/agents', '/monitoring/boxes']) assert.equal(isSectionPage(p), true, p)
    /* SPL-2075: the old sections' paths are Monitoring's (they redirect) */
    for (const p of ['/agents', '/agents/c-001%40box-a', '/boxes', '/boxes/box-desk', '/fi/boxes']) assert.equal(tabForPath(p), 'monitoring', p)
    assert.equal(routeForTab('agents'), null)
    assert.equal(routeForTab('boxes'), null)
    /* a card is a drill-down: it keeps the Monitoring header and its Back */
    assert.equal(isSectionPage('/monitoring/boxes/box-desk'), false)
  })
})

describe('old Agents / Boxes links (SPL-2075)', () => {
  it('each lands on the matching Monitoring route, with or without a locale', () => {
    assert.equal(legacyMonitoringPath('/agents'), '/monitoring/agents')
    assert.equal(legacyMonitoringPath('/agents/'), '/monitoring/agents')
    assert.equal(legacyMonitoringPath('/agents/c-001%40box-a'), '/monitoring/agents/c-001%40box-a')
    assert.equal(legacyMonitoringPath('/boxes'), '/monitoring/boxes')
    assert.equal(legacyMonitoringPath('/fi/boxes/box-desk'), '/monitoring/boxes/box-desk')
    assert.equal(legacyMonitoringPath('/boxes/box-desk?r=hardware#box-people'), '/monitoring/boxes/box-desk')
    /* case 4 (SPL-3250): the Event log's deep link, its #<id> the caller's (LegacyMonitoringRedirect keeps route.hash) */
    assert.equal(legacyMonitoringPath('/events'), '/monitoring/events')
    assert.equal(legacyMonitoringPath('/sv/events/'), '/monitoring/events')
    assert.equal(legacyMonitoringPath('/events#42'), '/monitoring/events')
  })
  it('anything else is not an old link', () => {
    for (const p of ['/', '/monitoring/boxes', '/monitoring/events', '/people/HUM-1', '/boxes/a/b', '/agentsx', '/t/boxes', '/events/1', '/eventsx']) assert.equal(legacyMonitoringPath(p), null, p)
  })
  it('the four old pages are the redirect, and the cards live under Monitoring', () => {
    for (const f of ['agents/index', 'agents/[id]', 'boxes/index', 'boxes/[id]', 'events']) {
      assert.match(read(`src/pages/${f}.vue`), /<LegacyMonitoringRedirect \/>/, f)
    }
    const redirect = read('src/components/LegacyMonitoringRedirect.vue')
    assert.match(redirect, /onMounted\(/, 'client side: nuxt generate on static hosting runs no server redirect')
    assert.match(redirect, /query: route\.query, hash: route\.hash/, '?r= and the seat hash are kept')
    assert.match(read('src/pages/monitoring/agents/[id].vue'), /data-test="agent-message"/)
    assert.match(read('src/pages/monitoring/boxes/[id].vue'), /<BoxLoadBand v-if="!box\.browser"/)
  })
})

/* SPL-3397 (owner HUM-10, t1 1b4b6250, msg 97fd74b3): the tab bar reads as
   folder tabs with a 3D effect, the selected one raised above the others. */
describe('monitoring tab bar: 3D folder tabs', () => {
  const css = read('src/assets/css/main.css')
  /* the declarations of the top-level rule whose selector list is exactly `sel` */
  const rule = (sel) => {
    const esc = sel.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    const m = css.match(new RegExp(`^${esc}\\s*\\{([^}]*)\\}`, 'm'))
    assert.ok(m, `rule ${sel} exists`)
    return m[1]
  }
  it('every tab is a bordered folder tab with rounded top corners, behind on a muted fill', () => {
    const tab = rule('.monitoring-tab')
    assert.match(tab, /border:\s*1px solid var\(--color-border[a-z-]*\)/, 'a border on every side')
    assert.match(tab, /border-radius:\s*var\(--radius-sm\) var\(--radius-sm\) 0 0/, 'rounded top corners only')
    assert.match(tab, /background:\s*var\(--color-bg-2\)/, 'unselected tabs sit behind, muted')
  })
  it('the selected tab joins the panel below and is raised in front', () => {
    const on = rule('.monitoring-tab--active')
    assert.match(on, /background:\s*var\(--color-bg\)/, "the panel's own background")
    assert.match(on, /border-bottom-color:\s*var\(--color-bg\)/, 'no bottom border: it joins the panel')
    assert.match(on, /box-shadow:\s*var\(--tab-lift\)/, 'a shadow upward: it reads as in front')
    const vars = read('src/assets/css/variables.css')
    const lifts = [...vars.matchAll(/--tab-lift:\s*([^;]+);/g)].map((x) => x[1])
    assert.equal(lifts.length, 2, 'one lift per theme family, dark and light')
    for (const l of lifts) assert.match(l, /^0 -\d+px \d+px rgba\([^)]*\)$/, `upward, blurred, no spread, no inset: ${l}`)
    assert.match(on, /z-index:\s*[1-9]/, 'drawn over its neighbours')
    /* the bar aligns its tabs at the bottom (flex-end): the selected one stands taller */
    const top = (body) => Number((body.match(/padding-top:\s*(\d+)px/) || body.match(/padding:\s*(\d+)px/))[1])
    assert.ok(top(on) > top(rule('.monitoring-tab')), 'taller than the others')
  })
  it('both themes: the tab rules use theme tokens only, never a literal colour', () => {
    for (const sel of ['.monitoring-tab', '.monitoring-tab--active']) assert.doesNotMatch(rule(sel), /#[0-9a-f]{3,8}\b|rgba?\(/i, sel)
  })
  it('SPL-5396: no close X; each title gap is "Monitor" in the heading font, no px', () => {
    const page = read('src/pages/monitoring.vue')
    assert.doesNotMatch(page, /<SectionClose/, 'Monitoring closes on another section, not an X')
    assert.equal((page.match(/class="section-title-gap"/g) || []).length, 2, 'a gap before and after >>')
    assert.match(page, /data-test="monitoring-title-mark">\{\{ '>>' \}\}</)
    const gap = rule('.section-title-gap::before')
    assert.match(gap, /content:\s*"Monitor"/)
    assert.match(gap, /visibility:\s*hidden/)
    assert.match(gap, /font-size:\s*calc\(var\(--section-tab-fs\) \+ 1px\)/, 'the heading font size')
    assert.doesNotMatch(gap, /width:/, 'no magic width')
  })
  it('the selected tab is marked for assistive tech, and no :style binding (CSP)', () => {
    const page = read('src/pages/monitoring.vue')
    assert.match(page, /'monitoring-tab--active': active === tab\.id/)
    assert.match(page, /:aria-current="active === tab\.id \? 'page' : undefined"/)
    assert.doesNotMatch(page, /:style=/)
  })
})

/* SPL-7045 (spec 153 3.35, N2 of SPL-6995): /monitoring waits on the me read,
   but never forever: past the bound it lands on the tab of a reader whose me
   read failed (Agents) */
describe('monitoring me wait (SPL-7045)', () => {
  /* a timer the test fires by hand: [ms, fn] per set, cleared ones dropped */
  const fakeTimer = () => {
    const due = new Map()
    let n = 0
    return { due, set: (fn, ms) => { due.set(++n, [ms, fn]); return n }, clear: (id) => { due.delete(id) } }
  }
  const settled = async (p) => { let done = false; void p.then(() => { done = true }); for (let i = 0; i < 5; i++) await Promise.resolve(); return done }

  it('the bound is the boot read budget (BOOT_READ_TIMEOUT_MS, 10 s)', () => {
    assert.equal(MONITORING_ME_WAIT_MS, BOOT_READ_TIMEOUT_MS)
    assert.equal(MONITORING_ME_WAIT_MS, 10_000)
  })
  it('a me read that never answers: the wait ends at the bound, and the reader lands on Agents', async () => {
    const t = fakeTimer()
    const wait = monitoringMeWait(new Promise(() => {}), undefined, MONITORING_ME_WAIT_MS, t)
    assert.equal(await settled(wait), false, 'not before the bound')
    assert.deepEqual([...t.due.values()].map(([ms]) => ms), [MONITORING_ME_WAIT_MS])
    for (const [, fn] of t.due.values()) fn()
    assert.equal(await settled(wait), true, 'ends at the bound')
    assert.equal(await wait, false, 'resolves false: the read did not answer in time')
    assert.equal(monitoringLandingPath({ operator: false, staff: false, operatorReader: false, can: () => true }), '/monitoring/agents')
  })
  it('a me read that answers, or fails, ends the wait at once and clears the timer', async () => {
    for (const read of [Promise.resolve(), Promise.reject(new Error('me 500'))]) {
      const t = fakeTimer()
      const wait = monitoringMeWait(read, undefined, MONITORING_ME_WAIT_MS, t)
      assert.equal(await settled(wait), true)
      assert.equal(await wait, true)
      assert.equal(t.due.size, 0, 'timer cleared')
    }
  })
  it('the wait reuses boundedWait (utils/i18n-more-boot.mjs), no timer of its own', () => {
    const src = read('src/utils/monitoring-tabs.mjs')
    assert.match(src, /import \{ boundedWait \} from '\.\/i18n-more-boot\.mjs'/)
    assert.doesNotMatch(src, /Promise\.race/)
  })
  it('leaving the page (abort) clears the timer, and the wait never resolves', async () => {
    const t = fakeTimer()
    const ac = new AbortController()
    let answer
    const wait = monitoringMeWait(new Promise((r) => { answer = r }), ac.signal, MONITORING_ME_WAIT_MS, t)
    assert.equal(t.due.size, 1)
    ac.abort()
    assert.equal(t.due.size, 0, 'timer cleared on abort')
    answer()
    assert.equal(await settled(wait), false, 'a late answer sets nothing on a gone page')
  })
  it('a signal already aborted arms no timer', async () => {
    const t = fakeTimer()
    const ac = new AbortController()
    ac.abort()
    const wait = monitoringMeWait(Promise.resolve(), ac.signal, MONITORING_ME_WAIT_MS, t)
    assert.equal(t.due.size, 0)
    assert.equal(await settled(wait), false)
  })
  it('the page waits through monitoringMeWait with an abort on unmount, not on access.load() alone', () => {
    const page = read('src/pages/monitoring.vue')
    assert.match(page, /monitoringMeWait\(access\.load\(\), meWait\.signal\)/)
    assert.match(page, /onBeforeUnmount\(\(\) => meWait\.abort\(\)\)/)
    assert.doesNotMatch(page, /access\.load\(\)\.finally/)
  })
})
