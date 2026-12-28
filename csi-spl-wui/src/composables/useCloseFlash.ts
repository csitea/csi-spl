// SPL-9804 (owner HUM-10, t1 88cf7e74 msg 46c385e4: "after the click there
// should be q quick animation of it befor rhe close - a very quick one"): the
// click on an open discussion's X plays its .is-closing animation (main.css),
// then the pane closes. The timer closes it, never an animation event, so a
// hidden tab or forced colours cannot leave it open. With "reduce motion" it
// closes at once. Escape does not come through here: it closes at once.
const CLOSE_FLASH_MS = 120

/**
 * @param shown what the pane shows; when it changes during the animation the close is dropped
 * @param close closes the pane
 */
export function useCloseFlash(shown: () => string, close: () => void) {
  const closing = ref(false)
  let timer: ReturnType<typeof setTimeout> | undefined
  const stop = () => {
    clearTimeout(timer)
    closing.value = false
  }
  const onClose = () => {
    if (closing.value) return
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return close()
    closing.value = true
    timer = setTimeout(() => { stop(); close() }, CLOSE_FLASH_MS)
  }
  watch(shown, stop, { flush: 'sync' })
  onScopeDispose(stop)
  return { closing, onClose }
}
