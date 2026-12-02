// Qto tree deep-link reveal (SPL-7071): on a cold load or in-app change of
// the active document, useQtoTreeFolders walks non-empty folders to locate it
// and opens every ancestor folder up to '/'. Empty folders are not fetched.
//
// Run: node --test tests/unit/qto-tree-reveal.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { effectScope, ref } from 'vue'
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
})
