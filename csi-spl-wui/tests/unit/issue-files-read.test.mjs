// SPL-9233: the issue dialog's Attachments section lists EVERY file of an
// issue. composables/useIssueFiles.ts: the dialog's first page holds 50
// comments, so a longer topic is read to its end before a list is shown; a
// failed page shows no list; live posts, edits and deletes are applied.
// Run: node tests/unit/issue-files-read.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import * as vue from 'vue'
import { importTs } from './lib/load-ts.mjs'

Object.assign(globalThis, { ref: vue.ref })
const { useIssueFiles } = await importTs('src/composables/useIssueFiles.ts')

const ISSUE = { key: 'SPL-1', task_id: 'task-1' }
const msg = (id, file) => ({ msg_id: id, from: 'HUM-1', ts: '2026-12-01T10:00:00Z', files: file ? [{ file_id: file, name: file }] : undefined })
const ids = (f) => f.rows.value.map((m) => m.msg_id)
/* a hub whose topic pages are `pages`, by the cursor asked for */
function hub(pages) {
  const asked = []
  return { asked, more: async (cursor) => { asked.push(cursor); const p = pages[cursor]; if (!p) throw new Error('down'); return p } }
}

describe('useIssueFiles', () => {
  it('a short issue asks nothing more; only the rows with files are kept', async () => {
    const api = hub({})
    const f = useIssueFiles()
    await f.fill(f.start(ISSUE), { messages: [msg('m1'), msg('m2', 'a')], next: null }, api.more)
    assert.deepEqual([ids(f), f.state.value, api.asked], [['m2'], 'ok', []])
  })
  it('a long issue is read to its end, and is not ok before that', async () => {
    const api = hub({ c1: { messages: [msg('m3', 'b')], next: 'c2' }, c2: { messages: [msg('m4'), msg('m5', 'c')], next: null } })
    const f = useIssueFiles()
    const done = f.fill(f.start(ISSUE), { messages: [msg('m1', 'a')], next: 'c1' }, api.more)
    assert.equal(f.state.value, 'loading')
    await done
    assert.deepEqual([ids(f), f.state.value], [['m1', 'm3', 'm5'], 'ok'])
    assert.deepEqual(api.asked, ['c1', 'c2'])
  })
  it('a page that fails leaves no list; the next read clears it', async () => {
    const api = hub({})
    const f = useIssueFiles()
    await f.fill(f.start(ISSUE), { messages: [msg('m1', 'a')], next: 'gone' }, api.more)
    assert.deepEqual([ids(f), f.state.value], [[], 'failed'])
    await f.fill(f.start(ISSUE), { messages: [msg('m1', 'a')], next: null }, api.more)
    assert.deepEqual([ids(f), f.state.value], [['m1'], 'ok'])
  })
  it('another issue opened meanwhile: the late read of the first one is dropped', async () => {
    const api = hub({ c1: { messages: [msg('m2', 'b')], next: null } })
    const f = useIssueFiles()
    const late = f.fill(f.start(ISSUE), { messages: [msg('m1', 'a')], next: 'c1' }, api.more)
    const t2 = f.start({ key: 'SPL-2', task_id: 'task-2' })
    await late
    assert.deepEqual([ids(f), f.state.value], [[], 'loading'])
    await f.fill(t2, { messages: [msg('n1', 'x')], next: null }, api.more)
    assert.deepEqual(ids(f), ['n1'])
  })
  it('a comment that arrives during the read is kept, once', async () => {
    const api = hub({ c1: { messages: [msg('m2', 'b')], next: null } })
    const f = useIssueFiles()
    const done = f.fill(f.start(ISSUE), { messages: [], next: 'c1' }, api.more)
    f.arrived(msg('m2', 'b'))
    f.arrived(msg('m3', 'c'))
    f.arrived(msg('m4'))
    await done
    assert.deepEqual(ids(f), ['m2', 'm3'])
  })
  it('a delete takes the row away, its undo brings it back; an edit replaces the files', async () => {
    const api = hub({})
    const f = useIssueFiles()
    await f.fill(f.start(ISSUE), { messages: [msg('m1', 'a')], next: null }, api.more)
    f.removed('m1')
    assert.deepEqual(ids(f), [])
    f.restored('m1')
    assert.deepEqual(ids(f), ['m1'])
    f.edited({ msg_id: 'm1', files: [] })
    assert.deepEqual(f.rows.value[0].files, [])
  })
  /* review W1: the comments of the first page are on screen while the rest is
     still read, so they can be deleted and edited then */
  const slow = () => {
    let go
    const page = new Promise((r) => { go = () => r({ messages: [msg('m3', 'c')], next: null }) })
    return { more: () => page, go: () => go() }
  }
  const FIRST = { messages: [msg('m1', 'a'), msg('m2', 'b')], next: 'c1' }
  it('a comment deleted during the read stays away; its undo, during the read or after it, brings it back', async () => {
    for (const undo of ['never', 'during', 'after']) {
      const f = useIssueFiles()
      const rest = slow()
      const done = f.fill(f.start(ISSUE), FIRST, rest.more)
      f.removed('m1')
      f.removed('m1') /* the hub's own frame of the same delete */
      if (undo === 'during') f.restored('m1')
      rest.go()
      await done
      assert.deepEqual(ids(f).sort(), undo === 'during' ? ['m1', 'm2', 'm3'] : ['m2', 'm3'], undo)
      if (undo !== 'after') continue
      f.restored('m1')
      assert.deepEqual(ids(f).sort(), ['m1', 'm2', 'm3'])
      assert.equal(f.rows.value.find((m) => m.msg_id === 'm1').files.length, 1)
    }
  })
  it('a comment deleted during the read stays away when the same issue is read again; another issue starts clean', async () => {
    const f = useIssueFiles()
    const late = f.fill(f.start(ISSUE), FIRST, slow().more)
    f.removed('m1')
    await f.fill(f.start(ISSUE), { ...FIRST, next: null }, null)
    assert.deepEqual(ids(f), ['m2'])
    await f.fill(f.start({ key: 'SPL-2', task_id: 'task-2' }), { ...FIRST, next: null }, null)
    f.restored('m1')
    assert.deepEqual(ids(f), ['m1', 'm2'])
    void late
  })
  it('an edit during the read is applied to the rows it reads: a file taken off is not listed', async () => {
    const f = useIssueFiles()
    const rest = slow()
    const done = f.fill(f.start(ISSUE), FIRST, rest.more)
    f.edited({ msg_id: 'm2', files: [] })
    f.edited({ msg_id: 'm3', body: 'new text' })
    rest.go()
    await done
    assert.deepEqual(ids(f), ['m1', 'm3'])
    assert.deepEqual([f.rows.value[1].body, f.rows.value[1].files.length], ['new text', 1])
  })
  it('the onward read is of the same kind as the first page\'s: loadComments gives both side by side', () => {
    const src = readFileSync(new URL('../../src/composables/useIssueComments.ts', import.meta.url), 'utf8')
    const first = /getTopic\(issue\.task_id, \{ (order: 'desc', )?limit: \d+ \}\)/.exec(src)
    const more = /getTopic\(issue\.task_id, \{ (order: 'desc', )?limit: 200, (after|before) \}\)/.exec(src)
    assert.ok(first && more)
    assert.equal(Boolean(first[1]), Boolean(more[1]))
    assert.equal(more[2], more[1] ? 'before' : 'after')
  })
})
