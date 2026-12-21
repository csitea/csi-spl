// SPL-8708, spec 078 section 3.6: panes 2 and 3 side by side or stacked.
// One state for the whole shell, shared by the layout (data-pane-arrange,
// --topic-h, the horizontal divider) and the switcher in pane 3's control
// row. The rules are in utils/pane-arrange.mjs; this file holds the state:
// the view (the one usePaneWidths keys its widths by), this browser's
// per-view switches and heights, the account default (the pane_arrangement
// claim) and the shell's height for the divider's px.
// SPL-8867: in stacked, which pane is on top (the view's swap, else the
// message order's default, utils/pane-arrange stackOrderFor).
import { useSessionStore } from '~/stores/session'
import { usePaneTab } from '~/composables/usePaneWidths'
import { viewOf } from '~/utils/pane-widths.mjs'
import {
  PANE_ARRANGE_KEY, arrangeState, arrangementFor, clampStack, stackHeightFor, stackOrderFor, stackRange,
  withArrangement, withStackHeight, withStackOrder, withoutSwitches, type ArrangeState, type PaneArrangement, type StackOrder,
} from '~/utils/pane-arrange'
import { storageGetJson, storageSetJson } from '~/utils/prefs.mjs'

/* this browser's switches and heights; read once on the client */
function useArrangeStore() {
  const state = useState<ArrangeState>('pane-arrange', () => arrangeState(import.meta.client ? storageGetJson(PANE_ARRANGE_KEY, null) : null))
  function put(next: ArrangeState) {
    state.value = next
    storageSetJson(PANE_ARRANGE_KEY, next)
  }
  return { state, put }
}

export function usePaneArrange() {
  const session = useSessionStore()
  const route = useRoute()
  const paneTab = usePaneTab()
  const { state, put } = useArrangeStore()
  /* the shell's height, measured by the layout (measureShell) */
  const shellH = useState<number>('pane-arrange-shell-h', () => 0)
  const view = computed(() => viewOf(route.path, paneTab.value))
  const arrangement = computed<PaneArrangement>(() => arrangementFor(state.value, view.value, session.claims?.pane_arrangement))
  const stacked = computed(() => arrangement.value === 'stacked')
  const order = computed<StackOrder>(() => stackOrderFor(state.value, view.value, session.claims?.message_order))
  const topicTop = computed(() => order.value === 'topic-top')
  const topicH = computed(() => stackHeightFor(state.value, view.value, shellH.value))
  const bounds = computed(() => stackRange(shellH.value))

  /** The switcher: this view only (spec 078 3.6, per view). */
  function set(value: PaneArrangement) {
    put(withArrangement(state.value, view.value, value))
  }
  function toggle() {
    set(stacked.value ? 'side' : 'stacked')
  }
  /** SPL-8867: the swap button, this view only: topic on top <-> list on top. */
  function swap() {
    put(withStackOrder(state.value, view.value, topicTop.value ? 'list-top' : 'topic-top'))
  }
  /** Settings picked a default: every view follows it again. */
  function clearSwitches() {
    put(withoutSwitches(state.value))
  }
  function setTopicH(px: number) {
    put(withStackHeight(state.value, view.value, clampStack(px, shellH.value), shellH.value))
  }
  function resetTopicH() {
    put(withStackHeight(state.value, view.value, null, shellH.value))
  }
  /** The layout reads the shell's height when stacked turns on and on resize. */
  function measureShell(el: HTMLElement | null | undefined) {
    if (el) shellH.value = el.clientHeight
  }
  return { view, arrangement, stacked, order, topicTop, topicH, bounds, set, toggle, swap, clearSwitches, setTopicH, resetTopicH, measureShell }
}
