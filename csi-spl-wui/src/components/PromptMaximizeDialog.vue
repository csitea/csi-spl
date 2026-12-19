<!-- Spec 182 v0.19 (SPL-8580; HUM-10, t1 2ad75968 msg e7f786fc): the whole
     prompt of a loop or a scheduled task as a formatted doc, read-only, in a
     dialog of 90% of the screen both ways (UiDialog xl) that scrolls. Esc,
     the X or the backdrop leaves it and focus goes back to the maximize
     button. Opened over the Discussion loops or the Scheduled tasks dialog,
     it is the topmost backdrop, so Esc closes it alone. Mounted by
     PromptMarkdown's v-if (a lazy chunk), so nothing of it loads before the
     click. -->
<template>
  <UiDialog :open="true" :title="title" size="xl" @update:open="(o: boolean) => { if (!o) emit('close') }">
    <article class="prompt-max" data-testid="prompt-max" :data-rendered="rendered ? 'true' : 'false'">
      <MarkdownBlock :text="text" bare @rendered="rendered = $event" />
      <p v-if="!rendered" class="prompt-max__src" dir="auto">{{ text }}</p>
    </article>
  </UiDialog>
</template>

<script setup lang="ts">
defineProps<{ text: string, title: string }>()
const emit = defineEmits<{ close: [] }>()
const rendered = ref(false)
</script>

<style scoped>
/* a doc to read: a comfortable line length, centred in the wide panel */
.prompt-max { max-width: 52rem; margin: 0 auto; padding: 16px 24px 32px; min-width: 0; line-height: 1.55; }
.prompt-max__src { margin: 0; white-space: pre-wrap; overflow-wrap: anywhere; }
.prompt-max :deep(.md-block h1) { font-size: 1.6em; }
.prompt-max :deep(.md-block h2) { font-size: 1.35em; margin-top: 1em; }
.prompt-max :deep(.md-block h3) { font-size: 1.15em; margin-top: 0.8em; }
</style>
