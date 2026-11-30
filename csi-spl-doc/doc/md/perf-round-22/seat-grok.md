# Perf round 22 grok seat

Verdict: **PASS** on `06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e` (plan v0.1). No defect. Notes N1 to N6 do not change the verdict. Issue SPL-6841. Epic SPL-2402. Spec `csi-spl-doc/specs/027-spool-performance`. Panel seat g-571, grok. This file signs only that sha.

The plan proposes 0 rows. Under rulebook 4.1 that is right: the one built candidate is dropped with a named tree, a named method and n, and it is slower on the cold deep link. No perf-shaped input is both unserved and unaccounted (check 3).

## 1. The sha read

`git log -1 --format='%H %cI %s' 06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e` printed:

```
06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e 2026-11-30T02:37:06+01:00 docs(p22-plan, SPL-6841): perf round 22 plan v0.1 on 88476e245: 0 rows; the CSS-only preload map is built, timed and dropped (-5.1 KB initial, +736 ms on a cold deep link)
```

`git ls-remote origin refs/heads/master refs/heads/review/c002-perf-round-22-planner refs/heads/review/c002-perf-round-22-grok-seat` printed two lines and no grok seat ref:

```
992e73a49c8043117d4fb4c521f7546d0b81b781	refs/heads/master
06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e	refs/heads/review/c002-perf-round-22-planner
```

Files read at `06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e`: `csi-spl-doc/doc/md/perf-round-22-plan.md` (197 lines) and `csi-spl-doc/doc/md/perf-round-22/editor.md` (267 lines).

## 2. Check 1 — slug p22 unused since W

Window commit, plan lines 38-42. `git log -1 --format='%H %cI %s' 88476e245d69c9620a9c6a96cabb067a67ac625e` printed:

```
88476e245d69c9620a9c6a96cabb067a67ac625e 2026-11-30T02:03:55+01:00 docs(p21-plan, SPL-6813): perf round 21 closed: p21-02 59c6b8009 and p21-01 871194f1a landed and served, grok R7 PASS each, retro written
```

The newest `docs(p21-plan` on `origin/master` is later (`42f3d4c24c23fbd273fd45ca74612d70aa244fd7` at `2026-11-30T02:06:30+01:00`). Rulebook 5.3 says later reads use the recorded W, so W stays `2026-11-30T02:03:55+01:00`.

```
git log origin/master --since="2026-11-30T02:03:55+01:00" --oneline -E --grep='\(p22-' | wc -l
```

printed `0`, and the log lines were empty. The same log with `--grep=p22-` and no `-E` also printed `0`.

```
git ls-remote origin | grep -E 'p22-[0-9]{2}|perf-round-22'
```

printed one line:

```
06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e	refs/heads/review/c002-perf-round-22-planner
```

Nothing else. No `p22-<NN>` row branch.

## 3. Check 2 — each drop and left-out has sha, method and n

One tree. `git diff --stat 871194f1aee52ce361ca86179902c203bf8a287b 88476e245d69c9620a9c6a96cabb067a67ac625e -- csi-spl-wui` printed nothing.

Remeasure, n=1, of CI's own bundle. `gh run view 46329503062` printed `conclusion success`, `headSha 871194f1aee52ce361ca86179902c203bf8a287b`. The artifact `wui-mock-bundle` was not expired. `python3 --version` printed `Python 3.13.5`. Budgets file taken from that same sha. Command:

```
python3 csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub <artifact> --budgets <budgets of 871194f1a>
```

printed, exit 0:

```
DOC 200.html 3 chunk(s) gzip 153.2 KB
DOC index.html 103 chunk(s) gzip 345.9 KB
ROUTE ci_costs_route_gzip_kb 3 chunk(s) gzip 11.5 KB raw 31.4 KB
PASS ci_initial_gzip_kb 153.2 <= 155
PASS ci_home_gzip_kb 345.9 <= 352.1
PASS ci_costs_route_gzip_kb 11.5 <= 12
perf-budget bundle env=- tree=- n=1 hub=- wui=- PASS ci_initial_gzip_kb=153.2 ci_home_gzip_kb=345.9 ci_costs_route_gzip_kb=11.5
```

That matches editor section 2 (153.2, 345.9, 11.5). Arm B's generate and the phone probe were not repeated (NOT RUN: that is a second generate plus a timed browser run; this seat writes no code). The plan already names the method, the tree and n for those.

| item | sha | method | n | this seat |
|---|---|---|---|---|
| CI initial / home / costs | `871194f1a` (WUI of `88476e245`) | `perf-budget.py bundle` on wf 10 artifact `46329503062` | 1 | remeasured, same numbers |
| CSS-only map, bytes | scratch of `88476e245`, arm A matched CI | two generates, `perf-budget.py bundle` (editor 3.3) | 1 each arm | NOT RUN (no second generate) |
| CSS-only map, time | same two builds | phone probe, editor 5: `/` rail 4410 -> 4374 ms (n=11); cold `/channel/lobby` 6311 -> 7047 ms, 12 of 12 B above A's slowest | 11 and 12 | NOT RUN (no probe) |
| p21 input 3, first send | CI chunk named in editor 6; dev loads in editor 4 | prefetch after the rail | bytes n=1; loads n=5 | NOT RUN; labeled |
| p21 input 4a, layout parts | p21, computed | p21 editor 3 | computed, not a new n | NOT RUN; plan says not re-measured |
| p21 input 4b, `spool-client.mjs` | box build of `88476e245` | sourcemap sum, editor 3.1, 6,002 B gzip | 1 | NOT RUN; "no per-method cut" is stated |
| vue-router devtools | same build | cut of the devtools lines -> 0 B | 1 | NOT RUN; labeled no gain |
| no map at all | computed on CI entry text | editor 3.2, -7,191 B | computed | NOT RUN; labeled computed |
| narrower map | none | not built | none | labeled unmeasured (plan line 161) |
| `basis.metrics.ci_initial_gzip_kb` 151.9 | `871194f1a` budgets file | the key is 151.9; CI reads 153.2 | doc, n=1 CI | value confirmed on that sha |
| hub reads | dev build `5.1.2` sha `871194f1` | `do_spl_wui_perf_first_load_net`, editor 4 | 5 | NOT RUN (live dev probe) |
| `/build.json` twice | same | editor 4 | 5 | NOT RUN |
| costs route 11.5 of 12.0 | `871194f1a` | `perf-budget.py bundle` | 1 | remeasured |
| p21 input 5 | none | not perf | - | labeled |
| p20 left-outs | pointer | p20 plan section 6 and p21 plan section 6 both exist (`## 6. Left out`) | - | pointer checked, bodies not re-read |
| field p75 | none | not read; needs an admin sign-in | - | labeled not read |
| spec 027 `tasks.md` | same file on `88476e245` and on `origin/master` (`git diff --stat` empty) | read the table | - | see check 3 |

`git show 88476e245d69c9620a9c6a96cabb067a67ac625e:csi-spl-wui/nuxt.config.ts | sed -n '741,752p'` is the `build:manifest` prefetch hook. `sed -n '903,934p'` is `$client.build` (rolldown, terser, sourcemap). `git grep -n resolveDependencies 88476e245d69c9620a9c6a96cabb067a67ac625e -- csi-spl-wui/nuxt.config.ts` printed nothing. The filter is not in the tree. Plan line 99 cites that range as the `$client.build` site the scratch change uses. That matches editor 3.3.

## 4. Check 3 — a 0-row plan under 4.1

Yes. The dropped candidate (plan line 99) has a baseline on one sha, a byte measurement (n=1 each arm) and a time measurement (n=11 and n=12) that shows a loss (median +736 ms against about 5 ms of wire). Rulebook 4.1 says a no-gain row is dropped with that measurement.

`csi-spl-doc/specs/027-spool-performance/tasks.md` (unchanged from `88476e245` to `origin/master`): T010-T040, T120-T125 and T130 are done; T060 is dropped with numbers; the open rows are owner decisions D1-D6 (T050, T070, T080-T110). None is a lane row. The plan says that (line 90 and editor 6). The WUI initial JS budget is measured (153.2 of 155, n=1, remeasured here). Hub call counts are measured (5 distinct reads before the rail, n=5). Per-call hub latency is not in that table; see N3. It is named, not silent.

## 5. Check 4 — dist hygiene

The sweep reads tracked files. This file was added to the index, then from `csi-spl-iac`:

```
./run -a do_check_dist_hygiene
```

printed, exit 0:

```
ok - non-Csitea org or bank reference
allowed - personal name: 9 line(s) = the owner-approved gcp_account_owner_email key in csi-spl-cnf
ok - personal name
allowed - literal OS user / box / AD id: 4 line(s) = the owner-approved box_owner_user / box_agent_user keys in csi-spl-cnf
ok - literal OS user / box / AD id
ok - personal home directory
allowed - owner mail address or domain: 6 line(s) = the owner-approved gcp_account_owner_email key in csi-spl-cnf
ok - owner mail address or domain
ok - hidden workspace or private literal (SPL-1874)
ok - retired relay estate (SPL-1910)
ok - no tracked .vibe/ dir
INFO distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/g-571
```

Exit 0.

## 6. Notes

N1. Plan lines 27-29 quote rulebook 4.4 as `perf 27 refactor 118 perf-share 18.6% under-20` on `d3c16354c`, and the same on `42f3d4c24`. The rulebook command, re-run on `d3c16354c`, on `42f3d4c24` and on `origin/master`, printed `perf 27 refactor 117 perf-share 18.8% under-20`. The floor verdict is still under-20 (5 x 27 is 135, which is under 27 + 117). The window is `14 days ago`, so the count moves. Not a defect.

N2. Plan lines 23-25 and 161 leave the narrower map unbuilt and say the holder may ask for it. Editor 6 calls it an input for the next planner. It is labeled unmeasured. Not a row, and not a defect.

N3. Editor 4 records rail time (median 2476 ms, n=5), request counts and wire KB (api before the rail: 5 / 9.1 KB). It does not record per-call hub latency. The leave-out (plan line 163) is the count: five different reads, no duplicate. This seat did not re-run that live probe. Not a defect: the input is accounted, and no latency number is claimed.

N4. Home headroom 6.2 KB is 352.1 minus 345.9, which the remeasure printed. The layout parts themselves stay p21's computed figures (about 0.7 KB plus at most 2.5 KB, p21 plan section 6). Plan line 156 says those p21 numbers were computed and were not re-measured. Not a defect.

N5. `lane-map.sh --check csi-spl-doc/doc/md/perf-round-22/seat-grok.md --agent g-571` exited 4. It printed that no live lane lists this path, and that 3 lanes record no files. Those titles are two rotate seats and one file-card seat. None lists this path. This file is the one this brief assigns.

N6. The plan has no section 4. Round 21's section 4 is "Per row", and this round has 0 rows. Not a defect.

## 7. Defects

No W item.
