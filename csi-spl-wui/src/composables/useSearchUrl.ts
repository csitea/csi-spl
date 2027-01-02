/**
 * SPL-9203: the open search and the address, kept as one fact (the
 * rules are in utils/search-url.ts). The shell (layouts/default.vue) loads it
 * with the first search, opened or named by the address: it is not in the
 * first paint (027 budget).
 * The panel's query and sort are written with `replace`, so refining a search
 * adds no history entry; closing the panel takes them out; an address that
 * names a search (a copied link, a reload, Back) opens the panel on it.
 */
import type { RouteLocationNormalized, Router } from 'vue-router'
import { useSearchStore } from '~/stores/search'
import { useSessionStore } from '~/stores/session'
import { sameQuery } from '~/utils/topic-open.mjs'
import { isSignedOutVisitor } from '~/utils/shell-bootstrap.mjs'
import { pageOwnsQ, queryWithSearch, searchOfQuery, searchUrlStep } from '~/utils/search-url'

/* the last write, for a caller that navigates right after it closed the
   panel: its push would cancel a replace still under way */
let writing: Promise<unknown> = Promise.resolve()
/* that write while it is still under way, else null */
let underWay: Promise<unknown> | null = null

/** Settles once the address has followed the panel. */
export function searchUrlWritten(): Promise<unknown> {
  return writing
}

/** Starts it; returns the stop. Called after setup, so the router and the mock flag come from the shell. */
export function installSearchUrl({ router, mock }: { router: Router, mock: boolean }): () => void {
  const search = useSearchStore()
  const session = useSessionStore()
  const now = () => ({ q: search.q, sort: search.sort })

  function write() {
    const cur = router.currentRoute.value
    /* /search is leaving for home with its search (pages/search.vue): a write would cancel that */
    if (search.asideFrom || /\/search\/?$/.test(cur.path) || pageOwnsQ(cur.path, cur.query)) return
    /* Back / Forward under way: the address is already the entry popped to,
       and a replace here would cancel it; the navigation's end writes */
    if (router.resolve(router.options.history.location).fullPath !== cur.fullPath) return
    const query = queryWithSearch(cur.query, search.panelOpen ? now() : null)
    /* SPL-10399: the address is right already, but an older write still under
       way would land after this and change it: Enter right after a preview
       closed the panel, the late ?q= opened it again. A replace to the same
       address cancels that write. */
    if (sameQuery(query, cur.query) && !underWay) return
    /* safe: a navigation that throws leaves the address as it was, and the next change of the search writes again */
    const mine = writing = underWay = router.replace({ query, hash: cur.hash }).catch(() => {})
    void mine.then(() => { if (underWay === mine) underWay = null })
  }

  function follow(to: RouteLocationNormalized, from: RouteLocationNormalized | null, pop: boolean) {
    if (pageOwnsQ(to.path, to.query)) return
    const ask = searchOfQuery(to.query)
    const step = searchUrlStep({
      open: search.panelOpen, aside: Boolean(search.asideFrom), pop, now: now(),
      from: from && !pageOwnsQ(from.path, from.query) ? searchOfQuery(from.query) : null, to: ask,
    })
    if (step === 'write') return write()
    /* a visitor's search answers 401: the page's own sign-in comes first */
    if (step === 'open' && ask && !isSignedOutVisitor(session.state, mock)) search.openPanel(ask.q, ask.sort)
  }

  /* sync: the write starts before anything the caller does next, so a
     navigation that follows supersedes it and is never cancelled by it */
  const offPanel = watch(() => [search.panelOpen, search.q, search.sort] as const, ([open], [was]) => {
    if (open || was) write()
  }, { flush: 'sync' })

  let popped = false
  const offPop = router.options.history.listen(() => { popped = true })
  const offNav = router.afterEach((to, from, failure) => {
    const pop = popped
    popped = false
    if (!failure) follow(to, from, pop)
  })
  follow(router.currentRoute.value, null, false)
  return () => { offPanel(); offPop(); offNav() }
}
