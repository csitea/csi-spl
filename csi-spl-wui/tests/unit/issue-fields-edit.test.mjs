// SPL-9355 (spec 135 section 14.6, row P2-06c): the save of one of an issue's
// 11 fields sends that field alone, '' when it is cleared, and a mention in it
// notifies as one in the description does. The real composable, a page of stubs.
import { before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

let useIssueDetailForm
before(async () => {
  /* Nuxt's auto-imports */
  Object.assign(globalThis, { ref: vue.ref, computed: vue.computed, reactive: vue.reactive, watch: vue.watch })
  ;({ useIssueDetailForm } = await importTsStubbed('src/composables/useIssueDetailForm.ts'))
})

function form(stored) {
  const saved = []
  const poked = []
  const r = Object.fromEntries(['detail', 'creating', 'busy', 'saveError', 'saveReason', 'epics', 'epicF', 'defaultDiscussion'].map((k) => [k, vue.ref(null)]))
  const save = async (key, body) => { saved.push([key, body]); return stored }
  return { f: useIssueDetailForm({ ...r, api: {}, save, poke: (p) => poked.push(p) }), saved, poked }
}

describe('saveField', () => {
  it('sends the one field, a cleared one as an empty text, and pokes with the text before', async () => {
    const { f, saved, poked } = form(true)
    assert.equal(await f.saveField('SPL-2', 'dod_ac', 'seen by @HUM-2@box-wui', 'old'), true)
    assert.equal(await f.saveField('SPL-2', 'attr_scope', '', 'old'), true)
    assert.deepEqual(saved, [['SPL-2', { dod_ac: 'seen by @HUM-2@box-wui' }], ['SPL-2', { attr_scope: '' }]])
    assert.deepEqual(poked[0], { text: 'seen by @HUM-2@box-wui', before: 'old', where: { issue: true, issueKey: 'SPL-2' } })
  })
  it('a save the hub refuses answers false and pokes nobody', async () => {
    const { f, poked } = form(false)
    assert.equal(await f.saveField('SPL-2', 'dod_go', '@HUM-2@box-wui', ''), false)
    assert.deepEqual(poked, [])
  })
})
