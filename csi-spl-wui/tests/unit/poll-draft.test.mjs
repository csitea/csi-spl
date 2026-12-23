// SPL-9247 (owner HUM-10, t1 66e16d99 msg 12a165ed): a click on a poll form
// stays selected until it is sent. utils/poll-draft.mjs keeps the clicks that
// wait, per reader and form, over a remount and a reload, and drops each one
// once the reader's own reply says it was sent.
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

import { answerBody, chatBody, parsePoll } from '../../src/utils/poll.mjs'
import {
  CLOCK_SKEW_MS, POLL_DRAFTS_KEY, POLL_DRAFT_MAX_AGE_MS, POLL_DRAFT_MAX_ENTRIES,
  adoptPollDraft, clearPollDrafts, heldPollDraft, ownNewest, savePollDraft, settlePollDraft,
} from '../../src/utils/poll-draft.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'

const MID = '8d3af7a1-0000-4000-8000-000000000001'
const T = Date.parse('2026-12-23T12:00:00Z')
const ONE = parsePoll('Q1\n(A) a\n(B) b')
const TWO = parsePoll('Q1\n(A) a\n(B) b\nQ2\n(A) a\n(B) b')
const BOXES = parsePoll('Q1\n[A] a\n[B] b')
const row = (from, ms, body) => ({ from, ts: new Date(ms).toISOString(), body })
const pick = (keys, more = {}) => ({ picks: { 0: { keys, at: T } }, chats: {}, deadline: 0, failed: false, ...more })
const chat = (more = {}) => ({ picks: {}, chats: { 0: { at: T, ...more } }, deadline: 0, failed: false })
/* a reload: the module's memory is gone, the browser's storage is not */
const reloaded = (store) => { clearPollDrafts(''); return store }

let store
beforeEach(() => { clearPollDrafts(''); store = memoryStore() })

describe('a waiting click is kept per reader and form', () => {
  it('two cards of one form share it, and a reload keeps it', () => {
    savePollDraft('HUM-1', MID, pick(['A']), store, T)
    assert.equal(heldPollDraft('HUM-1', MID, store, T), heldPollDraft('HUM-1', MID, store, T))
    assert.deepEqual(heldPollDraft('HUM-1', MID, reloaded(store), T + 1).value, pick(['A']))
  })
  it('another reader and another form see nothing of it', () => {
    savePollDraft('HUM-1', MID, pick(['A']), store, T)
    assert.equal(heldPollDraft('HUM-2', MID, store, T).value, null)
    assert.equal(heldPollDraft('HUM-1', 'another-form', store, T).value, null)
  })
  it('null, or a draft with no click left, is removed from the storage', () => {
    for (const gone of [null, { picks: {}, chats: {}, deadline: T + 9, failed: true }]) {
      savePollDraft('HUM-1', MID, pick(['A']), store, T)
      savePollDraft('HUM-1', MID, gone, store, T)
      assert.equal(heldPollDraft('HUM-1', MID, store, T).value, null)
      assert.equal(store.getItem(POLL_DRAFTS_KEY), '{}')
    }
  })
  it('a lock-in still ahead goes on after a reload; one that passed never sends by itself', () => {
    savePollDraft('HUM-1', MID, pick(['A'], { deadline: T + 1000 }), store, T)
    assert.equal(heldPollDraft('HUM-1', MID, reloaded(store), T + 500).value.deadline, T + 1000)
    assert.deepEqual(heldPollDraft('HUM-1', MID, reloaded(store), T + 1000).value, pick(['A']))
  })
  it('a click made before the reader was known becomes theirs', () => {
    savePollDraft('', MID, chat(), store, T)
    assert.equal(store.getItem(POLL_DRAFTS_KEY), null)
    adoptPollDraft('HUM-1', MID, store)
    assert.deepEqual(heldPollDraft('HUM-1', MID, store).value, chat())
    assert.equal(heldPollDraft('', MID, store).value, null)
  })
  it('sign-out drops the member\'s clicks, on screen and in the storage; another member\'s stay stored', () => {
    savePollDraft('HUM-1', MID, pick(['A']), store, T)
    savePollDraft('HUM-2', MID, pick(['B']), store, T)
    const onScreen = heldPollDraft('HUM-1', MID, store, T)
    clearPollDrafts('HUM-1', store)
    assert.equal(onScreen.value, null)
    assert.deepEqual(Object.keys(JSON.parse(store.getItem(POLL_DRAFTS_KEY))), ['HUM-2'])
  })
  it('signing out calls it for the member who leaves', () => {
    const src = readFileSync(new URL('../../src/stores/session.ts', import.meta.url), 'utf8')
    assert.match(src.slice(src.indexOf('await auth.logout()'), src.indexOf("claims.value = null\n    await navigateTo")), /clearPollDrafts\(hum\)/)
  })
  it('malformed storage reads as nothing', () => {
    for (const raw of ['{', '[]', 'null', '{"HUM-1":[]}', `{"HUM-1":{"${MID}":{"picks":{"0":{"keys":"A","at":1}}}}}`, `{"HUM-1":{"${MID}":{"picks":{"x":{"keys":["A"],"at":1}}}}}`]) {
      assert.equal(heldPollDraft('HUM-1', MID, reloaded(memoryStore({ [POLL_DRAFTS_KEY]: raw })), 2).value, null, raw)
    }
  })
  it('old drafts and all but the newest are pruned', () => {
    savePollDraft('HUM-1', MID, pick(['A']), store, T)
    assert.equal(heldPollDraft('HUM-1', MID, reloaded(store), T + POLL_DRAFT_MAX_AGE_MS + 1).value, null)
    const many = Object.fromEntries(Array.from({ length: POLL_DRAFT_MAX_ENTRIES + 5 }, (_, i) => [`form-${i}`, { picks: { 0: { keys: ['A'], at: T + i } } }]))
    store = reloaded(memoryStore({ [POLL_DRAFTS_KEY]: JSON.stringify({ 'HUM-1': many }) }))
    assert.equal(heldPollDraft('HUM-1', 'form-4', store, T + 99).value, null)
    assert.ok(heldPollDraft('HUM-1', 'form-5', store, T + 99).value)
  })
})

describe('settlePollDraft: only the reader\'s own reply ends a waiting click', () => {
  const settle = (poll, draft, ...rows) => settlePollDraft(poll, draft, rows, MID, 'HUM-1')
  it('a chat waits until the reader\'s chat reply to that question', () => {
    const d = chat()
    assert.equal(settle(TWO, d, row('HUM-1', T + 9, chatBody(TWO, MID, 0))), null)
    assert.equal(settle(TWO, d, { from: 'HUM-1', ts: '', body: chatBody(TWO, MID, 0) }), null)
    assert.equal(settle(TWO, d, row('HUM-1', T + 9, chatBody(TWO, MID, 1))), d)
    assert.equal(settle(TWO, d, row('HUM-1', T + 9, chatBody(TWO, 'another-form-id', 0))), d)
  })
  it('replies of others and plain messages end nothing', () => {
    const d = chat()
    assert.equal(settle(ONE, d, row('HUM-2', T + 9, chatBody(ONE, MID)), row('HUM-2', T + 9, answerBody(ONE, [['B']], MID)), row('HUM-1', T + 9, 'a plain line')), d)
    const p = pick(['A'])
    assert.equal(settle(ONE, p, row('HUM-2', T + 9, answerBody(ONE, [['A']], MID))), p)
  })
  it('an older reply that the topic read brings after the click ends nothing', () => {
    const d = chat()
    assert.equal(settle(ONE, d, row('HUM-1', T - CLOCK_SKEW_MS - 1, chatBody(ONE, MID))), d)
  })
  it('a reply the reader saw before the click ends nothing, however recent', () => {
    const rows = [row('HUM-1', T - 2000, chatBody(ONE, MID)), row('HUM-1', T - 1000, answerBody(ONE, [['A']], MID))]
    const seen = ownNewest(rows, MID, 'HUM-1')
    assert.equal(seen, T - 1000)
    const c = chat({ seen })
    assert.equal(settle(ONE, c, ...rows), c)
    const p = pick([], { picks: { 0: { keys: ['A'], at: T, seen } } })
    assert.equal(settle(ONE, p, ...rows), p)
  })
  it('A then "Chat about this": the answer still on its way does not end the chat', () => {
    const d = chat()
    assert.equal(settle(ONE, d, row('HUM-1', T + 300, answerBody(ONE, [['A']], MID))), d)
  })
  it('a pick ends with the answer that holds it (a reload came between), not with another one on its way', () => {
    assert.equal(settle(ONE, pick(['B']), row('HUM-1', T + 300, answerBody(ONE, [['B']], MID))), null)
    const p = pick(['B'])
    assert.equal(settle(ONE, p, row('HUM-1', T + 300, answerBody(ONE, [['A']], MID))), p)
  })
  it('an answer given clearly later, on another device, ends both; a pick that is still counting down keeps an equal answer out', () => {
    const later = row('HUM-1', T + CLOCK_SKEW_MS + 1, answerBody(ONE, [['A']], MID))
    assert.equal(settle(ONE, pick(['B']), later), null)
    assert.equal(settle(ONE, chat(), later), null)
    const counting = pick(['A'], { deadline: T + 45000 })
    assert.equal(settle(ONE, counting, row('HUM-1', T + 1, answerBody(ONE, [['A']], MID))), counting)
  })
  it('a checkbox answer names every question, so it never ends a waiting chat', () => {
    const d = chat()
    assert.equal(settle(BOXES, d, row('HUM-1', T + CLOCK_SKEW_MS + 1, answerBody(BOXES, [['A']], MID))), d)
  })
  it('one piece ends, the others wait on', () => {
    const d = { picks: { 0: { keys: ['A'], at: T }, 1: { keys: ['B'], at: T } }, chats: {}, deadline: 0, failed: false }
    assert.deepEqual(settle(TWO, d, row('HUM-1', T + 1, 'Poll: ' + MID + '\nAnswer 1: A — a')).picks, { 1: { keys: ['B'], at: T } })
  })
})
