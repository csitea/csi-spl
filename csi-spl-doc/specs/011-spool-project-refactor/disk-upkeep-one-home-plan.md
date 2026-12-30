# Disk upkeep: one home, or one guide? A decision page

Spec 011, epic SPL-2380, issue SPL-10009. Documents only: this page changes no code and no cron line.
Every claim is about `origin/master` at `ead7520d64` (2026-12-30). "Tried" = run on a `git archive` copy of that sha,
with a fake crontab file and `DRY_RUN=1`, n=1. Sizes are the push gate's own count (`_ppd_size` in
`csi-spl-iac/src/bash/run/check-pre-push-diff-cap.func.sh`), which allows 200 lines a push.

**Recommendation: way C, plus one guide page. Three jobs: 28, 136 and 59 lines. No script moves.**

## 1. What is wrong today

The scripts live in two modules (`csi-spl-orc`, `csi-spl-utl`). That alone breaks nothing we could find.
What breaks is that **two cron lines have two installers each**, and the two do not agree:

| cron line | installer in `csi-spl-orc` | installer in `csi-spl-utl` |
|---|---|---|
| `box-disk-sweep` (deletes files) | `do_box_disk_sweep_install_cron` | `do_box_disk_guard_install` |
| `disk-headroom` (warns) | `do_check_disk_headroom_install_cron` | `do_box_disk_guard_install` |

Tried with the real lines of one box, whose sweep line says `BOX_SWEEP_RUNLOG_APPLY=0` (run logs are only planned, not deleted):

1. **`do_box_disk_sweep_install_cron` turns the deletion on**: `=0` becomes `=1`.
2. **`do_box_disk_guard_install` turns it on too**: it drops the setting, and `box-disk-sweep.sh` reads a missing one as 1.
   It drops an installed `BOX_SWEEP_SEAT_SCRATCH=1` the same way, which turns that step off.
3. **They undo each other**: a line the first has just written reads `differs` in the second's `--check`.
4. **A second `disk-headroom` line**: on that box the agent user owns it. The guard installer, run as the box user, adds another;
   run as the agent user, it adds a second sweep line.

What an operator gets wrong because of the two homes:

- `cd csi-spl-orc && ./run -a do_sweep_workdirs` and `cd csi-spl-utl && ./run -a do_box_disk_sweep` both end in `NOT found`.
  The repo-root `./run -a <action>` finds the module by itself (tried for one action of each module), but most disk commands in the guides `cd` into a module first.
- No guide names `do_box_disk_guard_install` (`git grep -c box_disk_guard -- csi-spl-doc/doc/md/guides` -> no output).
  It is the only installer of the `disk-growth` line. The tried box has no such line, so `disk-growers.sh` there says
  `no growth record`, and a "disk is filling" alert cannot name what grows.

No proof found of two *actions* that do the same thing: the worktree, `/tmp` and docker sweeps have
similar names, but their headers name different targets or different proofs. Headers read, not every line of code.

## 2. Three ways

| | A. move the scripts | B. front door in `csi-spl-utl` | C. repair the installers |
|---|---|---|---|
| what | 7 move jobs, then switch the cron lines, then remove the shims | C, the guide page, and one new action per duty that calls the old one | jobs 1 and 2 below |
| measured lines | 470 + 1227 + 989 + 772 + 1656 + 566 + 938 = **6618**, without test, doc and cnf edits; the last two jobs not measured | 28 + 136 + 59, and **210** for 13 forwarding actions, without their tests | 28 + 136 = **164** |
| jobs of 200 lines | at least 34 | 5 | 2, or 3 with the guide page (59) |
| risk for the live lines that delete | high: every sweep script changes its path under a running cron; in review one wrong path printed an error and still ended rc 0 | low: no cron line changes its script | lowest: no script and no path changes |
| what it leaves | nothing, at the end | two names for each duty | scripts in two modules |

The sizes of A are the second reviewer's (c-595, n=1, at `d676b6fb6b`); the rest was measured for this page.

**Why not A**: 34 or more reviewed changes to code that deletes files, and the seven measured jobs repair neither installer.
**Why not B's actions**: the front door exists. The root `./run` starts an action of any module. A forwarder under the *same* name breaks that
(tried: `FATAL action "do_box_disk_sweep" is defined in csi-spl-orc, csi-spl-utl`), so each would need a second name,
and must repeat the `@param` header or its flags are refused. We take only B's guide page.
**What C accepts**: the rule "every new disk action lives in `csi-spl-utl`" (developer guide, section 8) stays for *new* actions; the old ones stay where they are.

## 3. The jobs

**Job 1: an install never turns a deletion on (28 lines).** First, whatever way is chosen.
- Aim: `do_box_disk_sweep_install_cron` keeps the line's `BOX_SWEEP_RUNLOG_APPLY`; the env var still sets it; a line with none gets 1, as today.
- Files: that action, `run-log-sweep.tst.sh` (both `csi-spl-orc`), the incident runbook. Waits for: nothing.
- Red first: install with 0, install again, expect 0.
- Back: revert the commit. Installed lines do not change by themselves in either direction.

**Job 2: one installer per cron line (136 lines, most of them deleted).**
- Aim: `do_box_disk_guard_install` installs, checks and removes only `disk-growth`; the other two lines keep their `csi-spl-orc` installer.
- Files: that action, `box-disk-guard.tst.sh` (both `csi-spl-utl`), `cron-no-stack.md`. Waits for: job 1. SPL-8009 (time zone of the growth line) edits the same files: one after the other.
- Red first: a crontab with a sweep line at 0 keeps it byte for byte and gets no `disk-headroom` line.
- Back: revert the commit. Lines the old version installed stay and keep working.

**Job 3: one guide page (59 lines with its test).**
- Aim: one page, "Disk upkeep of a box": each duty with its action, run from the repo root; each cron line with its one installer and its one owning user.
- Files: a new page beside the other guides, a new test in `csi-spl-utl/src/bash/tests/`. Waits for: job 2.
- Red first: every action on the page is defined in exactly one module, and every cron tag has exactly one installer.
- Back: revert the commit; the commands in today's guides stay valid.

## 4. What happened in the scratch run

| job | red control | with the change | then, dry run on fake crontabs |
|---|---|---|---|
| 1 | old action, new test: 1 FAIL, "reinstall turned the deletion on" | `run-log-sweep.tst.sh` 25 PASS, 0 FAIL; `cron-tagged-line.tst.sh` ALL PASS | the real line keeps `=0` |
| 2 | old action, new test: 7 FAIL | `box-disk-guard.tst.sh` 0 FAIL | box user only, agent user only, empty crontab: each time one `disk-growth` line is added, nothing else changes |
| 3 | new test and page on the old tree: 2 FAIL (`box-disk-sweep` and `disk-headroom` have two installers) | 7 PASS: 28 actions, 6 cron tags | not a cron change |

`action-header-tags.tst.sh` and `param-required.tst.sh` also pass on the copy with all three jobs.

Edge cases:
- **A box that is dark now** keeps its lines and today's behaviour until somebody installs again. A guard install from an *old* checkout still does the harm of section 1: update the checkout first.
- **Two users own the lines.** An installer reads only its own user's crontab, so after job 2 the wrong user can still add a second line
  by hand (tried: `do_check_disk_headroom_install_cron` as the box user). Job 3's page names the owner; no code stops it.
- **An empty box** needs one install per line instead of one for three; the page lists them.

Not tried: any live crontab or `DRY_RUN=0` run outside the test files' own temp dirs; the crontabs of the other boxes, so
which user owns which line there is unknown; the whole module suites and the push gate on the three jobs; way A (the reviewer's run is cited);
the guide page's Qto document, which its lane must create or link like the other guides'.
