/*
 * Spec 186 7.1.6 (row M3; owner HUM-10, t1 032d8010, msgs 5fdfff6c,
 * 656b2576 and 4b3833e7): the select phase, built once for every bulk
 * action on topics (owner addendum ae2caeb2: Multicast, spec 186 M11, and
 * spec 153's Set priority, 8.3).
 *
 * Ticks (a click, a shift-click run, `x` on the focused card, Esc clears),
 * the page box and Gmail's "Select all N matching", Select by title, and the
 * bar's action list. The selection lives in stores/topicSelect.ts; the tick
 * rules are the issues list's (utils/issues-bulk.ts).
 *
 * Select by title sends the lines as typed in one `topic_select` frame
 * (7.1.2); the hub resolves them. The WUI never evaluates a pattern (4.2):
 * it adds exactly the task ids the answer names.
 *
 * SPL-6613 (owner HUM-10, t1 f7b53cf8, msg 5b8f9db2: "make the search by
 * title part of the filter and the select the one which actually selects
 * either all , but the already listed / filtered"): the topic list filter's
 * title field resolves through the same frame, and its answer narrows the
 * list (store.titleMatch) instead of joining the selection. The page box
 * then ticks exactly the topics listed.
 */
import { computed, getCurrentScope, nextTick, onScopeDispose, watch } from 'vue'
import { TOPIC_SELECT_DEFAULT_ACTION, isIssuePick, uniquePicks, useTopicSelectStore, type TopicPick, type TopicSelectAction } from '~/stores/topicSelect'
import { runBulk } from '~/utils/issues-bulk'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'

/** A `topic_selected` answer (7.1.2). */
export type TopicSelectAnswer = { req_id?: string, ok?: boolean, error?: string, detail?: string, topics?: TopicPick[] }

/** What Select by title did: topics added, none matched, or the bad line and why. */
export type PatternOutcome = { added: number, none: boolean, bad: { line: string, reason: string } | null, error: string }

/** Pages of "Select all N matching" at most (the issues list's bound). */
const MATCH_PAGES_MAX = 100
/** SPL-9430: rows per read of the #issues topic list (the hub's viewLimitMax) */
const ISSUE_TOPICS_PAGE = 200

type TopicsReader = (q: { channel: string, limit: number, before?: string }) => Promise<{ topics?: { task_id: string, subject?: string, issue_key?: string }[], next?: string | null }>

/**
 * SPL-9430: every issue's discussion for "Select all N matching" in #issues,
 * from the hub's topic list (GET /v1/view/topics?channel=issues, 200 a
 * read, no per-topic read), at most `max` reads; `more` = the list goes on.
 */
async function issueTopicPicks(listTopics: TopicsReader, max: number): Promise<{ picks: TopicPick[], more: boolean }> {
  const picks: TopicPick[] = []
  let before: string | undefined
  for (let i = 0; i < max; i++) {
    const page = await listTopics({ channel: 'issues', limit: ISSUE_TOPICS_PAGE, ...(before ? { before } : {}) })
    for (const t of page?.topics || []) picks.push({ task_id: String(t.task_id), channel: 'issues', title: String(t.subject || ''), issue: String(t.issue_key || '') })
    before = page?.next || undefined
    if (!before) return { picks, more: false }
  }
  return { picks, more: true }
}

/**
 * The pattern field's lines exactly as typed: the hub trims, drops empty
 * lines, compiles and matches (4.2). Only the empty lines after the last
 * one go, so each line keeps the number the hub's answer names.
 */
function patternLines(text: string): string[] {
  const lines = String(text ?? '').split('\n')
  while (lines.length && lines[lines.length - 1] === '') lines.pop()
  return lines
}

/** The hub's `topic_select_bad_pattern` detail ("line N: <pattern>: <why>") as the line and the reason. */
function badPatternOf(detail: string): { line: string, reason: string } {
  const m = /^line (\d+): ([\s\S]*)$/.exec(String(detail || ''))
  return m ? { line: m[1]!, reason: m[2]! } : { line: '?', reason: String(detail || '') }
}

/**
 * An answer to Select by title: dropped (null) unless it answers the newest
 * frame sent; a refusal adds nothing and names the line; otherwise the
 * answer's topics, each once.
 */
function readSelectAnswer(newest: string, ans: TopicSelectAnswer | null | undefined): { topics: TopicPick[], bad: PatternOutcome['bad'], error: string } | null {
  if (!ans || !newest || ans.req_id !== newest) return null
  if (!ans.ok) {
    const bad = ans.error === 'topic_select_bad_pattern' ? badPatternOf(String(ans.detail || '')) : null
    return { topics: [], bad, error: bad ? '' : String(ans.detail || ans.error || 'error') }
  }
  return { topics: uniquePicks(Array.isArray(ans.topics) ? ans.topics : []), bad: null, error: '' }
}

/** A thrown topic_select as the note's text: its token, else its message. */
function errorOf(e: unknown): string {
  return String((e as { token?: string })?.token || (e as Error)?.message || 'error')
}

function newReqId(): string {
  const c = globalThis.crypto as Crypto | undefined
  if (c && typeof c.randomUUID === 'function') return c.randomUUID()
  return `${Date.now().toString(16)}-${Math.random().toString(16).slice(2)}`
}

/** A key pressed in a field, or in an open dialog or menu, is not the list's. */
function keyIsElsewhere(ev: KeyboardEvent): boolean {
  const el = ev.target as HTMLElement | null
  return Boolean(el?.closest?.('input:not([type="checkbox"]), textarea, select, [contenteditable="true"], [role="dialog"], [role="menu"]'))
}

/** The reader's workspace: a mock switch re-points the claims, a live one reloads the page. */
function useWorkspaceSync(store: ReturnType<typeof useTopicSelectStore>) {
  const session = useSessionStore()
  const api = useSpoolApi()
  watch(() => String(session.claims?.t || api.tenant || ''), (id) => store.setWorkspace(id), { immediate: true })
}

function useSelectByTitle(store: ReturnType<typeof useTopicSelectStore>) {
  const api = useSpoolApi() as unknown as { topicSelect: (frame: Record<string, unknown>) => Promise<TopicSelectAnswer>, canTopicSelect?: () => boolean }
  /** Select by title is offered only where the client can send topic_select (never a field that always fails, R7 W1) */
  const byTitleOn = Boolean(api.canTopicSelect?.())
  /** the action the frame names: the first registered button's the hub knows (not a local one, SPL-6983), else Multicast (7.1.6) */
  const action = () => store.actions.find((a) => !a.local)?.id || TOPIC_SELECT_DEFAULT_ACTION
  /** one `topic_select` with the lines as typed; adds exactly the answer's task ids (a newer frame drops this answer) */
  async function selectByTitle(text: string): Promise<PatternOutcome | null> {
    const patterns = patternLines(text)
    if (!patterns.length) return null
    const req_id = newReqId()
    store.lastReq = req_id
    let ans: TopicSelectAnswer
    try {
      ans = await api.topicSelect({ req_id, action: action(), task_ids: [], patterns })
    } catch (e) {
      if (store.lastReq !== req_id) return null
      return { added: 0, none: false, bad: null, error: errorOf(e) }
    }
    const read = readSelectAnswer(store.lastReq, ans)
    if (!read) return null
    const before = store.count
    store.add(read.topics)
    return { added: store.count - before, none: !read.bad && !read.error && read.topics.length === 0, bad: read.bad, error: read.error }
  }
  /**
   * SPL-6613: the topic list filter's title field. One `topic_select` with the
   * text as typed; the answer's topics become the filter (store.titleMatch),
   * never the selection. An empty field, a refusal or a failure ends the
   * filter; a newer frame drops this answer. `added` = the topics matched.
   */
  async function filterByTitle(text: string): Promise<PatternOutcome | null> {
    const req_id = newReqId()
    store.titleReq = req_id
    if (!String(text ?? '').trim()) {
      store.titleMatch = null
      return null
    }
    let ans: TopicSelectAnswer
    try {
      ans = await api.topicSelect({ req_id, action: action(), task_ids: [], patterns: [String(text)] })
    } catch (e) {
      if (store.titleReq !== req_id) return null
      store.titleMatch = null
      return { added: 0, none: false, bad: null, error: errorOf(e) }
    }
    const read = readSelectAnswer(store.titleReq, ans)
    if (!read) return null
    store.titleMatch = read.bad || read.error ? null : read.topics
    return { added: read.topics.length, none: !read.bad && !read.error && read.topics.length === 0, bad: read.bad, error: read.error }
  }
  return { selectByTitle, filterByTitle, byTitleOn }
}

function useSelectRun(store: ReturnType<typeof useTopicSelectStore>) {
  /** SPL-9430: the bar's buttons; one that cannot run on an issue's discussion is not offered while only those are ticked.
      SPL-9743: a `first` one (Mark as read) leads, the others keep their registration order */
  const offered = computed(() => {
    const on = store.picks.length && store.picks.every(isIssuePick) ? store.actions.filter((a) => a.issues) : store.actions
    return [...on.filter((a) => a.first), ...on.filter((a) => !a.first)]
  })
  /** a bar button: its action runs on the selection; a finished one (run -> true) empties it. SPL-9430: an
      action without `issues` runs on the other topics only; the issue discussions stay ticked, counted as skipped. */
  async function runAction(a: TopicSelectAction) {
    if (store.busy || !store.count) return
    const all = [...store.picks]
    const skip = a.issues ? [] : all.filter(isIssuePick)
    if (skip.length === all.length && skip.length) return
    store.busy = true
    try {
      if (skip.length) store.picks = all.filter((p) => !isIssuePick(p))
      const done = (await a.run([...store.picks])) === true
      if (!skip.length) {
        if (done) store.clear()
        return
      }
      const r = store.result
      store.picks = done ? skip : [...store.picks, ...skip]
      if (done || r) store.result = { done: r ? r.done : all.length - skip.length, total: all.length, failed: r ? r.failed : [], skipped: (r?.skipped || 0) + skip.length }
    } finally {
      store.busy = false
    }
  }
  /** an action's per-topic calls, as on issues: a few at once, a progress line, a result naming what failed */
  async function runEach(fn: (p: TopicPick) => Promise<unknown>) {
    const picks = [...store.picks]
    const by = new Map(picks.map((p) => [p.task_id, p]))
    store.result = null
    store.progress = { done: 0, total: picks.length }
    try {
      const out = await runBulk(picks.map((p) => p.task_id), (id) => fn(by.get(id)!), { onProgress: (done, total) => { store.progress = { done, total } } })
      store.result = { done: out.done.length, total: picks.length, failed: out.failed.map((f) => by.get(f.key)?.title || f.key) }
      return out
    } finally {
      store.progress = null
    }
  }
  return { offered, runAction, runEach }
}

function useSelectPage(store: ReturnType<typeof useTopicSelectStore>) {
  const api = useSpoolApi() as unknown as { listTopics: TopicsReader }
  /** SPL-6613: under a title filter, the hub's matches in the channels the page shows (null = no title filter) */
  const titleHere = computed(() => {
    const m = store.titleMatch
    if (!m) return null
    const chs = new Set(store.shown.map((p) => p.channel))
    return m.filter((p) => chs.has(p.channel))
  })
  /** more topics match than the page holds: Gmail's line under a page-wide tick */
  const canMatchAll = computed(() => store.page === 'all' && (titleHere.value
    ? titleHere.value.some((p) => !store.has(p.task_id))
    : Boolean(store.matcher?.more())))
  /** the N of "Select all N matching": the title filter's exact count, else "shown+" */
  const matchTotal = computed(() => (titleHere.value ? String(titleHere.value.length) : `${store.shown.length}+`))
  /** "Select all N matching": the title filter's matches, else the page's pages to the end and every topic shown, under the page's own filter */
  async function selectAllMatching() {
    if (titleHere.value) {
      store.add(titleHere.value)
      store.allMatching = true
      return
    }
    const m = store.matcher
    if (!m || store.matching) return
    store.matching = true
    try {
      let more: boolean
      if (store.shown.every(isIssuePick)) {
        const got = await issueTopicPicks(api.listTopics, MATCH_PAGES_MAX)
        store.add([...store.shown, ...got.picks])
        more = got.more
      } else {
        for (let i = 0; i < MATCH_PAGES_MAX && m.more(); i++) await m.load()
        await nextTick()
        store.add(store.shown)
        more = m.more()
      }
      store.allMatching = !more
      /* SPL-9430: never a silent part: the bar says how many it took and that more match */
      store.matchCapped = more ? store.count : 0
    } finally {
      store.matching = false
    }
  }
  /** Esc empties the selection (as on issues), unless a field, dialog or menu has the key */
  function onKey(ev: KeyboardEvent) {
    if (ev.key !== 'Escape' || !store.active || ev.defaultPrevented || keyIsElsewhere(ev)) return
    store.clear()
  }
  return { canMatchAll, matchTotal, selectAllMatching, onKey }
}

/** The select phase: the shared selection, its page tools, Select by title and the action list. */
export function useTopicSelect() {
  const store = useTopicSelectStore()
  useWorkspaceSync(store)
  /** a bulk action joins the bar while the caller's scope lives */
  function registerAction(a: TopicSelectAction): () => void {
    const off = store.register(a)
    if (getCurrentScope()) onScopeDispose(off)
    return off
  }
  return { store, registerAction, ...useSelectByTitle(store), ...useSelectRun(store), ...useSelectPage(store) }
}

/**
 * One topic card's part (MessageCard): its box, a shift-click run, `x`, and
 * on a phone a tap that toggles instead of opening the topic while the
 * selection is not empty (4.6, H4). `on` = the card may be ticked.
 */
export function useCardTopicSelect(o: { on: () => boolean, msg: () => { task_id?: string | null, channel?: string | null, issue_key?: string | null }, title: () => string, phone: () => boolean }) {
  const store = useTopicSelectStore()
  const pick = (): TopicPick => {
    const m = o.msg()
    const p: TopicPick = { task_id: String(m.task_id || ''), channel: String(m.channel || ''), title: o.title() }
    if (m.issue_key) p.issue = String(m.issue_key)
    return p
  }
  const ticked = computed(() => o.on() && store.has(String(o.msg().task_id || '')))
  /** the selection is not empty: every tickable card shows its box, a phone tap toggles, the swipes rest */
  const selecting = computed(() => o.on() && store.active)
  function toggle(ev?: MouseEvent | KeyboardEvent | null, on?: boolean) {
    if (!o.on()) return
    const want = typeof on === 'boolean' ? on : !ticked.value
    if (ev?.shiftKey) store.range(pick(), want)
    else store.toggle(pick(), want)
  }
  /** `x` on the focused card ticks it (as on issues). SPL-7140 (HUM-10 t1
      488a93a6, msg ba5a6c3f): Space on the card itself ticks it too, the
      same as a click on its box (Shift + Space a range), and opens nothing;
      Enter still opens. Space inside a child control stays that control's. */
  function onKey(ev: KeyboardEvent): boolean {
    if (!o.on() || ev.ctrlKey || ev.metaKey || ev.altKey) return false
    const space = ev.key === ' ' || ev.key === 'Spacebar'
    if (space && ev.target === ev.currentTarget) {
      ev.preventDefault()
      toggle(ev)
      return true
    }
    if (ev.key !== 'x' || keyIsElsewhere(ev)) return false
    ev.preventDefault()
    toggle(null)
    return true
  }
  /** a phone tap on the card while selecting: toggles, the topic does not open */
  function onTap(ev: MouseEvent): boolean {
    if (!selecting.value || !(o.phone() || (ev as PointerEvent).pointerType === 'touch')) return false
    const el = ev.target as HTMLElement | null
    if (el?.closest?.('a, button, input, textarea, select')) return false
    ev.preventDefault()
    ev.stopPropagation()
    toggle(ev)
    return true
  }
  return { ticked, selecting, toggle, onKey, onTap }
}
