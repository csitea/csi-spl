/* Qto document clipboard copy helper (SPL-7067): reads the whole document
   (preamble + items), formats as markdown (branchToMarkdown) or plain text
   (docToPlainText), and writes to the clipboard. */
import { writeClipboard } from '~/utils/clipboard.mjs'
import { docToPlainText } from '~/utils/qto-copy.mjs'
import { figureNumbers } from './-doc-pics'
import { branchToMarkdown } from './-doctree-export'
import type { DocHead, DocTreeClient } from './-doctree-api'

export type QtoCopyKind = 'copy_text' | 'copy_md'
type Translate = (key: string, named?: Record<string, unknown>) => string

export async function copyWorkspaceDoc(opts: {
  doc: string
  kind: QtoCopyKind
  docs: DocHead[]
  client: DocTreeClient
  t: Translate
}): Promise<boolean> {
  const { doc, kind, docs, client, t } = opts
  const rootId = docs.find((d) => d.id === doc)?.root || (await client.head(doc)).root
  const r = await client.subtree(doc, rootId)
  const top = r.items[0]
  const preamble = top && !top.parent ? top : undefined
  const items = preamble ? r.items.slice(1) : r.items
  const figs = figureNumbers(r.items, doc)
  const figure = (n: number) => t('ws_doctree.figure', { n })
  const untitled = t('ws_doctree.untitled')
  const f = { doc, figs, figure }
  const text = kind === 'copy_md'
    ? branchToMarkdown(items, untitled, f, preamble).replace(/\n+$/, '')
    : docToPlainText(items, untitled, f, preamble)
  return writeClipboard(text)
}
