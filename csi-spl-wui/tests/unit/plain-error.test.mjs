// SPL-1839 (owner HUM-10, t1 659e3927, msg 4de3b04e): which plain sentence a
// failure gets (utils/plain-error.mjs), and that every screen and the
// snackbar keep the technical part behind the Debug pane.
//
// Run: node tests/unit/plain-error.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { mockReadFault, plainErrorDetail, plainErrorKind, plainErrorStatus, plainErrorToken } from '../../src/utils/plain-error.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('plainErrorStatus', () => {
  it('reads the rejection, else the spool client message', () => {
    assert.equal(plainErrorStatus('x', { status: 502 }), 502)
    assert.equal(plainErrorStatus('spool 500 internal'), 500)
    assert.equal(plainErrorStatus('Failed to fetch'), 0)
    assert.equal(plainErrorStatus(''), 0)
  })
})

describe('plainErrorKind', () => {
  it('no HTTP answer is offline', () => {
    assert.equal(plainErrorKind(0, 'Failed to fetch'), 'offline')
    assert.equal(plainErrorKind(0, '', new TypeError('NetworkError when attempting to fetch resource.')), 'offline')
    assert.equal(plainErrorKind(0, 'Load failed'), 'offline')
    /* a sentence that merely contains the words is not the browser's */
    assert.equal(plainErrorKind(0, 'e2e: upload failed'), 'other')
  })
  it('a gateway or budget timeout is slow, 401/403 denied', () => {
    for (const s of [408, 503, 504]) assert.equal(plainErrorKind(s, ''), 'slow')
    for (const s of [401, 403]) assert.equal(plainErrorKind(s, ''), 'denied')
  })
  it('anything else is load on a screen, other in the snackbar', () => {
    assert.equal(plainErrorKind(500, 'spool 500 internal', null, 'load'), 'load')
    assert.equal(plainErrorKind(500, 'spool 500 internal'), 'other')
    assert.equal(plainErrorKind(0, 'spool config missing', null, 'load'), 'load')
  })
})

/* SPL-7023 (alert SPL-6957): HUM-10 got 13 `403 channel_box_mismatch`
   refusals in a pinned channel and read "Try signing in again"; the hub's
   detail named the channel and its boxes. Control: restore the old 401/403
   mapping and the box-pin cases below fail. */
const BOX_DETAIL = '#ops runs only on box-a; box box-b is not one of them'
const boxPin = () => Object.assign(new Error(BOX_DETAIL), { status: 403, token: 'channel_box_mismatch' })

describe('a 403 that is a hub rule (SPL-7023)', () => {
  it('channel_box_mismatch is not "sign in again"', () => {
    assert.equal(plainErrorKind(403, BOX_DETAIL, boxPin()), 'other')
    /* the snackbar row has no rejection, only the journal code */
    assert.equal(plainErrorKind(403, BOX_DETAIL, { token: 'channel_box_mismatch' }), 'other')
  })
  it('no hub-rule 403 says "sign in again"', () => {
    for (const token of ['channel_box_mismatch', 'box_locked', 'sender_not_allowed', 'topic_archived', 'retired_id', 'unknown_agent']) {
      assert.notEqual(plainErrorKind(403, '', { token }), 'denied', token)
    }
  })
  it('a 403 with no token or an auth token, and every 401, stay denied', () => {
    assert.equal(plainErrorKind(403, 'spool 403 forbidden'), 'denied')
    assert.equal(plainErrorKind(403, '', { token: 'forbidden' }), 'denied')
    assert.equal(plainErrorKind(401, '', { token: 'channel_box_mismatch' }), 'denied')
  })
  it('the token: the journal code first, then the rejection\'s token or code', () => {
    assert.equal(plainErrorToken(boxPin()), 'channel_box_mismatch')
    assert.equal(plainErrorToken(null, 'channel_box_mismatch'), 'channel_box_mismatch')
    assert.equal(plainErrorToken({ code: 'x' }), 'x')
    assert.equal(plainErrorToken(null), '')
  })
  it('the hub detail is the sentence: from the rejection, its detail, or the row text', () => {
    assert.equal(plainErrorDetail(boxPin()), BOX_DETAIL)
    assert.equal(plainErrorDetail({ token: 'channel_box_mismatch', detail: BOX_DETAIL, message: 'spool 403 channel_box_mismatch' }), BOX_DETAIL)
    assert.equal(plainErrorDetail(null, BOX_DETAIL, 'channel_box_mismatch'), BOX_DETAIL)
    /* a bare "spool <status> <token>" is not a detail */
    assert.equal(plainErrorDetail({ token: 'channel_box_mismatch', message: 'spool 403 channel_box_mismatch' }), '')
    /* only the refusals whose detail tells the reader what happened */
    assert.equal(plainErrorDetail({ token: 'box_locked', message: 'x' }), '')
    assert.equal(plainErrorDetail(new Error('who knows')), '')
  })
  it('the notice and the snackbar row say that detail', () => {
    const notice = read('src/components/PlainErrorNotice.vue')
    assert.match(notice, /plainErrorDetail\(failure\.value, props\.message, props\.code\)/)
    assert.match(notice, /const sentence = computed\(\(\) => detail\.value \|\|/)
    assert.match(read('src/components/common/ErrorSnackbar.vue'), /:code="item\.code"/)
    assert.match(read('src/utils/error-snackbar.ts'), /code: typeof rec\.code === 'string' \? rec\.code : ''/)
  })
})

describe('mockReadFault', () => {
  it('is a no-op without the localStorage hook', () => {
    assert.doesNotThrow(() => mockReadFault('topic'))
  })
})

describe('screens', () => {
  it('lobby, channel, topic and live pane say a plain sentence with Try again', () => {
    for (const rel of ['src/pages/lobby.vue', 'src/components/MessageFeed.vue', 'src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
      const src = read(rel)
      assert.match(src, /<LazyPlainErrorNotice [^>]*\bretry\b[^>]*@retry=/, rel)
      assert.equal(src.includes('<ErrorNotice'), false, rel)
    }
  })
  it('the snackbar row is the compact plain notice; no raw text or id of its own', () => {
    const src = read('src/components/common/ErrorSnackbar.vue')
    /* static, not Lazy: SPL-4524, error-snackbar-ui.test.mjs */
    assert.match(src, /<PlainErrorNotice\s+compact/)
    assert.equal(/\{\{\s*item\.(text|errorId)\s*\}\}/.test(src), false)
  })
  it('ErrorNotice shows its reference only with the Debug pane', () => {
    const src = read('src/components/common/ErrorNotice.vue')
    assert.match(src, /v-if="errorId && debug"/)
    /* a prop, not the session store: that import costs initial JS */
    assert.equal(/useSessionStore/.test(src), false)
    const bar = read('src/components/TopBar.vue')
    assert.match(bar, /:debug="debugOn"/)
    assert.match(bar, /debugPanelVisibleFor\(session\.claims/)
  })
  it('the technical line renders only with the Debug pane', () => {
    const src = read('src/components/PlainErrorNotice.vue')
    assert.match(src, /v-if="debug && techLine"/)
    assert.match(src, /debugPanelVisibleFor\(/)
  })
})
