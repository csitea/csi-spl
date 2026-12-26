import { onScopeDispose } from 'vue'

/** The keys walk fast: a hit is previewed once the walk rests on it this long. */
export const CYCLE_REST_MS = 180

export type HitCycleOpts<Row> = {
  rowOf: (key: string) => Row | undefined
  /** the entry chosen now: a walk that moved on previews nothing */
  activeKey: () => string
  isMobile: () => boolean
  /** the hit beside the list, which stays */
  preview: (row: Row) => unknown
  /** the hit opened for real: Enter, Shift + O, a double-click, the row's Open */
  commit: (row: Row) => unknown
  /** a phone has no room beside the list: a tap opens the hit over it */
  tap: (row: Row) => unknown
}

/**
 * How a list of hits (SideHitList in `mode="search"`) turns its events into a
 * preview or an open (SPL-6675, owner HUM-10, t1 bcfd15e1; spec 209 6.1): one
 * rule for the search panel and for the hits of a view or a tag.
 */
export function useHitCycle<Row>(o: HitCycleOpts<Row>) {
  let timer: ReturnType<typeof setTimeout> | undefined
  const stop = () => clearTimeout(timer)
  onScopeDispose(stop)

  function onOpen(key: string) {
    const row = o.rowOf(key)
    if (!row) return
    if (o.isMobile()) return void o.tap(row)
    stop()
    void o.preview(row)
  }
  function onCycle(key: string) {
    if (o.isMobile()) return
    stop()
    timer = setTimeout(() => {
      const row = o.rowOf(key)
      if (row && o.activeKey() === key) void o.preview(row)
    }, CYCLE_REST_MS)
  }
  function onCommit(key: string) {
    stop()
    const row = o.rowOf(key)
    if (row) void o.commit(row)
  }
  return { onOpen, onCycle, onCommit }
}
