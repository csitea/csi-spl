// csi-spl-wui/src/utils/perf-load-parts.mjs
//
// Where the opening time went (spec 066 section 13, SPL-9762): a load_messages
// sample in five parts, read afterwards from the browser's own navigation and
// resource timings. It rides the collector's late chunk (perf-rum.mjs), so the
// first screen carries nothing new.
//
// Every instant from the navigation to the paint is in exactly one part:
//   net    until the document's first byte
//   then, before the app sent its first read (GET /v1/...):
//   files  an app file (/_nuxt/) is downloading
//   wait   else, a hub request is open (the session probe)
//   start  else: the browser runs the app
//   and from that first read on:
//   wait   a hub request is open
//   files  else, an app file is downloading (a chunk the view asked for)
//   show   else: the app works the answers in and paints
// A request still open at the paint was not waited for and counts nowhere.
// The parts are rounded one by one, so they add up within 3 ms.
//
// Pure: `perf` and `doc` are injectable. No name or URL leaves this file.

const HUB_RE = /^https?:\/\/[^/]+\/(?:api\/)?v1\//
const READ_RE = /^https?:\/\/[^/]+\/v1\//
const FILE_RE = /^https?:\/\/[^/]+\/_nuxt\//
/** The browser's resource buffer (its default size): what comes later is not recorded. */
const RESOURCES_MAX = 250

/** The page was hidden at some time before `end` (ms since navigation start). */
export function perfWasHidden(end, perf = globalThis.performance, doc = globalThis.document) {
  /* Chromium keeps the history; elsewhere only the state now is known */
  const seen = perf.getEntriesByType('visibility-state')
  if (seen.length) return seen.some((e) => e.name === 'hidden' && e.startTime < end)
  return Boolean(doc && doc.visibilityState === 'hidden')
}

/** 'repeat' when most of the app's file bytes were already on the device, else 'first'; undefined without sizes. */
export function perfVisit(end, perf = globalThis.performance) {
  let all = 0
  let net = 0
  for (const e of perf.getEntriesByType('resource')) {
    if (!FILE_RE.test(e.name) || e.responseEnd > end) continue
    all += e.encodedBodySize || 0
    net += Math.min(e.transferSize || 0, e.encodedBodySize || 0)
  }
  return all ? (net * 2 < all ? 'repeat' : 'first') : undefined
}

/** The part an instant belongs to, by what is open then. */
function partAt(reading, files, hub) {
  if (reading) return hub ? 'wait' : files ? 'files' : 'show'
  return files ? 'files' : hub ? 'wait' : 'start'
}

/** The five parts of a load painted at `end`, or null when the browser's records do not cover it. */
export function perfLoadParts(end, perf = globalThis.performance) {
  const nav = perf.getEntriesByType('navigation')[0]
  const res = perf.getEntriesByType('resource')
  if (!nav || !(nav.responseStart > 0) || nav.responseStart > end) return null
  if (res.length >= RESOURCES_MAX && !res.some((e) => e.responseEnd > end)) return null
  const t0 = nav.responseStart
  const read = Math.max(t0, Math.min(end, ...res.filter((e) => READ_RE.test(e.name)).map((e) => e.startTime)))
  /* [time, files opened or closed, hub requests opened or closed] */
  const steps = [[read, 0, 0], [end, 0, 0]]
  for (const e of res) {
    const file = FILE_RE.test(e.name) ? 1 : 0
    const hub = HUB_RE.test(e.name) ? 1 : 0
    if (!(file || hub) || e.responseEnd > end || e.responseEnd <= t0) continue
    steps.push([Math.max(t0, e.startTime), file, hub], [e.responseEnd, -file, -hub])
  }
  steps.sort((a, b) => a[0] - b[0])
  const parts = { net: t0, files: 0, start: 0, wait: 0, show: 0 }
  let at = t0
  let files = 0
  let hub = 0
  for (const [t, f, h] of steps) {
    parts[partAt(at >= read, files, hub)] += t - at
    at = t
    files += f
    hub += h
  }
  return parts
}

/** The extra fields of a page-load sample (load_rail, load_messages), or null when the tab was hidden: not a wait anyone felt. */
export function perfLoadFields(metric, end, fields, perf = globalThis.performance, doc = globalThis.document) {
  if (perfWasHidden(end, perf, doc)) return null
  return { ...fields, visit: perfVisit(end, perf), parts: metric === 'load_messages' ? perfLoadParts(end, perf) : null }
}
