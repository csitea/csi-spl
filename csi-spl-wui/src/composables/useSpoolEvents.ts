import { useChannelStore } from '~/stores/channel'
import { useRosterStore } from '~/stores/roster'
import { useSessionStore } from '~/stores/session'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { createShellBootstrap, shouldOpenHubSocket, startHubSocket, stopHubSocket } from '~/utils/shell-bootstrap.mjs'
import { useMessageEmoji } from '~/composables/useMessageEmoji'
import { useTopicStore } from '~/stores/topic'
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'

/**
 * Channel / DM tail. Live mode rides the hub WUI socket (003 wui-live-ws):
 * each message frame is merged into the open feed, and a reconnect re-reads
 * the first page once and merges it by msg_id (013 US7 FR-015). Only the mock tenant (no socket) polls.
 *
 * Channels + roster go through createShellBootstrap (the same gate the plugin
 * uses): signed out they do not fire, the mock tenant hydrates immediately,
 * and a member session reads each once for the life of this tail.
 *
 * The socket itself is gated the same way (W5): start() on a signed-out
 * /channel or /dm does not call live.ensure(); a sign-in flips the session
 * store and the watch brings the socket up with no reload; a sign-out
 * closes it so the client does not retry with backoff.
 */
export function useSpoolEvents() {
  const channel = useChannelStore()
  const roster = useRosterStore()
  const api = useSpoolApi()
  const session = useSessionStore()
  const emoji = useMessageEmoji()
  const boot = createShellBootstrap({
    loadChannels: () => channel.loadChannels(),
    refreshRoster: () => roster.refresh(),
  })
  let timer: ReturnType<typeof setInterval> | null = null
  const offs: LiveOffs = { message: null, edited: null, reaction: null, issue: null, topic: null, reconnect: null }
  let offSession: (() => void) | null = null

  /** Drops the socket frame handlers, in the order they were wired. */
  function releaseLive() {
    for (const k of LIVE_FRAMES) offs[k] = release(offs[k])
  }

  function stop() {
    if (timer) {
      clearInterval(timer)
      timer = null
    }
    releaseLive()
    offSession = release(offSession)
  }

  function start() {
    stop()
    if (!import.meta.client) return
    const live = useLive()
    if (api.mock) {
      timer = setInterval(() => {
        void channel.refresh({ background: true })
        void roster.refresh()
      }, 4000)
      /* SPL-9232: the mock has no socket; the frames of the browser's other tabs ride the same listeners */
      listenLive(live, channel, emoji, offs)
      live.ensure()
      void boot.start()
      return
    }
    function attach() {
      startHubSocket(live)
      listenLive(live, channel, emoji, offs)
      if (!offs.reconnect) offs.reconnect = live.onReconnected(() => {
        void channel.catchUp()
        void boot.onSession(String(session.state))
      })
    }
    function detach() {
      releaseLive()
      stopHubSocket(live)
    }
    offSession = watch(() => session.state, (st) => {
      if (shouldOpenHubSocket(st)) attach()
      else detach()
    }, { immediate: true })
  }

  onUnmounted(stop)
  return { start, stop }
}

type Off = (() => unknown) | null
const LIVE_FRAMES = ['message', 'edited', 'reaction', 'reconnect', 'issue', 'topic'] as const
type LiveOffs = Record<(typeof LIVE_FRAMES)[number], Off>

/** The frame listeners: a message, an edit, an emoji, an issue rename and a topic's priority. */
function listenLive(live: ReturnType<typeof useLive>, channel: ReturnType<typeof useChannelStore>, emoji: ReturnType<typeof useMessageEmoji>, offs: LiveOffs) {
  if (!offs.message) offs.message = live.onMessage((m) => channel.ingestLive(m))
  /* an edit is a REPLACEMENT, so it takes its own frame and its
     own path — ingestLive merges, and a merge drops a row already held */
  if (!offs.edited) offs.edited = live.onEdited((m) => channel.applyEdited(m))
  /* An emoji lands on every store that can be showing the message, the
     middle card and the topic pane included. */
  if (!offs.reaction) offs.reaction = live.onReaction((m) => emoji.applyEverywhere(m as unknown as ReactionUpdate))
  /* SPL-9232: a renamed issue's #issues topic opens with its new title, no reload */
  if (!offs.issue) offs.issue = live.onIssue((f) => { void renameIssueTopic(channel, f) })
  /* SPL-9668: a changed priority moves the card in a list sorted by it */
  if (!offs.topic) offs.topic = live.onTopic((f) => { if (f.type === 'topic_priority') channel.applyPriority(f) })
}

/**
 * SPL-9232 (spec 039): an issues-v1 §5 frame's new title, on the opening row
 * of that issue's topic wherever it is held: the channel feed's card and the
 * open topic's pinned card (its header reads it).
 */
async function renameIssueTopic(channel: ReturnType<typeof useChannelStore>, frame: Record<string, unknown>) {
  const { renameOpenings } = await import('~/utils/issue-channel.mjs')
  const next = renameOpenings(channel.messages, frame) as typeof channel.messages
  if (next !== channel.messages) channel.messages = next
  const topic = useTopicStore()
  const root = topic.rootMsg
  const [renamed] = root ? renameOpenings([root], frame) as SpoolMessage[] : []
  if (renamed && renamed !== root) topic.applyEditedRoot(renamed)
}

/** Calls an unsubscribe once, if one is held; the caller stores the null back. */
function release(fn: (() => unknown) | null): null {
  if (fn) fn()
  return null
}
