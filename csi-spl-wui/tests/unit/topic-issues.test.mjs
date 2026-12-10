// SPL-7662 (owner HUM-10, t1 topic 8c4ce6ab, msgs 2bae893f, 702d6801,
// b101d58e): topic header linked-issue controls — two accordion groups (OK for
// done/diss, NOK for all other statuses), placed in .topic-head__row2 right of
// the priority control, with a single not-done issue shown as a direct link
// chip between the OK and NOK icons.
//
// Run: node tests/unit/topic-issues.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { importTs } from './lib/load-ts.mjs'
import { ON_DEMAND_COMPONENTS } from '../../src/utils/i18n-first-screen.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('topic issue grouping rule (SPL-7662)', () => {
  it('done and diss (plus legacy canceled) count as done; every open status counts as not-done', async () => {
    const { isDoneIssueStatus } = await importTs('src/utils/topic-issues.ts')
    for (const s of ['done', 'diss', 'canceled', ' DONE ', 'Diss']) {
      assert.equal(isDoneIssueStatus(s), true, `expected done for ${JSON.stringify(s)}`)
    }
    for (const s of ['eval', 'todo', 'wip', 'blocked', 'onhold', 'paused', 'qas', 'backlog', 'in_progress', 'in_review', '', null, undefined, 'other']) {
      assert.equal(isDoneIssueStatus(s), false, `expected not-done for ${JSON.stringify(s)}`)
    }
  })

  it('empty or invalid input produces zero total and no singleNotDone', async () => {
    const { groupTopicIssues } = await importTs('src/utils/topic-issues.ts')
    for (const input of [[], null, undefined, [null, { status: 'todo' }]]) {
      const g = groupTopicIssues(input)
      assert.deepEqual(g, { done: [], notDone: [], singleNotDone: null, total: 0 })
    }
  })

  it('partitions done/diss vs open statuses and surfaces singleNotDone only when notDone.length === 1', async () => {
    const { groupTopicIssues } = await importTs('src/utils/topic-issues.ts')
    const mk = (key, status, title = `Title ${key}`) => ({ key, status, title, href: `/issues?issue=${key}` })

    const onlyDone = groupTopicIssues([mk('SPL-1', 'done'), mk('SPL-2', 'diss')])
    assert.deepEqual(onlyDone.done.map((i) => i.key), ['SPL-1', 'SPL-2'])
    assert.deepEqual(onlyDone.notDone, [])
    assert.equal(onlyDone.singleNotDone, null)
    assert.equal(onlyDone.total, 2)

    const oneOpen = groupTopicIssues([mk('SPL-1', 'done'), mk('SPL-2', 'todo'), mk('SPL-3', 'diss')])
    assert.deepEqual(oneOpen.done.map((i) => i.key), ['SPL-1', 'SPL-3'])
    assert.deepEqual(oneOpen.notDone.map((i) => i.key), ['SPL-2'])
    assert.equal(oneOpen.singleNotDone?.key, 'SPL-2')
    assert.equal(oneOpen.total, 3)

    const onlyOneOpen = groupTopicIssues([mk('SPL-9', 'wip')])
    assert.deepEqual(onlyOneOpen.done, [])
    assert.deepEqual(onlyOneOpen.notDone.map((i) => i.key), ['SPL-9'])
    assert.equal(onlyOneOpen.singleNotDone?.key, 'SPL-9')
    assert.equal(onlyOneOpen.total, 1)

    const twoOpen = groupTopicIssues([mk('SPL-1', 'done'), mk('SPL-2', 'wip'), mk('SPL-3', 'blocked')])
    assert.deepEqual(twoOpen.done.map((i) => i.key), ['SPL-1'])
    assert.deepEqual(twoOpen.notDone.map((i) => i.key), ['SPL-2', 'SPL-3'])
    assert.equal(twoOpen.singleNotDone, null)
    assert.equal(twoOpen.total, 3)
  })
})

describe('topic header placement, lazy on-demand gate, and accessibility (SPL-7662)', () => {
  for (const pane of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
    it(`${pane} mounts LazyTopicIssueChips in .topic-head__row2 right after prio`, () => {
      const src = read(pane)
      const head = src.slice(src.indexOf('<header>'), src.indexOf('</header>'))
      const row2 = head.slice(head.indexOf('class="topic-head__row2"'))
      const prio = row2.indexOf('<LazyTopicPriorityChooser')
      const issues = row2.indexOf('<LazyTopicIssueChips')
      const clip = row2.indexOf('<LazyCardClipControl')
      assert.ok(prio > 0 && issues > prio && clip > issues,
        `expected prio (${prio}) < issues (${issues}) < clip (${clip}) in ${pane}`)
      assert.equal(src.split('<LazyTopicIssueChips').length, 2, `${pane} mounts LazyTopicIssueChips once`)
    })
  }

  it('TopicIssueChips stays lazy and off the first-screen i18n bundle', () => {
    assert.equal(ON_DEMAND_COMPONENTS['components/TopicIssueChips.vue'], 'idle')
    const chips = read('src/components/TopicIssueChips.vue')
    assert.doesNotMatch(chips, /:style=/)
    assert.match(chips, /te\('topic\.issue_groups\.done_label'\)/)
    assert.match(chips, /aria-expanded/)
    assert.match(chips, /Escape/)
    assert.match(chips, /var\(--spacing-/)
  })
})
