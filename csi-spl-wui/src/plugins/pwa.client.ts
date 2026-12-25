// HUM-10: keep Chrome's one install event for Settings' Install button and
// the "Install app" strip (components/PwaInstallOffer.vue, mounted by
// app.vue on this event); it fires once the manifest is linked. Only these
// lines are in the first download: the rest is utils/pwa-install.mjs, in
// Settings' lazy chunk, which reads window.__spoolPwa (ci_home_gzip_kb).
//
// The manifest link and the service worker (public/sw.js, a built bundle
// only) wait for the first page (CLE-77933: a <link rel="manifest"> in the
// document made Chrome fetch the manifest and its 192 px icon while the
// first screen's chunks were still loading); SPL-9495 moved them, with the
// worker's stale-shell check (W9, CLE-77890), into the late chunk
// utils/background-late.ts, off the initial chunk (ci_initial_gzip_kb).
export default defineNuxtPlugin(() => {
  const pwa = ((window as Window & { __spoolPwa?: { ev?: Event, done?: number } }).__spoolPwa ||= {})
  addEventListener('beforeinstallprompt', (e) => { e.preventDefault(); pwa.ev = e })
  addEventListener('appinstalled', () => { pwa.done = 1 })
})
