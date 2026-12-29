// SPL-9968: the codeSplitting groups of the app frame (the default layout with
// the bars and the channel list): one file instead of about 100.
//
// Sign-in, the blog and the public calendar have no frame but share small
// modules with it, and a page that needs one module of a file loads the whole
// file. So what runs without the frame has files of its own:
//   app-shared  what a page without the frame imports statically
//   app-late    what the entry or such a page loads by itself or on a click
//   app-frame   the rest of what the default layout imports statically
// Every group is closed over its imports, so the files cannot form a cycle.
// Numbers and limits: csi-spl-doc/specs/027-spool-performance/app-frame-file.md
import { readFileSync } from 'node:fs'
import { firstScreenPageLayout } from '../../utils/first-screen-hints.mjs'

const FRAME = /\/src\/layouts\/default\.vue$/
const PAGE = /\/src\/pages\/.+\.vue$/
const LAYOUT = /\/src\/layouts\/.+\.vue$/
const bare = (id) => id.split('?')[0]
const framed = (id) => FRAME.test(bare(id))
  || (PAGE.test(bare(id)) && firstScreenPageLayout(readFileSync(bare(id), 'utf8')) === 'default')

/** `root` and what it imports statically; `lazy` gets what those import on demand. */
function closure(root, info, lazy = []) {
  const seen = new Set([root])
  for (const id of seen) {
    const m = info(id)
    for (const dep of m?.importedIds || []) seen.add(dep)
    lazy.push(...(m?.dynamicallyImportedIds || []))
  }
  return seen
}

/** The frame's modules that also run without it: Map id -> 'app-shared' | 'app-late'. */
export function framelessModules(entry, info) {
  const lazy = []
  const shared = closure(entry, info, lazy)
  const layout = lazy.find((id) => FRAME.test(id))
  if (!layout) throw new Error('app frame (SPL-9968): the entry loads no src/layouts/default.vue')
  const own = (id) => PAGE.test(bare(id)) || LAYOUT.test(bare(id))
  // a page's own lazy imports join the list this loop reads
  for (const id of lazy) if (own(id) && !framed(id) && !shared.has(id)) for (const x of closure(id, info, lazy)) shared.add(x)
  const late = new Set(lazy.filter((id) => !own(id)).flatMap((id) => [...closure(id, info)]))
  const found = new Map()
  for (const id of closure(layout, info)) if (shared.has(id) || late.has(id)) found.set(id, shared.has(id) ? 'app-shared' : 'app-late')
  return found
}

/** The entry above a module. */
function entryOf(id, info) {
  const seen = new Set([id])
  for (const at of seen) {
    const m = info(at)
    if (m?.isEntry) return at
    for (const up of [...(m?.importers || []), ...(m?.dynamicImporters || [])]) seen.add(up)
  }
  throw new Error(`app frame (SPL-9968): no entry above ${id}`)
}

/** The three groups; the vendor and app-initial groups need a priority above 2 (with negative ones here, app-late took the entry's modules). */
export function appFrameGroups() {
  let map = null
  const pick = (name) => (id, ctx) => {
    const info = (x) => ctx.getModuleInfo(x)
    map ??= framelessModules(entryOf(id, info), info)
    return map.get(id) === name ? name : null
  }
  return [
    { name: pick('app-shared'), priority: 2 },
    { name: pick('app-late'), priority: 1 },
    { name: 'app-frame', test: FRAME, priority: 0 },
  ]
}
