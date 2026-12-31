<!-- Spec 202 section 4.1 (SPL-7156): the languages one can read the open
     document in, its source's first, then each translation in a language the
     workspace has turned on. Every entry is a link to the same document under
     that language's prefix, so choosing one changes the page's language too.
     Nothing is drawn while the source is the only one. -->
<template>
  <div v-if="others.length" ref="root" class="wsdoc-langs" data-test="ws-doc-langs" @keydown.esc.stop="close" @focusout="onFocusOut">
    <button
      ref="btn"
      type="button"
      class="wsdoc-langs__btn"
      data-test="ws-doc-langs-btn"
      aria-controls="ws-doc-langs-list"
      :aria-expanded="open ? 'true' : 'false'"
      :aria-label="t('nav.lang_label') + ': ' + nameOf(lang)"
      :title="t('nav.lang_label')"
      @click="toggle"
    >{{ lang }}</button>
    <ul v-show="open" id="ws-doc-langs-list" class="wsdoc-langs__list" data-test="ws-doc-langs-list" :aria-label="t('nav.lang_label')">
      <li v-for="code in shown" :key="code">
        <NuxtLink :to="linkTo(code)" class="wsdoc-langs__link" :lang="code" :hreflang="code" :aria-current="code === lang ? 'true' : undefined" @click="choose(code)">{{ nameOf(code) }}</NuxtLink>
      </li>
    </ul>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useLocaleSwitch } from '~/composables/useLocaleSwitch'
import { localeTargetPath } from '~/utils/localeTargetPath.mjs'
import type { DocTranslation, DocTreeClient } from './-doctree-api'

/* lang: the language on screen; translated: that is a translation, so the source's own is still to be asked */
const props = defineProps<{ client: DocTreeClient, source: string, lang: string, translated: boolean, translations: DocTranslation[] }>()
const { t, locales } = useI18n({ useScope: 'global' })
const { persist } = useLocaleSwitch()
const route = useRoute()
const defaultLocale = String(useRuntimeConfig().public.defaultLocale || '')

const names = computed(() => new Map((locales.value as { code: string, name?: string }[]).map((l) => [l.code, l.name ?? l.code])))
const nameOf = (code: string) => names.value.get(code) ?? code
const sourceLang = ref(props.translated ? '' : props.lang)
const others = computed(() => props.translations.filter((x) => x.on && x.lang !== sourceLang.value && names.value.has(x.lang)).map((x) => x.lang))
const shown = computed(() => (sourceLang.value ? [sourceLang.value, ...others.value] : others.value))
onMounted(async () => {
  if (props.translated) sourceLang.value = await props.client.head(props.source).then((h) => h.lang ?? '', () => '')
})

const root = ref<HTMLElement | null>(null)
const btn = ref<HTMLButtonElement | null>(null)
const open = ref(false)
/* the section in the address: a contents link writes it past the router (useDocLanding goTo), so it is read as the menu opens */
const hash = ref('')
function toggle() {
  hash.value = location.hash
  open.value = !open.value
}
const linkTo = (code: string) => ({
  path: localeTargetPath(route.path, code, [...names.value.keys()], defaultLocale), query: { ...route.query, doc: props.source }, hash: hash.value,
})
function choose(code: string) {
  persist(code)
  open.value = false
}
function close() {
  if (!open.value) return
  open.value = false
  btn.value?.focus()
}
function onFocusOut(e: FocusEvent) {
  if (e.relatedTarget instanceof Node && !root.value?.contains(e.relatedTarget)) open.value = false
}
function onPress(e: PointerEvent) {
  if (e.target instanceof Node && !root.value?.contains(e.target)) open.value = false
}
onMounted(() => document.addEventListener('pointerdown', onPress))
onBeforeUnmount(() => document.removeEventListener('pointerdown', onPress))
</script>

<style scoped>
.wsdoc-langs { position: relative; display: flex; flex: 0 0 auto; }
/* WorkspaceDocFileMenu's button, with the language's code as its icon */
.wsdoc-langs__btn {
  box-sizing: border-box;
  width: var(--tap);
  height: var(--tap);
  padding: 0;
  margin: 0;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
  font-weight: 600;
  line-height: 1;
  text-transform: uppercase;
  cursor: pointer;
}
.wsdoc-langs__btn:hover { background: var(--color-surface-hover); border-color: var(--color-border); }
.wsdoc-langs__list {
  position: absolute;
  top: 100%;
  inset-inline-end: 0;
  z-index: 20;
  min-width: 10rem;
  max-height: 60vh;
  overflow-y: auto;
  margin: 0;
  padding: 4px;
  list-style: none;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-surface);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.2);
}
.wsdoc-langs__link {
  display: flex;
  align-items: center;
  min-height: var(--tap);
  padding: 0 12px;
  border-radius: var(--radius-sm);
  color: var(--color-fg);
  text-decoration: none;
}
.wsdoc-langs__link:hover { background: var(--color-surface-hover); }
.wsdoc-langs__link[aria-current] { font-weight: 700; }
.wsdoc-langs__link[aria-current]::after { content: '✓'; margin-inline-start: auto; padding-inline-start: 12px; }
</style>
