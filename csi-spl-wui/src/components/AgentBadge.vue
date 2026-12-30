<template>
  <span class="msg-author" :title="title"><template v-if="!split">{{ label }}</template><template v-else><span class="msg-author__id">{{ parts.id }}</span><span v-if="parts.at" class="msg-author__box">{{ parts.at }}</span></template></span>
</template>

<script setup lang="ts">
import { displayName } from '~/utils/channel-feed.mjs'
import { useHumanNames } from '~/composables/useHumanNames'

const props = defineProps<{
  id: string
  box?: string
  /* spec 086, a phone's card: the id and its "@box" as two spans, so the box
     can be cut alone. Elsewhere one text run, painted as it always was */
  split?: boolean
}>()
const { t } = useI18n({ useScope: 'global' })
/* A human's chosen display name; the member id stays in the tooltip. */
const people = useHumanNames()
const label = computed(() => (props.id ? people.label(props.id, props.box) : t('feed.unknown_author')))
/* a chosen name, or an id with no box, is the first part alone */
const parts = computed(() => (props.id && props.box && label.value === displayName(props.id, props.box)
  ? { id: props.id, at: `@${props.box}` }
  : { id: label.value, at: '' }))
const title = computed(() => {
  if (!props.id) return label.value
  const id = displayName(props.id, props.box)
  return label.value === id ? id : `${label.value} (${id})`
})
</script>
