// The topic page (/t/:id) is the thread alone (TopicPane), beside the
// shell's left panel: its Topics list went with the Topics view (owner
// HUM-10, t1 e4bfddb1, msg a78e06c8). The title is the topic text, never the
// raw id.
// Run: node --test tests/unit/topic-page-header.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { rowTitle } from '../../src/utils/view-api.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')
const page = read('src/pages/t/[task_id].vue')
const template = page.slice(page.indexOf('<template>'), page.lastIndexOf('</template>'))
const css = read('src/assets/css/main.css')

describe('the topic page is the thread alone', () => {
  it('no Topics list of its own: no rows, no list heading', () => {
    assert.doesNotMatch(template, /data-test="topic-browse-list"/)
    assert.doesNotMatch(template, /v-for=/)
    assert.doesNotMatch(template, /nav\.topics|pages\.index/)
    assert.doesNotMatch(page, /viewer\.topics|loadTopics/)
    /* the shared row title helper still strips markdown for every other list */
    assert.equal(rowTitle('Welcome to **#lobby**.'), 'Welcome to #lobby.')
    assert.equal(rowTitle('**ROTATION FAILED**'), 'ROTATION FAILED')
    assert.equal(rowTitle('**bold**'), 'bold')
  })

  it('the thread is TopicPane, never the raw id', () => {
    assert.match(template, /data-test="topic-browse"/)
    assert.match(template, /data-test="topic-browse-thread"/)
    assert.match(template, /<TopicPane\s*\/>/)
    assert.doesNotMatch(template, /shortId/)
    assert.doesNotMatch(template, /<code/)
    assert.doesNotMatch(template, /<LiveFeed/)
    assert.doesNotMatch(page, /topic\.list_title/)
  })

  it('the thread fills the page and stays in its column', () => {
    assert.match(css, /\.topic-browse \{[^}]*display: flex;/)
    assert.doesNotMatch(css, /\.topic-browse__list/)
    assert.match(css, /\.topic-browse__thread > \.topic \{[^}]*width: auto;/)
    assert.match(css, /\.topic-browse__thread > \.topic \{[^}]*position: relative;/)
    assert.match(css, /\.topic-browse__thread > \.topic \{[^}]*top: auto;/)
  })

  it('a phone shows the thread; its X leaves for the front door', () => {
    assert.doesNotMatch(page, /phoneThread/)
    assert.match(template, /:data-phone="stack\.isMobile\.value \? 'thread' : undefined"/)
    assert.doesNotMatch(css, /data-phone="list"/)
    assert.match(page, /stack\.rightPanel\(/)
    assert.match(page, /if \(!was \|\| open \|\| !taskId\.value\) return/)
    assert.match(page, /void navigateTo\(localePath\('\/'\), \{ replace: true \}\)/)
    /* SPL-4853: only while the reader is still on /t/<id>, or a menu jump that
       closes the topic after it left (Open in channels view) lands in #lobby */
    assert.match(page, /if \(!\/\\\/t\\\/\[\^\/\]\+\$\/\.test\(String\(useRouter\(\)\.currentRoute\.value\.path/)
  })

  it('a thread title has no Topic: prefix and a four-side border at every width', () => {
    assert.doesNotMatch(page, /topic\.list_title/)
    const en = JSON.parse(read('i18n/locales/en.json'))
    assert.equal(en.topic.list_title, 'Topic: {text}')
    for (const rel of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
      const s = read(rel)
      assert.match(s, /class="topic-heading__label"/)
      assert.match(s, /t\('topic\.list_title', \{ text: '' \}\)/)
      assert.match(s, /class="topic-heading__text"/)
      assert.match(s, /t\('topic\.list_title', \{ text: titleText\.value \}\)/)
    }
    assert.match(css, /^\.topic-heading__label \{ display: none; \}\n\.feed-header__bar, \.channels-head, \.topic-heading__title \{\n  background: var\(--color-accent\);\n  color: var\(--color-on-accent\);\n\}\n\.topic-heading__title \{\n  box-shadow: none;\n  border: 1px solid var\(--color-border\);\n\}/m)
    assert.doesNotMatch(css, /@media \(max-width: 820px\) \{\n  \.topic-heading__label/)
    assert.doesNotMatch(css, /\.topic-heading__title,\n\.search-row\.active/)
    assert.match(css, /\.topic\.selected,\n\.search-row\.active \{\n  background: var\(--color-selected\);\n  box-shadow: inset var\(--select-bar-w\) 0 0 var\(--focus-ring\);\n\}/)
  })

  /* plainText from plain-text.mjs, not rowTitle: view-api.mjs is in the entry
     chunk, and a live rowTitle pulls plainText into the initial JS (+0.4 KB
     gzip, over ci_initial_gzip_kb). SPL-9798: plainText cuts the whole body
     to TOPIC_TITLE_CHARS after the marks are gone, never before. */
  it('every topic header strips markdown from the title through plainText (SPL-1683)', () => {
    const topicPane = read('src/components/TopicPane.vue')
    assert.match(topicPane, /plainText\(body, TOPIC_TITLE_CHARS\)/)
    const livePane = read('src/components/LiveTopicPane.vue')
    assert.match(livePane, /plainText\(topicRootBody\(pane\.messages, messageRooted\.value \? topic\.rootMsg : null\), TOPIC_TITLE_CHARS\)\)/)
    const dmPage = read('src/pages/dm/[peer].vue')
    assert.match(dmPage, /plainText\(topicRootBody\(data\.messages \|\| \[\], topic\.rootMsg\), TOPIC_TITLE_CHARS\) : ''/)
    for (const src of [topicPane, livePane, dmPage]) assert.doesNotMatch(src, /topicTitleFromRows/)
    for (const src of [topicPane, livePane, dmPage]) assert.doesNotMatch(src, /\browTitle\b/)
  })

  it('rowTitle with no gist strips each inline mark (e.g., **bold** -> bold)', () => {
    assert.equal(rowTitle('**bold**', ''), 'bold')
    assert.equal(rowTitle('__bold__', ''), 'bold')
    assert.equal(rowTitle('*italic*', ''), 'italic')
    assert.equal(rowTitle('~~strike~~', ''), 'strike')
    assert.equal(rowTitle('`code`', ''), 'code')
    assert.equal(rowTitle('[link](url)', ''), 'link')
    assert.equal(rowTitle('**ROTATION FAILED**', ''), 'ROTATION FAILED')
  })
})
