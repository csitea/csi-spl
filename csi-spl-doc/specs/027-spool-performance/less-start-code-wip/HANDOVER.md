# SPL-9955: how to continue if c-334 stops

Brief: `/var/spool-hub/spawn-remote/briefs/fdaa7f9a-0ffe-4af8-b959-4224de700702.md` (evaluation only: no app, hosting or limit change, no topic post).
Result goes to the current dispatch holder, kind `result`, task `dispatch-web-app-less-start-code`:
topic text of at most 25 lines, three job outlines, and the path of the raw numbers.

## Draft ranking (not final)
1. Preload the message page's files by address in 200.html. Fair mode, first visit: 5331 -> 4707 ms, n=8, ranges do not touch; +1.3 KB. 4x mode: unclear.
2. Stable file names (`build.chunkImportMap`): a small edit re-downloads 3 KB, not 98 KB (n=1). Cost: +16 KB html on every
   page. Nuxt 4.6.4 writes its own import map without these entries, so it needs a build step of ours; whether the app
   starts with the merged map is being tested (x-cmapfix). Experimental in Vite.
3. Messages before the bars (lazy hydration build): first message about 1.7 s (first) and 0.8 s (repeat) earlier in 4x mode,
   n=6, but the bars show later on repeat visits (2216 -> 2573 ms) and may shift the page. Needs an owner choice.
Open: one shell file (index.html 110 -> 6 files, 340 -> 304 KB), its timing and what a release then re-downloads.

## Not worth it, so far
- Compile hints: no first-message gain when background threads are not free (fair mode, n=8).
- Upgrade to Nuxt 4.7.1 for size: +7 KB on the start page. Its timing is still being measured.
- Compression dictionaries: Firebase Hosting answered br, gzip or uncompressed only.
- Vue 3.6 Vapor: release candidate, opt-in per component. Not built or measured here.
- Rarely used parts: -9 KB gzip on the start page; timing still being measured.

## Not done
Timing of x-nuxt471, x-cmapfix, x-rare, x-group (`tools/last.sh`, `tools/home.sh`); Vite 8.4.6 build; `do_spl_wui_wait_lab` as the
named action (n=3 earlier, HTTP/1.1); a real phone. Builds and scripts sit in the c-334 session scratch folder; `tools/patch.py`
remakes each build from the tree. Nothing of this belongs on master.
