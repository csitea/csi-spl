<!-- The open issue's comments, in the order given (SPL-9244). The page has
     one above and one below the comment box and draws one of them. Both stay
     mounted: with a v-if on each, Vue moves the box between them, which blurs it
     and so posts a half-typed comment. -->
<template>
  <template v-if="drawn">
    <p v-if="!rows.length" class="muted" data-test="issues-comment-empty">{{ t('issues.comment_empty') }}</p>
    <!-- SPL-982 (owner, topic 8296eeec): a comment is a message card like every
         other one: the same header, the emoji 5px after the time, reactions,
         the row menu, and the thread's titles / 5 rows / full clip -->
    <!-- spec 212 5.2 (SPL-9441): a message elsewhere that names this
         issue's key is a read-only comment; its pill opens its topic -->
    <!-- SPL-10430 (owner, t1 ca30bb92): the comments hidden on this device
         fold into the topic view's thicker line. keydown.enter.stop: on a
         phone the page's own Enter would take the key. -->
    <template v-for="{ key, hidden, msg: c } in items" :key="key">
      <HiddenCardsLine v-if="hidden" :ids="hidden" @keydown.enter.stop @click="hiddenCards.show(hidden)" />
      <template v-else-if="c">
        <IssueCommentSource v-if="c.mirrored" :msg="c" />
        <MessageCard
          class="issues-comment"
          data-test="issues-comment"
          :data-mirrored="c.mirrored ? '1' : undefined"
          :data-clip-mode="clipMode"
          :msg="c"
          :clip-mode="clipMode"
          :editable="!c.mirrored && canEdit(c)"
          :mirrored="Boolean(c.mirrored)"
          :in-issue="inIssue"
          @edited="emit('edited', $event)"
          @deleted="emit('deleted', $event)"
          @reacted="emit('reacted', $event)"
        />
      </template>
    </template>
  </template>
</template>

<script setup lang="ts">
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'
import type { CardClipMode } from '~/composables/useCardClip'
import type { Note } from '~/composables/useIssueComments'
import type { Issue } from '~/utils/issues.mjs'
import { useHiddenCards } from '~/composables/useHiddenCards'
import { useSessionStore } from '~/stores/session'
import { collapseHiddenRuns, issueMark } from '~/utils/hidden-cards.mjs'

const props = defineProps<{ issue: Issue | null, drawn: boolean, rows: Note[], clipMode: CardClipMode, canEdit: (m: SpoolMessage) => boolean }>()
const emit = defineEmits<{ edited: [row: SpoolMessage], deleted: [row: SpoolMessage], reacted: [update: ReactionUpdate] }>()
const { t } = useI18n({ useScope: 'global' })

const session = useSessionStore()
const hiddenCards = useHiddenCards()
type Item = { key: string, msg?: Note, hidden?: string[] }
const items = computed(() => collapseHiddenRuns<Item>(props.rows.map((c) => ({ key: c.msg_id, msg: c })), hiddenCards.isHidden) as Item[])
/* the issue's archive ends the hides made in it, whichever name the app hears it by */
const inIssue = computed(() => (props.issue ? [props.issue.task_id, issueMark(session.claims?.t, props.issue.key)] : []))
/* a hide or a show by key leaves the focus on what took the place of the line or the card */
let from = ''
watch(hiddenCards.ids, () => {
  const el = document.activeElement?.closest<HTMLElement>('#issues-comment-flow [data-msg-id], #issues-comment-flow [data-hidden-ids]')
  from = props.drawn ? el?.dataset.msgId || el?.dataset.hiddenIds?.split(' ')[0] || '' : ''
}, { flush: 'pre' })
watch(hiddenCards.ids, () => {
  if (!from) return
  document.querySelector<HTMLElement>(`#issues-comment-flow [data-msg-id="${CSS.escape(from)}"], #issues-comment-flow [data-hidden-ids~="${CSS.escape(from)}"]`)?.focus({ preventScroll: true })
}, { flush: 'post' })
</script>

<style scoped>
/* SPL-963: titles = one line, 5 rows = at most 5 lines, full = all of it */
.issues-comment { min-width: 0; }
</style>
