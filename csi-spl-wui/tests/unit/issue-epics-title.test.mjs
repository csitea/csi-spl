// SPL-6685: the Issues section's "Epics and features" panel shows a row's
// title without a leading "Spec NNN - " (display only).
//
// Run: node --test tests/unit/issue-epics-title.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { epicDisplayTitle } from '../../src/utils/issues-view.mjs'

describe('epicDisplayTitle', () => {
  it('drops a leading "Spec NNN - "', () => {
    assert.equal(epicDisplayTitle('Spec 039 - Foo'), 'Foo')
  })
  it('drops a doubled "Spec NNN - Spec NNN: "', () => {
    assert.equal(epicDisplayTitle('Spec 039 - Spec 039: Foo'), 'Foo')
  })
  it('leaves a title with no prefix unchanged (control)', () => {
    assert.equal(epicDisplayTitle('Foo'), 'Foo')
    assert.equal(epicDisplayTitle('Foo Spec 039 - Bar'), 'Foo Spec 039 - Bar')
  })
  it('returns the empty string for an empty or missing title', () => {
    assert.equal(epicDisplayTitle(''), '')
    assert.equal(epicDisplayTitle(undefined), '')
  })
  it('keeps a title that is only the prefix', () => {
    assert.equal(epicDisplayTitle('Spec 039 - '), 'Spec 039 - ')
  })
})
