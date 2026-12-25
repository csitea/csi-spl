/**
 * A tab opened before a deploy asks for /_nuxt/<hash>.js files the new build
 * no longer has: "Failed to fetch dynamically imported module" (seen in the
 * owner's event log, 2026-09-26). The only cure is the new build, so the page
 * reloads - ONCE per window: a second failure within RELOAD_GUARD_MS means the
 * reload did not help (an outage, not a stale tab) and we must not loop.
 */
export const RELOAD_GUARD_MS = 10_000

/** True when this looks like a missing build chunk. */
export function isChunkLoadError(err: unknown): boolean {
  const e = err as { message?: string, reason?: { message?: string } } | null | undefined
  const msg = String((e && (e.message || e.reason?.message)) || err || '')
  return /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module|Loading chunk [\w-]+ failed|ChunkLoadError/i.test(msg)
}

/** Reload now? `last` is the epoch ms of the previous chunk reload, or 0. */
export function shouldReload(last: number, now = Date.now()): boolean {
  const l = Number(last) || 0
  return !(l > 0 && now - l >= 0 && now - l < RELOAD_GUARD_MS)
}

/**
 * chunk-reload's decision for THIS page load, read by the error journal's
 * chunk note (SPL-4525): a chunk failure is an app update only when
 * chunk-reload reloads for it. True once the plugin has reloaded; before that,
 * what the plugin would decide now from the state it read at page load. Never
 * from the stored key read later: the reload itself writes it, and would turn
 * its own failure into an error. A reload starts a new module instance.
 */
const page = { reloaded: false, wouldReload: (): boolean => false }

/** The plugin, at setup: how it would decide a chunk failure now. */
export function armChunkReloadDecision(wouldReload: () => boolean): void {
  page.reloaded = false
  page.wouldReload = wouldReload
}

/** The plugin, right before it reloads. */
export function markChunkReloaded(): void {
  page.reloaded = true
}

/** Does chunk-reload reload this page load for a chunk failure now? */
export function chunkReloadsThisLoad(): boolean {
  return page.reloaded || page.wouldReload()
}

/**
 * The vite:preloadError listener. Vite's preload helper reads preventDefault()
 * as "this import is handled": `baseModule().catch(handle)` then RESOLVES to
 * undefined, and every `import(x).then((m) => m.fn())` becomes a TypeError
 * page error ("reading 'useMobileStack'", "Cannot destructure property
 * 'bindShipperToJournal' of 'undefined'") instead of a chunk failure. So only
 * a CSS preload failure is cancelled, because the module itself still loads
 * (Nuxt does the same). A JS failure lets the import REJECT: the caller's
 * catch takes it, or onUnhandledChunkError below does. Either way the page
 * reloads once.
 */
export function onPreloadError(ev: Event & { payload?: unknown }, reload: () => void): void {
  const msg = String((ev?.payload as { message?: string } | undefined)?.message || '')
  if (/Unable to preload CSS/.test(msg)) ev.preventDefault()
  reloadUnlessQuiet(ev?.payload, reload)
}

/**
 * SPL-9495: a late chunk the tab goes on without (utils/background-late.ts:
 * reminders, event log, RUM) is no reason to reload. Vite reports a failure
 * (vite:preloadError, then Nuxt's app:chunkError) BEFORE the import rejects,
 * so the reload waits one task: by then quietChunk's catch, a microtask, has
 * named the error, and it is dropped in silence.
 *
 * Only a JS failure is quiet. A CSS preload failure is cancelled above, so
 * the import resolves, quietChunk never names that error, and it still
 * reloads. No quietChunk import loads CSS today; one that does would reload.
 */
const quiet = new WeakSet<object>()

/** The import, its failure silent: resolves undefined, never reloads. */
export function quietChunk<T>(load: Promise<T>): Promise<T | void> {
  return load.catch((e: unknown) => { if (e && typeof e === 'object') quiet.add(e) })
}

/** reload() one task later, unless quietChunk took this error. */
export function reloadUnlessQuiet(err: unknown, reload: () => void): void {
  setTimeout(() => { if (!(err && typeof err === 'object' && quiet.has(err))) reload() }, 0)
}

/**
 * The unhandledrejection listener. A chunk failure that no caller caught
 * reloads once. It is marked handled so it is not also reported as an
 * uncaught page error. Any other rejection is left alone.
 */
export function onUnhandledChunkError(ev: PromiseRejectionEvent, reload: () => void): void {
  if (!isChunkLoadError(ev?.reason)) return
  ev.preventDefault()
  reload()
}
