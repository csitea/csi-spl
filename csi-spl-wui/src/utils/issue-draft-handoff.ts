import { shallowRef } from 'vue'
import type { IssueAttrs } from '~/utils/issue-attrs'

/**
 * SPL-8212: "Turn into an issue" on a message holds the prefilled new-issue
 * draft here and opens /issues (utils/msg-ai-actions.mjs aiIssueDraftRoute);
 * the Issues page takes it once and opens its new-issue form with it
 * (composables/useIssueDraftEntry.ts), also when the pick is made on /issues
 * itself. Nothing is created until the member presses Create. In memory for
 * that one move only: no query names it, so the Issues list's own address
 * (useIssueListUrl) is left alone, and a reload opens nothing.
 */
export type IssueDraftSeed = { title: string, description: string, discussions: string[], attrs?: Partial<IssueAttrs> }

export const heldIssueDraft = shallowRef<IssueDraftSeed | null>(null)

export function holdIssueDraft(seed: IssueDraftSeed) {
  heldIssueDraft.value = { title: seed.title, description: seed.description, discussions: seed.discussions.slice(), attrs: { ...seed.attrs } }
}

/** the held draft, once; null when there is none */
export function takeIssueDraft(): IssueDraftSeed | null {
  const seed = heldIssueDraft.value
  heldIssueDraft.value = null
  return seed
}
