/*
 * MessageCard's menu items that go somewhere (r13-01): Open, Reply, Open
 * parent section, Kind, and the two copies.
 */
import { computed, getCurrentInstance, nextTick, type Ref } from 'vue'
import { writeClipboard } from '~/utils/clipboard.mjs'
import { dmPeerOf } from '~/utils/channel-feed.mjs'
import { openThreadRow } from '~/utils/pane-scroll.mjs'
import { threadLineLink, topicPaneLink } from '~/utils/msg-menu.mjs'
import { COMPOSER_FOCUS_EVENT } from '~/utils/touch-ui'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useTopicStore } from '~/stores/topic'
import { cardTitle } from '~/utils/card-clip.mjs'
import { readHiddenCards } from '~/utils/hidden-cards.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import type { CardMenu } from '~/composables/useCardReactions'
import type { SpoolMessage } from '~/types/spool'

type MenuProps = { msg: SpoolMessage, clickable?: boolean, currentTaskId?: string | null }

/* a thread line (not a middle card) can go back to where its
   thread lives: the channel or DM with the parent card selected, or the
   issue whose discussion it is. Shown by the same rule as utils/parent-section.mjs parentSection: a channel, or a
   DM end that is not the viewer. What the item does is loaded when it is
   chosen, so it is not in the initial JS (specs/027, 210 KB gzip). */
function useCardParent(props: MenuProps, viewerId: Ref<string>, menu: CardMenu) {
  const { close: closeMenu } = menu
  const showParent = computed(() => !props.clickable
    && Boolean(String(props.msg.channel || '').trim().replace(/^#/, '') || dmPeerOf(props.msg, viewerId.value)))
  /* HUM-10 (topic c15b557e): the item names its place - a DM "Open in direct
     msg view", a channel "Open in channels view"; the issue channel (or the
     retired #tasks) keeps "Open parent section". utils/parent-section.mjs
     parentKindOf is the same rule. */
  const parentKind = computed(() => {
    const ch = String(props.msg.channel || '').trim().replace(/^#/, '').toLowerCase()
    if (ch) return ch === 'issues' || ch === 'tasks' ? 'issue' : 'channel'
    return dmPeerOf(props.msg, viewerId.value) ? 'dm' : ''
  })
  const parentDeps = { api: useSpoolApi(), router: useRouter() }
  const localePath = useLocalePath()
  /* the card lands at the reader's edge: the top newest first, the bottom newest last */
  const { newestLast } = useViewPrefs()
  async function onMenuParent() {
    closeMenu()
    const m = await import('~/utils/parent-section-open.mjs')
    const opened = await m.openParentSection(props.msg, { ...parentDeps, localePath, self: viewerId.value, newestLast: newestLast.value, topicLevel: true, showPlace: true })
    /* SPL-9660: an issue comment whose issue nobody could name: its discussion, never the bare Issues list */
    const task = String(props.msg.parent_task_id || props.msg.task_id || '')
    if (!opened && parentKind.value === 'issue' && task) await parentDeps.router.push({ path: localePath('/t/' + encodeURIComponent(task)), hash: props.msg.msg_id ? '#' + String(props.msg.msg_id) : '' })
  }
  return { showParent, parentKind, onMenuParent }
}

/** Copy link and Copy text. */
function useCardCopy(props: MenuProps) {
  const route = useRoute()
  const localePath = useLocalePath()
  /* A topic card in the middle links to this page with its topic open on the
     right. A thread line links to the same, with its own id as the hash. */
  function linkPath() {
    if (!props.clickable) return threadLineLink(props.msg, { path: route.path, query: route.query, pathFor: localePath })
    return topicPaneLink(props.msg, {
      path: route.path,
      query: route.query,
      currentTaskId: String(props.currentTaskId || ''),
    })
  }

  async function copyMessageLink() {
    const path = linkPath()
    if (!path || typeof window === 'undefined') return
    await copyString(new URL(path, window.location.origin).href)
  }

  /* SPL-991: a phone cannot select text inside a long-pressable card */
  async function copyBody() {
    const body = String(props.msg.body || '')
    if (body) await copyString(body)
  }

  async function copyString(value: string) {
    await writeClipboard(value)
  }
  return { copyMessageLink, copyBody }
}

export function useCardMenuActions(props: MenuProps, viewerId: Ref<string>, rowEl: Ref<HTMLElement | null>, menu: CardMenu, openReplies: () => void) {
  const { close: closeMenu } = menu
  /* Open on a topic card opens its topic on the right, as the replies button
     does. A thread line is already in the open topic: it is selected instead,
     and the thread does not scroll. */
  function onMenuOpen() {
    if (props.clickable) {
      openReplies()
      return
    }
    if (rowEl.value) openThreadRow(rowEl.value)
  }

  /* Reply: a topic card opens its topic (the third panel); a thread line is
     already in it. Either way the caret goes to the docked composer. */
  function onMenuReply() {
    closeMenu()
    if (props.clickable) openReplies()
    if (typeof window !== 'undefined') {
      void nextTick(() => window.dispatchEvent(new CustomEvent(COMPOSER_FOCUS_EVENT)))
    }
  }

  /* Kind: the badge's own picker (KindBadge -> KindPicker), a sheet on a phone */
  function onMenuKind() {
    closeMenu()
    void nextTick(() => rowEl.value?.querySelector<HTMLElement>('[data-testid="kind-badge-btn"]')?.click())
  }
  return { ...useCardParent(props, viewerId, menu), ...useCardCopy(props), onMenuOpen, onMenuReply, onMenuKind }
}

/*
 * SPL-5888 (owner HUM-10, t1 703f2ce5 msg 922da756; spec 005 FR-020): Export
 * to PDF, this card alone with its pictures. The render and the print load on
 * the click (utils/msg-print-run.ts), never with the card. The file is named
 * after the topic: a reply in the open topic takes the topic's root card's
 * title, any other card (a topic card is its topic) its own.
 */
export function useCardExportPdf(props: MenuProps, title: Ref<string>) {
  const appContext = getCurrentInstance()?.appContext ?? null
  const api = useSpoolApi()
  const topic = useTopicStore()
  function topicTitle() {
    const root = topic.rootMsg
    const task = String(props.msg.task_id || '')
    if (root && task && String(root.task_id || '') === task) return cardTitle(String(root.body || '')) || title.value
    return title.value
  }
  return async function onExportPdf() {
    const { printMessages } = await import('~/utils/msg-print-run')
    await printMessages({ rows: [props.msg], title: topicTitle(), msgId: String(props.msg.msg_id || ''), appContext, api })
  }
}

/*
 * SPL-6205 (owner HUM-10, t1 f798e9aa msgs 90afbbfd, a1ca02fb): Export topic
 * to PDF, the menu entry of a topic card in a channel / lobby feed. It prints
 * every post of the card's topic, first to last: the topic read from the hub
 * page by page (utils/msg-print.ts topicExportRows, capped), the card itself
 * added (a #lobby root is not in its task), the cards hidden on this device
 * left out. msg-print and the print run load on the click, never with the card
 * (specs/027).
 */
export function useCardExportTopicPdf(props: MenuProps, title: Ref<string>) {
  const appContext = getCurrentInstance()?.appContext ?? null
  const api = useSpoolApi()
  let busy = false
  return async function onExportTopicPdf() {
    if (busy) return
    busy = true
    try {
      const { topicExportRows } = await import('~/utils/msg-print')
      const hidden = new Set(readHiddenCards())
      const getTopic = (id: string, o: { order: 'desc', limit: number, before?: string }) => withSessionRetry(api, () => api.getTopic(id, o))
      const rows = await topicExportRows<SpoolMessage>({ taskId: String(props.msg.task_id || ''), held: [props.msg], getTopic, newestLast: true, isHidden: (id) => hidden.has(id) })
      const { printMessages } = await import('~/utils/msg-print-run')
      await printMessages({ rows, title: title.value, appContext, api })
    } finally {
      busy = false
    }
  }
}
