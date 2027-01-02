/*
 * SPL-10430 (owner, t1 ca30bb92): "after the discussion has been archived,
 * this swipe, the data for whether or not a message is hidden, should be
 * removed from the cache". Started from the late chunk (background-late.ts).
 *
 * The app hears of an archive three ways, none of them a request of its own:
 *   - it archived it itself: the client's spool:topic-archived and
 *     spool:issue-archived events;
 *   - somebody else did: the hub's topic_archived, topic_deleted and issue frames;
 *   - it reads archived rows: an open archived topic (the omnibox store's
 *     archivedTopic), the Archive page and the Issues list (tellArchived).
 * After the first two an Undo may still come, here or in another tab, so the
 * marks wait: until this tab's Undo snackbar is gone, else UNDO_WAIT_MS, and
 * they go at once when the page closes. What is read as archived goes at once.
 */
import { useArchiveUndo } from '~/composables/useArchiveUndo'
import { changeHiddenMarks, useHiddenMarks } from '~/composables/useHiddenCards'
import { useLive } from '~/composables/useLive'
import { useOmniboxStore } from '~/stores/omnibox'
import { useSessionStore } from '~/stores/session'
import { HIDDEN_MARKS_KEY, adoptHiddenCards, issueMark, marksOf, onArchivedRead, readHiddenMarks, withoutDiscussions } from '~/utils/hidden-cards.mjs'
import { topicFrameRows } from '~/utils/topic-archive.mjs'
import { UNDO_TOUCH_MIN_MS } from '~/utils/undo-timer'

/** longer than any Undo snackbar nobody holds open */
const UNDO_WAIT_MS = UNDO_TOUCH_MIN_MS + 2000

type Frame = Record<string, unknown>
export type ArchiveNews = { of: string[], archived: boolean }

/** What a topic or issue frame says: which discussions, archived (or deleted) or back. null = neither. */
export function archiveNews(f: Frame, { lobby = '', tenant = '' } = {}): ArchiveNews | null {
  if (f.type === 'topic_archived') return { of: topicFrameRows({ ...f, archived: true }, lobby), archived: f.archived === true }
  if (f.type === 'topic_deleted') return { of: topicFrameRows(f, lobby), archived: true }
  const issue = f.issue as { key?: string, task_id?: string } | undefined
  if (f.type !== 'issue' || !issue || !['archive', 'delete', 'create'].includes(String(f.op))) return null
  const keys = [issue.key, ...(Array.isArray(f.descendants) ? f.descendants : [])]
  return { of: [String(issue.task_id || ''), ...keys.map((k) => issueMark(tenant, String(k || '')))].filter(Boolean), archived: f.op !== 'create' }
}

type SweepDeps = {
  /** is there a mark of one of these? */
  has: (of: string[]) => boolean
  drop: (of: string[]) => void
  /** this tab's Undo snackbar is on screen */
  undoOpen: () => boolean
  set?: (fn: () => void, ms: number) => unknown
  clear?: (id: unknown) => void
}

/** The marks that wait for an Undo to pass. Pure (timers injected), so the unit test drives it. */
export function createSweep({ has, drop, undoOpen, set = setTimeout, clear = clearTimeout as (id: unknown) => void }: SweepDeps) {
  type Wait = { of: string[], own: boolean, timer: unknown }
  const waits = new Set<Wait>()
  const waiting = (of: string[]) => [...waits].filter((w) => w.of.some((d) => of.includes(d)))
  function end(w: Wait) {
    clear(w.timer)
    waits.delete(w)
    drop(w.of)
  }
  function start(w: Wait) {
    w.timer = set(() => { if (undoOpen()) start(w); else end(w) }, UNDO_WAIT_MS)
  }
  return {
    /** `own`: this tab archived it, its own snackbar says when Undo is over */
    news({ of, archived }: ArchiveNews, own = false) {
      const held = waiting(of)
      if (!archived) {
        for (const w of held) { clear(w.timer); waits.delete(w) }
      } else if (held.length) {
        for (const w of held) Object.assign(w, { of: [...new Set([...w.of, ...of])], own: w.own || own })
      } else if (has(of)) {
        const w: Wait = { of, own, timer: null }
        waits.add(w)
        start(w)
      }
    },
    /** read as archived: no Undo to wait for, unless one of the above waits */
    seen(of: string[]) {
      const rest = of.filter((d) => !waiting([d]).length)
      if (has(rest)) drop(rest)
    },
    undoClosed() { for (const w of [...waits]) if (w.own) end(w) },
    flush() { for (const w of [...waits]) end(w) },
  }
}

/** Wire it to the app; called once, in the app's context. */
export function startHiddenCardsSweep() {
  const marks = useHiddenMarks()
  const session = useSessionStore()
  const live = useLive()
  const omnibox = useOmniboxStore()
  const { toast } = useArchiveUndo()
  const sweep = createSweep({
    has: (of) => marksOf(readHiddenMarks(), of) || marksOf(marks.value, of),
    drop: (of) => changeHiddenMarks(marks, (held) => withoutDiscussions(held, of)),
    undoOpen: () => Boolean(toast.value),
  })
  function hear(f: Frame, own = false) {
    const news = archiveNews(f, { lobby: live.lobbyTaskId.value, tenant: String(session.claims?.t || '') })
    if (news) sweep.news(news, own)
  }
  live.onTopic((f) => hear(f))
  live.onIssue((f) => hear(f))
  const detail = (ev: Event) => (ev as CustomEvent).detail || {}
  window.addEventListener('spool:topic-archived', (ev) => {
    const d = detail(ev)
    hear({ type: 'topic_archived', archived: d.archived, task_id: d.taskId, msg_id: d.msgId }, true)
  })
  window.addEventListener('spool:issue-archived', (ev) => hear({ type: 'issue', ...detail(ev) }, true))
  onArchivedRead(sweep.seen)
  window.addEventListener('pagehide', () => sweep.flush())
  watch(toast, (now) => { if (!now) sweep.undoClosed() })
  watch(() => omnibox.archivedTopic, (id) => { if (id) sweep.seen([id]) }, { immediate: true })
  /* the list from before SPL-10430 goes to who is signed in; another tab's change shows here too */
  watch(() => String(session.claims?.hum || ''), (hum) => { if (adoptHiddenCards(hum)) marks.value = readHiddenMarks() }, { immediate: true })
  window.addEventListener('storage', (ev) => { if (ev.key === HIDDEN_MARKS_KEY) marks.value = readHiddenMarks() })
}
