import type { ComputedRef, Ref } from 'vue'
import { useSessionStore } from '~/stores/session'
import { useAuthClient } from '~/composables/useAuthClient'
import {
  ISSUES_COL_FIXED, ISSUES_COL_ORDER_COLS, applyColOrder, dropIndex, isDefaultColOrder, keyStep, loadColOrder, moveColTo,
  normalizeColOrder, saveColOrder, stepCol,
} from '~/utils/issues-colorder'

/* a press that travels less than this is a click (it sorts), not a drag */
const DRAG_START_PX = 6

function isRtl(el: EventTarget | null): boolean {
  return el instanceof HTMLElement && getComputedStyle(el).direction === 'rtl'
}

/* the movable headers' horizontal middles, in drawn order */
function headerMids(th: HTMLElement): number[] {
  const row = th.closest('tr')
  if (!row) return []
  return [...row.querySelectorAll<HTMLElement>('th[data-col]')]
    .filter((h) => h.dataset.col !== ISSUES_COL_FIXED)
    .map((h) => { const b = h.getBoundingClientRect(); return b.left + b.width / 2 })
}

/* the click that ends a drag must not sort: swallow the next one (or none) */
function swallowNextClick() {
  const stop = (e: Event) => { e.stopPropagation(); e.preventDefault(); off() }
  const off = () => window.removeEventListener('click', stop, true)
  window.addEventListener('click', stop, true)
  window.setTimeout(off, 0)
}

/* the stored order: the person's claim signed in, else this browser's */
function useStoredColOrder() {
  const session = useSessionStore()
  const auth = useAuthClient()
  const signedIn = computed(() => session.state === 'in')
  const local = ref<string[]>(loadColOrder())
  const order = computed<string[]>(() => (signedIn.value ? normalizeColOrder(session.claims?.issues_col_order) : local.value))
  async function setColOrder(next: string[]) {
    if (!signedIn.value) {
      local.value = normalizeColOrder(next)
      saveColOrder(local.value)
      return
    }
    await applyColOrder(next, {
      current: session.claims?.issues_col_order ?? null,
      apply: (v) => session.setIssuesColOrder(v),
      save: (v) => auth.saveIssueColOrder(v),
    })
  }
  return { order, setColOrder }
}

/* the mouse way: press a header, move past DRAG_START_PX, release where it goes */
function useColDrag(order: ComputedRef<string[]>, setColOrder: (next: string[]) => Promise<void>) {
  const colMoving = ref('')
  const colDropAt = ref(-1)
  function onColDown(ev: PointerEvent, col: string) {
    if (ev.button !== 0 || ev.pointerType === 'touch' || col === ISSUES_COL_FIXED) return
    const th = ev.currentTarget as HTMLElement
    const startX = ev.clientX
    const rtl = isRtl(th)
    let started = false
    const move = (e: PointerEvent) => {
      if (!started && Math.abs(e.clientX - startX) < DRAG_START_PX) return
      started = true
      colMoving.value = col
      colDropAt.value = dropIndex(headerMids(th), e.clientX, rtl)
    }
    const end = (e: Event) => {
      window.removeEventListener('pointermove', move)
      window.removeEventListener('pointerup', end)
      window.removeEventListener('pointercancel', end)
      const at = colDropAt.value
      colMoving.value = ''
      colDropAt.value = -1
      if (!started) return
      swallowNextClick()
      if (e.type === 'pointerup' && at >= 0) void setColOrder(moveColTo(order.value, col, at))
    }
    window.addEventListener('pointermove', move)
    window.addEventListener('pointerup', end)
    window.addEventListener('pointercancel', end)
  }
  /* the drop mark on a header while dragging: 'before' / 'after' its edge */
  function colDropMark(col: string): string | undefined {
    if (!colMoving.value || colDropAt.value < 0 || col === ISSUES_COL_FIXED) return undefined
    const i = order.value.indexOf(col)
    if (i === colDropAt.value) return 'before'
    if (colDropAt.value === order.value.length && i === order.value.length - 1) return 'after'
    return undefined
  }
  return { colMoving, colDropMark, onColDown }
}

/**
 * The Issues sheet's column order (SPL-8734, owner HUM-10, t1 a2e64d82 msg
 * 8b531f7e): drag a header to a new place, or Alt+Shift+ArrowLeft /
 * ArrowRight on it; "Reset column order" brings the default back. Key never
 * moves. Signed in, the order is the person's, per workspace (the
 * issues_col_order claim, one PUT per move); signed out it is kept per
 * browser. Widths, sorting and row drags are untouched.
 */
export function useIssueColumnOrder() {
  const { order, setColOrder } = useStoredColOrder()
  /* every column, Key first: what each row draws */
  const colOrder = computed<string[]>(() => [ISSUES_COL_FIXED, ...order.value])
  const colOrderDefault = computed(() => isDefaultColOrder(order.value))
  const { colMoving, colDropMark, onColDown } = useColDrag(order, setColOrder)
  function resetColOrder() {
    void setColOrder([...ISSUES_COL_ORDER_COLS])
  }
  /* the keyboard way: the focused header follows its column. It runs before
     the width's Alt+Arrow listener on the same button and stops it. */
  function onColKey(ev: KeyboardEvent, col: string) {
    const step = keyStep(ev, isRtl(ev.currentTarget))
    if (!step || col === ISSUES_COL_FIXED) return
    ev.preventDefault()
    ev.stopImmediatePropagation()
    const test = ev.currentTarget instanceof HTMLElement ? ev.currentTarget.dataset.test : ''
    void setColOrder(stepCol(order.value, col, step))
    void nextTick(() => {
      if (test) document.querySelector<HTMLElement>(`[data-test="${CSS.escape(test)}"]`)?.focus()
    })
  }
  /* the sheet's column list (name, class...) in the drawn order */
  function orderedColumns<C extends { col: string }>(cols: Ref<C[]>): Ref<C[]> {
    return computed(() => colOrder.value.map((c) => cols.value.find((x) => x.col === c)).filter((x): x is C => Boolean(x)))
  }
  return { colOrder, colOrderDefault, colMoving, colDropMark, onColDown, onColKey, resetColOrder, orderedColumns }
}
