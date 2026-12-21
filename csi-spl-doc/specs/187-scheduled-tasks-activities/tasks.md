# Spec 187 tasks: Scheduled Tasks and Activities

Spec: [spec.md](spec.md) v0.15 (Decided). The rows, their files, done tests
and red controls are in spec section 9; their binding contracts in 9.1. This
list only orders them and tracks their state. Epic SPL-2398; spec issue
SPL-6067.

| task | row | depends on | kind | state |
|---|---|---|---|---|
| T001 | S1 rdb + store | — | `complex_coding` | done (d8b847017, SPL-6560) |
| T002 | S2 grammar `idle:` / `changed:` | — | `simple_coding` | done (6a8907804, SPL-6568) |
| T003 | S3 hub runner + fixed actions | T001 | `complex_coding` | done (f585499ae, SPL-6784) |
| T004 | S4 event triggers + chains | T003 | `complex_coding` | done (SPL-7346) |
| T005 | S5 agent action + caps | T003 | `complex_coding` | done (SPL-7446; store `TaskAgentRuns`, 9.1.1) |
| T006 | S6 two levels (`t1` admins, default caps) | T001, T003 | `complex_coding` | done (SPL-7515) |
| T007 | S7 workspace routes | T001, T003 | `simple_coding` | done (SPL-7344) |
| T008 | S8 wui (then agy for the locales) | T007, T011, T012 | `simple_coding`, `i18n` | done (8459450071 + bd2b8189d0, SPL-7559; locales by GCT; S8b, SPL-7668: the SPL-7560 reads are wired: the Instance view's per-workspace usage table, and the client read of a topic's or a message's stored labels, `tasks('labels', kind, id)`. Open follow-up: label chips UI on topic/message: not built; client read ready) |
| T009 | S9 e2e | T008 | `tests` | done (72a5534e8, SPL-7603; `csi-spl-wui/tests/e2e/scheduled-tasks.test.mjs` on the mock bundle) |
| T010 | S10 docs | T003-T008, T011, T012 | `specs_and_docs` | done (SPL-8871; `csi-spl-doc/doc/help/scheduled-tasks.md` and its copy in `csi-spl-wui/src/public/help-md/`) |
| T011 | S11 labels on topics and messages | T002 | `complex_coding` | done (SPL-7443; grammar 1.9, rdb 0361) |
| T012 | S12 cron trigger | parser: —; store and runner part: T003 | `simple_coding` | done (parser 4fc040744, SPL-6571; store and runner part S12b, SPL-7343) |

Parallel now: T001, T002 and T012's parser. T011 after T002 (both edit
grammar 1.7). After T003: T004, T005, T006, T007 and T012's runner part in
parallel. The owner answered Q1-Q11 (spec 1.1.2); nothing is open.
