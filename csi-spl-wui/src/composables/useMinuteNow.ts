import { onMounted, onUnmounted, ref } from 'vue'

/**
 * SPL-8739: Date.now(), refreshed once a minute while the page is mounted,
 * so a mark that depends on the clock (an issue row past its deadline)
 * turns on while the page stays open. `everyMs` exists for tests.
 */
export function useMinuteNow(everyMs = 60_000) {
  const now = ref(Date.now())
  let id: ReturnType<typeof setInterval> | null = null
  onMounted(() => {
    now.value = Date.now()
    id = setInterval(() => { now.value = Date.now() }, everyMs)
  })
  onUnmounted(() => {
    if (id != null) clearInterval(id)
    id = null
  })
  return now
}
