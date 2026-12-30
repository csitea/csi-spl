/*
 * Spec 164 11.7 (row D6, SPL-10183): "Pin to box…" and "Unpin" in a
 * discussion's menus - a topic card's (MessageMenu: right-click, a long press,
 * the ≡ button) and a Flow line's (SearchRowMenu, the same three ways). Only
 * those lazy menus and the dialog import this, so the first screen carries
 * none of it.
 *
 *   items(list)  the menu's entries plus the two, for whoever holds
 *                tenant.settings (the hub re-checks); never on the lobby task,
 *                which is a container of topics
 *   run(id)      true when `id` was one of the two
 *
 * A menu reads the pins when it opens (the list rows' own box_pins, when the
 * caller has them, show Unpin before the answer). The dialog is mounted once,
 * into its own node, as it outlives the menu that opened it.
 */
import { h, render } from 'vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { noteError } from '~/composables/errorJournal.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { useAccessStore } from '~/stores/access'
import { PIN_CLEARED_KEY, PIN_READY_KEY, normalizeTopicBoxPins, topicBoxPinsErrorKey, withBoxPinItems } from '~/utils/topic-box-pins.mjs'

type PinsDialog = { show(taskId: string): void }

/* each discussion's pins as last read or saved in this tab */
const known = reactive(new Map<string, string[]>())
let dialog: Promise<PinsDialog> | null = null

export function noteTopicBoxPins(taskId: string, boxPins: string[]) {
  known.set(taskId, boxPins)
}

export function useTopicBoxPins(taskId: string, rowPins?: string[]) {
  const nuxt = useNuxtApp()
  const api = useSpoolApi()
  const access = useAccessStore()
  const lobbyTask = useLive().lobbyTaskId
  const { tell } = useTopicBulkNotice()
  const { te } = useI18n({ useScope: 'global' })
  const allowed = computed(() => Boolean(taskId) && taskId !== lobbyTask.value && access.can('tenant.settings'))
  const pinned = computed(() => (known.get(taskId) || rowPins || []).length > 0)

  if (allowed.value) {
    void withSessionRetry(api, () => api.getTopicBoxPins(taskId))
      .then((b) => noteTopicBoxPins(taskId, normalizeTopicBoxPins(b).boxPins))
      .catch(() => { /* the row's pins stand; the dialog says why a read fails */ })
  }

  function items<T extends { id: string }>(list: T[]) {
    return allowed.value && te(PIN_READY_KEY) ? withBoxPinItems(list, pinned.value) : list
  }

  function open() {
    dialog ||= import('~/components/TopicBoxPinsDialog.vue').then((m) => {
      const host = document.createElement('div')
      document.body.appendChild(host)
      const vnode = h(m.default)
      vnode.appContext = nuxt.vueApp._context
      render(vnode, host)
      return vnode.component!.exposed as unknown as PinsDialog
    })
    void dialog.then((d) => d.show(taskId)).catch(() => { dialog = null })
  }

  async function unpin() {
    try {
      const saved = await withSessionRetry(api, () => api.setTopicBoxPins(taskId, []))
      noteTopicBoxPins(taskId, normalizeTopicBoxPins(saved).boxPins)
      tell(PIN_CLEARED_KEY, 1, 1)
    } catch (e) {
      const key = topicBoxPinsErrorKey(e)
      tell(key, 0, 1)
      noteError({ source: 'topic-box-pins', name: 'useTopicBoxPins.unpin', message: key, error: e })
    }
  }

  function run(id: string) {
    if (id === 'topic-box-pins') open()
    else if (id === 'topic-box-unpin') void unpin()
    else return false
    return true
  }

  return { items, run }
}
