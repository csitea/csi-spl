<!-- Copy of csi-spl-wui/src/components/LocaleCombobox.vue, cut to the app's languages (spec 213 D3). -->
<template>
  <!-- Its own div: Headless UI's root does not take the scoped style. -->
  <div class="picker">
    <Combobox v-slot="{ open }" as="div" :model-value="selected" by="code" @update:model-value="pick">
      <ComboboxLabel class="picker__label">{{ label }}</ComboboxLabel>
      <div class="picker__control">
        <ComboboxInput
          class="picker__input" :display-value="show" autocomplete="off"
          @change="query = typedQuery($event.target.value, show(selected))" @focus="onFocus" @mouseup="onMouseUp"
        />
        <ComboboxButton class="picker__button" :aria-label="`${label}: ${open ? 'close' : 'open'} the list`">▾</ComboboxButton>
      </div>
      <ComboboxOptions class="picker__options">
        <li v-if="!found.length" class="picker__option" role="status">No match</li>
        <ComboboxOption v-for="l in found" :key="l.code" v-slot="{ active, selected: on }" as="template" :value="l">
          <li class="picker__option" :class="{ 'picker__option--active': active, 'picker__option--on': on }" :lang="l.code">
            <span aria-hidden="true">{{ l.flag }}</span> {{ l.name }}
          </li>
        </ComboboxOption>
      </ComboboxOptions>
    </Combobox>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { Combobox, ComboboxButton, ComboboxInput, ComboboxLabel, ComboboxOption, ComboboxOptions } from '@headlessui/vue'
import { LANGUAGES, type Code, type Language } from './languages'
import { findLanguages, typedQuery } from './languageSearch'

defineProps<{ label: string }>()
const code = defineModel<Code>({ required: true })
const query = ref('')
const selected = computed(() => LANGUAGES.find(l => l.code === code.value)!)
const found = computed(() => findLanguages(query.value))
const show = (l: unknown) => (l ? `${(l as Language).flag} ${(l as Language).name}` : '')

function pick(l: Language | null) {
  query.value = ''
  if (l) code.value = l.code
}

// Focus selects the current name, so typing replaces it; the click's mouseup would undo that.
let keepSelection = false
function onFocus(e: FocusEvent) {
  query.value = ''
  ;(e.target as HTMLInputElement).select()
  keepSelection = true
}
function onMouseUp(e: MouseEvent) {
  if (keepSelection) e.preventDefault()
  keepSelection = false
}
</script>

<style scoped>
.picker { position: relative; flex: 1 1 0; min-width: 0; }
.picker__label { font-size: 0.875rem; }
.picker__control { display: flex; border: 1px solid GrayText; border-radius: 6px; }
.picker__control:focus-within { outline: 2px solid Highlight; }
.picker__input { flex: 1; min-width: 0; min-height: 44px; padding: 0 0 0 8px; border: 0; outline: 0; background: none; color: inherit; font: inherit; }
.picker__button { min-width: 32px; border: 0; background: none; color: inherit; }
.picker__options { position: absolute; z-index: 1; inset-inline: 0; margin: 4px 0; padding: 0; list-style: none; border: 1px solid GrayText; background: Canvas; }
.picker__option { padding: 10px 8px; cursor: pointer; }
.picker__option--active { background: Highlight; color: HighlightText; }
.picker__option--on { font-weight: 600; }
</style>
