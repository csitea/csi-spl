// SPL-8203, phase 1: the new-issue draft opens with the required attribute
// lines (Context / Why; Scope & Non-Goals, SPL-8204; Acceptance Criteria,
// SPL-8205; Traceability anchor, SPL-8206; Type & Priority, SPL-8207) as a template in
// Description, in the hub's order and
// spelling (hub/issue_required_attrs.go IssueAttrLines), each value empty
// for the person to fill in, and the issue form uses it.
//
// Run: node --test tests/unit/issue-attrs-template.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { importTs } from './lib/load-ts.mjs'

/* via importTs: the unit suite also runs on node 20, which cannot load .ts */
const { ISSUE_ATTR_LINES, issueAttrsTemplate } = await importTs('src/utils/issue-attrs.ts')

const root = fileURLToPath(new URL('../../', import.meta.url))

describe('issueAttrsTemplate', () => {
  it('starts with Context / Why, each line an empty "Name: " value', () => {
    assert.equal(ISSUE_ATTR_LINES[0], 'Context / Why')
    assert.equal(issueAttrsTemplate(), ISSUE_ATTR_LINES.map((n) => `${n}: \n`).join(''))
    assert.ok(issueAttrsTemplate().startsWith('Context / Why: \n'))
  })
  it('has Scope & Non-Goals as its second line (SPL-8204)', () => {
    assert.equal(ISSUE_ATTR_LINES[1], 'Scope & Non-Goals')
    assert.ok(issueAttrsTemplate().startsWith('Context / Why: \nScope & Non-Goals: \n'))
  })
  it('has Acceptance Criteria as its third line (SPL-8205)', () => {
    assert.equal(ISSUE_ATTR_LINES[2], 'Acceptance Criteria')
    assert.ok(issueAttrsTemplate().startsWith('Context / Why: \nScope & Non-Goals: \nAcceptance Criteria: \n'))
  })
  it('has Traceability anchor as its fourth line (SPL-8206)', () => {
    assert.equal(ISSUE_ATTR_LINES[3], 'Traceability anchor')
    assert.ok(issueAttrsTemplate().includes('\nAcceptance Criteria: \nTraceability anchor: \n'))
  })
  it('has Type & Priority as its fifth line (SPL-8207)', () => {
    assert.equal(ISSUE_ATTR_LINES[4], 'Type & Priority')
    assert.ok(issueAttrsTemplate().includes('\nTraceability anchor: \nType & Priority: \n'))
  })
  it('names exactly the hub\'s IssueAttrLines', () => {
    const go = readFileSync(`${root}../csi-spl-api/src/go/spool-hub-api/internal/hub/issue_required_attrs.go`, 'utf8')
    const m = go.match(/var IssueAttrLines = \[\]string\{([^}]*)\}/)
    assert.ok(m, 'IssueAttrLines not found in the hub')
    const hub = [...m[1].matchAll(/"([^"]+)"/g)].map((x) => x[1])
    assert.deepEqual([...ISSUE_ATTR_LINES], hub)
  })
  it('is what a new draft starts with (useIssueDetailForm newDraft)', () => {
    const src = readFileSync(`${root}src/composables/useIssueDetailForm.ts`, 'utf8')
    const draft = src.slice(src.indexOf('function newDraft()'), src.indexOf('/* what the form shows'))
    assert.match(draft, /description: issueAttrsTemplate\(\)/)
  })
})
