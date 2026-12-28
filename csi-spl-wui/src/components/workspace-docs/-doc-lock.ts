/* SPL-9823 (owner HUM-10, t1 82af69da, poll 2b119609: "locked to you"): a
   person locks one of their Qto documents to themselves, and lifts it again.
   The hub's PUT /v1/workspace/doctree/{doc}/lock {restricted, rev}
   (wsdoc_lock.go, spec 125 B8): only a signed-in member with docs.write, for
   themselves, never an agent or an act-as session; a repo doc and a folder's
   page are not offered. The tree's nodes and the document's head say whether
   it is locked (`restricted`, `restricted_to_human`); a hub without the field
   reads as not locked. Pure, so the Node tests import it; the `-` prefix
   keeps Nuxt from registering it. */
import type { PointMenuItem } from '~/components/UiPointMenu.vue'

export type DocLockEntry = 'lock' | 'unlock'

/** who reads the menu: the tree row's kind ('doc', 'folder' for a folder's page), the lock, the reader's rights */
export type DocLockWho = { kind: string, locked: boolean, canWrite: boolean, actingAs: boolean }

/** the entry the menu shows, null where the hub would refuse it */
export function docLockEntry(w: DocLockWho): DocLockEntry | null {
  if (w.kind !== 'doc' || !w.canWrite || w.actingAs) return null
  return w.locked ? 'unlock' : 'lock'
}

/** the entry as a menu item, [] for none */
export function docLockItems(entry: DocLockEntry | null): PointMenuItem[] {
  if (entry === 'lock') return [{ id: 'lock', icon: 'lock', labelKey: 'ws_doctree.lock.lock' }]
  if (entry === 'unlock') return [{ id: 'unlock', icon: 'lock', labelKey: 'ws_doctree.lock.unlock' }]
  return []
}

/** a node or a head says locked: a missing field (an older hub) is not locked */
export function docLocked(x: { restricted?: unknown, restricted_to_human?: unknown } | null | undefined): boolean {
  return x?.restricted === true || (typeof x?.restricted_to_human === 'string' && x.restricted_to_human !== '')
}

/* the hub's refusals in plain words; anything else is the generic one */
const REFUSED: Record<string, string> = {
  restricted_needs_human: 'ws_doctree.lock.err_human',
  repo_docs_unlockable: 'ws_doctree.lock.err_repo',
  not_found: 'ws_doctree.lock.err_gone',
  stale_rev: 'ws_doctree.lock.err_stale',
}

/** the text key for a failed lock call */
export function docLockError(e: unknown): string {
  const x = (e ?? {}) as { status?: number, code?: string }
  if (x.code && REFUSED[x.code]) return REFUSED[x.code]
  if (x.status === 404) return REFUSED.not_found
  if (x.status === 403) return 'ws_doctree.lock.err_forbidden'
  return 'ws_doctree.lock.err_failed'
}

export type DocLockCalls = {
  head: (doc: string) => Promise<{ rev: number }>
  lock: (doc: string, rev: number, restricted: boolean) => Promise<{ rev: number }>
}

/** lock (true) or lift (false) under the head's fresh rev; a 412 reads the rev again and tries once more */
export async function setDocLock(c: DocLockCalls, doc: string, restricted: boolean): Promise<{ rev: number } | { error: string }> {
  try {
    for (let tries = 0; ; tries++) {
      const { rev } = await c.head(doc)
      try {
        return await c.lock(doc, rev, restricted)
      } catch (e) {
        if ((e as { status?: number }).status !== 412 || tries > 0) throw e
      }
    }
  } catch (e) {
    return { error: docLockError(e) }
  }
}
