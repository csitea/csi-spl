// SPL-9355 (spec 135 section 14.6, row P2-06d): the 11 fields of an issue are
// kept from the hub's answer, shown read only on the open issue, named in its
// history and carried by the AI subject; a list row of the mock has none.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createMockIssues, normalizeIssue } from '../../src/utils/issues.mjs'
import { aiSubject } from '../../src/utils/msg-ai-actions.mjs'

const FIELDS = ['attr_context', 'attr_scope', 'attr_acceptance', 'attr_anchor', 'attr_type', 'dod_ac', 'dod_review', 'dod_go', 'dod_checks', 'dod_trace', 'dod_deploy']
const src = (p) => readFileSync(new URL(`../../src/${p}`, import.meta.url), 'utf8')
const LINK = { discussions: ['bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'] }

describe('the 11 issue fields', () => {
  it('normalizeIssue keeps each; an answer without them reads empty', () => {
    const raw = Object.fromEntries(FIELDS.map((f) => [f, `${f} text`]))
    const pick = (i) => Object.fromEntries(FIELDS.map((f) => [f, i[f]]))
    assert.deepEqual(pick(normalizeIssue({ key: 'SPL-2', ...raw })), raw)
    assert.deepEqual(pick(normalizeIssue({ key: 'SPL-2' })), Object.fromEntries(FIELDS.map((f) => [f, ''])))
  })
  it('the mock: get(ref) has them, a list row has none, the history names one without its text', () => {
    const hub = createMockIssues()
    const { key } = hub.create({ ...LINK, title: 'a', attr_context: 'why' }).issue
    assert.equal(hub.get(key).issue.attr_context, 'why')
    assert.equal(hub.list('').issues.find((i) => i.key === key).attr_context, '')
    hub.update(key, { dod_ac: 'seen green' })
    const ev = hub.history(key).events.filter((e) => e.event === 'changed')
    assert.deepEqual(ev.map((e) => [e.field, e.old, e.new]), [['dod_ac', null, null]])
  })
  it('the AI subject carries the set ones, once, and none on an epic or a feature', () => {
    const issue = { kind: 'issue', key: 'SPL-2', title: 'T', description: 'Text\n**Context / Why:** why', attr_context: 'why', attr_scope: 'To be defined', attr_type: 'Bug', dod_ac: 'line 1\nline 2', dod_go: ' ' }
    assert.equal(aiSubject('issue', issue).body, 'T\n\nText\n**Context / Why:** why\n\nType: Bug\nAC verified: line 1\nline 2')
    for (const kind of ['epic', 'feature']) assert.equal(aiSubject('issue', { ...issue, kind, description: '' }).body, 'T')
  })
  it('every field has its name and the unset text in every place that shows it', () => {
    const { issues } = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8'))
    assert.ok(issues.field_unset)
    for (const f of FIELDS) assert.ok(issues[`field_${f}`], f)
    assert.match(src('components/IssueHistory.vue'), /ISSUE_FIELDS\.map\(\(f\) => \[f, `issues\.field_\$\{f\}`\]\)/)
    assert.match(src('pages/issues.vue'), /<LazyIssueFields v-if="detail && !creating && !isTopKind\(detail\.kind\)"/)
  })
})
