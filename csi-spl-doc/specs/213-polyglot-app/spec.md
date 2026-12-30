# Spec 213: Polyglot, language-learning tables at spool-hub.ai/polyglot

Polyglot is spool-hub's example application: an app built by using the spool-hub (owner HUM-10, t1 `15501585`, msg `f58a72ad`: *"yes the polyglot will will our example appliction which we have built by using the spool-hub"*).

**Status**: Draft for owner review
**Epic**: `SPL-9022`
**Spec number**: `213` (claimed via `do_spl_numbered_id_check NUMBERED_ID_CMD=next`)
**Discussion**: workspace `polyglot`, #features topic `5ad2addc-b922-4b7e-a417-ce92a4ba109f`
**Builds on**: the spool-hub language switcher, `csi-spl-wui/src/components/LanguageSwitcher.vue`,
`csi-spl-wui/src/components/LocaleCombobox.vue`, `csi-spl-wui/src/utils/localeSearch.ts`.

---

## 1. Owner's words (HUM-10, polyglot #features `5ad2addc`) and answers

- The owner broadcast a project brief: a tool for learning languages, with himself as the
  first user. Native Bulgarian, fluent English and Finnish; wants to learn Dutch and improve
  Swedish. *"use extensively agy in this repo - because it is the best ai for translations"*.
  Exercise tables where every line shows in 2 languages (*"I must go to school"*), switchable
  between any 2 languages.
- msg `c3df6b81`: *"let's star small ... first with couple of small tables , etc, , but re-use
  the language switcher dropdown which we have in the spool-hub it is pretty good"*
- poll `700bc664`, msg `ddd299c5`: *"A — A new small polyglot app (Vue), with a copy of the
  spool-hub switcher"*
- msg `cb75f43c`: *"A + it should be on the spool-hub.ai/polyglot"*
- poll `18851563`, msg `78b2edff`: *"B — A new folder inside the csi-spl repo, landing by the
  fleet rules"*
- t1 `15501585`, msg `f58a72ad`: *"yes the polyglot will will our example appliction which we
  have built by using the spool-hub"*
- t1 `15501585`, msg `3144543c`: *"it will have some google adds , and it will have the suport
  for the following languages - bulgarian , english , finnish , swedish , russian , german ,
  dutch"*
- t1 `15501585`, msg `eb4a8f00`: *"the interface will be really simple - oner vertical line - on
  the left side tables with connjugations in the src language - on the right site tables with
  the conjugations of the tgt language"*
- t1 `15501585`, msg `11a8a9fa`: *"there wil be some dropdowns which will fetch dynamically values -
  if one wants to change parts of the conjugations"*
- t1 `15501585`, msg `ef37c9dc`: *"we will have to organise the content based on different topics (
  suggest main initial topics for initial study of the languages )"*
- t1 `15501585`, msg `f2675a78`: *"the app should concentrate on the table form while presenting
  the language and the translations , so that all of he possible conjugations and / or forms
  for a certai nexpression should be met"*
- t1 `15501585`, msg `65a8f042`: *"I personally learn new languages multidimensionally , and we should
  be able to add via the dropbox , different "dimensions" or perspectives - grammatic ,
  associations ( by topic ) , etymologic ,"*

## 2. Decisions

| # | decision | from |
|---|----------|------|
| D1 | A new small Vue 3 + Vite app, its own folder `csi-spl-polyglot/` in the csi-spl repo. | `ddd299c5`, `78b2edff` |
| D2 | Served at `https://spool-hub.ai/polyglot` (dev: the dev WUI host, same path). | `cb75f43c` |
| D3 | The "from" and "to" pickers are a COPY of the spool-hub switcher (Combobox + search), cut to the app's languages; the WUI files are not changed. | `ddd299c5` |
| D4 | Languages: bg, en, fi, sv, ru, de, nl (Bulgarian, English, Finnish, Swedish, Russian, German, Dutch). | `3144543c` |
| D5 | Translations are drafted by agy (`LANE_MIX_KIND=i18n`) and checked with Google Cloud Translation before they ship (fleet language rule, owner msg `36b3ff7f`). | brief, fleet rule |
| D6 | Start small: one page, 2 conjugation tables first. | `c3df6b81` |
| D8 | The interface is really simple: one vertical line splits the page; on the left the conjugation tables in the source language, on the right the same tables in the target language. | `eb4a8f00` |
| D9 | The page carries Google ads (provider details, placement and consent: Q3). | `3144543c` |
| D10 | Polyglot is spool-hub's example application, built by using the spool-hub. | `f58a72ad` |
| D12 | The content is organised by topic; each topic holds its conjugation tables. All 10 topics of section 4.1; topics 1-4 in the first release. | `ef37c9dc`, `86feb521` |
| D13 | The app is table-first: one expression is presented as tables that show ALL its possible conjugations and forms (every person, every tense, and the other forms a language has: imperative, conditional, participles, negation), not one tense only. | `f2675a78` |
| D14 | Learning is multidimensional: a dropdown adds "dimensions" (perspectives) to the tables: grammatical, associations (by topic), etymological; the list is open-ended, more dimensions can be added later. Which dimensions ship first and where their content comes from: Q5. | `65a8f042` |
| D11 | Dropdowns let the reader change parts of a conjugation (e.g. the verb, the tense, the person or the object of the example); their values are fetched dynamically (source: Q4). | `11a8a9fa` |
| D7 | Public page, no sign-in, no hub calls; static files, except the ads of D9. | this spec (Q1) |

## 3. What the page does

1. A header with two pickers, **From** (source) and **To** (target), and a swap button
   between them. Each picker lists the 7 languages of D4 by their own name (Български,
   English, Suomi, Svenska, Русский, Deutsch, Nederlands) and is searchable like the
   spool-hub switcher.
2. The choice is kept in the browser (localStorage `polyglot-pair`, e.g. `bg>nl`); first visit:
   `en>nl`.
3. Below, the page is split by one vertical line (D8): the left half shows the conjugation
   tables in the From language, the right half the same tables in the To language, row
   against row (same person and tense on the same line). An expression shows all its
   conjugations and forms, block under block (D13). A table picker chooses the table
   (2 tables of topic 1 in the first step).
4. Picking the same language on both sides is allowed (it shows the same text twice) but the
   swap button is the expected way to turn a pair around.
5. Mobile first: at 360 px the two halves stay side by side with the line between them,
   without a horizontal scroll (short cells; a long form wraps inside its cell).
6. Ads (D9) sit outside the two halves, never between a row and its pair; place and form
   follow Q3.
7. Dropdowns (D11) above the two halves change a part of the conjugation (verb, tense,
   person, the object of the example); both halves follow the same choice, so they stay row
   against row. The values are fetched when needed, not built into the page (Q4).
8. A **Dimensions** dropdown (D14) adds perspectives to the tables, one or more at a time:
   grammatical (case, aspect, mood notes per form), associations (related words and
   expressions of the same topic), etymological (the word's origin and its cognates in the
   other languages). Each chosen dimension shows as an extra column or a note row under
   its form, on both halves.

## 4. Data

- One JSON file per expression: `csi-spl-polyglot/src/tables/<topic NN>-<expression>.json`.
  It holds every conjugation and form of that expression (D13): one block per tense or form
  (present, past, future, imperative, conditional, participles, negation, ...), and in each
  block one row per person, each row with the full form in every language (pronoun + verb,
  e.g. "I must", plus an example sentence). A block a language lacks (e.g. no separate future
  in fi) keeps the row with the form that language uses and a note.
  ```json
  { "id": "01-must", "expression": { "en": "must", "bg": "...", "fi": "...", "sv": "...", "ru": "...", "de": "...", "nl": "..." },
    "blocks": [ { "form": "present",
      "rows": [ { "id": "1sg", "form": { "en": "I must", "bg": "...", "...": "..." },
                  "example": { "en": "I must go to school.", "bg": "...", "...": "..." } } ] } ] }
  ```
- Every row carries all 7 languages; a test fails on a missing or empty value.
- Dimensions (D14) are optional keys next to a form: `"dims": { "grammar": {...}, "assoc": {...},
  "etym": {...} }`, each with a value per language; a missing dimension is simply not shown.
- Persons follow the languages: 1sg, 2sg, 3sg, 1pl, 2pl, 3pl; a language that marks gender
  or politeness in a person (ru past tense, de Sie, bg Вие) keeps one cell with its main form
  and a note, so the two halves stay row against row.
- First tables: topic 1 (Greetings and introductions, section 4.1), "to be" and "to have",
  each with all their conjugations and forms (D13); the owner's *"I must go to school"* is an example sentence of the modal
  "must". The English text is the source; agy writes the other 6. The first release then
  fills topics 1-4.
- The GCT check report of each table is committed next to it
  (`csi-spl-polyglot/src/tables/<topic NN>-<expression>.gct.md`) and the commit carries its
  `Lang-review: gct <run id>` line.

### 4.1 Topics (owner's decision)

Suggested by the dispatch holder in t1 `15501585`, msg `e2fbba01`, after the owner's
`ef37c9dc`; the owner chose (A), msg `86feb521`: *"Poll: e2fbba01-6c4d-4218-a345-446bf0c98096
Answer: A — All 10, topics 1 to 4 in the first release"*.

All 10 topics below are the content plan; topics 1-4 are the first release, about 10
sentences each. Each topic has tables in all 7 languages, every expression with all its conjugations and forms (D13; the suggestion named present, past and future).

| # | topic | verbs |
|---|-------|-------|
| 1 | Greetings and introductions | to be, to have, to be called |
| 2 | Numbers, time and dates | to count, to start, to end |
| 3 | Family and people | to live, to know, to love |
| 4 | Food and drink | to eat, to drink, to want, to order |
| 5 | Shopping and money | to buy, to pay, to cost |
| 6 | Directions and travel | to go, to come, to take, to find |
| 7 | Home and daily routine | to wake up, to wash, to work, to sleep |
| 8 | Work and study | to do, to learn, to write, to read |
| 9 | Health and the body | to feel, to hurt, to need |
| 10 | Weather and seasons | to rain, to snow, to be cold or warm |

The table file names carry the topic: `csi-spl-polyglot/src/tables/<topic NN>-<expression>.json` (all forms in one file, D13).

## 5. Build and deploy

- `csi-spl-polyglot/` holds its own `package.json` (Vue 3, Vite, `@headlessui/vue` as the WUI
  switcher uses), `vite.config.ts` with `base: '/polyglot/'`, and tests (vitest).
- The WUI deploy copies `csi-spl-polyglot/dist/` into the hosting output under `polyglot/`
  (one step next to the existing blog and docs sync steps), so `spool-hub.ai/polyglot` is the
  same Firebase site: no new domain, no new route service. Deploy dev, then prd (fleet rule).
- CI: the job `polyglot-suite` of `.github/workflows/10_ci-quality.yml` runs the unit tests,
  typecheck, build and browser check when a `csi-spl-polyglot/` file changed (part `polyglot` of
  `csi-spl-orc/src/bash/scripts/ci-doc-only.sh`) and on every full gate.
- The Firebase CSP of the site applies; the page loads nothing from outside the site.

## 6. Build rows

| row | what | kind | vendor (by the split) |
|-----|------|------|-----------------------|
| P1 | App skeleton: Vite + Vue 3, copied switcher as From/To pickers, swap, localStorage pair, the split view of D8, row-completeness test; the 2 tables with the English source and placeholder translations marked `TODO` | simple_coding | claude |
| P2 | Translations of the 2 topic-1 tables of P1 into bg, fi, sv, ru, de, nl; GCT check; report committed | i18n | agy |
| P6 | First release content: topics 1-4 of section 4.1 (every expression with all its conjugations and forms, D13), English source + agy translations + GCT check, one lane per topic | i18n | agy |
| P7 | Dimensions dropdown of D14 and the first dimensions' content, after the owner answers Q5 | complex_coding | claude |
| P4 | Google ads, after the owner answers Q3 | simple_coding | claude |
| P5 | Dynamic dropdowns of D11, after the owner answers Q4 | complex_coding | claude |
| P3 | Deploy step: dist copied under `/polyglot/` in the WUI hosting output; dev, then prd | simple_coding | claude |

P2 waits on P1 (`After:`), P3 waits on P1. P1 ships no table to users until P2 has landed:
the deploy (P3) checks that no value is `TODO`.

## 7. Open questions (asked as polls when the row needs them)

- Q1: Public page or members only? This spec reads "start small" as public and static (D7).
- Q3: Google ads (D9): which product (AdSense or other) and account, where on the page, and
  the consent banner EU visitors need before ads load. The site's Content-Security-Policy
  (`csi-spl-wui/firebase.json`) allows scripts from the site only, so ads need a CSP change for
  the `/polyglot` path; that change is part of P4.
- Q4: Dynamic dropdowns (D11): where the values come from (JSON files fetched from the site,
  a spool-hub API, or translations made on demand), which parts of a conjugation can change
  first, and whether a fetched value needs the same GCT check before it shows.
- Q5: Dimensions (D14): which dimensions ship first (grammatical, associations, etymological),
  what each one shows, and who writes or checks its content (agy drafts, GCT checks text;
  etymology needs sources).
- Q2: Later steps (exercises that hide one column, more tenses and verbs,
  audio): not in this spec; a new section when the owner asks.
