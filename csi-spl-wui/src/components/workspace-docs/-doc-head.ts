import type { DocHead, DocNode } from './-doctree-api'

/** a document's head in the Qto tree: the list's (it carries the live title), else its folder node's.
    The list is the hub's 200 newest (SPL-7249), so an older document has no head there; its root is the one
    its subtree read found (readRoot, SPL-7286), '' until that read. With '' its sections hang from nothing: no heading rows. */
export function docHeadOf(docs: DocHead[], n: Pick<DocNode, 'doc' | 'title' | 'description'>, root: string): DocHead {
  return docs.find((d) => d.id === n.doc) || { id: n.doc, title: n.title, description: n.description, rev: 0, items: 0, root, topic_id: '', updated_at: '' }
}

/** a whole subtree read's root item: the item with no parent if the read holds it, else the one parent the read
    does not hold (the hub leaves the root out of a whole read); '' for an empty document */
export function readRoot(items: { id: string, parent: string }[]): string {
  const ids = new Set(items.map((it) => it.id))
  const top = items.find((it) => !it.parent || !ids.has(it.parent))
  return top ? top.parent || top.id : ''
}
