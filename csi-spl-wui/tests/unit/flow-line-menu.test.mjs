// r17-08: the Flow list's row menu lives in composables/useFlowLineMenu.ts.
// No e2e drives Shift+F10 on a Flow row or an AI action on a folded line, so
// these pins hold the two lines a refactor could drop unseen.
// Run: node tests/unit/flow-line-menu.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')
const menu = src('src/composables/useFlowLineMenu.ts')

describe('useFlowLineMenu', () => {
  it('the menu key and Shift+F10 open a row menu (F10 alone does not)', () => {
    assert.match(menu, /ev\.key === 'ContextMenu' \|\| \(ev\.key === 'F10' && ev\.shiftKey\)/)
  })
  it('an AI action on a topic line marks the line read before it runs', () => {
    assert.match(menu, /id\.startsWith\('ai-'\) && line\.task_id\) \{\s*flow\.markOpened\(line\.key\)\s*aiError\.value = await aiList\.runTopic\(id, line\.task_id\)/)
  })
  it('FlowList takes its menu from the composable, its template unchanged', () => {
    const list = src('src/components/FlowList.vue')
    assert.match(list, /useFlowLineMenu\(\{ flow, listEl, stack, isLine, lineSummary, openLine, openPlace, openKey \}\)/)
    assert.match(list, /@menu="onMenu"[\s\S]*@press="onPress"[\s\S]*@keydown="onKey"/)
    assert.match(list, /@choose="onMenuChoose"/)
  })
  /* SPL-6781: Enter on a topic line opens it in its place, caught before the shared list's own Enter */
  it('Enter is caught on the list\'s parent and runs the place action; a menu open lets it be', () => {
    const list = src('src/components/FlowList.vue')
    assert.match(list, /ref="scrollEl"[^>]*@keydown\.capture="onEnter"/)
    assert.match(menu, /flowEnterOpen\(\(\) => \(menu\.row \|\| !flow\.activeKey \? null : entryOf\(flow\.activeKey\)\)/)
    assert.match(menu, /ev\.preventDefault\(\)\s*ev\.stopPropagation\(\)\s*void runLine\(row, 'place'\)/)
    assert.match(menu, /if \(id === 'place'\) return openPlace\(line\)/)
  })
})
