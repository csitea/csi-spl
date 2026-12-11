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
/* a focus or click this soon after a finger went down came from that finger */
const TOUCH_MS = 1000

export function useTapToEdit() {
  let touchAt = -Infinity
  let tap = { id: '', at: -Infinity }
  const byTouch = (e?: Event) => (e as PointerEvent | undefined)?.pointerType === 'touch' || performance.now() - touchAt < TOUCH_MS

  /** pointerdown on a read field: remember a finger */
  function down(e: PointerEvent) {
    if (e.pointerType === 'touch') touchAt = performance.now()
  }

  /** a click on read field `id` edits it: a mouse or pen at once, a finger on the second tap */
  function clickEdits(e: MouseEvent, id: string): boolean {
    if (!byTouch(e)) return true
    const now = performance.now()
    const second = e.detail >= 2 || (tap.id === id && now - tap.at <= DBL_TAP_MS)
    tap = second ? { id: '', at: -Infinity } : { id, at: now }
    return second
  }

  /** focus on a read field edits it, unless a finger gave it the focus */
  const focusEdits = () => !byTouch()

  return { down, clickEdits, focusEdits }
}
