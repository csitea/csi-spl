# Review depth by file type: a short check for docs-only changes (SPL-8334)

Part of [spec 206](spec.md), delivery throughput, as F12. Epic SPL-2398,
issue SPL-8334, lane c-752. Owner HUM-10, poll f60b3046 answer A (msg
160688ee): "Both: lane count by real box load (6) and review depth by file
type (7)". Built as proposed to c-576 (msg a28998dd, accepted in eaf754b4).

## 1. Today (measured before the change)

Window 2026-12-10T~18Z..2026-12-17T~18Z, tree origin/master `03cc5c2105`
plus every origin `review/*` ref. Verdicts: prd db `messages`, a line
`review: <id>@<box> <vendor> PASS|FAIL <sha>` sent by that reviewer,
deduped on reviewer, box, sha and verdict (n=134). Class from
`git diff --name-only merge-base(origin/master, sha)..sha`. Time: from the
`fleet_asks` review ask whose reason is `placed: <reviewer>@<box>` to the
verdict.

| class | verdicts | PASS | FAIL | ask -> verdict p50 / p90 (n) |
|---|---|---|---|---|
| docs-only (`*.md`, `csi-spl-doc/`) | 10 | 6 | 4 | 36 / 538 min (10) |
| cnf-only (`csi-spl-cnf/`) | 0 | 0 | 0 | - |
| tests-only | 6 | 6 | 0 | 27 / 118 min (6) |
| code | 113 | 79 | 34 | 47 / 350 min (102) |
| sha not local | 5 | 3 | 2 | - |

- The 4 docs-only FAILs were all on spec files and were design findings
  (spec 205: lock-order deadlocks reproduced on a throwaway PostgreSQL;
  spec 207: counts and a named test). The 6 other docs-only verdicts
  (guides, help pages, README, CLAUDE.md wording) were 6 PASS, 0 FAIL
  (n=6: suggested, not demonstrated).
- Landed on master in the window: 482 commits, 65 touch only `*.md`, 7
  only `csi-spl-cnf/`.
- The docs-only land path (rounds-rulebook 2.7.3: land first, a post-land
  R7 within 1 h) never completed: the holder box's `automation.log` held 0
  POSTLAND rows ever; its 6 `docs-only` lines were all refused, 5 of them
  rc 7 "author c-NNN@<box> has no brief on this box" (the author on one
  box, the dispatch holder on the other). The R7 path reads the other
  box's review-verified note for that (F2, rows R05 / R06); the docs-only
  path did not.

## 2. The change

One cnf switch, `env.box.review_depth.docs_only` in
`csi-spl-cnf/csi-spl/all.env.yaml` (`REVIEW_DEPTH_DOCS` overrides it for
one run): `short` or `full`. Any other value, or no key, is `full`.

With `short`:

1. **A cross-box author is verified, not held.** A `docs-only:` land
   request whose author brief is not on the holder's box waits for the
   author box's `review-verified:` note, as [7] of an R7 line does
   (`_spl_review_go_xbox`): the note's carried brief is hashed, then the
   owner-go check [4] reads it. The other box's verifier
   (`do_spl_review_verify`) sends that note for a `docs-only:` line sent by
   its own author of that box: `line=ok` (a docs-only request has no
   review log) and the author's lifetime brief.
2. **The post-land seat is a short check** when every path of every
   landed commit is a regular `*.md` file (no symlink, no gitlink) on the
   docs allow-list: under `csi-spl-doc/` but not its `specs/` or `src/`, or
   the repo's or a module's own `README.md`; never a path with a `tests`,
   `fixtures`, `skills`, `claude-md` or `rules` segment, nor any dot-dir
   segment (`.github`, `.claude`, `.specify`, `.agent`, `.gemini`,
   `.codex` and every other), nor an agent instructions name at any
   depth, in any case and with any dotted infix: `agent`, `agents`,
   `claude`, `gemini`, `qwen` or `skill` (`CLAUDE.md`, `CLAUDE.local.md`,
   `AGENTS.md`, `Agents.md`, `AGENT.md`, `Claude.md`, `AGENTS.override.md`,
   `GEMINI.md`, `QWEN.md`, `SKILL.md`; grok loads `Agents.md`, `AGENT.md`
   and `Claude.md` in every directory, codex `AGENTS.override.md`; a
   lower-case page such as `doc/help/agents.md` then gets the R7 seat too,
   the safe side) (a test fixture, a skill, a CLAUDE.md part, a spec-kit
   prompt or template, or an agent instructions file drives code or agents,
   R7 c-835 W1, c-304 W1, c-865 W1, c-882 W1). Then the LANDED note asks the holder for "a SHORT docs
   check seat": any vendor but the author's, it reads only the diff
   (`git show` of the landed commits), runs no test, target under 5
   minutes. It sends the same `review:` line; the line check passes a
   docs-only sha with no test in `ran:` (DOCS-ONLY), and its PASS logs the
   PASS row as before. A FAIL is still a revert plus a fix lane.
3. **Anything else keeps the full R7.** A landed spec file, a `*.md` off
   the allow-list, any other file type (a landed code revert, SPL-8186,
   writes the same POSTLAND row; a deleted code file), a symlink, or a
   commit git cannot read (an empty or failed `diff-tree`):
   the LANDED note asks for the cross-vendor R7 seat as today. Paths are
   read with `core.quotePath=false`, so a non-ASCII spec path is still a
   spec path (R7 c-272 W1, N1).

The deterministic gates are not new: the land gate runs hygiene,
owner-orders and commit-links on every push, and `lint-mdlinks` on the
touched `*.md` (`csi-spl-iac/src/bash/run/check-pre-push.func.sh`,
`check-pre-push-lint.func.sh`). What a docs-only request must be is
unchanged (rounds-rulebook 2.7.3: only regular `*.md`, `docs(<area>,
SPL-<n>)` subjects, no sign-off).

Not changed: cnf-only changes (0 reviewed in the window: nothing to decide
from, so they keep the full review), tests-only and code changes, the
PASS-before-land path, the pair of reviewers on high-risk code (F11,
SPL-8329).

Code: `csi-spl-orc/src/bash/run/spl-review-go.func.sh`
(`_spl_review_go_depth_on`, `_spl_review_go_seat_text`,
`_spl_review_go_seat_short_paths`, `_spl_review_go_docs`), `csi-spl-orc/src/bash/run/spl-review-verify.func.sh`
(`_spl_review_verify_docs`). Tests: `spl-review-go.tst.sh` case 55,
`spl-review-verify.tst.sh` case 13 (csi-spl-orc/src/bash/tests).

## 3. Measure, undo

- **Measure**: on the holder box, `cd csi-spl-orc && REVIEW_GO_REPORT=postland
  ./run -a do_spl_review_go`: POSTLAND-WEEK `lands=` (from 0) and
  `fail=` over `lands=` (target under 5 %, rulebook 2.7.3); the docs-only
  rc 7 refusals in `automation.log` (5 in the window above, target 0); the
  verdict table above re-run for the docs-only rows' ask -> verdict time.
- **Undo**: `docs_only: full` in the cnf (or `REVIEW_DEPTH_DOCS=full`): the
  LANDED note is today's text byte for byte, a cross-box docs-only author
  is held rc 7 at once, and the verifier reads no `docs-only:` line; both
  are tested (the RED CONTROLS of the cases above).
