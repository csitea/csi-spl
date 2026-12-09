// csi-spl-wui/src/utils/ui-usage-counter.mjs
//
// The usage counter (SPL-7607, spec 027 lazy-load study row L0): how often
// each allow-listed part of the UI is opened, so the next lazy-load round
// ranks by real use instead of code reachability.
//
// - 0 B on the first screen: perf-rum.mjs (itself loaded after load, in an
//   idle slot, only when cnf perf.rum_enabled is on) imports this chunk in
//   one more idle slot. No component imports it; a template is counted
//   through the data-testid / data-test marker it already carries.
// - What leaves the browser is {counts: {<allow-listed key>: <n>}} and
//   nothing else: no user or session id, no text, no URL, no time. The hub
//   adds the tenant (the session's) and the day (its clock), and refuses any
//   key outside its own copy of the allow-list.
// - Cheap: three passive capture listeners that read one attribute, and one
//   send per UI_FLUSH_MS while the tab counted something, plus a final
//   beacon on pagehide / hidden. A failed send keeps the counts for the next
//   try; after UI_FAIL_STOP failures in a row the counter stops sending.
import { UI_MARKS, UI_KEY_DRAG, UI_KEY_MENTION, UI_FEATURE_KEYS, uiRouteKey } from './ui-usage-keys.mjs'

const UI_FLUSH_MS = 60_000
export const UI_OPENS_MAX = 1000 // per key per send: the hub's store.UIFeatureOpensMax
export const UI_FAIL_STOP = 3

const MARK_SEL = '[data-testid],[data-test]'
const ALLOWED = new Set(UI_FEATURE_KEYS)

/**
 * The counter's state, separate from the DOM so it is testable alone.
 * @returns {{ add: (key: string) => void, take: () => Record<string, number> | null, putBack: (c: Record<string, number>) => void, peek: () => Record<string, number> }}
 */
export function createUiCounts() {
  /** @type {Map<string, number>} */
  let m = new Map()
  const add = (key) => {
    if (!ALLOWED.has(key)) return
    m.set(key, Math.min(UI_OPENS_MAX, (m.get(key) || 0) + 1))
  }
  const take = () => {
    if (m.size === 0) return null
    const out = Object.fromEntries(m)
    m = new Map()
    return out
  }
  const putBack = (c) => {
    for (const [k, n] of Object.entries(c)) m.set(k, Math.min(UI_OPENS_MAX, (m.get(k) || 0) + n))
  }
  return { add, take, putBack, peek: () => Object.fromEntries(m) }
}

/**
 * The key of an event target: the nearest listed marker on it or around it
 * (an icon with its own marker inside a listed button counts the button).
 * @param {any} target
 * @returns {string}
 */
export function uiMarkKey(target) {
  let el = target && typeof target.closest === 'function' ? target.closest(MARK_SEL) : null
  for (let hops = 0; el && hops < 8; hops++) {
    for (const mark of [el.getAttribute('data-testid'), el.getAttribute('data-test')]) {
      if (mark && Object.hasOwn(UI_MARKS, mark)) return UI_MARKS[mark]
    }
    const up = el.parentElement
    el = up && typeof up.closest === 'function' ? up.closest(MARK_SEL) : null
  }
  return ''
}

/** The body of one send: the counts and nothing else. */
function uiCountsBody(counts) {
  return JSON.stringify({ counts })
}

/**
 * Start counting in this tab. Returns stop() (tests, and a second start).
 * @param {{ url: string, credentials?: string | (() => string), ready?: () => boolean, win?: any, fetchFn?: typeof fetch, flushMs?: number }} o
 */
export function startUiUsage(o) {
  const win = o.win || globalThis
  const doc = win.document
  if (!doc || !o.url) return () => {}
  const counts = createUiCounts()
  const fetchFn = o.fetchFn || win.fetch?.bind(win)
  const cred = () => (typeof o.credentials === 'function' ? o.credentials() : o.credentials) || 'include'
  let fails = 0
  let route = ''
  const seeRoute = () => {
    const key = uiRouteKey(win.location?.pathname)
    if (key !== route) { route = key; counts.add(key) }
  }
  const flush = () => {
    if (fails >= UI_FAIL_STOP || (o.ready && !o.ready())) return
    const c = counts.take()
    if (!c || !fetchFn) return
    Promise.resolve()
      .then(() => fetchFn(o.url, { method: 'POST', body: uiCountsBody(c), credentials: cred(), keepalive: true, cache: 'no-store', headers: { 'content-type': 'text/plain' } }))
      // 400 = the hub refused the body: retrying it cannot help, so it is dropped
      .then((r) => { if (r && r.status > 400) throw new Error(String(r.status)); fails = 0 })
      .catch(() => { fails++; counts.putBack(c) })
  }
  const final = () => {
    if (fails >= UI_FAIL_STOP || (o.ready && !o.ready())) return
    const c = counts.take()
    if (!c) return
    const nav = win.navigator
    let sent = false
    try { sent = !!(nav && typeof nav.sendBeacon === 'function' && nav.sendBeacon(o.url, uiCountsBody(c))) } catch { sent = false }
    if (!sent) counts.putBack(c)
  }
  const onClick = (e) => {
    const key = uiMarkKey(e.target)
    if (key) counts.add(key)
    // a click is how the SPA changes page: read the route once it settled
    win.setTimeout(seeRoute, 0)
  }
  const onDrag = () => counts.add(UI_KEY_DRAG)
  const onKey = (e) => {
    if (e.key === '@' && e.target && e.target.tagName === 'TEXTAREA') counts.add(UI_KEY_MENTION)
  }
  const onHidden = () => { if (doc.visibilityState === 'hidden') final() }
  const opt = { capture: true, passive: true }
  doc.addEventListener('click', onClick, opt)
  doc.addEventListener('dragstart', onDrag, opt)
  doc.addEventListener('keydown', onKey, opt)
  doc.addEventListener('visibilitychange', onHidden)
  win.addEventListener('popstate', seeRoute)
  win.addEventListener('pagehide', final)
  const timer = win.setInterval(flush, o.flushMs ?? UI_FLUSH_MS)
  seeRoute()
  return () => {
    doc.removeEventListener('click', onClick, opt)
    doc.removeEventListener('dragstart', onDrag, opt)
    doc.removeEventListener('keydown', onKey, opt)
    doc.removeEventListener('visibilitychange', onHidden)
    win.removeEventListener('popstate', seeRoute)
    win.removeEventListener('pagehide', final)
    win.clearInterval(timer)
  }
}
