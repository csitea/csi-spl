// CLE-77882 (Flow + Search rework, lane A): one call that opens any message
// in its original place - its channel or DM with the topic open, scrolled to
// and marked; a thread reply in its thread on the right. The Flow list and
// the Search results call it with their row; /m/<msg_id> calls it with the id.
// The rules live in utils/open-message.mjs, loaded on the first open.
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useSidePane } from '~/composables/useSidePane'
import { useMobileStack } from '~/composables/useMobileStack'
import { useAccessStore } from '~/stores/access'
import { useRosterStore } from '~/stores/roster'
import type { OpenMessageReason, OpenMessageResult } from '~/utils/open-message.mjs'

/** How long a failure notice stays up. */
export const OPEN_NOTICE_MS = 6000

/** What openMessage takes: a msg_id, or a row carrying the ids it resolves by. */
export type MessageRef = string | { msg_id?: string | null, task_id?: string | null, parent_task_id?: string | null }

type OpenNotice = { id: number, reason: OpenMessageReason, msgId: string }

/* one notice per tab, shown by the shell's OpenMessageToast */
const openNotice = shallowRef<OpenNotice | null>(null)
let noticeSeq = 0

/** The shell's OpenMessageToast reads and dismisses the notice. */
export function useOpenMessageNotice() {
  return { notice: openNotice, dismiss: () => { openNotice.value = null } }
}

export function useOpenMessage() {
  const api = useSpoolApi()
  const router = useRouter()
  const localePath = useLocalePath()
  const access = useAccessStore()
  const roster = useRosterStore()
  const live = useLive()
  const sidePane = useSidePane()
  const stack = useMobileStack()

  /**
   * Open `ref` (a msg_id, or the row the caller holds) where it was posted.
   * keepList (default true): the left panel keeps the list it shows - the
   * route change does not switch the sidebar tab. notify (default true): a
   * failure raises the shell notice. showPlace: the left panel switches to the
   * place's own list (Channels or Direct messages), as a followed link does.
   * inPlace: the open lands on the current history entry (phone), so one Back
   * returns to where the link was; implied by keepList. topicLevel and
   * newestLast: the card menu's own flags for openParentSection, so a Flow
   * line's Open in channels view lands as the card's does (SPL-6781).
   * topicPage false (SPL-7357, the /t/ redirect): a topic with no channel
   * and no DM answers no_place instead of pushing /t/<task_id>.
   */
  async function openMessage(ref: MessageRef, opts: { keepList?: boolean, notify?: boolean, replace?: boolean, showPlace?: boolean, inPlace?: boolean, topicLevel?: boolean, newestLast?: boolean, topicPage?: boolean } = {}): Promise<OpenMessageResult> {
    const m = await import('~/utils/open-message.mjs')
    const self = String(access.me?.humanId || live.identity.value || roster.me?.id || '')
    const release = opts.keepList === false ? () => {} : sidePane.holdList()
    /* phone: the opened message is ONE history entry over the list, so one Back returns to it */
    if (opts.keepList !== false || opts.inPlace) stack.landInPlace()
    let out: OpenMessageResult
    try {
      out = await m.openMessage(ref, { self, api, router, localePath, replace: opts.replace, showPlace: opts.showPlace, topicLevel: opts.topicLevel, newestLast: opts.newestLast, topicPage: opts.topicPage })
    } finally {
      await nextTick()
      release()
    }
    if (!out.ok && opts.notify !== false) openNotice.value = { id: ++noticeSeq, reason: out.reason, msgId: out.msgId }
    return out
  }

  /** The deep link of a message, for a Copy link or an <a href>. */
  function messageHref(msgId: string) {
    return localePath('/m/' + encodeURIComponent(String(msgId || '')))
  }

  return { openMessage, messageHref }
}
