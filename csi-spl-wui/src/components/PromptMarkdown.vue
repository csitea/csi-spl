<!-- Spec 182 v0.19 (SPL-8580; HUM-10, t1 2ad75968 msg e7f786fc and t1
     4111ef05 msg 49e29593): a loop's or a scheduled task's prompt read as a
     formatted doc. The ONE view the Discussion loops and the Scheduled tasks
     dialogs share. MarkdownBlock (bare) renders the prompt from its
     allow-listed tree, never v-html; until its lazy engine answers the plain
     text shows. The maximize button opens the whole prompt, read-only, in a
     near full-screen overlay (PromptMaximizeDialog, a lazy chunk loaded on
     the click). `clamp` caps the height (a list row: the overlay reads the
     rest); `view: false` is the button alone (a form's label row, where the
     textarea stays the editor); `button: false` is the view alone. Its
     strings wait in the second catalogue (ON_DEMAND_COMPONENTS, idle). -->
<template>
  <div class="prompt-md" :class="{ 'prompt-md--clamp': clamp, 'prompt-md--bare': !view }">
    <button
      v-if="button"
      type="button"
      class="icon-btn prompt-md__max"
      :data-testid="(testid || 'prompt-md') + '-maximize'"
      :disabled="!text.trim()"
      :aria-label="t('prompt_md.maximize')"
      :title="t('prompt_md.maximize')"
      @click.stop="open = true"
    >
      <UiIcon name="maximize" :size="16" />
    </button>
    <div v-if="view" class="prompt-md__body" :data-testid="testid || 'prompt-md'" :data-rendered="rendered ? 'true' : 'false'">
      <MarkdownBlock :text="text" bare @rendered="rendered = $event" />
      <p v-if="!rendered" class="prompt-md__src" dir="auto">{{ text }}</p>
    </div>
    <LazyPromptMaximizeDialog v-if="open" :text="text" :title="title || t('prompt_md.title')" @close="open = false" />
  </div>
</template>

<script setup lang="ts">
withDefaults(defineProps<{
  text: string
  /** the overlay's title (the loop's trigger, the task's name); else "Prompt" */
  title?: string
  clamp?: boolean
  view?: boolean
  button?: boolean
  /** the body's data-testid; the button's is it plus -maximize */
  testid?: string
}>(), { title: '', clamp: false, view: true, button: true, testid: '' })
const { t } = useI18n({ useScope: 'global' })
const open = ref(false)
const rendered = ref(false)
</script>

<style scoped>
.prompt-md { position: relative; min-width: 0; }
.prompt-md--bare { display: inline-flex; }
.prompt-md__max { flex: 0 0 auto; }
.prompt-md__max:disabled { opacity: 0.4; cursor: default; }
/* the view: the button sits in its top corner, the text flows round it */
.prompt-md:not(.prompt-md--bare) > .prompt-md__max { float: inline-end; margin: 0 0 4px 8px; }
.prompt-md__body { min-width: 0; overflow-wrap: anywhere; }
.prompt-md__src { margin: 0; white-space: pre-wrap; }
/* a list row: about ten lines, then it scrolls; maximize reads it whole */
.prompt-md--clamp .prompt-md__body { max-height: 12em; overflow-y: auto; }
/* a phone: the button is a 44 px tap target, as every row action (SPL-7622) */
@media (max-width: 600px) {
  .prompt-md__max { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
}
</style>
