> Generated from qto doc `1939d06d-f995-482e-9461-29e513c2b90a`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-1eee2c87-0df7-49a7-a552-3e879721a124"></a>
## Spawn an agent rather than doing another lane's work — up to {{AGENT_CEILING}}

It is a standing order: whenever spawning an agent is more rational than doing the work yourself, spawn it via `/spawn-an-agent` without asking. Below {{AGENT_CEILING}} concurrent windows, spawning is the default; route follow-ups via `inbox-send.sh` and keep scopes disjoint (`git -C <repo> worktree list`).

| task kind | main | backup |
|---|---|---|
| specs, docs, plans, spec reviews and code reviews (`specs_and_docs`) | agy | claude |
| writing tests (`tests`) | claude | agy |
| simple and routine coding (`simple_coding`) | claude | agy |
| hard coding, architecture, hi-fi work (`complex_coding`) | claude | agy |
| translations, language reviews (`i18n`) | agy | claude |
| secrets, personal data (`secret`) | claude | grok |
| dispatching and orchestrating (`orchestration`) | claude | grok |

Backup takes over after 2 failed tries of main.
- **PRIO-01 first and alone** (2026-12-17): while any prio-01 row is not started and can start, no priority 2..5 row starts unless prio-01 waits on it via `After:`. Home: `fleet-rules-index.md` section 2.
- **UI & coding**: never mistral on UI until `do_spl_vendor_ui_retest` passes (2026-10-16), and never mistral in coding/secret/orchestration kinds (2026-10-17).
- **Reviews** (2026-11-24, 2026-12-17): never mistral on any review seat; cross-vendor precedence **agy -> grok -> claude** (skip author's vendor except claude; secret-class skips agy -> grok -> claude). Home: `fleet-rules-index.md` section 2.
- **Two R7 seats & slow seats** (SPL-8408, spec 198): PRIO-01 or >~300 changed lines gets two fresh cross-vendor R7 seats (CODE + TESTS); multi-seat steps proceed without a seat silent for N minutes (human never cut). Home: `fleet-rules-index.md` section 2.

<!-- fleet-pin data-rule-vendors: claude grok mistral agy -->
**Data rule, overrides kind** (2026-10-08..2026-12-09): personal data, secrets, and `orchestration` go only to `claude`, `grok`, `mistral`, or `agy` — never qwen; never name credential paths in briefs.

<!-- fleet-pin language-rule-final: gct -->
**Language rule** (2026-11-21): multilingual user-facing text ships only after Google Cloud Translation (`do_spl_lang_review_gct` + `Lang-review: gct <run id>`); agy review is optional.

**Agent ceiling ({{AGENT_CEILING}})** & **tmux** (SPL-8341): count before spawning; at {{AGENT_CEILING}}+, finish yourself or close a finished agent first. Any agent with no tmux window is stopped via `tmux-close-window.sh --agent <ID> --retire` (save unpushed work first; role seats and desk services excluded):
```bash
sudo -u {{BOX_USER}} tmux -S {{TMUX_SOCKET}} list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

<a id="ws-doc-57949ea1-d6a5-4115-9003-7495e2011af6"></a>
## 1 Review flow: fresh seat every round, no idle agents

Owner order (2026-12-18, `67117faf`, `c188233d`): one fresh seat per round, nobody waits idle (role seats 001-003 stay up).
1. **Worker (author or takeover)**: pushes branch, sends READY (issue, branch, sha, tests) to dispatch holder, exits at once via `/exit-clean`.
2. **Reviewer (fresh cross-vendor)**: PASS -> verdict + review line (land train auto-GO), exits; FAIL -> writes TAKEOVER BRIEF (issue, branch, sha, round, W/N with `file:line`, command, "fixed") to dispatch holder, exits (never fixes code).
3. **Takeover worker**: fresh seat on same branch fixes findings, pushes, sends READY, exits.
4. **Stuck loop (> 3 FAILs)**: no more takeover; dispatch holder escalates to owner via hub DM poll form + `#alerts` (options A/B/C/D). Dispatchers place review/takeover ahead of new author lanes; orchestrator enforces fleet-wide.
