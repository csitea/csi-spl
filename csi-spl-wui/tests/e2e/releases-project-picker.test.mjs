// B-7 (spec 143 releases-projects.md section 7, row B-7, SPL-5853): the
// project drop box, the repo pills and the URL on /reporting/releases,
// against the mock bundle (two projects, the second with two repos), at
// 1440x900 and 390x844:
//   P1 the default project: the drop box shows it, the URL stays clean,
//      no repo pills (one repo);
//   P2 pick the second project: ?project= in the URL, its commits, the repo
//      pills with counts, the repo name on rows, Unreleased > 0;
//   P3 reload keeps the pick;
//   P4 a repo pill filters to that repo and goes into the URL;
//   P5 Back undoes the repo pick, Back again the project pick;
//   P6 a stale ?project= or ?repo= falls back to the default, no error;
//   P7 the label cloud after a switch with a kind picked shows the NEW
//      project's counts (equal to a fresh read with no pick), not the old.
//   P8 SPL-9811 (owner t1 88cf7e74, "since day 0"): the fifth pill, Since
//      day 0, reads every mock commit (100 days, 4800) where 90 days reads
//      fewer, per day = 4800 / 101 days (day 0 and today counted), the list
//      keeps its page of 100; ?range=day0 in the URL, reload keeps it, Back
//      returns to 90 days, an unknown ?range= falls back to 7 days;
//   P9 at 360x740 in every locale the five range pills fit the width and
//      the Since day 0 pill's text is not clipped, no sideways scroll.
// RED CONTROL (SPL-9811): the bundle of origin/master has no day0 pill and
// fails P8 and P9.
// RED CONTROL (row B-7): drop project and repo from the cloud's cache key
// in pages/reporting/releases.vue (`const key = base + ...` without the
// project): P7 fails, the cloud keeps the old project's counts.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e releases-project-picker
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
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

const SIZES = [
  { width: 1440, height: 900, touch: false },
  { width: 390, height: 844, touch: true },
]
const SHOP = 'web-shop'
const SHOP_WUI = 'example/web-shop-wui'

async function open(browser, base, { width, height, touch }) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width, height, isMobile: touch, hasTouch: touch })
  await p.goto(base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
    localStorage.setItem('spool.mock.me', JSON.stringify({ role: 'admin', permissions: [] }))
  })
  return { ctx, p }
}

const goto = async (p, url) => {
  await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=releases-commit]', { visible: true, timeout: 20000 })
}
/* the page as a reader sees it */
const view = (p) => p.evaluate(() => {
  const all = (sel) => [...document.querySelectorAll(sel)]
  const q = new URLSearchParams(location.search)
  return {
    project: q.get('project'), repo: q.get('repo'),
    select: document.querySelector('[data-test=releases-project]')?.value ?? null,
    repoPills: all('[data-test^=releases-repo-]').map((e) => [e.getAttribute('data-test').slice('releases-repo-'.length), Number(e.getAttribute('data-count')), e.getAttribute('aria-pressed')]),
    subjects: all('[data-test=releases-commit-subject]').map((e) => e.textContent.trim()),
    rowRepos: [...new Set(all('[data-test=releases-commit-repo]').map((e) => e.textContent.trim()))].sort(),
    unreleased: document.querySelector('[data-test=releases-kpi-unreleased-value]')?.textContent.trim() ?? null,
    kinds: Object.fromEntries(all('[data-test^=releases-kind-]').map((e) => [e.getAttribute('data-test').slice('releases-kind-'.length), Number(e.getAttribute('data-count'))])),
    error: !!document.querySelector('[data-test=releases-error]'),
    wide: document.scrollingElement.scrollWidth - document.scrollingElement.clientWidth,
  }
})
const until = (p, fn, arg) => p.waitForFunction(fn, { timeout: 15000 }, arg).then(() => true, () => false)
const shopShown = (p) => until(p, () => [...document.querySelectorAll('[data-test=releases-commit-subject]')].some((e) => e.textContent.includes('shop change')))
const settle = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
const kindPill = (k) => `[data-test=releases-kind-${k}]`

async function run(p, base, tag) {
  const page = base + '/reporting/releases'
  await goto(p, page)
  let v = await view(p)
  ok(`P1 ${tag}: the drop box shows the default project, the URL stays clean`, v.select === 'spool' && v.project === null && v.repo === null, [v.select, v.project, v.repo])
  ok(`P1 ${tag}: a one-repo project shows no repo pills or repo names`, v.repoPills.length === 0 && v.rowRepos.length === 0, v.repoPills)

  await p.select('[data-test=releases-project]', SHOP)
  const shown = await shopShown(p)
  await until(p, () => document.querySelectorAll('[data-test^=releases-repo-]').length === 2)
  await settle(p)
  v = await view(p)
  ok(`P2 ${tag}: the pick goes into the URL and reads its commits`, shown && v.project === SHOP && v.subjects.every((s) => s.includes('shop change')), [v.project, v.subjects.slice(0, 2)])
  ok(`P2 ${tag}: two repo pills with counts`, v.repoPills.length === 2 && v.repoPills.every(([, n]) => n > 0), v.repoPills)
  ok(`P2 ${tag}: rows name their repo`, v.rowRepos.join() === 'web-shop-api,web-shop-wui', v.rowRepos)
  ok(`P2 ${tag}: the Unreleased card counts commits no tag carries`, Number(v.unreleased) > 0, v.unreleased)
  ok(`P2 ${tag}: no sideways scroll`, v.wide <= 0, v.wide)

  await goto(p, p.url())
  v = await view(p)
  ok(`P3 ${tag}: reload keeps the pick`, v.select === SHOP && v.project === SHOP && v.repoPills.length === 2, [v.select, v.project])

  await p.click('[data-test=releases-repo-web-shop-wui]')
  const one = await until(p, () => {
    const r = [...document.querySelectorAll('[data-test=releases-commit-repo]')].map((e) => e.textContent.trim())
    return r.length > 0 && r.every((x) => x === 'web-shop-wui')
  })
  v = await view(p)
  ok(`P4 ${tag}: a repo pill filters to that repo, in the URL`, one && v.repo === SHOP_WUI && v.project === SHOP, [v.repo, v.rowRepos])

  await p.goBack()
  const back1 = await until(p, () => !new URLSearchParams(location.search).get('repo') && document.querySelectorAll('[data-test=releases-commit-repo]').length > 0
    && new Set([...document.querySelectorAll('[data-test=releases-commit-repo]')].map((e) => e.textContent.trim())).size === 2)
  v = await view(p)
  ok(`P5 ${tag}: Back undoes the repo pick`, back1 && v.project === SHOP && v.repo === null, [v.project, v.repo, v.rowRepos])
  await p.goBack()
  const back2 = await until(p, () => !location.search.includes('project') && document.querySelector('[data-test=releases-project]')?.value === 'spool'
    && ![...document.querySelectorAll('[data-test=releases-commit-subject]')].some((e) => e.textContent.includes('shop change')))
  v = await view(p)
  ok(`P5 ${tag}: Back again undoes the project pick`, back2 && v.select === 'spool' && v.project === null, [v.select, v.project])

  for (const [qs, want] of [['?project=gone', { project: null, select: 'spool' }], [`?project=${SHOP}&repo=csitea/csi-spl`, { project: SHOP, select: SHOP }]]) {
    await goto(p, page + qs)
    const fell = await until(p, (w) => (new URLSearchParams(location.search).get('project') || null) === w.project && !new URLSearchParams(location.search).get('repo'), want)
    await settle(p)
    v = await view(p)
    ok(`P6 ${tag}: a stale ${qs} falls back with no error`, fell && v.select === want.select && !v.error && v.subjects.length > 0, [v.project, v.repo, v.select, v.error])
  }

  await cloudAfterSwitch(p, page, tag)
  await rangeDay0(p, page, tag)
}

/* the KPI figures and the range as the reader sees them */
const kpi = (p) => p.evaluate(() => {
  const n = (s) => Number((document.querySelector(`[data-test=releases-kpi-${s}-value]`)?.textContent || '').replace(/[^0-9.]/g, ''))
  return {
    commits: n('commits'), perDay: n('per-day'), range: new URLSearchParams(location.search).get('range'),
    on: [...document.querySelectorAll('[data-test^=releases-range-][aria-pressed=true]')].map((e) => e.getAttribute('data-test').slice('releases-range-'.length)),
    rows: document.querySelectorAll('[data-test=releases-commit]').length,
    error: !!document.querySelector('[data-test=releases-error]'),
  }
})
const rangeShown = (p, range, more) => until(p, ([r, m]) => {
  const n = Number((document.querySelector('[data-test=releases-kpi-commits-value]')?.textContent || '').replace(/[^0-9.]/g, ''))
  return (new URLSearchParams(location.search).get('range') || '7d') === r && n > m && document.querySelector(`[data-test=releases-range-${r}]`)?.getAttribute('aria-pressed') === 'true'
}, [range, more])

/* P8 (SPL-9811): the Since day 0 pill, its figures, the URL, reload and Back */
async function rangeDay0(p, page, tag) {
  await goto(p, page)
  await rangeShown(p, '7d', 0)
  const k7 = await kpi(p)
  await p.click('[data-test=releases-range-90d]')
  await rangeShown(p, '90d', k7.commits)
  const k90 = await kpi(p)
  await p.click('[data-test=releases-range-day0]')
  const shown = await rangeShown(p, 'day0', k90.commits)
  await settle(p)
  const kd = await kpi(p)
  ok(`P8 ${tag}: Since day 0 is the fifth pill, after 90 days`, await p.evaluate(() => [...document.querySelectorAll('[data-test^=releases-range-]')].map((e) => e.getAttribute('data-test').slice(15)).join()) === '24h,7d,30d,90d,day0')
  ok(`P8 ${tag}: it reads every commit, more than 90 days`, shown && kd.commits === 4800 && k90.commits < 4800 && kd.on.join() === 'day0' && !kd.error, { k7, k90, kd })
  ok(`P8 ${tag}: per day divides by the 101 days since day 0`, kd.perDay === Math.round((4800 / 101) * 10) / 10, kd.perDay)
  ok(`P8 ${tag}: the list keeps its page of 100`, kd.rows === 100, kd.rows)
  ok(`P8 ${tag}: the pick stands in the URL`, kd.range === 'day0', kd.range)
  await goto(p, p.url())
  await rangeShown(p, 'day0', 0)
  const kr = await kpi(p)
  ok(`P8 ${tag}: reload keeps Since day 0`, kr.range === 'day0' && kr.commits === 4800 && kr.on.join() === 'day0', kr)
  await p.goBack()
  const back = await until(p, (n) => new URLSearchParams(location.search).get('range') === '90d'
    && Number((document.querySelector('[data-test=releases-kpi-commits-value]')?.textContent || '').replace(/[^0-9.]/g, '')) === n, k90.commits)
  ok(`P8 ${tag}: Back returns to 90 days`, back, await kpi(p))
  await goto(p, page + '?range=since-forever')
  const fell = await until(p, (n) => !new URLSearchParams(location.search).get('range')
    && document.querySelector('[data-test=releases-range-7d]')?.getAttribute('aria-pressed') === 'true'
    && Number((document.querySelector('[data-test=releases-kpi-commits-value]')?.textContent || '').replace(/[^0-9.]/g, '')) === n, k7.commits)
  ok(`P8 ${tag}: an unknown range falls back to 7 days and leaves the URL`, fell, await kpi(p))
}

const LOCALES = ['en', 'bg', 'el', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']

/* P9 (SPL-9811): 360 px, every locale: the range pills fit, the new one is not clipped */
async function narrowLocales(browser, base) {
  const { ctx, p } = await open(browser, base, { width: 360, height: 740, touch: true })
  const widest = { locale: '', width: 0 }
  for (const l of LOCALES) {
    await goto(p, base + (l === 'en' ? '' : '/' + l) + '/reporting/releases?range=day0')
    await rangeShown(p, 'day0', 0)
    const m = await p.evaluate(() => {
      const pill = document.querySelector('[data-test=releases-range-day0]')
      const r = pill.getBoundingClientRect()
      const out = [...document.querySelectorAll('[data-test^=releases-range-]')].filter((e) => { const b = e.getBoundingClientRect(); return b.left < 0 || b.right > innerWidth })
      return { text: pill.textContent.trim(), width: Math.round(r.width), clipped: pill.scrollWidth > pill.clientWidth, outside: out.length, wide: document.scrollingElement.scrollWidth - document.scrollingElement.clientWidth }
    })
    if (m.width > widest.width) Object.assign(widest, { locale: l, width: m.width, text: m.text })
    ok(`P9 360px ${l}: the five range pills fit, "${m.text}" not clipped, no sideways scroll`, m.outside === 0 && !m.clipped && m.wide <= 0, m)
  }
  console.log(`  the widest Since day 0 pill at 360 px: ${JSON.stringify(widest)}`)
  await ctx.close()
}

/* P7: the row's red control: the cloud's counts after a switch with a kind picked */
async function cloudAfterSwitch(p, page, tag) {
  await goto(p, page)
  await until(p, (s) => document.querySelector(s)?.getAttribute('data-count') > 0, kindPill('fix'))
  await p.click(kindPill('fix'))
  await until(p, (s) => document.querySelector(s)?.getAttribute('aria-pressed') === 'true', kindPill('fix'))
  await settle(p)
  const before = (await view(p)).kinds
  await p.select('[data-test=releases-project]', SHOP)
  await shopShown(p)
  await settle(p)
  const picked = (await view(p)).kinds
  await p.click(kindPill('fix'))
  await until(p, (s) => document.querySelector(s)?.getAttribute('aria-pressed') === 'false', kindPill('fix'))
  await settle(p)
  const fresh = (await view(p)).kinds
  ok(`P7 ${tag}: the two projects' label counts differ`, JSON.stringify(before) !== JSON.stringify(fresh), { before, fresh })
  ok(`P7 ${tag}: after a switch with a kind picked the cloud shows the new project's counts`, JSON.stringify(picked) === JSON.stringify(fresh), { picked, fresh })
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const size of SIZES) {
    const { ctx, p } = await open(browser, server.base, size)
    await run(p, server.base, `${size.width}px`)
    await ctx.close()
  }
  await narrowLocales(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nreleases-project-picker: ${results.length - failed.length}/${results.length} passed`)
process.exit(code || (failed.length || !results.length ? 1 : 0))
