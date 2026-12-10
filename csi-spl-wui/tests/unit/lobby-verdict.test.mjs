// The live proof's /lobby verdict (tests/e2e/lib/lobby-verdict.mjs).
// SPL-7700: a #lobby that holds only reply rows (is_parent 0, no starter) has
// hub rows > 0 but 0 cards; the page then shows its empty state, and that is
// the empty case, not a failure (wf 30 run 48653608222: hub 1, want 0, cards 0).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { lobbyVerdict, hubLobbyCount, LOBBY_WINDOW } from '../e2e/lib/lobby-verdict.mjs'

const EMPTY_PAGE = { cards: 0, error: false, empty: true }
const EMPTY_NAME = 'empty on the hub, empty state shown'
const CARDS_NAME = 'shows the lobby cards'

describe('lobbyVerdict', () => {
  it('hub 0 rows, empty page: ok (empty case)', () => {
    const v = lobbyVerdict({ hub: { status: 200, rows: 0 }, ...EMPTY_PAGE })
    assert.equal(v.name, EMPTY_NAME)
    assert.equal(v.ok, true)
  })

  it('hub 0 rows: a card, an error or no empty state fails', () => {
    const hub = { status: 200, rows: 0 }
    assert.equal(lobbyVerdict({ hub, ...EMPTY_PAGE, cards: 1 }).ok, false)
    assert.equal(lobbyVerdict({ hub, ...EMPTY_PAGE, error: true }).ok, false)
    assert.equal(lobbyVerdict({ hub, ...EMPTY_PAGE, empty: false }).ok, false)
  })

  it('hub rows but 0 cards (replies only), empty page: ok (empty case)', () => {
    const v = lobbyVerdict({ hub: { status: 200, rows: 1, cards: 0 }, ...EMPTY_PAGE })
    assert.equal(v.name, EMPTY_NAME)
    assert.equal(v.ok, true)
    const seven = lobbyVerdict({ hub: { status: 200, rows: 7, cards: 0 }, ...EMPTY_PAGE })
    assert.equal(seven.name, EMPTY_NAME)
    assert.equal(seven.ok, true)
  })

  it('hub rows but 0 cards: a card, an error or no empty state fails', () => {
    const hub = { status: 200, rows: 1, cards: 0 }
    for (const page of [{ ...EMPTY_PAGE, cards: 1 }, { ...EMPTY_PAGE, error: true }, { ...EMPTY_PAGE, empty: false }]) {
      const v = lobbyVerdict({ hub, ...page })
      assert.equal(v.name, EMPTY_NAME, JSON.stringify(page))
      assert.equal(v.ok, false, JSON.stringify(page))
    }
  })

  it('hub cards known: the page must show every one, up to the window', () => {
    const hub = { status: 200, rows: 3, cards: 2 }
    assert.equal(lobbyVerdict({ hub, cards: 2 }).ok, true)
    assert.equal(lobbyVerdict({ hub, cards: 3 }).ok, true)
    const short = lobbyVerdict({ hub, cards: 1 })
    assert.equal(short.name, CARDS_NAME)
    assert.equal(short.ok, false)
    assert.deepEqual(short.ev, { hub: 3, want: 2, cards: 1 })
    const big = { status: 200, rows: 99, cards: LOBBY_WINDOW + 10 }
    assert.equal(lobbyVerdict({ hub: big, cards: LOBBY_WINDOW }).ok, true)
  })

  it('hub cards unknown: want 1 as before', () => {
    const hub = { status: 200, rows: 3, cards: -1 }
    assert.equal(lobbyVerdict({ hub, cards: 1 }).ok, true)
    const none = lobbyVerdict({ hub, ...EMPTY_PAGE })
    assert.equal(none.name, CARDS_NAME)
    assert.equal(none.ok, false)
    assert.equal(lobbyVerdict({ hub: { status: 200, rows: 3 }, ...EMPTY_PAGE }).ok, false)
  })

  it('hub unreadable: want 1, evidence carries the status', () => {
    const v = lobbyVerdict({ hub: { status: 503, rows: -1, cards: 0 }, ...EMPTY_PAGE })
    assert.equal(v.name, CARDS_NAME)
    assert.equal(v.ok, false)
    assert.deepEqual(v.ev, { hub: 503, cards: 0 })
    assert.equal(lobbyVerdict({ hub: { status: 503, rows: -1 }, cards: 1 }).ok, true)
  })
})

describe('hubLobbyCount', () => {
  it('replies only: rows counted, 0 cards', () => {
    const c = hubLobbyCount({ status: 200, rows: 0, tasks: [] }, { status: 200, rows: 7, tasks: [] })
    assert.deepEqual(c, { status: 200, rows: 7, cards: 0 })
  })
})
