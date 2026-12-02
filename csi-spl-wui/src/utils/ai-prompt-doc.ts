/*
 * HUM-10 274e8b18 (msg 6aa1f2b4): the status check prompt of the AI action
 * Check report status, read at the pick from the reader's workspace Qto doc
 * titled STATUS_PROMPT_DOC_TITLE (utils/msg-ai-actions.mjs pickPromptDoc),
 * then rendered as the doc's own Copy as markdown (-doctree-export.ts
 * branchToMarkdown). Only msg-ai-run.ts loads it, on that pick.
 *
 * Its two GETs (/v1/workspace/doctree and .../<doc>/subtree) are its own,
 * not -doctree-api.ts useDocTree: that module names the doc view's
 * ws_doctree.* keys, and the catalogue split (src/node/i18n/
 * split-catalogue.mjs) would pull them into the first screen's catalogue
 * through the card menus (ci_home_gzip_kb, measured +0.3 KB).
 */
import { pickPromptDoc } from '~/utils/msg-ai-actions.mjs'
import type { AiPrompt } from '~/utils/msg-ai-actions.mjs'
import { DOC_READ_TIMEOUT_MS } from '~/utils/fetch-timeouts.mjs'
import type { useSpoolApi } from '~/composables/useSpoolApi'

type Api = ReturnType<typeof useSpoolApi>
type Head = { id: string, title: string, rev: number }
type Item = { id: string, parent: string, ord: number, outline: string, depth: number, title: string, body: string, attrs: Record<string, unknown>, rev: number }

/** one doctree GET (the mock tenant answers from -doctree-mock.ts); a non-2xx throws */
async function docGet<T>(api: Api, path: string): Promise<T> {
  if (api.mock) {
    const r = (await import('~/components/workspace-docs/-doctree-mock')).mockDocTree('GET', path)
    if (r.status < 200 || r.status > 299) throw Object.assign(new Error(`doctree ${r.status}`), { status: r.status })
    return JSON.parse(JSON.stringify(r.body)) as T
  }
  const headers: Record<string, string> = { accept: 'application/json' }
  if (api.token) headers.authorization = `Bearer ${api.token}`
  const r = await fetch(`${api.base}/v1/workspace/doctree${path}`, { headers, credentials: api.credentials, cache: 'no-cache', signal: AbortSignal.timeout(DOC_READ_TIMEOUT_MS) })
  if (!r.ok) throw Object.assign(new Error(`doctree ${r.status}`), { status: r.status })
  return await r.json() as T
}

/**
 * The prompt: the doc's id, title, rev and text. Throws (token
 * prompt_missing) when there is no such doc, more than one, no access, or
 * the doc has no text (a new doc's empty starter headings count as none):
 * the action then posts nothing.
 */
export async function readStatusPromptDoc(api: Api): Promise<AiPrompt> {
  const missing = () => Object.assign(new Error('status check prompt doc not readable'), { token: 'prompt_missing' })
  try {
    const head = pickPromptDoc((await docGet<{ docs: Head[] }>(api, '')).docs)
    if (!head) throw missing()
    const r = await docGet<{ rev: number, items: Item[] }>(api, `/${encodeURIComponent(head.id)}/subtree`)
    const { branchToMarkdown } = await import('~/components/workspace-docs/-doctree-export')
    const top = r.items[0]
    const preamble = top && !top.parent ? top : undefined
    if (!r.items.some((it) => it.title.trim() || it.body.trim() || it.attrs?.src)) throw missing()
    const text = branchToMarkdown(preamble ? r.items.slice(1) : r.items, '', undefined, preamble).trim()
    if (!text) throw missing()
    return { doc: head.id, title: head.title, rev: Number(r.rev) || head.rev, text }
  } catch (e) {
    throw (e as { token?: string }).token === 'prompt_missing' ? e : Object.assign(missing(), { cause: e })
  }
}
