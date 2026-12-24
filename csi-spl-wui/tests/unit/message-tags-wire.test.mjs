// Spec 212 M3 (SPL-9440): a view element's own tags, and on the cross-topic
// read GET /v1/view/messages?tag= its topic's title, channel and task, reach
// the flat message the card renders. The elements are the hub's shape as the
// M3 hub half answers it (message_tag_reads.go, viewMsg).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { normalizeViewMessage } from '../../src/utils/view-api-core.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'

const el = (extra) => ({
  cursor: 'c1', received_at: '2026-12-24T14:00:01Z', is_parent: 0,
  env: { from_box: 'box-a', to_box: 'box-wui', msg: { v: 1, msg_id: 'm1', task_id: 'A', body: 'see SPL-12' } },
  ...extra,
})
/* the cross-topic read: its topic fields are copied in the lazy chunk (the bundle-margin cut) */
const tagRead = async (row) => {
  const ctx = { mock: false, live: async () => ({ messages: [row], next: null }) }
  return (await lazySpoolMethods.listTaggedMessages(ctx, ['spl-12'])).messages[0]
}

describe('message tags on the wire (spec 212 M3)', () => {
  it('a topic read element keeps its own tags', () => {
    assert.deepEqual(normalizeViewMessage(el({ tags: ['spl-12', 'spl-123'] }), 'A').tags, ['spl-12', 'spl-123'])
  })
  it('an untagged element has no tags key (the hub omits it)', () => {
    assert.equal('tags' in normalizeViewMessage(el({}), 'A'), false)
  })
  it('a cross-topic element names its topic, channel id and task', async () => {
    const m = await tagRead(el({ tags: ['spl-12'], task_id: 'A', channel: 'lobby', topic_title: 'First line of topic A' }))
    assert.equal(m.topic_title, 'First line of topic A')
    assert.equal(m.channel, 'lobby')
    assert.equal(m.task_id, 'A')
  })
  it('a DM element keeps no channel', async () => {
    const m = await tagRead(el({ tags: ['spl-12'], task_id: 'A', channel: '', topic_title: '' }))
    assert.ok(!m.channel)
    assert.equal(m.topic_title, '')
  })
})
