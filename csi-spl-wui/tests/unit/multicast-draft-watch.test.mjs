// Spec 186 4.10, R7 a-467 W1 (SPL-7208): the Multicast dialog's draft
// watcher, run on Vue's own reactivity. The dialog is a lazy chunk: behind an
// Omnibox send (sendNow) it can mount after every copy is already acked, and
// a phase change and the last ack can land in one flush. Either way the sent
// text must not stay under `mc:multicast`. The block is read from the SFC, so
// this runs the shipped code, not a copy.
//
// Red control: the two-watcher block of 6e94a05062 (saveDraft on phase,
// flush post; clearDraft on acked, no immediate) fails the first two cases.
//
// Run: node --test tests/unit/multicast-draft-watch.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { computed, nextTick, ref, watch } from 'vue'

const sfc = readFileSync(fileURLToPath(new URL('../../src/components/MulticastDialog.vue', import.meta.url)), 'utf8')

/** the dialog's draft block: from the acked computed to the end of its watcher */
function draftBlock() {
  const a = sfc.indexOf('const acked = computed(')
  assert.ok(a >= 0, 'the acked computed')
  const end = sfc.indexOf("{ flush: 'post', immediate: true })", a)
  assert.ok(end > a, 'one post-flush, immediate watcher')
  return sfc.slice(a, end + "{ flush: 'post', immediate: true })".length)
}

const PLACE = 'mc:multicast'
const sent = (n) => Array.from({ length: n }, (_, i) => ({ task_id: `t${i}`, state: 'sent' }))
const going = (n) => Array.from({ length: n }, (_, i) => ({ task_id: `t${i}`, state: 'sending' }))

/** mounts the block on the given state; the store is a plain map of place -> text */
function mount({ phase, lines, sentText }) {
  const store = new Map([[PLACE, 'typed before']])
  const s = { phase: ref(phase), lines: ref(lines), sentText: ref(sentText) }
  const run = new Function('computed', 'watch', 'phase', 'lines', 'sentText', 'human', 'MULTICAST_DRAFT_PLACE', 'saveDraft', 'clearDraft', draftBlock())
  run(computed, watch, s.phase, s.lines, s.sentText, () => 'HUM-1', PLACE,
    (_c, _h, place, text) => store.set(place, text),
    (_c, _h, place) => store.delete(place))
  return { ...s, store }
}

describe('MulticastDialog draft watcher (spec 186 4.10, W1)', () => {
  it('mounted after every copy is acked (lazy chunk behind sendNow): the draft is dropped, the sent text never saved', async () => {
    const m = mount({ phase: 'sending', lines: sent(2), sentText: 'delay-5 send' })
    await nextTick()
    assert.equal(m.store.has(PLACE), false, JSON.stringify([...m.store]))
  })

  it('the phase leaves compose and the last copy is acked in one flush: dropped', async () => {
    const m = mount({ phase: 'compose', lines: going(2), sentText: '' })
    await nextTick()
    m.sentText.value = 'one flush'
    m.phase.value = 'sending'
    m.lines.value = sent(2)
    await nextTick()
    assert.equal(m.store.has(PLACE), false, JSON.stringify([...m.store]))
  })

  it('copies still going: the sent text is kept; every copy acked later: dropped', async () => {
    const m = mount({ phase: 'compose', lines: going(2), sentText: '' })
    await nextTick()
    assert.equal(m.store.get(PLACE), 'typed before', 'compose leaves the composer its draft')
    m.sentText.value = 'kept while going'
    m.phase.value = 'sending'
    await nextTick()
    assert.equal(m.store.get(PLACE), 'kept while going')
    m.lines.value = [{ task_id: 't0', state: 'sent' }, { task_id: 't1', state: 'failed' }]
    m.phase.value = 'failed'
    await nextTick()
    assert.equal(m.store.get(PLACE), 'kept while going', 'a refused copy keeps it')
    m.lines.value = sent(2)
    await nextTick()
    assert.equal(m.store.has(PLACE), false)
  })

  it('an empty target list is never "every copy acked"', async () => {
    const m = mount({ phase: 'sending', lines: [], sentText: 'no targets' })
    await nextTick()
    assert.equal(m.store.get(PLACE), 'no targets')
  })
})
