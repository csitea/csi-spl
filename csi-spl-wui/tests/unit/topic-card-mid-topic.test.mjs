/**
 * SPL-8581 (owner HUM-10, t1 3f078f98, msgs 554ec971 and 239fb3aa: "it shows
 * all of the time one, but it does not show where"): a topic whose oldest
 * lines are is_parent 0 and whose card (is_parent 1) sits in the middle had
 * no card on the channel's list, while the hub still counted its unread
 * reply on the channel row and the # rail icon.
 *
 * prd t1, read-only, 2026-12-19: #refactoring topic 7738ebdd, 45 lines; the
 * 2 oldest (12-07) are is_parent 0, the only is_parent 1 line is the card of
 * 12-14; HUM-10's t: mark was behind c-001's reply 755b7252, which the
 * channel row counted. listMessages read the newest lines and the oldest
 * one, neither of which can be a card, so channelView drew no card.
 *
 * listMessages now reads on, oldest first, to the topic's card, and its cut
 * keeps that card.
 */
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { createSpoolClient, CARD_SEARCH_PAGES, canBeCard } from '../../src/utils/spool-client.mjs'
import { channelView, feedRow } from '../../src/utils/channel-feed-core.mjs'

const at = (i) => `2026-12-${String(7 + i).padStart(2, '0')}T00:00:00Z`
const line = (task, id, i, isParent) => ({ cursor: `c-${id}`, received_at: at(i), is_parent: isParent,
  env: { from_box: 'sat', to_box: 'sat', channel: 'refactoring', msg: { v: 1, msg_id: id, task_id: task, from: 'c-002', to: 'ALL-0', kind: 'msg', body: id, ts: at(i) } } })

/* topic M: o1, o2 (is_parent 0), card (is_parent 1), r1..r5 (is_parent 0) - the 7738ebdd shape */
const M = [line('M', 'o1', 0, 0), line('M', 'o2', 1, 0), line('M', 'card', 2, 1),
  ...[1, 2, 3, 4, 5].map((n) => line('M', `r${n}`, 2 + n, 0))]
/* topic N: an ordinary topic whose card is its opening line */
const N = [line('N', 'n-card', 3, 1), line('N', 'n1', 4, 0), line('N', 'n2', 5, 0), line('N', 'n3', 6, 0), line('N', 'n4', 7, 0)]
const lines = { M, N }

/** A hub stub: the topic list and each topic's reads (desc newest N, asc limit / after). */
function hub(rows = lines) {
  const calls = []
  const fetchFn = async (url) => {
    const u = new URL(url)
    calls.push(u.pathname + u.search)
    let body
    if (u.pathname === '/v1/view/topics') {
      body = { topics: Object.entries(rows).map(([task, l]) => ({ task_id: task, first_ts: at(0), last_ts: l[l.length - 1].received_at, count: l.length, kinds: {}, participants: ['c-002@sat'], subject: task })), next: null }
    } else {
      const task = decodeURIComponent(u.pathname.split('/').pop())
      const all = rows[task]
      const limit = Number(u.searchParams.get('limit')) || 200
      if (u.searchParams.get('order') === 'desc') body = { task_id: task, messages: all.slice(-limit).reverse(), next: null }
      else {
        const after = u.searchParams.get('after')
        const from = after ? all.findIndex((m) => m.cursor === after) + 1 : 0
        const page = all.slice(from, from + limit)
        body = { task_id: task, messages: page, next: from + limit < all.length ? page[page.length - 1].cursor : null }
      }
    }
    return { ok: true, status: 200, headers: { get: () => 'application/json' }, json: async () => body }
  }
  return { calls, client: createSpoolClient({ mock: false, base: 'https://h', fetchFn }) }
}

const cards = (page) => channelView(page.messages.map(feedRow), { visible: 50 }).rows.map((c) => c.msg_id)

describe('SPL-8581: a topic whose card is not its opening line still gets its card', () => {
  it('canBeCard: is_parent 0 and sub-thread lines never are', () => {
    assert.equal(canBeCard({ task_id: 'T', is_parent: 1 }), true)
    assert.equal(canBeCard({ task_id: 'T' }), true)
    assert.equal(canBeCard({ task_id: 'T', is_parent: 0 }), false)
    assert.equal(canBeCard({ task_id: 'T', parent_task_id: 'P' }), false)
    assert.equal(canBeCard({ is_parent: 1 }), false)
  })
  it('the 7738ebdd shape: the card is read and listed (before: only topic N had a card)', async () => {
    const { client } = hub()
    const page = await client.listMessages({ channel: 'refactoring', limit: 3 })
    assert.ok(page.messages.some((m) => m.msg_id === 'card'), 'the card line is held')
    assert.deepEqual(cards(page).sort(), ['card', 'n-card'])
  })
  it('the cut keeps the card although it is older than the newest `limit` lines', async () => {
    const { client } = hub()
    const page = await client.listMessages({ channel: 'refactoring', limit: 3 })
    const held = page.messages.map((m) => m.msg_id)
    assert.ok(held.includes('card') && held.includes('n-card'))
    assert.ok(!held.includes('r1'), 'the middle replies stay cut')
  })
  it('CONTROL: a topic whose opening line is its card costs no extra read', async () => {
    const { client, calls } = hub({ N })
    const page = await client.listMessages({ channel: 'refactoring', limit: 3 })
    assert.deepEqual(cards(page), ['n-card'])
    assert.equal(calls.filter((c) => c.includes('after=')).length, 0)
    assert.equal(calls.length, 3, 'list + desc page + opening line, as before')
  })
  it(`the search stops after ${CARD_SEARCH_PAGES} pages when no line can be a card`, async () => {
    const none = Array.from({ length: 60 * (CARD_SEARCH_PAGES + 2) }, (_, i) => line('X', `x${i}`, 0, 0))
    const { client, calls } = hub({ X: none })
    const page = await client.listMessages({ channel: 'refactoring', limit: 3 })
    assert.deepEqual(cards(page), [])
    assert.equal(calls.filter((c) => c.includes('after=')).length, CARD_SEARCH_PAGES)
  })
})
