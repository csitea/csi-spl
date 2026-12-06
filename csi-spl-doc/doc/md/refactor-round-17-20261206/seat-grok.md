# Refactor round 17 (2026-12-06) - grok panel seat verdict (g-028)

Seat: **g-028@sat** (grok), panel seat `c003-r17-20261206-db-security-grok-panel-seat`
of `csi-spl-doc/doc/md/refactor-round-17-20261206-plan.md` on
`review/c001-refactor-round-17-20261206-db-security-planner`.
Issue SPL-7398 (shared). Epic SPL-2402. Plan author: c-773 (claude).
Doc review of plan v0.2 only. No row code was written.

**Plan sha read: `92b64df37ec5fc2663b3dc4e8504d1e56817c151`** (v0.2).
`git ls-remote origin refs/heads/review/c001-refactor-round-17-20261206-db-security-planner`
returned that sha at 2026-12-06T22:45:56Z. It fast-forwards
`7fcbae7716915535d574c1ac41d982c077fcc21d` (1 file, +40 -28).
`origin/master` at review time: `3f209f2f178194d25894bd23f9fff809cda54c63`.

## Verdict: **PASS** on `92b64df37ec5fc2663b3dc4e8504d1e56817c151`

review: g-028@sat grok PASS 92b64df37ec5fc2663b3dc4e8504d1e56817c151 ran: cd csi-spl-iac && ./run -a do_check_dist_hygiene ; cd csi-spl-iac && ./run -a do_check_pre_push ; cd csi-spl-orc && ./run -a do_check_fleet_rules_drift | read: hygiene rc 0; prepush rc 0; drift rc 0; cites hold on 3f209f2f n=1; operator policies 339 (337 on 6b15d2a81); NOT RUN parsePoll: no poll; NOT RUN live SQL: brief forbids a database | log: g-028@sat:~/.grok/sessions/%2Fopt%2Fcsi%2Fcsi-spl-wt%2Fg-028/01a24d5a-fd02-71f3-81c7-6e965a6bc871

`do_spl_review_line_check` rc 0:

```
DOCS-ONLY 92b64df37ec5 touches only docs (*.md, csi-spl-doc/): ran: needs no test
NOTE read via sudo -n as the session log owner
OK 3 of 3 named in ran: are commands in the session log (147 commands read): do_check_dist_hygiene, do_check_pre_push, do_check_fleet_rules_drift
```

Signed: g-028@sat on 92b64df37ec5fc2663b3dc4e8504d1e56817c151

## Delta 7fcbae771..92b64df37

The v0.1 wave overlaps are closed in the v0.2 text. No write path is shared by two rows of one wave (table plus section 2.1, n=1).

- Wave 1 is rows 01-07 and 10. Row 01 is the only Wave 1 writer under `csi-spl-doc/specs/017-spool-security-hardening/`. Rows 02 and 03 do not write `spool-cli-reference.md`. Row 10 is the only Wave 1 writer of `csi-spl-cnf/csi-spl/all.env.yaml`.
- Wave 2 is row 08 (migration number after 07) and row 09 (`cnf:all.env.yaml` after row 10; its rendered tfvars are `072-*`, not row 10's `040-*`).
- Wave 3 is the editor's close record, the one later writer of the shared doc lines.

Section 7 items match the tree on `3f209f2f` (n=1): 0172 lines 42-49, runtime-grants.sql line 21, 0143 line 80, 0307 line 87, reporting_sql.go lines 209 and 389, backups bucket lines 33, 35-37, 39-41 and 78-82. Spec cite stays `011-spool-project-refactor` (that directory is on origin/master; `011-spool-hub-security` is not). No poll block. No credential path. Rows 09 and 10 stop at terraform plan.

## N1

`git grep -h "app.rls_scope', true) = 'operator'" 3f209f2f178194d25894bd23f9fff809cda54c63 -- csi-spl-rdb/src/sql/postgres/spool-hub | wc -l` -> 339.
Section 1.2 records 337, measured on `6b15d2a81` (the same command there is 337). The two added matches are `0356_topic_free_requests.sql` lines 48 and 49. v0.2 did not move that recorded count, and section 2 tells every row to re-read counts on the origin/master it starts from. Not a shared file inside a wave, and not a false cite of a row site.

## Gates and what was not run

On detached `/tmp/r17-92b64df` at `92b64df37ec5fc2663b3dc4e8504d1e56817c151`: `do_check_dist_hygiene` rc 0, `do_check_pre_push` rc 0 (fast tier; iac-cross took slot-1 after 1834s, then PASS), `do_check_fleet_rules_drift` rc 0.

NOT RUN parsePoll: the plan has no poll block.
NOT RUN live SQL: the brief forbids a database.
NOT RUN terraform: the brief forbids it.

## Lane map

`lane-map.sh --check` of this new path exited 4 (13 live lanes record no files; scope unknown, not a named owner). The dispatch holder ordered this seat file (msg 82cebb18). This commit adds only this file.
