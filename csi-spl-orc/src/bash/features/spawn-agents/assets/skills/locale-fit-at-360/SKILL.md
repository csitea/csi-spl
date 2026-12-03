---
name: locale-fit-at-360
description: >
  Before you push a new or changed WUI string in any locale, prove its
  longest translation fits on a phone: for each changed key take the longest
  of the 19 locale values, render the view in Chrome at 360 px and 412 px with
  it, and fail on an overlap with a neighbouring control, clipping without an
  ellipsis, or a horizontal scroll. Use on every change to
  csi-spl-wui/i18n/locales/*.json.
---

# locale-fit-at-360: the longest locale must fit a phone

> Generated from qto doc `2de87867-0e92-4b74-a6ef-85b923f59fd8`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

English is rarely the longest value. A `✓ N` badge drawn over the card-size
control at 360 px was a W1 (SPL-5349, spec 193 L1). This is a layout check;
the language check stays `do_spl_lang_review_gct` (owner rule 2026-11-21),
which this skill never replaces.

<a id="ws-doc-43a3bd1f-28a3-4707-82f3-322d83f59c76"></a>
## 1. The longest value per changed key

```bash
cd csi-spl-wui && node -e '
const fs=require("fs"),dir="i18n/locales";
const get=(o,k)=>k.split(".").reduce((a,p)=>a&&a[p],o);
for(const k of process.argv.slice(1)){let best=["",""];
 for(const f of fs.readdirSync(dir)){const v=String(get(JSON.parse(fs.readFileSync(dir+"/"+f)),k)??"");
  if([...v].length>[...best[1]].length)best=[f.slice(0,-5),v]}
 console.log(k+": "+best[0]+" ("+[...best[1]].length+") "+best[1])}' <dotted.key> [<dotted.key>...]
```

It prints `key: <locale> (<chars>) <value>` per key. The locale it names is
the one you render.

<a id="ws-doc-562295fe-e32c-4b2a-85f0-8b4da7bbf3cd"></a>
## 2. Render it at 360 px and 412 px

Open the view under that locale's prefix (`/<locale>/<route>`; `en` has no
prefix) in Chrome at 360x740 and 412x915, with mock data where the e2e tests
use it. Extend the view's e2e test under `csi-spl-wui/tests/e2e/`
(`phone-card-menu.test.mjs` shows the phone sizes) or add one, and assert:

- **no horizontal scroll**: `document.documentElement.scrollWidth <= innerWidth + 1`;
- **no clipping without an ellipsis**: for the element holding the string,
  `scrollWidth > clientWidth` only when its computed `text-overflow` is
  `ellipsis`;
- **no overlap**: its `getBoundingClientRect()` does not intersect a
  neighbouring control's (button, badge, menu, input).

<a id="ws-doc-9418238a-a813-4e72-96c9-49f280549f03"></a>
## 3. Red, then green

Run the test before your fix: it must FAIL on the long value (or on a value
you plant, e.g. the longest one doubled). Then fix the layout, never cut the
translation to fit, and run it green:

```bash
cd csi-spl-wui && BASE_URL=<generated bundle> pnpm run test:e2e <test-name>
```

Put both lines (red, then green, with the locale and width) in the commit
body and in your R7 request.
