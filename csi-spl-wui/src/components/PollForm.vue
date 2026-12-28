<template>
  <form
    ref="formEl"
    class="poll"
    :class="{ 'poll--multi': form.multi }"
    data-testid="poll-form"
    :data-poll-kind="form.multi ? 'checkbox' : 'radio'"
    :data-poll-id="msgId || undefined"
    :data-poll-ended="ended ? 'true' : undefined"
    @submit.prevent="lockIn"
    @click.stop
    @dblclick.stop
    @pointerdown.stop
    @keydown.stop
  >
    <!-- SPL-9830: the form's end time, on the reader's clock; first, so a card cut to its
         height still shows it -->
    <p v-if="form.ends" class="poll-ends" :class="{ 'poll-ends--over': ended }" role="status" data-testid="poll-ends">{{ t(ended ? 'poll.ended' : 'poll.answer_by', { time: isoDateTime(form.ends) }) }}</p>
    <fieldset v-for="(q, qi) in form.questions" :key="qi" class="poll-q" :disabled="!canAnswer" data-testid="poll-question">
      <legend v-if="q.text" class="poll-q__text">
        <template v-for="(part, pi) in pollTextParts(q.text)" :key="pi">
          <a v-if="part.href" class="poll-link" data-testid="poll-link" :href="part.href" target="_blank" :rel="NEW_TAB_REL">{{ part.text }}</a>
          <template v-else>{{ part.text }}</template>
        </template>
      </legend>
      <!-- SPL-1654 (owner d16ba428, 28af126d): a one-option radio question is
           a Go button, the omnibox Go a bit smaller, green with a black play
           icon; one click posts the answer as a radio click does -->
      <div v-if="q.kind === 'button'" class="poll-go-row">
        <button
          type="button"
          class="btn poll-go"
          data-testid="poll-go-button"
          :data-poll-key="q.options[0].key"
          :aria-pressed="goDone(qi) ? 'true' : 'false'"
          @click="onGo(qi, q.options[0].key)"
        >
          <UiIcon name="go" :size="16" />
          <span class="poll-go__text">{{ q.options[0].text }}</span>
          <UiIcon v-if="goDone(qi)" name="check" :size="14" data-testid="poll-go-done" />
        </button>
        <button type="button" class="poll-chat-link" data-testid="poll-chat" @click="onChat(qi)">{{ t('poll.chat') }}</button>
      </div>
      <template v-else>
        <!-- SPL-1769: data-poll-key, never data-key: the feed's scroll anchor
             reads [data-key] as its row ids and held the page on an option -->
        <label v-for="o in q.options" :key="o.key" class="poll-opt" data-testid="poll-option" :data-poll-key="o.key">
          <input
            :type="form.multi ? 'checkbox' : 'radio'"
            class="poll-opt__input"
            :name="`${uid}-${qi}`"
            :value="o.key"
            :checked="optChecked(qi, o.key)"
            @change="onPick(qi, o.key, ($event.target as HTMLInputElement).checked)"
          >
          <span class="poll-opt__key">{{ o.key }}</span>
          <!-- SPL-9212 (owner fe3f61d8, b97d8aff): a link in the option is
               clickable on the option's own line; a click on it opens the page
               and never toggles the input (the anchor is the click's
               activation target, not the label) -->
          <span class="poll-opt__text">
            <template v-for="(part, pi) in pollTextParts(o.text)" :key="pi">
              <a v-if="part.href" class="poll-link" data-testid="poll-link" :href="part.href" target="_blank" :rel="NEW_TAB_REL">{{ part.text }}</a>
              <template v-else>{{ part.text }}</template>
            </template>
          </span>
        </label>
        <!-- owner 6cd5873a: every question ALWAYS ends with "Chat about this";
             picking it is not an answer, it opens the reply box. SPL-1851:
             it shows picked once the reader's chat reply exists; SPL-9247:
             and from the click on, as any choice not sent yet does -->
        <label class="poll-opt poll-opt--chat" data-testid="poll-chat">
          <input
            :type="form.multi ? 'checkbox' : 'radio'"
            class="poll-opt__input"
            :name="`${uid}-${qi}`"
            value=""
            :checked="chatChecked(qi)"
            @click="onChatAgain(qi)"
            @change="onChat(qi, $event.target as HTMLInputElement)"
          >
          <span class="poll-opt__text">{{ t('poll.chat') }}</span>
        </label>
      </template>
    </fieldset>
    <div class="poll-foot">
      <!-- owner 8f0da7ca: a checkbox form also has a Send; SPL-5517: so has a
           radio form of several questions; a one-question radio form never -->
      <button v-if="locks && canAnswer" type="submit" class="poll-send btn ghost" data-testid="poll-send" :disabled="!canSend">{{ t('poll.send') }}</button>
      <span v-if="pending && left > 0" class="poll-lock" data-testid="poll-lock" role="timer">{{ t('poll.lock_in', { s: left }) }}</span>
      <span class="poll-state" role="status" data-testid="poll-state" :data-state="shownState || undefined">{{ shownState === 'sent' ? t('poll.sent') : shownState === 'failed' ? t('poll.failed') : '' }}</span>
    </div>
    <p v-if="answers.length" class="poll-answers" data-testid="poll-answers">
      <span class="poll-answers__label">{{ t('poll.answers') }}</span>
      <span v-for="a in answers" :key="a.from" class="poll-answer" data-testid="poll-answer" :data-from="a.from">{{ whoOf(a.from) }} — {{ picksText(a.picks) }}</span>
    </p>
  </form>
</template>

<script setup lang="ts">
import { useChannelStore } from '~/stores/channel'
import { useLiveFeed } from '~/stores/live'
import { useOmniboxStore } from '~/stores/omnibox'
import { useAccessStore } from '~/stores/access'
import { useRosterStore } from '~/stores/roster'
import { useLive } from '~/composables/useLive'
import { useHumanNames } from '~/composables/useHumanNames'
import { usePollTopic } from '~/composables/usePollTopic'
import { dmPeerOf, shownPerson } from '~/utils/channel-feed.mjs'
import { COMPOSER_FOCUS_EVENT } from '~/utils/touch-ui'
import { POLL_HOST, POLL_ROWS } from '~/utils/poll-fence.mjs'
import { answerBody, answerMode, chatBody, formState, lockSeconds, locksWhenComplete, pollAnswers, pollEnded } from '~/utils/poll.mjs'
import { adoptPollDraft, heldPollDraft, ownNewest, savePollDraft, settlePollDraft } from '~/utils/poll-draft.mjs'
import { scrollerOf } from '~/utils/scroll-anchor.mjs'
import { pollTextParts } from '~/utils/poll-links.mjs'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { NEW_TAB_REL } from '~/utils/link-target.mjs'
import type { PollShape } from '~/components/PollBody.vue'
import type { SpoolMessage } from '~/types/spool'

/* SPL-1637 poll-control (owner HUM-10, t1 aab3d88b). One form per message.
   A radio click on a one-question form posts the answer at once, fire and
   forget (owner 87b56449); a checkbox form locks in 45 s per question after
   its first click, or on its Send (owner 8f0da7ca). SPL-5517: a radio form
   of several questions keeps its clicks as a draft and locks the same way,
   or as soon as every question holds a pick: ONE answer per form, not one
   post per click (poll 05640e4b took 8 posts in about 72 s). The answer
   is a plain reply in the form's topic whose marker agents parse
   (utils/poll.mjs); it carries the sender's whole current form, so
   re-answering replaces. Native inputs at text size (owner
   f20e1dc1: not too big), labels the click target, Tab / arrows / Space as
   the browser gives them. */
const props = defineProps<{ form: PollShape }>()
const locks = computed(() => answerMode(props.form) === 'lock')
const formEl = ref<HTMLFormElement | null>(null)
const { t } = useI18n({ useScope: 'global' })
const uid = `poll-${useId()}`

type Host = { msg: () => SpoolMessage | null, open?: () => void }
const host = inject<Host | null>(POLL_HOST, null)
const paneRows = inject<(() => SpoolMessage[]) | null>(POLL_ROWS, null)
const msg = computed(() => host?.msg() || null)
const msgId = computed(() => String(msg.value?.msg_id || ''))
const omnibox = useOmniboxStore()
/* SPL-4954: a poll in an archived topic shows its answers and takes no new one */
const inArchived = computed(() => Boolean(omnibox.archivedTopic) && [msgId.value, String(msg.value?.task_id || '')].includes(omnibox.archivedTopic))
/* SPL-9830: from its end time on the form takes no answer; the timer turns an
   open page over (a timer holds at most 2^31 ms, so a far end is armed again) */
const ended = ref(pollEnded(props.form))
let endTimer: ReturnType<typeof setTimeout> | null = null
function watchEnd() {
  if (endTimer) clearTimeout(endTimer)
  endTimer = null
  ended.value = pollEnded(props.form)
  if (props.form.ends && !ended.value) endTimer = setTimeout(watchEnd, Math.min(Date.parse(props.form.ends) - Date.now(), 2 ** 31 - 1))
}
onMounted(watchEnd)
watch(() => props.form.ends, watchEnd)
const canAnswer = computed(() => Boolean(msgId.value && msg.value?.task_id) && !inArchived.value && !ended.value)

const channel = useChannelStore()
const pane = useLiveFeed('pane')
const access = useAccessStore()
const roster = useRosterStore()
const live = useLive()
const me = computed(() => String(access.me?.humanId || live.identity.value || roster.me?.id || ''))

/* SPL-5954: the form's whole topic from the hub, not only the window the feed holds */
const topicRows = usePollTopic(() => (msgId.value ? String(msg.value?.task_id || '') : ''))
/* the reader's own answers as sent, until a store holds their row */
const sentRows = ref<SpoolMessage[]>([])
const rows = computed(() => {
  const seen = new Set<string>()
  const out: SpoolMessage[] = []
  for (const r of [...(paneRows?.() || []), ...(channel.messages as SpoolMessage[]), ...(pane.messages as SpoolMessage[]), ...topicRows.value, ...sentRows.value]) {
    const id = String(r?.msg_id || '')
    if (id && seen.has(id)) continue
    seen.add(id)
    out.push(r)
  }
  return out
})
const answers = computed(() => (msgId.value ? pollAnswers(rows.value, msgId.value) : []) as Array<{ from: string, picks: Record<number, string[]>, ts: string }>)

/* SPL-5954 (owner HUM-10, csitea 51150550): ONE state per form, the same
   for every reader: per question the newest answer or chat of anyone. The
   form shows it until the reader clicks; their own click holds until it is
   posted, then the shared state takes over again (their answer is in it) */
const shared = computed(() => (msgId.value ? formState(props.form, rows.value, msgId.value) : { picks: [], chats: [] }) as { picks: string[][], chats: string[] })

/* SPL-9247 (owner HUM-10, t1 66e16d99): what the reader clicked and has not
   sent yet, per question; shared by every card of the form and kept over a
   remount and a reload (utils/poll-draft.mjs) */
type Click = { at: number, seen: number }
type Draft = { picks: Record<number, Click & { keys: string[] }>, chats: Record<number, Click>, deadline: number, failed: boolean }
/* SPL-9830: an ended form shows the posted answers only, never a click that was not sent */
const draft = computed(() => (ended.value ? null : heldPollDraft(me.value, msgId.value).value as Draft | null))
function keep(change: (d: Draft) => Draft, who = me.value, id = msgId.value) {
  savePollDraft(who, id, change((heldPollDraft(who, id).value as Draft | null) || { picks: {}, chats: {}, deadline: 0, failed: false }))
}
const clicked = (): Click => ({ at: Date.now(), seen: ownNewest(rows.value, msgId.value, me.value) })
function without<T>(o: Record<number, T>, qi: number) {
  return Object.fromEntries(Object.entries(o).filter(([k]) => Number(k) !== qi)) as Record<number, T>
}
watch(me, (who, was) => { if (!was) adoptPollDraft(who, msgId.value) })
watch([rows, draft], () => {
  const left = settlePollDraft(props.form, draft.value, rows.value, msgId.value, me.value)
  if (left !== draft.value) savePollDraft(me.value, msgId.value, left)
}, { immediate: true })

const picks = computed(() => props.form.questions.map((_, i) => draft.value?.picks[i]?.keys || shared.value.picks[i] || []))
/* SPL-1851 (owner t1 d64c762a): a chat newer than the answer shows "Chat
   about this" picked on its question (SPL-5954: anyone's, as the answer is),
   and so does the reader's own click on it before the reply is written. A
   click on an option hides a posted chat. */
function chatChecked(qi: number) {
  return Boolean(draft.value?.chats[qi]) || (Boolean(shared.value.chats[qi]) && !draft.value?.picks[qi])
}
function optChecked(qi: number, key: string) {
  return (picks.value[qi] || []).includes(key) && (props.form.multi || !chatChecked(qi))
}
/* what an answer says: what the form shows, so a radio question on "Chat
   about this" is left out */
const outgoing = computed(() => picks.value.map((p, qi) => (!props.form.multi && props.form.questions[qi].kind !== 'button' && chatChecked(qi) ? [] : p)))

const state = ref<'' | 'sent' | 'failed'>('')
const shownState = computed(() => state.value || (draft.value?.failed ? 'failed' : ''))
const sending = ref(0)
async function post(qi = -1) {
  const m = msg.value
  /* a page that slept past the end has not run its timer yet */
  if (pollEnded(props.form)) watchEnd()
  if (!m || !canAnswer.value) return
  const [who, id, sent] = [me.value, msgId.value, draft.value?.picks || {}]
  const text = answerBody(props.form, outgoing.value, id)
  state.value = ''
  sending.value++
  const release = holdPlace(qi)
  try {
    const row = await channel.send(text, String(m.task_id), [], m.channel ? String(m.channel) : undefined, 0, m.channel ? undefined : (dmPeerOf(m, me.value) || undefined)) as Partial<SpoolMessage> | undefined
    state.value = 'sent'
    sentRows.value = [...sentRows.value, { msg_id: String(row?.msg_id || ''), from: me.value, ts: String(row?.ts || ''), body: text } as SpoolMessage]
    /* a click made while this was on its way still waits */
    keep((d) => ({ ...d, failed: false, picks: Object.fromEntries(Object.entries(d.picks).filter(([k, p]) => sent[Number(k)] !== p)) }), who, id)
  } catch {
    state.value = 'failed'
    keep((d) => ({ ...d, failed: true }), who, id)
  } finally {
    sending.value--
    release()
  }
}

/* SPL-1769 (owner 92149f81, 4778f585, e0e4a5ac): an answer must not throw
   the reader around, on the phone or on desktop. The answer reply lands in
   the feed around the form: above it in a newest-first thread (which anchors
   nothing), or as our own row the feed follows to its newest end. Until the
   reply has settled, every frame puts the form where the reader wants it:
   after a radio answer with a question below it, that next question's start
   glides to the top of the pane ("it will scroll till the next question's
   beginning"); after the last question or a checkbox Send, the form stays
   where it was on screen. A touch, wheel or key of the reader's own ends the
   hold at once; so does a form that was off screen (the reader is elsewhere). */
const HOLD_SETTLE_MS = 1200
const HOLD_MAX_MS = 15000
const NEXT_GAP_PX = 8
const GLIDE = 0.25
function holdPlace(qi = -1) {
  const el = formEl.value
  if (!el || typeof window === 'undefined' || !el.isConnected) return () => {}
  const s = scrollerOf(el) as HTMLElement
  const { top, bottom } = el.getBoundingClientRect()
  if (bottom < 0 || top > window.innerHeight) return () => {}
  const next = qi >= 0 ? el.querySelectorAll<HTMLElement>('[data-testid=poll-question]')[qi + 1] : undefined
  const anchor = next || el
  const paneTop = () => (s === document.scrollingElement || s === document.documentElement ? 0 : s.getBoundingClientRect().top)
  const at = next ? () => paneTop() + NEXT_GAP_PX : () => top
  const glide = next && !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ? GLIDE : 1
  let until = performance.now() + HOLD_MAX_MS
  let frame = 0
  const inputs = ['touchstart', 'wheel', 'keydown'] as const
  const stop = () => {
    if (frame) cancelAnimationFrame(frame)
    frame = 0
    for (const ev of inputs) window.removeEventListener(ev, stop, true)
  }
  const tick = () => {
    frame = 0
    if (!el.isConnected || !anchor.isConnected) return stop()
    const shift = anchor.getBoundingClientRect().top - at()
    if (Math.abs(shift) >= 1) s.scrollTop += Math.abs(shift) <= 2 ? shift : Math.round(shift * glide) || Math.sign(shift)
    if (performance.now() < until) frame = requestAnimationFrame(tick)
    else stop()
  }
  for (const ev of inputs) window.addEventListener(ev, stop, { capture: true, passive: true })
  frame = requestAnimationFrame(tick)
  /* the send is done: hold a little longer for the echo and late heights */
  return () => { until = Math.min(until, performance.now() + HOLD_SETTLE_MS) }
}

/* lock-in: one deadline for the whole form, from its first click. Every card
   of the form counts it down; the first one to reach it posts and ends it */
const now = ref(Date.now())
const deadline = computed(() => draft.value?.deadline || 0)
const pending = computed(() => deadline.value > 0)
const left = computed(() => Math.max(0, Math.ceil((deadline.value - now.value) / 1000)))
const canSend = computed(() => Object.keys(draft.value?.picks || {}).length > 0 && !sending.value)
const END_MARGIN_MS = 3000
let armedHere = false
let timer: ReturnType<typeof setInterval> | null = null
function tick() {
  now.value = Date.now()
  if (pending.value && now.value >= deadline.value) lockIn()
}
watch(pending, (on) => {
  if (timer) clearInterval(timer)
  timer = on ? setInterval(tick, 1000) : null
  now.value = Date.now()
}, { immediate: true })
function stopTimer() {
  if (pending.value) keep((d) => ({ ...d, deadline: 0 }))
}
function lockIn() {
  if (!canSend.value) return
  stopTimer()
  void post()
}
function arm() {
  armedHere = true
  if (pending.value) return
  now.value = Date.now()
  /* SPL-9830: picks made near the end go out before it */
  const last = props.form.ends ? Date.parse(props.form.ends) - END_MARGIN_MS : Infinity
  keep((d) => ({ ...d, deadline: Math.min(now.value + lockSeconds(props.form.questions.length) * 1000, last) }))
}
/* a card that leaves the screen with its picks waiting still sends them */
onBeforeUnmount(() => {
  if (armedHere && pending.value) lockIn()
  if (timer) clearInterval(timer)
  if (endTimer) clearTimeout(endTimer)
})

/* a Go button is done once the reader's answer holds its key; a second
   click posts nothing new */
function goDone(qi: number) {
  return (picks.value[qi] || []).length > 0
}
function onGo(qi: number, key: string) {
  if (!goDone(qi)) onPick(qi, key, true)
}

function onPick(qi: number, key: string, on: boolean) {
  const was = picks.value[qi] || []
  const keys = !props.form.multi ? [key] : on ? [...new Set([...was, key])].sort() : was.filter((k) => k !== key)
  keep((d) => ({ ...d, failed: false, picks: { ...d.picks, [qi]: { keys, ...clicked() } }, chats: props.form.multi ? d.chats : without(d.chats, qi) }))
  const next = outgoing.value
  state.value = ''
  if (!locks.value) return void post(qi)
  if (locksWhenComplete(props.form, next)) {
    stopTimer()
    return void post(qi)
  }
  arm()
  /* a draft click posts nothing: the next question still glides up */
  if (!props.form.multi) holdPlace(qi)()
}

/* "Chat about this": the topic opens, the reply box takes the caret with the
   marker and the question quoted. SPL-9247: the click shows picked at once
   and stays so; it posts nothing itself, the reply does. On a radio form it
   takes the place of the question's waiting pick; a checkbox is a box of its
   own, which a second click clears until the reply exists. */
function onChat(qi: number, input?: HTMLInputElement) {
  if (!canAnswer.value) return
  if (input && props.form.multi && !input.checked) {
    keep((d) => ({ ...d, chats: without(d.chats, qi) }))
    input.checked = chatChecked(qi)
    return
  }
  if (input) {
    state.value = ''
    keep((d) => ({ ...d, picks: props.form.multi ? d.picks : without(d.picks, qi), chats: { ...d.chats, [qi]: clicked() } }))
  }
  openReply(qi)
}
/* a radio that is already on fires no change: a click on it opens the reply
   box again (the reader closed it before writing) */
function onChatAgain(qi: number) {
  if (!props.form.multi && canAnswer.value && chatChecked(qi)) openReply(qi)
}
function openReply(qi: number) {
  host?.open?.()
  const text = chatBody(props.form, msgId.value, qi)
  void nextTick(() => window.dispatchEvent(new CustomEvent(COMPOSER_FOCUS_EVENT, { detail: { text } })))
}

const people = useHumanNames()
function whoOf(id: string) {
  return id === me.value ? t('poll.you') : shownPerson(id, '', people.names.value)
}
function picksText(p: Record<number, string[]>) {
  const one = (k: string[] | undefined) => (k && k.length ? k.join(',') : t('poll.none'))
  if (props.form.questions.length === 1) return one(p[1])
  return props.form.questions.map((_, i) => `${i + 1}: ${one(p[i + 1])}`).join(' · ')
}
</script>

<style scoped>
.poll {
  margin: 4px 0;
  padding: 6px 10px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  font-size: 0.875rem;
  max-width: 100%;
  min-width: 0;
}
.poll-q {
  margin: 0;
  padding: 0;
  border: 0;
  min-width: 0;
}
.poll-q + .poll-q { margin-top: 6px; }
.poll-q__text {
  padding: 0;
  margin-bottom: 2px;
  font-weight: 600;
  overflow-wrap: anywhere;
}
.poll-opt {
  display: flex;
  align-items: baseline;
  gap: 6px;
  padding: 2px 0;
  cursor: pointer;
  overflow-wrap: anywhere;
}
.poll-q:disabled .poll-opt { cursor: default; }
/* native controls at text size: not too big (owner f20e1dc1) */
.poll-opt__input {
  flex: none;
  width: 14px;
  height: 14px;
  margin: 0;
  align-self: center;
  accent-color: var(--color-accent);
}
.poll-opt__key {
  flex: none;
  font-weight: 600;
  min-width: 1.2em;
}
.poll-opt__text { min-width: 0; }
.poll-link {
  color: var(--color-accent);
  text-decoration: underline;
  cursor: pointer;
}
.poll-opt--chat { color: var(--color-muted); font-style: italic; }
.poll-ends { margin: 0 0 4px; font-size: 0.75rem; color: var(--color-muted); overflow-wrap: anywhere; }
.poll-ends--over { font-weight: 600; }
.poll-foot {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.poll-foot:has(> :not(:empty)) { margin-top: 4px; }
.poll-send { padding: 2px 10px; font-size: 0.8125rem; }
.poll-lock, .poll-state { font-size: 0.75rem; color: var(--color-muted); }
.poll-state:empty { display: none; }
.poll-answers {
  margin: 4px 0 0;
  display: flex;
  flex-wrap: wrap;
  gap: 2px 10px;
  font-size: 0.75rem;
  color: var(--color-muted);
  overflow-wrap: anywhere;
}
.poll-answers__label { font-weight: 600; }
/* SPL-1654: the Go button is the shared .btn (the omnibox Go's fill, shape
   and icon placement), a step smaller; green with a black play icon (owner
   28af126d). Focus keeps the one global ring. */
.poll-go-row {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 2px;
  margin-top: 2px;
}
.poll-go.btn {
  display: inline-flex;
  align-items: center;
  gap: 0.375rem;
  min-height: 0;
  padding: 0.25rem 0.75rem 0.25rem 0.5rem;
  font-size: 0.8125rem;
  background: var(--color-ok);
  /* owner 28af126d: a BLACK play icon (and text) in every theme */
  color: black;
}
.poll-go.btn[aria-pressed='false']:not(:disabled):hover,
.poll-go.btn[aria-pressed='false']:active { background: var(--color-ok); filter: brightness(1.12); }
/* done: pressed in, with the check mark */
.poll-go.btn[aria-pressed='true'] {
  background: var(--color-ok);
  box-shadow: inset 0 2px 4px rgba(0, 0, 0, 0.4);
  cursor: default;
}
.poll-q:disabled .poll-go.btn { opacity: 0.55; cursor: default; }
.poll-chat-link {
  padding: 0;
  border: 0;
  background: none;
  color: var(--color-muted);
  font-size: 0.75rem;
  font-style: italic;
  text-decoration: underline;
}
/* a finger needs a taller row than a mouse */
@media (pointer: coarse) {
  .poll-opt { padding: 6px 0; }
  .poll-opt__input { width: 18px; height: 18px; }
  .poll-go.btn { min-height: 2rem; }
  .poll-chat-link { padding: 0.25rem 0; }
}
</style>
