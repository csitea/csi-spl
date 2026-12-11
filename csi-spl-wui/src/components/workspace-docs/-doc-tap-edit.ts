/* SPL-7706 (owner HUM-10, csitea topic 11a45283, msg 8ef72b3c: "Does not
   work on mobile"): a tap on a read paragraph or code block opened its raw
   text for editing, so on a phone a ```dot diagram showed as its source the
   moment the reader touched it. On a phone a finger now reads: one tap edits
   nothing, a double tap edits, as a double tap opens a section for editing
   in the phone's drill list (SPL-7384). A mouse or pen click and keyboard
   focus still edit at once, as on desktop. The `-` prefix keeps Nuxt from
   registering this file as a component. */

/* two taps this close are a double tap (the drill list's DBL_TAP_MS) */
const DBL_TAP_MS = 350
/* a focus or click this soon after a finger lifted came from that finger */
const TOUCH_MS = 1000

export function useTapToEdit() {
  /* fingers down on a read field now: a long press edits nothing either */
  const held = new Set<number>()
  let touchAt = -Infinity
  let tap = { key: '', at: -Infinity }
  /* a pointer event names its pointer, so a mouse click right after a tap on
     a touch laptop still edits; a bare focus guesses from the last finger */
  const byTouch = (e?: Event) => {
    const kind = (e as PointerEvent | undefined)?.pointerType
    if (kind) return kind === 'touch'
    return held.size > 0 || performance.now() - touchAt < TOUCH_MS
  }

  /** pointerdown on a read field: remember a finger, a mouse or pen forgets it */
  function down(e: PointerEvent) {
    if (e.pointerType === 'touch') {
      held.add(e.pointerId)
      touchAt = performance.now()
    } else {
      held.clear()
      touchAt = -Infinity
      tap = { key: '', at: -Infinity }
    }
  }

  /** pointerup or pointercancel: a finger lifted now, however long it was held */
  function up(e: PointerEvent) {
    if (e.pointerType !== 'touch') return
    held.delete(e.pointerId)
    touchAt = performance.now()
  }

  /** a click on read field `key` edits it: a mouse or pen at once, a finger on the second tap of the same field */
  function clickEdits(e: MouseEvent, key: string): boolean {
    if (!byTouch(e)) return true
    const now = performance.now()
    const second = e.detail >= 2 || (tap.key === key && now - tap.at <= DBL_TAP_MS)
    tap = second ? { key: '', at: -Infinity } : { key, at: now }
    return second
  }

  /** focus on a read field edits it, unless a finger gave it the focus */
  const focusEdits = () => !byTouch()

  return { down, up, clickEdits, focusEdits }
}
