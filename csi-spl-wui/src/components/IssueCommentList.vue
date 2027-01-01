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
    <template v-for="c in rows" :key="c.msg_id">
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
        @edited="emit('edited', $event)"
        @deleted="emit('deleted', $event)"
        @reacted="emit('reacted', $event)"
      />
    </template>
  </template>
</template>

<script setup lang="ts">
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'
import type { CardClipMode } from '~/composables/useCardClip'
import type { Note } from '~/composables/useIssueComments'

defineProps<{ drawn: boolean, rows: Note[], clipMode: CardClipMode, canEdit: (m: SpoolMessage) => boolean }>()
const emit = defineEmits<{ edited: [row: SpoolMessage], deleted: [row: SpoolMessage], reacted: [update: ReactionUpdate] }>()
const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
/* SPL-963: titles = one line, 5 rows = at most 5 lines, full = all of it */
.issues-comment { min-width: 0; }
</style>
