// SPL-9495 (spec 027 row B2-1): the bodies of the background plugins, in
// ONE late chunk. plugins/background-late.client.ts imports it once the app
// is ready, in an idle slot, so none of this is in the initial chunk (the
// ci_initial_gzip_kb ceiling). Each part keeps its own lazy chunk as before,
// and each starts on its own: a throw in one is noted and the others start.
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
// - doc path links (SPL-1592): a repo doc path written as text links to
//   /docs/<path> (utils/doc-path-install.ts).
// - commit links (HUM-10): a commit hash links to this instance's repository,
//   cnf env.wui.repo_web_url + repo_commit_path (utils/commit-links.ts).
// - issue links (HUM-10, t1 0f2ed820): an issue key links to the issue
//   (utils/issue-links-install.ts). Both hooks hold their provider in a ref,
//   so a body rendered before this chunk re-renders once it links.
// - the clean-up of the hide marks of archived discussions (SPL-10430,
//   utils/hidden-cards-sweep.ts).
//
// Not here, on purpose: what repairs a broken page never waits for a late
// chunk that may not arrive. Session recover (plugins/session-recover.client.ts),
// the service worker with its stale-shell check (plugins/pwa.client.ts) and
// the build watch (plugins/build-watch.client.ts) stay plugins of their own.
//
// Runs inside the Nuxt app's context (the plugin's runWithContext).
import type { App } from 'vue'
import type { NuxtApp } from '#app'
import { getErrors, noteError, subscribeErrors } from '@/composables/errorJournal.mjs'
import { useSessionStore } from '~/stores/session'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useAuthBase } from '~/composables/useAuthClient'
import { perfWhenIdle } from '~/utils/perf-idle.mjs'
import { quietChunk } from '~/utils/chunk-reload'
import { setCommitLinkProvider } from '~/utils/commit-link-hook.mjs'
import { setIssueLinkProvider, type IssueLinker } from '~/utils/issue-link-hook.mjs'
import { startHiddenCardsSweep } from '~/utils/hidden-cards-sweep'
import type { ReminderTimer } from '~/utils/calendar-reminder-timer'

type Session = ReturnType<typeof useSessionStore>
type Api = ReturnType<typeof useSpoolApi>
type Pub = Record<string, unknown>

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

function startEventLog(session: Session) {
  const base = useAuthBase()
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

function startRum(api: Api, session: Session, pub: Pub) {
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

/* either cnf value unset = nothing loads and a hash stays text */
function startCommitLinks(pub: Pub) {
  const webUrl = String(pub.repoWebUrl || '').trim()
  const commitPath = String(pub.repoCommitPath || '').trim()
  if (!webUrl || !commitPath) return
  void quietChunk(import('~/utils/commit-links')).then((m) => {
    const linker = m?.commitLinker(webUrl, commitPath)
    if (linker) setCommitLinkProvider(() => linker)
  })
}

/* the linker ref is read by the provider from the start; sign-out clears it */
function startIssueLinks(nuxtApp: NuxtApp) {
  const linker = shallowRef<IssueLinker | null>(null)
  setIssueLinkProvider(() => linker.value)
  void quietChunk(import('~/utils/issue-links-install')).then((m) => {
    if (m) nuxtApp.runWithContext(() => m.installIssueLinks(linker))
  })
}

/** Run one part; a throw is noted like any background failure, never passed on. */
function startPart(name: string, start: () => void): void {
  try {
    start()
  } catch (e) {
    noteError({ source: 'background', name, message: String((e as Error)?.message || e), error: e })
  }
}

/** Start the background parts; called once, in the app's context. */
export function startBackground(nuxtApp: NuxtApp) {
  const pub = () => useRuntimeConfig().public as Pub
  startPart('doc-path-links', () => void quietChunk(import('~/utils/doc-path-install')).then((m) => m?.bootDocPaths?.(nuxtApp)))
  startPart('hidden-cards', startHiddenCardsSweep)
  startPart('commit-links', () => startCommitLinks(pub()))
  startPart('issue-links', () => startIssueLinks(nuxtApp))
  startPart('event-log', () => startEventLog(useSessionStore()))
  startPart('calendar-reminders', () => startCalendarReminders(nuxtApp.vueApp, useSpoolApi(), useSessionStore()))
  startPart('perf-rum', () => startRum(useSpoolApi(), useSessionStore(), pub()))
}
