// csi-spl-wui/src/utils/pane-arrange.ts
//
// SPL-8708, spec 078 section 3.6 (owner HUM-10, t1 5cf02e4f, msgs 3bdb8c26,
// 6d26728c): panes 2 and 3 sit side by side (today) or stacked, pane 3 below
// pane 2 like Outlook's reading pane "Bottom". Pane 1 stays a vertical column.
//
//   side     pane 3 right of pane 2, the vertical divider (spec 078 3.3)
//   stacked  pane 3 below pane 2, a horizontal divider sets its height
//
// Where the arrangement of a view comes from, first hit wins:
//   1. the view's own switch (the switcher in pane 3's control row), kept in
//      this browser under PANE_ARRANGE_KEY.views, per spec 078 3.4 view
//   2. the account default, the `pane_arrangement` session claim
//      (Settings -> Behaviour "Topic pane position", rdb 0408)
//   3. side
// A stacked pane 3's height is a fraction of the shell's height, per view,
// under PANE_ARRANGE_KEY.h. The phone (<= 820 px) ignores all of it.
//
// The hub lists the same values in the same order (auth.ViewPrefs
// pane_arrangement); tests/unit/pane-arrange.test.mjs pins them.

export type PaneArrangement = 'side' | 'stacked'
export type ArrangeState = { views: Record<string, PaneArrangement>, h: Record<string, number> }
type MaybeState = Partial<ArrangeState> | null | undefined

export const PANE_ARRANGEMENTS: readonly PaneArrangement[] = Object.freeze(['side', 'stacked'] as const)
export const DEFAULT_PANE_ARRANGEMENT: PaneArrangement = 'side'
export const PANE_ARRANGE_KEY = 'spool.pane-arrange'
/* each of pane 2 and pane 3 keeps at least this many px in stacked */
export const STACK_MIN = 160
/* a stacked pane 3 starts at half the shell's height */
export const STACK_DEFAULT_RATIO = 0.5
export const STACK_STEP = 16

/** One of PANE_ARRANGEMENTS exactly, else side. */
export function parseArrangement(raw: unknown): PaneArrangement {
  return PANE_ARRANGEMENTS.includes(raw as PaneArrangement) ? (raw as PaneArrangement) : DEFAULT_PANE_ARRANGEMENT
}

/**
 * The stored state, cleaned: views -> arrangement, h -> fraction (0, 1).
 * Anything else in the stored value is dropped.
 */
export function arrangeState(raw: unknown): ArrangeState {
  const obj = (raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {}) as { views?: unknown, h?: unknown }
  const views: Record<string, PaneArrangement> = {}
  const h: Record<string, number> = {}
  const rv = (obj.views && typeof obj.views === 'object' ? obj.views : {}) as Record<string, unknown>
  const rh = (obj.h && typeof obj.h === 'object' ? obj.h : {}) as Record<string, unknown>
  for (const [k, v] of Object.entries(rv)) if (PANE_ARRANGEMENTS.includes(v as PaneArrangement)) views[k] = v as PaneArrangement
  for (const [k, v] of Object.entries(rh)) if (typeof v === 'number' && v > 0 && v < 1) h[k] = v
  return { views, h }
}

/**
 * The arrangement in force for `view`: its own switch, else the claim, else side.
 */
export function arrangementFor(state: MaybeState, view: string, claim: unknown): PaneArrangement {
  const own = state && state.views ? state.views[view] : undefined
  if (own && PANE_ARRANGEMENTS.includes(own)) return own
  return parseArrangement(claim)
}

/** The state with `view` switched to `value` (a new object). */
export function withArrangement(state: unknown, view: string, value: unknown): ArrangeState {
  const s = arrangeState(state)
  s.views[view] = parseArrangement(value)
  return s
}

/** The state with every view's switch cleared (Settings picked a default); heights stay. */
export function withoutSwitches(state: unknown): ArrangeState {
  return { views: {}, h: { ...arrangeState(state).h } }
}

/** Pane 3's px bounds in a shell `shellH` px high: [min, max]. */
export function stackRange(shellH: number): { min: number, max: number } {
  const H = Number.isFinite(shellH) && shellH > 0 ? shellH : 0
  const max = Math.max(STACK_MIN, H - STACK_MIN)
  return { min: Math.min(STACK_MIN, max), max }
}

/** `px` clamped into stackRange(shellH), whole px. */
export function clampStack(px: number, shellH: number): number {
  const { min, max } = stackRange(shellH)
  const n = Number.isFinite(px) ? px : Math.round(shellH * STACK_DEFAULT_RATIO)
  return Math.round(Math.min(max, Math.max(min, n)))
}

/** Pane 3's height in px for `view`: its stored fraction, else the default, clamped. */
export function stackHeightFor(state: MaybeState, view: string, shellH: number): number {
  const f = state && state.h ? state.h[view] : undefined
  const ratio = typeof f === 'number' && f > 0 && f < 1 ? f : STACK_DEFAULT_RATIO
  return clampStack(Math.round(ratio * shellH), shellH)
}

/** The state with `view`'s height set to `px` of `shellH` (null clears it, back to the default). */
export function withStackHeight(state: unknown, view: string, px: number | null, shellH: number): ArrangeState {
  const s = arrangeState(state)
  if (px === null || !(shellH > 0)) delete s.h[view]
  else s.h[view] = Math.round((clampStack(px, shellH) / shellH) * 1e4) / 1e4
  return s
}

/**
 * The horizontal divider's keys: ArrowUp grows pane 3 (the divider moves up),
 * ArrowDown shrinks it, Home = tallest pane 3, End = shortest.
 */
export function stackKey(key: string, current: number, min: number, max: number): number {
  const n = Number.isFinite(current) ? current : min
  if (key === 'ArrowUp') return Math.min(max, Math.round(n + STACK_STEP))
  if (key === 'ArrowDown') return Math.max(min, Math.round(n - STACK_STEP))
  if (key === 'Home') return max
  if (key === 'End') return min
  return Math.min(max, Math.max(min, Math.round(n)))
}

/** Pane 3's height after a pointer drag: it grows as the pointer moves up. */
export function stackDrag(startH: number, startY: number, clientY: number): number {
  return Number(startH) - (Number(clientY) - Number(startY))
}
