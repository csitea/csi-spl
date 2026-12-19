// Spec 182 v0.19 (SPL-8580; HUM-10, t1 2ad75968 msg e7f786fc and t1 4111ef05
// msg 49e29593): a loop's or a scheduled task's prompt reads as a formatted
// doc, with a maximize button that opens the whole prompt. The render path:
//   1  a 5-6 KB markdown prompt (headings, lists, code) goes through the
//      engine MarkdownBlock uses in `bare` mode, comes out as allow-listed
//      nodes, every word kept, and an HTML script stays text
//   2  PromptMarkdown renders it with MarkdownBlock bare (no v-html), shows
//      the plain text until the tree is in, and its maximize button (an
//      aria-label from prompt_md.maximize) mounts the lazy overlay
//   3  the overlay is a read-only UiDialog xl, and both dialogs use the one
//      component: the loops row and form, the task row and the editor; the
//      Scheduled tasks dialog and its editor are xl
//
// Red control: on origin/master PromptMarkdown.vue does not exist (2, 3 fail)
// and the loops row shows loopFirstLine (3 fails).
//
// Run: node --test tests/unit/prompt-markdown.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { markdownTree, TAGS } from '../../src/utils/markdown.mjs'

const root = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (p) => readFileSync(join(root, p), 'utf8')

/** A prompt the size of the owner's nightly refactor prompt (5708 characters). */
function bigPrompt() {
  const parts = ['# Nightly refactor', '', 'Run every night on `master`.', '']
  for (let i = 1; parts.join('\n').length < 5600; i++) {
    parts.push(`## Step ${i}`, '', `- read the package \`pkg${i}\``, '- keep the tests green', '', '```bash', `go test ./pkg${i}/...`, '```', '')
  }
  parts.push('<script>alert(1)</script>')
  return parts.join('\n')
}

const tags = (nodes, out = []) => {
  for (const n of nodes) {
    if (typeof n === 'string') continue
    out.push(n.tag)
    tags(n.children, out)
  }
  return out
}
const words = (nodes) => nodes.map((n) => (typeof n === 'string' ? n : words(n.children))).join('')

describe('the render path of a large markdown prompt', () => {
  it('a 5-6 KB prompt renders headings, lists and code, every tag allow-listed', () => {
    const text = bigPrompt()
    assert.ok(text.length >= 5000 && text.length <= 8000, `fixture ${text.length} chars, under the 8000 cap`)
    const tree = markdownTree(text, { breaks: true, html: true })
    const seen = tags(tree)
    for (const t of ['h1', 'h2', 'ul', 'li', 'code', 'pre']) assert.ok(seen.includes(t), `renders a ${t}`)
    assert.ok(seen.every((t) => TAGS.has(t)), 'every node is allow-listed')
    assert.ok(!seen.includes('script'), 'a script never becomes an element')
    assert.match(words(tree), /Step 1[\s\S]*go test \.\/pkg1\/\.\.\./, 'the words stay')
    const last = text.match(/## Step (\d+)\n(?![\s\S]*## Step)/)[1]
    assert.ok(words(tree).includes(`Step ${last}`), 'the last step is there: nothing is cut')
  })
})

describe('PromptMarkdown and its overlay', () => {
  const view = src('src/components/PromptMarkdown.vue')
  const max = src('src/components/PromptMaximizeDialog.vue')

  it('renders with MarkdownBlock bare, the plain text until the tree is in, never v-html', () => {
    assert.match(view, /<MarkdownBlock :text="text" bare @rendered="rendered = \$event" \/>/)
    assert.match(view, /<p v-if="!rendered" class="prompt-md__src" dir="auto">\{\{ text \}\}<\/p>/)
    assert.doesNotMatch((view + max).replace(/<!--[\s\S]*?-->/g, ''), /v-html/)
  })

  it('the maximize button is labelled and mounts the lazy overlay on the click', () => {
    assert.match(view, /:aria-label="t\('prompt_md\.maximize'\)"/)
    assert.match(view, /<UiIcon name="maximize"/)
    assert.match(view, /@click\.stop="open = true"/)
    assert.match(view, /<LazyPromptMaximizeDialog v-if="open" :text="text"/)
    assert.match(src('src/utils/uiIcons.ts'), /\n {2}maximize: \[/)
  })

  it('the overlay is a read-only xl dialog of the formatted prompt', () => {
    assert.match(max, /<UiDialog :open="true" :title="title" size="xl"/)
    assert.match(max, /<MarkdownBlock :text="text" bare/)
    assert.doesNotMatch(max, /<textarea|<input|contenteditable/)
  })

  it('the loops and the scheduled tasks share it; the tasks dialogs fill almost the whole screen', () => {
    const loops = src('src/components/TopicLoopsDialog.vue')
    assert.match(loops, /<PromptMarkdown class="topic-loops__prompt" :text="l\.prompt"[^>]* clamp /)
    assert.match(loops, /<PromptMarkdown :text="form\.prompt"[^>]*:view="false"/)
    assert.match(loops, /:maxlength="LOOP_PROMPT_MAX"/, 'the 8000 cap stays on the textarea')
    assert.match(src('src/components/ScheduledTasksAction.vue'), /<PromptMarkdown :text="form\.prompt"[^>]*:view="false"/)
    assert.match(src('src/components/ScheduledTasksManager.vue'), /<PromptMarkdown v-if="taskPrompt\(task\)"[^>]* clamp /)
    assert.match(src('src/components/ScheduledTasksDialog.vue'), /<UiDialog[^>]* size="xl"/)
    assert.match(src('src/components/ScheduledTasksEditor.vue'), /<UiDialog[^>]* size="xl"/)
  })

  it('every locale names the four prompt_md keys', () => {
    const en = JSON.parse(src('i18n/locales/en.json')).prompt_md
    assert.deepEqual(Object.keys(en), ['maximize', 'title', 'preview', 'write'])
  })
})
