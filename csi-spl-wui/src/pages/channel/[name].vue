<template>
  <div class="feed-col" data-pane="msgs">
    <FeedHeader :title="'#' + titleName" />
    <MessageFeed :label="t('pages.feed_label', { target: '#' + name })" :boundary="feedBoundary" />
    <!-- SPL-2149: shows only offline; mounted here, not in app.vue (027 ci_initial_gzip_kb) -->
    <LazyOfflineBanner />
  </div>
</template>

<script setup lang="ts">
import { useSubmitKey } from '~/composables/useSubmitKey'
import { useChannelStore } from '~/stores/channel'
import { useLiveFeed } from '~/stores/live'
import { useSessionStore } from '~/stores/session'
import { useLive } from '~/composables/useLive'
import { useTopicStore } from '~/stores/topic'
import { useSpoolEvents } from '~/composables/useSpoolEvents'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useNotificationStore } from '~/stores/notification'
import { normalizeChannel } from '~/utils/notify.mjs'
import { feedbackChannelCopy } from '~/utils/feedback-channel'
import { useOmniboxTarget } from '~/stores/omnibox'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSidePane } from '~/composables/useSidePane'
import { useTopicListPaging } from '~/composables/useTopicListChoice'
import { isParentFlag, omniboxReplyTaskId, startsNewTopic } from '~/utils/omnibox-topic.mjs'
import { usePaneFocus } from '~/stores/pane-focus'
import { paneTakesLine } from '~/utils/pane-focus'
import { useTopicFeedClose } from '~/composables/useTopicRoute'
import type { SpoolMessage } from '~/types/spool'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { readsKeptCopy } from '~/utils/offline-queue.mjs'
import { holdIssueDraft } from '~/utils/issue-draft-handoff'

const route = useRoute()
const channel = useChannelStore()
const topic = useTopicStore()
const sidePane = useSidePane()
const livePane = useLiveFeed('pane')
const notes = useNotificationStore()
const events = useSpoolEvents()
const api = useSpoolApi()
const session = useSessionStore()
const name = computed(() => String(route.params.name || 'lobby'))
const { t } = useI18n({ useScope: 'global' })
/* SPL-976: the placeholder names the keys of the person's Behaviour setting */
const { hintFor: sk } = useSubmitKey()
const stack = useMobileStack()
const storedDescription = computed(() => String(channel.channels.find((c) => c.channel_id === name.value)?.description || ''))
const feedbackCopy = computed(() => feedbackChannelCopy(name.value, {
  name: t('channels.feedback.name'),
  description: t('channels.feedback.description'),
}, storedDescription.value))
const titleName = computed(() => feedbackCopy.value ? feedbackCopy.value.name : name.value)
/* SPL-10214: the browser tab's name */
usePageName(() => '#' + titleName.value)

/* CLE-77804 (topic 1e7d56b8): the read cursor this channel had when it was
   opened (frozen in the store by markRead, so no snapshot can race it), for the
   "New messages" divider at the first message the reader had not seen. */
const feedBoundary = computed(() => notes.boundary['ch:' + normalizeChannel(name.value)] || null)

/* a live row carries the hub cursor, so the next read= counts from here */
function markRead(n: string) {
  const row = channel.channels.find((c) => c.channel_id === n)
  if (row && row.last_cursor) notes.markChannelRead('ch:' + normalizeChannel(n), row)
  else notes.markRead('ch:' + normalizeChannel(n))
}

/* Same close as the DM page: a channel change must not keep a topic that is
   not in this channel's messages. An empty list always closes. Ready stays
   false until selectChannel returns so the check sees this channel's list. */
const topicFeedReady = ref(false)
const { releaseStaleTopic } = useTopicFeedClose({
  ready: () => topicFeedReady.value,
  messages: () => channel.messages,
})

/* SPL-9668: before the watch below opens the channel, so its first read is in the list's order */
useTopicListPaging()

/* the shell reads (channels + roster) belong to the plugin's createShellBootstrap
   (once per app). This page only selects the open feed: mock hydrates immediately,
   live waits for a member session — same predicate as onSession. */
watch([name, () => session.state], async ([n, st]) => {
  topicFeedReady.value = false
  /* SPL-2149: offline with no answer from the hub, the copy this device kept */
  if (!api.mock && String(st) !== 'in' && !readsKeptCopy(st)) return
  void import('~/utils/read-sync-boot').then((m) => m.startReadSync(api)) /* CLE-77930: reads follow the member across devices */
  notes.enterFeed('ch:' + normalizeChannel(n)) /* freeze the divider boundary before markRead */
  await channel.selectChannel(n)
  /* CLE-77930: threads with replies past the boundary keep them as "<new>/<total>" */
  if (name.value === n) await seedTopics(n)
  markRead(n)
  if (name.value !== n) return
  if (await redirectMoved(n)) return
  topicFeedReady.value = true
  releaseStaleTopic()
}, { immediate: true })

function seedTopics(n: string) {
  return notes.seedTopics('ch:' + normalizeChannel(n), channel.messages, channel.repliesFor, String((session.claims && session.claims.hum) || useLive().identity.value || ''))
}

/* Owner (HUM-10, t1 7ef63cfc): "sometimes it works sometimes not" - a thread
   with no mark of its own was seeded only as the channel opened, so a reply
   that landed while the reader stayed here left its card a plain total. The
   same seed runs on every change of the open feed's rows. */
watch(() => channel.messages, () => {
  if (topicFeedReady.value) void seedTopics(name.value)
})

onMounted(() => {
  events.start()
})

/*
 * SPL-1024 (specs/045 §3.1): a link to the OLD channel of a moved topic
 * (/channel/<old>?topic=<task>, ?thread=, ?in=) is sent on to the channel the
 * topic is in now, the query kept - a redirect, not an empty pane. Asked only
 * when this channel's feed does not hold the task, so an ordinary deep link
 * costs no extra read.
 */
const router = useRouter()
const localePath = useLocalePath()
async function redirectMoved(n: string): Promise<boolean> {
  const q = route.query
  if (!q.topic && !q.thread && !q.in) return false
  const { movedChannelFor, queryTasks } = await import('~/utils/move-apply.mjs')
  const tasks = queryTasks(q)
  if (tasks.some((id) => channel.messages.some((m) => m.task_id === id || m.msg_id === id))) return false
  for (const id of tasks) {
    let rows: SpoolMessage[] = []
    try {
      rows = (await withSessionRetry(api, () => api.getTopic(id, { order: 'desc', limit: 1 }))).messages || []
    } catch {
      return false
    }
    if (!rows.length) continue
    const to = movedChannelFor(rows, n)
    if (!to || name.value !== n) return false
    await router.replace({ path: localePath('/channel/' + to), query: route.query })
    return true
  }
  return false
}

/* An open right pane takes the line. `in: <title>` still names a topic.
   A closed pane starts a new middle card. */
/* The open right pane takes the line only while it was the pane selected
   last; a click back in the middle makes the next line a new topic. */
const paneFocus = usePaneFocus()
function paneOpen() {
  return paneTakesLine({ paneOpen: Boolean(topic.open || livePane.taskId), lastPane: paneFocus.last })
}

function openTaskId() {
  return topic.open ? String(topic.parentTaskId || livePane.taskId || '') : String(livePane.taskId || '')
}

async function onSend(text: string, files?: File[], topicId?: string, channelId?: string) {
  /* the open topic takes the line, `@agent <text>` too (owner c3f0f2cf retired SPL-996 B) */
  const fresh = startsNewTopic(text)
  const reply = omniboxReplyTaskId({
    tab: sidePane.current.value,
    selectedTaskId: openTaskId(),
    namedTopicId: topicId || '',
    paneVisible: paneOpen(),
    lastPane: paneFocus.last,
    newTopic: fresh,
  })
  if (reply) topicId = reply
  /* SPL-9232 (spec 039): a new topic in #issues is a new issue - the line opens the new-issue form as its title */
  if (name.value === 'issues' && !topicId) {
    holdIssueDraft({ title: text.trim(), description: '', discussions: [] })
    await navigateTo(localePath('/issues'))
    return
  }
  const sent = await channel.send(text, topicId || undefined, files, channelId, isParentFlag({ paneVisible: paneOpen() && !fresh, replyTaskId: topicId || '' }))
  if (sent && sent.is_parent === 0 && livePane.taskId && (sent.task_id === livePane.taskId || sent.parent_task_id === livePane.taskId)) {
    livePane.admit([sent as SpoolMessage])
  }
  /* SPL-996: a new topic is its middle card and nothing else. It used to be
     drawn a second time at the top of the open right pane (BornTopics), which
     read as one message that is both an opening and a reply of that topic. */
}

function replyTarget() {
  return omniboxReplyTaskId({
    tab: sidePane.current.value,
    selectedTaskId: openTaskId(),
    namedTopicId: '',
    paneVisible: paneOpen(),
    lastPane: paneFocus.last,
  })
}

/* 022: the Omnibox lives in the top bar and sends here while this page is on screen */
useOmniboxTarget({
  placeholder: () => (name.value === 'issues' && !replyTarget() ? t('issues_channel.composer_new') : stack.isMobile.value ? t(replyTarget() ? 'composer.phone_placeholder_reply' : 'composer.phone_placeholder_channel', { name: name.value }) : replyTarget() ? t(sk('topic.reply_placeholder')) : t(sk('search.placeholder_new_topic'), { channel: '#' + name.value })),
  dock: () => ({ reply: Boolean(replyTarget()), target: '#' + titleName.value }),
  place: () => (replyTarget() ? `t:${replyTarget()}` : `ch:${name.value}`),
  send: onSend,
})
</script>
