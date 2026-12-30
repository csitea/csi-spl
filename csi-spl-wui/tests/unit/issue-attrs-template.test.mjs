// SPL-9355 (spec 135 section 14.6, row P2-06b): a new issue has one input per
// required attribute, beside its description. The create sends each filled one
// as its own field and no `Name: value` line in the description; an epic and a
// feature send none; a mention in a field is told as one in the description is.
//
// Run: node --test tests/unit/issue-attrs-template.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

Object.assign(globalThis, { ref: vue.ref, reactive: vue.reactive, computed: vue.computed, watch: vue.watch })
const { useIssueDetailForm } = await importTsStubbed('src/composables/useIssueDetailForm.ts', {
  '~/utils/live-follow.mjs': { withSessionRetry: (_api, fn) => fn() },
})

function openForm() {
  const sent = []
  const pokes = []
  const asked = []
  globalThis.document = { querySelector: (sel) => ({ focus: () => asked.push(sel) }) }
  const f = vue.effectScope().run(() => useIssueDetailForm({
    api: { createIssue: async (body) => { sent.push(body); return { issue: { key: 'SPL-2', ...body } } } },
    phone: vue.computed(() => false), detail: vue.ref(null), creating: vue.ref(true), busy: vue.ref(false),
    saveError: vue.ref(''), saveReason: vue.ref(''), epics: vue.ref([]), epicF: vue.computed(() => ''),
    defaultDiscussion: vue.ref('d1'), failKey: String, save: async () => {}, hold: () => {}, created: () => {},
    poke: (p) => pokes.push(p), openIssueKey: async () => {},
  }))
  f.resetDraft()
  f.draft.title = 'T'
  return { ...f, sent, pokes, asked }
}
const attrsOf = (body) => Object.fromEntries(Object.entries(body).filter(([k]) => k.startsWith('attr_')))

describe('the new-issue form: one input per attribute (SPL-9355)', () => {
  it('a new draft has an empty description and the five attributes, empty', () => {
    const { draft, resetDraft } = openForm()
    assert.equal(draft.description, '')
    const empty = { attr_context: '', attr_scope: '', attr_acceptance: '', attr_anchor: '', attr_type: '' }
    assert.deepEqual({ ...draft.attrs }, empty)
    draft.attrs.attr_scope = 'x'
    resetDraft()
    assert.deepEqual({ ...draft.attrs }, empty)
  })
  it('the create sends the filled ones as fields, a blank one not at all, no line in the description', async () => {
    const f = openForm()
    f.draft.description = 'Text'
    Object.assign(f.draft.attrs || {}, { attr_context: 'why', attr_scope: ' \n', attr_type: 'Bug' })
    await f.createIssue()
    assert.equal(f.sent[0].description, 'Text')
    assert.deepEqual(attrsOf(f.sent[0]), { attr_context: 'why', attr_type: 'Bug' })
  })
  it('an epic and a feature send none', async () => {
    for (const kind of ['epic', 'feature']) {
      const f = openForm()
      Object.assign(f.draft, { kind, attrs: { ...f.draft.attrs, attr_context: 'why' } })
      await f.createIssue()
      assert.deepEqual([f.sent[0].description, attrsOf(f.sent[0]), f.pokes[0].text.includes('why')], ['', {}, false], kind)
    }
  })
  it('a mention in a field is in the text that notifies', async () => {
    const f = openForm()
    f.draft.description = 'Text'
    Object.assign(f.draft.attrs || {}, { attr_context: 'why', attr_acceptance: 'ask @c-002@box-a' })
    await f.createIssue()
    assert.equal(f.pokes[0].text, 'T\nText\nwhy\nask @c-002@box-a')
  })
  it('an issue with no Why is not sent, its input is asked for; an epic needs none', async () => {
    const f = openForm()
    f.draft.attrs.attr_context = ' \n'
    await f.createIssue()
    assert.deepEqual([f.canCreate.value, f.sent.length, f.asked], [false, 0, ['[data-test=issues-new-attr_context]']])
    f.draft.kind = 'epic'
    assert.equal(f.canCreate.value, true)
    await f.createIssue()
    assert.equal(f.sent.length, 1)
  })
})
