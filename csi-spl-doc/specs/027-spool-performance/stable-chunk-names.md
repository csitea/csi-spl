# Script files keep their names between releases (SPL-9967)

`csi-spl-wui/modules/stable-chunk-names.ts` turns on Vite's `build.chunkImportMap` (experimental) and merges
the map into the one Nuxt writes in every page. A script file names its imports by a fixed key, so its own name
changes only when its own content does. **Off again:** build with `NUXT_STABLE_CHUNK_NAMES=0`.

Measured on tree `e6f0ea14fd`, mock generate, Chrome, HTTP/2, slow network, no CPU slowdown; median [range]:

| | without | with |
|---|---|---|
| first-screen files fetched again after a small settings edit (gzip, n=1) | 94 KB, 1 file | 0 KB |
| all files changed by that edit (gzip, n=1) | 98 KB, 3 files | 3.5 KB, 2 files |
| `200.html` / `index.html` (gzip) | 6.3 / 16.2 KB | 21.8 / 31.7 KB |
| `/channel/alerts`, first visit, first message (n=12) | 5216 [4890..5385] ms | 5239 [4898..5639] ms |
| `/`, first visit, top bar (n=8) | 3463 [3135..4243] ms | 3368 [3081..3884] ms |

- **Old browsers:** an import map needs Chrome 89, Firefox 108 or Safari 16.4. Nuxt's own `#entry` map needed them
  before this change too: an older browser shows the page's outline or prerendered text and the app never starts.
- **Open tab across a release:** it keeps its own map, so it asks for its own files. One that is gone answers 404 and
  `chunk-reload.client.ts` reloads the tab once. That code reads the browser's error text, not file names.
- **Cached page, new files, or the reverse:** a page carries its map, and a name stands for one content, so they never mix.
- **Content security policy:** `render-wui-firebase-json.sh` hashes the map like every inline script; one map per build.
- `src/node/test/chunk-cycles.mjs` reads the map in `200.html`; without it the check would see no import at all.
