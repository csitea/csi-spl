// SPL-6756: a failed multicast chunk load must not eat the typed text.
// The handler lives in TopBar's plain script (already loaded). This file
// transpiles that block and drives runOmniboxMulticast with a load that rejects.
//
// Run: node --test tests/unit/omnibox-multicast-chunk.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const top = readFileSync(join(WUI, 'src/components/TopBar.vue'), 'utf8')
const block = /<script lang="ts">([\s\S]*?)<\/script>/.exec(top)
assert.ok(block, 'TopBar plain script block')
const js = ts.transpileModule(block[1], {
  compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 },
  fileName: 'TopBar-multicast.ts',
}).outputText
const { runOmniboxMulticast } = await import('data:text/javascript,' + encodeURIComponent(js))

const picks = [
  { task_id: 't1', channel: 'c', title: 'One' },
  { task_id: 't2', channel: 'c', title: 'Two' },
]
const files = [{ name: 'a.txt' }]

function drive(over = {}) {
  const order = []
  const restored = []
  const shown = []
  const h = {
    busy: over.busy === true,
    text: 'hello topics',
    files,
    picks,
    setBusy(on) { order.push('busy:' + on); h.busy = on },
    setOpen(on) { order.push('open:' + on) },
    clear() { order.push('clear') },
    clearError() { order.push('clearError') },
    restore(text, picked) {
      order.push('restore:' + text + ':files:' + picked.length)
      restored.push({ text, files: picked })
    },
    showError(err) {
      order.push('error:' + String(err && err.message))
      shown.push(err)
    },
    load: over.load || (async () => {
      order.push('load')
      const sendNow = over.sendNow || (async () => { order.push('send'); return true })
      return { sendNow }
    }),
  }
  return { h, order, restored, shown }
}

describe('SPL-6756 omnibox multicast chunk', () => {
  it('a failed chunk load sets busy first, then restores the typed text and the files', async () => {
    const d = drive({
      load: async () => { d.order.push('load'); throw new Error('chunk') },
    })
    let threw = ''
    try {
      await runOmniboxMulticast(d.h)
    } catch (err) {
      threw = String(err && err.message)
    }
    assert.deepEqual({ threw, order: d.order }, {
      threw: '',
      order: ['busy:true', 'clearError', 'load', 'error:chunk', 'restore:hello topics:files:1', 'busy:false', 'open:false'],
    })
    assert.ok(d.order.indexOf('busy:true') < d.order.indexOf('load'))
    assert.equal(d.restored.length, 1)
    assert.equal(d.restored[0].text, 'hello topics')
    assert.equal(d.restored[0].files, files)
    assert.equal(d.shown[0].message, 'chunk')
    assert.equal(d.h.busy, false)
    assert.equal(d.order.includes('open:true'), false)
    assert.equal(d.order.includes('clear'), false)
  })

  it('a second call while busy does not load the chunk again', async () => {
    let release
    const gate = new Promise((r) => { release = r })
    const d = drive({
      load: async () => {
        d.order.push('load')
        await gate
        return { sendNow: async () => { d.order.push('send'); return true } }
      },
    })
    const first = runOmniboxMulticast(d.h)
    let second
    try {
      await Promise.resolve()
      second = runOmniboxMulticast(d.h)
      const settled = await Promise.race([
        second.then(() => 'settled', () => 'rejected'),
        Promise.resolve().then(() => 'pending'),
      ])
      assert.equal(settled, 'settled')
      assert.deepEqual(d.order, ['busy:true', 'clearError', 'load'])
    } finally {
      release()
      await first
      if (second) await second
    }
    assert.equal(d.order.filter((x) => x === 'load').length, 1)
    assert.equal(d.h.busy, false)
  })

  it('sendNow true clears the selection and does not restore', async () => {
    const d = drive()
    await runOmniboxMulticast(d.h)
    assert.deepEqual(d.order, [
      'busy:true', 'clearError', 'load', 'open:true', 'send', 'clear', 'busy:false', 'open:false',
    ])
    assert.equal(d.restored.length, 0)
  })

  it('sendNow throwing restores the text and does not clear', async () => {
    const d = drive({
      sendNow: async () => { d.order.push('send'); throw new Error('net') },
    })
    await runOmniboxMulticast(d.h)
    assert.deepEqual(d.order, [
      'busy:true', 'clearError', 'load', 'open:true', 'send', 'error:net', 'restore:hello topics:files:1', 'busy:false', 'open:false',
    ])
    assert.equal(d.order.includes('clear'), false)
    assert.equal(d.restored[0].files, files)
  })

  it('sendNow false leaves the text in the dialog: no clear, no restore', async () => {
    const d = drive({
      sendNow: async () => { d.order.push('send'); return false },
    })
    await runOmniboxMulticast(d.h)
    assert.deepEqual(d.order, [
      'busy:true', 'clearError', 'load', 'open:true', 'send', 'busy:false', 'open:false',
    ])
  })

  it('an already-busy host returns before load', async () => {
    const d = drive({ busy: true })
    await runOmniboxMulticast(d.h)
    assert.deepEqual(d.order, [])
    assert.equal(d.h.busy, true)
  })

  it('TopBar keeps the import dynamic and wires restore through the send error', () => {
    const fn = /export async function runOmniboxMulticast[\s\S]*?\n\}/.exec(top)
    assert.ok(fn, 'runOmniboxMulticast')
    const body = fn[0]
    assert.ok(body.indexOf('h.setBusy(true)') < body.indexOf('await h.load()'))
    assert.ok(body.indexOf('await h.load()') < body.indexOf('h.setOpen(true)'))
    assert.match(body, /h\.showError\(err\)\s*\n\s*h\.restore\(h\.text, h\.files\)/)
    assert.match(top, /busy: topicSelect\.busy/)
    assert.match(top, /topicSelect\.busy = on/)
    assert.match(top, /clear: \(\) => topicSelect\.clear\(\)/)
    assert.match(top, /composer\.value\?\.restore\(body, picked\)/)
    assert.match(top, /key: sendFailureKey\(err\)/)
    assert.match(top, /const \{ useMulticastSend \} = await import\('~\/composables\/useMulticastSend'\)/)
    assert.doesNotMatch(top, /^import .*useMulticastSend/m)
    assert.match(top, /picks: \[\.\.\.topicSelect\.picks\]/)
  })
})
