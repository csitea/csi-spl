<!-- SPL-9355 (spec 135 section 14, owner HUM-10, t1 3bd6710e msg 6b5d6f36): the
     open issue's 11 fields, the five required attributes and the six Definition
     of Done items, read only, under the description. An unset one says so. A
     value is markdown, like the description. Not on an epic or a feature. -->
<template>
  <dl class="issue-fields" data-test="issues-fields">
    <div v-for="r in rows" :key="r.field" class="issue-fields__row" :data-field="r.field">
      <dt>{{ t(`issues.field_${r.field}`) }}</dt>
      <dd v-if="r.text" dir="auto"><MessageBody :body="r.text" markdown no-previews /></dd>
      <dd v-else class="is-unset">{{ t('issues.field_unset') }}</dd>
    </div>
  </dl>
</template>

<script setup lang="ts">
import { ISSUE_FIELDS, issueFieldText, type Issue } from '~/utils/issues.mjs'

const props = defineProps<{ issue: Issue }>()
const { t } = useI18n({ useScope: 'global' })
const rows = computed(() => ISSUE_FIELDS.map((field) => ({ field, text: issueFieldText(props.issue[field]) })))
</script>

<style scoped>
.issue-fields { display: flex; flex-direction: column; gap: 6px; margin: 0; min-width: 0; }
/* a value that needs the width takes a line of its own; "to be defined" stays beside its name */
.issue-fields__row { display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 10px; min-width: 0; }
.issue-fields dt { flex: 0 1 10rem; font-size: 0.8125rem; color: var(--color-muted); }
.issue-fields dd { flex: 1 1 16rem; min-width: 0; margin: 0; overflow-wrap: anywhere; }
.issue-fields .is-unset { flex-basis: 6rem; font-size: 0.8125rem; color: var(--color-muted); }
</style>
