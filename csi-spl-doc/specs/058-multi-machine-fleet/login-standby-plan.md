# Plan: one stand-by that renews the Claude login while the renewing box is silent

SPL-10248, epic SPL-2398. Only a plan: nothing here is built. HUM-10, 2026-12-30 (t1, msg `18b13a9b`): "Yes: one named stand-by, used only while [the renewing box] is silent; you see a short plan before anything is built".
Code lines are of master `b060a0fde8`. "The renewing box" is `source` in `csi-spl-cnf/csi-spl/prd.env.yaml:291`; `AR` = [auth-replicator.md](auth-replicator.md), `LC` = `csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh`, `CRED` = `csi-spl-orc/src/bash/scripts/agent-login-cred.sh`.

**In short:** `sat` is the stand-by. It renews only when four things are true at once (section 2). Both machines must first take one lock on the hub, so only one of them ever renews. The role goes back by itself. It takes 8 small jobs, and it stays off until the last one.

## 1. Which machine: sat

- **What went wrong.** The renewing box was silent twice in two days: 2026-12-29 05:54Z to 08:32Z and 2026-12-30 01:23Z to 08:21Z (hub table `box_beats`). Both times the login ended meanwhile (07:31Z, 07:53Z) and the third box had no working login for 67 and 36 minutes (its `agent-login-check/cron.log`).
- **Why sat.** It is a cloud machine, so it can be restarted from afar (`prd.env.yaml:297-311`; the automatic restart is off, `:305`), it is already trusted with the hub's copy (`:292`), and its longest gap between two beats in those 48 hours was 30 seconds.
- **Why not the others.** The third box was not silent either, but it is a PC, and our restart job never touches a PC (`prd.env.yaml:299-300`). The member's PC never renews for the fleet.

## 2. How sat knows that the renewing box is silent

Every minute sat asks these four questions. Four times yes = it renews. One "no" or one "could not read" = it does nothing.

1. **Is the renewing box silent for everybody?** The hub has had no beat of it for 10 minutes, and the same answer holds a fresh beat of sat itself. The hub writes the time (`csi-spl-api/src/go/spool-hub-api/internal/hub/box_beat.go:103`), so a bad line between the two machines, or a wrong clock on one of them, does not count.
2. **Is it late?** The login ends in under 12 minutes. The renewing box renews 20 minutes before the end (`LC:488`), so it had 8 minutes to do it.
3. **Has nobody renewed yet?** The hub's copy is still the old one, and a fresh test call with the old login still works. A renewal ends the old login at once: at all five early renewals from 2026-12-28 to 2026-12-31 the third box's test call failed 17 to 19 minutes before the login's own end (`agent-login-check/cron.log`). So this also finds a machine that renewed but cannot reach the hub. It must be a new test call, not the result that is reused for 300 seconds (`LC:91`).
4. **Did sat get the lock?** Section 3.

**Limit:** if the renewing box beats but its renewal fails, sat stays quiet, as HUM-10 chose. The warning 60 minutes before the end goes out as today (`LC:530-547`).

## 3. How two machines never renew at the same time

A renewal uses up a one-time token. A second use can end the whole sign-in ([spec.md](spec.md) 9.4, not proven with the real vendor; `AR` row 10b: nothing stops it today).

- **One lock per login copy, on the hub.** The table `fleet_leases` already lets exactly one writer win (`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lease_postgres.go:78-99`). Both machines take the lock before they use the token, then read the hub again.
- **The lock never runs out by time.** It is given back only when the token was surely not used. Otherwise nobody tries this copy again, and an alert asks for a sign-in.
- **The renewing box comes back in the middle.** Its renewal job finds the lock taken and waits for the new copy. But its running agents do not ask any lock: they renew by themselves near the end (spec.md 9.4). So its live login must hold no token, as on sat today (`AR` 2.6). The token lies in a private folder that only the renewal job reads. **Without this the stand-by is not safe.**

## 4. How the role goes back

There is no hand-over step. The renewing box wakes up, takes the newer copy from the hub (it carries the token), and is first again at the next end: 20 minutes before it, not 12. sat deletes its kept copy when the hub holds a later one from another machine.

| edge case | what happens |
|---|---|
| both silent | the login ends; HUM-10 signs in, or the renewing box wakes and renews late (on 2026-12-30 the hub had its new copy at 08:25Z) |
| sat itself has no working login | question 3 says no: sat does nothing and warns |
| network split | a machine that cannot reach the hub gets no lock, so it does not renew |
| wrong clock on sat | sat compares its clock with the hub's time on its own beat; more than 2 minutes apart = it does nothing and warns |
| renewal wrote only half | the login file is changed in one step (`CRED:380-395`); a renewed copy that did not reach the hub is kept and sent by the next run; if it is lost, the lock stays and a person signs in |

## 5. What exists and what is new

- **On master:** the hub's copy and its rules; the early renewal (`LC:487-518`); a new login is sent at once, and a dead one fetched at once (SPL-10026, `AR` 2.5); publish and fetch for every agent kind (SPL-8932 part 1). SPL-10220 has not started and changed nothing here.
- **Not on master:** SPL-9719 built a stand-by in five versions; the last has 1,090 new lines. All failed review, and HUM-10 parked it on 2026-12-29. Version 5 (`b7b58fa119`) failed on two small faults with known fixes. We take its parts in small jobs. This plan replaces SPL-9719.

| job, about 200 lines each | red test (fails before the job) | way back |
|---|---|---|
| 1. The two faults of version 5, where master has them too (`CRED:499-512`, `:556-558`) | a failed read, or a login that has just ended, must not count as "renewed" | revert |
| 2. Never send a login without its token to the hub (`spl-auth-replica-publish.func.sh:73-109` does not check) | sat sends a login without a token: refused | revert |
| 3. The lock: take, give back, read again | two machines at once: one wins; hub silent: "could not read" | revert, nobody uses it yet |
| 4. The renewing box takes the lock before it renews | lock held by sat: the token is not used | setting empty = as today |
| 5. The renewing box's live login holds no token; its renewal job also renews after the end (today only before it, `LC:495`) | an agent that wakes with an ended login does not use the token | setting off, one normal renewal |
| 6. sat's check of section 2 and one renewal | each question answered "no" or "could not read": token not used | setting empty = no stand-by |
| 7. sat renews again if the silence lasts (it cannot open its own copy on the hub, `internal/hub/auth_replica.go:390`) | two ends in one silence: the second is renewed too | setting empty |
| 8. Switch it on, after one trial with HUM-10 at hand | the trial: beats stopped, sat renews once, the role goes back | setting empty |

**The two SPL-9889 switches.** Nothing sets `CRED_REPLACE_ONLY` or `LOGIN_CLAUDE_BIN`: `git grep -lE 'CRED_REPLACE_ONLY|LOGIN_CLAUDE_BIN' b060a0fde8` names only the two scripts that read them, their two tests and `AR`. This plan does not need them. Job 1 removes them and keeps the protection against a half copy (`4492c87a99`).

## 6. What HUM-10 decides

1. **Is sat the stand-by?** Recommended: yes.
2. **May the renewing box renew only with the hub's lock (jobs 4 and 5)?** Recommended: yes. The price: if the hub is down for the whole last 20 minutes, all Claude agents stop until it is back.
3. **Do we take version 5 apart into these jobs and close SPL-9719?** Recommended: yes.
4. **May we do one real trial in the daytime (job 8)?** Recommended: yes. If it fails, he signs in once.
5. **Both machines silent: is a sign-in by him enough, with no second stand-by?** Recommended: yes.
