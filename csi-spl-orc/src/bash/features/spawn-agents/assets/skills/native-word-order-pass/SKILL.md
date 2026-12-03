---
name: native-word-order-pass
description: >
  Before the GCT language check of user-facing copy in several languages
  (WUI locale files, blog posts, help pages), read every changed value as a
  native reader would: word order of time and frequency phrases, anglicisms
  with a native form, quote marks and number and date formats, and the same
  formal or informal address per locale. Print each change as
  `locale key: old -> new`. Use on every multilingual text change.
---

# native-word-order-pass: native order, not English order

> Generated from qto doc `b9d79756-fe75-476f-b9f7-9e2eebbd7f28`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

A back translation does not catch English word order: German
"In Produktion 24/7." and a French bare "24/7" were two W-lines on one lane
(SPL-5480, spec 193 L2). This pass runs BEFORE the required language check
`do_spl_lang_review_gct` (owner rule 2026-11-21); it never replaces it.

<a id="ws-doc-45f031d9-6b41-488a-abae-83dc488f9934"></a>
## 1. List the changed values

```bash
git diff -U0 origin/master -- csi-spl-wui/i18n/locales/ | grep -E '^[-+] '
```

For a blog post or a help page: the changed lines of each language file.

<a id="ws-doc-f9c96d17-d523-44d9-9cfb-30406b5e1737"></a>
## 2. Per locale, check four things

1. **Word order** of time and frequency phrases: "24/7", "every day",
   "per hour", "in 5 minutes" sit where a native sentence puts them, not
   where English does ("rund um die Uhr in Produktion", "24 h/24, 7 j/7").
2. **Anglicisms** that have a common native form ("Deployment",
   "Feedback", "Login" where the locale has its own word). Brand names and
   codes stay (`csi-spl-wui/i18n/i18n-keep-english.json`).
3. **Typography**: the locale's quote marks („…“, « … », “…”), its decimal
   and thousands separators, its date and time order, a space before `%` or
   `:` where the locale wants one.
4. **Address**: formal or informal ("Sie"/"du", "vous"/"tu", "Вие"/"ти")
   stays the same as the rest of that locale's text.

Leave every `{placeholder}` exactly as in `en.json`.

<a id="ws-doc-aaba568f-b355-4832-ba5e-946d716a103b"></a>
## 3. Print each change, then run the language check

One line per change, in the commit body and the R7 request:

```text
de nav.status: In Produktion 24/7. -> Rund um die Uhr in Produktion.
```

No change for a locale: write `<locale>: no change`. Then run the required
check on the final text, and commit its report with its `Lang-review: gct
<run id>` line:

```bash
cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct
```
