<!-- "Page size" (Settings -> Behaviour, SPL-6933; owner t1 07de163f msg
     31c9bdc6: "the default should be 30 ... , but options should be any
     number between 1 and 999"): the rows a paged list shows first and adds on
     each Load more. The hub keeps it per workspace (PUT
     /api/v1/auth/preferences page_size, rdb 0078) and answers it as the
     `page_size` session claim; never picked = 30. Optimistic like the other
     Behaviour controls: the claim takes the new number as it is saved (on
     change: Enter or leaving the field) and goes back, with a status line,
     when the hub refuses. A number outside 1..999 is never sent. -->
<template>
  <div v-if="signedIn" class="ps-setting" data-test="page-size-setting">
    <label class="ps-setting__row">
      <span class="ps-setting__label">{{ t('settings.page_size.label') }}</span>
      <input
        type="number"
        inputmode="numeric"
        class="ps-setting__input"
        data-test="page-size-input"
        :min="PAGE_SIZE_MIN"
        :max="PAGE_SIZE_MAX"
        step="1"
        :value="size"
        :disabled="saving"
        :aria-describedby="hintId"
        @change="pick(($event.target as HTMLInputElement).value, $event.target as HTMLInputElement)"
      />
    </label>
    <p :id="hintId" class="muted ps-setting__hint">{{ t('settings.page_size.hint', { min: PAGE_SIZE_MIN, max: PAGE_SIZE_MAX, def: PAGE_SIZE_DEFAULT }) }}</p>
    <p v-if="status" class="ps-setting__status" role="status" aria-live="polite" data-test="page-size-status">{{ status }}</p>
  </div>
</template>

<script setup lang="ts">
import { useSessionStore } from '~/stores/session'
import { useAuthClient } from '~/composables/useAuthClient'
import { useSettingSave } from '~/composables/useSettingSave'
import { PAGE_SIZE_DEFAULT, PAGE_SIZE_MAX, PAGE_SIZE_MIN, pageSizeInput, pageSizeOf } from '~/utils/page-size.mjs'

const { t } = useI18n({ useScope: 'global' })
const session = useSessionStore()
const auth = useAuthClient()

const hintId = useId()
const signedIn = computed(() => session.state === 'in')
const size = computed(() => pageSizeOf(session.claims?.page_size))
const { saving, status, run } = useSettingSave()

/* the field's text: a whole number 1..999 is saved (the claim first, put back
   on a refusal); anything else puts the field back and says the range */
async function pick(text: string, el: HTMLInputElement) {
  const next = pageSizeInput(text)
  if (next === null) {
    el.value = String(size.value)
    status.value = t('settings.page_size.invalid', { min: PAGE_SIZE_MIN, max: PAGE_SIZE_MAX })
    return
  }
  if (next === size.value) return
  const prev = session.claims?.page_size ?? null
  await run(async () => {
    session.setPageSize(next)
    let res: { ok: boolean }
    try {
      res = await auth.savePageSize(next)
    } catch {
      res = { ok: false }
    }
    if (!res.ok) session.setPageSize(prev)
    return { ok: res.ok, out: res }
  })
}

onMounted(() => { if (session.state === 'loading') void session.probe() })
</script>

<style scoped>
.ps-setting {
  display: grid;
  gap: 4px;
  min-width: 0;
  max-width: 100%;
}
.ps-setting__row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  min-height: var(--tap, 44px);
}
.ps-setting__label {
  font-weight: 600;
}
.ps-setting__input {
  width: 6rem;
  min-height: var(--tap, 44px);
}
.ps-setting__hint,
.ps-setting__status {
  margin: 0;
  overflow-wrap: anywhere;
}
.ps-setting__status {
  color: var(--color-error);
}
</style>
