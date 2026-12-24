import { defineStore } from 'pinia'
import { ref } from 'vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import type { SpoolMessage } from '~/types/spool'

/**
 * Spec 212 M3 (5.2, owner e0410b8d): the message-tag filter of the open
 * discussion. A click on a card's #tag adds it to `active`; the pane then
 * shows only the cards carrying ANY active tag (OR, D3), from every topic the
 * reader may read (GET /v1/view/messages?tag=), oldest first. `clear()` gives
 * the topic its normal view back.
 */
export const useMessageTagsStore = defineStore('message-tags', () => {
  const api = useSpoolApi()
  const active = ref<string[]>([])
  const rows = ref<SpoolMessage[]>([])
  const next = ref<string | null>(null)
  const loading = ref(false)
  const failed = ref(false)

  /* R7 W2: every read and every clear takes a new number; only the newest read may write.
     Comparing the tag lists is not enough: Clear and the same pick again give the same list. */
  let seq = 0
  async function load(after?: string) {
    const want = active.value.slice()
    if (!want.length) return
    const req = ++seq
    loading.value = true
    failed.value = false
    try {
      const page = await api.listTaggedMessages(want, { after })
      if (req !== seq) return // a newer read or a clear won
      const held = after ? rows.value : []
      rows.value = [...held, ...page.messages.filter((m) => !held.some((o) => o.msg_id === m.msg_id))]
      next.value = page.next
    } catch {
      if (req === seq) failed.value = true
    } finally {
      if (req === seq) loading.value = false
    }
  }
  function add(slug: string) {
    if (!slug || active.value.includes(slug)) return
    active.value = [...active.value, slug]
    void load()
  }
  function remove(slug: string) {
    active.value = active.value.filter((s) => s !== slug)
    if (active.value.length) void load()
    else clear()
  }
  function clear() {
    seq++
    active.value = []
    rows.value = []
    next.value = null
    loading.value = false
    failed.value = false
  }
  function more() {
    if (next.value && !loading.value) void load(next.value)
  }
  return { active, rows, next, loading, failed, add, remove, clear, more, load }
})
