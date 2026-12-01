// Spec 071 8.5 item 2 + 8.8.1 "WUI BoxLiveSnapshot" (SPL-6318 row T16a;
// owner HUM-10, t1 78f0138c: "the means to see the RAM and disk utilization
// rates on the boxes", the ACTUAL values as htop, df and du show them). The
// mock hub serves box-desk's newest sample and snapshot (mock-data.mjs:
// MOCK_BOX_STATS, MOCK_BOX_SNAPSHOTS); box-a has none.
//
//   L1 the box card's Now block: the htop header strip - CPU 23.4% with
//      user / sys / iowait, one bar per core (8), memory used / total (%)
//      with available, buffers and cache, swap, load 1 5 15, tasks, uptime
//   L2 the df -P table: Mount | Type | Used | Size | Available | Use%, every
//      mount, df's Used and Use% (/var 190 GiB of 200 GiB, 95%)
//   L3 du's top 10 with ITS OWN time (09:50, not the sample's 10:00), the
//      partial badge (3 unvisited on hover), a capped bucket as ">= X", the
//      unprivileged-scan note (2 skipped); a scan that read no directory
//      ({no_dirs: true}) still says why: none + the note
//   L4 details_redacted (spool.mock.box-snapshot {redacted: true}): the
//      muted note, no directory rows, no du time
//   L5 Monitoring > Boxes: box-desk's card carries the live snapshot, box-a's
//      (no sample) none
//   L6 the card's Refresh (tenant.settings): the snapshot redraws in place,
//      du's time is the refresh's, every bucket whole, no partial badge
//   L7 at 375 px: the card and the list never scroll sideways: the page,
//      every snapshot pane and its ancestors (the monitoring body clips
//      overflow-x, hiding a wide table from the page's scrollWidth) and
//      every table inside the viewport
//
// Spec 071 8.5 item 3 + 8.8.1 "WUI configured demotion & stale removal"
// (SPL-6318 row T16b), as the operator admin (the allocation's readers):
//   L8 Monitoring > Boxes: the summary table and box-desk's live snapshot
//      come before the allocation, which sits inside a collapsed
//      "Configured targets & allocation (planned, not live)" block, hidden
//      until opened; a box's own allocation reads "Configured (planned)"
//   L9 the daily facts (the card's and the box page's System and Hardware
//      panes) no longer draw the hello's free memory, swap or load
//      (mock-data.mjs: load 0.42 0.37 0.30), and say they are static daily
//      facts
//
// Red control: drop the Used column (BoxLiveSnapshot.vue) or ignore
// details_redacted (liveTopDirsOf in box-resources.mjs): L2 / L4 fail;
// `.bls__table { min-width: 720px }`: L7 fails; <MonitoringAllocation> back
// above <BoxSummaryTable> (index.vue): L8 fails; sys.load back in
// MonitoringBoxFacts.vue: L9 fails.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e box-live-snapshot
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { FLEET_OPERATOR_KEY } from '../../src/utils/fleet-load.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const NOW = '[data-test=box-now] [data-test=box-live]'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** Everything one live snapshot (under `root`) shows, as text. */
const readLive = (p, root) => p.evaluate((sel) => {
  const el = document.querySelector(sel)
  if (!el) return null
  const txt = (s) => (el.querySelector(s)?.textContent || '').replace(/\s+/g, ' ').trim()
  /* a cell of several spans, joined with one space (the bundle drops the
     whitespace between them) */
  const parts = (s) => [...(el.querySelector(s)?.children || [])].map((c) => (c.textContent || '').trim()).filter(Boolean).join(' ')
  const rows = (s) => [...el.querySelectorAll(s)].map((tr) => [...tr.querySelectorAll('td')].map((td) => (td.textContent || '').trim()))
  const badge = el.querySelector('[data-test=box-live-dirs-partial]')
  return {
    cpu: parts('[data-test=box-live-cpu]'),
    cores: el.querySelectorAll('[data-test=box-live-core]').length,
    mem: parts('[data-test=box-live-mem]'),
    swap: txt('[data-test=box-live-swap]'),
    load: txt('[data-test=box-live-load]'),
    tasks: txt('[data-test=box-live-tasks]'),
    uptime: txt('[data-test=box-live-uptime]'),
    takenAt: el.querySelector('[data-test=box-live-taken]')?.getAttribute('title') || '',
    dfHead: [...el.querySelectorAll('[data-test=box-live-disks] th')].map((th) => (th.textContent || '').trim()),
    mounts: rows('[data-test=box-live-mount]'),
    dirsTitle: txt('[data-test=box-live-dirs-title]'),
    dirsAt: el.querySelector('[data-test=box-live-dirs-title]')?.getAttribute('title') || '',
    partial: badge ? { text: (badge.textContent || '').trim(), title: badge.getAttribute('title') || '' } : null,
    dirs: rows('[data-test=box-live-dir]'),
    partialDirs: el.querySelectorAll('[data-test=box-live-dir][data-partial="1"]').length,
    unreadable: txt('[data-test=box-live-dirs-unreadable]'),
    redacted: txt('[data-test=box-live-dirs-redacted]'),
  }
}, root)

/* the page AND the snapshot: a monitoring body clips overflow-x, so the
   page's scrollWidth alone cannot see a too-wide table. Every snapshot pane,
   its ancestors and each of its tables must fit the viewport. */
const xOverflow = (p) => p.evaluate(() => {
  const vw = window.innerWidth
  const bad = []
  if (document.scrollingElement.scrollWidth > vw + 1) bad.push(`page ${document.scrollingElement.scrollWidth}`)
  for (const pane of document.querySelectorAll('[data-test=box-live]')) {
    for (let e = pane; e && e !== document.body; e = e.parentElement) {
      if (e.scrollWidth > e.clientWidth + 1) bad.push(`${e.tagName.toLowerCase()}.${e.className} ${e.scrollWidth}>${e.clientWidth}`)
    }
    for (const t of pane.querySelectorAll('table')) {
      const r = t.getBoundingClientRect()
      if (r.right > vw + 1 || r.left < -1) bad.push(`table.${t.className} ${Math.round(r.left)}..${Math.round(r.right)} of ${vw}`)
    }
  }
  return bad
})

async function open(vp, path, { snapKnob = null, operator = false } = {}) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message || e)))
  await setPageViewport(p, vp)
  await p.evaluateOnNewDocument((k, opKey, op) => {
    try {
      localStorage.removeItem('spool.mock.me')
      localStorage.removeItem('spool.mock.box-refresh')
      if (k) localStorage.setItem('spool.mock.box-snapshot', JSON.stringify(k)); else localStorage.removeItem('spool.mock.box-snapshot')
      if (op) localStorage.setItem(opKey, '1'); else localStorage.removeItem(opKey)
    } catch { /* private mode */ }
  }, snapKnob, FLEET_OPERATOR_KEY, operator)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  return { p, errors }
}

async function card() {
  console.log('-- 1440x900: box-desk\'s card')
  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes/box-desk')
  await p.waitForSelector(`${NOW} [data-test=box-live-dir]`, { timeout: NAV_TIMEOUT })
  const v = await readLive(p, NOW)
  ok('L1 htop: CPU total with usr / sys / iowait', /^23\.4% usr 17\.1% · sys 4\.9% · iowait 1\.4%$/.test(v.cpu), v.cpu)
  ok('L1 htop: one bar per core', v.cores === 8, v.cores)
  ok('L1 htop: memory used / total (%), available, buffers, cache', v.mem === '12 GiB / 32 GiB (38%) Available 20 GiB · Buffers 1.0 GiB · Cache 6.0 GiB', v.mem)
  ok('L1 htop: swap used / total', v.swap === '512 MiB / 4.0 GiB', v.swap)
  ok('L1 htop: load 1 5 15 against the CPUs', v.load === '1.25 · 0.90 · 0.70 (1.25 / 8)', v.load)
  ok('L1 htop: tasks, threads, running, live agents', v.tasks === '312 total, 1480 threads, 2 running · Live agents: 1', v.tasks)
  ok('L1 htop: uptime as htop prints it', v.uptime === '3d 02:05:06', v.uptime)
  ok('L1 the snapshot\'s ISO time on hover', v.takenAt === '2026-09-18T10:00:00Z', v.takenAt)
  ok('L2 df -P columns: Mount | Type | Used | Size | Available | Use%', JSON.stringify(v.dfHead) === JSON.stringify(['Mount', 'Type', 'Used', 'Size', 'Available', 'Use%']), v.dfHead)
  ok('L2 every mount with df\'s Used and Use%', JSON.stringify(v.mounts) === JSON.stringify([
    ['/', 'ext4', '50 GiB', '100 GiB', '50 GiB', '50%'],
    ['/var', 'xfs', '190 GiB', '200 GiB', '10 GiB', '95%'],
  ]), v.mounts)
  ok('L3 du: its own time, not the sample\'s', v.dirsAt === '2026-09-18T09:50:00Z' && /^Top 10 directories \(du · taken .+, \d+[smhd] ago\)$/.test(v.dirsTitle), { at: v.dirsAt, title: v.dirsTitle })
  ok('L3 du: the partial badge, unvisited on hover', Boolean(v.partial) && v.partial.text === 'partial (time-capped)' && /^3 directories/.test(v.partial.title), v.partial)
  ok('L3 du: ten rows, largest first, a capped bucket as >= X', v.dirs.length === 10 && v.dirs[0][0] === '/var/lib/docker' && v.dirs[0][2] === '≥ 70 GiB'
    && v.partialDirs === 1 && v.dirs[1][0] === '/srv/data', v.dirs.slice(0, 2))
  ok('L3 du: the unprivileged-scan note', v.unreadable === 'Unprivileged scan: 2 root-only directories skipped.', v.unreadable)
  ok('L3 du: no redacted note', v.redacted === '', v.redacted)
  ok('L1-L3 no page errors', errors.length === 0, errors)

  console.log('-- the card\'s Refresh')
  await p.waitForSelector('[data-test=box-now] [data-test=box-refresh]', { timeout: NAV_TIMEOUT })
  await p.click('[data-test=box-now] [data-test=box-refresh]')
  await p.waitForFunction((sel) => /^12\.5%/.test(document.querySelector(`${sel} [data-test=box-live-cpu]`)?.textContent?.trim() || ''), { timeout: 10000 }, NOW).catch(() => null)
  const r = await readLive(p, NOW)
  ok('L6 Refresh redraws the htop strip in place', /^12\.5% usr 9\.5% · sys 2\.5% · iowait 0\.5%$/.test(r.cpu) && r.cores === 8 && r.takenAt !== '2026-09-18T10:00:00Z', { cpu: r.cpu, at: r.takenAt })
  ok('L6 du\'s time is the refresh\'s, every bucket whole', r.dirsAt === r.takenAt && r.partial === null && r.partialDirs === 0 && r.dirs[0][2] === '75 GiB', { at: r.dirsAt, partial: r.partial, top: r.dirs[0] })
  ok('L6 no page errors', errors.length === 0, errors)
  await p.close()
}

async function redacted() {
  console.log('-- 1440x900: the hub withholds the paths (details_redacted)')
  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes/box-desk', { snapKnob: { redacted: true } })
  await p.waitForSelector(`${NOW} [data-test=box-live-dirs]`, { timeout: NAV_TIMEOUT })
  const v = await readLive(p, NOW)
  ok('L4 the redacted note in place of the table', v.redacted === 'Directory details are shown to the box\'s operator or owner admin.', v.redacted)
  ok('L4 no directory rows, no du time, no badge', v.dirs.length === 0 && v.dirsAt === '' && v.dirsTitle === 'Top 10 directories (du)' && v.partial === null, v)
  ok('L4 the htop strip and df table stay', v.cores === 8 && v.mounts.length === 2, { cores: v.cores, mounts: v.mounts.length })
  ok('L4 no page errors', errors.length === 0, errors)
  await p.close()
}

/* Spec 071 T13b (SPL-6990, owner t1 78f0138c "hide them like the directory
   paths"): the same reader gets no network facts on the roster
   (network_redacted): the Static host facts card and the box page's Network
   row and pane say who may see them, and no address is drawn. */
const NET_NOTE = 'Network details are shown to the box\'s operator or owner admin.'
const NET_IPS = /192\.0\.2\.10|198\.51\.100\.7|192\.0\.2\.53/
async function networkRedacted() {
  console.log('-- 1440x900: the hub withholds the network facts (network_redacted)')
  const lst = await open({ width: 1440, height: 900 }, '/monitoring/boxes', { snapKnob: { redacted: true } })
  const card = '[data-test=monitoring-box-facts][data-box=box-desk]'
  await lst.p.waitForSelector(`${card} [data-test=mbf-network-redacted]`, { timeout: NAV_TIMEOUT }).catch(() => null)
  const cardNet = await lst.p.$eval(`${card} [data-test=mbf-network]`, (e) => (e.textContent || '').replace(/\s+/g, ' ').trim()).catch(() => '')
  ok('L4b the card\'s Network: the note, no address', cardNet.includes(NET_NOTE) && !NET_IPS.test(cardNet), cardNet)
  ok('L4b the card\'s OS stays', /trixie/.test(await lst.p.$eval(`${card} [data-test=mbf-os]`, (e) => e.textContent || '').catch(() => '')))
  ok('L4b list: no page errors', lst.errors.length === 0, lst.errors)
  await lst.p.close()

  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes/box-desk', { snapKnob: { redacted: true } })
  await p.waitForSelector('[data-test=box-resource-network]', { timeout: NAV_TIMEOUT })
  const sum = await p.$eval('[data-test=box-resource-sum-network]', (e) => (e.textContent || '').trim()).catch(() => '')
  ok('L4b the Network row sums it as the note', sum === NET_NOTE, sum)
  await p.click('[data-test=box-resource-network]')
  await p.waitForSelector('[data-test=box-stats-network-redacted]', { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  const pane = await p.$eval('[data-test=box-stats-pane]', (e) => (e.textContent || '').replace(/\s+/g, ' ').trim()).catch(() => '')
  ok('L4b the Network pane: the note, no address', pane.includes(NET_NOTE) && !NET_IPS.test(pane) && !(await p.$('[data-test=box-stats-network]')), pane)
  ok('L4b box page: no page errors', errors.length === 0, errors)
  await p.close()
}

async function noDirs() {
  console.log('-- 1440x900: the scan could read no directory')
  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes/box-desk', { snapKnob: { no_dirs: true } })
  await p.waitForSelector(`${NOW} [data-test=box-live-dirs-none]`, { timeout: NAV_TIMEOUT })
  const v = await readLive(p, NOW)
  ok('L3 no rows: none, and still the unprivileged-scan note', v.dirs.length === 0 && v.unreadable === 'Unprivileged scan: 2 root-only directories skipped.', { dirs: v.dirs.length, unreadable: v.unreadable })
  ok('L3 no rows: no page errors', errors.length === 0, errors)
  await p.close()
}

async function list() {
  console.log('-- 1440x900: Monitoring > Boxes')
  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes')
  const desk = '[data-test=monitoring-box][data-box=box-desk] [data-test=box-live]'
  await p.waitForSelector(`${desk} [data-test=box-live-mount]`, { timeout: NAV_TIMEOUT })
  const v = await readLive(p, desk)
  ok('L5 box-desk\'s card carries its live snapshot', v.cores === 8 && v.mounts.length === 2 && v.dirs.length === 10, { cores: v.cores, mounts: v.mounts.length, dirs: v.dirs.length })
  const a = await p.$('[data-test=monitoring-box][data-box=box-a] [data-test=box-live]')
  ok('L5 box-a (no sample): none', a === null)
  ok('L5 no page errors', errors.length === 0, errors)
  await p.close()
}

async function phone() {
  console.log('-- 375x812 phone')
  for (const path of ['/monitoring/boxes/box-desk', '/monitoring/boxes']) {
    const { p, errors } = await open({ width: 375, height: 812 }, path)
    await p.waitForSelector('[data-test=box-live] [data-test=box-live-dir]', { timeout: NAV_TIMEOUT })
    const shown = await p.$eval('[data-test=box-live] [data-test=box-live-disks] table', (e) => e.getBoundingClientRect().width > 0)
    ok(`L7 ${path}: the df table is drawn`, shown)
    const over = await xOverflow(p)
    ok(`L7 ${path}: no sideways scroll, page, snapshot pane or its tables`, over.length === 0, over)
    ok(`L7 ${path}: no page errors`, errors.length === 0, errors)
    await p.close()
  }
}

/* the hello's 24-hour values as the mock serves them (mock-data.mjs) */
const STALE_LABELS = ['Free memory', 'Swap used', 'Load (1, 5, 15 min)']
const STALE_LOAD = '0.42 0.37 0.30'
const STATIC_AGE = /^Static host facts \(daily · reported .+ ago\)$/

/** The terms (dt) and text of a facts list; null when absent. */
const factsOf = (p, sel) => p.evaluate((s) => {
  const el = document.querySelector(s)
  if (!el) return null
  return { terms: [...el.querySelectorAll('dt')].map((d) => (d.textContent || '').trim()), text: (el.textContent || '').replace(/\s+/g, ' ').trim() }
}, sel)
const stale = (f) => !f || STALE_LABELS.some((l) => f.terms.includes(l)) || f.text.includes(STALE_LOAD)

async function configured() {
  console.log('-- 1440x900: Monitoring > Boxes as the operator admin')
  const { p, errors } = await open({ width: 1440, height: 900 }, '/monitoring/boxes', { operator: true })
  const desk = '[data-test=monitoring-box][data-box=box-desk]'
  /* the allocation wherever it is drawn: L8 itself checks where */
  await p.waitForSelector('[data-test=monitoring-allocation]', { timeout: NAV_TIMEOUT })
  await p.waitForSelector(`${desk} [data-test=box-live] [data-test=box-live-mount]`, { timeout: NAV_TIMEOUT })
  await p.waitForSelector(`${desk} [data-test=mbf-allocation]`, { timeout: NAV_TIMEOUT })
  const order = await p.evaluate((d) => {
    const alloc = document.querySelector('[data-test=monitoring-allocation]')
    const before = (sel) => {
      const el = document.querySelector(sel)
      return Boolean(el) && Boolean(el.compareDocumentPosition(alloc) & Node.DOCUMENT_POSITION_FOLLOWING)
    }
    const cards = [...document.querySelectorAll('[data-test=monitoring-box]')]
    return {
      table: before('[data-test=box-summary]'),
      live: before(`${d} [data-test=box-live]`),
      cards: cards.length > 0 && cards.every((c) => Boolean(c.compareDocumentPosition(alloc) & Node.DOCUMENT_POSITION_FOLLOWING)),
    }
  }, desk)
  ok('L8 the summary table, box-desk\'s live snapshot and every box card come before the allocation', order.table && order.live && order.cards, order)
  const block = () => p.evaluate(() => {
    const d = document.querySelector('[data-test=boxes-configured]')
    const a = d && d.querySelector('[data-test=monitoring-allocation]')
    return {
      tag: d ? d.tagName.toLowerCase() : '',
      open: d ? d.open : null,
      summary: (d?.querySelector(':scope > summary')?.textContent || '').trim(),
      /* a closed <details> keeps its content's layout boxes in Chrome
         (content-visibility: hidden), so getClientRects cannot see it */
      shown: Boolean(a) && a.checkVisibility(),
    }
  })
  const shut = await block()
  ok('L8 the allocation sits in a collapsed "Configured targets & allocation (planned, not live)" block, hidden',
    shut.tag === 'details' && shut.open === false && shut.summary === 'Configured targets & allocation (planned, not live)' && !shut.shown, shut)
  if (await p.$('[data-test=boxes-configured-summary]')) await p.click('[data-test=boxes-configured-summary]')
  await p.waitForFunction(() => Boolean(document.querySelector('[data-test=monitoring-allocation]')?.checkVisibility()), { timeout: 10000 }).catch(() => null)
  const opened = await block()
  ok('L8 opened, the allocation shows', opened.open === true && opened.shown, opened)
  const own = await p.$eval(`${desk} [data-test=mbf-allocation] h4`, (e) => (e.textContent || '').trim())
  ok('L8 a box\'s own allocation reads Configured (planned)', own === 'Configured (planned)', own)

  const hw = await factsOf(p, `${desk} [data-test=mbf-hardware]`)
  const sys = await factsOf(p, `${desk} [data-test=mbf-system]`)
  ok('L9 the card\'s facts: no free memory, swap or load from the daily hello', !stale(hw) && !stale(sys) && !(await p.$(`${desk} [data-test=mbf-load]`)), { hw: hw?.terms, sys: sys?.terms })
  ok('L9 the card\'s facts keep the static ones (CPU model, hostname)', /Example CPU/.test(hw?.text || '') && /desk-01/.test(sys?.text || ''), { hw: hw?.text, sys: sys?.text })
  const age = await p.$eval(`${desk} [data-test=monitoring-box-facts-age]`, (e) => (e.textContent || '').trim())
  ok('L9 the card\'s facts say they are static daily facts', STATIC_AGE.test(age), age)
  ok('L8-L9 no page errors', errors.length === 0, errors)
  await p.close()
}

async function staleOnCard() {
  for (const [r, sel] of [['hardware', '[data-test=box-stats-hw-snapshot]'], ['system', '[data-test=box-stats-system]']]) {
    console.log(`-- 1440x900: box-desk's ${r} pane`)
    const { p, errors } = await open({ width: 1440, height: 900 }, `/monitoring/boxes/box-desk?r=${r}`)
    await p.waitForSelector(sel, { timeout: NAV_TIMEOUT })
    const f = await factsOf(p, sel)
    ok(`L9 ${r} pane: no free memory, swap or load from the daily hello`, !stale(f), f?.terms)
    const age = await p.$eval('[data-test=box-stats-facts-age]', (e) => (e.textContent || '').trim())
    ok(`L9 ${r} pane: the facts say they are static daily facts`, STATIC_AGE.test(age), age)
    ok(`L9 ${r} pane: no page errors`, errors.length === 0, errors)
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  await card()
  await redacted()
  await networkRedacted()
  await noDirs()
  await list()
  await phone()
  await configured()
  await staleOnCard()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
