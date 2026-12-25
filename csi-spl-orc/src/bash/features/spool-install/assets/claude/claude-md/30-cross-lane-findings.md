> Generated from qto doc `2ba24040-dd42-4d60-9b08-e1a712fbe878`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-fa566d80-38af-4e0e-b0e8-0780e4238ccb"></a>
## A cross-lane finding states three fields

**Scope it narrowly or it becomes ceremony.** The trigger is *a finding that asks someone else to change something* — not status, not a question, not "here is what I did". The one-line test:

> **If your message would cause another agent to open a worktree, it states the version, the tree and the n.**

So a qualifying measurement carries three fields:

- **the version / config it ran under**
- **the tree or sha it ran on**: the receiver can only audit a claim if they can pin the tree and prove what it did and did not contain
- **n**: separates *demonstrated* from *suggested*. Six clean samples against a true rate of 2-in-6 happen ~9% of the time — that is evidence of a lower rate, never proof of absence.

**Claims about a FILE are not covered by those three fields — cite the command instead.** Do not write *"the README prints `--dataset-dir`"*; write *"`grep -c dataset-dir README.md` -> 3"*. If you will not run it, write *"I believe, unchecked, that…"*, which warns the reader. This matters most when **relaying** someone else's claim.

Both rules are one rule: **make claims that carry their own check.**

Corollary: a control that can only detect what someone guessed in advance — a `must_not_contain` ban list, a path filter, an allow-list — **cannot prove absence**. Any confident claim that something is NOT happening has to come from somewhere other than such a control.
