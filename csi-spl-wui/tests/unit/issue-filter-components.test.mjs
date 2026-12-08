// spec 039 FR-014, plan row T017e (SPL-7364): the Issues page draws its
// status, priority, assignee, label and deadline filters through one shared
// component each, in the desktop filter row (.issues-frow) and in the phone
// filter sheet alike, so the two can never drift apart. RED on a page that
// still writes the controls inline, GREEN once they are extracted.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs'
import { join, dirname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')
const read = (p) => readFileSync(join(SRC, p), 'utf8')
const readIf = (p) => (existsSync(join(SRC, p)) ? read(p) : '')
const page = read('pages/issues.vue')
const template = page.slice(0, page.indexOf('<script setup'))

function between(src, start, end) {
  const i = src.indexOf(start)
  assert.ok(i >= 0, `found ${start}`)
  const j = src.indexOf(end, i)
  assert.ok(j > i, `found ${end} after ${start}`)
  return src.slice(i, j)
}
const row = between(template, '<tr class="issues-frow">', '</tr>')
const sheet = between(template, 'data-test="issues-filter-sheet"', '</section>')

/* each field: its component, and a marker of the control written inline */
const FIELDS = [
  { name: 'IssueFilterStatus', inline: [/data-test="issues-filter-status-btn"/, /data-test="issues-filter-status-m-opt"/], modes: true },
  { name: 'IssueFilterPriority', inline: [/data-test="issues-filter-priority"/] },
  { name: 'IssueFilterAssignee', inline: [/test="issues-filter-assignee"/], modes: true },
  { name: 'IssueFilterLabel', inline: [/data-test="issues-filter-label"/] },
  { name: 'IssueFilterDeadline', inline: [/<DeadlinePicker/] },
]
const uses = (src, name) => src.match(new RegExp(`<${name}\\b[^>]*>`, 'g')) || []

describe('T017e: the five filter fields are shared components', () => {
  for (const f of FIELDS) {
    it(`${f.name}: one use in the desktop filter row and one in the phone sheet`, () => {
      assert.ok(existsSync(join(SRC, 'components', f.name + '.vue')), `components/${f.name}.vue exists`)
      assert.equal(uses(row, f.name).length, 1, `${f.name} in .issues-frow`)
      assert.equal(uses(sheet, f.name).length, 1, `${f.name} in the filter sheet`)
      for (const rx of f.inline) {
        assert.doesNotMatch(row, rx, `${f.name}: no inline control left in .issues-frow`)
        assert.doesNotMatch(sheet, rx, `${f.name}: no inline control left in the sheet`)
      }
      if (f.modes) {
        assert.match(uses(row, f.name)[0], /\bmode="row"/, `${f.name} row mode`)
        assert.match(uses(sheet, f.name)[0], /\bmode="sheet"/, `${f.name} sheet mode`)
      }
    })
  }

  it('each component keeps the data-test hooks the e2e tests drive', () => {
    const want = {
      IssueFilterStatus: ['issues-filter-status', 'issues-filter-status-btn', 'issues-filter-status-all', 'issues-filter-status-opt',
        'issues-filter-status-non-archived', 'issues-filter-status-m', 'issues-filter-status-m-opt'],
      IssueFilterPriority: ['issues-filter-priority'],
      IssueFilterAssignee: ['issues-filter-assignee', 'issues-filter-assignee-opt'],
      IssueFilterLabel: ['issues-filter-label'],
      IssueFilterDeadline: ['issues-filter-deadline-date', 'issues-filter-deadline-time'],
    }
    for (const [name, hooks] of Object.entries(want)) {
      const src = readIf(`components/${name}.vue`)
      for (const h of hooks) assert.ok(src.includes(`"${h}"`), `${name} carries ${h}`)
    }
  })

  it('the sheet assignee stays a full tap target tall, the row one keeps its width class', () => {
    const src = readIf('components/IssueFilterAssignee.vue')
    assert.match(src, /:tall="mode === 'sheet'"/)
    assert.match(src, /'issues-filter-assignee'/)
  })

  it('only pages/issues.vue mounts them, so the entry chunk does not grow', () => {
    const files = []
    const walk = (d) => {
      for (const n of readdirSync(d)) {
        const p = join(d, n)
        if (statSync(p).isDirectory()) walk(p)
        else if (/\.(vue|ts|mjs|js)$/.test(n)) files.push(p)
      }
    }
    walk(SRC)
    for (const p of files) {
      const rel = relative(SRC, p)
      if (rel === 'pages/issues.vue' || /^components\/IssueFilter[A-Z]\w*\.vue$/.test(rel)) continue
      const src = readFileSync(p, 'utf8')
      for (const f of FIELDS) assert.equal(src.includes(f.name), false, `${rel} names ${f.name}`)
    }
  })
})
