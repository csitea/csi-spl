/**
 * SPL-5250: a read of the channel / DM feed answers for the feed it was asked
 * for. Switching feeds starts a new read while the old one is still in flight,
 * and whichever returned last used to win: the old feed's rows replaced the
 * open one's, and its `loading` went false while the open feed's read still
 * ran. A read that returns after the open feed changed now changes nothing.
 *
 * Comparing the feed alone is not enough: after A -> B -> A the first read of
 * A matches the open feed again (R7 c-544, msg 819963d6). So every opening of
 * a feed (a foreground first-page read) starts a new generation, and a read
 * lands only while its generation is still the newest one.
 *
 * A caller that awaits the read (a page's `await selectDm(p)`, then
 * releaseStaleTopic over the rows it loaded) must still find the feed loaded
 * when its read was overtaken: a superseded read resolves only once the newest
 * opening read has (SPL-5250 trunk red on 7a101930c, c-001 msg afde1eb4).
 */

/* the generation per channel store; a WeakMap, so the store's state needs no new field */
const generations = new WeakMap()
const generation = (s) => generations.get(s) || 0
/* the newest opening read per channel store: { gen, read }, which an overtaken read waits for */
const newest = new WeakMap()

/**
 * The feed a read is for: the open channel or the open DM peer, and the
 * priority order its pages come in (SPL-9668; undefined = last update).
 * @param {{ active: { value: string | null }, peer: { value: string | null }, hubDir?: { value: 'asc' | 'desc' | undefined } }} s
 */
export function openFeed(s) {
  const dir = s.hubDir && s.hubDir.value
  return { channel: s.active.value || undefined, peer: s.peer.value || undefined, ...(dir ? { dir } : {}) }
}

/**
 * True while `where` is still the feed on screen.
 * @param {{ channel?: string | null, peer?: string | null }} where
 * @param {{ active: { value: string | null }, peer: { value: string | null } }} s
 */
export function sameFeed(where, s) {
  return (where.channel || undefined) === (s.active.value || undefined) &&
    (where.peer || undefined) === (s.peer.value || undefined)
}

/* a hub time without its Z, so "...00.12" sorts before "...00.123" */
const bare = (ts) => String(ts || '').replace('Z', '')

/**
 * SPL-9668: a topic's place in the priority order: rank, last update, task id
 * (the last two newest / highest first). True when `a` stands after `b`.
 * @typedef {[number, string | undefined, string]} Place
 * @param {Place} a @param {Place} b
 */
export function placedAfter(a, b) {
  if (a[0] !== b[0]) return a[0] > b[0]
  const [x, y] = [bare(a[1]), bare(b[1])]
  return x === y ? a[2] < b[2] : x < y
}

/**
 * SPL-9668: where the loaded pages end: the last place of this page's topics
 * (`held` = the end so far), as the hub read them. Later moves do not shift
 * it: the hub's cursor holds the same place.
 * @param {any} s @param {any} page @param {Place | null} [held]
 */
export function pageEnd(s, page, held = null) {
  const sign = s.hubDir && s.hubDir.value === 'desc' ? -1 : 1
  let end = held
  for (const [id, t] of Object.entries(page.totals || {})) {
    /** @type {Place} */
    const at = [sign * (t.priority || 3), t.last_ts, id]
    if (!end || placedAfter(at, end)) end = at
  }
  return end
}

/**
 * Start a read of the open feed. `opening` (a foreground first-page read)
 * starts a new generation, so every read started before it goes stale.
 * `current()` is true while the read may still write the store.
 * @param {object} s the channel store's state
 * @param {{ opening?: boolean }} [opts]
 */
function startRead(s, { opening = false } = {}) {
  if (opening) generations.set(s, generation(s) + 1)
  const mine = generation(s)
  const where = openFeed(s)
  return { mine, where, current: () => mine === generation(s) && sameFeed(where, s) }
}

/* an overtaken read resolves with the newest opening read, never with itself */
function overtaken(s, mine) {
  const n = newest.get(s)
  return n && n.gen > mine ? n.read : undefined
}

/**
 * The first page of the open feed (the channel store's refresh). `d` holds the
 * store's steps: read(where) -> page, withHeld(rows), keep(where, page),
 * showKept(err, where) -> kept?, follow(), failed(err) -> error text.
 * `background` (the mock tenant's poll) leaves `loading` alone (SPL-5037) and
 * starts no new generation: it re-reads the feed already open.
 * @param {any} s the channel store's state refs
 * @param {any} d
 * @param {{ background?: boolean }} [opts]
 */
export function readFirstPage(s, d, { background = false } = {}) {
  const read = firstPage(s, d, background)
  if (!background) newest.set(s, { gen: generation(s), read })
  return read
}

/** @param {any} s @param {any} d @param {boolean} background */
async function firstPage(s, d, background) {
  const { mine, where, current } = startRead(s, { opening: !background })
  if (!background) s.loading.value = true
  s.error.value = null
  s.errorCause.value = null
  try {
    const page = await d.read(where)
    if (!current()) return overtaken(s, mine)
    s.messages.value = d.withHeld(page.messages || [])
    s.totals.value = page.totals || {}
    s.olderCursor.value = page.next || null
    if (s.loadedEnd) s.loadedEnd.value = pageEnd(s, page)
    s.offlineAt.value = null
    d.keep(where, page)
    d.follow()
  } catch (e) {
    /* SPL-2149: no network - the copy of this feed this device read last */
    const kept = current() && await d.showKept(e, where)
    if (!kept && current()) {
      s.error.value = d.failed(e)
      /* spec 162 F4: the notice quotes the api record's id, not a second row */
      s.errorCause.value = e
    }
    if (!current()) return overtaken(s, mine)
  } finally {
    if (!background && current()) s.loading.value = false
  }
}

/**
 * A follow-up read of the open feed (Load more's older page, the catch-up
 * after a reconnect): `d.read(where)` -> page, then `d.land(page, where)` or,
 * on a failure, `d.fail(err)`, each only while the read is current.
 * @param {any} s the channel store's state refs
 * @param {{ read: (where: any) => Promise<any>, land: (page: any, where: any) => void, fail: (e: unknown) => void }} d
 */
export async function readMore(s, d) {
  const { where, current } = startRead(s)
  try {
    const page = await d.read(where)
    if (current()) d.land(page, where)
  } catch (e) {
    if (current()) d.fail(e)
  }
}

/**
 * SPL-6926 (owner, t1 07de163f): Load more shows only when there is more to
 * show. The hub names an older topic page (`next`) whenever its page of topic
 * ROWS was full, but not every row becomes a card (a sub-topic, a hidden
 * opener), so a channel of 6 cards could still carry a cursor and a button
 * that loaded nothing new. The button shows when held rows are past the
 * window, or when a cursor exists AND the list already holds a full page of
 * cards. A shorter list is filled first (fillShortList); a cursor still left
 * after that fill's page cap (`capped`) shows it too, so no topic is ever out
 * of reach. Under a /search the cursor alone shows it: older pages may match.
 * @param {{ hidden: boolean, cursor: string | null, shown: number, page: number, searching?: boolean, capped?: boolean }} o
 */
export function moreToLoad({ hidden, cursor, shown, page, searching = false, capped = false }) {
  if (hidden) return true
  if (!cursor) return false
  return shown >= page || searching || capped
}

/**
 * SPL-6926: after the first page, read older pages while the list holds fewer
 * cards than one page and the hub still names one, at most `maxPages` reads.
 * Stops at once when the open feed changed (`same()` false). Returns true when
 * it stopped at the cap with a cursor left and the list still short.
 * @param {{ cursor: () => string | null, cards: () => number, same: () => boolean, readOlder: () => Promise<void> }} d
 * @param {{ page: number, maxPages: number }} o
 */
export async function fillShortList(d, { page, maxPages }) {
  for (let i = 0; i < maxPages; i++) {
    if (!d.same() || !d.cursor() || d.cards() >= page) return false
    await d.readOlder()
  }
  return d.same() && Boolean(d.cursor()) && d.cards() < page
}
