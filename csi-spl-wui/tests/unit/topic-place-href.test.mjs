// SPL-7357 (owner HUM-10, t1 9b4d1dd4, msg 49f84867: "we need to remove this
// view"): a topic link opens its channel's split view, never the full page
// /t/<task_id>. CONTROL: on origin/master before SPL-7357 the callers below
// built '/t/' + id, so the last case fails.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { topicPlaceHref } from '../../src/utils/topic-place-href.mjs'

const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const MSG = '33333333-3333-4333-8333-333333333333'

test('topicPlaceHref: the channel known, the split view itself', () => {
  assert.equal(topicPlaceHref(TASK, { channel: 'spool-hub-ui' }), '/channel/spool-hub-ui?topic=' + TASK)
  assert.equal(topicPlaceHref(TASK, { channel: 'ops', msgId: MSG }, (p) => '/bg' + p), '/bg/channel/ops?topic=' + TASK + '#' + MSG)
})

test('topicPlaceHref: no channel, /m/ resolves the place and replaces itself', () => {
  assert.equal(topicPlaceHref(TASK), '/m/' + TASK)
  assert.equal(topicPlaceHref(TASK, { msgId: MSG }, (p) => '/bg' + p), '/bg/m/' + MSG)
  assert.equal(topicPlaceHref(''), '')
  assert.equal(topicPlaceHref('  '), '')
})

test('no in-app caller of the brief links a topic to /t/ any more', () => {
  const files = [
    'src/pages/archive.vue', 'src/pages/notes.vue', 'src/components/CalendarPhonePeek.vue',
    'src/components/CalendarEventPopover.vue', 'src/components/ArchiveNotes.vue',
    'src/components/ChannelWorkspaceMoveDialog.vue', 'src/components/MessageCard.vue',
    'src/composables/useComposerTarget.ts', 'src/composables/usePaletteItems.ts', 'src/utils/hours-calendar.mjs',
  ]
  for (const f of files) {
    const text = readFileSync(new URL('../../' + f, import.meta.url), 'utf8')
    assert.doesNotMatch(text, /['"`]\/t\/['"`$]|`\/t\/\$\{/, f + ' still builds a /t/ link')
    /* topicPlaceHref, or (no channel known) the /m/<id> it gives, written out: initial-JS budget */
    assert.match(text, /topicPlaceHref\(|['`]\/m\/(['`]|\$\{)/, f + ' links neither topicPlaceHref nor /m/<id>')
  }
})
