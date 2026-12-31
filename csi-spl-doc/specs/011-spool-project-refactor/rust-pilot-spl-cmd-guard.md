# The Rust pilot: `spl-cmd-guard` behind `force-push-guard-hook.sh`

- **Issue:** `SPL-5392` (Epic `SPL-2402`)
- **Analysis it implements:** [rust-candidates-analysis.md](rust-candidates-analysis.md) v1.0, section 6.1 (the first item of "Start Slowly at Once"), 6.2 (fallback) and the measurable parts of 6.3
- **Status:** landed with `SPL_CMD_GUARD_IMPL=py` (the default) on every box. Shadow mode is the owner's go (section 4).

## 1. What the binary covers

`spl-cmd-guard` replaces the two Python cold starts the hook pays on every
agent shell call, and only those two:

| Part of the hook | Python today | `spl-cmd-guard` |
|---|---|---|
| payload extractor (claude, grok, qwen, agy shapes) | inline `python3 -c` in the hook | `spl-cmd-guard hook` (src/payload.rs, src/json.rs) |
| force-push matcher (every form in the header of `force-push-guard.inc.sh`) | `_FORCE_PUSH_GUARD_PY` | the same walk, same reason text (src/guard.rs, src/lexer.rs, src/pytext.rs) |
| kill-target matcher | `kill-target-guard.inc.sh` | the walk (separators, heredocs, wrappers, `bash -c`), `killall`, `xargs ... kill`, an untokenizable command, and the targets of `kill` and `pkill` (src/kill.rs, SPL-9601), reached only by `batch kill`: the hook still asks Python |
| heredoc-collision matcher | `heredoc-collision-guard.inc.sh` | ported (src/heredoc.rs, SPL-9601), reached only by `batch heredoc`: the hook still asks Python |
| the deny JSON of a refusal | `refuse()` in the hook | not covered (only refusals pay it) |

`batch kill` answers `0` (allow), `2<TAB><reason>` (refused, Python's text) or
`3`: Python judges. `3` is what `kill.rs` does not judge yet, never an allow:
`tmux`, `send-keys`, `send`, `ssh`, `eval`, `screen`, `su`, `runuser`, a text
that holds both `tmux` and `send`, a `kill` of a literal pid whose process the
binary cannot judge (below), and a `pkill` pattern with a regex operator other than `|` and
a leading `^` (Python searches with `re`; the crate has no regex engine). The
first stop on the walk wins, as in Python, so a refusal before a `3` stands and
one after it (`pkill 'x.*'; kill 1`) is Python's to give.

A literal pid is judged on the process table: `/proc`, or the made tree named by
`batch kill <root>`. As in Python, a pid no process has is allowed, and so are the
caller agent (`KILL_GUARD_SELF_PID`, else the nearest agent above the process) and
everything below it; `tmux*`, `cron*`, `systemd*`, `sshd*`, `init*` and any other
agent are refused. A pid counts only when `/proc` lists it, as in `ps`: a thread's
id opens there unlisted. The answer is `3` when the table cannot be read or holds
no process (not mounted), when a process's files cannot be read, when
`KILL_GUARD_SELF_PID` is no pid, and when one of the first two words of a command
line it must name holds a character outside printable ASCII: `ps` prints those by
the locale.

The matchers come over in five parts (SPL-9601); the hook asks neither new
matcher before part 5, so Python judges both on every box until then:

| Part | What | State |
|---|---|---|
| 1 | payload cap (exit 4), a hung binary is killed | on master |
| 2 | `batch heredoc`; then the word and digit tables of `src/pytext.rs` | on master |
| 3a | `batch kill`: the walk, `killall`, `xargs ... kill`, the third answer `3` | on master |
| 3b | the targets of `kill` (0, 1, a group, computed, not a pid, `-l`, `-s`) and the options and patterns of `pkill` | on master |
| 3c | a literal pid: the process table from `/proc` | lands with this line |
| 4 | `tmux`, `send-keys`, `ssh`, `su`, `eval`, `screen` | to do |
| 5 | the deny JSON and the cut-over: the hook asks Rust for all three matchers | to do |

`kill.rs` reads blanks with `pytext::is_space` and needs no word table: the only
`\w`-like tests of the Python kill matcher (`\b` around `tmux` and `send`) are
in the parts that answer `3`.

The crate is `csi-spl-orc/src/rust/spl-cmd-guard`: pure Rust,
`#![forbid(unsafe_code)]`, no dependency at all (so no `-sys` or `cc` crate,
nothing to fetch: `--locked --offline` always builds), toolchain pinned to
`1.100.0` in `rust-toolchain.toml`. It builds a static musl binary linked by
the toolchain's own `rust-lld`, so neither a box nor a CI runner needs a C
compiler (measured: an `strace` of a clean build runs only `rustc` and
`rust-lld`). Stripped size: 561,752 bytes with parts 1 to 3c (525,080 with 3b, 494,584 at the pilot).

Where it departs from section 6.1 and why: the tokenizer is a port of
CPython's `shlex` (posix, `punctuation_chars`), not a POSIX shell lexer,
because parity with the Python verdict is the pilot's success criterion; a
better lexer is a later, separate change.

## 2. The modes

`SPL_CMD_GUARD_IMPL`, else the first line of `spl-cmd-guard.impl` next to the
installed hook, else `py`. Any other value is `py`.

| Mode | Who decides | What else happens |
|---|---|---|
| `py` | Python, exactly as before | nothing; the one-word rollback |
| `shadow` | Python alone | `spl-cmd-guard` runs beside it; one TSV line per call to `$XDG_STATE_HOME/csi-spl/spl-cmd-guard-shadow.tsv` (mode 600; `SPL_CMD_GUARD_SHADOW_LOG` overrides): time, harness, `match=0/1` (`skip` when the binary left an oversized payload to Python), both verdicts, `py_ms`, `rust_ms`, and on a mismatch only, the command (`%q`, at most 2,000 chars) |
| `rust` | `spl-cmd-guard` | a missing or non-executable binary, a box with no `timeout` command, a timeout (`SPL_CMD_GUARD_TIMEOUT`, default 2 s; a binary that ignores its TERM is killed 1 s later), an exit other than 0/2/3 (so exit 4 and a crash too), or an rc-0 answer that is neither `NONE` nor `CMD:` falls back to the Python path, never to allow |

Verdict words in the log: `none` (not a shell call), `allow`,
`refuse:<reason>`, `unreadable`, `error` (the binary could not answer),
`oversize` (exit 4).

Exit codes of `spl-cmd-guard hook` (SPL-9601):

| Exit | Meaning | The hook in `rust` mode |
|---|---|---|
| 0 | `NONE` (not a shell call) or `CMD:<command>` (allowed) | goes on to the kill-target and heredoc parts |
| 2 | refused, the reason on stdout | refuses |
| 3 | the payload cannot be read | refuses (fail closed) |
| 4 | the payload is over 1 MiB (1,048,576 bytes, one final newline not counted) | Python judges |
| any other | the binary failed | Python judges |

## 3. Tests

| Test | Runs in | Proves |
|---|---|---|
| `cargo test` (23 unit tests) | CI `rust-suite` | lexer, JSON, extractor, matcher pieces |
| `csi-spl-orc/src/bash/tests/force-push-guard-hook-impl.tst.sh` | orc suite (stub binaries, no Rust) | the three modes, the impl file, every fallback of 6.3 row 3, the shadow log; RED control: a planted Rust allow is logged `match=0` |
| `csi-spl-orc/src/bash/tests/spl-cmd-guard-mode.tst.sh` | orc suite (stub binary) | `do_spl_cmd_guard_mode`: dry run, install with `--self-test` and `.bak`, py rollback, refusals |
| `csi-spl-orc/src/rust/spl-cmd-guard/parity/parity.sh` | CI `rust-suite` (real binary) | `force-push-guard.tst.sh` asked of the binary; `kill-target-guard.tst.sh`, `heredoc-collision-guard.tst.sh`, `test-y13-force-push-guard.sh` through the hook in `rust` and `shadow` (every shadow line `match=1`); the differential below; payloads of exactly 1 MiB, one byte more, empty, cut short and not UTF-8, in each harness shape; RED controls: one flipped verdict per matcher, planted allows and one misread payload are each caught |

The differential compares every verdict line, reason text included, between
the Python library (loaded in one process) and `spl-cmd-guard batch`:

| Corpus | n | refused | mismatches | where |
|---|---:|---:|---:|---|
| `force-push-guard.tst.sh` cases | 206 | 135 | 0 | `parity.sh`, every CI run |
| generated soup, seed 5392 | 20,000 | 3,595 | 0 | `parity.sh`, every CI run |
| generated struct, seed 5392 | 20,000 | 13,974 | 0 | `parity.sh`, every CI run |
| generated heredoc, seed 5392, `batch heredoc` | 20,000 | 293 | 0 | `parity.sh`, every CI run |
| `batch kill`: the commands `kill-target-guard.tst.sh` hands its `python3` | 102 | 32 (53 are `3`) | 0 | `parity.sh`, every CI run |
| `batch kill`: soup, struct and heredoc with kill words, seed 5392 | 60,000 | 20,618 (6,693 are `3`) | 0 | `parity.sh`, every CI run |
| `batch kill`: kills in heredocs and beside characters outside ASCII | 186 | 85 (20 are `3`) | 0 | `parity.sh`, every CI run |
| `batch kill`: generated targets of `kill` and `pkill`, made pids among them, seed 5392 | 20,000 | 8,959 (6,908 are `3`) | 0 | `parity.sh`, every CI run |
| one-off: the same, seeds 1 to 4 | 80,000 | 35,961 (27,571 are `3`) | 0 | measured once, 2026-12-31 |
| generated payloads, seed 5392 | 300 | - | 0 | `parity.sh`, every CI run |
| one-off: every distinct `Bash` command in the desk box's agent transcripts | 54,355 | 13 | 0 | measured once, 2026-11-13 (not in git: transcript content) |
| one-off: soup 300,000 + struct 200,000 | 500,000 | 191,442 | 0 | measured once, 2026-11-13 |
| one-off: payloads | 3,000 | - | 0 | measured once, 2026-11-13 |

For `batch kill`, `py-batch.py` runs the Python walk itself and prints `3` where
that walk first comes to a part `kill.rs` leaves, so all three answers are
compared; an allow in place of a `3` is a mismatch (RED control: `kill 1`,
`kill -- -1`, `kill` of the tmux server and of two other agents, `pkill -f`,
`killall`, `tmux send-keys`, `tmux kill-server` and `ssh` allowed, 10 of 10 caught).

Both sides judge one made process table (`corpus-gen.py tree`): the rows of
`kill-target-guard.tst.sh` and 100 made ones (loops, missing parents, kernel
threads), a tree of `stat` and `cmdline` files for Rust and the lines of `ps` for
Python. `parity.sh` also runs both with no `KILL_GUARD_SELF_PID`, so that each
finds the caller by its parents, and once on the box's own `/proc` and `ps`, with
a process it starts itself.

Every refusal reason of the force-push matcher occurs in the generated corpora except
"the command nests too deep", which a unit test covers.

`parity.sh` also asks the binary about every code point but NUL and the
surrogates (SPL-9601). `\s` equals Python's; `\w` and `str.isdigit()` are those
of Python 3.11 (Unicode 14), the oldest Python of the boxes, held by two range
tables in `src/pytext.rs`. Newer Pythons only add characters (measured to
3.14); the binary does not count those, and the test wants exactly that many.

`parity.sh` took 51 s on the desk box before parts 2 and 3a, and 124 s with them
on a box at load 45 with a second run beside it (`PARITY_N`, `PARITY_PAYLOADS` scale it).

## 4. Turning shadow mode on (the owner's go)

Not done by this lane. On a box, as its box user, from the main checkout:

```
cd csi-spl-orc && SPL_CMD_GUARD_IMPL=shadow DRY_RUN=0 ./run -a do_spl_cmd_guard_mode
```

It builds the binary with the pinned toolchain (`SPL_RUST_HOME`, default
`/mnt/data/var/csi/rust` where `/mnt/data` is mounted, else `/var/csi/rust`),
checks `--self-test`, installs it next to both users' installed hooks with a
`.bak`, and writes `spl-cmd-guard.impl`. Without `DRY_RUN=0` it prints the
plan. cargo runs with the crate dir as its cwd (SPL-5487), so the crate's
`rust-toolchain.toml` (1.100.0) and `.cargo/config.toml` (the musl target,
`rust-lld`) apply and the binary lands at
`<SPL_RUST_HOME>/target/spl-cmd-guard/x86_64-unknown-linux-musl/release/spl-cmd-guard`.

First time on a box, before the command above (measured on a satellite box,
2026-11-13, Debian rustup 1.27.1):

1. `cd csi-spl-iac && BOX_PKG=rustup BOX_PKG_REASON="<why>" AGENT_ID=<id> ./run -a do_box_pkg_install`
   (the manifest row is in `csi-spl-iac/cnf/box-pkgs/<class>.tsv`).
2. Install the pinned toolchain once, from the crate dir, into the same
   homes the action uses: `cd csi-spl-orc/src/rust/spl-cmd-guard && RUSTUP_HOME=<SPL_RUST_HOME>/rustup CARGO_HOME=<SPL_RUST_HOME>/cargo rustup show`.
   `rustup show` reads `rust-toolchain.toml` and installs its channel,
   components and musl target. `rustup toolchain install` with no argument
   prints only its usage there, and no `rustup default` is needed. Rollback:
`SPL_CMD_GUARD_IMPL=py DRY_RUN=0 ./run -a do_spl_cmd_guard_mode`.
Read the burn-in: `grep -c $'\tmatch=1\t' <log>` and `grep -Ev $'\tmatch=(1|skip)\t' <log>`.

## 5. Measurements (rust-candidates-analysis.md 6.3 row 2)

Method of the analysis section 2.4: `unshare -r --pid --fork`, children's
rusage (user + sys) and `ns_last_pid`, so `procs` counts the probe's own
`bash -c` too (an empty `true` reads 1). n = 9 per row, median (min..max).
Tree: commit `6725d4709` plus this lane's change, as landed. Shadow lines
written during these runs: 27 on each box, 0 mismatches.

Desk box, 16 cores, load 41 to 48:

| Mode | Command | CPU ms | procs | wall ms |
|---|---|---:|---:|---:|
| py | `git status` | 153.8 (115.5..179.4) | 10 | 212.8 (158.6..253.4) |
| shadow | `git status` | 115.8 (92.0..131.0) | 13-14 | 126.9 (92.5..167.4) |
| rust | `git status` | 16.5 (14.4..20.1) | 8 | 28.4 (19.1..38.0) |
| py | `git push --force ...` | 151.0 (122.3..170.4) | 11 | 193.8 (145.8..259.9) |
| rust | `git push --force ...` | 57.3 (49.7..62.4) | 9 | 71.5 (54.3..123.8) |
| py | `kill $!` | 187.8 (142.1..217.7) | 12 | 216.0 (148.5..267.3) |
| rust | `kill $!` | 73.4 (70.3..94.3) | 10 | 96.2 (82.9..135.9) |
| binary alone | `spl-cmd-guard hook` | 3.4 | 2 | 3.6 (2.9..4.0) |

sat, 16 cores, load 79 to 82:

| Mode | Command | CPU ms | procs | wall ms |
|---|---|---:|---:|---:|
| py | `git status` | 87.3 (78.7..99.6) | 10 | 135.2 (103.0..146.8) |
| shadow | `git status` | 88.9 (82.2..100.9) | 13-14 | 131.6 (103.7..153.3) |
| rust | `git status` | 15.3 (14.4..16.9) | 8 | 22.6 (19.2..27.5) |
| py | `git push --force ...` | 113.2 (108.0..120.5) | 11 | 155.0 (136.5..173.0) |
| rust | `git push --force ...` | 46.4 (43.2..49.2) | 9 | 57.7 (53.4..78.4) |
| py | `kill $!` | 140.7 (123.6..161.7) | 12 | 181.9 (169.0..211.2) |
| rust | `kill $!` | 64.1 (60.3..66.9) | 10 | 82.2 (73.6..99.5) |

Read it this way:

- An ordinary call drops 5.7x (sat) to 9.3x (desk) in CPU and 6x to 7.5x
  in wall: the 6.3 row 2 bar (wall at most 1/4 of Python) is met on both
  boxes.
- Processes per ordinary call: 8 with the probe, 7 for the hook itself:
  the hook's bash, `$(cd "$(dirname ...)")` (2, the hook's own header),
  `$(cat)`, the command-substitution subshell, `timeout`, the binary. The
  6.3 row 2 bar of at most 2 is NOT met yet; it needs the header's
  `dirname`, `$(cat)` and the subshell gone (a `read -d ''` and a direct
  call), which changes the Python path too, so it belongs to the cut-over,
  not to this landing.
- A refusal and a `*kill*` / `*send*` command still pay Python: the deny
  JSON and the kill-target matcher (Phase 1).
- Shadow adds 3 to 4 processes on top of Python; its wall cost did not show
  above the noise at these loads (n = 9 is too few to size a few ms).

SPL-9601 part 1 (exit 4, `timeout -k 1`), 2026-12-26, one box, load 13.7,
`git status`, n = 30 per cell, before (`6972ccfff`) and after interleaved.
`procs` counts the hook itself; the binary alone is 1 of them:

| Mode | wall ms before | wall ms after | procs before | procs after |
|---|---:|---:|---:|---:|
| py | 66.6 (54.8..94.6) | 60.7 (55.8..100.1) | 9 | 9 |
| shadow | 75.0 (56.6..96.7) | 62.5 (57.6..101.5) | 12 | 12 |
| rust | 8.2 (6.6..12.2) | 7.9 (6.2..10.4) | 7 | 7 |

No gain is claimed: the ranges overlap and the process count is the same.

## 6. CI

Job `rust-suite` of `.github/workflows/10_ci-quality.yml` (runs with the orc
part): rustup-init 1.29.3 pinned by sha256 (release-asset cache, the
SPL-5050 pattern, covered by `workflow-release-asset-cache.tst.sh`), the
toolchain of `rust-toolchain.toml` into the runner's tool cache, then `cargo
fmt --check`, `cargo clippy --all-targets -D warnings`, `cargo test`, the
release build (at most 5 MB, `--version`, `--self-test`) and `parity.sh`.
Each step prints its seconds; the first run's numbers are in the issue.
