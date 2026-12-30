# Runbook: the orchestrator seat (any vendor)

> Generated from qto doc `83485572-ec10-40dd-ba40-8c96624ec81c`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

For whoever holds the orchestrator role (`c-001`), on any agent vendor: a
Claude seat, a Grok seat or another. Everything here is a shell command, a
file or a spool message; nothing needs a vendor's own slash commands, skills
or memory files. The role itself is defined in
[SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) sections 1, 1.5, 4.1, 4.3
and 4.4; this page is how to do it, and points there for the why.

Owner ask: "Grok as a second leader" (t1 #spool-hub-ops, topic `ee1e58d5`).
The dispatcher's page is [runbook-dispatcher.md](runbook-dispatcher.md); its
sections 4 (verifying), 7 (data rule) and 9 (traps) apply here too and are
not repeated.

Conventions on this page:

- `ORC` = `/opt/csi/csi-spl-desk-cron/csi-spl-orc` (the box's desk checkout),
  `SA` = `$ORC/src/bash/features/spawn-agents/scripts`,
  `SPOOL` = `SPOOL_ROOT=/var/spool-hub <agent user home>/.local/bin/spool`.
- `<id>@<box>` always: the ids `001`..`003` exist on every box.
- Every `./run` call runs from `$ORC` as the box user,
  `sudo -u <box user> env SPOOL_ROOT=/var/spool-hub ...`, unless the line says
  otherwise.

<a id="ws-doc-353601ae-8bc7-4a27-af58-3a34a8546c86"></a>
## 1 The job

| you do | you never do |
|---|---|
| decide what is not the owner's: placement, priority, which lane, close or keep; see who does what, and delegate every piece of work to a lane | code, or do a lane's work yourself; take a post the dispatch lease holder has taken |
| on your own box, always: keep every seat running, keep the load in the band the preferences set, and fill the box to the max of that band ([SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) section 1.5; how, with and without the `orch` lease: section 4) | place a lane on another box, or change another box's seats, while you do not hold the `orch` lease |
| while you hold the `orch` lease you are also the cluster orchestrator: placement between the boxes, the network, the infra | act as cluster orchestrator while another box holds it |
| spawn, re-seat, restart and close agents | route routine traffic (that is the dispatcher's) |
| run the production operations the other seats' harnesses refuse: prd reads, prd desk and issue writes, and the deploys the owner approved for that call; an apply the owner approved goes to a lane you place ([SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) section 1.4) | run terraform yourself, a plan included; mutate GCP (project, billing, IAM, `terraform apply`) without the owner's go for that one call |
| answer the asks raised to you, and close them | leave an ask unacked: it is re-raised, then sent to the owner |
| take a post that names you, and any post still unanswered after 2 minutes (the backstop), then own that topic | force-push, delete or rewrite master |
| verify "live" claims before they reach a human (dispatcher runbook section 4; the word: [how-to-post.md](../help/how-to-post.md#1-the-rule) rule 14) | relay a result as Done before the dispatcher's `ACCEPTED` |
| keep the hanging-agent roster, and re-check it at least every 5 minutes (section 2.4) | treat a watchdog `OK` as proof that no agent is hung |

<a id="ws-doc-991b917e-406a-4e08-bb18-5b659e2c28f5"></a>
## 2 The commands

<a id="ws-doc-512e5b6d-e986-4dd9-afb6-e21a475685ed"></a>
### 2.1 Start of a session, and every breakpoint

| what | command |
|---|---|
| your inbox, open asks first | `./run -a do_spl_orch_inbox` |
| archive old FYI and closed asks | `ORCH_INBOX_ARCHIVE=1 ./run -a do_spl_orch_inbox` |
| the raw inbox | `$SPOOL recv --as c-001` (list again right before any `--ack`: it archives everything in the inbox) |
| a topic, oldest first | `$SPOOL tail --task <task id>` |
| the leases | `cat /var/spool-hub/dispatch/lease.orch`; `LEASE_CMD=show ./run -a do_spl_dispatch_lease`; history in `/var/spool-hub/dispatch/lease.log` |
| every live lane, every box | `bash $SA/lane-map.sh` (or `./run -a do_spl_lane_map`): every live row, however old; `--done` adds the finished ones, `--all` prints every row |
| who owns a path | `bash $SA/lane-map.sh --check <path,...> --agent c-001` (exit 3 = owned, exit 4 = unknown lanes: ask them, exit 5 = `LOCAL-ONLY`: the hub did not answer 3 tries in 24 s, other machines unread, not free; ONE #alerts note per box per outage, edited to Cleared when the hub answers; a DNS or no-route error reads `<box> offline`, not the hub) |
| live agent windows (ceiling 40) | the count command in the global rule `20-spawn-an-agent.md` |
| dispatcher seats and gaps | `./run -a do_spl_dispatch_check` |
| hanging agents, at least every 5 minutes | section 2.4. Run it at the start of the session and again before each 5 minutes is up. Record the rows in the hold note |
| the load of your own box, every 5 minutes | `./run -a do_spl_box_pick`; what to do under the low mark and over the high mark: [SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) section 1.5 |
| what is red on trunk, per job | `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` |
| deployed or lagging | `ENV=dev ./run -a do_check_deploy_lag`, then `ENV=prd` |
| prd hub logs (read-only) | `cd csi-spl-iac && ENV=prd FRESHNESS=<1h> ./run -a do_gcp_tail_logs` |
| an owner message, read yourself | `ENV=prd SQL="select from_id, kind, ts, left(body,300) from messages where msg_id::text like '<8 hex>%'" ./run -a do_spl_db_query` |
| your own breadcrumbs, after every step | Run `ID=c-001 SECTION=next\|lesson TEXT='...' ./run -a do_spl_agent_handoff_note`. A fresh or restored session continues from `next`. On a restore kick (`/var/spool-hub/c-001/lifetime/kick.txt`): post a 3-line status, then continue only what was in flight |

<a id="ws-doc-51a9fb0e-6f47-4c9a-80c2-75229224d78c"></a>
### 2.2 Asks (section 4.3 of the role spec)

| step | command |
|---|---|
| you start on it (a lock; quiet 60 min after an ack loses it) | `ASK_ID=<8 hex> ./run -a do_spl_ask_ack` |
| decided | `ASK_ID=<8 hex> ASK_REASON='<what was done>' ./run -a do_spl_ask_close`; refused: `ASK_STATE=declined` with the reason |
| tell the sender | a message in the ask's own topic |
| raise one yourself | `./run -a do_spl_ask_put`, or `spool-send.sh --to orchestrator --kind task` from another seat |

An ask raised 4 times is dead-lettered and goes to the owner. Never let one
get there: ack it the moment you start.

<a id="ws-doc-968d24de-4110-4f62-b699-44c95689dbbe"></a>
### 2.3 Agents

| what | command |
|---|---|
| spawn on any box (fleet placement) | `SPOOL_ROOT=/var/spool-hub SPAWN_LANE_FILES=<path,...> SPAWN_LANE_TOPIC=<topic> bash $SA/spawn-window.sh <claude\|grok\|mistral\|agy\|qwen> auto <repo dir> <brief file> <short-slug>` (prints `<id>@<box> <pane>`) |
| spawn on a box you cannot reach by ssh | `bash $SA/spawn-remote.sh --box <box> <vendor> auto <workdir on that box> <brief file> <slug>`. The brief travels as text. The target runs its own `spawn-window.sh`. It accepts requests only from the orch lease holder |
| message a lane | `bash $SA/spool-send.sh --from c-001 --to <id>@<box> --kind <task\|note> --task <its task> --body-file <file>`. Read the last two lines unfiltered. Never use `--body "…"` with a backtick in it, because the shell runs it. Never use an owner topic uuid as `--task` (use `dispatch-<topic8>`) |
| restart a lane fresh (same id, worktree, branch) | `./run -a do_spl_lane_restart` |
| resume a seat with the current launcher flags | `IDENTITY_RESTORE_IDS=<id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore` |
| restore a seat on another box | `bash $SA/spawn-remote.sh --restore --box <box> --from <your id> <id>` (prints `<id>@<box> session=<sid> pid=<pid> pane=<pane>`); below |
| close a finished lane | wait at least 3 minutes after its final report (its own deferred close may still run), then `bash $SA/tmux-close-window.sh --agent <id>` (`--dry-run` first if unsure; exit 3 = no provable owner, exit 4 = wrong window: it closes nothing). A lane's own close (its pane in that window, or its own id) gets exit 5 while its push-master status reads RUNNING or before its ACCEPTED (SPL-2095; the check is `kill-your-self-report.sh --gate`). Your close of another id is never gated |
| close a lane that has no window | its tmux server died and the agent ran on; `agent-id-reap.sh` prints `WARN <id>: runs with no tmux window`. `bash $SA/tmux-close-window.sh --agent <id> --retire --dry-run` prints the pid and start time it would end, then the same without `--dry-run`: the process tree ended, the issue on hold (`LANE_ISSUE_STATUS` / `LANE_ISSUE_REASON` override), the id retired. Exit 3 = refused (a role or desk id, a window found after all, a process the identity record does not prove, or a second one under the id); exit 6 = a worktree of the lane holds work that is nowhere else (an uncommitted file, a stash, a half-done rebase or merge, a commit that a local branch or tag holds and no branch of the remote has now; a patch-id twin there counts as saved), or it or its remote cannot be read. The lane's worktrees are the recorded one and every worktree of the repository whose path or branch carries the id, or whose HEAD log shows a checkout of such a branch; a tree whose path and branch carry no id (detached or not) and whose HEAD log shows no such branch, and a separate clone of the repository, are not found: save such work before the close. A commit that only the HEAD log still names (amended, rebased or reset away) is not reported, on purpose: refusing it would refuse every amend that changed content, and the end deletes nothing: the reflog stays as long as the worktree, as after any `--retire`. `--dry-run` fetches nothing: the reason is named, the dispatch holder gets a note, the agent runs on until that work is saved. If the line says `ended, NOT retired`, the agent wrote in its last moment: save that work from its worktree, then run the command again. The rule: [fleet-rules-index.md](fleet-rules-index.md) section 2 |
| close a process that has no window and no agent id | a process no tmux pane shows and no `SPOOL_AGENT_ID` / `MCP_BOT_AGENT_ID` names (an old gc, a test stub, an ad-hoc run). First get the go: an owner or orchestrator message id. Read its start time, `awk '{ sub(/.*\) /, ""); print $20 }' /proc/<pid>/stat`, then `cd csi-spl-orc && PROC_PID=<pid> PROC_START=<start> CLOSE_APPROVAL=<msg id> ./run -a do_spl_idless_process_close` (a dry run: the tree it would end), then the same with `DRY_RUN=0`: the process and what it started are ended (TERM, then KILL), never its parent. Exit 2 = no message id, pid or start; exit 3 = refused: another start time (the pid was reused), a pane shows it, a process of its tree carries an agent id (that is the row above), its environment cannot be read, tmux cannot be asked, pid 1, tmux, systemd, sshd, cron or the caller. Every run, refusals included, is one line with the message id in `<spool root>/.close-idless/close.log`, written before anything is signalled (SPL-8449) |
| retire its id | check `/var/spool-hub/registry.tsv`; still listed: `AGENT_ID=<id> ./run -a do_spl_agent_id_retire` |
| list every running agent, every box | `cd csi-spl-orc && ./run -a do_spl_live_agents` (`--json` too): one row per `<id>@<box>`, the union of the box's agent windows, its vendor CLI processes and its open lane rows of any age, with vendor, issue, priority, branch, paused, and which source saw it. A row one source only saw is flagged, never dropped. A box or source that did not answer is named in the last line, `INCOMPLETE: ...`, and the exit is 2: the list is then not the fleet. Never count agents from `lane-map.sh` or a hand-made list |
| an order to all agents (a pause, a stop, a notice) | `cd csi-spl-orc && LIVE_ORDER_BODY_FILE=<file> ./run -a do_spl_live_order` prints the recipients, which come only from `do_spl_live_agents` (filters `LIVE_ORDER_BOX`, `LIVE_ORDER_VENDOR`, `LIVE_ORDER_BELOW_PRIO=<n>`, `LIVE_ORDER_SEATS=0`); then the same with `DRY_RUN=0 LIVE_ORDER_TASK=<task> LIVE_ORDER_FROM=<your id>`. It sends in waves of at most cnf `env.box.live_order_wake_max` seats, the next wave after this one answered on the task or `LIVE_ORDER_ANSWER_S` passed, and prints sent / answered / not answered per agent. An incomplete list is refused unless `LIVE_ORDER_PARTIAL=1`. Never send an order to all agents through a list you made by hand |

**An order to all agents goes through `do_spl_live_order` (SPL-9519).** Owner
HUM-10, t1 587aedf5: "How they can miss 17 on deb" (msg ef587468), then, on
our answer that we would build the full list by hand: "Is not enough. Codify
this list creation" (msg 6769a975). On 2026-12-25 a pause order to all agents
missed 17 seats on one box: the short `lane-map.sh` table hid 24 of that box's
29 rows behind its footer `N older rows hidden (--all)`, and the sender read it
as the fleet. The short table now shows every live row, however old, and has no
such footer (SPL-9838); the list of all agents is `do_spl_live_agents`, and an order to them is
`do_spl_live_order`, with its waves: on the same day waking 17 seats at once
took one box's load to 47.

**Restore a seat on another box (SPL-7929).** For a dead seat on a box you
cannot reach by ssh, also when every agent there is dead: the request goes
through the hub, and the box's every-minute cron receiver
(`spawn-remote.sh --serve`), not a seat, runs
`do_spl_agent_identity_restore` for that one id. The seat comes back in its
own session and worktree, as that box's agent user.

- Only the orch or the dispatch lease holder may ask. The box compares the
  sender with its own copy of the lease (`dispatch/lease.orch`,
  `dispatch/lease`). On a box whose lease loop is off, that copy is the last
  holder it read: a newer holder is refused there until the loop runs again.
- Exit 0 means a live process carries the id. Exit 4 is refused or failed,
  with the reason (an unknown id, already running with its pid, its worktree
  is gone). Exit 5 is no reply in `--wait` seconds (default 300): the box is
  off, its receiver cron or its desk sidecar is down, or its checkout is older
  than this command.
- The request expires before your wait ends, so one that a powered-off box
  reads hours later starts nothing. Ask again when the box is back.
- A restore by name clears the seat's hold (spec 102 section 6.1), as the
  local command does.

Every seat runs as the agent user, never as the box's human login user, and
only in the permission mode the global rule `07` names. After any start:
`ps -u <human user> -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'` prints
nothing (the same check for any other vendor binary).

<a id="ws-doc-da7b87d8-9e1c-40ed-92ea-4eec73fc14b6"></a>
### 2.4 Hanging agents, every 5 minutes

Run this at the start of the session, and again at least every 5 minutes. It lists live hangs the watchdog's `OK` does not name. An idle seat with an empty inbox is not a row. Record every row in the hold note. A finished lane whose accept never reached the model is closed with section 2.3 (`--dry-run` first), not restarted. A hang whose job is not finished is one paragraph to the dispatch holder; you do not `kill` the process yourself.

A row is a live process that is any of these:

- `dispatch/wd.<id>` starts with `HIT`
- the heartbeat `state` is `working` or `in-tool`, `progress_ts` is older than 5 minutes, and the open tool is not `ScheduleWakeup`
- the id is a grok seat (`g-`) and there is no `heartbeat.json`

```bash
python3 - << 'PY'
import json, os, time, glob
from datetime import datetime, timezone
now = time.time()
root = "/var/spool-hub"
cut = 300

def epoch(s):
    if not s:
        return None
    try:
        return datetime.strptime(s[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    except Exception:
        return None

for p in sorted(glob.glob(root + "/agents/*.json")):
    d = json.load(open(p))
    if not d.get("alive"):
        continue
    aid, pid = d.get("id") or os.path.basename(p)[:-5], d.get("pid") or 0
    if not pid or not os.path.exists("/proc/%s" % pid):
        continue
    wd = root + "/dispatch/wd." + aid
    verdict = open(wd).read().strip().splitlines()[-1] if os.path.isfile(wd) else "-"
    hb = root + "/" + aid + "/heartbeat.json"
    state, age, tool = "", None, ""
    if os.path.isfile(hb):
        h = json.load(open(hb))
        state = h.get("state") or ""
        tool = h.get("tool") or ""
        prog = epoch(h.get("progress_ts") or "")
        if prog:
            age = int(now - prog)
    hit = verdict.startswith("HIT")
    wait = tool == "ScheduleWakeup"
    stale = state in ("working", "in-tool") and age is not None and age > cut and not wait
    missing = aid.startswith("g-") and not os.path.isfile(hb)
    if hit or stale or missing:
        print("%s %s state=%s tool=%s progress_age=%s %s" % (aid, pid, state or "-", tool or "-", age if age is not None else "-", verdict[:80]))
PY
```

No line means no live hang. `ScheduleWakeup` is a wait the seat asked for, so it is not a row. A `HIT` whose evidence text is the same on two checks 5 minutes apart has stopped escalating: treat it as a hang even when the line still says the hook warned.

<a id="ws-doc-fafd5cec-924f-4327-908f-14bcbd7eebe3"></a>
## 3 Decision table: message -> action

| the message is | you do |
|---|---|
| an ask (kind `task` or `blocker` to you, or an `asks-open` re-raise) | ack it, decide or do it, close it with the reason, answer in its topic |
| a dispatcher's spawn request | read the lane map, place the lane (section 5), answer with `<id>@<box>` |
| a dispatcher escalation: a decision, a refused prd operation, a role or member change | do it if it is yours and the owner's go covers it; otherwise ask the owner (section 7); send the outcome to the dispatcher, who posts it |
| a lane's final result | relay it to the dispatch holder "for your Done verdict"; never call it Done yourself |
| the dispatch holder's `ACCEPTED` for a lane | wait 3 minutes, close the window, retire the id |
| a lane's blocker outside its scope | find the owning lane (`lane-map.sh --check`); owned: forward it; unowned and real: a new lane |
| a lane sent a different task | refuse for it: one agent, one small task; place a new lane |
| a human post naming you, or unanswered after 2 min (backstop) | take it with `do_spl_take`, answer it, own the topic |
| a lease note (`FLEET LEASE orch: you are now ACTIVE` / `STANDBY`) | switch mode (section 4) |
| a red on trunk | Run `do_report_ci_gate`. Find the commit's lane. Tell the lane with `--kind note`. If there is no owner, place a new lane |
| a relayed owner order for an outward or security action (grant access, copy credentials, change repo settings, migrate prd) | Read the owner's message yourself with `do_spl_db_query` (2.1). Check that `from_id` is the owner's HUM id. Check the timestamp, and that the text says what the relay says. Watch for a newer order that undoes an older one (for example, a "stop building" followed by an explicit grant) |
| a holder's spawn request for a lane you already placed (from a lane's report, minutes earlier) | place no second lane: forward the request's text and task id to the existing lane ("report on <task>"), answer the dispatcher with that lane's id |
| a lane asks about `lane-map.sh --check` exit 4 | exit 4 caused ONLY by rows that record no files (often stopped lanes on another box) is not a collision: say so, name those lanes and their scopes, let it proceed. Exit 3 is a collision |
| a `WATCHDOG RESTART` notice | read the handoff and the box's `/var/spool-hub/dispatch/wd.log` lines for that agent (`sudo` on another box), send the sender ONE paragraph (what it did, why it stopped, whether its job was done), then close. A held-out agent (`lifetime/heldout`) whose job is done stays held out; retire it when its box can |
| a red on trunk whose author seat is stopped or retired | `do_report_ci_gate`, `git log` for the commit and its seat; place a small fix lane yourself and tell the dispatcher. The brief fixes the convention, never the test |
| FYI, chatter, duplicates | archive |

- **Shadow feed limitations:** Attachments (`files=[]`) are dropped in the shadow feed. A shadow seat cannot look at an owner image.

- **Re-raise text clocks:** The ask re-raise text ("nobody has acked") covers both the 15 min and 60 min clocks. An ask may be already acked and still trigger a lock expired re-raise. Check the actual ask state before acking again.

- **Queued asks:** An ask that is queued on purpose still counts toward the 4-raise dead-letter. Nothing parks a queued ask today; it re-raises until closed (`do_spl_ask_close`) - track it in your handoff.

<a id="ws-doc-0882f30a-c39f-4c03-bc52-8560fdb4f391"></a>
### 3.1 A red master past 45 minutes: the revert branch

Spec 206 F5, row R07 (SPL-7815). The red watcher (`do_report_ci_red_note`,
`csi-spl-iac`, cron `ci-red-note` every 10 min) runs on the holder's box. It
already sends one blocker per red job on task `dispatch-ci-red`. When a job
has been red for `after_min` (cnf `env.ops_alarms.ci_red_revert.after_min`,
45) and master has no fix for it yet, it sends ONE more blocker per red
streak:

- **`revert branch ready`**: `revert/<first red sha12>` is on origin. It is
  one commit on the first red sha, and its tree is the last green tree, so it
  undoes the whole range `<last green>..<first red>`. Every commit of that
  range came from one lane of this box. That lane got a note: "fix within
  `land_min - after_min` min (15) or this revert lands". If the lane's fix
  has not landed by then, the revert lands like a trunk-red fix: with the
  land train on (section 3.2) its GO'd push enqueues and it rides at the
  front of the next train; with it off, through the land SLOT, first in your
  hand order. Its review is review-go's
  `revert:` path (row R08, SPL-8186): the lane that lands it sends you
  `revert: <id>@<box> <40-hex revert sha> revert/<first red sha12> <last green>..<first red>`
  (kind result). Review-go sends `GO <sha>` without an R7 when the branch
  is ONE commit (no merge) on the first red with the tree of the range's
  parent, the first red is still master's head (a later land on master =
  the normal R7), the range touches no `csi-spl-rdb/`, `csi-spl-cnf/` or
  terraform path (any case, either side of a rename) and nothing in
  owner-go scope (spec 206 section 2.19: its files, or a `Needs-owner-go:`
  line in its commit messages); it logs POSTLAND, and the
  post-land R7 is due within 1 h as for a docs-only land. Anything else is
  held (rc 17: not a pure inverse; rc 18 or rc 4: an owner's range) and
  takes the normal R7. The job's first green run deletes the branch from
  origin.
- **`no revert branch: <why>`**: nothing was prepared. The range touches
  `csi-spl-rdb/` (a migration is never reverted, S8), `csi-spl-cnf/` or a
  terraform step. Or it touches a file on the owner-go path list, or the
  range's commit messages or the lane's brief have a `Needs-owner-go:` line
  (spec 206 section 2.19). A valid
  `Owner-go:` line does not change this: that range is the owner's. Or the
  range has commits of two lanes, or of a lane this box cannot name. Fix
  forward with a lane (the row "a red on trunk" above). For an owner-go
  range, ask the owner; reverting it needs the owner's message id like any
  owner-go change.

A fix or revert commit of the job's tree whose CI run has not finished holds
the branch until that run ends. `CI_RED_REVERT=0` in the cron's env stops the
branch, and the notes stay. Both numbers are the spec's proposals (open point
2); the owner's choice is a cnf change.

<a id="ws-doc-b3362d50-2ca0-491d-95d1-b8469477f7bc"></a>
### 3.2 A GO'd lane lands by the train, not by a land turn

Spec 206 F3, row R11 (SPL-8286). With the land train on, a GO no longer
starts a land turn: no READY, no "SLOT is yours", no gap SLOT. After the GO
the lane runs its usual `do_spl_push_master` (branch master); when the
lane's inbox or archive holds `GO <its HEAD sha>` (or it passes `PUSH_GO`),
the push does not rebase, gate or push. It puts that sha in the land queue
(`do_spl_land_queue`, whose checks refuse anything but the lease holder's
GO with its `PASS` row, for an unlanded sha) and its status reads `QUEUED`.
The train (`do_spl_land_train`, on the holder's machine) lands it with the
others under one gate. The lane's `PUSH_CMD=status` then reads the queue:
exit 3 with its place in line while queued, `PUSHED <top>` (`by=land-train
entry <NNNNNN>`, `range=<base>..<top>`, `train=<the train's top>`) once the
train landed it, where `<top>` is this entry's own landed commit, never the
top of the whole train, `REFUSED ... ask for a delta GO`
when the train sent it back. A refused enqueue is `REFUSED` too: a GO'd sha
never pushes itself.

- **The switch:** `LAND_TRAIN=1` for one push, else cnf
  `env.land_train.enqueue` on origin/master (no key = 0, off; only a whole
  number is read). Off, or no GO for HEAD or its patch, or a `review/*`
  branch: the push runs as before.
- **Rebased after the GO:** the seed rebases before every push, so a moved
  master gives the GO'd head a new sha. When HEAD has no GO but has the same
  patch (`git patch-id --verbatim`: a whitespace-only change is another
  patch) as an unlanded GO'd sha of the lane, the push
  queues that GO'd sha and says so. New work after the GO is a new patch: it
  needs a delta GO.
- **Landed:** the train rebases the lane's commits, so the lane's own HEAD
  is never on master. Landed = `PUSHED` in the status and the patch on
  master; `git rebase origin/master` then leaves the lane on master's tip.
- **Sent back** (a red gate, a conflict, an S1 miss): the lane gets a
  `reject` on its GO task, rebases onto origin/master and asks for a delta
  GO; the new GO'd head enqueues again.
- **Status reads the entry's own release:** `PUSHED` only when this
  entry's `refs/land-queue/<NNNNNN>-done` says `why: landed-<top>` and that
  top is on master; a lane with two entries never reads the other one's
  land. `<top>` there is the train's; the status prints the entry's own
  range: the line of the lane's `pushes.log` under that top whose commit is
  the queued sha as rebased (same author, author date and message). When
  `<top>` cannot be confirmed (a failed fetch, a stale `origin/master`, no
  `pushes.log` line yet) the status stays `QUEUED`, exit 3; only another
  `why:` (`sent-back`, `hand`) reads `REFUSED`. A lane of another box reads
  its range from the release's `range:` line (the train cannot write its
  `pushes.log`) and records it there once (SPL-9450). A send-back reaches a
  lane or lander of another box as `<id>@<box>`: the box of its GO, else
  the fleet box of `lease.conf` whose name hashes to the entry's tag.
- **The train runs on a schedule:** the box-crons row `land-train` calls
  `do_spl_land_train` every minute on the dispatch lease holder's box
  (SPL-7813; off: `LAND_TRAIN_CRON=0` in the dispatch `lease.conf`). The
  train and its knobs: `csi-spl-doc/specs/016-spool-testability/land-train.md`.
- **A lane on any box can enqueue; the train is the one gate** (SPL-9450):
  on the holder's machine the enqueue checks (a) the GO in the outbox of a
  dispatch seat there (the holder, `LEASE_MASTER` or `LEASE_FAILOVER`: a GO
  the former holder sent still counts after the seats swap), or, for a
  lander, the `LANDER` row of its review msg, (b) its `PASS` row and that no
  reviewer's newest `VERDICT` row of the sha (`dispatch/verdicts.log`, written
  by `do_spl_review_go`: each FAIL, and each PASS it verified) is a FAIL,
  (d) not on master. Off the holder's machine, with a live lease, it checks the form, the lane and (d)
  only and says `queued, NOT checked`; the pre-push hook lets such an entry
  in the same way. The train re-checks every entry on the holder's machine
  before it rides: no GO, no `PASS` row, another sha or a newer FAIL sends
  the lane back, so a forged entry costs only its place in line. Only a newer
  PASS of the reviewer that sent a FAIL clears it, not another seat's PASS.
  `cannot read line <n> of the review verdicts`: a row was cut short, every
  entry waits; complete or remove that line of `verdicts.log` by hand. An entry
  whose GO was sent while the lease was on another box is sent back too:
  ask the holder for a GO.
- **A killed train sends nothing back** (SPL-9450): the train journals each
  push first; a run killed after its push and before its releases is
  finished by the next pass, which reads the journal's top on master as
  landed, records each range and releases each entry `landed-<top>`. A
  `GAVE-UP` line that names the journal `<state>/landing` means it could not
  be finished; no train is built until it is.
- **One start per GO:** after the train lands it, read `PUSH_CMD=status`
  and rebase onto origin/master; never start the push again on the old
  head. A second start queues the landed patch again and reads `REFUSED ...
  ask for a delta GO` although the work is on master.

<a id="ws-doc-346b1fd5-f336-43e6-8660-83e9ebbc9908"></a>
## 4 The leases and standby

- **The `orch` lease decides the cluster role only.** You are the cluster
  orchestrator while `/var/spool-hub/dispatch/lease.orch` names YOUR id AND
  YOUR box AND is at most 180 s old. You are the orchestrator of your own box
  all the time, with or without it ([SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md)
  section 1.5).
- **Without it you are on standby for the cluster role.** Leave to the holder:
  placement on other boxes and their seats, the network, the infra, the asks
  and spawn requests of the role, and the backstop. Take no post and post
  nothing in the channels; read and stay ready.
- **Without it you still run your own box:** restart, resume and close its
  seats (sections 2.3 and 2.4), and keep it filled to the max of its band:
  - **Through the queue.** Your box's placer places without the lease too, but
    only on your box, and only rows queued from your box whose brief is there,
    after 10 min in line (section 5.1, "A brief on the other box"). So write
    the brief on your box and queue it there.
  - **By hand.** While another box holds the lease, `spawn-window.sh <vendor>
    auto ...` starts the lane on your own box. It does not check the load on
    that path: run `do_spl_box_pick` and count the windows (section 5,
    step 4) first.
  - **What you cannot fill yourself.** Rows queued from another box and the
    idle filler are the holder's. When your box has room and no row of its
    own, or is full or degraded, tell the cluster orchestrator
    (`spool-send.sh --to orchestrator`); it places lanes on your box or moves
    them off. A launch you send to another box is refused there.
- The orch and dispatch roles rank boxes separately
  (`LEASE_PRIORITY_ORCH`, `LEASE_PRIORITY_DISPATCH` in `lease.conf`), so the
  orchestrator and the dispatch holder are often on different boxes. Address
  the holder as `<id>@<box>` from the lease file every time.
- You fail over on two conditions. First, your process is gone or not able
  (a stuck dialog, a usage limit, a login screen). Second, you are **stuck**:
  idle while your oldest unread inbox message is over 10 minutes old. Keep
  the inbox moving.
- A take-over sends the owner one DM; a handback sends none.
- On becoming the holder, the hub hands you ONE blocker listing every open
  ask of the role: work it first.
- Hourly rotation happens at `:05` with `do_spl_orch_rotate`. The new
  session reads its handoff file
  (`/var/spool-hub/dispatch/handoff/<ts>-orch-c-001.md`), which holds the old
  screen, open asks, outbox, unread inbox, lanes and hold notes. Then it runs
  `do_spl_orch_inbox`. Finally it runs the ACK-COMMAND from its seed within
  600 s. It posts nothing about the rotation and picks up what the old
  session left.
- A rotation run by hand from the orch pane itself (a tool call) re-runs
  itself detached, because its QUIESCE Escape would kill it: read the
  outcome in `/var/spool-hub/dispatch/rotate.orch.detached.log` and
  `rotate.log`. A rotation whose run died before SPAWN ends as
  `ABORT STALE` on the next run, with no owner alert (SPL-1837).

- **Shadow feed limitations:** The shadow feed mirrors `c-001`, `c-002`, and `c-003` only. Lane mailboxes, handoff files (`/var/spool-hub/dispatch/handoff/`), and heartbeats are absent. A GO or FIX sent to a lane is visible only as the leader's outbox copy.

- **Open:** Does a rotation ACK with a large unread inbox start the 10-minute stuck clock? Does FYI archive come before the runner restarts?

- **Decision ownership during rotation:** A rotation makes the failover ACTIVE for about two minutes. A decision addressed during that window belongs to the seat that is ACTIVE when the decision is sent.

- **Unsubmitted text:** A rotation can lift unsubmitted prompt-suggestion text out of the old pane. The fresh session must never relay unsubmitted text after the prompt marker as an owner go.

- **Rotation replies:** A lane-rotate state note addressed to bare `c-001` on another box goes to the standby seat, not the orch lease holder. Address it to the lease holder.

- **Orchestrator flap:** An orchestrator flap at hub recovery can misdirect decisions. Verify you are still the active holder before acting on decisions received during a flap.

- **Login expired:** A login-expired watchdog stays in the old box's inbox when the lease moves. The new holder must be told this was the reason.

- **Crossed asks:** An ask that crosses an orchestrator move can arrive as a truncated summary. The new holder must ask for the full file.

- **Lane rotation (operator view):** During lane rotation, `lifetime/brief.md` is temporarily a seed. The `ACK-COMMAND` is not in the new session's first prompt, and the old and new sessions share the worktree while the 600s clock runs.

- **Role rotation (operator view):** The lane-rotation fix does not cover a role rotation. A role rotation is outside the lane fix, and `ACK-COMMAND` is not in the new role seat's first prompt.

<a id="ws-doc-fd478951-7de4-400c-856e-3e3602934d35"></a>
## 5 Spawning and placement

0. Extract the brief BEFORE you archive the inbox. Read the request body
   from `inbox/` or `archive/`. Check it is non-empty with `test -s` and a
   length check on the extracted body. Refuse to spawn if it is empty. On
   2026-10-11 a lane started with an empty task section, because the inbox
   was archived first and the brief generator read nothing.
1. Re-read the ask book and the lane map right before you place: two seats
   on two boxes have placed the same ask (two lanes for one task).
2. If the dispatch holder says "I run it", place no lane. Never STOP then
   RESUME a lane on the strength of a note that crossed yours: sort crossed
   notes by time and ask one question.
3. The vendor: `do_spl_lane_mix` (dispatcher runbook section 6, step 1);
   the data rule (dispatcher runbook section 7) overrides the split.
4. The count: at 40 live agent windows, close a finished lane first.
5. Write the brief in a file and verify it with `test -s`. The brief must
   state the scope, the files it must NOT touch, and how Done is proven (with
   a control for a test). It must state who the lane reports to (the dispatch
   lease holder, on the topic's `dispatch-<topic8>` task). It must include
   "commits as the repo's `Commits:` identity, no AI trailers, never
   force-push". For private customer data, it also says "push nothing to
   csi-spl" and "work under `/var/spool-hub/dispatch/<topic>/work/`".
6. Placement: let the fleet pick (`auto`, `do_spl_box_pick`). Never pin
   `SPAWN_BOX` by habit: a pin on one box once starved CI of its runners.
   Pin a review seat only for a stated reason (a box-local file or test).
   Never pin a routine priority-1 row (the 2-hourly triage) to a cordoned
   box; if its pinned box is cordoned, re-pin it at once.
   `pick=hold` (exit 10): every box is full, queue it and say so. A box out
   of a vendor's quota (read a seat's pane before placing) gets another
   vendor the data rule allows. A lane goes only to a box that has its
   vendor's CLI for the agent user (SPL-1649): each box measures its own
   (`spool_vendor_clis`) and publishes it as `cli=` in its BOX-0 lane-map
   row (`lane-map.sh --json`, `.load[].clis`). Exit 13 = no box with room
   has that CLI, or `SPAWN_BOX` names one without it; nothing was spawned:
   pick another vendor or install the CLI there. agy counts only with its
   login on that box, as codex does (SPL-5078), so a box with no agy login
   reads as having no agy CLI; the placer's hold line says "program or login".
   Every path that would start the lane on the launching box itself checks
   that box too (SPL-5397): the orch lease held on another box, no fleet, a
   named id, a respawn. On 2026-11-10 a placer tick began while one box held the
   lease, the lease moved to another box mid-tick, and agy seat a-494
   started on the first box, which has no agy. The placer holds a row the launcher refuses this
   way: it stays queued, `.place.wait` says "no box to start <vendor> on",
   and the holder gets no blocker.
7. Prove it: the window is listed, the seat is up, it runs as the agent user.
   Read every new pane at +2 min for a login screen, a usage-limit menu, a
   trust prompt or a vendor quota error. A grok or agy seat at quota 0 is
   dead on arrival: if it is, pick another vendor the data rule allows, or
   queue the row until one has room; never do the job yourself (section 1).
   The placer holds agy rows, and keeps a review seat's
   fall-over off, on a box whose agy quota record
   (`dispatch/vendor-probe/agy-quota.tsv`, written at each agy start) reads
   gemini-weekly or gemini-5h 0 with its reset ahead, for as long as that
   reset is ahead, unless the fallback model has room (SPL-7619; before, the
   record counted for 5 min only, and a-202 and a-620 started dead on sat).
   A record with no gemini-weekly or no gemini-5h bucket is no reading, never
   "quota ok": while it is the box's record, a closed agy lane's "Individual
   quota reached ... Resets in" banner still holds to its reset, and the hold
   line says "a closed lane, and the quota probe reads no <bucket> bucket"
   (SPL-8126; before, only a live lane's banner counted, and on 2026-12-15
   a-679 and a-681 stopped on `<box2>` while its record read gemini-weekly only).

**Check load before placement.** Before each spawn, read the target box's
row in `do_spl_box_pick`: its load against its band. The band in the
preferences is the only load limit: fill the box to it, and start nothing new over
its high mark ([SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md)
section 1.5). Tell the dispatcher which lanes are waiting. A starved box
makes local timeouts meaningless as evidence: on 2026-10-11 one box ran at
load 125 on 16 cores with 91% pressure, and a lane saw a fake navigation
timeout. Pin `SPAWN_BOX=<box>`, with the reason in the report, only when the
picker would choose the starved box, or when the owner orders a box.
A queued row's box is its hand pin: the `SPAWN_PLACE` slug
`hand-<box>-<slug>` (or `<box>hand-<slug>`); the queue stores no `SPAWN_BOX`,
so `do_spl_spawn_enqueue` refuses a `SPAWN_BOX` that its slug does not pin
(SPL-9234).

- **Lane map check:** A seat with no recorded files (read-only, not a git repo) makes every `lane-map.sh --check` exit 4. Recording a non-repo path clears this.

- **Spawn HOLD:** A spawn answered HOLD (rc 10, "nothing was spawned") still leaves a remote request behind. Drop the duplicate before it spawns.

<a id="ws-doc-f4986b07-b900-4d3c-809a-8672d4413e59"></a>
### 5.1 Work classes and bands (SPL-1817)

Owner HUM-10, t1 3209f8b8 (binding msg 8cb6cc7d; msg ad816f96: "write this down into the runbook of the orchestrators and the dispatchers"). The rule, its bands and its commands have ONE home: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "spawn queue: work classes and bands". What the orchestrator does with it:

- **Queue with the class.** Every spawn request is queued with its class: `ASK_ID=<id8> SPAWN_CLASS=<ci|refactor|bug|feature> ./run -a do_spl_spawn_enqueue`. The class comes with the request (the dispatcher states it); a request without one goes back to the dispatcher, never guessed. The enqueue refuses an empty class.
- **Let the placer keep the bands.** `do_spl_spawn_place` takes the next row by class, not by age. A lane placed by hand outside the queue carries no class and shows in the report as "no class": place through the queue.
- **One ask, one seat: the hub claim (SPL-7233).** `spawn-window.sh` claims the spawn request at the hub before any seat starts (`do_spl_spawn_claim`, the hub's ack): on the placer, on a hand placement and on the far box's `spawn-remote --serve`. The ask is `SPAWN_ASK_ID` (the placer passes it, a remote request carries it as `ask:`), else the one open ask whose placement slug is the spawn's slug. A second placer is refused with exit 16 and one line naming the first: `REFUSED <slug>: ask <id8> is already being placed by <ID>@<box>`, or `... was already placed: <ID>@<box>` within `SPAWN_CLAIM_RECENT_MIN` (60) of the close (re-seating a seat that died soon after its start: `SPAWN_ASK_CLAIM=0`, which a remote request carries as `claim: 0`, SPL-7619). A seat that closed releases its claim (SPL-7619): an ask placed to a seat retired since (this box's `registry.retired.tsv`) or whose hub lane row is done since starts its re-seat, by slug or by id, with one line `ask <id8> placed <ID>@<box>, which closed since (...)`; a hub that does not answer still refuses. A refusal on the far box is exit 16 on this box too (`spawn-remote` exit 16): the spawn is neither started here instead nor retried. A `hand-<box>-` slug matches the queued row's bare slug and another box's pin. On 2026-12-03 a hand placement on one box and a request served there from another both started a seat (c-483/c-484, c-517/c-518), while the lane map and the queue still showed the ask unplaced. To place by hand, keep the slug of the queued row (or pass `SPAWN_ASK_ID=<id>`): once the seat starts, `spawn-window.sh` closes the ask it claimed from the queue `placed: <ID>@<box>` itself (SPL-9543), so there is nothing to record; run `do_spl_spawn_placed` only when it printed `WARN ask <id8> was not closed placed:` or `the ask claim did not judge`. A claimed ask whose spawn did not start goes back in line. The claim tells placers apart by agent id, and a hand placement by the holder claims as the placer's own id. So the placer reads the ask again right before its own claim (SPL-7908): an ask claimed since its tick read the queue is not placed and the tick ends, one that left the queue is skipped. Not stopped by that: a hand claim made after the placer's claim, under the same id (look for `placing` in `do_spl_spawn_queue` first). A row left acked never holds the queue (SPL-9543, spec 157 section 4.9): each tick the placer closes an acked row whose lane the fleet lane map shows live (`<ID>-<slug>` branch) `placed: <ID>@<box>`, and puts one with no lane back in line after `SPAWN_PLACE_CLAIM_MIN` (10); while the map cannot be read it keeps holding, up to `SPAWN_PLACE_LOCK_MIN` (30). The `one at a time` line names each such row, who acked it and how long ago.
- **A brief on the other box (SPL-3470).** Briefs are written on the box of the dispatcher that queued the row; the placer runs where the orch role is. A placed row whose brief is not on the placer's box and that was queued from another box (the hub row's `writer_box`) stays queued and out of the line, never handed to you: `do_spl_spawn_queue` shows `its brief <slug>.md is not under ... it was queued on <box>`. It is placed from that box: its placer, which does not hold the orch role, places the rows queued from it whose brief is there and that waited `SPAWN_PLACE_HOME_MIN` (10) in line, under its own lock, room, load and vendor checks, as `<its orchestrator>@<that box>` (SPL-7310; `SPAWN_PLACE_HOME=0` turns it off). It acks first, and the hub refuses an ack of a row another holder acked, so a row whose brief is on both boxes is placed once. Or it is placed here once you copy the file into the briefs dir. A row queued from this box with no brief here is still handed to you.
- **A row that waits on another (spec 157 4.2, SPL-5874).** When a row may start only after another lands ("queue B3 after B2 lands"), queue it now with the prerequisite, never in a note: `ASK_ID=<id8> SPAWN_CLASS=<class> SPAWN_PLACE=<vendor>:<slug> SPAWN_AFTER=<issue key | row slug> [SPAWN_AFTER_DELAY=<min>] ./run -a do_spl_spawn_enqueue`. The placer holds it until that key (or that slug's lane issue) is closed by a landed commit on origin/master, then the delay, then places it once; `do_spl_spawn_queue` shows it as `HELD` with the reason while it waits, and as `RELEASED` once its prerequisite has landed and it only waits for room (SPL-6701). An unknown or `diss` key, an unknown slug or no brief here is refused at the enqueue.
- **Record bypasses.** `SPAWN_BYPASS=<owner msg id>` only when the owner explicitly asked for that feature to go first; it is stored on the hub row and in the bypass log, and listed in the report. Never on your own judgement.
- **Watch the share.** `./run -a do_spl_spawn_share` (live lanes by class, verdict per band, bypasses). The placer's "SPAWN SHARE" supply blocker goes to the dispatch holder; when it reaches you, ask the dispatcher for the next rows of that class.
- **Pausing and priority 3 landing (HUM-10, 2026-12-27, SPL-9746).** With enough room for both, nothing is paused; when a queued priority 1 job finds no room on any machine, running work of priority 5, then 4, then 3 is paused (only as much as it needs; priority 1 and 2 are not paused), and a finished and reviewed priority 3 change may go to master while priority 1 or 2 jobs are only waiting in the queue (when a priority 1 or 2 change is also ready, that one goes first). Today the preemption picker still names priority 2, `SPAWN_PREEMPT` defaults to `dry`, and the barrier still holds priority 3 LAND rows (code follows in `c003-prio-pause-rule-code`). Home: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "spawn queue: work classes and bands".
- **The idle filler.** Spare capacity becomes queued rows from open bug and feature issues within the bands: `./run -a do_spl_spawn_fill` (dry run: what it would queue now and why). The rule and its switch: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "idle filler". You install its cron (`DRY_RUN=0 ./run -a do_spl_spawn_fill_install_cron`) and turn it on; it is off until you do.
- **Work groups (SPL-2370).** Rows that run N at a time (an epic "two lanes at a time") are ONE group, not N hand-queued asks: `GROUP_EPIC=<epic> GROUP_WIDTH=<N> GROUP_ROWS=<rows file> ./run -a do_spl_spawn_group_put`, one row a line, `<class> <vendor>:<slug> <issue key>`, briefs in the briefs dir as for any placement. The placer keeps N in flight and feeds the next row when one lands or closes; a single request is the group of one at width 1. The state: `./run -a do_spl_spawn_group_list`; a `WARN <EPIC>.json: state not read: <why>` there is the hub, issue or lane read failing (the file is fine), a `not a work group file` a bad file. The placer hands the hub lists to jq as files, never argv (SPL-2428: the asks list outgrew the 128 KiB argument limit). The design: [spec 135](../../specs/135-work-process/spec.md) section 11.
- **Rounds: small, closed fast, the next number** (owner HUM-10, t1 10f8c08e msg a1474f69: "write this in the instrcutions for the orchestrator as well"). Bug-fix and refactoring rounds run at the perf cadence: 2 rows, at most 3; the round's discussion closes when its rows are served and the next round of that kind opens in the same hour; one number per kind, counting up, after 99 comes 01; bugs are always priority 2. The rule and its commands have one home: [rounds rulebook](rounds-rulebook.md) section 5. When you queue a round's rows, queue only its signed plan's rows (at most 3), and set a bug row's issue to priority 2 (rulebook 5.4).
- **The weekly security round.** Every Friday 05:30 UTC two panel seats are queued (class bug, kind secret) and the round goes on the t1 calendar: `./run -a do_spl_security_round_queue` (dry run: the seats and the event it would add). The rule and its switch: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "weekly security round". You install its cron (`DRY_RUN=0 ./run -a do_spl_security_round_install_cron`) and turn it on; it is off until you do.

<a id="ws-doc-d1f362d7-94e0-472e-b9df-544a36d5b7de"></a>
### 5.2 One agent, one topic (SPL-3937)

Owner HUM-10, t1 #spool-hub-ops topic ca9124fa: msg deb40160 ("a new agent
should work mostly one 1 topic only"), msg 7c9ddf2a (a general rule of the
orchestrators, in this runbook), msg 27b7f2a6 ("it is part of his duties to
make sure that the instantiatoin and spanwing of agents assignes them MOSTLY
to one topic"), msg 0172e83e (a discussion that drifts). The case behind it,
msg a2351104: one seat worked on several topics of one channel at once,
because its brief was per CHANNEL and every post of that channel was routed
to it. The cost: context switches and answers from memory.

Your duty at every spawn, re-seat or instantiation of an agent:

- **One topic per agent, mostly.** The brief names that ONE topic (its task
  id), and the agent concentrates on that discussion.
- **A new topic gets its own lane by default**, even in the same channel.
- **A standing channel seat (answer and route) carries no real work.** Work
  asked in a new topic is handed on and becomes a new lane.
- **"Mostly" is the exception.** A follow-up that is the same work may go to
  the same agent; the brief says so in one line and names the extra topic.

**When a discussion drifts** (msg 0172e83e). A discussion can morph into
another subject without a human opening a new one. Then the AGENT raises it
with you (`spool-send.sh --to orchestrator`, kind note, on its own task): it
restates its initial scope, names the new subject, and proposes a new
discussion (a tangent, [how-to-post.md](../help/how-to-post.md) section 8), a
new agent, or both. It never carries both silently. Your answer:

- **Same work:** reply "same scope" and say what stays in; the agent goes on.
- **New work:** open the tangent (or ask the dispatch holder to) and link it
  back; queue a lane for it as for any spawn (sections 5 and 5.1), its brief
  naming the new topic. Reply to the agent: keep the initial scope, the new
  subject is with `<lane or ask id>`.
- **Unsure:** ask the agent for the one line that separates the two scopes,
  not a merged plan.

TODO: the channel routing and the seat brief of that case are not changed
here; the owner's poll in t1 topic 4bf07c81 decides them.

<a id="ws-doc-cdb62881-a7b9-4564-a4f4-141513143ce5"></a>
## 6 Production operations

| operation | needs |
|---|---|
| prd reads (logs, `do_spl_db_query`, member lists) | nothing more: run them through their actions |
| prd desk or issue writes the dispatcher's harness refused | the dispatcher's file in `/var/spool-hub/dispatch/posts/`; post it, rename it to `<name>.posted` |
| a member or role change | the owner's words for that change, quoted with the msg id |
| `terraform apply`, a GCP project, billing or IAM change, a destructive `gcp-*` action | the owner's explicit go for that one call; terraform only through the tf-runner (`make do-tf-plan`, then `make do-provision`), and only in a lane you place, which carries the go's msg id, re-plans, applies only the plan the owner approved and reports back to you ([SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) section 1.4) |
| an agreed step with a plan | its named action: the owner does not paste commands. Run it yourself, unless it runs terraform: that goes to a lane (the row above) |
| a force-push, a delete or rewrite of master | never by an agent without the owner's approval of that one push, and the owner decides who does it |

**Usage limits and logins.**

- Never pick "usage credits" in a usage-limit menu: it costs money, and it
  is the owner's choice only.
- Test a box's login with a one-shot call as the agent user
  (`claude -p 'reply ok' --model haiku`, or the vendor's equivalent): it
  reads the CURRENT credentials, unlike a running seat, which keeps the old
  token in memory until it restarts.
- Copying a login between boxes is credential work: only on the owner's
  explicit order, by a lane the data rule allows, with a backup, a sha256
  compare (never printing a token), and re-checks of BOTH boxes at +10 and
  +30 min (a shared refresh token can log a box out).

**External access (code-host collaborators, repo settings).**

- Verify the external account by evidence, not by its name: it owns the
  repo it is said to own, it authored that repo's commits, and it shared
  that repo with the owner.
- Use the box's code-host token file for the org, never a personal login.
- An ORG-wide setting (e.g. private-repo forking) is the owner's call even
  when a repo-level request needs it: report the refusal (422) and the
  options, change nothing.

Every GCP call runs as the per-environment service account (repo
`CLAUDE.md`), never the owner account; a missing permission is reported,
never worked around.

- **Destructive action lanes:** An accepted restore lane (or other destructive action) must not re-run the action while it exits. Stop and restore the same seat, then observe a 10-minute cool-down.

- **Workspace doc rename:** The workspace docs API (`do_spl_desk_doctree`) has no history-keeping rename. A brief cannot order a workspace-doc rename through it.

- **CI gate reports:** When reading `do_report_ci_gate` with signatures on, ignore lines that start with PASS even if they contain the word FAIL.

- **S4 Watchdog:** A lane that waits with one bash call longer than 15 minutes is restarted by S4. This drops instructions the old session had. Re-send them if this happens.

- **Open:** Which number should a shadow seat trust for lifetime attachment drops (LAST_RUN only shows the last pass)?

- **Disk headroom notice:** On a disk-headroom notice, stop placing lanes on that box.

- **Stalled boxes:** A stalled box does not show in LAST_RUN as a stall (`copied=` is the last pass). Check `ctime` of paths to detect bursts after a stall.

- **Unseating agents:** No named action unseats one live agent. `do_spl_desk_up_all` seats every live window on the owner desk.

- **Disk sweep (operator view):** A disk sweep (`box-disk-sweep`) freed count is only real if the file count dropped. Ignore rc=0 or DONE if no files were removed.

- **Backing up untracked tests:** Read the copy's result before reporting the backup. A mode 711 file owned by another user needs a different copy (`sudo` and a `cmp` check).

- **Exit gate ACCEPTED:** An `ACCEPTED` line must come from a role seat or the spawner. An editor's line is refused, and a seat on the other box needs its own line from the spawner. Exception (SPL-8241): a read-only `PASS` R7 review lane whose reviewed sha has already landed on `origin/master` (or whose `review/` branch was deleted on `origin` and `Issue:` is `done`, with no newer `REJECT` / `SEND-BACK`) passes `--gate` without waiting for `ACCEPTED`. So does a review seat whose brief has a line that starts with `ACCEPTED IN ADVANCE` (owner order, SPL-8240), once its own `review: <id>[@<box>] <vendor> PASS|FAIL <40-hex sha>` line is in its outbox, sent to another agent, with no newer `REJECT` / `SEND-BACK`; the holder sends such a seat no ACCEPTED. A coding lane still needs one.

- **Pre-push override:** Only the owner can set `SPL_PREPUSH_OVERRIDE`. A permission denied on the hook's log is not a failing test.

<a id="ws-doc-da85c12e-cacf-4bcd-a17b-867a92c9223e"></a>
## 7 Escalation to the owner

- **Decide mundane things yourself, day and night:** queue order, keep or close an issue, how to split work, which vendor, a retry, archiving — decide, do it, and tell the owner what was done and how to change it (no form, no waiting); ask first only for critical decisions (his own sign-in, spending, outside email, cloud setup changes, and calls reserved for him by rule). Home: [fleet-rules-index.md](fleet-rules-index.md) section 2 (`22-ui-forms-for-user-input.md`).
- A question with a recommended answer follows
  `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/22-ui-forms-for-user-input.md`:
  take the recommended option at once and inform the owner in the topic; only
  its named exceptions wait as a blocker with ONE recommended action to
  approve with "go" (keep its permalink and cite it).
- A standing order that already decides it: apply it, report it, ask nothing.
- An agreed spec (panel consensus) goes to build lanes without a go.
  Refactoring rounds need no go either (role spec section 1.2).
- A check that needs an owner-held key is an owner blocker, never "optional".

<a id="ws-doc-7051fbeb-b758-4209-b2ce-4d7412012e54"></a>
## 8 Traps we hit

The dispatcher runbook's section 9 applies in full. In addition:

| trap | what happened | what to do |
|---|---|---|
| a duplicate placement | two orchestrator seats on two boxes placed the same ask; on another day 3 of 4 spawns after a lease takeover duplicated lanes the dispatcher had already placed | re-read the ask book and `lane-map.sh` right before the spawn; a close that exits 3 means it was done elsewhere |
| a brief that leaked | the spec 128 leak started in a brief that copied "a spec in csi-spl" next to "private" | the brief writer is the last check: read the request for that contradiction |
| a close before the verdict | a lane was ordered closed on "landed" while the dispatcher had sent it back | close on `ACCEPTED` only |
| contradictory orders | STOP, then RESUME, then a re-placement, for a check the dispatcher had run itself in one command | one decider; ask one question on crossed notes |
| a commit after the final result | a restarted session told "take no new work" still pushed a second commit after its final result, and that commit held a vacuous assert | diff every commit after a lane's final result before `ACCEPTED` |
| a stale lease file | a seat on a machine whose loop had stopped kept acting on a lease file older than 180 s | the age is part of the rule |
| a frozen seat the watchdog keeps calling OK | a grok turn that stops emitting hooks stays `OK`: the transcript reader looks only under `~/.claude/projects`, and the unfinished-plan lines are vibe's `▶` and `☐` glyphs. An S5 loop whose call timestamp never moves stays on "the hook warned" and never reaches Escape or takeover | the 5-minute check in section 2.4. A `HIT` whose evidence is unchanged for 5 minutes is a hang |
| a lease split that was a handback | after a handback the taking box names the old holder for one LEASE_PERIOD (60 s) until the other box has read it; a seat that read both lease files inside that minute raised a split, and the dispatcher stood by | read the hub row first (`LEASE_CMD=fleet-show ./run -a do_spl_dispatch_lease`); a split older than one LEASE_PERIOD is a real one |
| the placer takes the place you promised | the queue sorts by topic priority, then class, then time, so a row the dispatcher wants first can stand last; a freed seat went to the queue's next row a minute before the hand placement | when the dispatcher sets an order, claim the next free place by hand with `SPAWN_ASK_ID=<ask>`; watch the box's lane count rather than waiting for a poke |
| the load you quote | a 1-minute load was quoted to the dispatcher as the box load while the box pick read the 5-minute one (179 % of the cores) | quote `do_spl_box_pick`'s load5 and lane count, never `uptime`'s first number |
| an id on both boxes | a GO sent to a bare `c-NNN` reached the lane of that id on the other box, which rejected it | when `lane-map.sh` lists one id on two boxes, send to `<id>@<box>` |
| a READY row that conflicts with the SLOT holder | a READY row offered as a gap row shared 22 files with the lander and one of them did not merge | with the land train on (section 3.2) there is no gap SLOT: the train sends a conflicting range back itself. With it off: before a gap SLOT, run `git merge-tree --write-tree <lander head> <row head>`; a conflict waits for the lander, then needs a delta GO on the resolution |

| the split lease (shadow) | A shadow seat reads the lease from the feed's notes, not the spool root. | No age is defined for a lease note; trust the lease file when you can read it. |

| 429 fencing (maxScale >= 2) | Both leases can become none@unreachable in the same minute the hub returns 429, and spec 102 fences both boxes. | The recovery and who may restart prd is an open owner decision (maxScale >= 2). |

<a id="ws-doc-f46e18f9-8de0-48ba-81d0-b777f00f1fb4"></a>
## 9 Gaps for a non-Claude seat

| part | today | a Grok seat |
|---|---|---|
| launchers and `/tmux-close-window` | Claude slash commands | the shell lines in section 2.3 |
| the "able" check of the lease | read the seat's pane footer | the shadow feed has no pane footer, so "able" still cannot be confirmed from the feed alone |
| the stuck check | the heartbeat is written by the grok hooks (`PreToolUse`, `PostToolUse`, `Stop`) | a frozen mid-turn with an empty inbox stays `OK`. The transcript tail reads `~/.claude/projects/*.jsonl` only, and a grok session lives under `~/.grok/sessions`. S8 needs that transcript to have moved in the last 5 minutes, so a freeze is not a hit. Section 2.4 is the check that covers it |
| hourly rotation | restarts the seat's session and waits for its ack | to be confirmed by the shadow run |
| memory files | `~/.claude/projects/*/memory/` | this page, the dispatcher's and the role spec carry what the memory held |

<!-- version: 0.3.0 · updated: 2026-10-13 · hanging-agent check, section 2.4 -->

- **Shadow feed limitations:** The feed has no pane footer, so confirming "able" cannot be done from the feed alone.
