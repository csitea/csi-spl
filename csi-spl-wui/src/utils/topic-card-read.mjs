/**
 * SPL-8581 (owner HUM-10, t1 3f078f98, msgs 554ec971 and 239fb3aa: "it
 * shows all of the time one, but it does not show where"): the card of a
 * topic that listMessages holds only partly.
 *
 * listMessages reads a topic's newest lines; when the topic has more, it
 * needs the topic's card too, or channel-feed topicStarterCards draws none
 * (an is_parent 0 line, a reply from the topics pane, is never a card). It
 * used to read the oldest line alone, taking it for the card. On prd t1 the
 * #refactoring topic 7738ebdd (45 lines) opens with 2 is_parent 0 lines of
 * 12-07; its only is_parent 1 line, the card, is of 12-14. The list showed
 * no card for it while the hub counted its unread reply on the channel row
 * and the # rail icon.
 *
 * Lazy (spool-client.mjs imports it with import()): listMessages is in the
 * initial bundle, whose 027 ci_initial_gzip_kb had 35 bytes of headroom
 * when this landed.
 */

/** hub/view.go perTopicMax, spool-client.mjs PER_TOPIC_MAX: one page of lines read after the opening line. */
export const CARD_PAGE = 50

/** A line the channel list can draw as its topic's card: not is_parent 0, not a sub-thread line. */
export function canBeCard(m) {
  return !!m && m.is_parent !== 0 && !m.parent_task_id
}

/**
 * `page` (the topic's newest lines, newest first) plus the topic's card.
 * The opening line is read; when it cannot be a card, the next CARD_PAGE
 * lines are read once and the first card among them replaces it, so the
 * card is the topic's earliest held line, which listMessages' cut keeps.
 * No card there (or none in the topic): the opening line, as before.
 *
 * @param {{ getTopic: Function }} api
 * @param {{ task_id: string, messages: any[] }} page
 */
export async function withCard(api, page) {
  const first = await api.getTopic(page.task_id, { limit: 1 })
  let lines = first.messages
  if (!lines.some(canBeCard) && first.next && !page.messages.some(canBeCard)) {
    const more = await api.getTopic(page.task_id, { limit: CARD_PAGE, after: first.next })
    const card = more.messages.find(canBeCard)
    if (card) lines = [card]
  }
  return { ...page, messages: [...page.messages, ...lines] }
}
