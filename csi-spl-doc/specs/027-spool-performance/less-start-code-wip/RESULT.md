SPL-9955 result (evaluation, no app code changed). Raw numbers: /var/spool-hub/dispatch/spl-9955/raw-numbers.md (scripts and runs beside it; copy on branch wip/c-334-less-start-code, not for master).

=== (1) TEXT FOR THE TOPIC ===
**The web app can start faster. Three changes are worth making; no tool upgrade is needed.**

Today the message page fetches about 190 script files (515 KB), one group after another. That waiting costs more than the size.

| # | Change | Today | After | Runs | Lines | Risk | A regression shows as |
|---|---|---|---|---|---|---|---|
| 1 | Pack the app frame (bars, channel list) into one file | return visit: first message 1.25 s | 0.84 s | 6 | ~40 | medium: bigger download after a release (219 KB, was 132, calculated) | file count or size check fails |
| 2 | Ask for the message page's files at once | first visit: 5.33 s | 4.68 s | 12 | ~150 | low: wasted download if the list is wrong | list check fails at build |
| 3 | Keep file names stable between releases | small edit: 98 KB fetched again | 3 KB | 1 | ~150 | medium: Vite calls it experimental; pages grow 16 KB | re-download check fails |

- Changes 1 and 2 together: first visit 5.19 s to 3.92 s (9 runs each).
- Changes 1 and 3 together: the same small edit still means 3 KB (1 try). An edit inside the frame itself means its whole file, about 128 KB.
- Change 1 also helps the start page: 4.1 s to 2.8 s (6 runs, slowed phone).

**Not worth doing now**
- Waking parts of the page later ("lazy hydration"): messages come sooner, but the start page gets slower (4.1 s to 6.7 s).
- Splitting off rarely used windows: 9 KB less, no clear time gain.
- Nuxt 4.7: 7 KB more on the start page, no clear time gain. Its faster script reading helped only where the lab favours it.
- Sending only the difference after a release: our hosting did not offer it when asked.
- Vue 3.6's new mode: still a release candidate, and it must be switched on part by part.

checked: sizes, lab timings on a simulated phone with a slow network, what the live site sends.
not checked: a real phone, Vite 8.4 and Vue 3.6 builds, the speed of all three changes together.

=== (2) THREE JOBS (no shared file) ===
JOB 1, app frame in one file. Files: csi-spl-wui/nuxt.config.ts (one more codeSplitting group beside "app-initial"), new tests/unit/app-shell-chunk.test.mjs. My test listed 201 src modules by name; the job needs a rule instead (what the default layout reaches statically and the entry does not). Red test: on a generated bundle, index.html names at most 12 script files (today 110, experiment 6) and ci_home / ci_initial stay in budget. Watch: chunk cycles (onwarnFailAppCycles), and the message page's first visit fetches 590 KB in ~120 files instead of 515 in 189 before the first message unless job 2 is there too.
JOB 2, preload by address. Files: new csi-spl-wui/modules/channel-preload.ts (Nuxt's documented auto-loaded folder; not tried in this repo), new src/utils/channel-preload.mjs, new tests/unit/channel-preload.test.mjs. Reuses firstScreenChunkGraph and firstScreenFiles unchanged; writes a small inline script into 200.html that adds modulepreload links for /channel/ (and a locale prefix). +1.3 KB gzip. The deploy hashes inline scripts into the CSP by itself (render-wui-firebase-json.sh). Red test: a 200.html without the list fails; a list naming a file outside the page's static import closure fails. My list came from what Chrome fetched, so the closure-built list needs its own measurement.
JOB 3, stable names. Files: new csi-spl-wui/modules/stable-chunk-names.ts, new tests/unit/stable-chunk-names.test.mjs, new tests/e2e/stable-chunk-names.spec. Sets build.chunkImportMap and merges Vite's importmap.json into the import map Nuxt writes in every html page (Nuxt 4.6.4 leaves it out, and without it the app cannot load those files). The html must carry the full map (981 entries, +16 KB gzip). Red test: two builds that differ in one dialog re-download under 20 KB of first-screen files (today 98). Watch: old browsers without import maps, and chunk-reload.client.ts, which reads file names.
Order: 2, then 3, then 1 (1 makes release downloads bigger until 3 is live).

=== (3) CORRECTIONS AND LIMITS ===
- "The start page names 319 script and style files": I count 318 on the live page now. 130 are asked for at once (110 scripts, 20 styles); 188 are held back until the app is ready. Without a click Chrome then fetched 190 more files, 359 KB (n=1).
- I could not read the opening post f753a06f from this box, so I corrected only what the brief quotes.
- Of the earlier issues I read the SPL-7454, 7606 and 7597 records and their commits; I found no text for SPL-8994. Nothing they landed is proposed again.
- Two lab modes: Chrome's phone slowdown hits only the main thread, which flattered compile hints (6.8 to 6.1 s); with all threads equal there was no clear gain (5.33 to 5.21 s, n=12). Tables use the equal mode unless they say slowed phone.
- My errors on the way: first lab runs used HTTP/1.1 and were dropped; my first build ran without the box's CPU cap; I first reported compile hints as a gain and withdrew it. /rename from the seed was not run (I cannot run it).
- Named action do_spl_wui_wait_lab was not used for the comparisons: it serves HTTP/1.1, the live site HTTP/2.
- No review was asked for or given.
