// SPL-9495 (spec 027 row B2-1): the calendar reminders, the event-log
// shipper, the real-user timing collector, doc path links, commit links and
// issue links start from ONE late chunk (utils/background-late.ts), asked
// once the app is ready (onNuxtReady runs it in an idle slot). The initial
// chunk carries only this. A chunk that does not load (a stale tab) leaves
// the tab without them: no reload, no error (quietChunk). Nothing that
// repairs a page rides it: session recover, the service worker and the
// build watch stay their own plugins.
import { quietChunk } from '~/utils/chunk-reload'

export default defineNuxtPlugin((nuxtApp) => {
  onNuxtReady(() => {
    void quietChunk(import('~/utils/background-late'))
      .then((m) => m && nuxtApp.runWithContext(() => m.startBackground(nuxtApp)))
  })
})
