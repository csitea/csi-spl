---
name: e2e-no-swallowed-waits
description: >
  Keep a WUI end-to-end test honest: no swallowed waits, stop at the first
  navigation error, run on the generated bundle (never nuxi dev), and repeat
  a new case 3 times before it is green. Use when a csi-spl-wui e2e test
  (tests/e2e, Playwright) is added or changed, by a tests or an i18n lane.
---

# e2e-no-swallowed-waits

> Generated from qto doc `1cc1a62f-022d-48d8-a686-1191449844ca`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Spec 193 T3: a swallowed 8 s wait and a pick that only failed on `nuxi dev`
(SPL-5372), and a test that ran on after `nav()` failed (SPL-5441).

<a id="ws-doc-3c0c2a0b-4b36-4432-abba-e7d34ed22bcd"></a>
## Rules

1. **No swallowed wait.** Never `.catch(() => null)`, `.catch(() => {})` or
   a `try { ... } catch {}` around `waitFor*`, `waitForSelector`,
   `waitForURL`, `waitForResponse` or `expect(...).toBeVisible()`. A wait
   that may time out is an assertion: let it fail the case. Check the lines
   your diff adds:

       git diff origin/master -- csi-spl-wui/tests | grep -E '^\+' | grep -nE 'waitFor.*\.catch\(|\.catch *\( *\( *\w* *\) *=> *(null|undefined|\{ *\})|catch *(\([^)]*\))? *\{ *\}'

   It must print nothing. It also catches a `.catch(() => null)` on its own
   continuation line, which the first branch cannot see.
2. **Stop at the first navigation error.** Assert every `page.goto` /
   `nav()` response (`expect(resp?.ok()).toBe(true)`) and fail on a
   `pageerror` or a failed request the case depends on; never go on to the
   next step after one.
3. **Run on the generated bundle**, the one CI and Firebase serve:
   `nuxt generate`, then the mock serve, then
   `BASE_URL=<generated bundle> pnpm run test:e2e`. A green on `nuxi dev`
   proves nothing about the shipped build.
4. **n = 3.** Run each new or changed case 3 times
   (`--repeat-each=3`, or three runs) before you call it green, and write
   the n in the commit body.
5. **Red control.** Show the case red on the planted defect first
   (skill `red-control-in-commit`).
