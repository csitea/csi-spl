# Plan: one stand-by that renews the Claude login while the renewing box is silent

SPL-10248, epic SPL-2398. Only a plan: nothing here is built. HUM-10, 2026-12-30 (t1, msg `18b13a9b`): "Yes: one named stand-by, used only while [the renewing box] is silent; you see a short plan before anything is built".
Code lines are of master `b060a0fde8`. "The renewing box" is `source` in `csi-spl-cnf/csi-spl/prd.env.yaml:291`; `AR` = [auth-replicator.md](auth-replicator.md), `LC` = `csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh`, `CRED` = `csi-spl-orc/src/bash/scripts/agent-login-cred.sh`.

**In short:** `sat` is the stand-by. It renews only when four things are true at once (section 2). Both machines must first take one lock on the hub, so only one of them ever renews. The role goes back by itself. It takes 9 small jobs, and it stays off until the last one.

## 1. Which machine: sat

- **What went wrong.** The renewing box was silent twice in two days: 2026-12-29 05:54Z to 08:32Z and 2026-12-30 01:23Z to 08:21Z (hub table `box_beats`). Both times the login ended meanwhile (07:31Z, 07:53Z) and the third box had no working login for 67 and 36 minutes (its `agent-login-check/cron.log`).
- **Why sat.** It is a cloud machine, so it can be restarted from afar (`prd.env.yaml:297-311`; the automatic restart is off, `:305`), it is already trusted with the hub's copy (`:292`), and its longest gap between two beats in those 48 hours was 30 seconds.
- **Why not the others.** The third box was not silent either, but it is a PC, and our restart job never touches a PC (`prd.env.yaml:299-300`). The member's PC never renews for the fleet.

## 2. How sat knows that the renewing box is silent

Every minute sat asks these four questions. Four times yes = it renews. One "no" or one "could not read" = it does nothing.

1. **Is the renewing box silent for everybody?** The hub has had no beat of it for 10 minutes, and the same answer holds a fresh beat of sat itself. The hub writes the time (`csi-spl-api/src/go/spool-hub-api/internal/hub/box_beat.go:103`), so a bad line between the two machines, or a wrong clock on one of them, does not count. The answer must also hold an older beat of the renewing box: the hub answers an unknown name with an empty list, not an error (`box_beat.go:123-140`), so no beat at all means "could not read". The hub keeps beats for two days, so after two days of silence sat stops and a person signs in.
2. **Is it late?** The login ends in under 12 minutes. The renewing box renews 20 minutes before the end (`LC:488`), so it had 8 minutes to do it.
3. **Has nobody renewed yet?** The hub's copy is still the old one, and a fresh test call with the old login still works. A renewal ends the old login at once: at all five early renewals from 2026-12-28 to 2026-12-31 the third box's test call failed 17 to 19 minutes before the login's own end (`agent-login-check/cron.log`). So this also finds a machine that renewed but cannot reach the hub. It must be a new test call, not the result that is reused for 300 seconds (`LC:91`).
4. **Did sat get the lock?** Section 3.

**Limit:** if the renewing box beats but its renewal fails or does not run, sat stays quiet, as HUM-10 chose. Today there is a second chance: an agent on that box renews by itself about 5 minutes before the end (`LC:514-516`, [spec.md](spec.md) 9). Job 6 takes that chance away, so all Claude agents then stop until the job is repaired; if the token was perhaps used, only a sign-in by a person helps. The warnings go out as today: 60 minutes before the end (`LC:530-547`) and when a renewal fails (`LC:513`, `:516`).

## 3. How two machines never renew at the same time

A renewal uses up a one-time token. A second use can end the whole sign-in (spec.md 9.4, not proven with the real vendor; `AR` row 10b: nothing stops it today).

- **One lock per login copy, on the hub.** The table `fleet_leases` already lets exactly one writer win (`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lease_postgres.go:78-99`). Both machines take the lock before they use the token, then read the hub again.
- **The lock never runs out by time.** It is given back only when the token was surely not used. Otherwise nobody tries this copy again, and an alert asks for a sign-in.
- **The renewing box comes back in the middle.** Its renewal job finds the lock taken and waits for the new copy. But its running agents do not ask any lock: they renew by themselves near the end (spec.md 9.4). So its live login must hold no token (job 6). The token lies in a private folder that no agent reads, only the renewal job and the sending of a login. **Without this the stand-by is not safe.**
- **A person signs in by hand, on any trusted machine.** The vendor's sign-in writes the token into the live login. Our helper drops it only when the helper itself writes the file (`CRED:332-355`), and a machine does not fetch back the copy it sent (`internal/hub/auth_replica.go:389-390`). So today the token stays there, and after the next renewal elsewhere an agent on that machine can use it a second time. Job 3 closes this on sat, on the third box and on the member's PC, job 6 on the renewing box: every minute, and before any sending, a token found in the live login is moved to that machine's private folder. A login leaves a machine only from that folder, so no other machine can renew it while an agent here can still use its token.
- **Not proven:** what an agent does that read the login in that first minute. The tests of jobs 3 and 6 run the real program against a stub vendor, as spec.md 9.4 did; if the agent keeps the token in memory, the job also restarts it.

## 4. How the role goes back

There is no hand-over step. The renewing box wakes up, takes the newer copy from the hub (it carries the token), and is first again at the next end: 20 minutes before it, not 12. Any machine deletes its private copy when the hub holds a later one from another machine.

| edge case | what happens |
|---|---|
| sign-in by hand on sat, the third box or the member's PC | the token goes to the private folder there, the login goes to the hub with it, and the renewing box takes it and renews next time |
| sign-in by hand on the renewing box | the same with job 6; the hub then has the new login and the others fetch it without the token, as today |
| the renewal fails while the renewing box still beats | sat stays quiet. Token surely not used: the lock is given back and the job tries again each minute, also after the end. Token perhaps used: the lock stays, all Claude agents stop, a person signs in; a new sign-in is a new copy with its own lock |
| both silent | the login ends; HUM-10 signs in on any trusted machine that is on, or the renewing box wakes and renews late (on 2026-12-30 the hub had its new copy at 08:25Z) |
| sat itself has no working login | question 3 says no: sat does nothing and warns |
| network split | a machine that cannot reach the hub gets no lock, so it does not renew |
| wrong clock on sat | sat compares its clock with the hub's time on its own beat; more than 2 minutes apart = it does nothing and warns |
| renewal wrote only half | first the private copy, then the live login, each in one step (`CRED:380-395`); a run that stopped in between is finished by the next one; a renewed copy that did not reach the hub is kept and sent by the next run; if it is lost, the lock stays and a person signs in |

## 5. What exists and what is new

- **On master:** the hub's copy and its rules; the early renewal (`LC:487-518`); a new login is sent at once, and a dead one fetched at once (SPL-10026, `AR` 2.5); publish and fetch take the agent kind from a list, but only claude is switched on (`all.env.yaml:1668-1671`, `:1692`; SPL-8932 part 1). SPL-10220 has not started and changed nothing here.
- **Not on master:** SPL-9719 built a stand-by in five versions; the last has 1,090 new lines. All failed review, and HUM-10 parked it on 2026-12-29. Version 5 (`b7b58fa119`) failed on two small faults with known fixes. We take its parts in small jobs. This plan replaces SPL-9719.

| job, about 200 lines each | red test (fails before the job) | way back |
|---|---|---|
| 1. The two faults of version 5, where master has them too (`CRED:499-512`, `:556-558`) | a failed read, or a login that has just ended, must not count as "renewed" | revert |
| 2. A login is sent from the private folder when that holds the same login, else from the live login, and never without its token. This is the helper's `get` and `fget`, so it covers the publish to the hub (`spl-auth-replica-publish.func.sh:140-141`; its check `:145` must compare the login's id, not the file) and the ssh push to sat and pull from it (`LC:448`, `:473`), which stay: sat still drops the token on arrival | token only in the private folder, then a renewal: the hub holds the new copy with its token and sat gets it; a login with no token anywhere: refused | revert, only after 3 and 6 are off |
| 3. After a sign-in by hand the token goes to the private folder (sat, the third box, the member's PC), under the vendor's own refresh lock; from then on a login is sent only from there | sign-in on sat, then a renewal by the renewing box while an agent on sat calls: the token is used once | setting off = as today, only after 7 is off |
| 4. The lock: take, give back, read again | two machines at once: one wins; hub silent: "could not read" | revert, nobody uses it yet |
| 5. The renewing box takes the lock before it renews | lock held by sat: the token is not used | setting empty = as today, only after 7 and 6 are off |
| 6. The renewing box's live login holds no token, whoever wrote it (sign-in, renewal, copy from the hub or by ssh); its renewal job reads the private copy and also renews after the end (today only before it, `LC:495`) | an agent that wakes with an ended login does not use the token; a sign-in by hand there: the same | setting off = the token goes back into the live login, only after 7 is off |
| 7. sat's check of section 2 and one renewal | each question answered "no" or "could not read", also a beat list without the renewing box: token not used | setting empty = no stand-by |
| 8. sat renews again if the silence lasts, from its private copy (it cannot open its own copy on the hub, `internal/hub/auth_replica.go:389-390`) | two ends in one silence: the second is renewed too | setting empty |
| 9. Switch it on, after one trial with HUM-10 at hand | the trial: beats stopped, sat renews once, the role goes back | setting empty |

**The way back has one order:** first 7 (the stand-by), then 6, then 5 and 3, and 2 last. With sat still on, a renewing box without the lock or with the token in its live login could renew beside sat.

**The two SPL-9889 switches.** Nothing sets `CRED_REPLACE_ONLY` or `LOGIN_CLAUDE_BIN`: `git grep -lE 'CRED_REPLACE_ONLY|LOGIN_CLAUDE_BIN' b060a0fde8` names only the two scripts that read them, their two tests and `AR`. This plan does not need them. Job 1 removes them and keeps the protection against a half copy (`4492c87a99`).

## 6. What HUM-10 decides

"The renewing machine" is the one that renews the Claude login for all machines today.

1. **Is sat the stand-by, the machine that renews the login while the renewing machine is silent?** Recommended: yes. The price: a second machine may then renew the login, but only with the lock of question 2. After two days of silence sat stops too, and he signs in once.
2. **May the login be renewed only by our own renewal job, after it took a lock on the hub, and no longer by the agents themselves?** Recommended: yes, without it two machines can renew at once and end the sign-in for all. The price: today, when the job fails, an agent on the renewing machine still renews by itself about 5 minutes before the end. That second chance goes away. All Claude agents on all machines then stop in two cases: the hub is down for the whole last 20 minutes (until it is back), or the job fails or does not run although the renewing machine is on (until the job is repaired; if it broke off in the middle of a renewal, only a sign-in by him helps). sat does not step in in the second case, because the machine is not silent.
3. **Do we build this in 9 small jobs from the parts of SPL-9719 (the earlier stand-by that failed review five times) and close SPL-9719?** Recommended: yes. The price: no stand-by works before the last job is done.
4. **May we do one real trial in the daytime, while he is at hand?** Recommended: yes. The price: if it fails, all Claude agents on all machines stop until he signs in once.
5. **If the renewing machine and sat are both silent, is a sign-in by him enough, with no second stand-by?** Recommended: yes. The price: all Claude agents stop until he signs in on a trusted machine that is on, or the renewing machine wakes up.
