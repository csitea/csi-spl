<!-- /t/<task_id>: the landing of old topic links (bookmarks, permalinks,
     posts, release notes). SPL-7357 (owner HUM-10, t1 9b4d1dd4, msg 49f84867:
     "we need to remove this view"): it is no longer a destination. It opens
     the topic in its channel's split view (a DM topic in its DM), replacing
     itself, as /m/<task_id> does (utils/open-message.mjs). It shows the thread
     itself only for a topic with no channel and no DM, or one whose read the
     hub refused (the view-token door, a moved channel): the old page below.
     Owner HUM-10 (t1 e4bfddb1, msg a78e06c8: "Remove the whole topics
     view"): the Topics list that sat beside the thread is gone; the shell's
     left panel (Channels) is beside it instead. -->
<template>
  <div
    class="topic-browse"
    data-test="topic-browse"
    :data-phone="stack.isMobile.value ? 'thread' : undefined"
  >
    <div class="topic-browse__thread" data-test="topic-browse-thread">
      <!-- t1 e4bfddb1: the door prompt came from the removed Topics list's
           load; a member whose session does not open the door gets it here -->
      <p v-if="redirecting" class="muted topic-browse__opening" data-test="topic-redirecting" aria-live="polite">{{ t('open_message.opening') }}</p>
      <ViewTokenForm v-else-if="door" :detail="door.detail" @saved="onDoor" />
      <template v-else><TopicPane /></template>
      <!-- spec 153 B5b: the topic's issue chips are TopicPane's own since SPL-7357 (the split view shows them) -->
    </div>
  </div>
</template>

<script setup lang="ts">
import { useSubmitKey } from '~/composables/useSubmitKey'
import { useChannelStore } from '~/stores/channel'
import { useOmniboxTarget } from '~/stores/omnibox'
import { useTopicStore } from '~/stores/topic'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSidePane } from '~/composables/useSidePane'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useOpenMessage } from '~/composables/useOpenMessage'
import { isParentFlag, omniboxReplyTaskId, startsNewTopic, topicPageOpen } from '~/utils/omnibox-topic.mjs'
import { openingCardId } from '~/utils/topic-archive.mjs'
import { dmPeerOf } from '~/utils/channel-feed.mjs'
import { isDoor, withSessionRetry } from '~/utils/live-follow.mjs'
import { MOVED_HOP, movedTopicTarget } from '~/utils/topic-moved.mjs'
import type { SpoolMessage } from '~/types/spool'

const route = useRoute()
const localePath = useLocalePath()
const { t } = useI18n({ useScope: 'global' })
/* SPL-10214: the tab's name until TopicPane has read the title (a refused read never names it) */
usePageName(() => t('topic.title'))
const { hintFor: sk } = useSubmitKey()
const api = useSpoolApi()
const channel = useChannelStore()
const topic = useTopicStore()
const sidePane = useSidePane()
const stack = useMobileStack()
const editor = useMessageEdit()

const taskId = computed(() => String(route.params.task_id || ''))
const shortId = computed(() => taskId.value.slice(0, 8))
const sending = ref(false)
/** view-v1 section 2: the hub's 401 view_door for this topic, or null */
const door = ref<{ detail: string } | null>(null)
/** SPL-7357: true while the page looks for the topic's channel or DM to open it there */
const redirecting = ref(true)
const { openMessage } = useOpenMessage()
const MSG_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

/* a phone: the thread is the right panel (level 3); Back leaves the page */
stack.rightPanel(() => stack.isMobile.value && topic.open, () => topic.close())
/* the thread's X: with no list beside it, the page has nothing left to
   show, so it goes to the front door (Channels). SPL-4853: only while the
   reader is still here - "Open in channels view" on the opening card closes
   the topic AFTER its push to /channel/<ch>, while this page is still
   mounted, and this sent the reader on to #lobby. */
watch(() => topic.open, (open, was) => {
  if (!was || open || !taskId.value) return
  if (!/\/t\/[^/]+$/.test(String(useRouter().currentRoute.value.path || ''))) return
  void navigateTo(localePath('/'), { replace: true })
})

function openingOf(rows: SpoolMessage[], id: string): SpoolMessage | null {
  const mine = rows.filter((m) => String(m.parent_task_id || m.task_id || '') === id)
  /* A channel card is the topic root. A desc thread page lists replies first,
     and a reply with no is_parent still counts as a card, so take the root
     and read it oldest-first before openingCardId. */
  const roots = mine.filter((m) => !String(m.parent_task_id || '') && String(m.task_id || '') === id)
  const pool = (roots.length ? roots : mine).slice().sort((a, b) => String(a.ts || '').localeCompare(String(b.ts || '')))
  const found = openingCardId(pool, '')
  if (!found) return null
  return pool.find((m) => String(m.msg_id || '') === found) || null
}

/** The same card a channel feed would draw for this topic. */
async function cardOf(id: string): Promise<SpoolMessage | null> {
  const local = openingOf(channel.messages, id)
  if (local) return local
  try {
    const page = await api.getTopic(id, { limit: 30 }) as { messages?: SpoolMessage[] }
    return openingOf(page.messages || [], id)
  } catch {
    return null
  }
}

/* TopicPane's mock path reads the channel store, not its own fetch.
   Seed that store from the same read before opening, or the thread is empty. */
async function seedMockThread(id: string): Promise<TopicRead | undefined> {
  if (!api.mock) return
  const data = await api.getTopic(id, { order: 'desc', limit: 50 }) as TopicRead
  const rows = data.messages || []
  const have = new Set(channel.messages.map((m) => String(m.msg_id || '')))
  const add = rows.filter((m) => m && m.msg_id && !have.has(String(m.msg_id)))
  if (add.length) channel.messages = [...channel.messages, ...(add as typeof channel.messages)]
  return data
}

type TopicRead = { messages?: { msg_id?: string }[], moved_to?: string }

/* spec 169 T7h: the topic's channel moved to another workspace, and the hub
   answered its new link (moved_to): the reader goes there, the page is
   replaced. A link back to this very page is not followed (no loop), nor is
   one on a page a move already opened (MOVED_HOP: one hop per navigation). */
function followMoved(read: TopicRead | undefined): boolean {
  if (window.location.hash === MOVED_HOP) {
    history.replaceState(history.state, '', window.location.pathname + window.location.search)
    return false
  }
  const to = movedTopicTarget(read?.moved_to, window.location.origin, String(useRuntimeConfig().public.siteUrl || ''))
  if (!to || (to.sameOrigin && to.path === window.location.pathname)) return false
  if (to.sameOrigin) void navigateTo(to.path + MOVED_HOP, { replace: true })
  else window.location.replace(to.href)
  return true
}

async function showTopic(id: string) {
  let read: TopicRead | undefined
  try {
    if (api.mock) read = await seedMockThread(id)
    else read = await withSessionRetry(api, () => api.getTopic(id, { limit: 1 })) as TopicRead
  } catch (e) {
    /* any other failure is the pane's to show, as before */
    if (taskId.value === id && isDoor(e)) {
      door.value = { detail: String((e as { detail?: string }).detail || '') }
      return
    }
  }
  if (taskId.value !== id || followMoved(read)) return
  door.value = null
  topic.openTopic(id)
}

/* a view token was saved: read the topic again with it */
function onDoor() {
  if (taskId.value) void showTopic(taskId.value)
}

/* spec 117 FR-4 (t1 f87e6c9d): this page holds no DM peer, so a reply in a
   person-to-person DM topic went out with no `to`, and the hub stored it as
   ALL-0 that only its sender could read. A topic with no channel and exactly
   one other end sends to that end, as /dm/<peer> does. */
async function dmPeerOfTopic(id: string): Promise<string> {
  const root = await cardOf(id)
  return root && !root.channel ? dmPeerOf(root, String(editor.viewerId.value || '')) : ''
}

/* SPL-3440: the URL's topic takes the line before the door-check read opens it */
function pageOpen() {
  return topicPageOpen({ open: topic.open, taskId: taskId.value, door: door.value })
}

async function onSend(text: string, files?: File[], topicId?: string, channelId?: string) {
  const fresh = startsNewTopic(text)
  const visible = pageOpen()
  const target = omniboxReplyTaskId({
    tab: sidePane.current.value,
    selectedTaskId: taskId.value,
    namedTopicId: topicId || '',
    paneVisible: visible,
    newTopic: fresh,
  })
  sending.value = true
  try {
    await channel.send(
      text,
      target || undefined,
      files,
      channelId,
      isParentFlag({ paneVisible: visible && !fresh, replyTaskId: target || '' }),
      target && !channelId && !channel.peer ? await dmPeerOfTopic(target) : undefined,
    )
  } finally {
    sending.value = false
  }
}

function replyTarget() {
  return omniboxReplyTaskId({
    tab: sidePane.current.value,
    selectedTaskId: taskId.value,
    namedTopicId: '',
    paneVisible: pageOpen(),
  })
}

useOmniboxTarget({
  placeholder: () => (stack.isMobile.value ? (replyTarget() ? t('composer.phone_placeholder_reply') : channel.peer ? t('composer.phone_placeholder_dm', { peer: channel.peer }) : t('composer.phone_placeholder_channel', { name: channel.active || shortId.value })) : replyTarget() ? t(sk('topic.reply_placeholder')) : t(sk('search.placeholder_target'), { target: shortId.value })),
  dock: () => ({ reply: Boolean(replyTarget()), target: shortId.value }),
  place: () => (replyTarget() ? `t:${replyTarget()}` : channel.peer ? `dm:${channel.peer}` : `ch:${channel.active || ''}`),
  send: onSend,
  busy: () => sending.value,
})

/* SPL-7357: open the topic (or the message the link's #<msg_id> names) in
   its channel's or DM's split view, replacing this page. true when it left. */
async function landInPlace(id: string): Promise<boolean> {
  let hash = String(route.hash || '').replace(/^#/, '')
  try { hash = decodeURIComponent(hash).toLowerCase() } catch { hash = '' }
  /* reached from inside the app, one Back returns to where the link was */
  const inPlace = Boolean(window.history.state && window.history.state.back)
  /* owner HUM-10 (t1 4e4dc104, msg 22c8a872): a plain click on a Flow line opens
     it and keeps the Flow; only Enter or Shift+O jump to its place. A Flow line
     links /t/<task>#<msg>, so an in-app arrival with the Flow shown keeps it. */
  const keepFlow = inPlace && sidePane.current.value === 'flow'
  try {
    const out = await openMessage(MSG_ID.test(hash) ? hash : id, { keepList: keepFlow, notify: false, replace: true, showPlace: !keepFlow, inPlace, topicPage: false })
    return out.ok
  } catch {
    return false
  }
}

if (import.meta.client) {
  watch(taskId, async (id) => {
    if (!id) return
    redirecting.value = true
    if (await landInPlace(id)) return
    if (taskId.value !== id) return
    redirecting.value = false
    await showTopic(id)
  }, { immediate: true })
}

onUnmounted(() => {
  /* Closing while the next page still names a topic strips its ?topic=
     (the channel page writes the store back onto its own URL). A page
     with no topic query does not want this pane left open. */
  const cur = useRouter().currentRoute.value
  const path = String(cur.path || '')
  if (/\/t\/[^/]+$/.test(path)) return
  if (cur.query.topic || cur.query.in) return
  topic.close()
})
</script>
