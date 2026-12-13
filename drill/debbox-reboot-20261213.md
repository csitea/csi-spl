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
