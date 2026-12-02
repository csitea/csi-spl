// Qto tree deep-link reveal (SPL-7071): on a cold load or in-app change of
// the active document, useQtoTreeFolders walks non-empty folders to locate it
// and opens every ancestor folder up to '/'. Empty folders are not fetched.
//
// Run: node --test tests/unit/qto-tree-reveal.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { effectScope, nextTick, reactive, ref, shallowRef } from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const stateMap = new Map()
const foldersMod = () => importTsStubbed('src/composables/useQtoTreeFolders.ts', {
  '~/components/workspace-docs/-doctree-api': {
    useQtoFolder: () => {
      if (!stateMap.has('qto-folder')) stateMap.set('qto-folder', ref(''))
      return stateMap.get('qto-folder')
    },
  },
})

function makeTreeClient() {
  const fetched = []
  const tree = {
    '': [
      { id: 'f-empty', kind: 'folder', name: 'Empty', title: '', description: '', doc: '', child_count: 0 },
      { id: 'f-alpha', kind: 'folder', name: 'Alpha', title: '', description: '', doc: '', child_count: 1 },
      { id: 'dn-top', kind: 'doc', name: '', title: 'Top Doc', description: '', doc: 'doc-top', child_count: 0 },
    ],
    'f-empty': [],
    'f-alpha': [
      { id: 'f-beta', kind: 'folder', name: 'Beta', title: '', description: '', doc: '', child_count: 1 },
    ],
    'f-beta': [
      { id: 'dn-deep', kind: 'doc', name: '', title: 'Deep Doc', description: '', doc: 'doc-deep', child_count: 0 },
    ],
  }
  return {
    fetched,
    client: {
      nodes: async (parent = '') => {
        fetched.push(parent)
        return { parent, nodes: tree[parent] || [] }
      },
    },
  }
}

const flush = () => new Promise((r) => setTimeout(r, 20))

describe('useQtoTreeFolders revealDoc', () => {
  it('cold load with active doc inside nested folders loads and expands its ancestors without fetching empty folders', async () => {
    const { useQtoTreeFolders } = await foldersMod()
    const { client, fetched } = makeTreeClient()
    const docs = ref([
      { id: 'doc-top', title: 'Top Doc', rev: 1, items: 0, root: 'r1', topic_id: '', updated_at: '' },
      { id: 'doc-deep', title: 'Deep Doc', rev: 1, items: 0, root: 'r2', topic_id: '', updated_at: '' },
    ])
    const active = ref('doc-deep')
    const scope = effectScope()
    const res = scope.run(() => useQtoTreeFolders({ client: () => client, docs: () => docs.value, active: () => active.value }))
    await flush()
    assert.ok(res.opened.value.has('/'))
    assert.ok(res.opened.value.has('f:f-alpha'))
    assert.ok(res.opened.value.has('f:f-beta'))
    assert.ok(!fetched.includes('f-empty'), `empty folder should not be fetched: ${fetched}`)
    scope.stop()
  })

  it('in-app active doc change expands folders for the newly opened doc', async () => {
    const { useQtoTreeFolders } = await foldersMod()
    const { client } = makeTreeClient()
    const docs = ref([
      { id: 'doc-top', title: 'Top Doc', rev: 1, items: 0, root: 'r1', topic_id: '', updated_at: '' },
      { id: 'doc-deep', title: 'Deep Doc', rev: 1, items: 0, root: 'r2', topic_id: '', updated_at: '' },
    ])
    const active = ref('doc-top')
    const scope = effectScope()
    const res = scope.run(() => useQtoTreeFolders({ client: () => client, docs: () => docs.value, active: () => active.value }))
    await flush()
    assert.ok(!res.opened.value.has('f:f-alpha'))
    active.value = 'doc-deep'
    await flush()
    assert.ok(res.opened.value.has('f:f-alpha'))
    assert.ok(res.opened.value.has('f:f-beta'))
    scope.stop()
  })

  it('W1: a failing folder is tried once per crawl and does not loop or block siblings', async () => {
    const { useQtoTreeFolders } = await foldersMod()
    const fetched = []
    const client = {
      nodes: async (parent = '') => {
        fetched.push(parent)
        await new Promise((r) => setTimeout(r, 1))
        if (parent === 'f-bad') throw new Error('boom')
        if (parent === '') {
          return {
            parent,
            nodes: [
              { id: 'f-bad', kind: 'folder', name: 'Bad', title: '', description: '', doc: '', child_count: 1 },
              { id: 'f-good', kind: 'folder', name: 'Good', title: '', description: '', doc: '', child_count: 1 },
            ],
          }
        }
        if (parent === 'f-good') return { parent, nodes: [{ id: 'dn-g', kind: 'doc', name: '', title: 'Good Doc', description: '', doc: 'doc-good', child_count: 0 }] }
        return { parent, nodes: [] }
      },
    }
    const docs = ref([{ id: 'doc-missing', title: 'Missing', rev: 1, items: 0, root: 'r1', topic_id: '', updated_at: '' }])
    const active = ref('doc-missing')
    const scope = effectScope()
    scope.run(() => useQtoTreeFolders({ client: () => client, docs: () => docs.value, active: () => active.value }))
    await new Promise((r) => setTimeout(r, 80))
    assert.equal(fetched.filter((x) => x === 'f-bad').length, 1, `f-bad fetched repeatedly: ${fetched}`)
    active.value = 'doc-good'
    docs.value = [...docs.value, { id: 'doc-good', title: 'Good Doc', rev: 1, items: 0, root: 'r2', topic_id: '', updated_at: '' }]
    await new Promise((r) => setTimeout(r, 40))
    assert.ok(fetched.includes('f-good'))
    scope.stop()
  })

  it('W2: a 40-folder crawl for an unfound doc does not add those folders to refreshLoaded', async () => {
    const { useQtoTreeFolders } = await foldersMod()
    const fetched = []
    const rootFolders = Array.from({ length: 40 }, (_, i) => ({
      id: `f-${i + 1}`, kind: 'folder', name: `Folder ${i + 1}`, title: '', description: '', doc: '', child_count: 1,
    }))
    const client = {
      nodes: async (parent = '') => {
        fetched.push(parent)
        return { parent, nodes: parent === '' ? rootFolders : [] }
      },
    }
    const docs = ref([
      { id: 'doc-a', title: 'Alpha', rev: 1, items: 0, root: 'r1', topic_id: '', updated_at: '' },
      { id: 'doc-unlinked', title: 'Unlinked', rev: 1, items: 0, root: 'r2', topic_id: '', updated_at: '' },
    ])
    const active = ref('doc-unlinked')
    const scope = effectScope()
    scope.run(() => useQtoTreeFolders({ client: () => client, docs: () => docs.value, active: () => active.value }))
    await new Promise((r) => setTimeout(r, 80))
    assert.ok(fetched.length >= 41, `expected initial crawl across 40 folders, got ${fetched.length}`)
    fetched.length = 0
    docs.value = docs.value.map((d) => (d.id === 'doc-a' ? { ...d, title: 'Alpha renamed' } : d))
    await new Promise((r) => setTimeout(r, 60))
    assert.deepEqual(fetched, [''])
    scope.stop()
  })
})

describe('useDocLanding hash watch', () => {
  it('W3: scrolls on same-doc hash navigation and ignores hash changes coupled with a doc change', async () => {
    const saved = {
      useI18n: globalThis.useI18n,
      useRoute: globalThis.useRoute,
      location: globalThis.location,
      document: globalThis.document,
    }
    const route = reactive({ query: { doc: 'doc-a' }, hash: '' })
    const loc = { hash: '' }
    const scrolled = []
    const topCalls = []
    const said = []
    globalThis.useI18n = () => ({ t: (k) => k })
    globalThis.useRoute = () => route
    globalThis.location = loc
    globalThis.document = {
      scrollingElement: { scrollTo: (arg) => topCalls.push(arg) },
      getElementById: (id) => (id === 'ws-doc-s2' ? { scrollIntoView: (opt) => scrolled.push({ id, opt }) } : null),
    }
    try {
      const { useDocLanding } = await importTsStubbed('src/composables/useDocLanding.ts', {
        '~/components/workspace-docs/-doctree-api': {},
      })
      const scope = effectScope()
      const items = shallowRef([{ id: 's1' }, { id: 's2' }])
      scope.run(() => useDocLanding({
        rootEl: ref(null),
        barEl: ref(null),
        items,
        anchor: (id) => 'ws-doc-' + id,
        say: (text, tr) => said.push({ text, tr }),
        narrow: () => false,
        tocOpen: ref(false),
      }))
      loc.hash = '#ws-doc-s2'
      route.hash = '#ws-doc-s2'
      await nextTick()
      await nextTick()
      assert.equal(scrolled.length, 1)
      assert.equal(scrolled[0].id, 'ws-doc-s2')
      assert.equal(said.length, 0)

      loc.hash = '#ws-doc-foreign'
      route.query = { doc: 'doc-b' }
      route.hash = '#ws-doc-foreign'
      await nextTick()
      await nextTick()
      assert.equal(said.length, 0, `unexpected anchor_unknown on doc change: ${JSON.stringify(said)}`)
      assert.equal(topCalls.length, 0, 'unexpected scrollTo(0) on doc change')
      scope.stop()
    } finally {
      for (const [k, v] of Object.entries(saved)) {
        if (v === undefined) delete globalThis[k]
        else globalThis[k] = v
      }
    }
  })
})
