import type { Ref } from 'vue'
import {
  HIDDEN_MARKS_KEY,
  adoptHiddenCards,
  readHiddenMarks,
  withHidden,
  withoutHidden,
  writeHiddenMarks,
  type HiddenMarks,
} from '~/utils/hidden-cards.mjs'
import { useSessionStore } from '~/stores/session'

/** What this tab shows as hidden: every member's marks, as the browser keeps them. */
export const useHiddenMarks = () => useState<HiddenMarks>(HIDDEN_MARKS_KEY, () => ({}))

/** One change, on the screen and in the browser. The kept list is read again
    first, so a hide made in another tab meanwhile stays. */
export function changeHiddenMarks(marks: Ref<HiddenMarks>, change: (held: HiddenMarks) => HiddenMarks) {
  marks.value = change(marks.value)
  writeHiddenMarks(change(readHiddenMarks()))
}

/**
 * HUM-10 (owner, t1 topics 6fc56905 / 3e073a95; SPL-10430, t1 ca30bb92): the
 * replies and issue comments the signed-in member hid by a swipe left, in this
 * browser (utils/hidden-cards.mjs). The server render hides nothing; the
 * stored lists are read on mount.
 */
export function useHiddenCards() {
  const marks = useHiddenMarks()
  const hydrated = useState<boolean>(HIDDEN_MARKS_KEY + '-hydrated', () => false)
  const session = useSessionStore()
  const member = computed(() => String(session.claims?.hum || ''))

  onMounted(() => {
    if (hydrated.value) return
    adoptHiddenCards(member.value)
    marks.value = readHiddenMarks()
    hydrated.value = true
  })

  const ids = computed(() => (marks.value[member.value] || []).map((m) => m[0]))
  const set = computed(() => new Set(ids.value))

  function isHidden(id: string) {
    return Boolean(id) && set.value.has(id)
  }
  /** `discussions`: the topics and issues whose archive ends this hide */
  function hide(id: string, discussions: string[] = []) {
    if (id) changeHiddenMarks(marks, (held) => withHidden(held, member.value, id, discussions))
  }
  function show(drop: string[]) {
    changeHiddenMarks(marks, (held) => withoutHidden(held, member.value, drop))
  }

  return { ids, isHidden, hide, show }
}
