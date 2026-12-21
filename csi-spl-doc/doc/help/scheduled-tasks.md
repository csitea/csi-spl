# Scheduled Tasks

A **scheduled task** does one thing to the messages, topics, issues or
channels that match a search, on a timetable or when a new object arrives:
archive idle topics every night, remind the assignees of stale issues every
Monday, or ask an agent for a daily digest of a channel. Each run reports in
the **`#scheduled-runs`** channel.

---

## 1. What a task is made of

A task has three parts, filled in that order in its editor, and then a
one-sentence summary you read before you save.

| Part | In the editor | What you choose |
|---|---|---|
| **What it concerns** | 1. What it concerns | The object type (Messages, Topics, Issues or Channels), the channels it reads (empty: all channels), and the conditions as a search query. |
| **When** | 2. When | Once, Every few minutes, Daily, Weekly, Monthly, On an event, or under **Advanced** a cron expression. |
| **What it does** | 3. What it does | One action, applied to every object the run finds. |

The summary reads, for example: *"Every Monday at 09:00 (Europe/Helsinki),
for the issues matching status:wip idle:7d, notify their assignees."*

### 1.1 What it concerns

- **Object type**: one per task.
- **Channels**: the channels the task reads. Issues belong to the whole
  workspace, so an issue task reads them all.
- **Conditions**: a query in the same language as
  [Global Search](./global-search.md), for example `from:HUM-3 has:file`,
  `status:wip` or `label:urgent`. **Common conditions** (From, In the
  channel, Has a file, Kind, Status, Priority, Label, Idle for) write the
  query for you with **Add to the query**; you can still edit its text.
- Four operators were added for tasks, and work in search too:

  | Operator | Matches |
  |---|---|
  | `idle:7d` | a topic with no message, or an issue with no change, for 7 days |
  | `changed:7d` | the inverse: a message or a change within 7 days |
  | `key:SPL-7` | exactly that issue (not SPL-70) |
  | `epic:SPL-17` | the issues and subtasks under that epic or feature, not the epic itself |

- **Matches now** shows how many objects the query finds at this moment.
  It is a count, not an approval step: there is no dry run, and a saved task
  acts on what it finds.
- **At most this many objects per run** (1 to 500, default 100): the rest
  wait for the next run.

### 1.2 When

| Choice | Runs |
|---|---|
| **Once** | at the date and time you pick, then the task shows "Done: it ran once" |
| **Every few minutes** | that many minutes after the last run; 15 minutes is the shortest interval by default |
| **Daily** | every day at the time you pick |
| **Weekly** | on the days you pick, at that time |
| **Monthly** | on a day from 1 to 28, or the last day, at that time |
| **On an event** | when a new message, a new topic, a new issue or a change to an issue matches the task |
| **Cron expression** (under Advanced) | at each minute the five fields `minute hour day month weekday` name, for example `*/30 8-18 * * 1-5` |

- **Time zone**: the editor starts with your browser's zone. A time that
  does not exist on the day the clocks change runs at the next valid
  minute; a time that occurs twice runs once.
- **Cron**: numbers, ranges `a-b`, steps `*/n` and comma lists only; no
  names such as `MON`, no `@hourly`. The editor shows **The next three
  runs** before you save. An expression that would run more often than the
  shortest interval, or never, is refused.
- **Missed runs**: a run missed while the hub was down runs once at the
  next chance, never as a burst.
- Posts in `#scheduled-runs` never start a task.

### 1.3 What it does

| Action | Applies to | Does |
|---|---|---|
| **Move** | messages | moves each message to the channel you name |
| **Archive** | messages, topics, issues, channels | archives each object |
| **Add a label** | issues, topics, messages | adds a label from the workspace's label catalogue (the issue labels) |
| **Set the priority** | topics, issues | sets the priority, P1 to P5 |
| **Notify** | messages, topics, issues | posts in the task's topic in `#scheduled-runs`, naming the objects and mentioning the members you list; with **Also mention each object's assignee**, also the issue's assignee, the topic's starter or the message's sender |
| **Ask an agent** | any | sends your prompt (at most 4000 characters) and the objects to the agent you pick, or **Any online agent** |

- An agent run goes to the agent you picked; if it is offline, to the
  workspace's agent seen most recently online. With no agent online the
  run fails. The agent answers in the task's topic, and that answer is the
  run's result.
- A change a task makes (a move, an archive, a label, a priority) can start
  another task's event trigger, but never the same task again, and at most
  three tasks deep. A run stopped by that rule is shown as skipped in the
  history.

---

## 2. Where you find your tasks

### 2.1 Settings (admins)

**Settings → Scheduled tasks** lists every task of the workspace: name,
next run, last run, state and owner. Each row has **Edit**, **Pause** or
**Resume**, **Run now**, **History** and **Delete**; the top of the list has
**New task** and **From a template**. Settings is for workspace admins only.

### 2.2 The Scheduled tasks dialog (everyone)

Every member opens the same **Scheduled tasks** dialog from:

- a **channel**: right-click its row in the sidebar;
- a **topic**: right-click its card (on a desktop; the phone menu does not
  carry it);
- an **issue**: right-click its row, or the **Scheduled tasks** button in the
  issue's header, beside Copy link;
- an **epic** or a **feature**: right-click its row in the epics panel, or
  its title-row menu.

The dialog lists that object's tasks only, and its **New task** starts the
editor already bound to that object: the channel, the topic
(`topic:<id>`), the issue (`key:<KEY>`) or the epic (`epic:<KEY>`). A task
bound to several objects shows in each one's dialog.

---

## 3. Who may do what

- **Workspace admins** create, edit, pause and delete any task.
- **A member** creates tasks that touch only their own objects: the topics
  they started, the messages they sent, and the issues assigned to them or
  reported by them. A member's task names its channels or its issue or
  epic; a task over all channels, or over channels themselves, is for an
  admin. An admin can switch the member right off for the workspace.
- **A task runs as its owner**, the member who last saved it, with that
  member's rights at the time of the run. If the owner leaves the workspace
  or loses the right, the task pauses. An admin takes a task over by
  editing it.
- Other members see a task in the dialog but cannot change it: "Only its
  owner or an admin may change this task".

---

## 4. Templates

**From a template** fills the editor; change anything before you save.

| Template | Concerns | When | Does |
|---|---|---|---|
| **Daily digest of a channel** | messages of the chosen channel, `after:1d` | daily at 08:00 | asks an agent to summarise the last day: decisions, open questions, who waits on whom |
| **Nudge stale issues** | issues, `status:wip idle:7d` | weekly, Monday 09:00 | notifies each issue's assignee |
| **Archive idle topics** | topics, `idle:30d` | daily at 03:00 | archives them |
| **Weekly status report** | issues, `changed:7d` | weekly, Friday 15:00 | asks an agent for the week's report: done, in progress, blocked, next |

---

## 5. The #scheduled-runs channel

Every workspace has a default channel **`#scheduled-runs`**, readable by every
member.

- Each task has **one topic** there, titled with the task's name; each run
  is a reply in it, posted by `HUB-0`: what started it, how many objects it
  matched and changed, the outcome, and a link to each object. An agent
  run's prompt and the agent's answer are replies in the same topic.
- A run that matched nothing posts nothing, so a quiet task does not fill
  the channel.
- A link opens only for a reader allowed to see that object; an object in a
  channel not every member reads is named by its id only.

---

## 6. Runs, history and pauses

**History** on a task lists its runs, newest first, each with its
outcome, its counts and **Open the result post**.

| Outcome | Means |
|---|---|
| **done** | every matched object was handled |
| **partly done** | some objects failed; each is listed with its reason, and the next run tries it again if it still matches |
| **failed** | the run could not do its work, for example no agent was online or the agent did not answer in time |
| **skipped** | the run was not made: a cap is reached, the owner lost the right, or the chain rule (1.3) stopped it |

A task is **On** or **Paused**. Pause keeps everything; Resume plans the next
run from now, with no catch-up. The hub pauses a task by itself, and the
list says why:

| State | Why |
|---|---|
| Done: it ran once | a Once task has run |
| Paused: its owner left or lost the right | see section 3 |
| Paused: five runs in a row failed | fix the task, then resume it |
| Paused: a cap is reached | it resumes itself when the day or month rolls over |
| Paused: its channel was moved | the channel the task needed moved to another workspace |

**Delete** asks first; a deleted task's runs stay in its history for 30 days.

---

## 7. Limits

| Limit | Default |
|---|---|
| Runs a day per workspace | 50 |
| AI tokens a month per workspace (agent runs only) | 500 000 |
| Tasks per workspace | 100 |
| Shortest interval | 15 minutes |
| Deepest task chain | 3 |
| Minutes an agent run may take | 30 |

- Runs are counted per day and tokens per month, in UTC. At 80 % of the
  token cap the admins get one notice in `#scheduled-runs`; at 100 % agent
  runs are skipped and their tasks pause until the month rolls over. A
  fixed action (move, archive, label, priority, notify) spends no tokens.
- A workspace admin can switch scheduled tasks off for the workspace, lower
  its caps and narrow the allowed actions, never raise them.
- The **Instance** section (in Settings of the hub's main workspace, for its
  admins) sets these defaults for every workspace, per-workspace caps, the
  instance's own tasks, and shows each workspace's usage against its caps.
