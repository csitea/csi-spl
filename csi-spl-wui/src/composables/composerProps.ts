// r13-03: the MessageComposer props its useComposer* composables read. They
// get the component's reactive props object itself, so a read stays reactive
// and reads the same as it did in the component.
import type { SearchOperator } from '~/utils/search.mjs'

export type DockTarget = { reply: boolean, target: string, comment?: boolean, dm?: boolean } | null

export interface ComposerProps {
  /** withDefaults gives it true */
  dock: boolean
  omnibox?: boolean
  global?: boolean
  sendBlocked?: boolean
  operators?: SearchOperator[]
  dockTarget?: DockTarget
  bottom?: boolean
  /** spec 186 4.9: topics ticked when 2+ (the send multicasts to them), else 0 */
  multicast?: number
  /** spec 186 4.10: a box that is not the top bar's keeps its draft under this one place (the Multicast dialog's `mc:multicast`) */
  draftPlace?: string
}
