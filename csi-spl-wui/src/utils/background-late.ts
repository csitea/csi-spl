// SPL-9495 (spec 027 row B2-1): the bodies of the background plugins, in
// ONE late chunk. plugins/background-late.client.ts imports it once the app
// is ready, in an idle slot, so none of this is in the initial chunk (the
// ci_initial_gzip_kb ceiling). Each part keeps its own lazy chunk as before:
//
// - calendar reminders (spec 089 T006, owner D4): plain in-app pop-ups driven
//   by this tab's own timer (utils/calendar-reminder-timer.ts), started when
//   the session is in and stopped on sign-out. No agent, no AI, no spool
//   message, no notification call on the way.
// - the event-log shipper (005 FR-017, contracts/events-v1.md): ships every
//   error-journal record of a signed-in human to their personal event log.
//   It OBSERVES: it reads the journal, never writes it, and its own failures
//   are silent. The journal (in the initial chunk) buffers every error until
//   this runs, so bindShipperToJournal ships the backlog and none is lost.
// - the real-user timing collector (spec 066 L5), off unless cnf turns it on
//   (perf.rum_enabled -> NUXT_PUBLIC_PERF_RUM=1, wf30). Its import and then
//   startPerfRum each wait for the load event and an idle slot
//   (utils/perf-idle.mjs, spec 066 12.4); a failed import leaves the app as
//   with RUM off. Batches wait in its buffer until the session store says
//   'in' (the ingest needs a member session); the mock tenant has none.
// - session recover (HUM-10 fb8d109f): a page whose session probe failed
//   asks again on a backoff, on a return to the tab and when back online, so
//   a reload into a new build (or a reopened phone app) keeps the session
//   instead of showing an empty shell (utils/session-recover.mjs). It acts
//   only after a failed probe, a timer or an event, never on the first paint.
//
// - doc path links (SPL-1592): a repo doc path written as text links to
//   /docs/<path> (utils/doc-path-install.ts).
// - the PWA's manifest link and service worker (CLE-77933, W9): linked and
//   registered after the first page, never in its download; the install
//   event stays caught by plugins/pwa.client.ts from the start.
//
// Runs inside the Nuxt app's context (the plugin's runWithContext).
import type { App } from 'vue'
import type { NuxtApp } from '#app'
import { getErrors, subscribeErrors } from '@/composables/errorJournal.mjs'
import { useSessionStore } from '~/stores/session'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useAuthBase } from '~/composables/useAuthClient'
import { useBuildWatch } from '~/composables/useBuildWatch'
import { perfWhenIdle } from '~/utils/perf-idle.mjs'
import { quietChunk } from '~/utils/chunk-reload'
import { markSignedIn, recoverDelay, reprobeOnReturn, unsettled } from '~/utils/session-recover.mjs'
import type { ReminderTimer } from '~/utils/calendar-reminder-timer'

type Session = ReturnType<typeof useSessionStore>
type Api = ReturnType<typeof useSpoolApi>

function startCalendarReminders(app: App, api: Api, session: Session) {
  let timer: Promise<ReminderTimer | undefined> | null = null
  const load = () => (timer ||= quietChunk(import('~/utils/calendar-reminder-timer')).then((m) => m?.createReminderTimer(app, api)))
  /* the mock tenant has no sign-in; a real one waits for the session */
  if (api.mock) { void load().then((t) => t?.start()); return }
  watch(() => session.state, (state) => {
    if (String(state) === 'in') void load().then((t) => t?.start())
    else if (String(state) === 'out' && timer) void timer.then((t) => t?.stop())
  }, { immediate: true })
}

function startEventLog(session: Session, base: string) {
  void quietChunk(import('~/utils/event-log.mjs')).then((m) => {
    if (!m) return
    const { bindShipperToJournal, createEventShipper, createEventsClient } = m
    const shipper = createEventShipper({
      client: createEventsClient({ base }),
      session: () => session.state,
    })
    bindShipperToJournal(shipper, { getErrors, subscribeErrors })
    watch(() => session.state, () => shipper.sessionChanged())
  })
}

function startRum(api: Api, session: Session, pub: Record<string, unknown>) {
  if (String(pub.perfRum) !== '1') return
  if (!api.base) return
  perfWhenIdle(() => {
    void quietChunk(import('~/utils/perf-rum.mjs')).then((m) => {
      /* no chunk: RUM off for this tab */
      if (m) perfWhenIdle(() => m.startPerfRum({
        url: `${api.base}/v1/perf/samples`,
        /* read at each send: the sign-in sets the session door after start (SPL-4517) */
        credentials: () => api.credentials,
        build: String(pub.appVersion || ''),
        sampleRate: String(pub.perfSampleRate ?? ''),
        ready: () => session.state === 'in',
      }))
    })
  })
}

function startSessionRecover(session: Session) {
  let attempt = 0
  let timer: ReturnType<typeof setTimeout> | null = null
  let hiddenAt = document.visibilityState === 'hidden' ? Date.now() : 0

  function stop() {
    if (timer) clearTimeout(timer)
    timer = null
  }

  function probeNow() {
    stop()
    void session.probe().finally(schedule)
  }

  // 'unknown' asks again on a backoff; a hidden tab waits for its return
  function schedule() {
    stop()
    if (session.state !== 'unknown' || document.visibilityState === 'hidden') return
    timer = setTimeout(() => { timer = null; attempt++; probeNow() }, recoverDelay(attempt))
  }

  watch(() => session.state, (st) => {
    if (st === 'in') markSignedIn(true)
    if (!unsettled(st)) { attempt = 0; stop() }
    if (st === 'unknown' && !timer) schedule()
  }, { immediate: true })

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') { hiddenAt = hiddenAt || Date.now(); stop(); return }
    const hiddenMs = hiddenAt ? Date.now() - hiddenAt : 0
    hiddenAt = 0
    if (reprobeOnReturn({ state: session.state, hiddenMs })) probeNow()
  })
  window.addEventListener('online', () => {
    if (session.state === 'unknown') { attempt = 0; probeNow() }
  })
}

const MANIFEST_HREF = '/manifest.webmanifest'

function startPwa() {
  if (!document.querySelector('link[rel="manifest"]')) {
    const link = document.createElement('link')
    link.rel = 'manifest'
    link.href = MANIFEST_HREF
    document.head.appendChild(link)
  }
  if (import.meta.dev) return
  if (!('serviceWorker' in navigator)) return
  const ownBuild = String(useRuntimeConfig().app.buildId || '')
  const build = useBuildWatch()
  navigator.serviceWorker
    .register('/sw.js', { scope: '/', updateViaCache: 'none' })
    .catch((err) => console.warn('[pwa] service worker not registered:', err))
  /* not quiet: a stale shell's missing chunk is the reload it asks for anyway */
  void import('~/utils/pwa-shell-watch').then((m) => m.watchShellBuild(ownBuild, build))
}

/** Start the background parts; called once, in the app's context. */
export function startBackground(nuxtApp: NuxtApp) {
  const app: App = nuxtApp.vueApp
  const session = useSessionStore()
  const api = useSpoolApi()
  startPwa()
  void quietChunk(import('~/utils/doc-path-install')).then((m) => m?.bootDocPaths?.(nuxtApp))
  startEventLog(session, useAuthBase())
  startCalendarReminders(app, api, session)
  if (!api.mock) startSessionRecover(session)
  startRum(api, session, useRuntimeConfig().public as Record<string, unknown>)
}
