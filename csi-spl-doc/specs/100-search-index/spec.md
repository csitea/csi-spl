# 100 Search index: a message search that stays fast as a workspace grows

Version v1.4 (2026-12-28): section 5.2, below the cap the archive test stays a probe per row (SPL-9692).
Version v1.3 (2026-12-27): section 5.2, the topic section above the cap (SPL-9692).
Version v1.2 (2026-11-22): section 15 adds the calendar entries (SPL-6251).
Version v1.1 (2026-10-25): section 14 adds the Qto documents (SPL-3337).
Version v1.0 (2026-10-06). **Panel consensus recorded** (section 12). Doc only;
the build starts on consensus (owner rule 2026-10-05). Each rdb file still
needs the owner's go before it is applied.
Owner order: t1 2b25c535, msg 64a4990e (HUM-10). The lessons it carries come
from t1 6d5bd334. Spec panel: the author holds the pen, plus three reviewers.
**Seat note:** agy has no binary on the box this panel runs on, so a claude
agent (c-372) holds the pen. grok is at its weekly limit, so a claude agent
(c-369) holds the grok seat (r1). r2 (c-370) and r3 (c-371) are claude agents.
Research: `research/` (one file per seat, plus the author's scratch probe).

Paths: `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`,
`store/` = `csi-spl-api/src/go/spool-hub-api/internal/store/`,
`hub/` = `csi-spl-api/src/go/spool-hub-api/internal/hub/`.

Every number carries **version / tree / n**. Where something is not measured,
the spec says **unmeasured**, **arithmetic** or **unchecked**.

## 1. The ask, in one paragraph

Design a search index that keeps `GET /v1/view/search` inside its 5 s budget
(search-v1 section 5.1) as workspaces grow. Weigh a vector database, an extra
index and an external engine, and recommend one. Answer the owner's five
questions (section 3). The full text is in the topic, and the build starts on
panel consensus.

## 2. What we know

### 2.1 From prd (relayed by c-002, provenance in the topic)

| fact | version / tree / n |
|---|---|
| The GIN on `messages.search_tsv` is never used: `messages` is FORCE RLS (rdb 0014) and `ts_match_vq` is not LEAKPROOF. rdb 0122 dropped it (prd `idx_scan 0`, 12 MB) | prd `pg_stat_user_indexes` since 2026-09-18 (0122 comment) |
| The owner's query: 45.7k buffers, 4.1 s cold / 67 ms warm | c-389, EXPLAIN on prd, n=1 each |
| t1 `messages`: 18 801 rows, 110 MB | prd, n=1 |
| After rdb 0135 (`search_sig`): 3 252 ms -> 126 ms, 40.7k -> 31.6k buffers, still a seq scan of 22k rows | prd, hub 4ff91fbc1, schema 0135, n=2. **AFTER-cold may be partly warm** (it ran right after BEFORE). The ratio is suggested, not demonstrated (r1, challenge 2) |
| One word at a time lets 705 of 3 277 signed rows through; all words together let 29 through | prd via c-001, schema 0135, n=1 |
| A signature on every row: hidden-unread budget 4 435 -> 6 759 buffers | `TestHiddenUnreadBufferBudget`, LOCAL pg16 only |
| Retention is 30 days (`grep -n retention_days csi-spl-cnf/csi-spl/prd.env.yaml` -> 128) | cnf on `ebfe1fbc` |

Read-only prd reads by c-001 as the runtime login `spool_hub_rt`: hub 2.0.5 /
`0c9203ca` / schema 0137, 2026-10-06T15:29Z, n=1 each (r3 section 3,
`7e96185f`):

| read | value |
|---|---|
| t1 messages / word postings / avg / max per message | 19 244 / 1 580 634 / 82.1 / 1 024 |
| all tenants: word postings | 1 787 260 |
| database / `messages` total | 162 MB / 132 MB (heap 39, TOAST 76, indexes 16) |
| posts in the last 24 h, all tenants | 943, so ~28k rows in steady state at 30-day retention |
| `shared_buffers` | 128 MB |
| extensions `btree_gin` / `vector` | 1.3 / 0.8.5 **available**, neither installed |
| `texteq`, `text_lt`, `text_ge` / `ts_match_vq` LEAKPROOF | true / false (the local catalogue holds on prd) |
| tier / all 7 tenants | db-f1-micro (measured); 22 369 rows, 132 MB, t1 ~84% (the 10x-B baseline). r1 section 9, `53f836f3` |
| BYPASSRLS | only `cloudsqladmin` (owned by Cloud SQL); no login we own has it, so S1r or B are the only paths (r1 section 9) |


### 2.2 From the author's scratch probe (this spec)

`research/author-scratch-pg16.md`: PostgreSQL 16.15 in local docker (**not
Cloud SQL**), tree `ebfe1fbc`, 60k synthetic rows, n=1 per plan. It shows
which PLAN Postgres picks, not prd ratios. The LEAKPROOF flags below hold on
prd as well (2.1).

| path (run as a non-owner runtime role) | plan | buffers |
|---|---|---|
| today: `search_tsv @@` on FORCE-RLS `messages` | Seq Scan | 1 578 |
| **S1**: SECURITY DEFINER owned by the table owner | seq scan (FORCE binds the owner as well) | 1 704 |
| **S1r**: SECURITY DEFINER owned by a NOLOGIN role that a `TO <role> USING (true)` policy lets through | **GIN** | 77 |
| **S2**: SECURITY DEFINER over a side table with RLS ENABLED, not FORCED | **GIN** | 65 |
| **B**: word table under FORCE RLS, btree `(word, tenant_id, msg_id)` | **Index Only Scan**, exact and prefix | 4 |

On 16.15, `texteq`, `text_lt` and `text_ge` are LEAKPROOF and `ts_match_vq` is
not (`pg_proc.proleakproof`). So a btree on a plain word column CAN serve a
query under FORCE RLS, and an operator on `tsvector` cannot.

**Correction to r1's S1 (research/r1-grok-standin.md section 2.2).** A definer
function owned by `spool_hub` does not get past FORCE RLS. The owner is bound
as well, and the hub runtime `spool_hub_rt` owns nothing since the 017 T029
owner split. S1 works only as **S1r**: a separate NOLOGIN role owns the
function, and one policy lets that role through. S1r needs no BYPASSRLS, which
answers r1's U10 in part. r1 asked for this to be proven on Cloud SQL, and
that check is still open as phase P0 (section 9).

r3 (c-371, `research/r3-claude.md` section 1.2) proved the same mechanism
independently, on local pg 16.15 with 3 tenants x 60k rows (n=1). It used a
`FOR SELECT TO spool_search_reader USING (true)` policy, and the plan was a
Bitmap Index Scan on the GIN with 5 buffers. It also found that
`tenant_id` is only a Filter there: one GIN serves every tenant.

Real word counts, from dev t1 (dev hub 2.0.5, `0c9203ca`, schema 0137, n=1,
via c-001, in r3 section 3): 13 026 messages hold 1 018 536 distinct-word
rows, avg 78 and max 1 021 per message.

## 3. The owner's questions, answered

### 3.1 Inside Postgres outside RLS, or outside Postgres?

**Inside Postgres, with one audited lift path (S1r).** The index the hub needs
already existed (the GIN that rdb 0122 dropped). The only obstacle is that RLS
will not use it. S1r removes that obstacle for one predicate in one function,
and the hub's statement stays under FORCE RLS for every row it returns.
Everything outside Postgres (sections 4.4 to 4.6) adds a copy of the data, a
sync path and an isolation story that has to be built again from zero.

### 3.2 Exact words or meaning?

**Exact and prefix words only.** The query that failed was an exact title.
The search-v1 grammar (`from:`, `in:`, phrases, `deplo*`) is lexical, and a
vector search answers none of it better than a GIN does.

Semantic search would also cost more than its price tag:

- pgvector 0.8.5 is available on prd (2.1), so the cost is not the extension;
- a vector of 768 float4 is 3 KB per row (arithmetic), the same order as
  today's 5.9 KB average row. That is +56 MB now and +560 MB at 10x-A, on a
  0.6 GB instance (**unchecked** machine size);
- r2 measured pgvector (local, vector 0.8.7, n=1; r2 section 3.6). Its distance
  operators are not LEAKPROOF. Even so, `ORDER BY emb <-> $q LIMIT n` DOES use
  HNSW under FORCE RLS, with the tenant check as a Filter after the index. With
  many tenants that returns short or empty pages: a recall bug, not a leak.
  KNN also always returns the nearest rows, even when nothing matches, and has
  no phrase, negation or exact word, which the search-v1 contract promises.
  The reason to reject it is semantics and recall, not leakproofness;
- every post would go to an embedding provider (owner question Q2).

Cost in section 4.

### 3.3 How does tenant isolation stay provable?

Two doors, each tested on its own (section 6):

1. The function's body pins `tenant_id = NULLIF(current_setting('app.tenant_id', true), '')`.
   It takes **no tenant argument**, and an unset scope returns zero rows.
2. The hub's outer statement reads `messages` under FORCE RLS, exactly as
   today, so any id the function returns for another tenant comes back as no
   row.

A leak needs both doors to fail. The test fails on a leak at door 1 even while
door 2 still hides it (T1).

### 3.4 How do edits, deletes, expiry and archive reach the index, and how fast?

**In the same transaction, so the lag is 0.** S1r indexes the column
`messages.search_tsv` itself, a stored generated column, so:

| event | path (read from code on `ebfe1fbc`) | reaches the index |
|---|---|---|
| post | `INSERT` into `messages` | same statement (GIN fastupdate: the pending list is searched too) |
| edit | `store/message_edit_postgres.go:129` `UPDATE messages SET body` | `search_tsv` regenerates, same statement |
| delete / merge / channel delete | `DELETE FROM messages` (`message_edit_postgres.go:166`, `message_merge_postgres.go:44`, `channels_postgres.go:114`) | same statement |
| expiry | the outer query keeps `m.expires_at > now`; the sweep's `DELETE` (`store/postgres.go:627`) removes the row | at once (filter), then the row |
| archive | `archivedHideSQL` in the outer query, plus `topic_archive_postgres.go:161` | at once (filter) |

S2 would need a trigger plus a cascade for each of these. B would need a
trigger that rewrites one row per word on every edit.

### 3.5 The prd benchmark

Section 8: five queries, cold and warm, n >= 5 each, before and after. The
primary metric is buffers (hit + read). Time is secondary.

## 4. Options compared

"10x" in r1's two shapes (r1 section 1.1). **10x-A**: t1 posts ten times as
much, giving 188k rows and about 1.1 GB. **10x-B**: ten workspaces the size of
t1. All sizes at 10x are linear arithmetic from the prd 1x figures. Every $
figure is **unchecked** unless it is marked otherwise.

| # | option | isolation | sync lag | messages row width | storage now -> 10x-A | $ / month now -> 10x | rare word, cold, 10x-A |
|---|---|---|---|---|---|---|---|
| S0 | 0135 + the 512-char lane (status quo) | unchanged | 0 | +128 B on signed rows | 0 | 0 -> 0 | scan of the whole tenant, ~10x today's buffers (arithmetic). Over budget cold (r1 section 1.2) |
| **S1r** | **GIN on `messages (tenant_id, search_tsv)` (`btree_gin`), read through one definer function owned by NOLOGIN `spool_search_reader`** | 2 doors (3.3); a new role-scoped policy | **0** | unchanged | 12 MB when 0122 dropped it (prd); ~40 MB now -> ~0.4 GB at 10x (arithmetic from 1.79 M prd postings x ~22 B, r3) | ~0 (DB storage; the tier is fixed) | GIN pages + matching rows: grows with log(rows) + hits |
| S2 | side table `message_search` + GIN, RLS not forced | 2 doors; a new table | 0 (trigger) | unchanged | + a copy of `search_tsv` (scratch: side 20 MB for 23 MB of messages) | ~0 | as S1r |
| B | word table under FORCE RLS, btree on `word` (r3's option A) | **no lift**: plain RLS + NULLIF policy | 0 (trigger, one row per word, no FK: r3 section 4) | unchanged | ~190 MB now -> ~1.9 GB at 10x (arithmetic from 1.79 M prd postings x ~106 B, r3), 1.4x `messages` | ~0 storage, a large write cost | ~4 buffers (scratch); no phrase positions (rechecked on `messages`) |
| S3 | in-process index in the hub | moves into Go code | rebuild on every deploy | n/a | hub RAM | hub CPU is ~80% of ~$60/env (relayed) | n/a |
| S4 | hosted engine | a vendor filter or key | async, seconds | n/a | vendor | a paid tier, tens of $ (**unchecked**) against ~$60/env | n/a |
| S5 | pgvector, semantic | needs S1r's lift as well | an async embedding call | +3 KB a row, or a side table | +56 MB -> +560 MB plus HNSW | an embedding API (**unchecked**, cents) | does not answer exact words |

### 4.1 Why S1r over S2

- Both lift RLS for one function.
- S2 also adds a table, a copy of every word index, and a trigger plus
  cascade for every row event.
- S1r reads the column that already exists and has nothing to keep in sync.

### 4.2 Why S1r over B

- B is the only option with no lift at all, and that is its whole case.
- It pays for it with one row per distinct word per message, rewritten on
  every edit: 78 rows a message on dev t1 (r3, n=1). In r3's local test the
  side table was 5x the GIN (73 vs 15 MB).
- It needs a chunked backfill and a per-tenant flag that marks it complete,
  and deletes by the row's own words (a FK cascade cost 17.6 ms a message,
  LOCAL, n=1, r3 section 4).
- It cannot check a phrase without going back to `messages`.
- B is the fallback if the owner refuses any lift (Q1), or if Cloud SQL dev
  refuses P0. Its correctness conditions (r2 section 3.5):
  - the word column is `COLLATE "C"`, so a prefix range is exact;
  - the prefix upper bound is `term < p || chr(1114111)`, not an
    incremented last character;
  - a body edit deletes and re-inserts the message's words in the trigger.

### 4.3 What S0 is now

0135 stays live as the fallback path while the hub probes for the S1r
function, the way `hasSearchSig` probes for the column. It is retired in phase
P5 after the prd benchmark is green.

### 4.4 to 4.6 Out of Postgres

S3 rebuilds from a full read of `messages` on every deploy, which is the scan
this spec removes. It would also lock in `max_instances: 1` (r1 section 4).

S4 and S5 send message text out of the estate (Q2). They make deletes and
expiry an async promise, and S4 doubles the estate's cost or more.

Rejected for now, on the size, data-flow and isolation grounds above, not on
price.

## 5. Recommendation

1. **S1r.** Bring back the GIN on `messages`, built as
   `USING gin (tenant_id, search_tsv)` with `btree_gin` (r3) so one tenant
   never pays for another tenant's matches (10x-B). Read it only through
   `spool_search_candidates(...)`, a SECURITY DEFINER SQL function owned by the
   NOLOGIN role `spool_search_reader`, pinned to the session tenant. The hub's
   statement stays under FORCE RLS.
2. **No vector search and no external engine.** Revisit only when the owner
   states a need for search by meaning and says whether text may leave the
   estate.
3. **0135 is a fallback, then removed.** Hold the 512-char lane (Q5). Cost the
   DB tier as its own line item at 10x (Q4).

### 5.1 The function's shape

```sql
spool_search_candidates(q tsquery, cap int)
    RETURNS TABLE (msg_id uuid, received_at timestamptz)
    LANGUAGE sql STABLE SECURITY DEFINER ROWS 200
    SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT m.msg_id, m.received_at FROM public.messages m
    WHERE m.tenant_id = NULLIF(current_setting('app.tenant_id', true), '')
      AND m.search_tsv @@ q
    LIMIT cap + 1
$$;
```

**The function returns the whole candidate set, never a page** (r2 O1). An
earlier draft (v0.3) put the read door, the keyset and the LIMIT inside the
function. NOT, `from:`, `in:`, `is:` and `has:` would then drop rows from a
page that was already limited, and the next keyset would start after rows
never shown: rows skipped for good.

- **Order, keyset, LIMIT and every predicate stay in the hub's outer
  statement**, exactly as today.
- **One candidate call per page, then the hub branches in Go** (r1 O-r1-2, r2's
  build note). The function is never called twice for one page, so a write in
  between cannot switch the path mid-page:
  1. **Probe.** A batch of the tenant scope plus
     `SELECT msg_id FROM spool_search_candidates($q, $cap)` returns at most
     `cap + 1` ids to the hub.
  2. **Statement.** At most `cap` ids: the hub's statement adds
     `AND m.msg_id = ANY($ids::uuid[])` and nothing else changes. Exactly
     `cap + 1` ids: the hub discards them and runs today's statement
     unchanged.
- **The rule: the id filter is never applied to a truncated set.** The
  function's `LIMIT cap + 1` has no ORDER, so a full set is an arbitrary
  subset, and filtering against it would silently drop matches. T7's
  above-cap run checks exactly this.
- Each statement is its own batch under the same scope and the same per-request
  budget (section 5.2). The probe costs one extra round trip.
- **Above the cap, the hub takes today's path.** If the function returns
  `cap + 1` rows, the word is common, and today's `messages_received`
  backward scan fills a page fast exactly then (8.4 ms on prd, v1.7.5, n=3).
  Over the cap is a plan choice, not an answer change.
- **Where to set `cap`** (arithmetic, to be tuned in P4). The probe
  heap-fetches up to `cap + 1` rows: the GIN holds TIDs, not `msg_id`, and r1
  is right on this. The backward scan for a word with k matches among N rows
  reads about N / k x page rows before its page fills. The two cost the same
  near k = sqrt(N x page). For t1 that is sqrt(19 244 x 21), about 640 rows,
  and about 2 000 at 10x-A. **`cap` starts at 500.** P4 tunes it against
  Q-common's probe cost and Q-rare's candidate cost.
- **Relevance sort ranks every candidate** when there are no more than `cap` (500);
  above it, today's ranking path. No contract change, so Q6 is withdrawn.
- **`q` is built from the AND-chain walk** that `sigAll` uses
  (`store/search_postgres.go`: only AND chains from the root, never under an
  Or or a Not; r2 O2). It is NOT built from `Query.Positive`, which holds both
  sides of an OR (`search/grammar.go`). The walk's text terms (phrase or not)
  are combined with `&&`, and a prefix term carries `:*`. When the root has no
  such term (`from:` only, OR-only, NOT-only), the query keeps today's path.
  The outer `@@` stays, so phrase positions and the `COALESCE` / `NOT`
  semantics stay exact (r2 3.3.2).
- **Definer hygiene** (r2 O3). The body names `public.messages`, and
  `search_path` ends in `pg_temp`. Otherwise `pg_temp` is searched FIRST for
  tables, and a temp table the runtime creates named `messages` would shadow
  the real one inside the definer. T3 asserts both.
- **LANGUAGE sql, never plpgsql** (r1). The body is planned with each call's
  values. T10 checks this.
- **`ROWS 200`** gives the outer planner an estimate instead of the SETOF
  default of 1 000 (r2 3.3.4). SECURITY DEFINER is never inlined, as
  intended: inlining would bring the caller's RLS back.
- **The function holds no read door, expiry or archive.** It is the tenant pin
  and a match, nothing more, so the privileged surface is four lines. Its only
  output is ids the outer statement refilters under FORCE RLS.

**The rule for any index outside `messages`' own RLS: the index proposes,
Postgres disposes** (r2 3.7). The index returns candidate ids for the
session tenant. The final statement is today's, under RLS, with `cond()`,
the read door, expiry and archive. A leak in the index then surfaces no row,
and a stale index gives false negatives only.

### 5.2 Sections

| section | after S1r |
|---|---|
| messages | `spool_search_candidates` |
| topics | `topicCandidates` takes its task ids from the same function. Above the cap: see "Topics above the cap" below |
| relevance sort | ranks every candidate up to `cap` (500); above it, today's path (5.1). No contract change |
| files, `has:code` | unchanged, out of scope (r1 U5, U7) |
| topics, the title | read by primary key, for the topics that need it only (v1.3; until then `array_agg(body)` detoasted every body of every scoped task, r2 2.3) |

**Topics above the cap (v1.3, SPL-9692).** The message section fills its page
from the newest rows and stops; the topic section cannot, it aggregates every
topic the reader sees. For a common word the statement probed `messages` for
every message the reader sees: four index probes for the archive and one for
"does this topic hold the word". On prd, hub 1.2.3, 2026-12-26, both searches
that answered 503 `search_budget` (7.14 s and 7.11 s) were cut in this
statement (n=2, the Postgres log). Now:

- the word is matched in the one scan of the reader's messages, and a topic
  goes on only when its FIRST message matches (`topicFirstHit`): the title is
  that message's first line;
- the archived rows are read once, as hashed sets (`archivedSetSQL`). Only when
  the probe gave no ids: with ids (at or below the cap) the statement keeps the
  probe per row of the other searches (`archivedScopeSQL`), since reading the
  whole archive for a few topics made a rare word slower (v1.4);
- the title and the row are read by primary key, on a `uuid` that is never
  cast: a cast is not leakproof, so under RLS it turns the lookup into a scan;
- a top-level `in:` channel still narrows the topics by its index.

Local pg 16, 204 183 messages in 42 224 topics (1 065 MB; prd t1 has 234 460
in 42 224), warm, a word in a fifth of the messages: 717 118 -> 56 593 buffers,
1.7-3.0 s -> 0.4-0.5 s (n=3), the same rows in the same order for 22 query
forms, 13 of them with rows. `in:` a small channel costs more: 12 393 -> 30 194 buffers, 35 -> 148 ms
(n=1). Cold reads were not measured. `TestSearchTopicsCommonWordBuffers`
and `TestSearchTopicsRareWordBuffers` count the buffers.

Buffers on the tests' 6 000 messages in 300 topics, a sixth archived, jit off
(v1.4, n=1 each), the same rows in the same order:

| search | before SPL-9692 | v1.3 | v1.4 |
|---|---|---|---|
| a word in 1 message | 153 | 1 234 | 162 |
| a word in 300 messages (below the cap) | 41 336 | 6 391 | 56 383 |
| a word in every message (above the cap) | 54 313 | 5 492 | 5 492 |
| `in:` a channel of 2 topics | 313 | 1 539 | 1 539 |

Two rows are still above the old statement: a word just below the cap (the
planner runs the topic filter after the archive probes) and `in:` a small
channel (no ids, so the set).

**The budget is per request, not per statement** (r2 2.5,
`hub/search.go`). `statement_timeout` is 5 s per section, and the sections
run in sequence under one context of budget + 1 s. Two sections of 3 s each
return a 503 with no statement past 5 s. Section 8 measures both, per
request and per statement.

**While 0135 stays as the fallback**, one invariant query belongs in the
post-migrate and post-upgrade checks, because `hashtext` is not documented
as stable across major versions and a change would make silent false
negatives (r2 2.1.5). It must return 0:
`SELECT count(*) FROM messages WHERE search_sig IS NOT NULL AND search_sig <> spool_search_sig(search_tsv)`.

## 6. Tenant isolation: the tests that must fail on a leak

All on Postgres in `hub-pg.tst.sh`, as the runtime login (not BYPASSRLS).
Seed: tenants A and B, each with a shared word, a word only that tenant has,
and a DM between two other members.

| # | test | fails when |
|---|---|---|
| T1 | `spool_search_candidates` with scope A returns A's ids only; scope B returns B's only; scope unset or `''` returns 0 rows, also under the operator scope (`app.rls_scope = 'operator'` leaves `app.tenant_id` unset; r1 section 9) | the tenant pin is wrong or missing (door 1, on its own) |
| T2 | **planted leak** (r3 T5), in a ROLLED-BACK transaction inside the test, so it runs in CI on every push and never turns trunk red. Replace the function with one that has no tenant pin, **as the migrate / owner login** (the runtime cannot, by T4; never weaken T4 so that T2 can pass). T1's direct call must then FAIL, and the API-level T6 must still PASS (the outer RLS still filters) | T1 is vacuous, or door 2 is gone |
| T3 | catalogue: the policy is `FOR SELECT` and `TO spool_search_reader` only; `messages` is still FORCE RLS; `spool_search_reader` is NOLOGIN NOBYPASSRLS, has no members (`pg_auth_members`), owns exactly one function, holds column SELECT on `messages` only. The function has no tenant parameter, `prosecdef`, `search_path` = `pg_catalog, public, pg_temp` (pg_temp LAST), and its body names `public.messages` (r2 O3) | the role can be logged into, joined or widened |
| T4 | `NOT pg_has_role(<runtime login>, 'spool_search_reader', 'MEMBER')` (r1 section 8). The runtime login cannot `SET ROLE spool_search_reader` and cannot `ALTER` or `CREATE OR REPLACE` the function. Plant once, in a rolled-back transaction: `GRANT spool_search_reader TO <runtime login>` must turn T4 red | the runtime can read every tenant through the `USING (true)` policy, outside the function (017 FR-SEC-014 (e)) |
| T5 | `do_spl_db_rls_check`: the SECURITY DEFINER functions the runtime can EXECUTE are exactly `{spool_search_candidates}`. Any other one reports `liftable` | a second lift path appears unnoticed |
| T6 | `TestCrossTenant*` search cases run on the S1r path (the probe is on) as well as the 0135 path | door 2 regresses |
| T7 | **paging never skips** (r2 O1): for every seeded query that mixes text with NOT, `from:`, `in:`, `is:` or `has:`, walking every page with the keyset through the candidate path returns exactly the rows, in the order, that today's scan path returns. Run it for both a below-cap and an above-cap word | a page comes back short, or a row is skipped across pages |
| T8 | answer unchanged (r3 T1): on a fixed corpus, every search-v1 form (word, phrase, prefix, AND, OR, NOT, mixed; including `foo OR bar`, which an AND of `Query.Positive` would break, r2 O2) returns the same rows in the same order through the index path and the scan path, also after edit, delete, expiry, archive, move and merge | the index adds or drops a row |
| T10 | in one session, 6+ calls each: Q-rare's candidate call uses the GIN on every call, and Q-common's returns `cap + 1` and the hub takes the scan path on every call | a generic plan was pinned (plpgsql, or a prepared statement), or the cap switch is wrong |
| T9 | two tenants in the perf seed, one 10x the other: the small tenant's rare-word buffers do not grow with the big one | the GIN lost its tenant column |

## 7. Index freshness

Section 3.4: 0 lag for every event. The GIN pending list (`fastupdate`) is
searched by every scan, so a new post is findable at commit, by every
candidate probe that starts after it. The probe and the statement are two
batches, so a post committed between them can be missing from that one page.
That is a false negative only, and the next page or search shows it (r1, r2). One unmeasured
cost: the GIN on insert. Locally it was 730 vs 544 ms per 20k inserts (rdb
0122, scratch pg16, n=3, so +34%). That is DB CPU on a fixed tier, so it adds
no $. It must be measured on the prd shape (r1 U8, P4).

## 8. The prd benchmark (owner's question 5)

Run by the orchestrator (c-001), read-only, with `do_spl_search_measure`
(`MEASURE_N=5`), on t1. Same five queries before (0135 path) and after (S1r):

| id | query |
|---|---|
| Q-owner | `Example refactoring prompt (round 4)` |
| Q-common | `example` |
| Q-rare | a word in 1..3 rows of t1, chosen by a read-only count before the run |
| Q-prefix | `refact*` (r1: 0135 never helps a prefix) |
| Q-from | `from:<a t1 member>` with no text (r1 U3; must not regress) |
| Q-zero | a word in no row of t1: the true worst case of the backward scan, which stops only when the page fills (r2 1.2) |
| Q-rel | Q-common with `sort=relevance` (`ts_rank_cd` reads the TOAST of every match, r2 2.2) |

**Metrics.**
- **Primary:** `shared hit` + `shared read` from `EXPLAIN (ANALYZE, BUFFERS)`.
  It does not depend on the cache or on neighbours, so it is the number that
  carries to 10x.
- Secondary: ms, with `read` and `hit` shown separately.
- A run is "cold" only if its `shared read` is > 0 on `messages` or the GIN,
  and is reported as such. A true cold run n>=5 needs a prd clone (Q3);
  without one, the first sample after an idle gap is reported apart from the
  rest, and says which it is (r2 5.1).

**Acceptance.**
- Q-owner, Q-rare, Q-zero and Q-prefix use at most 2 000 buffers, and their
  p95 per REQUEST is under 1 s.
- Q-rel stays under the budget per request.
- Q-common: its BEFORE buffers plus the probe, the probe reading at most
  `cap + 1` heap pages, and p95 per request under 100 ms (r1 O-r1-1). The
  probe runs before today's scan, so "1.2x BEFORE" would fail by
  construction.
- Q-from uses no more than 1.2x its BEFORE buffers (it never calls the
  function).
- No 503 in n=5.
- The perf test in CI seeds the query's OWN common words (owner lesson 5).

## 9. Build plan (after consensus; an rdb file needs the owner's go to apply)

| phase | what | where |
|---|---|---|
| P0 | prove the S1r plan on Cloud SQL **dev**, and that `btree_gin` is available there. The migration creates the NOLOGIN role (precedent: rdb 0126 creates `spool_public_export` NOLOGIN), hands it the function, and EXPLAIN shows the GIN as the runtime login | the migration from P1, on dev first |
| P1 | rdb 01NN: role, column grant, `CREATE POLICY search_reader_all ON messages FOR SELECT TO spool_search_reader USING (true)` (no write grant), `CREATE EXTENSION IF NOT EXISTS btree_gin; CREATE INDEX messages_search ON messages USING gin (tenant_id, search_tsv)` (the tenant column leads: T9), the function. Grant EXECUTE to the runtime in `spool-hub-roles/runtime-grants.sql`. GIN build time: **unmeasured**. It holds a SHARE lock on `messages`, so writes wait. Measure it on dev first (1.0 M word rows, close to prd). If it takes more than a few seconds, it cannot simply be made CONCURRENTLY: `store.Migrate` runs every file inside `pgx.BeginFunc` (`grep -n BeginFunc csi-spl-api/src/go/spool-hub-api/internal/store/migrate.go` -> 89, r1 section 8), and CONCURRENTLY refuses to run in a transaction. That needs its own task: either a per-file no-transaction marker in the runner, or a named iac action that builds the index outside it (Q7). Insert p50 / p95, n >= 20, 3 KB real-text bodies, with and without the index, on dev (r3 T7) | rdb, spool-hub-roles |
| P2 | hub: the function probe, as `hasSearchSig`. Messages section and `topicCandidates` through the function; the 0135 path stays as the fallback. A kill switch `SPOOL_HUB_SEARCH_INDEX=off` (env, r3) returns every query to today's path without a code deploy | store, hub |
| P3 | T1..T7, plus a buffer-budget test seeded with real-shaped words | store, hub-pg |
| P4 | prd benchmark (section 8), dev then prd, by the orchestrator | read-only |
| P5 | retire 0135: drop the trigger, `search_sig` and `spool_search_sig`, which narrows the long rows by 128 B. Owner go | rdb |

## 10. Unmeasured, and who closes it

| # | gap | closed by |
|---|---|---|
| G1 | S1r's plan on Cloud SQL (16.15 docker only so far) | P0 |
| G2 | GIN build time and lock at prd size | P1, scratch |
| G3 | insert cost with the GIN on the prd shape | P4 |
| G4 | a true cold n>=5 | Q3 |
| G5 | ~~B's real size on prd~~ **closed**: 82.1 words a post, ~190 MB (2.1) | - |
| G7 | whether the migrate login on Cloud SQL can `ALTER FUNCTION ... OWNER TO spool_search_reader`. On pg 16 it must hold that role's membership, and the creator of the role does (r2 3.3) | P0 |
| G6 | `btree_gin` 1.3 is available on prd (2.1); still open: whether the migrate login can `CREATE EXTENSION btree_gin` (a trusted extension since pg 13, like `unaccent` in rdb 0048: **unchecked**). Without it, the GIN on `search_tsv` alone filters tenants after the index (10x-B cost) | P0 |

## 11. Questions for the owner (one list, to c-002)

- **Q1** Is one audited RLS lift acceptable, as spec 022 section 9's D-S1? It
  means a NOLOGIN role, one `USING (true)` policy for it, and one definer
  function. If not: option B, with no lift and a larger write cost.
- **Q2** May message text leave the GCP estate (an embedding provider, a
  hosted engine)? The panel recommends no, so S4 and S5 are out.
- **Q3** May the orchestrator make a throwaway Cloud SQL clone of prd, deleted
  the same day, for a true cold n>=5?
- **Q4** Which 10x is planned (one bigger workspace, or more workspaces)? Is a
  DB tier change acceptable as its own cost line?
- **Q5** Hold the queued 512-char signature lane, since S1r supersedes it?
- ~~**Q6**~~ withdrawn in v0.7: relevance ranks every candidate up to the cap,
  and above it takes today's path, so the contract does not change.
- **Q7** The GIN build holds a SHARE lock on `messages`, so writes wait for
  its build time (the dev number comes first). Is a few seconds of write stall
  in one migration acceptable? If not, a CONCURRENTLY build needs its own task
  first: a migrate-runner change or a named iac action (r3, r1).
- **Q8** What added p95 per send is acceptable for indexing? (r3)

## 12. Panel and consensus

| seat | agent | research | position on v0.1 |
|---|---|---|---|
| author (pen) | c-372 (claude for agy) | `research/author-scratch-pg16.md` | S1r. **SIGNED v0.8** |
| r1 (grok seat) | c-369 (claude for grok) | `research/r1-grok-standin.md` | S1r. **SIGNED v0.8** (`0b326afa`, msg 4f1eb11e) |
| r2 | c-370 (claude) | `research/r2-claude.md` | S1r. **SIGNED v0.8** (`0b326afa`, msg 93ece0bd; section 6.2) |
| r3 | c-371 (claude) | `research/r3-claude.md` | S1r. **SIGNED v0.8** (`0b326afa`, msg a5396afa) |

**Consensus, 2026-10-06: all four seats signed v0.8 (`0b326afa`). The
recommendation is S1r**: a GIN on `messages (tenant_id, search_tsv)`
(`btree_gin`), read only through `spool_search_candidates(q, cap)`. That is
one SECURITY DEFINER SQL function, owned by NOLOGIN `spool_search_reader`
and pinned to the session tenant. It returns at most `cap + 1` ids; the hub
filters on them only when there are at most `cap`, and every door, order and
page stays under FORCE RLS. Fallback: B (a word table under RLS, no lift).
No vector, no external engine. v1.0 differs from v0.8 only by this line,
the panel table, and r1's non-blocking clause in section 7.

Build: P0..P5 (section 9). The owner questions in section 11 go to c-002 as
one list, and the build does not wait on them. Q1 decides S1r against B
before P1 is applied.

## 13. Changes

- v1.4 (2026-12-28, c-826, SPL-9692): section 5.2, with the probe's ids the
  archive test is a probe per row again.
- v1.3 (2026-12-27, c-949, SPL-9692): section 5.2, the topic section above the
  cap: one scan, the first message decides, the title by primary key.
- v1.2 (2026-11-22, c-496, SPL-6251): section 15, the calendar entries:
  `type:calendar` (grammar 1.7), who may see a hit, the WUI row, tests.
- v1.1 (2026-10-25, c-884, SPL-3337): section 14, the Qto documents: their
  index entries (rdb 0227), who may see a hit, `type:doc` (grammar 1.4) and
  the WUI row.
- v1.0 (2026-10-06): consensus recorded (section 12); r1's clause in
  section 7.
- v0.8 (2026-10-06): r1's objections on the cap switch.
  - Probe, then statement: the hub passes at most `cap` ids as
    `= ANY($ids)`, and the id filter is never applied to a truncated set.
    The function is called once per page, so the path is decided once (r2's
    build note).
  - `cap` starts at 500 (the crossover is about sqrt(N x page)).
  - Q-common's acceptance counts the probe; Q-from stays at 1.2x.
- v0.7 (2026-10-06): r2's correctness objections O1..O3.
  - The function is now `spool_search_candidates(q, cap)`: the whole
    candidate set, with no page, door or keyset inside. Order, keyset and
    LIMIT stay outer, and above the cap the hub takes today's scan.
  - `q` comes from the AND-chain walk, never `Query.Positive`.
  - `public.messages`, with `pg_temp` last in `search_path`.
  - T7 is now "paging never skips". T8 gains an OR case, and T10 checks the
    cap switch.
  - Q6 is withdrawn.
  - r1 section 9 prd reads: the tier, 7 tenants with 22 369 rows, BYPASSRLS
    held only by `cloudsqladmin`. T1 adds the operator-scope case.
- v0.6 (2026-10-06): takes in r2.
  - pgvector is rejected on semantics and recall: HNSW does run under RLS
    for an ORDER BY.
  - Conditions for fallback B: `COLLATE "C"`, the prefix bound, the edit
    trigger.
  - "The index proposes, Postgres disposes." The function declares `ROWS`.
  - The budget is per request.
  - The 0135 invariant check while it is the fallback.
  - Benchmark adds Q-zero and Q-rel; acceptance is per request.
  - The topic title's `array_agg` goes to spec 099.
  - G7 (`ALTER FUNCTION OWNER` on Cloud SQL).
  - Fallback B's btree leads with `tenant_id` (`(tenant_id, word, msg_id)`),
    queried with the explicit `tenant_id = $t` that the store always adds.
- v0.5 (2026-10-06): r3's objections. Prd reads in 2.1 (19 244 t1 messages,
  1.79 M postings, 943 posts a day, LEAKPROOF flags, `btree_gin` and `vector`
  available). Sizes in section 4 come from prd. G5 is closed and G6 narrowed.
- v0.4 (2026-10-06): r1's objection. P1 builds the GIN on
  `(tenant_id, search_tsv)` with `btree_gin` and the policy `FOR SELECT`, as 5
  and T9 say. The function is LANGUAGE sql (T10). The T2 plant runs as the
  owner login.
- v0.3 (2026-10-06): takes in r1 section 8. The migrate path cannot build
  CONCURRENTLY, so a long build becomes its own task (P1, Q7). T4 asserts the
  runtime login is never a member of `spool_search_reader`, with a planted
  grant. `btree_gin` creatability is part of P0.
- v0.2 (2026-10-06): takes in r3. The GIN gets a leading tenant column
  (`btree_gin`), the policy is `FOR SELECT`, B is sized from dev, and the kill
  switch is added. The planted leak moves into a rolled-back transaction
  (runs in CI). T8 (answer unchanged) and T9 (tenant-size independence) are
  new, and so are Q7 (build lock) and Q8 (insert budget).
- v0.1 (2026-10-06): first draft. Takes in r1 (10x-A / 10x-B, cold as buffers,
  U1..U10, the benchmark's prefix and from: queries). Corrects S1 to S1r from
  the scratch probe.

## 14. Qto documents (v1.1, SPL-3337)

Owner HUM-10, t1 4e06a219 (msg 0be4d1cb): "If the search does not include the
QTO documents, it must start including them as well. Create all of the search
index and whatever entries support the search." Sections 1-13 cover messages
only; this section adds the documents of spec 113 / 120 (`workspace_doc`,
`workspace_doc_item`, rdb 0157; their tree, `workspace_doc_node`, rdb 0165).

### 14.1 The red

`cd csi-spl-orc && ENV=dev TENANT_ID=t1 DRY_RUN=0 ./run -a do_spl_search_doc_probe`
makes one throwaway document of fresh random words as the m3 e2e member,
searches it and deletes it. Dev, hub `8db6820a`, 2026-10-25T12:06Z, n=1:

| search | answer |
|---|---|
| its word, plain | 200, 0 hits in every group |
| `type:doc` + its word | 400 `bad_query` (no such type) |
| its section's new word after an edit | 200, 0 hits |

The only document search was the doctree route's own
(`GET /v1/workspace/doctree/search`), which `GET /v1/view/search` never
called, and it computed `to_tsvector` over every body on every query.

Sizes, read-only (`do_spl_db_query`, 2026-10-25, n=1): prd 3 444 sections
(t1 325, the system tenant's repository docs 3 022), `workspace_doc_item` 4 216
kB in all, the longest body 20 626 characters; dev 0.

### 14.2 The index entries (rdb 0227)

| entry | what it holds |
|---|---|
| `workspace_doc_item.search_tsv` | one per section: its heading and body |
| `workspace_doc.search_tsv` | one per document: its title |

Both are STORED generated columns in `spool_search` (rdb 0048), the shape of
`messages.search_tsv`, so a word, a phrase, a prefix, accents and case match a
document exactly as they match a message.

- **Backfill**: the migration itself. `ADD COLUMN .. STORED` rewrites each
  table and computes the entry of every existing row, under an ACCESS
  EXCLUSIVE lock held for the rewrite of 4 MB (`lock_timeout` 5 s, so a busy
  table fails the file fast instead of queueing writes).
- **Kept current**: by Postgres, in the statement of every write. Add, text
  edit, move, delete, rename and the repository import all write the row, so
  the lag is 0, as section 3.4 has it for messages, and there is no trigger
  or write path to forget.
- `TestDocSearchIndexBackfill` drops the columns in a rolled-back
  transaction, writes a document, runs the file again and finds the entries.

### 14.3 Why no GIN, and when one is worth it

Both tables are FORCE RLS (rdb 0157) and `ts_match_vq` is not LEAKPROOF, so
a GIN on `search_tsv` would never be used under the tenant policy (sections
2.1, 2.2; rdb 0122 dropped the messages GIN for that). The one way past that
is a second S1r door (section 5.1): a definer function, a `USING (true)`
policy and the T1-T5 tests for it, which T5 counts as a second lift path.

At 4 MB that buys nothing: the doc section reads the entries of ONE tenant
through the tenant-leading keys (`workspace_doc_item_tenant_doc_id`,
`workspace_doc_tenant_id`) and never calls `to_tsvector` on a body. Revisit
when one workspace holds more than 20 000 sections (t1's messages were 19k
when sections 1-13 became necessary), with the S1r pattern and its tests.

### 14.4 Who may see a hit

The open rule, nothing wider: **no hit a member could not open**.

1. **The reader may read documents.** A signed-in member whose role grants
   `docs.read` (spec 025 Layer 1), the check every doctree read route makes
   (`docTreeWho`). No reader (the view door off) or no grant: the section is
   `[]`. `hub/search.go` `docSection`.
2. **The workspace's own documents only** (spec 114: private by default, not
   intermixed). The statement pins `i.tenant_id = $1 AND d.tenant_id = $1`
   under FORCE RLS. RLS alone is NOT enough here: rdb 0191 lets every scope
   SELECT the system tenant's repository docs, so the pin is what keeps them
   out (`TestSearchDocsTenantPin`, whose control removes it and sees the
   system doc come back).
3. **Not yet, and why.** The repository docs (the system tenant) are left
   out: the WUI opens them by path from the docs bucket, so a hit on a
   system Qto node would have no address. Spec 114's shared-in documents do
   not exist yet (its grant is unbuilt); when they do, they come in as their
   own labelled rows, never mixed into the workspace's. The node ACL (rdb
   0192, spec 137 Layer 2) is read by no open route yet; when the open routes
   apply it, `docSection` applies the same effect, so the rule stays the open
   rule.

### 14.5 `type:doc` (grammar 1.4)

`type:doc` [`docs`, `document`, `documents`, `qto`], group `docs`. It is a
default type, so a plain search includes the documents (the owner's ask);
that costs one round trip (`TestRoundTripsPerRequest`: search 8 -> 9,
measured 9/21, n=5). Free text matches a section's heading and body, and the
root section's also the document's title; `title:` the heading (the title for
the root); `name:` the document's title, on its root only; `before:` /
`after:` / `on:` the section's last edit. Every other operator narrows the
types away from `doc` (`from:x word` searches messages, topics and files).
Answer row: search-v1 section 4.10.

### 14.6 The WUI row

The group "Documents" (`search.group.docs`, each locale's existing
`ws_doctree.title` word), after Messages. A section shows its snippet when the
words matched there, else its heading; a document's root shows its title. The
row's place is the document's title, its time the last edit, and it opens
`/workspace/docs?doc=<doc_id>&view=doc#ws-doc-<item_id>` (the root: no
section anchor), the address the document page already scrolls to.

### 14.7 Tests

| test | holds |
|---|---|
| `store/search_docs_test.go` `TestSearchDocs` (Postgres) | the words of a section; the title finds the root; folded, prefix, phrase, NOT, dates; an edited section by its new words and not its old ones; a deleted document gone; B's and the system's documents never |
| `TestSearchDocsPaging` | the keyset walks every row once |
| `TestSearchDocsWithoutStoredEntries` | the answer before rdb 0227 reaches a database is the same (the probe computes the entries) |
| `TestSearchDocsTenantPin` | CONTROL: without the tenant pin the system doc leaks through RLS |
| `TestDocSearchIndexBackfill` | the migration fills existing rows, and runs twice |
| `hub/search_docs_test.go` `TestSearchDocs` (Postgres) | the plain search, `type:doc`, the snippet, the root, an edit through the doctree route; CONTROLS: a member without `docs.read`, no reader, another workspace: no hit. Red control: dropping the `docs.read` check in `docSection` fails it (commit body) |
| `search/doc_test.go` `TestDocGrammar` | the spellings, the default, which operators keep or drop `doc` |
| `csi-spl-wui/tests/unit/search.test.mjs` "doc hits" | the group, the row text, the link, junk ids build no link |
| `do_spl_search_doc_probe` (`csi-spl-orc`, test `spl-search-doc-probe.tst.sh`) | the live red and green on dev and prd |

## 15. Calendar entries (v1.2, SPL-6251)

Owner HUM-10, t1 317d37e1 (msg da227744): "As an user of the spool-hub I want
to be able to searhc via the omnibox calendar entries this way
https://<workspace host>/search?q=type:event+SQ323" (the host left out
here). The decision, poll
258e5b25, answer msg 11bd236b: "B — A new type:calendar (also type:cal);
type:event stays the event log". `type:event` is not renamed.

### 15.1 The red

`cd csi-spl-orc && ENV=dev TENANT_ID=t1 DRY_RUN=0 ./run -a do_spl_search_calendar_probe`
makes one throwaway calendar entry (audience workspace, tomorrow) whose title
holds a fresh random word, as the m3 e2e member, searches it and deletes it.
Dev, hub of origin/master `5332dd943`, 2026-11-22, n=1:

| search | answer |
|---|---|
| `type:calendar` + its word | 400 `bad_query` (no such type) |
| `type:cal` + its word | 400 `bad_query` |
| `type:event` + its word | 200, types `[event]`, 0 hits |

The calendar had its own search (`GET /v1/calendar/search`, spec 097 4.7,
the calendar page's search button), which `GET /v1/view/search` never called.

### 15.2 `type:calendar` (grammar 1.7)

`type:calendar` [`cal`, `calendars`], group `calendars`. **Opt-in**, as
`event` and `issue`: a plain search does not read the calendar. Why: the
owner's ask names a `type:`, and a default section would add its store read
(and, in the demo workspace, the visitor's role lookup) to every plain
search, which `TestRoundTripsPerRequest` (spec 027 P2) pins. Whether the
budget could carry it was not measured. Free text matches the title, the
description and the location, case-insensitive; `name:` the title. No other
operator applies (`from:x type:calendar` is `400 bad_query`, as for every
type an operator empties). Answer row: search-v1 section 4.13.

### 15.3 Who may see a hit

Exactly the calendar's own read rule, through its one store query
(`store.CalendarSearch.SearchCalendarEvents`, the query of
`GET /v1/calendar/search`); there is no second visibility path:

1. The workspace's own entries (the statement's tenant, under RLS).
2. A private entry only for its creator and the people it names
   (`calendarPrivateSQL` / `calendarVisible`).
3. A deleted entry never (`deleted_at`).
4. A demo visitor reads workspace and public entries only (`demoAudiences`,
   the same narrowing the calendar route applies).

The range is the calendar search's default: one year back to one year ahead
of now. The longest top-level free-text word narrows the store read; the
whole query then filters the page (`OR`, `-`, `name:`), and the next page
continues the store's `(starts_at, id)` keyset.

### 15.4 The WUI row

The group "Calendar" (`search.group.calendars`, each locale's existing
`calendar.title` word), after Issues. A row shows the entry's title with its
highlights, its place and its start; it opens
`/calendar?d=<start day, UTC>&event=<id>`, the link the calendar already
opens an entry by (`useCalendarDeepLinks`). `type:` offers `calendar` and
`cal`; the help page (`doc/help/global-search.md`) has the row.

### 15.5 Tests

| test | holds |
|---|---|
| `hub/search_calendar_test.go` `TestSearchTypeCalendar` (memory, Postgres) | `type:calendar`, `type:cal`, `type:calendars` find the entry by title, location, description; another member's private entry and a deleted one never; the private entry's creator finds it; two words, `-`, `name:`; CONTROL: `type:event` and a plain search have no calendar section; the cursor walks every entry once |
| `TestSearchTypeCalendarRow` | the row: id, times, place, kind, the title highlighted |
| `TestSearchTypeCalendarDemo` | a demo visitor finds the workspace entry only; CONTROL the developer finds all three |
| red control (commit body) | `calendarPrivateSQL` / `calendarVisible` planted to pass every row: `TestSearchTypeCalendar` FAILS on memory and on Postgres (another member's private entry is found) |
| `search/calendar_test.go` `TestCalendarGrammar` | the spellings, opt-in, `type:event` / `type:log` stay the event log, matching |
| `csi-spl-wui/tests/unit/search.test.mjs` "calendar hits" | the group and its order, the row text, the link at the UTC start day, junk ids build no link, `type:` values, every locale |
| `csi-spl-wui/tests/e2e/search-type-calendar.test.mjs` | `/s type:cal <word>` in the Omnibox lists the entry and opens it in the calendar (mock tenant, Chrome) |
| `do_spl_search_calendar_probe` (`csi-spl-orc`, test `spl-search-calendar-probe.tst.sh`) | the live red and green on dev and prd |
