/*
 * Spec 150 part 1-2 (row B6, panel D6): the topic list's filter (New / All)
 * and sort (Last update / Messages / Priority / Created), one choice per browser, as
 * the card-clip control beside it is kept: localStorage, no account field,
 * no API. The header control writes it, the channel feed reads it.
 * The server render paints the defaults; the stored choice is read on mount.
 *
 * SPL-6613 (owner HUM-10, t1 f7b53cf8, msg 5b8f9db2: "make the search by
 * title part of the filter"): the filter's title field, its own state beside
 * New / All (never folded into `filter`). Its text lives for the tab, not
 * per browser; the hub resolves it (`topic_select`, spec 186 4.2) into
 * stores/topicSelect.ts `titleMatch`, whose task ids narrow the list.
 *
 * SPL-9144 (owner HUM-10, t1 3228bb21, msgs 523551f5 and 2766b832): each
 * sort key has its own direction (`asc` / `desc`), kept per browser beside
 * the key as one JSON object; a key never flipped reads as its default
 * (utils/topic-list-order.mjs TOPIC_LIST_DIR_DEFAULTS, today's order).
 *
 * SPL-9666 (owner HUM-10, t1 8359ccff, msgs 7bdd8636 and 0209f025): only the
 * directions someone chose in the list are kept (`chosen`, its own key; the
 * SPL-9144 key, which held all four, is no longer read). A key nobody chose
 * starts from the person's Message order (useViewPrefs: newest last = the
 * other direction), so changing that setting moves only those keys. `dirs`
 * is each key's drawn direction, literal from top to bottom, and is what
 * the triangles show.
 */
import { storageGet, storageGetJson, storageSet, storageSetJson } from '~/utils/prefs.mjs'
import {
  flipTopicListDir,
  parseTopicListChosen,
  parseTopicListFilter,
  parseTopicListSort,
  TOPIC_LIST_FILTER_DEFAULT,
  TOPIC_LIST_SORT_DEFAULT,
  topicListDirs,
  topicListStartDir,
} from '~/utils/topic-list-order.mjs'
import { priorityOrder } from '~/utils/priority-place.mjs'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useTopicSelectStore } from '~/stores/topicSelect'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useChannelStore } from '~/stores/channel'

export type TopicListFilter = 'all' | 'new'
export type TopicListSort = 'last' | 'messages' | 'priority' | 'created'
export type TopicListDir = 'asc' | 'desc'

const TOPIC_LIST_FILTER_KEY = 'spool-topic-list-filter'
const TOPIC_LIST_SORT_KEY = 'spool-topic-list-sort'
const TOPIC_LIST_DIR_KEY = 'spool-topic-list-sort-dir-chosen'
const TOPIC_LIST_TITLE_KEY = 'spool-topic-list-title'

export function useTopicListChoice() {
  const filter = useState<TopicListFilter>(TOPIC_LIST_FILTER_KEY, () => TOPIC_LIST_FILTER_DEFAULT as TopicListFilter)
  const sort = useState<TopicListSort>(TOPIC_LIST_SORT_KEY, () => TOPIC_LIST_SORT_DEFAULT as TopicListSort)

  /* SPL-9666: the keys someone flipped in the list; the others follow the person's Message order */
  const chosen = useState<Partial<Record<TopicListSort, TopicListDir>>>(TOPIC_LIST_DIR_KEY, () => ({}))
  const { newestLast } = useViewPrefs()
  const dirs = computed<Record<TopicListSort, TopicListDir>>(() => topicListDirs(chosen.value, newestLast.value))
  /* the direction of the chosen key, the one the list is drawn in, top to bottom */
  const dir = computed<TopicListDir>(() => dirs.value[sort.value])
  /* SPL-9144: a triangle flips its own key; the radio choice stays */
  function flipDir(key: string) {
    const k = parseTopicListSort(key)
    chosen.value = { ...chosen.value, [k]: flipTopicListDir(dirs.value[k]) }
    if (import.meta.client) storageSetJson(TOPIC_LIST_DIR_KEY, chosen.value)
  }

  function setFilter(next: string) {
    filter.value = parseTopicListFilter(next)
    if (import.meta.client) storageSet(TOPIC_LIST_FILTER_KEY, filter.value)
  }
  function setSort(next: string) {
    sort.value = parseTopicListSort(next)
    if (import.meta.client) storageSet(TOPIC_LIST_SORT_KEY, sort.value)
  }

  onMounted(() => {
    filter.value = parseTopicListFilter(storageGet(TOPIC_LIST_FILTER_KEY))
    sort.value = parseTopicListSort(storageGet(TOPIC_LIST_SORT_KEY))
    chosen.value = parseTopicListChosen(storageGetJson(TOPIC_LIST_DIR_KEY, null))
  })

  /* the dot on an icon: its choice is not the default, so a filtered list never looks like a short one */
  const filtered = computed(() => filter.value !== TOPIC_LIST_FILTER_DEFAULT)
  const sorted = computed(() => sort.value !== TOPIC_LIST_SORT_DEFAULT || dir.value !== topicListStartDir(sort.value, newestLast.value))

  /* SPL-6613: the title field's text, and the task ids the hub matched for it (null = no title filter) */
  const title = useState<string>(TOPIC_LIST_TITLE_KEY, () => '')
  function setTitle(next: string) {
    title.value = String(next ?? '')
  }
  /* the field shows on a channel's topic list (the list MessageFeed narrows), where the client can send topic_select (R7 W1) */
  const route = useRoute()
  const canTopicSelect = Boolean((useSpoolApi() as unknown as { canTopicSelect?: () => boolean }).canTopicSelect?.())
  const titleOn = computed(() => canTopicSelect && /\/channel\/[^/]+\/?$/.test(route.path))
  /* a DM or the lobby is never narrowed by it */
  const topicSelect = useTopicSelectStore()
  const titleIds = computed(() => (titleOn.value ? topicSelect.titleIds : null))
  const titled = computed(() => titleIds.value !== null)

  return { filter, sort, dirs, dir, flipDir, setFilter, setSort, filtered, sorted, title, setTitle, titleIds, titled, titleOn }
}

/**
 * SPL-9668 (spec 150 3.2): tells the channel store when the list is sorted by
 * Priority, so the hub pages the whole channel in that order. Called in the
 * channel page's setup BEFORE it opens the channel: until the page is mounted
 * the choice is read from the browser's store (the shared state still holds
 * the defaults the server painted), so the first read is already in order.
 *
 * Pages come in the drawn direction, top first, and Load more goes on at the
 * bottom. One case turns: a person whose newest is last reads from the bottom,
 * so a list drawn 5 to 1 is paged from its 1 end and Load more stays above.
 */
export function useTopicListPaging() {
  const { sort, dir } = useTopicListChoice()
  const { newestLast } = useViewPrefs()
  const mounted = ref(!import.meta.client)
  onMounted(() => { mounted.value = true })
  const paging = computed<TopicListDir | ''>(() => {
    const key = mounted.value ? sort.value : parseTopicListSort(storageGet(TOPIC_LIST_SORT_KEY))
    if (key !== 'priority') return ''
    const drawn = mounted.value ? dir.value : topicListDirs(storageGetJson(TOPIC_LIST_DIR_KEY, null), newestLast.value).priority
    return newestLast.value ? 'asc' : drawn
  })
  const channel = useChannelStore()
  watch(paging, (v) => { void channel.setListDir(v, priorityOrder) }, { immediate: true })
}
