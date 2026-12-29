# The app frame is one script file (SPL-9968)

The app frame is the default layout with the bars and the channel list. `csi-spl-wui/src/node/chunks/app-frame-groups.mjs`
packs what `src/layouts/default.vue` imports statically and the entry does not hold, by the module graph, not by a list.
A page that needs one module of a file loads the whole file, so what also runs without the frame has its own two files:

| file | holds | gzip |
|---|---|---|
| `app-frame` | the frame | 83 KB |
| `app-shared` | what sign-in, the blog, the public calendar or checkout import statically | 11 KB |
| `app-late` | what the entry or such a page loads on demand | 38 KB |

Measured before and after, mock generate, phone 390x844, Chrome, HTTP/2, 150 ms + 1.6 Mbit/s; median [range]:

| | before | after |
|---|---|---|
| script files `index.html` names; `ci_home` / `ci_initial` gzip | 110; 330.3 / 152.8 KB | 9; 299.7 / 150.9 KB |
| `/channel/alerts`, return visit, first message (n=6, no network limit) | 1328 [1254..1381] ms | 883 [867..902] ms |
| `/channel/alerts`, first visit, bars (n=12) | 3945 [3819..4244] ms | 3082 [2925..3321] ms |
| the same, first message (n=12): ranges overlap | 5068 [4259..5799] ms | 4151 [3403..4982] ms |
| `/`, first visit, processor slowed 4 times (n=6) | 4401 [4112..4459] ms | 3151 [2992..3330] ms |
| `/blog`, app scripts run (n=6) | 4115 [3966..4378] ms | 3317 [3108..3481] ms |
| `/login`, app scripts run (n=6): no clear change | 2116 [2001..2324] ms | 2161 [2054..2626] ms |

- **Cost:** an edit inside one of the three files makes a returning browser fetch that file again; an edit outside
  leaves them alone ([stable-chunk-names.md](stable-chunk-names.md)). Sign-in names 252 KB up front, 217 before.
- **Keep it small:** a new static import in the layout, or below it, joins the frame. Load a part that opens on a
  click with `defineAsyncComponent` or a `Lazy` component.
- **Off again:** remove `...appFrameGroups()` from `nuxt.config.ts`. Not measured on a real phone.
- **Tests:** `tests/unit/app-shell-chunk.test.mjs`: the groups on a small app in every run, and a generated bundle
  when one is there (`FIRST_SCREEN_BUNDLE=<dir>` or `.output/public`).
