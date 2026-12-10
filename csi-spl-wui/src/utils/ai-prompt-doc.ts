/*
 * HUM-10 274e8b18 (msg 6aa1f2b4) & SPL-7642: the status check prompt of the AI
 * action Check report status. On a live hub, GET /v1/workspace/doctree/status-prompt
 * resolves: (1) reader's own workspace doc titled STATUS_PROMPT_DOC_TITLE
 * (RLS + human_lock), (2) instance admin (operator) workspace fallback, or
 * (3) built-in default text; two copies in one workspace stays refused.
 * Only msg-ai-run.ts loads this module, on that pick (0 B on the first screen).
 *
 * Its GETs (/v1/workspace/doctree...) stay its own, never -doctree-api.ts:
 * that module names ws_doctree.* keys that the catalogue split would pull into
 * the first screen's catalogue (ci_home_gzip_kb).
 */
import { STATUS_PROMPT_DOC_TITLE, pickPromptDoc } from '~/utils/msg-ai-actions.mjs'
import type { AiPrompt } from '~/utils/msg-ai-actions.mjs'
import { DOC_READ_TIMEOUT_MS } from '~/utils/fetch-timeouts.mjs'
import type { useSpoolApi } from '~/composables/useSpoolApi'

type Api = ReturnType<typeof useSpoolApi>
type Head = { id: string, title: string, rev: number }
type Item = { id: string, parent: string, ord: number, outline: string, depth: number, title: string, body: string, attrs: Record<string, unknown>, rev: number }
type PromptSource = 'workspace' | 'operator' | 'built-in'
type StatusPromptReply = { source?: PromptSource, doc?: string, title?: string, rev?: number, text?: string }

const STATUS_PROMPT_DEFAULT_TEXT = [
  'Report the current status of this topic:',
  '1. What is done (with verified commits, links, or artifacts).',
  '2. What is in progress right now and who owns it.',
  '3. Any blockers, open questions, or decisions needed.',
  '4. The concrete next step.',
].join('\n')

const MOCK_OP_KEY = 'spool.mock.operator-status-prompt'

const missing = () => Object.assign(new Error('status check prompt doc not readable'), { token: 'prompt_missing' })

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

function builtInPrompt(): AiPrompt {
  return { doc: '', title: STATUS_PROMPT_DOC_TITLE, rev: 0, text: STATUS_PROMPT_DEFAULT_TEXT, source: 'built-in' }
}

/** mock-only operator fallback seed (sessionStorage, for non-t1 e2e tests) */
function mockOperatorPrompt(): AiPrompt | null {
  try {
    const raw = globalThis.sessionStorage?.getItem(MOCK_OP_KEY)
    if (!raw) return null
    const op = JSON.parse(raw) as { doc?: string, title?: string, rev?: number, text?: string, ambiguous?: boolean } | null
    if (!op) return null
    if (op.ambiguous) throw missing()
    const text = String(op.text || '').trim()
    if (!text) return null
    return { doc: String(op.doc || ''), title: String(op.title || STATUS_PROMPT_DOC_TITLE), rev: Number(op.rev) || 0, text, source: 'operator' }
  } catch (e) {
    if ((e as { token?: string } | null)?.token === 'prompt_missing') throw e
    return null
  }
}

/** local doctree read (mock mode or rolling-deploy 404 before hub route exists) */
async function readLocalStatusPrompt(api: Api): Promise<AiPrompt> {
  const docs = (await docGet<{ docs: Head[] }>(api, '')).docs || []
  const hits = docs.filter((d) => d && String(d.title || '').trim() === STATUS_PROMPT_DOC_TITLE)
  if (hits.length > 1) throw missing()
  const head = pickPromptDoc(docs)
  if (!head) return (api.mock && mockOperatorPrompt()) || builtInPrompt()
  const r = await docGet<{ rev: number, items: Item[] }>(api, `/${encodeURIComponent(head.id)}/subtree`)
  const { branchToMarkdown } = await import('~/components/workspace-docs/-doctree-export')
  const top = r.items[0]
  const preamble = top && !top.parent ? top : undefined
  if (!r.items.some((it) => it.title.trim() || it.body.trim() || it.attrs?.src)) throw missing()
  const text = branchToMarkdown(preamble ? r.items.slice(1) : r.items, '', undefined, preamble).trim()
  if (!text) throw missing()
  return { doc: head.id, title: head.title, rev: Number(r.rev) || head.rev, text, source: 'workspace' }
}

/**
 * The resolved status check prompt: source, doc id, title, rev and text.
 * Throws (token prompt_missing) when two copies exist in one workspace, the
 * workspace's own copy has no text, or the caller lacks access: nothing is posted.
 */
export async function readStatusPromptDoc(api: Api): Promise<AiPrompt> {
  try {
    if (api.mock) return await readLocalStatusPrompt(api)
    try {
      const r = await docGet<StatusPromptReply>(api, '/status-prompt')
      const text = String(r.text || '').trim()
      if (!text) throw missing()
      return {
        doc: String(r.doc || ''),
        title: String(r.title || STATUS_PROMPT_DOC_TITLE),
        rev: Number(r.rev) || 0,
        text,
        source: r.source,
      }
    } catch (e) {
      if ((e as { status?: number } | null)?.status === 404) return await readLocalStatusPrompt(api)
      throw e
    }
  } catch (e) {
    throw (e as { token?: string }).token === 'prompt_missing' ? e : Object.assign(missing(), { cause: e })
  }
}
