// SPL-9212 (owner HUM-10, csitea 4d6d2bf6, msg fe3f61d8): a link in a poll
// option or question is CLICKABLE, on the option's own line (b97d8aff).
// Before SPL-9212 PollForm.vue rendered `{{ o.text }}` as plain text, so
// neither `[label](url)` nor a bare URL opened.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

import { pollTextParts } from '../../src/utils/poll-links.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')

describe('pollTextParts: option text -> text and link parts', () => {
  it('a markdown link becomes its label with the href', () => {
    assert.deepEqual(pollTextParts('[Software Engineers, Agentic AI](https://example.com/1)'), [
      { text: 'Software Engineers, Agentic AI', href: 'https://example.com/1' },
    ])
  })
  it('text around a markdown link stays text, in order', () => {
    assert.deepEqual(pollTextParts('Apply: [the gig](https://example.com/g?id=7) today'), [
      { text: 'Apply: ' },
      { text: 'the gig', href: 'https://example.com/g?id=7' },
      { text: ' today' },
    ])
  })
  it('a bare https URL is a link; closing punctuation is not part of it', () => {
    assert.deepEqual(pollTextParts('Senior dev, Helsinki https://example.com/jobs/42.'), [
      { text: 'Senior dev, Helsinki ' },
      { text: 'https://example.com/jobs/42', href: 'https://example.com/jobs/42' },
      { text: '.' },
    ])
  })
  it('a bare http URL is a link too', () => {
    assert.deepEqual(pollTextParts('http://example.com/a'), [{ text: 'http://example.com/a', href: 'http://example.com/a' }])
  })
  it('two links in one option', () => {
    const parts = pollTextParts('[one](https://example.com/1) or https://example.com/2')
    assert.deepEqual(parts.filter((p) => p.href).map((p) => p.href), ['https://example.com/1', 'https://example.com/2'])
  })
  it('control: plain text is one text part, empty text is none', () => {
    assert.deepEqual(pollTextParts('Deploy now'), [{ text: 'Deploy now' }])
    assert.deepEqual(pollTextParts(''), [])
    assert.deepEqual(pollTextParts(undefined), [])
  })
  it('only http(s): javascript:, data:, mailto: and relative links stay text', () => {
    for (const s of ['[x](javascript:alert(1))', '[x](data:text/html,hi)', '[x](mailto:a@example.com)', '[x](/channel/alerts)', 'javascript:alert(1)']) {
      assert.deepEqual(pollTextParts(s), [{ text: s }], s)
    }
  })
  it('markup in the text stays text: no part carries html', () => {
    const parts = pollTextParts('<img src=x onerror=alert(1)> [<b>x</b>](https://example.com/)')
    assert.equal(parts[0].text, '<img src=x onerror=alert(1)> ')
    assert.deepEqual(parts[1], { text: '<b>x</b>', href: 'https://example.com/' })
  })
})

describe('PollForm.vue renders option and question links as anchors, never v-html', () => {
  const vue = readFileSync(join(WUI, 'src/components/PollForm.vue'), 'utf8')
  it('option and question text go through pollTextParts', () => {
    assert.match(vue, /pollTextParts\(o\.text\)/)
    assert.match(vue, /pollTextParts\(q\.text\)/)
  })
  it('a link part is an <a> opening a new tab with noopener noreferrer', () => {
    assert.match(vue, /<a v-if="part\.href"[^>]*:href="part\.href"[^>]*target="_blank"[^>]*:rel="NEW_TAB_REL"/)
  })
  it('no v-html in the form', () => {
    assert.doesNotMatch(vue, /v-html/)
  })
})
