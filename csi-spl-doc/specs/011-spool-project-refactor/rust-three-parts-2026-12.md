# Three shell parts for Rust, measured 2026-12-24 (SPL-9465)

- **Issue:** `SPL-9465` (Epic `SPL-2402`), spec [011](spec.md); discussion `/t/7446aeca-b518-4cd4-9858-91c4b54ba53f`
- **Owner order:** HUM-10 msg `4eca56f5` (2026-12-24 17:58Z): move the three most CPU- and memory-intensive parts to Rust, "without over-engineering the parts that are fine in Bash". This is his task 1 (audit), 2 (boundary) and the design of 3 to 5; each part is built later by its own lane.
- **Tree:** `origin/master` `c43eeecb4485` on both boxes for desk w1 and sat w1; both checkouts fast-forwarded to `0a8b1d797430` at 20:25:03Z (desk) and 20:25:05Z (sat), the first seconds of the 20:25 windows, so desk w2 and sat w2 ran on it in practice and desk w3 ran on it fully (reflog of `/opt/csi/csi-spl`). The one commit between them (SPL-9429) changes only the spawn queue and placer (`git diff --stat c43eeecb44 0a8b1d7974`: 8 files); long-running daemons keep the code they started with. Read and measure only: no script, crate, hook, cron or mode was changed. **Line citations** (`file:line`) are read on `origin/master` `74855eedc415`.
- **Status:** windows n = 3 full on desk; on sat 1 full + 1 cut short (load guard): sat's load5 stayed above the guard (24) at 20:47Z, 20:57Z and 20:59Z (40.2, 29.8, 28.0), so its third window was not started (section 1). **Review result so far:** round 1 FAIL on `1740db3125` (three statements, corrected in this version); none on this version.

**Bottom line.** Rust is clearly the best tool for one part only: the per-tool-call guard (`spl-cmd-guard`), where a native start (3.6-7 ms) beats Python (65-106 ms) and the Go `spool` init (20-30 ms), measured over 1,146,311 shadow calls. The agent hook is the same shape and second. The third, the watchdog's situation judge, saves the same in Go as in Rust (marked). The callers that cost the most today (desk reconcile, the placer, the watchdog loop, the lease, `gcloud`, `agent-top`, the issue-status card) are heavy for reasons a new language does not fix: git history walks, `chmod -R`, per-window `ps`, `./run` per item, `gcloud` starts. Their Bash fixes (section 3) come first and are larger.

## 1. Method and windows

The method of [ctlflow-load-measure-2026-12-21.md](../206-delivery-throughput/ctlflow-load-measure-2026-12-21.md) section 1, rebuilt (its sampler was never committed): one `nice -n 19` Python listener on `NETLINK_CONNECTOR` proc events (fork, exec, exit: the ancestry of every task) and `TASKSTATS` exit records (`ac_utime + ac_stime`, `hiwater_rss`), `/proc` snapshots at both ends for tasks alive across an edge, and a 1 s `/proc` pass that sums `VmRSS` per caller over its live processes ("peak tree RSS"; shared pages count once per process, so it is an upper bound). It stops itself at load5 >= 1.5 x cores (24 on both boxes).

- **Caller** = nearest labelled ancestor (`./run -a <action>`, a `*.sh`, a `*.py`, an agent CLI); **inclusive** = the caller and every process below it. Group precedence as 12-21: `gates_tests` > `agents` > `control_flow` > `other`. The sampler's own CPU is its own row.
- Boxes: the desk box ("desk" below, 16 cores) and sat (16 cores). `deb` does not resolve from here (`ssh: Could not resolve hostname deb`).
- **SPL-9452** (cheaper idle desk-reconcile tick) was not on `origin/master` in any window (`git log origin/master --grep SPL-9452` -> empty): every number is before it.
- sat's second window stopped itself after 161 s at load5 24.0; its third was not started, load5 28-40 at every try (20:47Z, 20:57Z, 20:59Z). sat's ranking is therefore n = 1 full window: read its column as suggested, not demonstrated. Window 3 on desk (20:47Z) moved no caller in or out of the top 8.

| box | start (UTC) | end | load5 start -> end | box CPU-s | sampler CPU-s | forks seen / /proc/stat | lost buffers |
|---|---|---|---|---:|---:|---|---:|
| desk | 12-24T19:56 | 20:06 | 11.4 -> 14.7 | 5,741 | 238 | 1,583,858 / 1,599,382 | 125 |
| desk | 12-24T20:25 | 20:35 | 9.9 -> 11.8 | 4,816 | 181 | 1,366,495 / 1,374,275 | 60 |
| desk | 12-24T20:47 | 20:57 | 9.3 -> 13.5 | 6,702 | 229 | 1,482,054 / 1,498,202 | 129 |
| sat | 12-24T19:59 | 20:09 | 18.7 -> 17.7 | 6,717 | 617 | 807,618 / 814,511 | 37 |
| sat | 12-24T20:25 | 20:27 | 17.6 -> 24.0 | 2,049 | 65 | 177,109 / 179,546 | 15 |

Errors in the measurement, mine: in sat window 1, three copies of the sampler ran for the first ~8 min (sat mounts `/proc` with `hidepid=invisible`, so my unprivileged `ps` missed the first two; stopped by pid at 20:08Z): the 617 sampler CPU-s. On desk a memory probe of mine (`systemd-run` without `--collect`, a word-split `python3 -c`) left 3 failed units and fired the systemd-unit-health alert at 20:15:02Z; c-001 reset them; that number was re-measured. Control-flow share of box CPU: desk 41-44%, sat 49-53% (sampler included, 3-9%); gates and tests 22-31%; agent CLIs 7-11%. On deb on 12-21 control flow was 18.8%: on these two boxes it is the largest group.

## 2. Ranking

### 2.1 By CPU (inclusive tree, CPU-s per window; the 161 s window shown, not in the median)

| caller (inclusive tree) | desk 19:56 | desk 20:25 | desk 20:47 | sat 19:59 | sat 20:25 (161s) | median CPU-s (full windows) | peak tree RSS MB (max) | starts per window (where counted) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `desk-reconcile-cron.sh` | 429 | 396 | 435 | 396 | 95 | 413 | 514 | 9, 9, 2 |
| `do_spl_spawn_place` | 297 | 277 | 289 | 317 | 77 | 293 | 639 | 5, 7, 2 |
| `do_spl_watchdog` | 281 | 283 | 287 | 431 | 147 | 285 | 1715 | - |
| `do_spl_issue_status` | 172 | 176 | 200 | 28 | 17 | 174 | 189 | 288, 287, 10 |
| `agent-top.sh` | 172 | 149 | 170 | 0 | 0 | 159 | 57 | 342, 262 |
| `do_spl_dispatch_lease` | 157 | 142 | 132 | 208 | 69 | 149 | 503 | 33, 33, 11 |
| `gcloud.py` | 81 | 74 | 134 | 350 | 127 | 108 | 1528 | 128, 223, 87 |
| `spool-notice-pane.sh` | 93 | 101 | 91 | 5 | 2 | 92 | 173 | 286, 273, 11 |
| `spool-send.sh` | 79 | 56 | 103 | 116 | 18 | 91 | 958 | 38, 39, 9 |
| `do_spl_lane_map` | 45 | 79 | 52 | 92 | 30 | 65 | 801 | 210, 73, 11 |
| `spool-topic-kind.sh` | 75 | 49 | 76 | 54 | 24 | 65 | 795 | 69, 93, 15 |
| `do_spl_asks_tick` | 56 | 59 | 64 | 28 | 8 | 57 | 395 | 11, 11, 4 |
| `do_spl_lane_rotate` | 64 | 24 | 45 | 178 | 21 | 55 | 417 | 17, 28, 8 |
| `do_spl_agent_login_check` | 60 | 35 | 56 | 38 | 14 | 47 | 860 | 25, 25, 8 |
| `do_spl_done_claim_check` | 34 | 34 | 35 | 21 | 16 | 34 | 204 | 4, 3, 2 |
| `spool-agent-hook.sh` | 23 | 20 | 19 | 66 | 18 | 21 | 218 | 298, 266, 44 |
| `do_spl_review_go` | 3 | 13 | 11 | 167 | 31 | 12 | 896 | 24, 23, 7 |
| `do_spl_spawn_queue` | 2 | 18 | 1 | 134 | 2 | 10 | 722 | 3, 2, 2 |
| `force-push-guard-hook.sh` | 10 | 8 | 9 | 9 | 3 | 9 | 19 | 157, 163, 17 |
| `topic-status-card.sh` | 1 | 1 | 0 | 201 | 118 | 1 | 575 | 4, 4, 2 |

Not in the table, because it runs once an hour at :47 and only desk window 3 holds it: `git-prune-merged-cron.sh` (`do_git_prune_round_branches`), 568 CPU-s per run (555 of them in `git`), from one `git cherry` per remote head (1,349 heads, `git-prune-round-branches.func.sh:141` via `:360`), about 95 CPU-s per 10 min averaged. Bash fix: keep each head's verdict by tip sha and trunk sha, and re-check only the heads whose tip changed (est.). No gain from Rust: the work is git's.

### 2.2 By memory (peak tree RSS, MB, max over windows)

`do_spl_watchdog` 1,715 · `gcloud.py` 1,528 · `spool-send.sh` 958 · `do_spl_review_go` 896 · `do_spl_agent_login_check` 860 · `do_spl_lane_map` 801 · `spool-topic-kind.sh` 795 · `do_spl_spawn_queue` 722 · `do_spl_spawn_place` 639 · `topic-status-card.sh` 575. Per start (cgroup `memory.peak`, `systemd-run --collect`, n = 3): bash, jq and `spl-cmd-guard` 1.6-1.8 MB, `python3 -S` 2.2-2.4 MB, `python3` with `json`+`shlex` 4.0-4.3 MB, `spool version` 13.7-17.3 MB (73.8 MB Go binary). The big trees are many processes at once: `spool` per item (`spool-topic-kind.sh` per tenant, 709 ms CPU per call, n = 69; `spool-send.sh`), or many bash per-agent jobs (watchdog). Not one fat process, so the memory fix is fewer concurrent starts, not a leaner language per start.

## 3. The top 8: cause, and the same work three ways

Probes on desk (load5 10-14, children's `getrusage`, n = 20 unless said). "est." = not measured.

| # | Caller | Cause (file:line) | Bash-only fix | Go in `spool` | Rust |
|---|---|---|---|---|---|
| 1 | `do_spl_watchdog` (3 daemons) | In-process bash per agent per tick (`spl-watchdog.func.sh:925` `spl_wd_one`, `:1051` `spl_wd_gather_live`, `:1201` `spl_wd_skip`, `:1333` `spl_wd_judge`); 9 situation scripts per agent, each a subshell + `timeout` + `bash` (`:960-972`); `s7.sh:16-18` sources all 3,340 lines of `spl-dispatch-lease.func.sh` for two functions; `jq` per agent in `spl_wd_inbox` (`:1134-1149`) and in `s1/s2/s8/s9` | `s7` sourcing: 16.0 -> 1.4 ms per call (measured), but that is only ~14% of `s7`'s 108 ms per call (n = 334 calls, desk w2); the rest is its own bash over the pane text: a Bash fix saves little | the situation judge as one `spool watchdog judge` per tick (slice 1 pattern: 30 ms CPU, ~15 MB per exec, 60 execs / 10 min = 1.8 CPU-s) | the same judge as one native exec (0.1-3.4 ms, 1.7 MB per exec = ~0.1 CPU-s / 10 min); est. |
| 2 | `do_spl_spawn_place` | `spl-spawn-after.func.sh:232-241`: per dependent row per tick, `git log -p base..trunk \| git patch-id` (measured 336 ms CPU for 50 commits, 929 ms for 200) plus `git show \| patch-id` per own commit; `li_landed`/`li_cites` (`lane-issue.inc.sh:244-269`) runs `git log --grep` over all 14,264 trunk commits per key (557 ms each); `$(basename)`/`$(dirname)` forks per brief (`spl-spawn-place.func.sh:1285, 2745, 2833, 2883`) | cache patch-id per sha (a commit's patch-id never changes) + one `git log` pass for all keys per tick (247 ms for all, measured) + `${x##*/}` (2.7 -> 0.9 ms per pair, measured): est. 70-85% | hub reads (asks, issues) already go through `spool`; git stays a child either way | no gain over the Bash fix: the cost is git's own work; a pure-Rust git reader is out (no C crates) |
| 3 | desk-reconcile tree (`do_spl_desk_up_tenants`, `do_spl_dispatch_tick`, `do_spl_desk_up_all`) | `spl-desk-up.func.sh:119` `chmod -R go-rwx` over a whole desk on every pass (the `t1` desk has 248,895 entries, `csitea` 65,585): the 39.7 CPU-s of `chmod`; `spl-dispatch-tick.func.sh:47` runs `do_spl_dispatch_subscribe` (grep/awk/yq per workspace) every tick; `gcloud` starts (`gcloud.py` 32-61 CPU-s) | chmod only what it just made, or `find -perm /077` (est. 39 -> <1 CPU-s); SPL-9452 (idle tick) lands next | hub calls are Go already | no gain: the work is `chmod` syscalls, git, `gcloud` |
| 4 | `gcloud.py` (under `do_spl_tenant_host_reserve` and desk-reconcile; sat 350 CPU-s) | the `gcloud` CLI (Python) started per cron pass: `spl-tenant-host-reserve.func.sh:124, 250` (`do_gcp_pin_account` + calls) | read the cached token / answer once per pass, not per item (control group of the 11-11 analysis: an external tool) | - | none: the cost is inside `gcloud` |
| 5 | `do_spl_dispatch_lease` (`LEASE_CMD=fleet` loop) | in-process bash role ticks (`spl-dispatch-lease.func.sh:3288-3295`) around `spool` hub reads, plus detached `./run -a do_spl_asks_tick` / `do_spl_bench_page` children (`:3322-3330`, `:3303-3315`) | fewer `$(...)` per tick | **hub-speaking (signing, lease gen): Go** | poor fit: hub client and signing live in Go |
| 6 | `agent-top.sh --badge-loop` (desk) | `agent-top.sh:164-172`: per agent window every 15 s, `ps -o sid= -p` and `ps -o args= -g <sid>` (each walks `/proc`: 71 ms CPU per window with 1,351 processes), 2 `printf \| grep` pipes | one `ps -eo pid,sid,args` per tick (42 ms for all windows, measured): est. 149-172 -> ~15 CPU-s | - | no gain over the Bash fix |
| 7 | `topic-status-card.sh` / `do_spl_issue_status` | `topic-status-card.sh:291` -> `li_landed` per unlanded key -> `git log --grep` over the whole trunk (557 ms each, `lane-issue.inc.sh:269`) + `python3` per cited commit (`:265`); `lane-issue.inc.sh:452` starts a whole `./run -a do_spl_issue_status` (163 ms CPU start, measured) per key from loops (`spl-archived-queue-park.func.sh:210`, `spl-paused-seats-free.func.sh:601`) | one history pass per tick for all keys (247 ms) + call the function in-process | one `spool issue status --keys a,b,c` (hub-speaking): Go | no gain |
| 8 | per-tool-call hooks (`force-push-guard-hook.sh`, `spool-agent-hook.sh`) | `force-push-guard-hook.sh:93` `$(cat)`, `:51` `$(cd $(dirname))`, then 1-3 `python3` starts (`:218` kill-target, `:229` heredoc); `spool-agent-hook.sh:133` `exec python3 -S` with ~850 lines inline, on every hook event | the header forks only (3 of 8 processes) | **no: 20-30 ms Go init on every tool call** (11-11 analysis 4.1) | **yes**: measured in shadow, 7.0 ms vs 106 ms median (sat), 3.6 vs 65.5 (desk) |

## 4. The three parts for Rust

| | Part 1: `spl-cmd-guard` phase 1 + cut-over | Part 2: `spl-agent-hook` | Part 3 (MARKED: Go equals Rust): watchdog situation judge |
|---|---|---|---|
| Moves | kill-target and heredoc matchers, the deny JSON, the payload read | the ~850 inline Python lines of `spool-agent-hook.sh:133-981` (heartbeat, inject, ledger, S5, Stop block) | `s1.sh`..`s9.sh` + `spl_wd_inbox`'s jq: one exec per tick for every agent's `ctx.<inst>/<id>/` |
| Stays in Bash | the hook's mode switch, the Python fallback (and parity oracle) | the 130-line header (no `SPOOL_AGENT_ID` = exit 0), the fallback | the tick loop, locks, peers, every tmux key and poke, `spl_wd_judge`'s actions |
| Call | `spl-cmd-guard hook <harness>`; stdin the harness JSON (<= 1 MiB); stdout `NONE` / `CMD:allow` rc 0, deny JSON rc 2, rc 3 unreadable = the hook refuses (fail closed, no Python), rc 4 payload over 1 MiB = Python judges (new, see below) | `spl-agent-hook <event>`; stdin payload; stdout the harness JSON or nothing; always rc 0, errors to `<id>/hook.err` | `<bin> judge --tick <dir> --inst <n>`; writes the same `out.s<N>` files; rc 0, rc 3 = bash path |
| Env | `SPL_CMD_GUARD_IMPL`, `_TIMEOUT`, `_SHADOW_LOG` (as today) | `SPOOL_AGENT_ID`, `SPOOL_ROOT`, the harness vars | `WD_CTX` root, `WD_GO_GATHER`-style off switch |
| Fallback | missing binary, timeout (`timeout -k 1`), crash, any rc but 0/2/3 (so rc 4 too): Python, never allow. rc 3 is no fallback: the hook refuses | missing or version mismatch: today's `exec python3 -S` | the probe of slice 1: no binary or a failed call = the bash scripts |
| Saving (median of windows) | tree 9 CPU-s / 10 min, 51 ms CPU per call (n = 157, desk w2) -> est. ~16 ms (rust mode measured 15.3-16.5 ms, spec section 5); wall 65-106 -> 3.6-7 ms per Bash call (shadow, measured) | 21 CPU-s / 10 min, 66 ms CPU per event (n = 298, desk w2) -> est. 5-10 ms: est. -15..-18 CPU-s / 10 min per box and ~55 ms less wait per event | 93-127 CPU-s / 10 min (n = 4 full windows; 3,183 script starts, desk w2) -> est. 5-10: est. -85..-120 CPU-s / 10 min per box (0.14-0.20 cores) |
| Files | `src/kill.rs`, `src/heredoc.rs`, `src/deny.rs` (new), `main.rs`, `lexer.rs`; `force-push-guard-hook.sh`; `parity/parity.sh` | new crate `csi-spl-orc/src/rust/spl-agent-hook`; `spool-agent-hook.sh`; its 10 tests | new crate (or `internal/wdjudge` in Go); `spl-watchdog.func.sh:960-972` |
| Size | est. ~700 lines Rust + ~30 Bash | est. ~1,100 lines Rust + ~20 Bash | est. ~900 lines + ~40 Bash |
| Red control | `parity.sh` with one kill verdict flipped -> caught; a planted Rust allow of `kill -9 1` in shadow -> `match=0` | fixture parity: one dropped `.hook-seen` move -> a message injected twice, caught | `wd-go-gather.tst.sh` pattern: one planted wrong verdict -> the diff names it |

**Part 1, the choice for an oversized payload:** refuse it with rc 3, or give it a code of its own (rc 4) that goes to Python. **Recommended: rc 4**, because the 1 MiB cap is new (today neither the binary nor Python has one), so rc 3 would refuse calls that pass today, while Python still reads the whole payload and refuses what it cannot read.

- What the hook does today, `force-push-guard-hook.sh`: `rust_run` returns 0 on `3:*` (`:143`) and `:177` refuses, "cannot read the $harness hook payload (fail closed)"; any rc but 0/2/3 returns 1 (`:144`) and takes the Python path (`:181-211`). So rc 4 needs no new branch in the hook.
- In shadow mode an rc 4 is logged as `rust=error` with `match=0`, because `rust_run` returns 1 (read in the hook, `:144` and `:193`, not run). So part 1 leaves the oversized payloads out of the mismatch count of criterion 1 (section 6), or gives them a verdict of their own.
- Check (`74855eedc415`, desk, `SPL_CMD_GUARD_IMPL=rust` with a stub binary that only exits 3 or 4, n = 1 per cell; the hook's exit code, 0 = allow, 2 = refuse):

| payload | stub exits 3 | stub exits 4 |
|---|---:|---:|
| `git status` | 2 | 0 (Python judged it) |
| `git status` in a payload over 1 MiB | 2 | 0 (Python judged it) |
| a command that is itself over 1 MiB | 2 | 2 (too long for the matcher's `python3` argument: refused) |
| not JSON | 2 | 2 (Python cannot read it: refused) |

Left in Bash on purpose, with their fixes: the desk reconcile (`chmod` scope), the placer (patch-id cache, one history pass), `agent-top.sh` (one `ps` per tick), the status card and issue status (one history pass, in-process call), `gcloud` (cached answer). Hub-speaking parts (lease, `spool-send`, `spool-topic-kind`, asks, lane map) go to Go `spool` if anywhere.

## 5. Sketch for part 1

Phase 1 extends the crate on master (`csi-spl-orc/src/rust/spl-cmd-guard`, 1,644 lines, no dependencies, toolchain 1.100.0, static musl via `rust-lld`); its release profile already meets the owner's constraints:

```toml
[package]
name = "spl-cmd-guard"
version = "0.2.0"            # bump: the hook pins the version it accepts
edition = "2024"
rust-version = "1.100.0"
publish = false

[dependencies]               # none: no -sys / cc crate, no async runtime (one call, one stdin)

[profile.release]
opt-level = 3
lto = true
codegen-units = 1
panic = "abort"
strip = true
```

`main.rs`, the shape (new parts marked; `guard`, `lexer`, `json`, `payload` exist):

```rust
#![forbid(unsafe_code)]
use std::io::{self, Read, Write};
use std::process::ExitCode;

mod guard; mod lexer; mod json; mod payload; mod pytext;   // exist
mod kill; mod heredoc; mod deny;   // NEW: kill-target-guard.inc.sh, heredoc-collision-guard.inc.sh, refuse()'s deny JSON

const MAX_PAYLOAD: usize = 1 << 20;   // a bigger payload is rc 4: the hook falls back to Python

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let argv: Vec<&str> = args.iter().map(String::as_str).collect();
    match argv.as_slice() {
        ["hook", harness] => hook(harness),        // NEW arg: claude|grok|qwen|agy, picks the deny shape
        ["batch"] => batch(),                      // parity corpus: commands separated by NUL in, one verdict line each out
        ["--version"] => { println!("spl-cmd-guard {}", env!("CARGO_PKG_VERSION")); ExitCode::SUCCESS }
        ["--self-test"] => self_test(),
        _ => ExitCode::from(64),
    }
}

// One read of stdin into one buffer; the command is a &str slice of it, never a copy.
fn hook(harness: &str) -> ExitCode {
    let mut buf = Vec::with_capacity(8 << 10);
    if io::stdin().take(MAX_PAYLOAD as u64 + 1).read_to_end(&mut buf).is_err() {
        return ExitCode::from(3);                  // unreadable: the hook refuses (fail closed)
    }
    if buf.len() > MAX_PAYLOAD {
        return ExitCode::from(4);                  // NEW, too big: not 0/2/3, so Python decides
    }
    // payload::command: from_utf8 on buf, then payload::extract(&str)
    let cmd = match payload::command(&buf) {
        Err(_) => return ExitCode::from(3),        // not UTF-8, not JSON, a shell call with no command: refused
        Ok(None) => { println!("NONE"); return ExitCode::SUCCESS }   // not a shell call
        Ok(Some(cmd)) => cmd,
    };
    let verdict = guard::check_command(cmd).refusal()
        .or_else(|| cmd.contains("kill").then(|| kill::judge(cmd)).flatten())
        .or_else(|| cmd.contains("send").then(|| kill::judge_send(cmd)).flatten())
        .or_else(|| heredoc::judge(cmd));
    let mut out = io::stdout().lock();
    match verdict {
        None => { let _ = writeln!(out, "CMD:allow"); ExitCode::SUCCESS }
        Some(reason) => { let _ = deny::write(&mut out, harness, &reason); ExitCode::from(2) }
    }
}
```

- **Borrow over allocate:** the payload is read once and `payload::extract` works on a `&str` into it. Today `lexer::tokens` returns `Vec<String>` (`lexer.rs:50`), one allocation per token; phase 1 makes it `Vec<Cow<'_, str>>`: borrowed when a token has no quote or escape (most), owned only when unquoting changed it. Only a refusal reason is a `String`.
- **Stream over buffer:** today `batch` reads all of stdin before it judges (`main.rs:64-81`: `read_to_end`, then a split on NUL); part 1 changes that to `BufRead::read_until(0)`, with the same input and output. `hook` caps the payload at 1 MiB (over it: rc 4, Python judges).
- **Children:** the binary starts none, so there is nothing to reap. The timeout and reap are the hook's: `timeout -k 1 "${SPL_CMD_GUARD_TIMEOUT:-2}"` (today `-k` is missing at `force-push-guard-hook.sh:139`; phase 1 adds it, so a hung binary is killed, not orphaned).

## 6. The pilots as they run today

**`spl-cmd-guard`, shadow mode** (`spl-cmd-guard.impl` = `shadow` for both users on both boxes, read 2026-12-24; binary 494,584 bytes, installed 2026-11-13). The logs, read 2026-12-24 ~20:00Z:

| box, user | lines | from .. to | refusals | `match=0` | Python `py_ms` p50 / p90 / p99 | Rust `rust_ms` p50 / p90 / p99 | per-call ratio p50 |
|---|---:|---|---:|---:|---|---|---:|
| sat, agent user | 596,041 | 11-13 .. 12-24 | 138 | 2 | 106.3 / 230.1 / 537.1 | 7.0 / 17.2 / 41.5 | 14.6x |
| desk, agent user | 550,270 | 11-13 .. 12-24 | 78 | 0 | 65.5 / 188.0 / 507.0 | 3.6 / 11.9 / 35.2 | (medians 18x) |
| desk, box user | 6 | | | 0 | | | |
| sat, box user | no log file | | | | | | |

- **The 2 mismatches** (sat, 2026-12-24T02:09:58Z and 02:16:31Z, claude) are not verdict disagreements: Python said `allow`, the binary said `error`, after `rust_ms` 3,101 and 5,554 against the 2 s `SPL_CMD_GUARD_TIMEOUT`, while Python itself took 33.8 s and 51.9 s: the box was saturated. Both commands were read-only status checks (a `docker ps` loop and an `uptime; free; ps` line); no secret. In `rust` mode an `error` falls back to Python, so both calls would have been judged the same. 57 calls of 596,041 took over 2 s in Rust; 2 timed out.
- **Section 6.3 criteria** ([rust-candidates-analysis.md](rust-candidates-analysis.md)):

| # | Criterion | Today | Met |
|---|---|---|---|
| 1 | 0 mismatches, >= 7 days, >= 10,000 calls | 41 days, 1,146,311 calls; 2 `match=0`, both timeouts, 0 verdict disagreements | **not to the letter**; met if a timeout that falls back counts as no mismatch: the owner's call |
| 2 | wall <= 1/4 of Python; <= 2 processes per call | 14.6x per-call median (sat), 18x on the medians (desk); processes still 7 + the probe (hook header unchanged since `312a03876f`, 2026-11-13) | latency yes, processes **no** |
| 3 | fail-closed red controls | `force-push-guard-hook-impl.tst.sh` (missing binary, exit 101, timeout -> Python) | yes |
| 4 | CI `rust-suite` <= 60 s; <= 5 MB | 62-72 s job wall, last 5 green master runs (12-24 16:27Z..19:03Z); 0.49 MB | size yes, **time no** (by 2-12 s) |
| 5 | pure Rust, `forbid(unsafe)`, <= 75-line functions, clippy clean | CI runs fmt + clippy `-D warnings` | yes (CI) |
| 6 | two other lanes landed changes to the crate | `git log -- csi-spl-orc/src/rust/spl-cmd-guard` -> 1 commit (`312a03876f`) | **no** |

So shadow mode has proven parity; turning `rust` on is held by rows 2 (processes), 4 (CI time) and 6 (team), not by correctness. Part 1 below closes row 2.

**`spl-run-path`** (SPL-5985): installed at `<checkout>/bin/spl-run-path` (397,592 bytes, 2026-11-23) in `/opt/csi/csi-spl` on desk and sat and in the desk-cron checkout on desk. Its `--version` (0.1.0) equals `run.sh`'s pin `RUN_PATH_BIN_VERSION=0.1.0` on both boxes, so a `<checkout>/run` start takes it; its measured gain was 15.8 -> 2.5 ms per start ([rust-run-path.md](../027-spool-performance/rust-run-path.md) section 6). A `./run` start is now 163 ms CPU (n = 5, desk, `do_dev_guide_ack`), against 1,002 ms on 11-11: the lazy action index (11-11 rank 3) has landed.

**`spl-orch-watch`** (SPL-8046): on master, not running: no `bin/spl-orch-watch` and no orch-watch line in the box user's crontab on desk or sat (`ls <checkout>/bin`, `crontab -u <box user> -l | grep -c orch-watch` -> 0 on both, 2026-12-24 ~20:30Z).

## 7. The 11-11 analysis against today's numbers

| 11-11 said (v1.0) | Today (2026-12-24) | Agrees |
|---|---|---|
| Process creation, not Bash syntax, is the tax (`90-112k` starts/min on sat) | box forks per minute (`/proc/stat`): sat 81,451, desk 137,428-159,938; the top causes are still forks (`ps`, `git`, `basename`, `jq`, `bash` per item) | yes |
| `./run` eager load, `1,002 ms` CPU per start: fix in Bash first (rank 3) | landed: 163 ms per start (n = 5) | yes, done |
| Per-file `awk` loops: Bash fix first (rank 5) | not among the top callers in these windows (gates are outside the control-flow ranking) | not re-measured |
| Hub-speaking parts (`spool-send`, `lane-map`, `asks`, `desk-reply`, `gc`) belong in Go `spool` | still true: `spool-send.sh` 56-116 CPU-s, `lane-map` 45-92, `asks_tick` 28-64, `gc` 22-33 per window (`gc` has no row in section 2.1); each is hub I/O or Go-shaped | yes |
| Rust for stateless per-call guards and hooks (ranks 1, 9) | measured in shadow, 14.6x per call; still the only place Rust beats both Bash and Go | yes |
| Watchdog (rank 11): "measure one tick first" | measured (SPL-8806) and slice 1 in Go is live (`spool watchdog probe` -> `wd-gather 1` on desk); it is 0.47-0.72 cores here, third by median CPU in section 2.1 | yes; the Go path is taken |
| Lease (rank 23): "do not port" | 132-208 CPU-s per window, row 5 of section 3, bash role ticks around hub calls | **partly no**: the owner now asks Go (msg `2dba7cf6`); a port of the tick, not of the 141 failover functions, is the bounded part |
| Rank 22: keep the spawn orchestrators in Bash, move leaves | the placer's cost is git history walks and `basename` forks: leaves, as said | yes |
| `spl-token-burn`, `done-claim-check` as Rust phase 3 | `do_spl_done_claim_check` 21-35 CPU-s per window; `token_burn_collect` did not run in any window | **no longer worth it** at these numbers |
| The 11-11 table had no `agent-top.sh`, `chmod -R`, `topic-status-card.sh`, `gcloud` rows | they are now in the top 8 | new |

## 8. Watchdog, placer, lease: Go or Rust (HUM-10 msg `2dba7cf6` asked Go)

| Loop | CPU-s / 10 min (median) | What a port saves | Go (`spool`) | Rust |
|---|---:|---|---|---|
| watchdog | 285 | the situation judge (93-127, section 4; no row of its own in section 2.1, it is part of the 285) and, later, the rest of the per-agent bash | one exec per tick: 30 ms CPU, ~15 MB, 60 execs = ~1.8 CPU-s / 10 min; reuses `internal/wdgather` and its parity test | ~0.1 CPU-s / 10 min, ~2 MB per exec; a second reader of the same ctx files |
| placer (`do_spl_spawn_place`) | 293 | git walks and forks, by a Bash fix (section 3 row 2) | its hub reads already go through `spool` | no gain: git is the work |
| lease (`LEASE_CMD=fleet`) | 149 | the bash role tick around hub calls | hub signing and lease generations are Go code | poor fit: would need a second hub client |

Read: for the watchdog the two languages differ by under 2 CPU-s per 10 min per box; the difference is toolchain (Go exists, slice 1 is live) against the owner's Rust goal. Placer and lease are fixed in Bash first, and what is left speaks to the hub (Go).

## 9. Part 2 (`spl-agent-hook`, SPL-9602): the state of the build

The crate is `csi-spl-orc/src/rust/spl-agent-hook`. No hook calls it yet: every box runs the Python version. It is built in pieces because one push holds at most 200 counted lines:

1. **On master** (1a `12e311da25`, 1b `b877772573`, 2a `ed9bc1d7f8`): the crate, its CI step and the JSON (`spl-agent-hook json`), tested against the hook's own `loads` / `dumps` (`parity/json-parity.py`): strings, then numbers, arrays and objects, at most 995 open at once.
2. `plan <event>`: prints what the event would write and writes nothing. Payload on stdin, one JSON array per line on stdout, rc 0: `["w", path, text]` replaces a file, `["a", path, text]` appends to it, `["nothing"]` is an event that writes no file, `["python", what]` is what Python still decides. `parity/plan-parity.py` runs `plan`, then the hook, in a throwaway spool root and compares.
   - **2a (on master):** the `heartbeat.log` line of SessionStart, UserPromptSubmit, PreToolUse, and Stop outside claude and vibe. The plan always ends with a `python` line; when that is its only line, it gives the reason.
   - **2b (on master, `70a489a45e`):** `heartbeat.json` for the same events, written before that line: the old object only when its `v` equals 1 (`1`, `1.0` or `true`), its keys in Python's dict order, the session from the payload only when it is true in Python, the tool name as `str()` prints it, `held` from the first word of each line (`\r` ends a line, `\x1c`..`\x1f` are spaces). The old file and `held` are read as Python's text mode reads them. A tool name that is a list or an object, a `heartbeat.json` this user may not write and an empty host name go to Python. Not checked: a `heartbeat.json.tmp.<pid>` that already stands.
   - **2c (on master, `4b7a3b0804`):** the same for PostToolUse and StopFailure. PostToolUse keeps the old `calls` that are objects (a text, an object or a false value counts as none; a true number or `true` goes to Python), adds `{"sig", "res", "ts"}` (`zlib.crc32` of the tool name and `tool_input`, of `tool_response`, else `tool_output`), and keeps the last 8. StopFailure sets `api_error` to `last_assistant_message` when it is a text that is not empty, else `api error: ` and `str()` of `error` (`unknown` when it is false), cut to 120 code points. A missing agent dir plans the hook's `hook.err` line (`<ts> <event> OSError: no agent dir <dir>`) as an append to `HOOK_ERR_FALLBACK`; no fallback plans `["nothing"]`, one this user may not write goes to Python. Over 8000 bytes, a `heartbeat.log` of more than 200 lines (as text mode and `splitlines()` count them: `\r`, `\v`, `\f`, `\x1c`..`\x1e`, `\x85`, U+2028 and U+2029 end a line too) is planned as `["w", log, its last 200 lines]`; a log that ends without a newline gets the event's line on its last line, as the hook's append does. A log or `heartbeat.json` this user may not write goes to Python. The `hook.err` line of a too deep payload stays with Python: the depth where `loads` fails is 995 on CPython 3.11.2 but on CPython 3.13.5 balanced arrays 995, 2000 and 5000 deep load and 20000 fail (this box, n = 1 each), so the binary cannot know it without the interpreter. Not checked: an agent dir that disappears between `plan` and the hook (the shadow compare will show it), the detached handoff compose of a due `lifetime/handoff.kick` (part of what Python does).
   - **2d-1 (in review, the commit before this one):** the Stop of vibe. It sets `progress_ts`, `api_error` to null and `stop_denies` to 0, planned only when nothing Python still decides can turn the state to `working`: vibe's 3 denies of this session are used up (an int `stop_denies` of 3 or more, `true` counts 1; a new true `session_id` that differs starts again; a `NaN` session never equals itself), or no regular `*.json` lies in `inbox/`, `.hook-seen` and `lifetime/brief.md` are missing or UTF-8 (else the hook raises before the heartbeat), and there is no `lifetime/topic-paused.state`. Otherwise Python decides; a session that is no text goes to Python too. Not checked: a paused-topic probe that writes its state between `plan` and the hook.
   - **2d-2 (this change):** the claude Stop and the transcript its Stop and UserPromptSubmit read. `last_assistant`: a missing file, an empty one or a false path is no entry; the last 256 KiB, split as `bytes.splitlines()`, each line decoded UTF-8 with `ignore` and read as JSON from the end (a line that is no JSON, such as one cut at the start of the tail or at the file's end, is skipped), the last object whose `type` is `"assistant"`. An `isApiErrorMessage` entry sets `api_error` to `entry_text` (the message's content as text, else its first `text` part's text) cut to 120 code points and leaves `progress_ts`; another entry moves `progress_ts` and clears `api_error` on a Stop. A path that is no text (or holds NUL or a lone surrogate), no regular file, not readable for this user, a line with 300 or more `[` and `{` (a `RecursionError`, by version) and an entry `entry_text` cannot read go to Python. The Stop is planned only when, as for vibe, the inbox, `.hook-seen`, `brief.md` and the paused state show nothing (not needed after an API error, where the hook injects nothing), and the stop block cannot fire: `stop_hook_active` is true, or `held` and the inbox are empty.
   - **Then, left:** inbox and `.hook-seen`, held jobs, the paused-topic notice, the main-checkout and git guards.
3. Left: the acting side: locks, atomic writes, the ledger, the detached starts, `hook.err`.
4. Left: the switch in the Bash header, off by default, with the shadow compare.

What the hook does with a payload it cannot read, measured on CPython 3.11.2 (n = 1 per text): an empty one, `nope`, `{} x` and `[1,]` count as `{}`; `{`, `[1`, `"x`, `{"a":1,}` and `"\u12"` end the event with a `SystemError` in `hook.err` that holds a memory address, so no plan can match it; from 995 open arrays (994 pass) it is a `RecursionError`. A broken `heartbeat.json` ends the event the same way. `plan` leaves all but the empty one to Python. **Limit:** an error in a part Python still decides (inbox, guards) ends the event before the heartbeat, and `plan` cannot see it yet.

Two decisions. The wanted version is part of the binary's file name, so the header keeps its `exec` (the same parent pid, no extra process) and a missing or wrong version runs today's `exec python3 -S`. In shadow only `plan` runs, before Python acts, so the Rust side cannot touch the live inbox.

**Before** (2026-12-26, third box, 25 cores, load 17-21, n = 60 per row, interleaved; claude harness, a throwaway spool root with 20 old inbox files and a 0.5 MB transcript; wall includes the start of the test's child process). The last row starts the binary with only the JSON step in it: it is the floor of a Rust hook, not its result.

| case | wall p50 ms | wall p90 ms | CPU p50 ms |
|---|---:|---:|---:|
| SessionStart | 32.4 | 45.0 | 31.2 |
| UserPromptSubmit | 30.1 | 45.1 | 29.6 |
| PreToolUse | 30.4 | 43.9 | 29.5 |
| PreToolUse, a git command | 45.4 | 65.2 | 44.3 |
| PostToolUse | 34.5 | 47.1 | 33.6 |
| Stop | 31.0 | 45.7 | 30.1 |
| StopFailure | 29.1 | 43.1 | 28.6 |
| floor: bash, then `exec python3 -S -c pass` | 12.6 | 18.2 | 12.0 |
| floor: bash, then exec of the Rust binary | 2.4 | 3.8 | 1.9 |

So a Rust hook can save at most about 27-32 ms wall and CPU per event here (43 ms on a git command), against the 66 ms CPU per event measured on desk in section 4.
