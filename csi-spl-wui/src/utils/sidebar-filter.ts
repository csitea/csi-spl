// SPL-10439: the filter field above the left panel's Channels and Direct
// messages lists. A row stays while its name holds the typed text, whatever
// the case or the accents.
import { foldText } from '~/utils/localeSearch'

/** The field shows for a list of more than 10 rows, and while it still holds a text (the list may shrink under it). */
export function filterOffered(total: number, query: string): boolean {
  return total > 10 || query !== ''
}

/** `name` holds the typed text; an empty or blank text holds everywhere. */
export function nameHolds(name: string, query: string): boolean {
  return foldText(name).includes(foldText(query))
}

/** The rows, in their order, whose name holds the typed text. */
export function rowsHolding<T>(rows: readonly T[], query: string, nameOf: (row: T) => string): Set<T> {
  return new Set(rows.filter((row) => nameHolds(nameOf(row), query)))
}
