import type { Ref } from 'vue'
import { heldIssueDraft, takeIssueDraft } from '~/utils/issue-draft-handoff'
import type { IssueDraft } from '~/composables/useIssuePicker'

/**
 * SPL-8212: the Issues page opens the new-issue form with the draft
 * "Turn into an issue" held (utils/issue-draft-handoff.ts): its title, its
 * description (the message, its source), its attributes (the message's link,
 * SPL-9355) and the topic as its discussion. It opens once the list has loaded, so the draft gets
 * the page's default epic as a new issue does.
 */
export function useIssueDraftEntry(o: { loading: Ref<boolean>, draft: IssueDraft, start: () => void }) {
  function open() {
    if (!heldIssueDraft.value || o.loading.value) return
    const s = takeIssueDraft()
    if (!s) return
    o.start()
    o.draft.title = s.title
    o.draft.description = s.description
    Object.assign(o.draft.attrs, s.attrs)
    if (s.discussions.length) o.draft.discussions = s.discussions.slice()
  }
  watch([heldIssueDraft, o.loading], open, { immediate: true })
}
