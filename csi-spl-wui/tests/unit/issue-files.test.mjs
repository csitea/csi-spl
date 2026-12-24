// HUM-10 (t1 43ebdf0b): files in an issue's comments and description.
// A description names a stored file with a markdown link (descFileLink) and
// its view reads the link back as a file card (descFileRefs).
//
// Run: node tests/unit/issue-files.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { descFileLink, descFileRefs, issueFileList, restOfTopic, uploadRefs } = await importTs('src/utils/issue-files.ts')

const SHA = 'a'.repeat(64)
const SHA2 = 'b'.repeat(64)
const URL_OF = (id) => `https://hub.example.com/v1/files/${id}`

describe('issue files', () => {
  it('uploadRefs: one blob ref per file, named after it', async () => {
    const files = [{ name: 'a.png' }, { name: 'b.txt' }]
    const refs = await uploadRefs(files, async (f) => ({ file_id: f.name === 'a.png' ? SHA : SHA2, sha256: f.name === 'a.png' ? SHA : SHA2, bytes: 7 }))
    assert.deepEqual(refs, [
      { mode: 'blob', kind: 'file', file_id: SHA, sha256: SHA, bytes: 7, name: 'a.png' },
      { mode: 'blob', kind: 'file', file_id: SHA2, sha256: SHA2, bytes: 7, name: 'b.txt' },
    ])
  })

  it('descFileLink -> descFileRefs round-trips name, id and size', () => {
    const md = descFileLink({ name: 'shot.png', file_id: SHA, bytes: 1234 }, URL_OF(SHA))
    assert.equal(md, `[shot.png](${URL_OF(SHA)}#bytes=1234)`)
    assert.deepEqual(descFileRefs(`see\n${md}\nthanks`), [
      { mode: 'blob', kind: 'file', file_id: SHA, sha256: SHA, bytes: 1234, name: 'shot.png' },
    ])
  })

  it('a name with brackets or a line break cannot end the link early', () => {
    const md = descFileLink({ name: 'a]b[\nc.png', file_id: SHA, bytes: 1 }, URL_OF(SHA))
    assert.equal(descFileRefs(md)[0].name, 'a b c.png')
  })

  it('a relative (mock) url still reads back; once per file, in order', () => {
    const text = `[x](/v1/files/${SHA2}) and [y](/v1/files/${SHA}#bytes=3) and [x again](/v1/files/${SHA2})`
    assert.deepEqual(descFileRefs(text).map((r) => r.name), ['x', 'y'])
  })

  it('an ordinary link or a short id is not a file', () => {
    assert.deepEqual(descFileRefs('[home](https://example.com/) [f](https://h/v1/files/abc)'), [])
    assert.deepEqual(descFileRefs(''), [])
  })
})

/* SPL-9233: the issue dialog's Attachments section */
const ref = (id, name = 'f') => ({ mode: 'blob', kind: 'file', file_id: id, sha256: id, bytes: 1, name })
const row = (id, ts, files, from = 'HUM-1') => ({ msg_id: id, from, ts, files })

describe('issueFileList', () => {
  const T1 = '2026-12-01T10:00:00Z'
  const T2 = '2026-12-02T10:00:00Z'
  it('lists the files of the comments and of the description, newest first', () => {
    const got = issueFileList(descFileLink(ref(SHA2, 'd.txt'), URL_OF(SHA2)), [
      row('m1', T1, [ref(SHA2, 'd.txt')]), row('m2', T2, [ref(SHA, 'c.txt')], 'HUM-2'), row('m3', T2, undefined),
    ])
    assert.deepEqual(got.map((f) => [f.file.name, f.from, f.ts, f.msgId, f.inDescription]), [
      ['c.txt', 'HUM-2', T2, 'm2', false], ['d.txt', 'HUM-1', T1, 'm1', true],
    ])
  })
  it('a file two comments carry is listed once, as the first one\'s, with both carriers', () => {
    const got = issueFileList('', [row('m2', T2, [ref(SHA)], 'HUM-2'), row('m1', T1, [ref(SHA)])])
    assert.equal(got.length, 1)
    assert.equal(got[0].from, 'HUM-1')
    assert.deepEqual(got[0].carriers, ['m1', 'm2'])
  })
  it('a file only the description names is listed last, with nobody and no date', () => {
    const got = issueFileList(descFileLink(ref(SHA2, 'd.txt'), URL_OF(SHA2)), [row('m1', T1, [ref(SHA)])])
    assert.deepEqual(got.map((f) => [f.key, f.from, f.ts, f.carriers.length]), [[SHA, 'HUM-1', T1, 1], [SHA2, '', '', 0]])
  })
  it('no file, no row', () => assert.deepEqual(issueFileList('text', [row('m1', T1, [])]), []))
})

describe('restOfTopic', () => {
  const pages = { a: { messages: [1, 2], next: 'b' }, b: { messages: [3], next: null } }
  it('reads every page after the cursor, and none without one', async () => {
    const asked = []
    const read = async (after) => { asked.push(after); return pages[after] }
    assert.deepEqual(await restOfTopic(read, 'a'), [1, 2, 3])
    assert.deepEqual(asked, ['a', 'b'])
    assert.deepEqual(await restOfTopic(read, null), [])
    assert.equal(asked.length, 2)
  })
  it('a page that fails, or a cursor that stands still, is an error, never a part of the rows', async () => {
    await assert.rejects(restOfTopic(async (a) => { if (a === 'b') throw new Error('down'); return pages[a] }, 'a'))
    await assert.rejects(restOfTopic(async () => ({ messages: [1], next: 'a' }), 'a'), /stands still/)
  })
})
