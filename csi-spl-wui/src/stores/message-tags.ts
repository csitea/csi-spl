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

  async function load(after?: string) {
    const want = active.value.slice()
    if (!want.length) return
    loading.value = true
    failed.value = false
    try {
      const page = await api.listTaggedMessages(want, { after })
      if (active.value.join(',') !== want.join(',')) return // a newer pick won
      const held = after ? rows.value : []
      rows.value = [...held, ...page.messages.filter((m) => !held.some((o) => o.msg_id === m.msg_id))]
      next.value = page.next
    } catch {
      if (active.value.join(',') === want.join(',')) failed.value = true
    } finally {
      if (active.value.join(',') === want.join(',')) loading.value = false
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
