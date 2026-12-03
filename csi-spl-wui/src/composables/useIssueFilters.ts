import type { ComputedRef, Ref } from 'vue'
import type { Router, RouteLocationNormalizedLoaded } from 'vue-router'
import { ISSUE_STATUSES, ISSUE_STATUS_ARCHIVED, ISSUE_STATUS_NON_ARCHIVED, type EpicSummary, type Issue, type IssueFilter } from '~/utils/issues.mjs'
import { NEW_ISSUE_KINDS, isNewIssue } from '~/utils/my-issues-count.mjs'
import { type IssuesView } from '~/utils/view-prefs.mjs'
import { controlLabel, groupIssues, hubOrder, localInputToDeadline, nextSort, sortDirKey, sortFromQuery, sortSheet } from '~/utils/issues-view.mjs'
import type { IssueMenuTarget } from '~/composables/useIssueMenu'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useIssueUnreadOrder } from '~/composables/useIssueUnreadOrder'
import { useIssueListUrl } from '~/composables/useIssueListUrl'
import { isNewAgentId } from '~/utils/agent-id.mjs'
import { assigneeChoices } from '~/utils/issue-assignees.mjs'

/**
 * The Issues page's filter and sort state: the filter row, the phone's
 * filter and sort sheets, ?epic=, and the filter the hub reads, and the rows
 * the sheet shows from them (the view, the status groups and their folds). The
 * other parameters: composables/useIssueListUrl. Moved out of pages/issues.vue
 * (r15-01); a change of any filter or of the sort calls `reload`.
 */
export type IssueSortState = { col: string, dir: string }
export type IssueFiltersOpts = {
  route: RouteLocationNormalizedLoaded
  router: Router
  t: (key: string, named?: Record<string, unknown>) => string
  /* the person's per-tenant default sort (issues_sort claim, SPL-1181) */
  storedSort: () => IssueSortState | null | undefined
  people: () => { id: string, box?: string }[]
  /* the roster has answered, so an id it does not hold is no one here */
  peopleKnown: () => boolean
  /* the list's stored choices are readable (useIssueListUrl) */
  storedKnown: () => boolean
  person: (id: string) => string
  epics: Ref<EpicSummary[]>
  reload: () => void
  issues: Ref<Issue[]>
  phone: ComputedRef<boolean>
  signedIn: () => boolean
  meId: () => string
  labelText: (id: string) => string
}

/* owner, topics e65c0f60 + e00da93b + 3a589b54: one flat list, sorted by a
   header click; the sort lives in ?sort=&dir=. With no ?sort= the list opens
   with the person's PER-TENANT default (issues_sort claim, SPL-1181), else the
   product default (priority ascending, applied by sortSheet/hubOrder). */
function storedSheetSort(o: IssueFiltersOpts): IssueSortState {
  const stored = o.storedSort()
  if (stored && stored.col && stored.dir) return sortFromQuery({ sort: stored.col, dir: stored.dir })
  return { col: '', dir: '' }
}

function useEpicFilter(o: IssueFiltersOpts) {
  const epicF = computed(() => {
    const q = o.route.query.epic
    const raw = Array.isArray(q) ? q[0] : q
    return typeof raw === 'string' ? raw.trim().toUpperCase() : ''
  })
  const epicTitle = computed(() => o.epics.value.find((e) => e.key === epicF.value)?.title || '')
  /* owner b82f3853: the epic/feature the view is filtered to (?epic=), as a menu
     target for the title-row actions button. null when the view is not filtered
     to one epic - then the button is disabled with a tooltip. A level-1 top row;
     the kind comes from the epics summary (epic vs feature), defaulting to epic. */
  const selectedEpic = computed<IssueMenuTarget | null>(() => {
    const key = epicF.value
    if (!key) return null
    const e = o.epics.value.find((x) => x.key === key)
    return { key, kind: e?.kind || 'epic', level: 1, title: e?.title || key, top: true }
  })
  function epicLabel(key: string) {
    const e = o.epics.value.find((x) => x.key === key)
    return e ? `${e.key} ${e.title}` : key
  }
  function epicTitleOf(key: string) {
    return o.epics.value.find((x) => x.key === key)?.title || key
  }
  return { epicF, epicTitle, selectedEpic, epicLabel, epicTitleOf }
}

function useSheetSort(o: IssueFiltersOpts) {
  const { t } = o
  const sheetSort = ref<IssueSortState>({ col: '', dir: '' })
  const sortOpen = ref(false)
  const sheetColumns = computed<{ col: string, name: string, cls: string, plain?: boolean }[]>(() => [
    { col: 'key', name: t('issues_view.col_key'), cls: 'issues-c-key' },
    { col: 'title', name: t('issues_view.col_title'), cls: 'issues-c-title' },
    { col: 'status', name: t('issues.filter_status'), cls: '' },
    { col: 'priority', name: t('issues.filter_priority'), cls: '' },
    { col: 'level', name: t('issues.filter_level'), cls: '' },
    { col: 'assignee', name: t('issues.filter_assignee'), cls: '' },
    /* SPL-7177: shown, not sorted or resized - the hub's issues_sort and
       issues_columns name no reviewer column (hub lane) */
    { col: 'reviewer', name: t('issues.filter_reviewer'), cls: '', plain: true },
    { col: 'label', name: t('issues.filter_label'), cls: '' },
    { col: 'deadline', name: t('issues.field_deadline'), cls: '' },
    { col: 'updated', name: t('issues.sort_updated'), cls: '' },
  ])
  /* t1 d5d00918: the hub pages in the sheet's own column and direction */
  const serverOrder = computed(() => hubOrder(sheetSort.value))
  const serverOrderKey = computed(() => `${serverOrder.value.sort}:${serverOrder.value.dir}`)
  function toggleSort(col: string) {
    sheetSort.value = nextSort(col, sheetSort.value)
  }
  /* SPL-1596 (owner, t1 27b3ab77): each column once; the direction is said in
     words ("Deadline, oldest first") and flipped by Reverse, never listed twice */
  const sortChoices = computed(() => [
    { value: '', label: t('issues_mobile.sort_default') },
    ...sheetColumns.value.filter((c) => !c.plain).map((c) => ({ value: c.col, label: c.name })),
  ])
  const sortValue = computed(() => `${sheetSort.value.col}:${sheetSort.value.dir}`)
  const sortWords = computed(() => {
    const s = sheetSort.value
    const c = sheetColumns.value.find((x) => x.col === s.col)
    return c ? t('issues_mobile.sort_now', { col: c.name, dir: t(sortDirKey(s.col, s.dir)) }) : t('issues_mobile.sort_default')
  })
  /* a new column starts ascending (as a header click); the same column keeps its direction */
  function pickSort(col: string, dir = '') {
    const cur = sheetSort.value
    sheetSort.value = sortFromQuery({ sort: col, dir: dir || (cur.col === col ? cur.dir : 'asc') })
    sortOpen.value = false
  }
  return { sheetSort, sortOpen, sheetColumns, serverOrder, serverOrderKey, toggleSort, sortChoices, sortValue, sortWords, pickSort }
}

/* the assignee filter's choices, and the whole closed-control text for the
   hover when it is ellipsized */
function useAssigneeChoices(o: IssueFiltersOpts, assigneeF: Ref<string>) {
  const { t } = o
  /* SPL-7244: an agent is <id>@<box>, so the save names the picked box */
  const assigneeOptions = computed(() => assigneeChoices(o.people(), o.person))
  const assigneeTitle = computed(() => {
    const v = assigneeF.value
    const who = !v ? t('issues.filter_all') : v === 'me' ? t('issues.filter_me') : v === 'none' ? t('issues.filter_unassigned') : (assigneeOptions.value.find((p) => p.id === v)?.label || v)
    return controlLabel(t('issues.filter_assignee'), who)
  })
  /* SPL-7177: a reviewer is an R7 seat, an agent id (the hub refuses a
     member): the roster's agents as <id>@<box> where the box is known, and
     every reviewer the loaded rows name (a queued seat may not be announced) */
  const reviewerOptions = computed(() => {
    const seen = new Set<string>()
    const out: { id: string, label: string }[] = []
    const add = (id: string) => {
      if (!id || seen.has(id)) return
      seen.add(id)
      out.push({ id, label: o.person(id) })
    }
    for (const p of o.people() as { id: string, box?: string }[]) {
      if (isNewAgentId(p.id)) add(p.box ? `${p.id}@${p.box}` : p.id)
    }
    for (const i of o.issues.value) add(i.reviewer)
    return out
  })
  return { assigneeOptions, assigneeTitle, reviewerOptions }
}

/* folded status groups: a per-browser convenience (localStorage), not a hub setting */
const FOLD_KEY = 'spool.issues-folded'
function storedFolds(): string[] {
  if (!import.meta.client) return []
  try {
    const raw = JSON.parse(localStorage.getItem(FOLD_KEY) || '[]')
    const ok: readonly string[] = [...ISSUE_STATUSES, ISSUE_STATUS_ARCHIVED]
    if (Array.isArray(raw)) return raw.filter((x): x is string => typeof x === 'string' && ok.includes(x))
  } catch { /* none folded */ }
  return []
}
function useFolds() {
  const folded = ref<string[]>([])
  function toggleFold(status: string) {
    folded.value = folded.value.includes(status) ? folded.value.filter((s) => s !== status) : [...folded.value, status]
    try { localStorage.setItem(FOLD_KEY, JSON.stringify(folded.value)) } catch { /* private window: this visit only */ }
  }
  return { folded, toggleFold }
}

/* SPL-1028: the view. ?view= says it (SPL-4648); else, signed in, it is the
   person's (session claim, rdb 0072), which a click also saves. Phones keep
   the card list (SPL-992). */
function useIssueView(o: IssueFiltersOpts) {
  const viewPrefs = useViewPrefs()
  const viewNamed = ref<IssuesView | ''>('')
  const storedView = (): IssuesView => (o.signedIn() ? viewPrefs.issuesView.value : 'list')
  const viewBy = computed<IssuesView>(() => {
    if (o.phone.value) return 'list'
    return viewNamed.value || storedView()
  })
  async function pickView(v: IssuesView) {
    viewNamed.value = v
    if (o.signedIn()) await viewPrefs.save('issues_view', v)
  }
  return { viewNamed, storedView, viewBy, pickView }
}

/* the rows the sheet shows: the filters, then the sort, then the view's groups */
function useIssueRows(o: IssueFiltersOpts, f: { unreadF: Ref<boolean>, perEpicMode: ComputedRef<boolean>, sheetSort: Ref<IssueSortState>, serverFilter: () => IssueFilter }) {
  const unreadIssues = useIssueUnreadOrder() /* SPL-2506: unread issues at the edge new posts go to */
  const { viewNamed, storedView, viewBy, pickView } = useIssueView(o)
  const { folded, toggleFold } = useFolds()
  const groups = computed(() => {
    const base = f.unreadF.value ? o.issues.value.filter(isNewIssue) : o.issues.value
    const kept = groupIssues(base, { sort: 'updated', filter: f.serverFilter(), me: o.meId(), by: 'none' })[0].issues
    const rows = unreadIssues(sortSheet(kept, f.sheetSort.value, { name: o.person, labelName: o.labelText }))
    if (viewBy.value !== 'status') return [{ status: '', count: rows.length, issues: rows }]
    /* Linear's "group by status": every status in the workflow order, its
       count, the sheet's sort inside each group; an empty group stays as a drop target.
       SPL-7077: per epic, 10-archived is the last group holding archived rows. */
    const liveGroups = ISSUE_STATUSES.map((status) => {
      const inGroup = rows.filter((i) => !i.archived_at && i.status === status)
      return { status, count: inGroup.length, issues: inGroup }
    })
    if (!f.perEpicMode.value) return liveGroups
    const archived = rows.filter((i) => Boolean(i.archived_at))
    return [...liveGroups, { status: ISSUE_STATUS_ARCHIVED, count: archived.length, issues: archived }]
  })
  const rowCount = computed(() => groups.value.reduce((n, g) => n + g.count, 0))
  /* the table keeps its header and filter row when nothing matches; the note says so */
  const shownGroups = computed(() => (rowCount.value || viewBy.value === 'status' ? groups.value : []))
  /* J / K walk the rows in the order the sheet shows them */
  const flat = computed(() => groups.value.flatMap((g) => (g.status && folded.value.includes(g.status) ? [] : g.issues)))
  return { viewNamed, storedView, viewBy, pickView, folded, toggleFold, groups, rowCount, shownGroups, flat }
}

/* SPL-4648: what the URL names and this workspace does not hold is ignored,
   as if it was never named (a label id, an epic key, a person) */
function useForgetUnknown(o: IssueFiltersOpts, f: {
  labelF: Ref<string>, assigneeF: Ref<string>, epicF: ComputedRef<string>, pickEpic: (key: string) => void
  assigneeOptions: ComputedRef<{ id: string, label: string }[]>
}) {
  function forgetUnknown(labelIds: string[]) {
    if (f.labelF.value && !labelIds.includes(f.labelF.value)) f.labelF.value = ''
    if (f.epicF.value && !o.epics.value.some((e) => e.key === f.epicF.value)) f.pickEpic('')
  }
  watch([o.peopleKnown, f.assigneeF, o.issues], () => {
    const v = f.assigneeF.value
    if (!v || v === 'me' || v === 'none' || !o.peopleKnown()) return
    if (!f.assigneeOptions.value.some((p) => p.id === v) && !o.issues.value.some((i) => i.assignee === v)) f.assigneeF.value = ''
  }, { immediate: true })
  return forgetUnknown
}

type RawFilters = { unread: boolean, epic: string, status: string, priority: string, level: string, assignee: string, reviewer: string, label: string, due: string }
function buildServerFilter(r: RawFilters): IssueFilter {
  /* SPL-4800: Unread lists every row the badge counts, a subtask too */
  const f: IssueFilter = { kind: r.unread ? NEW_ISSUE_KINDS : 'issue' }
  if (r.epic) f.epic = [r.epic]
  if (r.status) f.status = [r.status]
  /* SPL-7077: per epic, All and 10-archived read archived rows too; non-archived and other views stay live-only */
  if (r.epic && !r.unread && (!r.status || r.status === ISSUE_STATUS_ARCHIVED)) f.includeArchived = true
  if (r.priority !== '') f.priority = [Number(r.priority)]
  if (r.level !== '') f.level = [Number(r.level)]
  if (r.assignee) f.assignee = [r.assignee]
  /* an unread row is always the viewer's: the badge reads the same list */
  else if (r.unread) f.assignee = ['me']
  if (r.reviewer) f.reviewer = [r.reviewer]
  if (r.label) f.label = [r.label]
  /* one day: issues due on or before its last minute */
  const before = r.due ? localInputToDeadline(`${r.due}:59`) : ''
  if (before) f.deadlineBefore = before
  return f
}

export function useIssueFilters(o: IssueFiltersOpts) {
  const sort = useSheetSort(o)
  const epic = useEpicFilter(o)
  const { epicF } = epic
  /* t1 27b3ab77: ?unread=1, the issues the Issues tab badge counts */
  const unreadF = ref(false)
  const statusF = ref('')
  const statusOpen = ref(false)
  const priorityF = ref('')
  const levelF = ref('')
  const assigneeF = ref('')
  const reviewerF = ref('')
  const labelF = ref('')
  const dueF = ref('')
  const filtersOpen = ref(false)
  /* SPL-7077: per-epic mode offers 10-archived + non-archived and includes archived rows under All */
  const perEpicMode = computed(() => Boolean(epicF.value && !unreadF.value))
  const keepArchived = computed(() => perEpicMode.value && (!statusF.value || statusF.value === ISSUE_STATUS_ARCHIVED))
  /* every filter the list reads (the bulk bar drops its selection on a change) */
  const filterRefs = [unreadF, statusF, priorityF, levelF, assigneeF, reviewerF, labelF, dueF, epicF]
  const filtersActive = computed(() => Boolean(unreadF.value || statusF.value || priorityF.value || levelF.value || assigneeF.value || reviewerF.value || labelF.value || dueF.value))
  const serverFilter = (): IssueFilter => buildServerFilter({
    unread: unreadF.value, epic: epicF.value, status: statusF.value, priority: priorityF.value,
    level: levelF.value, assignee: assigneeF.value, reviewer: reviewerF.value, label: labelF.value, due: dueF.value,
  })
  function pickStatus(s: string) { statusF.value = s; statusOpen.value = false }
  function clearFilters() {
    sort.sheetSort.value = { col: '', dir: '' }
    unreadF.value = false
    statusF.value = ''
    statusOpen.value = false
    priorityF.value = ''
    levelF.value = ''
    assigneeF.value = ''
    reviewerF.value = ''
    labelF.value = ''
    dueF.value = ''
  }
  const rows = useIssueRows(o, { unreadF, perEpicMode, sheetSort: sort.sheetSort, serverFilter })
  const assignee = useAssigneeChoices(o, assigneeF)
  const { setEpic: pickEpic } = useIssueListUrl({
    route: o.route, router: o.router, known: o.storedKnown, meId: o.meId,
    state: { view: rows.viewNamed, sort: sort.sheetSort, unread: unreadF, status: statusF, priority: priorityF, level: levelF, assignee: assigneeF, reviewer: reviewerF, label: labelF, deadline: dueF, folded: rows.folded },
    stored: { view: rows.storedView, sort: () => storedSheetSort(o), fold: storedFolds },
  })
  const forgetUnknown = useForgetUnknown(o, { labelF, assigneeF, epicF, pickEpic, assigneeOptions: assignee.assigneeOptions })
  watch(perEpicMode, (on) => {
    if (!on && (statusF.value === ISSUE_STATUS_ARCHIVED || statusF.value === ISSUE_STATUS_NON_ARCHIVED)) statusF.value = ''
  })
  watch([...filterRefs, sort.serverOrderKey], () => { o.reload() })
  return {
    ...sort, ...epic, ...assignee, ...rows, pickEpic, forgetUnknown, perEpicMode, keepArchived,
    unreadF, statusF, statusOpen, priorityF, levelF, assigneeF, reviewerF, labelF, dueF,
    filtersOpen, filterRefs, filtersActive, serverFilter, pickStatus, clearFilters,
  }
}
