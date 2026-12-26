import { useLiveFeed } from '~/stores/live'
import { useTopicStore } from '~/stores/topic'
import { openThreadRow } from '~/utils/pane-scroll.mjs'

function focusMessage(msgId: string, tries = 30) {
  const el = document.querySelector<HTMLElement>(`.live-pane [data-msg-id="${CSS.escape(msgId)}"]`)
  if (!el) {
    if (tries > 0) setTimeout(() => focusMessage(msgId, tries - 1), 100)
    return
  }
  openThreadRow(el)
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

  async function showTopic(taskId: string, focus = '') {
    topic.setTarget({ taskId, mode: 'task', rootMsgId: '', parentTaskId: '' }, null)
    await pane.open(taskId)
    if (focus) focusMessage(focus)
  }
  function closeTopic() {
    pane.close()
    topic.close()
  }
  return { pane, showTopic, closeTopic }
}
