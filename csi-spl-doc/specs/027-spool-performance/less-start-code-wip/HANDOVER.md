# SPL-9955: how to continue if c-334 stops

Brief: `/var/spool-hub/spawn-remote/briefs/fdaa7f9a-0ffe-4af8-b959-4224de700702.md` (evaluation only: no app, hosting or limit change, no topic post).
Result goes to the current dispatch holder, kind `result`, task `dispatch-web-app-less-start-code`:
topic text of at most 25 lines, three job outlines, and the path of the raw numbers.

## Draft ranking (numbers: raw-numbers.md)
1. One file for the app frame (201 source files, a codeSplitting group in nuxt.config.ts). Chat repeat visit, fair mode:
   first message 1270 -> 858 ms, n=4. Cost: a release re-downloads about 219 KB, not 132 KB, until job 3 lands.
2. Preload the message page's files by address in 200.html. First visit, fair mode: 5331 -> 4681 ms, n=12.
   1 and 2 together: 5298 -> 3917 ms, n=6. Put it in a new local Nuxt module file (`csi-spl-wui/modules/`), so no file is shared with job 1.
   The deploy hashes every inline script into the CSP, so no policy change.
3. Stable file names (`build.chunkImportMap` + the map merged into each page's import map), again a new module file. The app starts
   with it, same speed. A small edit re-downloads 3 KB, not 98 KB (n=1); each page's html grows by 16 KB. Experimental in Vite.
Lazy hydration: chat's first message is earlier, but the start page is slower (4.3 -> 6.7 s, n=4). Not proposed.

## Not worth it, so far
- Compile hints: no first-message gain when background threads are not free (fair mode, n=8).
- Upgrade to Nuxt 4.7.1 for size: +7 KB on the start page. Same speed as today (fair mode, n=4).
- Compression dictionaries: Firebase Hosting answered br, gzip or uncompressed only.
- Vue 3.6 Vapor: release candidate, opt-in per component. Not built or measured here.
- Rarely used parts: -9 KB gzip on the start page, same speed (fair mode, n=4).

## Not done
Last rounds of `tools/last.sh`, `tools/home.sh`, `tools/ge.sh`; jobs 1 and 3 built together; Vite 8.4.6 build; `do_spl_wui_wait_lab` as the
named action (n=3 earlier, HTTP/1.1); a real phone. Builds and scripts sit in the c-334 session scratch folder; `tools/patch.py`
remakes each build from the tree. Nothing of this belongs on master.
