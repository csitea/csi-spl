# The app frame is one script file (SPL-9968)

The app frame is the default layout with the bars and the channel list. The `app-frame` group in
`csi-spl-wui/nuxt.config.ts` (`codeSplitting`) packs it into one file by a rule, not a list: everything
`src/layouts/default.vue` imports statically and the entry does not hold. Today that is 273 modules. A part the
layout loads on demand, and code that only pages use, stays outside.

Measured on tree `863f84c8f2` (with the preload of the message page and the stable file names), mock generate,
phone 390x844, Chrome, HTTP/2; median [range]:

| | before | after |
|---|---|---|
| script files `index.html` names | 110 | 7 |
| `ci_home_gzip_kb` / `ci_initial_gzip_kb` | 330.3 / 152.8 | 295.5 / 150.8 |
| `/channel/alerts`, return visit, first message (n=8) | 1278 [1220..1327] ms | 856 [835..922] ms |
| `/channel/alerts`, first visit, slow network, bars (n=12) | 3965 [3769..4256] ms | 3065 [3017..3448] ms |
| the same visit, first message (n=12): not a clear change | 4586 [4154..5647] ms | 4436 [3386..5133] ms |
| `/`, first visit, slow network, processor slowed 4 times (n=6) | 4315 [4167..4487] ms | 2858 [2802..3147] ms |

Slow network: 150 ms and 1.6 Mbit/s. A real phone was not measured.

- **Cost:** an edit inside the frame makes a returning browser fetch the whole file again, 127 KB gzip. An edit
  outside leaves it alone: a small settings edit changed 2 files, 3 KB gzip (n=1). That needs the stable file names
  ([stable-chunk-names.md](stable-chunk-names.md)); with `NUXT_STABLE_CHUNK_NAMES=0` most releases rename the frame.
- **Keep it small:** a new static import in the layout, or in anything it imports, joins this file. Load a part that
  opens on a click with `defineAsyncComponent` or a `Lazy` component.
- **Off again:** remove the group's line.
- **Tests:** `csi-spl-wui/tests/unit/app-shell-chunk.test.mjs` runs the group on a small app in every unit run. On a
  generated bundle (`FIRST_SCREEN_BUNDLE=<dir>`, or a fresh `.output/public`) it also holds `index.html` to 12 files.
