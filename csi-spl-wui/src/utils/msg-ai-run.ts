/*
 * t1 b6c742f0 (HUM-10): run one AI action picked in a card's menu - a
 * message's (a person's or an agent's), or a card's subject (aiSubject).
 * Only MessageMenu.vue imports this (and utils/msg-ai-actions.mjs), so both
 * ride in the menu's own lazy chunk: no extra request when the menu opens,
 * nothing in the initial JS. tenant-switcher is imported statically: it
 * is in the entry already, and a dynamic import() of an
 * entry module makes the entry keep every export of it (+0.4 KB gzip).
 *
 * Debate, Spec, Implement and Find risks post the instruction, quoting the
 * message, as the member's reply in the same topic - the dispatcher desk
 * reads every post. Check report status (HUM-10 274e8b18) posts the same
 * way, its instruction the text of the workspace's status check Qto doc,
 * read at the pick (readPromptDoc); a doc that cannot be read posts nothing.
 * Turn into an issue opens the new-issue draft prefilled from it on /issues
 * (SPL-8212: the member presses Create; nothing is created here); Add
 * to calendar creates a calendar event from it (POST /v1/calendar/events)
 * and opens its week on /calendar.
 * doAiAction is the same work without the open (SPL-6983: the selection
 * bar's AI actions, one per ticked topic).
 */
import type { Router } from 'vue-router'
import {
  aiAction, aiActionPost, aiCalendarRoute, aiEventBody, aiIssueDraft, aiIssueDraftRoute, aiPostTarget, createCalendarEvent, offersAiActions,
} from '~/utils/msg-ai-actions.mjs'
import { ISSUE_ATTR_LINES } from '~/utils/issue-attrs'
import { holdIssueDraft } from '~/utils/issue-draft-handoff'
import type { AiPrompt } from '~/utils/msg-ai-actions.mjs'
import { fixedTenantOption } from '~/utils/tenant-switcher.mjs'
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

/**
 * the i18n key shown when a promptDoc action's Qto doc cannot be read. It
 * shows only after a click and a doc read, when the second catalogue is long
 * merged, so it stays out of the first screen's core catalogue (SPL-7082 R7
 * W1: ci_home_gzip_kb 352.2 > 352.1 with it in core). The catalogue split
 * (src/node/i18n/split-catalogue.mjs) keeps every key a quoted literal in a
 * first-screen file starts: so it sits beside the menu's 'feed.msg_menu.ai.'
 * labels, not under them, and is built here, not quoted.
 */
export const PROMPT_MISSING_KEY = ['feed', 'msg_menu', 'ai_prompt_missing'].join('.')

/** HUM-10 274e8b18: the status check prompt, read at the pick (utils/ai-prompt-doc.ts) */
export async function readPromptDoc(api: AiRunDeps['api']): Promise<AiPrompt> {
  return (await import('~/utils/ai-prompt-doc')).readStatusPromptDoc(api)
}

/**
 * SPL-6983 (spec 186 7.1.8): does action `id` on `msg` without opening
 * anything: posts the reply, holds the issue draft, or creates the
 * calendar event.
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
  if (action.mode === 'calendar') return aiCalendarRoute(await createCalendarEvent(deps.api, aiEventBody(msg, where)))
  /* SPL-8212: a draft for the member to Create, never a direct create */
  holdIssueDraft(aiIssueDraft(msg, where, ISSUE_ATTR_LINES))
  return aiIssueDraftRoute()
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
