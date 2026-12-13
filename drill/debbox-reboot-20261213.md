# Reboot drill, csi-ysg-deb-box, 2026-12-13

## Step 1: start (2026-12-13T20:17:39Z)

```
hostname: csi-ysg-deb-box
id -un: ai-usr
uptime -s: 2026-12-13 18:41:16
claude --version: 2.1.346 (Claude Code)
origin/master: f00f33663685d24d31e739db24d97ebb740be90e
```

## Step 2: one test (2026-12-13T20:18:17Z)

The full iac suite was not run: 72 of its 289 test files mention terraform, which this box lacks.
Run instead, one small stub-only test of the failover lease:

```
$ bash csi-spl-orc/src/bash/tests/lease-clock-skew.tst.sh
PASS: CONTROL: aged on the caller's clock (600 s behind), silent pc is still the holder at hub 181 s - the drill can see it
PASS: 1. sat 600 s behind: 4 ticks, no takeover, only pc writes (gen 5)
PASS: 2. pc's clock +600 s then -600 s: it keeps both roles, ACTIVE told once, nothing logged
PASS: 3. hub 180 s: not stale, though sat's clock is 600 s behind
PASS: 3. hub 181 s: sat takes both roles; its own clock (stamp 419 s in its future) is not asked
PASS: 4. hub age below 0: pc kept, AGE-UNKNOWN logged once in 3 ticks
--- lease-clock-skew: 0 failure(s)
exit code: 0
```

## Step 3: rotation, in my own words (2026-12-13T20:18:17Z)

Section 1.2 of SPEC-spool-fleet-roles.md is about refactoring rounds; the rotation is in section 4.4, so this sums up 4.4.

1. Each role gets a fresh session on a fixed clock, so its context never keeps growing: the orchestrator hourly at :05, the dispatchers at :15 and :45.
2. The agent id stays with the role; only the session behind it is new, and the master dispatcher is covered by the failover while it rotates.
3. While an id is held for rotation, the lease skips it; a hold older than 30 minutes is ignored, with a warning in the log.
4. If the new session does not start or acknowledge, the old one keeps the role and an alert is sent.
5. If the successor runs on another vendor, the id's letter changes (c-001 to g-001) and the inbox moves with it, so mail to the old id still arrives.

## Step 4: after the reboot (2026-12-13T20:36:06Z)

```
uptime -s: 2026-12-13 22:35:28
```

It differs from step 1 (2026-12-13 18:41:16), so the reboot happened.
Resumed from step 3 (commit 2e088f9), so step 4 was next.
How I knew: the agent start script resumed my earlier conversation with an automatic restart message; the last commit in this worktree and the resume note saved on disk agreed with it.
No person had to write to me first.
