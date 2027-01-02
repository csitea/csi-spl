# Spec 115: Vendor Split by Task Kind

Status: draft, reviewed by a panel (section 9). Draft by a-647 (agy seat),
renumbered from 114 (114 is the doc-privacy draft). Supersedes spec 110 D5
for docs and specs (section 0.2). Nothing here is built yet; the code named
below is what exists on master at 5b49a31a9.

## 0. Owner words and what they change

### 0.1 Verbatim (HUM-10, t1 #spool-hub-devel topic d4981656, 2026-10-09)

- topic 5c3bb16a msg 4f07eb34: "...The anti-gravity to have much more weight
  on the documentation specifications - Mistral to have much more weight on
  the actual coding - Claude to have much more weight on the actual hardcore
  coding Simple coding and regular stuff should go to Mistral. Complex coding
  and hi-fi stuff should go to Claude. Something like that. AGI should not
  even do coding for now."
- topic 5c3bb16a msg 396d92c6: "So these categories: - specs and
  documentation - tests - execution of tests and simple coding tasks -
  complex coding At least those categories."
- topic b1ab562b msg fb9e228c: "we should have a main and a backup vendor,
  and the backup vendor should take over after two failed tries of the main
  vendor. For some of the tasks, even simple tasks, it might be that some
  agents will get stuck, and it will be better that the clever Claude will go
  and help them."
- topic f4d53ac4 msg eba98069: "definitely translations should always go to
  the AGY, and as a backup, vendor Claude."

### 0.2 Earlier rules this meets

| rule | source | here |
|---|---|---|
| D5: docs and specs go to mistral first, then agy | spec 110, msg c7970593 | **superseded for docs and specs** by msg 4f07eb34 (agy has "much more weight on the documentation specifications"); mistral keeps a weight there (section 2). D5's low-level coding to mistral stays. |
| D2: mistral may take secret and personal-data work | spec 110, msg 803c3b38 | the secret kind's backup is mistral |
| Data rule: secrets go to claude or mistral only, never qwen, grok or agy | global CLAUDE.md "Spawn an agent", spec 110 D2 | holds in every path, the fallback included (section 5) |
| Language rule: agy has the final word on multilingual text | t1 msg 296582df, 2026-10-08 | i18n main is agy; **since 2026-11-21 the required check is Google Cloud Translation, not the agy review** (section 12) |
| Claude is the default vendor and the last fallback | t1 65f75266, spec 110 D4 | the last fallback for every kind except secret, which holds; **since 2026-12-17 the order after the backup is agy, grok, claude, for every kind** (section 5) |

## 1. Goals

| id | goal | measured by |
|---|---|---|
| G1 | Each task kind has its own vendor weights, out of 100. The main vendor is the one with the highest weight. | `do_spl_lane_mix` prints the kind's row and its main |
| G2 | ~~agy writes no code~~ lifted 2026-11-04 (owner HUM-10, t1 71b557a8, msg dc673043: "To agy for tests and coding (lift 'agy writes no code'); orchestration stays with claude"): agy may hold a weight and be the backup in every coding kind; the data rule still keeps it out of `secret` and `orchestration` | counting test T1 (section 8): each vendor's share within its band |
| G3 | The backup takes over after 2 failed tries of the main on the same task | journal rows (section 6) and test T4 |
| G4 | A vendor that is out (quota, sign-in, dead key, switched off) is skipped at once, with no 2-try wait | test T5 |
| G5 | The data rule holds under every combination of vendors that are out | test T2 |

## 2. Kinds, weights, main and backup

Qwen holds 0 in every kind; it stays in the table so that an admin can give
it points again. Grok took half of mistral's share in the three coding kinds
on 2026-10-11 (owner HUM-10, msg a2d222f9: "if Mistral misbehaves in coding
again, halve its coding share, Grok gets it"); `simple_coding` is grok 41 /
mistral 39 because the main must be a strict maximum. The same day the owner
moved 10 points of `specs_and_docs` from agy to mistral (msg 2f705011, then
60 / 30 / 10) and added a seventh kind, `orchestration` (msgs a1e5c678,
ff1baf01: "Claude will do 65% and Grok will do 35%"), secret-class like
`secret` (rdb 0178). On 2026-10-13 the owner set `specs_and_docs` to agy 80 /
mistral 15 / claude 5 (HUM-10, t1 ee1e58d5, msgs 9466b9aa and cb1b623e): agy
does 80% of the documentation, the spec reviews and the code reviews.
On 2026-10-17 mistral left every coding kind (owner msg 91bf8278: "Docs and
reviews only, no coding") and its share went to claude. On 2026-11-04, with
grok off (t1 476aff8f msg 6c969b3c), the owner moved grok's coding share and
backup to agy and lifted G2 (t1 71b557a8, msg dc673043); grok's 35 of
`orchestration` went to claude, and grok stays the backup of the secret-class
kinds, the only legal one there.

| kind | covers | agy | mistral | claude | grok | qwen | main | backup |
|---|---|---|---|---|---|---|---|---|
| `specs_and_docs` | specs, docs, plans, reviews of those, and code reviews | 80 | 15 | 5 | 0 | 0 | agy | claude |
| `tests` | writing tests | 15 | 0 | 85 | 0 | 0 | claude | agy |
| `simple_coding` | running tests, simple and routine coding | 41 | 0 | 59 | 0 | 0 | claude | agy |
| `complex_coding` | hard coding, architecture, hi-fi work | 10 | 0 | 90 | 0 | 0 | claude | agy |
| `i18n` | translations, the language review of multilingual text | 100 | 0 | 0 | 0 | 0 | agy | claude, then an agy review |
| `secret` | secrets, personal data (`LANE_MIX_SENSITIVE=1` with any kind) | 0 | 0 | 100 | 0 | 0 | claude | grok |
| `orchestration` | dispatching and orchestrating | 0 | 0 | 100 | 0 | 0 | claude | grok |

Rules on the table, enforced by the cnf validator and the hub PATCH:

- Each row sums to 100, every cell 0..100, and one vendor holds the strict
  maximum, so main is never a tie.
- `backup` is a vendor other than main. With weight 0 it may still serve as
  the backup: grok is the backup of `secret` and `orchestration` and is never
  in their mix.
- ~~In `simple_coding`, `complex_coding` and `tests`, agy is 0 and is never
  the backup.~~ Lifted 2026-11-04 (G2) in the cnf validator and
  `do_spl_lane_mix`, then (SPL-4826 follow-up) in the hub PATCH
  (`internal/store/agent_split_kind.go` `CheckSplitKind`), the rdb (0262
  drops 0163's CHECK `tenant_agent_split_kind_no_agy_coding`) and the WUI
  table (`csi-spl-wui/src/utils/tenant-settings.mjs` `splitKindRule`). The
  hub's `DefaultSplitKinds` and the WUI's `DEFAULT_SPLIT_KINDS` are the cnf
  rows (a WUI unit test compares every kind with cnf).
- In the secret-class kinds, `secret` and `orchestration`, only claude, grok,
  mistral and agy may be non-zero or the backup (the data rule; grok added
  2026-10-11, owner msgs 26117740, 474f32a0; agy added 2026-12-09, owner
  HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4, SPL-7604: rdb 0366, hub
  `store.splitSecretVendors`, WUI `splitKindRule`, conf-validator
  `SECRET_VENDORS`, `do_spl_lane_mix`, `do_spl_spawn_enqueue`). qwen and
  codex never. The defaults do not move: both rows stay claude 100, backup
  grok.
- **Multilingual personal data** (an `i18n` task that is also `secret`): claude or mistral drafts the text under the data rule, then agy reviews a masked copy. The masking is a coded step with a test, and what counts as personal data for the mask must be named or listed as a build-time detail.

Old kind names stay as aliases, so no caller breaks: `spec`, `review` and
`code_review` are `specs_and_docs` (a spec review or a code review is that
row), `hard` is `complex_coding`, `default` (or unset) is `simple_coding`,
and `i18n` and `secret` keep their names. `tests` is new.
A `LANE_MIX_DIFFICULTY >= 60` with no kind means `complex_coding`. Below 60
with no kind it means `simple_coding`.

### 2.1 Why weights, not only main and backup (settled on the code)

The draft dropped weights and kept main and backup only. The Mistral seat's
item 6 would apply weights to the easy nudge only. **This spec keeps
per-kind weights.** The owner said "much more **weight**", not "only", and
the code already has the machinery:

- `_spl_lane_mix_easy` (csi-spl-orc `spl-lane-mix.func.sh`) picks the vendor
  furthest below its target, and otherwise the main. Any deficit counts:
  gated on the tolerance, the 20-spawn window (5-point steps) let the
  smaller vendors settle 6..11 points under their weights (c-214 TST-1;
  `simple_coding` 41/39/20 ran 52/33/14); ungated, each long-run share holds
  within the tolerance (T1). Run per kind, the same function does what the owner
  described: with mistral 80 / claude 20 for `simple_coding`, about 1 lane
  in 5 goes to claude when that kind's actual mix drifts.
- With main and backup only, claude would get 0% of simple coding until 2
  tries had failed. The owner wants claude to "go and help" stuck lanes,
  which is the backup rule (section 6), and also a share of the work, which
  is the weight.

Change from today: a kind no longer forces its first vendor (D5's "the kind
picks the FIRST vendor"). The weighted nudge now works inside each kind,
and with no vendor under its weight it picks the main. This needs
per-kind actuals, so each registry row records the kind (section 4).

## 3. Configuration

### 3.1 cnf (`csi-spl-cnf/csi-spl/all.env.yaml`, next to `env.box.agent_split`)

```yaml
env:
  box:
    agent_split_by_kind:
      specs_and_docs: { agy: 80, mistral: 15, claude: 5, backup: claude }
      tests:          { claude: 85, agy: 15, backup: agy }
      simple_coding:  { claude: 59, agy: 41, backup: agy }
      complex_coding: { claude: 90, agy: 10, backup: agy }
      i18n:           { agy: 100, backup: claude }
      secret:         { claude: 100, backup: grok }
      orchestration:  { claude: 100, backup: grok }
```

A vendor left out of a row is 0. `tolerance`, `window` and `auth_marker`
stay under `agent_split` and apply to every kind. The flat
`agent_split` vendor numbers are kept for one release, as the row for a
kind the picker does not know, and are then removed.

### 3.2 Hub (rdb)

0109 and 0155 hold one five-column split per tenant
(`tenants.agent_split_{claude,grok,agy,qwen,mistral}` with a sum CHECK).
They do not extend to per-kind rows. A new forward-only migration adds
`tenant_agent_split_kind(tenant_id, kind, vendor, weight, is_backup)` under
RLS, following the tenant-isolation pattern. Its CHECKs are the table rules
of section 2. The old columns stay until the WUI settings screen moves to
the new table. `do_spl_agent_split_show` gains `--kind <k>` and prints
`LANE_MIX_SPLIT` per kind.

Stale fact found in review, to be fixed in the build commit: the 0109
header comment and the cnf comment above `agent_split` still describe the
2026-10-04 split ("everything else, tests included, defaults to grok").
The numbers below that comment are claude 60, agy 20, mistral 20.

### 3.3 The instance setting beats all of it

The rdb 0149 instance setting, read with `spool fleet-load get`, is applied
first, as it is today. A vendor switched off or paused there counts as
**out** in every kind (section 5). It is never picked, and its weight in a
row goes to that row's backup, or, when the backup is also out, to the next of
agy, grok, claude that is in (section 5).

### 3.4 The model a kind starts on (spec 184)

The split picks the vendor; spec 184 picks the model that vendor starts
with, per vendor and optionally per task kind of this spec: cnf
`env.box.agent_model` next to `agent_split_by_kind`, and a per-workspace
override on the same WUI Split page. How to set and refresh it:
[agent-model-per-kind.md](../../doc/md/agent-model-per-kind.md).

## 4. Picker (`do_spl_lane_mix`)

Inputs: `LANE_MIX_KIND` (new names or aliases), `LANE_MIX_SENSITIVE`,
`LANE_MIX_DIFFICULTY`, and the new `LANE_MIX_TASK` (the task_id, needed for
the try count of section 6).

1. Resolve the kind. Sensitive data overrides any kind and makes it `secret`.
2. Read that kind's row: `LANE_MIX_SPLIT_KIND` given by the caller, else the
   row the workspace saved, else cnf (section 14.3).
3. Apply availability (section 5) to get the effective weights.
4. Count this task's failed tries per vendor from the journal (section 6).
   - With 2 or more failed tries for main, pick the backup (section 5 order).
   - With fewer than 2 and at least 1 try on the task, retry the same main.
   - With no try yet, run the per-kind weighted nudge over vendors with
     weight > 0 that are available.
5. Print the per-kind table, then `pick=<vendor> launcher=/<vendor>-spawn
   kind=<k> reason=...`, or `pick=hold`.

Per-kind actuals: `spawn-window.sh` appends the kind as a new last column
of the `registry.tsv` row (today the row ends with the requester).
`_spl_lane_mix_actual` then counts the last `window` rows of that kind. A
row with no kind counts as `simple_coding`.

## 5. One rule for "out" and "failed"

Today there are two mechanisms: the availability skip (CLI, sign-in, S2
`kind=auth` and `kind=limit` verdicts, instance off or paused) and the
fixed chain `grok|mistral -> agy -> claude` (`_spl_lane_mix_next`).
**This spec keeps the skip and retires the fixed chain.** The chain is
wrong under the owner's words: with mistral out, today's `default` kind,
which is coding, falls to agy, and agy "should not even do coding".

The one rule: for a kind, the order of candidates is main, then backup,
then the next of **agy, grok, claude** not tried yet. Until SPL-9530 it ended
"then claude", so a lane whose main and backup were out waited while agy or
grok was in. Owner HUM-10, 2026-12-17, t1 45c362c9, msgs 27448ba2 and
257dda42: "IF an agent kind is out of quota than the other agent kind takes
its place. the ordre of presedence is as follows: agy-grok-claude", "USE THE
NEXT ONE !!!". Pick the first candidate that is:

- **available**: not out under the existing checks, and
- **not exhausted on this task**: fewer than 2 failed tries (section 6).

| case | result |
|---|---|
| main out (quota, sign-in, dead key, switched off) | backup at once; out is not a failed try |
| main failed 2 tries on this task | backup |
| backup also out or exhausted | the next of agy, grok, claude that is in and not exhausted |
| UI work (`csi-spl-wui/`), main and backup out or exhausted | claude, grok, then agy (the UI rule's own order) |
| `secret`, `orchestration`: main and backup out or exhausted | the same order, all three allowed by the data rule; none left: `pick=hold`, queue the work and send a blocker to the orchestrator. Never qwen or codex. |
| `i18n` served by another vendor than agy | the lane's result is flagged `needs_gct_lang_review`: the text does not ship until the Google Cloud Translation check (`do_spl_lang_review_gct`) passes; an agy review is optional (language rule, owner msg 36b3ff7f, 2026-11-21) |
| every candidate out or exhausted | `pick=hold`, as today |

An out vendor's weight moves the same way (`_spl_lane_mix_heir`): to the
row's backup, else to the next of agy, grok, claude that is in. So with agy
and claude out, `specs_and_docs` is grok 85 / mistral 15, not all mistral.

A vendor at weight 0 in the row (for example grok) still enters the order
after the backup. The bans stand in every path: mistral comes in only as a
row's main, backup or weight, and is marked out for coding, secret-class, UI
and review work (`_spl_lane_mix_avail`); qwen and codex are refused in a
secret-class row (`_spl_lane_mix_row_check`), and the data rule's allowed list
filters the finished order (`_spl_lane_mix_choose`). Test:
`csi-spl-orc/src/bash/tests/spl-lane-mix-vendor-out.tst.sh`.

agy "out" on quota is read by `spl_spawn_place_agy_out` from LIVE a- lanes
only (SPL-3846): a watchdog S2 kind=limit or an "Individual quota reached"
banner counts while its id is in a fresh `dispatch/agent-run.tsv` (no fresh
report: every lane counts), and never when it is older than agy's last
answered probe (`dispatch/vendor-probe/agy.ok`, its mtime). On 2026-10-27
the captures of dead a-338 and a-665 held every agy row for three days while
agy answered on both boxes.

A third source needs no live lane (SPL-6891): agy's cached quota probe,
`dispatch/vendor-probe/agy-quota.tsv`, the reading the agy fallback lib
(`spool_agy_quota`, `agy-fallback.inc.sh`) takes at each agy start. While it
says a Gemini bucket the default launch uses (`gemini-weekly`, `gemini-5h`)
is at 0 with its reset ahead, agy is out on this box, and the hold line names
it: `quota probe gemini-weekly 0.000000 until <UTC>`. It is read from the cache
only: a file older than `agy_fallback.cache_s`, or one not newer than
`agy.ok`, is no evidence, and the placer never probes. It is not out when the
fallback lib's own rule (`spool_agy_fallback_decide`, judged for a review
seat) would start the seat on a listed model with room. On 2026-11-30 a-614
and a-902 each stopped at once on the limit; closing them dropped the only
live record while this file still read `gemini-weekly 0.000000` until
2026-12-03.

The S2 verdict names no reset, so its `LANE_MIX_LIMIT_FRESH` window (6 h) is
only the fallback (SPL-7241): when a counted banner or the quota probe names
a reset not before the verdict's first sighting, that reset bounds the hold
(a banner's even when it is past; a probe reading a past reset is no reading)
and the S2 window never pushes "until" beyond it. A verdict first seen after
a banner's reset is a new limit, so the S2 window holds (R7 W1: a stale banner
still on a live lane's screen made agy "in" while a fresh S2 said out). The
verdict's first sighting is the box's
(`agy S2` in `agy-limit-seen.tsv`), not the lane's, so a verdict moving to
the next a- lane does not restart the 6 h. On 2026-12-03 agy came back at
about 22:44Z, as a banner and the probe said, while every agy row read "out
of quota until 04:3xZ", pushed later by each new a- lane's verdict.

**Each box is judged alone (SPL-5078, replaces the fleet-wide hold below).**
On 2026-11-04 every agy row waited on one box's banner while agy answered on
the other. `spl_spawn_place_agy_state` lists each box in or out: this box by
`spl_spawn_place_agy_out`, another by its watchdog blocker, and either when
measured without the agy program or its login (`spool_vendor_clis`, which
counts agy only with its login marker, as it does codex; so `spawn-window.sh`
and `do_spl_box_pick` also leave such a box out, `gc-session.sh` takes its
fallback vendor there, and the lane map's `clis` drops agy for that box). Which
login each box uses is not measured: the judgement is per box, and two boxes
may still share one. Another box's blocker counts only while its lane is live
there (in that box's `busy_ids`; no load or rows only: unknown, it counts),
because a banner from a lane with no window proves nothing either way; this
replaces SPL-4020's "live lane or not" below. A closed lane's blocker still
steers (SPL-5208): that box is `steer`, in for the every-box-out judgement, but
a row the pick sends there launches on a box that is in and has room, this box
first; with none it launches on the steer box and never holds (SPL-4020's
a-097 case, which SPL-5078's W1 fix had dropped). A closed lane's blocker
sent within `LANE_MIX_LIMIT_FRESH` (6 h, the window this box's own limit
verdict holds) counts as live (SPL-7232): an agy lane that hits the limit at
its start closes at once, so on 2026-12-03 every blocker from the main box
came from a closed lane, the box read `steer`, and sat started a-501, a-504,
a-508, a-466 and later a-598 .. a-695 there, each stopping at once. An
unpinned agy review seat that passes the CPU overflow hold on the fleet pick
(`spl_spawn_place_seat_past`) passes only when the picked box's agy is in.
`spl_lane_rotate_limit` now sees
this box's agy only. With no row placed as agy or mistral the placer skips this
judgement, so a tick runs no lane map for it. A row holds only while every
box is out, and the hold line names each box's reason; otherwise it launches on
a box that is in. `dispatch/vendor-probe/agy.ok` has one writer (SPL-7769):
`_spool_agy_fb_mark_ok` in
`csi-spl-orc/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh` touches
it after a fresh quota read with both Gemini windows above 0 and at or above
their marks (`weekly_min`, `five_hour_min`), and only when that read was
written to `agy-quota.tsv` (SPL-7803): a cache hit, a dry run, a 3p-only or
below-mark read, or a failed write touches nothing. The paragraph below is the
history of SPL-3998.

The hold is fleet-wide (SPL-3998): agy's quota is one for the fleet, not one
per box (on 2026-10-27 the a- lanes of both boxes hit it within 35 min, and 8
of the 9 watchdog blockers named the same reset, 2026-10-30T22:01..22:04Z).
So a limit on the OTHER box counts too, read by `spl_spawn_place_agy_remote`
from that box's watchdog blocker to the orchestrator
(`WATCHDOG (093 S2 kind=limit): <id> is on its usage limit until <UTC> ...
box <box>,`), which the hub relays into an inbox here
(`$SPOOL_ROOT/*/{inbox,archive}/*--watchdog-093-s2-kind-limit-a-*.json`).
Each such file is judged by itself: one that is empty or cut off costs its own
record and a WARN line that names it, never the files after it (SPL-10400).
The same rules hold: it counts until its reset, never when it is not newer
than `agy.ok`, and only while the lane is live on its box (in that box's
`busy_ids` of the lane map load, from its BOX-0 row; no load or rows only:
liveness unknown, it counts). On 2026-10-28 sat launched a-963 onto the main
box 5 min after a-958 and a-960 hit the limit there, because only sat's own
records were read.

The launch's box is judged too (SPL-4020, `spl_spawn_place_agy_box_hold`):
each box's agy login has its own quota (on 2026-10-28 agy answered on sat
while every a- seat on the main box showed "Individual quota reached" until
2026-11-03), and once those seats were closed the live-lane rule above held
nothing, so sat launched a-097 onto the main box at 08:10Z. While another
box's watchdog blocker has its reset ahead, live lane or not and whatever
this box's `agy.ok` says, an agy row's target (a pinned slug's box, else
`do_spl_box_pick` with `BOX_PICK_KIND=agy`) that is that box goes to the
placer's own box when it is not full (`spl_spawn_place_pin_full`), else it
holds, queued and out of the tick's line, its reset in `.place.wait`. The
judged box is the launch's `SPAWN_BOX`.

The box pick run on its own (`BOX_PICK_KIND=agy`, SPL-7782) leaves out a box
whose agy is at its quota limit until the reset, by the queue's own reader
(`spl_spawn_place_agy_state`); the placer's own picks do not, it judges agy row by row.

## 6. "Failed try": what counts, and where it is read

A **try** is one lane id spawned for a `task_id` with a kind and a vendor.
It **fails** on exactly one of these signals. Each is read from something
that exists today:

| signal | source today | counts as failed when |
|---|---|---|
| F1 spawn fail | `spawn-window.sh` exit code: 11 is START FAIL (a dialog), and any non-zero except 10 | the exit is non-zero and not 10. **Gap:** printed on the spawner's stderr only, not persisted; the build writes the journal row. Exit 10 is HOLD (box load), which says nothing about the vendor. |
| F2 stuck | the watchdog's single counter `$SPOOL_ROOT/<id>/lifetime/restarts` (`<epoch> <cause>`; S1, S3, S4, S5 and S9 takeovers) and `<id>/lifetime/heldout`, written at `RESTART_MAX_PER_HOUR` (default 3); `do_spl_lane_restart` GATE FAIL "split this task" at `lane_restarts_before_split` (spec 063 R-L2) | the id is held out, or the lane restart refuses at the split count. One takeover alone is the watchdog's recovery, not a failure. |
| F3 red or nothing landed | CI on the lane's pushed sha (`gh run list --commit <sha>`, job-level as `do_report_ci_gate`; a job `gate-fail-fast.sh` stopped, its check run annotated `gate fail-fast: stopped`, is no red of its own, SPL-7366); `/exit-clean` writes `<id>/lifetime/done` | at done, the lane's last landed sha has a red job that the lane caused and did not fix, or the lane exits with nothing landed (`git-fetch-fresh.sh --landed` non-zero) |

**Not a failed try:** any S2 verdict (`kind=limit`, `kind=auth`,
`kind=login`). Each one means the vendor is out, which section 5 already
handles. A red caused by another lane on trunk does not count either.

**Journal:** `$SPOOL_ROOT/dispatch/attempts.tsv` holds one row per try,
`task_id kind vendor id start_epoch outcome source`, with outcome `run`,
`ok` or `fail:<F1|F2|F3>`. The spawn writes `run`; the watchdog (held out),
`do_spl_lane_restart` (split) and `/exit-clean` (done, checks F3) close it.
These are coded checks with tests, never an agent's judgement (owner
10-07, "orchestration = code").

## 7. Migration

1. Write cnf `agent_split_by_kind`, the validator rules and `tpl-gen` for
   the dev and prd tfvars, if any read it.
2. Picker: per-kind rows, aliases, the one rule of section 5, and the
   journal reader. Remove `_spl_lane_mix_next` and the D5 `first=` map.
3. Writers for the journal: spawn-window (F1 and `run`), the watchdog
   (F2), lane restart (F2) and exit-clean (F3).
4. The rdb table and hub route, then the WUI settings screen, then the
   old five columns are dropped (forward-only, a later migration).
5. Update the fleet rules: the global CLAUDE.md "Spawn an agent" section and
   its source `20-spawn-an-agent.md`, and `/spawn-an-agent`, which today say
   specs go to agy and default work to grok or mistral by share.
   `do_check_fleet_rules_drift` pins the per-kind main.

## 8. Tests (each with its control)

| id | test | control (must turn it red) |
|---|---|---|
| T1 | 1,000 simulated picks per coding kind (`tests`, `simple_coding`, `complex_coding`), under every combination of mistral and claude being out: each vendor's share within the band of its weight (agy count 0 until G2 was lifted, 2026-11-04) | the nudge gated on the band |
| T2 | `secret` (and `LANE_MIX_SENSITIVE=1` with every kind) under all 2^5 combinations of vendors out: the pick is in {claude, grok, mistral, agy, hold}, agy only after main and backup (SPL-7604, SPL-9530) | make the backup qwen |
| T3 | per-kind nudge: with `simple_coding` actuals at 100% mistral over the window, the next pick is claude | weights ignored, so the pick is always main |
| T4 | 2 journal rows `fail:F2` for mistral on task X, so the pick for X is claude; with 1 row it is mistral | threshold at 3 |
| T5 | an S2 `kind=limit` verdict on a mistral lane gives an immediate backup and no journal `fail` | count S2 as F2 |
| T6 | `i18n` with agy out gives claude plus `needs_gct_lang_review` | drop the flag |
| T7 | aliases `spec`, `hard` and `default` give the same pick as the new names | remove an alias |
| T8 | the validator refuses a row that does not sum to 100, a tied main, or a secret backup outside {claude, grok, mistral} | accept a tie |
| T9 | `i18n` combined with `secret`: agy receives no unmasked personal data | send unmasked personal data |

## 9. Panel

| seat | agent | verdict | changes it brought |
|---|---|---|---|
| author (agy) | a-647 | draft | kinds, main and backup, 2 tries, the data and i18n rules |
| Claude | c-649 | agree with changes | renumbered to 115; weights kept per kind, with main = highest weight (2.1); the fixed chain retired for one rule, since it sent coding to agy (5); F1-F3 named on real sources, with S2 excluded and the F1 gap stated (6); D5 superseded for docs (0.2); stale 0109 and cnf comments; `tests` main decided by owner |
| Mistral | m-650 | agree with changes | the secret backup to mistral (the picker holds today; D2 allows it: taken); the instance setting documented (3.3: taken); legacy and unclassified tasks via aliases (2: taken); the i18n review flag and tests (5, T6: taken); test cases T1, T2 and T6 (taken); the `tests` main decided by owner. Item 1, the missing `tests` kind, was not taken: the draft had it. Item 6, weights for the easy nudge only, was not taken: see 2.1. |

## 10. Owner decisions (2026-10-09)

**Q1. Who writes tests?** (msg 82e2db70)
"1b" - claude main (70), mistral 30, backup mistral. Tests guard correctness.

**Q2. Multilingual text that carries personal data.** (msg 8c99399f)
"2b" - the language rule wins; agy reviews the text after the personal data is masked out.

## 11. A vendor's own weekly stop mark (SPL-5432)

Owner HUM-10, t1 #spool-hub-ops topic b122105a (2026-11-12T17:44:05Z):
"start uitlizing grok once again and stop when it's usage is at 95% on
weekliy limit". Built 2026-11-13.

### 11.1 The mark

- cnf `env.box.quota.vendor_weekly_max_pct.<vendor>` (`csi-spl-cnf/csi-spl/all.env.yaml`):
  that vendor's lanes stop at this %, in place of the all-vendor
  `env.box.quota.weekly_max_pct` (90). Set today: `grok: 90` (SPL-7432,
  owner HUM-10, t1 47ddd497 msg 731d0abf, 2026-12-07: "When it gets up to
  90%, just stop using it."; it was 95, t1 b122105a) and `claude: 99`.
  `BOX_QUOTA_WEEKLY_MAX_PCT_<VENDOR>` (upper case, for example
  `BOX_QUOTA_WEEKLY_MAX_PCT_GROK=97`) overrides the cnf for one run; an env
  value that is not a whole number of at most 3 digits is ignored, and the
  cnf's mark stands. The all-vendor `BOX_QUOTA_WEEKLY_MAX_PCT` overrides
  `weekly_max_pct` the same way.
- No weekly limit: a vendor listed in cnf
  `env.box.quota.vendor_no_weekly_limit` is never held by `do_spl_box_pick`
  on its weekly reading or on none (`spl_box_quota_unlimited`, SPL-7137); its
  box line says "<vendor> weekly N%, no weekly limit", and its
  `BOX_QUOTA_WEEKLY_MAX_PCT_<VENDOR>` does not change its pick. grok was
  listed from SPL-7137 (owner HUM-10 in #alerts t1 0b9474a5, msg cbe8d766:
  "it does not have weekly limit") until SPL-7432 (msg 731d0abf, above): the
  list is empty today, so a grok lane waits at 90% and, with its own mark,
  also on a box with no grok reading ("grok weekly unknown, its own mark
  90%: not picked").
- **Except at 100%** (SPL-7780): for a listed vendor a reading of 100% is
  the limit hit, so it holds that vendor on that box all the same, with or
  without a configured mark, review seats (`BOX_PICK_REVIEW_SEAT=1`) too. Its
  box line says "<vendor> weekly 100% >= 100%: not picked (no weekly limit
  set, but 100% is its limit hit)"; every box like that -> `pick=hold
  reason=waiting: <vendor> weekly >= 100% on <boxes>`. Seen 2026-12-11
  (n=3), while grok was listed: g-165 and g-191 on one box, g-050 on the
  other, were placed as grok review seats while the pick printed "grok weekly
  100%, no weekly limit" for both boxes, and each hit "You hit your weekly
  limit" on its first prompt. Every placer path (the seat's launch re-pick in
  `spawn-window.sh`, a pinned seat's `spl_spawn_place_pin_seat_full`) runs
  the pick with `BOX_PICK_KIND=<vendor>`; the hole was the pick's own
  `wkover`, false for every reading of a vendor with no weekly limit.
- **Both env knobs reach the placer.** `spawn-window.sh` runs the pick as the
  desk user through the pick hop (`sudo -n -u <desk user> env ...`), which
  passes only what it names. It names `BOX_QUOTA_WEEKLY_MAX_PCT` and every
  `BOX_QUOTA_WEEKLY_MAX_PCT_<VENDOR>` set in the spawner's env (SPL-5604),
  so a knob set on the placer's cron line holds the pick. Before SPL-5604 the
  hop dropped them, and the pick held at the cnf's mark. `BOX_QUOTA_RESET` and
  `BOX_QUOTA_REVIEW_SEAT_MAX_PCT` are not passed.
- `do_spl_box_pick` with `BOX_PICK_KIND=grok` does not pick a box at or over
  90 %: 89 % places, 90 % waits.
- **A vendor with its own mark never goes to a box with no reading.** For
  other vendors "no reading" is unknown and the lane is placed, as before. For
  grok the mark would then stop nothing, so the box line says
  `grok weekly unknown, its own mark 90%: not picked`. With every box like that,
  the result is `pick=hold reason=waiting: grok weekly >= 90% or unknown on ...`.
  For grok "no reading" means never measured on that box: a reading of any age
  counts until its week ends, and an ended week reads 0 % (11.2, SPL-9959).
- **The box running the pick reads once more before it holds on unknown**
  (SPL-7097). On 2026-12-02 the claude weekly reset at 17:00Z dropped the
  main box's reading, and with claude's own mark (99) its claude lanes held
  as `unknown (no reading)` until a seat re-read it by hand (1 %). Now, with
  no reading for its own box, the pick reads that box once more, asking
  claude's usage endpoint past its 900 s throttle, at most every
  `LANE_QUOTA_REREAD_S` (60) and never before the endpoint's Retry-After.
  Still no reading: it holds as above. Another box's reading is its BOX-0
  row, written by that box's own lane-map tick; the pick cannot read it. sat
  had no reading that evening for its own reasons: its last endpoint ask
  (19:42Z) got no weekly % and a Retry-After of 3600, and its CLI's cached
  usage was of 11-23.
- **A box the usage endpoint refuses takes the reading of a box on the
  same login** (SPL-7104). sat's "own reasons" above, measured 2026-12-02
  22:44Z..23:16Z: sat and the main box run the same claude login (the same access
  token key and account key in their kept files), and the main box asks the endpoint
  every 900 s. sat's ask then gets `429 rate_limit_error` with a Retry-After
  of up to an hour, every hour (n=4 asks, 19:42Z to 22:44Z, plus one by hand
  at 23:16Z). sat had no other source: its CLI's cached usage had passed its
  reset, no pane showed a banner, no limit entry, no backup login. So:
  - every BOX-0 row with a claude reading also names its login,
    `wka=claude:<account key>` (a hash, never the account id or a token);
  - while this box's last ask is inside its Retry-After and it has no
    claude reading of its own, it takes the newest reading of a box whose
    row names the same key, when that reading's reset is ahead and it was
    read under `LANE_QUOTA_CACHE_MAX_S` (21600 s) ago, the age a usage answer
    is kept across refused asks. It is named as source `peer`, with the
    peer's read time, in the box's line, its hold line and its own BOX-0
    row (`wk=`, `wkr=claude:peer:<epoch>`), so a pick on another box reads
    it too;
  - with none, it holds as before, and its line and the hold say until
    when: `claude weekly unknown: usage endpoint throttled until <UTC>`.
  No new knob, and no extra endpoint call: one ask per Retry-After stays.
  Code: `spl_box_quota_throttled`, `spl_box_quota_acct` and
  `spl_box_quota_borrow` (`spl-box-quota.func.sh`), used by
  `spl_box_pick_quota` / `spl_box_pick_quota_why` and `spl_lane_box_report`
  (`spl-lane-map.func.sh`).
- A logged review seat's mark (`review_seat_max_pct`) is never under the
  vendor's own mark.
- **The start on the target box reads the mark too** (SPL-9959). A pin on
  this box (`SPAWN_BOX`) and a request served for another box start with no
  pick, so between 2026-12-23 and 12-26 five grok review seats started on a box
  whose week was used up. `spawn-window.sh` (`sw_weekly_check`) now reads the
  pick's line of its own box before a new auto id: at or over the mark ->
  exit 10, `HOLD ... waiting: <vendor> weekly N% >= M% on <box>`, and a review
  seat goes to the next vendor. A pinned start that the far box holds exits 10
  on the asking box as well. A named id, a respawn and a role seat (failover)
  start; so does a box with no reading, since a deliberate start makes the
  first one. `SPAWN_WEEKLY_OK=1` starts it all the same, logged in
  `<spool root>/dispatch/weekly-override.log`. The request carries the
  review seat (`seat: 1`) and that override (`weekly_ok: 1`); one from a box on
  older code carries neither, so its review seat meets the lane mark.
- The `#alerts` weekly line names the mark that applies
  (`env.box.quota.vendor_weekly_max_pct.grok`). The disagree and lapse alarms,
  and the re-read of a kept claude hold, compare a vendor's readings to its
  own mark too (SPL-5604): a claude reading of 95 % holds nothing under its
  99 % mark, so it raises no alarm.

Code: `spl_box_quota_vendor_max` and `spl_box_quota_max CNF KIND` in
`csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh`, and `spl_box_pick_wkmax`
plus `spl_box_pick_decide` (WKSTRICT) in
`csi-spl-orc/src/bash/run/spl-box-pick.func.sh`.

### 11.2 Where grok's weekly % comes from

grok shows its weekly % only in a pane footer (`Weekly limit left: N%`) or on
its limit screen. A box with no grok pane open read `grok weekly unknown`. The
grok CLI (1.0.77) fetches the account's credits config when it starts and
from time to time after that, and logs each fetch to the agent user's
`~/.grok/logs/unified.jsonl` as `billing: fetched credits config`, with
`ctx.config.creditUsagePercent` and `currentPeriod` (`type`
`USAGE_PERIOD_TYPE_WEEKLY`, `end`). Measured on one box on 2026-11-13: 110 fetches
from 21 grok processes between 02:23Z and 09:33Z, reading 15 % then 27 %.

`spl_box_quota_grok_read` takes the newest such entry and gives
`grok:<pct>@<week end>~billing~<entry time>`. It gives nothing when the period
is not weekly. The age of the entry does not matter (below).
`spl_box_quota_read` adds that token to the reading, so it shows in the BOX-0
row's `wk=` and `wkr=` (source `billing`) like claude's cache.

`grok usage` (the CLI's own usage command) does not work here:
on this box it answers ``Error: `grok usage` can't show your plan's usage
here yet. Run /usage inside grok instead.`` and exits 1. That is the shell
route; the command works only on grok's daemon route.

**A grok reading stands until its own week ends** (SPL-9959). Usage only rises
inside a week, and only a grok start makes a new entry. Until 2026-12-30 a
reading was dropped after 10 h or at the week's end, and "no reading" is "not
picked": one box was closed to grok with allowance left for 34.1 h in 15.3 days
(4398 readings). Now, for grok only (claude and agy as before):

- at or over the mark it holds until the reset; under the mark it still counts
  after 10 h. No 10 h lapse, so no `WEEKLY HOLD LAPSED` alarm for grok;
- when its week has ended and nothing was read since, it is 0 % of the running
  week (weeks of 7 days from the last known end), source `reset`:
  `wk=grok:0@<next end>`, `wkr=grok:reset:<this week's start>` in the BOX-0
  row, which a box on older code reads too. The first seat re-reads it;
- a pane banner names no reset, so it takes the log's; one first seen before
  the running week began is no reading of it.

Limits: a box where grok never ran has no reading and still waits; a lane
placed by hand fetches the first one. A limit raised inside a week does not
lift a hold: the disagree alarm says so, and the hold ends with the week.

### 11.3 Tests

`csi-spl-orc/src/bash/tests/spl-box-pick.tst.sh` section 21: the counting
cases (94 places, 95 waits, unknown waits), RED CONTROLs without the mark (90
holds 94, unknown places), claude unchanged, the env override, the review
seat, the log reader's edges, and this box's log read live into the pick.
Against the code before this change, section 21 fails 18 of its 25 checks.

## 12. The language check is Google Cloud Translation (SPL-6174)

Owner HUM-10, csi-rel c36682ea, msg 36b3ff7f (2026-11-21): "BTW google
translationd Api 's are now available - use them - better and cheaper".
The orchestrator's ruling (c-001 msg 1cddfbe9): Cloud Translation REPLACES
the agy language review as the required check; agy may still be asked as an
extra check. What stays: no multilingual text ships without a language check.

- The rule's one home is the Language rule of the fleet `CLAUDE.md` part
  `20-spawn-an-agent.md`; the `i18n` kind's vendor pick (section 2, agy main)
  is unchanged: it says who drafts a translation, not who checks it.
- The check: `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct`.
  Per new or changed non-English key: the placeholders against en (a
  difference fails), a fresh en -> lang reference (`match` when equal after
  normalisation, else `differs`, read and folded in by the author) and a back
  translation; the report `csi-spl-wui/i18n/lang-review/<run id>.json` is
  committed with the change.
- The gate: the pre-push part and CI job `wui-lang-review` accept
  `Lang-review: gct <run id>` when that report is in the commit's tree and
  covers the committed text ([pre-push gate](../../doc/md/pre-push-gate.md)).
- Identity: the env's project SA from its key, never the owner account. The
  dev and prd project SAs both answered a v3 `translateText` call on
  2026-11-21; only the prd hub runtime SA holds an explicit
  `roles/cloudtranslate.user` grant (step 030), the project SAs reach it
  through their project role.

## 13. Code reviews (SPL-7253)

### 13.1 Owner words

Owner HUM-10, t1 c5f2991a (2026-12-04), with a screenshot of Workspace
settings -> Vendor split:

- msg cc80e1a0: "we need the settings for the code reviews here".
- msg 01c4012c: "and also specifyid that agy does mainly tham with 70 the
  rest 30 grok , if either one of them is not aviable they should fall back
  to claude , we also need the other setting with the fall back for the code
  review activities".
- msg 10ce89de, poll 0ad69890 (asked by the dispatch holder c-002): answer 1
  GO for row R1, answer 2 **T**, "Today's rule first: cross-vendor only, no
  fallback; change it later on the page". So the defaults reproduce today's
  rule; the owner's 70 / 30 / claude with the fallback on is what the owner
  sets on the page when the checks of R2 and R3 read it.

### 13.2 Today's rule, and where it is enforced (origin/master d360a5977)

- Cross-vendor: `csi-spl-orc/src/bash/run/spl-review-go.func.sh` check [2]
  (the reviewer's id letter differs from the author's) and
  `spl-review-line-check.func.sh` `_spl_review_line_reviewer` (the vendor
  is the id letter; the one exception is the agy model fallback, section
  10 of spec 184); `rounds-rulebook.md` 2.7.2.
- Mistral sits on no review (owner HUM-10, t1 91992830, msgs 65a45673 and
  591ca574): `spl_spawn_enqueue_mistral_ok` (enqueue),
  `spl_lane_mix_review_target` / `spl_lane_mix_mistral_review_off` (lane mix,
  cnf `env.box.agent_split.mistral_review_allowed`), `spl_spawn_place_swap`
  -> `spl_spawn_place_review_heir` (placer: agy reviews claude, claude
  reviews agy; since SPL-8301 the review precedence of section 13.7).
- Secret-class reviews: claude or grok, through the placer's data rule
  (`spl_spawn_place_data_rule`); review-go does not check it.
- A same-vendor review: only by an owner poll per row, handled by hand.

### 13.3 The section

Workspace settings -> Vendor split -> **Code reviews**, under the per-kind
table (`csi-spl-wui/src/components/AgentSplitCodeReviews.vue`):

| field | meaning | default (today's rule) |
|---|---|---|
| shares out of 100, per vendor | a reviewer is drawn from them with the author's own vendor left out; a secret-class brief draws from claude and grok only | agy 100 |
| Backup | reviews when no vendor of the shares can (left out as the author's vendor, quota limit, kind off, a pause, refused) | claude |
| Main | the highest share, shown, not chosen | agy |
| Same-vendor fallback | the backup may review an author of its own vendor (a claude backup on a claude author); off: the row waits instead | off |
| Owner exception lasts | how long an owner's per-row exception, a `Same-vendor: <owner msg id>` line in the reviewer brief, holds after that HUM message | 24 h (1..168) |

With the defaults the draw gives exactly today's pairs: a claude, grok,
codex or qwen author gets agy; an agy author leaves no share, so the backup
claude reviews; a secret-class brief has no claude or grok share, so the
backup claude reviews; a claude author never gets the claude backup while
the fallback is off. Mistral is barred: 0 and never the backup, refused by
the store, the database, the cnf validator and the page; lifting it is a
later owner decision, with `mistral_review_allowed`.

Saving the section unchanged changes nothing: Save stays off until a value
differs from the stored one, and only the changed part (row or policy) is
sent.

### 13.4 Store and API

- rdb `0352_review_policy.sql`: the kind `code_review` joins
  `tenant_agent_split_kind` (its kind CHECK and the model kind CHECK widen),
  `tenant_agent_split_kind_review_no_mistral` binds mistral to 0 and not the
  backup in it, and the new table `tenant_review_policy` (one row per
  workspace, tenant RLS) holds `same_vendor_fallback` and
  `exception_hours`. No row = the default.
- Store: `SplitReviewKind` in `SplitTaskKinds`, its default row in
  `DefaultSplitKinds`; `ReviewPolicies` (`review_policy.go`) on Memory and
  Postgres.
- Hub: `GET /v1/agent-split` adds `review_policy`; `PATCH` takes `kinds`,
  `review_policy` or both, checks both before it writes either, and `null`
  resets either to the default.
- cnf: `env.box.agent_split_review` (`code_review` row,
  `same_vendor_fallback`, `exception_hours`), its own key and not a row of
  `agent_split_by_kind`, so the brief `Kind:` check and `do_spl_lane_mix`
  see no new kind. `csi-spl-iac/src/bash/tests/agent-split-one-source.tst.sh`
  holds the hub and WUI copies equal to it.

### 13.5 Rows

| row | scope | state |
|---|---|---|
| R1 | rdb, store, hub, cnf, the WUI section, this section; no box behaviour change | this change |
| R2 | one resolver reads the row and the policy (`do_spl_agent_split_show --kind code_review`, cnf fallback) for the placer's review heir and swap, the enqueue and the lane mix | queued after R1 |
| R3 | review-go [2] and the review line check accept a same-vendor review only as the configured fallback (the line names it: `fallback: <drawn vendor> out (<why>)` in its read: part) or a valid owner exception; rulebook 2.7.2 | after R2 |
| R4 | the placer's hold of an agy review while agy is out (`spl_spawn_place_agy_hold`) follows the fallback | after the agy quota lanes (SPL-7232, SPL-7241) land |

### 13.6 Tests

- Store, Memory and Postgres: `TestCodeReviewSplitKind`, `TestReviewPolicy`
  (`review_policy_test.go`): the defaults, saving unchanged, the owner's
  numbers, CONTROLs mistral as a share or the backup and hours 0 / 169.
- Hub: `TestAgentSplitCodeReviews` (`agent_split_review_test.go`); the
  per-kind test reads nine kinds.
- cnf: `tests/test_agent_split_review.py` (conf-validator); the env schema
  export.
- WUI: `tests/unit/agent-split-code-reviews.test.mjs`; e2e
  `tenant-settings.test.mjs` steps 8o1..8o4 on the mock bundle
  (`PROVE_RED=review-no-save` reds 8o3).
- `agent-split-one-source.tst.sh` CONTROL 6.

### 13.7 Review vendor precedence: agy -> grok -> claude (SPL-8301)

Owner HUM-10, t1 45c362c9 (2026-12-17), msg 27448ba2: "Reviewing is done
based on the settingsin the workspace. IF an agent kind is out of quota than
the other agent kind takes its place. the ordre of presedence is as follows:
agy-grok-claude"; msg 257dda42: "do not ask me what to do if the fucking
quota of an agent has ended - USE THE NEXT ONE !!!". Why: a grok R7 seat
(SPL-8156 r2) was placed into a weekly limit, and the dispatcher asked the
owner which seat to use.

The placer (`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`):

| step | function | what it does |
|---|---|---|
| order | `spl_spawn_place_review_precedence`, `spl_spawn_place_review_order` | agy, grok, claude; an author lane's vendor is left out, except claude, the last step, which may review a claude author (same-vendor as the last step); a secret-class brief (Kind: secret or orchestration, or a data-rule marker) leaves agy out; mistral is in no step |
| out | `spl_spawn_place_vendor_out` | judged where the seat would launch (its pinned box, else the box pick). agy: out on every box (`spl_spawn_place_agy_all_out`), or out on that box with no other box to take an unpinned seat (`spl_spawn_place_agy_target`, the judge of the per-box agy hold too). Another vendor: a fresh watchdog S2 kind=limit verdict on one of its live lanes (`_spl_lane_mix_limit`), or the pinned box at its weekly mark (`spl_spawn_place_pin_full`). Any vendor: the Fleet load page's switch, off, or paused on this box (`_spl_lane_mix_inst_off`) |
| before the holds | `spl_spawn_place_review_vendor` | at the start of the tick, a queued review or panel seat whose vendor is out goes on as the first vendor of the order that is in, its pin kept; so the agy, pin and box holds and the launch judge the vendor that launches |
| after the launch | `spl_spawn_place_review_next` | the launcher's HOLD `waiting: <vendor> weekly ...` (do_spl_box_pick: every box at that vendor's weekly mark) or its REFUSED exit 13 (no box has the vendor's CLI) relaunches the seat as the next vendor of the order not yet tried and not out; as agy, on a box whose agy is in |
| mistral heir | `spl_spawn_place_review_heir` | a mistral review seat launches as the first step that is in (an agy author: grok, no longer claude) |

Only when every step is out does the seat wait, as before (its 30 min seat
alarm, section 2a of the placer). One INFO line per switch names the out
vendor, the evidence and the new vendor; nobody is asked.

**The box rule holds on every one of these paths** (SPL-9384): a box's
`never_workspaces` is judged against the workspace of the row's discussion on
the hub, not only the brief's words, for a relaunch as the next vendor, for
the second reviewer seat and for a spawn on another box; a round is handed to
no standing reviewer seat when some box refuses its workspace, or when the
workspace is unknown while a box has such a list. The rule itself:
[spec 164 section 5.5](../164-channel-box-pin/spec.md).

The workspace's own Code reviews row (section 13.3) and its
`same_vendor_fallback` are not read by the placer yet: no box code reads
`env.box.agent_split_review` or the hub's `review_policy` (row R2 is not
built). The seat's first vendor is the one it was placed with; this section
decides only who takes an out vendor's seat. Its default row (agy 100,
backup claude, fallback off) leaves grok out and forbids the claude-on-claude
last step, so R2 must reconcile the row with this owner order.

The GO of the claude-on-claude last step (SPL-8960; before it, given by
hand, dispatch holder msg e8202a49). When a review seat launches as claude
on a claude author and every earlier step of its order was out (tried and
held by the launcher, or `spl_spawn_place_vendor_out`; agy is no step on
secret-class work), the placer appends one row to
`$SPOOL_ROOT/dispatch/review-fallthrough.tsv`
(`spl_spawn_place_review_fallthrough`): time, seat `<id>@<box>`, slug, the
claude authors, why each earlier step was out. Check [2] of
`do_spl_review_go` (`_spl_review_go_fallthrough`) lets that seat's PASS on
one of those authors go on to the other checks; every other same-vendor pair
(claude without the row, grok on grok, agy on agy) is held rc 2 as before.
A row counts only when its time is not older than the seat's start (the
spawned-utc of the id's last row in that box's `registry.tsv`, else its
`registry.retired.tsv`; `_spl_review_go_seat_start`), since ids are reused
and the file is never pruned; an unknown start holds rc 2. The row is only as trusted as `$SPOOL_ROOT/dispatch`,
which the group `spool-agents` can write.
A lease holder on another box gets the row as a note, a seat of another box is
matched by its slug, and a seat queued as its author's own vendor goes to the
next one before it starts:
[spec 157, the reviewer's vendor](../157-dispatch-automation/reviewer-vendor-before.md)
(SPL-10219).

**A box refuses the brief too, not only the lane** (SPL-9386): on a box with a
`never_workspaces` list the placer fetches no queued row's brief of a listed
or unknown workspace, so the row holds on that box only and another box's
placer places it: [the brief blob, section 2.1](../157-dispatch-automation/queued-row-brief-blob.md).

Tests: `spl-spawn-queue-holds.tst.sh` 42c (RED on origin/master 7d19071cb: the
seat holds), 42d (pinned seats and the box of a seat moved to agy), 42 (the heir of an agy author and of a secret review is grok), 42e (the fall-through row; RED on origin/master a7aa33766e: none written); `spl-review-go.tst.sh` 72 (the row lets the claude pair through; RED on a7aa33766e: rc 2; a row older than the seat holds rc 2, RED on 56cc1f892b: GO); `test-y14-agy-exit-rule.sh`
1c (the agy rule part).

## 14. A box reads the saved split (SPL-10431)

Owner HUM-10, t1 d51bae23 (msg 3a58f6c2): "grok limit is reset I changed the
settings in the whole cloud isntance , make sure they are taken into effect".
The rows of 3.2 left the hub only through `GET /v1/agent-split`, a signed-in
member's route (`tenant.settings`); the picker of section 4 runs on a box and
could not read them. This section is the hub half; the picker half is SPL-10420.

### 14.1 The route

`GET /v1/boxes/{box}/agent-split` -> `{kinds: [{kind, weights, backup, set}]}`,
read only, on the box's own upload token (the checks of
`GET /v1/boxes/{box}/agent-models`, spec 184). `set` false = the workspace
saved no row, the section 2 default. No member name and no time.

The limit: **one token, one workspace**. The workspace is the token's, never
one the caller names: another workspace's host on the token is 403
`tenant_mismatch`, another box's `{box}` 403 `box_mismatch`, a WUI token 403
`box_only`, no token or one the hub does not hold (revoked, forgotten) 401
`door`. Code: `handleBoxAgentSplit` in `csi-spl-api/src/go/spool-hub-api/internal/hub/agent_split.go`.

### 14.2 The verb

`spool agent-split get [--kind <k>]` (`cmd/spool/agent_split.go`,
`hubclient.AgentSplit`). With `--kind` it prints one line in the form
`do_spl_agent_split_show --kind <k>` prints, which `LANE_MIX_SPLIT_KIND` takes:

`claude=N grok=N agy=N qwen=N mistral=N codex=N backup=<vendor>`

| exit | stdout | when |
|---|---|---|
| 0 | the line | the workspace saved a row for the kind |
| 4 | `default` | no saved row: the picker keeps its own default (the cnf row) |
| 3 | nothing | off: no hub mode, no box id, or a hub without the route (404 / 405) |
| 1 | nothing | refused or unreachable, an unknown kind, or a row the line cannot carry (a share on a vendor with no column, a sum other than 100, a backup that is no vendor) |

Without `--kind` it prints the rows as JSON. The aliases `spec`, `hard` and
`default` resolve as in the show action.

Tests: `TestBoxAgentSplit` (`internal/hub/agent_split_box_test.go`; RED on
origin/master 4ed956c87d: 404), `TestAgentSplitGetKind` and
`TestAgentSplitGetRefusesAndOff` (`cmd/spool/agent_split_test.go`; RED on the
same hub: exit 3).

### 14.3 The picker's order of rows (SPL-10420)

`do_spl_lane_mix` takes the first row there is:

1. `LANE_MIX_SPLIT_KIND` (or `LANE_MIX_SPLIT`) given by the caller. The saved
   row is then not read.
2. The workspace's saved row, read with the verb of 14.2.
3. cnf `env.box.agent_split_by_kind`.

**Which workspace.** The caller's `TENANT_ID`. With none given, the default is
the workspace the picker's hub client already resolves for
`spool fleet-load get`: `LANE_TENANT`, else `LEASE_TENANT` in `lease.conf`. So
a caller that names no workspace follows the saved rows too, in every kind,
`secret` and `orchestration` included.

**What the output says.** `row=` names the row used: `LANE_MIX_SPLIT_KIND`,
`workspace <w> (the caller's TENANT_ID)`, `workspace <w> (the default, no
TENANT_ID given)` or `cnf ...`. When the saved row was wanted and is not used,
the cnf row is, and one line says why:
`row: cnf, not the saved row of workspace <w> (...): <why>`. The reasons: no
saved row for the kind, a hub that does not answer (it is asked once, not
twice) or has no route, no workspace set, `LANE_MIX_INSTANCE=0`, a `TENANT_ID`
of another workspace than the token's own, or a saved row that breaks the
rules of section 2 (sum 100, one strict main, a backup other than the main,
the data rule). A pick is never lost over this.

**The bans stay above every row.** mistral in UI, coding and review work and a
vendor switched off or paused are out whatever the saved row says (section 5).
A saved `secret` or `orchestration` row that names qwen or codex breaks the
data rule, so the cnf row is used.

Tests: `csi-spl-orc/src/bash/tests/spl-lane-mix-workspace-row.tst.sh`.
