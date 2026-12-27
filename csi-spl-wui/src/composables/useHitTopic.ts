import { useLiveFeed } from '~/stores/live'
import { useTopicStore } from '~/stores/topic'
import { openThreadRow } from '~/utils/pane-scroll.mjs'

/** `keepList`: the reader walks a list of hits, so the focus stays there and the row is only marked. */
function focusMessage(msgId: string, keepList: boolean, tries = 30) {
  const el = document.querySelector<HTMLElement>(`.live-pane [data-msg-id="${CSS.escape(msgId)}"]`)
  if (!el) {
    if (tries > 0) setTimeout(() => focusMessage(msgId, keepList, tries - 1), 100)
    return
  }
  /* asked now, not when the hit was chosen: the row can come up to 3 s later. Without it a key pressed before the list has the focus back is lost (SPL-8771) */
  if (!keepList || !document.activeElement?.closest('.side-hits')) openThreadRow(el)
  el.classList.add('search-focus')
  setTimeout(() => el.classList.remove('search-focus'), 2400)
}

/**
 * A posted hit's topic in the right pane, at that message, with the page left
 * of it as it is (022 section 10 FR-050 Show here; spec 209 6.1, a view's
 * hits): one rule for the search panel and for ViewHitList.vue.
 */
export function useHitTopic() {
  const pane = useLiveFeed('pane')
  const topic = useTopicStore()

  async function showTopic(taskId: string, focus = '', { keepList = false } = {}) {
    topic.setTarget({ taskId, mode: 'task', rootMsgId: '', parentTaskId: '' }, null)
    await pane.open(taskId)
    if (focus) focusMessage(focus, keepList)
  }
  function closeTopic() {
    pane.close()
    topic.close()
  }
  return { pane, showTopic, closeTopic }
}
