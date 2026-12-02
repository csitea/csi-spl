# Spec 193 row B2: codex skills, and the red-control gate

Row B2 of [spec 193](spec.md) section 5.2 (`tests`, issue SPL-7035). This
page holds the behaviour changes of the row; `spec.md` stays as decided.

## 1. The skills reach codex: `~/.codex/skills`

Owner answer Q2 A (t1 `b1ec7ce2`, msg `70b8c145`): the skills live in the
repo, under `csi-spl-orc/src/bash/features/spawn-agents/assets/skills/<name>/SKILL.md`,
and are rendered for each vendor. Codex reads `~/.codex/skills/<name>/SKILL.md`;
until this row no step wrote it, so a codex seat had none of the fleet skills.

| where | what changed |
|---|---|
| `csi-spl-orc/src/bash/features/spool-install/install.sh`, step 5b | `CODEX_SKILLS=1` when `--cli` names `codex` or `~/.codex` exists. The dry-run plan line names `~/.codex/skills`; the renderer (the `EOF_PY` heredoc) takes a 12th argument, `codex`, and adds one job per skill into `~/.codex/skills/<name>/SKILL.md`. |
| `csi-spl-orc/src/bash/run/spl-skills-refresh.func.sh` (`do_spl_skills_refresh`) | per user, `codex=1` when `~/.codex` exists; the dry run copies `~/.codex/skills` into its scratch tree; the renderer, which it reads from `install.sh` at run time, gets the same 12th argument. |

What stays the same: the renderer's rules. A rendered file carries the
`<!-- spool-install: sha256=... -->` marker; a file with no marker is left
alone and named; a hand-edited marked file is left alone (`--force-skills`
overwrites it). Commands (`assets/commands`) do not go to codex, as they do
not go to agy, vibe or grok. A home with no `~/.codex` gets nothing.

Tests: `csi-spl-orc/src/bash/tests/spl-skills-refresh.tst.sh` case 10 (a
home with `~/.codex` gets every skill, one without gets none; control: the
renderer with its codex branch removed leaves `~/.codex/skills` absent), and
`csi-spl-orc/src/bash/features/spool-install/tests/test-y5-adopt.sh` (counts
the skills dynamically, unchanged).

Rollout: none in this row. `DRY_RUN=0 ./run -a do_spl_skills_refresh` runs
once on each box after all rows B1..B7 have landed (spec section 5.3).

## 2. T1: `red-control-in-commit` and `do_spl_red_control_check`

The skill (`assets/skills/red-control-in-commit/SKILL.md`) asks for one
pair of lines per changed test file in the commit body:

    Red-control: <test> on <planted defect> -> rc=<n> failed=<n>
    Green: <test> -> rc=0 passed=<n> failed=0 skipped=0

`cd csi-spl-orc && ./run -a do_spl_red_control_check`
(`csi-spl-orc/src/bash/run/spl-red-control-check.func.sh`) reads the
outgoing commits (`RED_CONTROL_RANGE`, default `origin/master..HEAD`; one
sha checks one commit). A commit that adds or changes a test file
(`*.tst.sh`, `test-*.sh`, `*_test.go`, `*.test.*` / `*.spec.*` in js, mjs,
cjs, ts, mts; never a `*.inc.sh` helper) needs, for every such file, a
`Red-control:` line and a `Green:` line that name it (a Go test may be
named by its package dir, `store/`). It is refused, exit 1, when one is
absent or vacuous:

- a red with `rc=0`, `failed=0`, or either count left out;
- a green with `rc` not 0, `failed` not 0, `skipped` not 0, `passed=0`, or
  any of the four counts left out.

The counts are read after the line's last `->`, so a defect text that
says `rc=0` does not count, and each is a whole `key=<digits>` word
(`not_skipped=0` or `skipped=0/2` is no `skipped=0`). A line names
`a.tst.sh` only when the name ends there (`a.tst.sh.old` does not).
A commit with no test file is `n/a`; a root commit is checked too. The action reads git only. It is not
in the pre-push hook: promoting it waits for the 14-day re-measure (spec
section 5.3). Test: `csi-spl-orc/src/bash/tests/spl-red-control-check.tst.sh`
(15 cases, 8 mutant controls).

## 3. T3: `e2e-no-swallowed-waits`

A skill only (`assets/skills/e2e-no-swallowed-waits/SKILL.md`), shared with
the i18n kind: no `.catch(() => null)` on a `waitFor*`, stop at the first
navigation error, run on the generated bundle (never `nuxi dev`), and n = 3
repeats of a new case before it is called green.
