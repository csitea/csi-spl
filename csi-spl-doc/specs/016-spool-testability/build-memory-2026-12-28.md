# Memory and CPU of the type check, the hub test compile and the browser tests (SPL-9921)

A measurement and a proposal: nothing is changed by this note. It extends
[spec 071 section 11.2](../071-box-runtime/spec.md) (the memory limit of a
lane) with the steps that were not measured yet.

## 1. The verdict

| item | change it? | to what | expected gain | risk |
|---|---|---|---|---|
| type check heap limit (4096 MB) | no | - | 3072 MB would save 0.1 GB and no CPU | 2048 MB dies of a full heap each time |
| `internal/hub` tests: split the package in two | no | - | 0.2 to 0.4 GB less at the peak | about 30 to 180 CPU seconds more per change of `hub`, because both halves compile the shared helpers |
| `internal/hub` tests: the fakes that embed the whole store | yes, as its own issue | a few shared fakes with a replaceable function per method, in place of about 50 types | about 0.08 GB and 1.8 CPU seconds per fake removed; at most about 2.5 GB and 80 CPU seconds per compile (an estimate, section 5.3) | medium: many test files change, and a fake that no longer replaces its method makes its test prove nothing |
| browser tests in CI | no | - | a shard runs its files one after another, so there is no browser to take away | - |
| browser tests on a box: 2 runs at once (`E2E_LOCAL_SLOTS`) | no | - | 1 run would save 1.1 GB and about 0.6 of a core while it runs | the second run waits up to a whole run, and the same work then took about 1.5 times the CPU seconds |
| `check:generate-heap` | yes: call it once a week in CI | a scheduled job on a hosted runner | a leak in the page build is seen within a week, not at the next out-of-memory build | about 2 to 3 minutes of runner time a week, none on a box |

Which of the two a change would save: the type check, neither; the hub test
compile, both, but only through the fakes; the browser tests, memory (their
CPU grows to fill what is free, section 4).

## 2. How it was measured

- A 16-CPU, 62 GB box, 2026-12-29 (the night after 12-28), tree `d551161ac5`,
  Go 1.26.10, Node 22.24.0. One measured run at a time, `nice -n 19`, started
  only while the 5-minute load was under 16, each in its own scope at the lane
  limits (8 GB soft, 12 GB hard).
- `anon` is the highest `memory.stat` anon of the scope, read every 0.5 s;
  `peak` is `memory.peak`, with page cache; CPU seconds are the scope's
  `cpu.stat`; load is the 1-minute load averaged over the run. Two values are
  the two runs. No run in the tables had more than 0.1 s of memory stall.
- The load is other work on the box: it moves the wall times and, less, the CPU
  seconds. The anon figures hardly depend on it.

## 3. The type check

`pnpm run typecheck` with `--max-old-space-size` at the limit:

| limit | result | wall | CPU | anon | peak | load |
|---|---|---|---|---|---|---|
| 4096 MB (today) | 2 of 2 pass | 178 / 117 s | 208 / 145 s | 3.29 / 3.27 GB | 3.44 / 3.43 GB | 18.6 / 17.7 |
| 3072 MB | 2 of 2 pass | 190 / 94 s | 224 / 144 s | 3.21 / 3.18 GB | 3.32 / 3.33 GB | 25.8 / 10.4 |
| 2048 MB | 0 of 2: heap full | died at 82 / 67 s | 132 / 127 s | 2.31 / 2.34 GB at its death | 2.51 / 2.41 GB | 12.9 / 8.9 |

The 2048 MB rows say only that it does not fit; they are no measurement of a
whole run. This agrees with the
[earlier note](ci-typecheck-heap-2026-11-05.md) (about 2450 MB live, 2048 MB
failed 3 of 3). The heap needs what it needs: a lower limit saves nothing.

## 4. The browser tests

One shard as CI runs it: `E2E_SHARD=1/8`, 68 files, on a hosted 4-CPU runner
(run 52439753222, a throwaway branch). The runner starts the files of a shard
one after another, so "one browser fewer" does not exist inside a shard. What
can be one fewer is the number of runs at once on a box (`E2E_LOCAL_SLOTS`,
default 2), so that is the second row: shards 1 and 2 side by side.

| what | wall | CPU | anon | anon + shared | peak | load (avg / highest) |
|---|---|---|---|---|---|---|
| one shard | 1781 / 1950 s | 2820 / 3273 s | 1.65 / 1.51 GB | 1.71 / 1.58 GB | 2.24 / 2.13 GB | 4.1, 3.9 / 10.2, 10.3 |
| two shards at once | 1742 / 1790 s | 3737 / 4007 s | 2.80 / 2.63 GB | 2.92 / 2.75 GB | 3.59 / 3.41 GB | 6.8, 6.5 / 12.9, 10.5 |

- The second run costs 1.1 GB and takes no longer. Two shards at once use about
  2.2 cores, one uses 1.6; so one after the other, the same two shards would
  take twice the wall time and, if shard 2 costs what shard 1 does, about 1.5
  times the CPU seconds. Browsers use the CPU they find.
- Not measured cleanly on a box: Chrome moves itself out of the scope it was
  started in, into a scope of its own, so a lane's `memory.stat` misses most of
  the browser, and the lane limit does not hold it either. With
  `DBUS_SESSION_BUS_ADDRESS=disabled:` it stays (0 processes outside, 15
  before). On the runner none was outside. Whoever measures browsers in a scope
  checks this first.

## 5. The `internal/hub` test compile

### 5.1 What is large

The external test package `hub_test` is 585 files in one compile; with the 84
files inside package `hub` it is 669 test files, 129,344 lines, 5.25 MB, 1,882
tests. (`internal/hub` itself: 377 files, 100,524 lines.) `go test -run '^$'`,
so compile, vet and link, no tests, after a real change to the named package:

| case (`-race` and coverage unless named) | wall | CPU | anon | load |
|---|---|---|---|---|
| one test file changed | 96 / 152 s | 130 / 186 s | 4.48 / 4.38 GB | 7.6 / 14.3 |
| `hub` changed | 192 / 163 s | 253 / 214 s | 4.57 / 4.39 GB | 10.4 / 12.6 |
| `store` changed | 164 / 171 s | 230 / 229 s | 4.42 / 4.38 GB | 8.8 / 11.5 |
| `store` changed, `-p 2` | 137 / 148 s | 202 / 210 s | 4.45 / 4.42 GB | 6.9 / 8.2 |
| `store` changed, `GOGC=50` | 151 / 167 s | 266 / 284 s | 3.89 / 3.91 GB | 7.4 / 11.8 |
| `hub` changed, `-race`, no coverage | 149 / 159 s | 181 / 193 s | 4.60 / 4.62 GB | 12.6 / 20.6 |
| `hub` changed, neither (n=1) | 55 s | 199 s | 4.72 GB | 11.3 |

(The first run without `-race` also compiled every dependency for the first
time, 645 CPU seconds, so its times are left out; its anon was 4.76 GB.)

The peak is one process, the compile of `hub_test`: 4.4 to 4.8 GB resident and
102 to 161 CPU seconds in every row but `GOGC=50` (4.0 GB). The others are far under it: `hub` 1.4 to
1.8 GB, link 1.5 GB, `store` 0.9 GB, vet 0.7 GB. So:

- fewer compiles at once (`-p 2`) cannot lower it;
- neither `-race` nor coverage causes it. `-race` costs wall time: that compile
  took 33 s without it and 97 to 104 s with it, for about the same CPU;
- `GOGC=50` lowers it by 0.5 GB for 16 to 24 % more CPU. Not worth it: the peak
  is well under the 8 GB soft limit.

### 5.2 The trial: the package split in two

A throwaway copy (never committed), the tests divided over two packages of like
size, each with the helpers its tests need:

| case | wall | CPU | anon | load |
|---|---|---|---|---|
| half A, with `hub` changed | 118 / 163 s | 163 / 211 s | 4.15 / 4.07 GB | 7.7 / 10.2 |
| half B, after it | 89 / 189 s | 119 / 185 s | 4.08 / 4.22 GB | 8.8 / 21.8 |
| together, against 253 / 214 s undivided | 207 / 352 s | 282 / 396 s | 4.15 / 4.22 GB | |

Half the tests need over 90 % of the memory. Whatever is large is in both halves.

### 5.3 What it is: fakes that embed the whole store

About 50 test types embed `*store.Memory`, `store.Store` or `*store.Postgres`
to replace one or two methods. `store.Memory` has 847 exported methods, and Go
compiles a forwarding method for each of them, for every such type.

| case | wall | CPU | anon | compile alone | load |
|---|---|---|---|---|---|
| `hub_test` with every test function cut, helpers and fakes left | 108 / 109 s | 144 / 145 s | 3.49 / 3.57 GB | 3.5 / 3.6 GB, 74 / 80 CPU s | 11.1 / 11.0 |
| a package of 49 one-line fakes and nothing else (26 `*store.Memory`, 14 `store.Store`, 9 `*store.Postgres`) | 97 / 87 s | 109 / 105 s | 3.24 / 3.07 GB | 3.3 / 3.1 GB, 99 / 95 CPU s | 17.2 / 19.1 |
| 1 fake of `*store.Memory` | 7 / 6 s | 8 / 7 s | 0.24 / 0.23 GB | - | 12.3 / 9.4 |
| 13 of them | 24 / 24 s | 29 / 28 s | 1.11 / 1.13 GB | - | 11.9 / 10.2 |
| 26 of them | 37 / 42 s | 49 / 55 s | 2.24 / 2.25 GB | - | 11.1 / 10.9 |

49 lines of test code cost as much memory as 70 % of the whole package.
The cost grows in a line with the number of fakes: about 0.08 GB and 1.8 CPU
seconds each. The tests themselves add about 1 GB on top of helpers and fakes.

What this gives, as an estimate: with 5 such types in place of about 50,
`hub_test` would need about 2 GB, not 4.5, and up to 80 CPU seconds less. It is
the upper bound: the 49 fakes were measured alone, not taken out of the real
package, because the tests do not compile without them. The first step of that
issue is to convert some ten fakes and measure again; under 0.5 GB saved, stop.
A new test that needs a fake should reuse one from today on.

Measured in the real package (SPL-9957, tree `f88e49ab3f`, `hub` changed, `-race` and coverage, n=2, 25 CPUs, `GOMAXPROCS=4`, `-p 2`, 1 GB = 10^9 bytes): ten `*store.Memory` fakes made into one take the anon from 4.86 / 4.71 to 4.10 / 3.92 GB, 0.77 GB less, where the estimate for nine types fewer is 0.72; **no CPU gain was measured**: 210 / 195 seconds before, 233 / 176 after, where the estimate for nine types is 16 seconds less (load 16.7 / 14.9, then 15.6 / 15.8).

## 6. `check:generate-heap`

- Since SPL-9958 `.github/workflows/17_ci-generate-heap.yml` calls it once a
  week (Wednesday 02:33 UTC, hosted runner). A red run is the alert.
- When this was measured, nothing called it. `git grep generate-heap d551161ac5 -- .github
  csi-spl-iac csi-spl-orc csi-spl-utl csi-spl-cnf Makefile` finds nothing; only
  `csi-spl-wui/package.json`, the check itself, its probe and three unit tests
  name it.
- It passes today, 120 pages, on a hosted 4-CPU runner (run 52438256041):
  116 / 97 s wall, 267 / 230 CPU seconds, 3.55 / 3.63 GB anon, load 2.9 / 1.9.
- A weekly job costs that plus checkout and install (7 to 11 s): 2 to 3 minutes
  of hosted runner time a week, nothing on a box.

## 7. Runs that do not count

- The first Go batch changed only a comment, so Go took `hub_test` from its
  cache; and the first split did not compile, a fault of the splitting script.
  Both were done again; no number of theirs is used here.
- The first browser runs on the box: one file of the shard failed twice and
  Chrome was outside the scope. The runner's figures replace them.
