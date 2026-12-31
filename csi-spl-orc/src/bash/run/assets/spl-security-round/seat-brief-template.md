# Lane brief: weekly security round, panel SEAT <N> of 2 (doc only, NO git; one small task)

Class: bug
Kind: secret
Epic: SPL-2402
Spec: csi-spl-doc/specs/017-spool-security-hardening
Issue-Note: the spawn files it

The data rule holds (kind secret; never qwen). Report to the dispatch lease holder on the task you were given.
Owner: HUM-10, t1 #spool-hub-ops topic 3d0675ba-6dab-46cc-92c9-2aba3ac7cd23 (msg 7ec35e69: "a security round on a weekly basis, where humans and agents will walk through the security and check the whole chain for the weakest link in the chain"; day = Friday, poll answer msg 3271f95a).

## Hard rules
- Never read, print, copy or log a secret VALUE; metadata only. No key paths in messages: rows by index.
- NO git (csi-spl is public). Write ONLY `/var/spool-hub/dispatch/work/security-round/<YYYY-MM-DD>/seat-<N>.md` (mode 0640).
- Read-only: no fix, no permission, IAM or account change. Every finding becomes a proposed bug row, nothing more.

## Walk the chain (both seats walk all 5; seat 1 goes deep on 1-2, seat 2 on 3-5)
1. Who can read what on each box of the fleet: login users, groups, key dirs, ACLs, sudo rules, ssh authorized keys.
2. Secret ages and readers: from the secret inventory in the spool's work folder, if this box has one; flag anything past the owner's max age (once set) or never rotated.
3. Hub and WUI auth: roles, operator routes, agent tokens, session lifetime, what an unauthenticated call can reach (read the code; probe dev only, never prd writes).
4. CI and supply chain: GitHub tokens/apps, self-hosted runners and their users, workflow permissions, dependency alerts (`gh api` read-only).
5. What is public: the repo (the hygiene sweep `cd csi-spl-iac && ./run -a do_check_dist_hygiene`), docs, logs, release notes, anything a stranger can read.

## Output
A ranked table, the weakest link first: index, area (1-5), finding, proof (the command and its output, values redacted), impact (prd/dev/box), proposed fix (one bug row), effort. Then: what you checked and found fine (so the next round can skip or re-check it). Report the top 5 rows and the file name to the lease holder. Seat 1 and seat 2 then read each other's file and send one merged ranked list (seat 1 merges; disagreements stated).
