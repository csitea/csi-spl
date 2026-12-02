/*
 * t1 b6c742f0 (HUM-10): run one AI action picked in a card's menu - a
 * message's (a person's or an agent's), or a card's subject (aiSubject).
 * Only MessageMenu.vue imports this (and utils/msg-ai-actions.mjs), so both
 * ride in the menu's own lazy chunk: no extra request when the menu opens,
 * nothing in the initial JS. tenant-switcher and live-follow are imported
 * statically: they are in the entry already, and a dynamic import() of an
 * entry module makes the entry keep every export of it (+0.4 KB gzip).
 *
 * Debate, Spec, Implement and Find risks post the instruction, quoting the
 * message, as the member's reply in the same topic - the dispatcher desk
 * reads every post. Check report status (HUM-10 274e8b18) posts the same
 * way, its instruction the text of the workspace's status check Qto doc,
 * read at the pick (readPromptDoc); a doc that cannot be read posts nothing.
 * Turn into an issue creates an issue from it and opens it on /issues; Add
 * to calendar creates a calendar event from it (POST /v1/calendar/events)
 * and opens its week on /calendar.
 * doAiAction is the same work without the open (SPL-6983: the selection
 * bar's AI actions, one per ticked topic).
 */
import type { Router } from 'vue-router'
import {
  aiAction, aiActionPost, aiCalendarRoute, aiEventBody, aiIssueBody, aiIssueRoute, aiPostTarget, createCalendarEvent, offersAiActions, pickPromptDoc,
} from '~/utils/msg-ai-actions.mjs'
import type { AiPrompt } from '~/utils/msg-ai-actions.mjs'
import { fixedTenantOption } from '~/utils/tenant-switcher.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { messageLink } from '~/utils/msg-menu.mjs'
import { useSessionStore } from '~/stores/session'
import type { useSpoolApi } from '~/composables/useSpoolApi'

export interface AiRunDeps {
  api: ReturnType<typeof useSpoolApi>
  router: Router
  localePath: (path: string) => string
  /** the channel store's send (stores/channel.ts) */
  send: (text: string, parentTaskId?: string, files?: unknown[], channelId?: string, isParent?: number) => Promise<unknown>
  /** a promptDoc action's prompt, read once by a caller that runs it many times (the selection bar) */
  prompt?: AiPrompt
}

/** the i18n key shown when a promptDoc action's Qto doc cannot be read */
export const PROMPT_MISSING_KEY = 'feed.msg_menu.ai.prompt_missing'

/**
 * HUM-10 274e8b18: the status check prompt, the current text of the reader's
 * workspace's Qto doc titled STATUS_PROMPT_DOC_TITLE, as markdown (the doc's
 * own Copy as markdown, -doctree-export.ts branchToMarkdown). Throws (token
 * prompt_missing) when there is no such doc, more than one, no access, or
 * the doc has no text: the action then posts nothing.
 */
export async function readPromptDoc(api: AiRunDeps['api']): Promise<AiPrompt> {
  const [{ useDocTree }, { branchToMarkdown }] = await Promise.all([
    import('~/components/workspace-docs/-doctree-api'), import('~/components/workspace-docs/-doctree-export'),
  ])
  const missing = () => Object.assign(new Error('status check prompt doc not readable'), { token: 'prompt_missing' })
  try {
    const client = useDocTree(api)
    const head = pickPromptDoc(await client.list())
    if (!head) throw missing()
    const r = await client.subtree(head.id)
    const top = r.items[0]
    const preamble = top && !top.parent ? top : undefined
    const text = branchToMarkdown(preamble ? r.items.slice(1) : r.items, '', undefined, preamble).trim()
    if (!text) throw missing()
    return { doc: head.id, title: head.title, rev: Number(r.rev) || head.rev, text }
  } catch (e) {
    throw (e as { token?: string }).token === 'prompt_missing' ? e : Object.assign(missing(), { cause: e })
  }
}

/**
 * SPL-6983 (spec 186 7.1.8): does action `id` on `msg` without opening
 * anything: posts the reply, or creates the issue or the calendar event.
 * Resolves the page that shows the result (null for a post); throws when
 * the action is not offered on `msg` or the hub refuses. The selection bar
 * runs it once per ticked topic; runAiAction runs it, then opens that page.
 */
export async function doAiAction(id: string, msg: unknown, deps: Omit<AiRunDeps, 'router'>): Promise<{ path: string, query: Record<string, string> } | null> {
  const action = aiAction(id)
  if (!action || !offersAiActions(msg)) throw Object.assign(new Error('ai action not offered'), { token: 'not_offered' })
  /* HUM-10 643c30a8: a card's own link (an issue / epic, utils/msg-ai-actions.mjs aiSubject), else the message's */
  const own = (msg as { ai_link?: { path: string, search: string } } | null)?.ai_link
  const path = own ? deps.localePath(own.path) + own.search : messageLink(msg, deps.localePath)
  const where = {
    workspace: fixedTenantOption(useSessionStore().claims).label,
    link: path && typeof window !== 'undefined' ? new URL(path, window.location.origin).href : '',
  }
  if (action.mode === 'post') {
    const prompt = action.promptDoc ? deps.prompt || await readPromptDoc(deps.api) : null
    const text = aiActionPost(msg, id, where, prompt)
    if (!text) throw Object.assign(new Error('nothing to post'), { token: 'prompt_missing' })
    const to = aiPostTarget(msg)
    await deps.send(text, to.taskId, [], to.channel || undefined, 0)
    return null
  }
  const api = deps.api
  if (action.mode === 'calendar') return aiCalendarRoute(await createCalendarEvent(api, aiEventBody(msg, where)))
  const data = await withSessionRetry(api, () => api.createIssue(aiIssueBody(msg, where)))
  const key = String(data?.issue?.key || '')
  if (!key) throw new Error('no issue key')
  return aiIssueRoute(key)
}

/** Runs the action; '' when done, else the i18n key of the failure to show. */
export async function runAiAction(id: string, msg: unknown, deps: AiRunDeps): Promise<string> {
  if (!aiAction(id) || !offersAiActions(msg)) return ''
  try {
    const to = await doAiAction(id, msg, deps)
    if (to) await deps.router.push({ path: deps.localePath(to.path), query: to.query })
    return ''
  } catch (e) {
    return (e as { token?: string } | null)?.token === 'prompt_missing' ? PROMPT_MISSING_KEY : 'feed.msg_menu.ai.failed'
  }
}
