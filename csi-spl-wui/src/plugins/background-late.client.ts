// SPL-9495 (spec 027 row B2-1): the calendar reminders, the event-log shipper,
// the real-user timing collector, session recover, doc path links and the
// PWA's manifest + service worker start from ONE late chunk (utils/background-late.ts), asked once the app is ready (onNuxtReady
// runs it in an idle slot). The initial chunk carries only this. A chunk that
// does not load (a stale tab) leaves the tab without them: no reload, no
// error (quietChunk).
import { quietChunk } from '~/utils/chunk-reload'

export default defineNuxtPlugin((nuxtApp) => {
  onNuxtReady(() => {
    void quietChunk(import('~/utils/background-late'))
      .then((m) => m && nuxtApp.runWithContext(() => m.startBackground(nuxtApp)))
  })
})
