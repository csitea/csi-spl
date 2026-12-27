import { useLiveFeed } from '~/stores/live'
import { useTopicStore } from '~/stores/topic'
import { openThreadRow } from '~/utils/pane-scroll.mjs'

/**
 * What a hit shown in the right pane does with the focus (SPL-8771).
 * '' (the search panel): its message gets it. 'preview' (a view's click or key
 * step): the message is only marked while the focus is in a list of hits, so
 * the next key walks on. 'open' (Enter, a double-click, Open): its message, or
 * for a topic's own hit a message of that topic, gets it.
 */
export type HitFocus = '' | 'preview' | 'open'

/* `newest`: of the rows that match, the one at the pane's newest end */
function focusRow(sel: string, how: HitFocus, newest = false, tries = 30) {
  const rows = document.querySelectorAll<HTMLElement>(`.live-pane ${sel}`)
  const el = newest && document.querySelector('.live-pane[data-order="newest-last"]') ? rows[rows.length - 1] : rows[0]
  if (!el) {
    if (tries > 0) setTimeout(() => focusRow(sel, how, newest, tries - 1), 100)
    return
  }
  /* asked now, not when the hit was chosen: the row can come up to 3 s later */
  if (how !== 'preview' || !document.activeElement?.closest('.side-hits')) openThreadRow(el)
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

  async function showTopic(taskId: string, focus = '', how: HitFocus = '') {
    topic.setTarget({ taskId, mode: 'task', rootMsgId: '', parentTaskId: '' }, null)
    await pane.open(taskId)
    if (focus) focusRow(`[data-msg-id="${CSS.escape(focus)}"]`, how)
    else if (how === 'open') focusRow(`article[data-task-id="${CSS.escape(taskId)}"]`, how, true)
  }
  function closeTopic() {
    pane.close()
    topic.close()
  }
  return { pane, showTopic, closeTopic }
}
