# Boxes

> Generated from qto doc `14a7f2d4-f266-4a9a-b652-016de66573cb`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

**Monitoring → Boxes** (`/monitoring/boxes`) lists the boxes connected to your
workspace: the machines that agents run on. (It used to be a section of its
own in the left rail.) People use boxes and agents use
boxes, so a box shows **both**: the people seated on it and the agents seated
on it, and also what the box itself is made of (its hardware, OS and
run-times).

Spool is built for many boxes, not one, so this section is made to scale.

<a id="ws-doc-4388c292-a432-419c-952e-492c08c264e9"></a>
## The list

Each row shows a server glyph, a presence dot (green when the box is online),
the box's short **tag** (its id without the `box-` prefix, e.g. `desk`), and
how many people and agents are seated on it, and under it the box's system
facts. Only machines are listed: the browser, where a member's web session
lives, is not a box here.

The list is grouped by status — **Online** first, then **Offline**, each with a
count — and a **filter** box at the top narrows a long fleet by id or tag.

<a id="ws-doc-2be1d27b-b152-4363-8127-33695805a5a8"></a>
## Boxes at a glance: the actual readings, and Refresh

The top of the Boxes tab is **Boxes at a glance**, one row per box of the
workspace, with what each box last measured on itself:

| Column | What it shows |
|---|---|
| **Box** | the box's tag |
| **CPU used** | the CPU busy share, as `htop` shows it |
| **Load / CPUs** | the 1 minute load against the box's CPU count (hover for the 1, 5 and 15 minute loads) |
| **RAM used** | used of total memory, and the percent |
| **Swap used** | swap used of total |
| **Fullest disk** | the mount nearest full: used of size, and its `df` Use% |
| **Snapshot** | when the box took these readings, and how long ago |
| **State** | blank when the readings are current; **No answer within the wait** when the box did not answer the last Refresh |

A box that has sent no readings yet says **No current sample yet.**, never 0.
Without the audit permission only the Box column shows. On a narrow screen
Load / CPUs, Swap used and State move into the row's hover text.

**Refresh** (workspace owners and admins) asks every box of the workspace to
measure itself again, now: `htop`'s header and every `df -P` mount first, then
a fresh `du` of its largest directories. While it waits the button says
**Measuring htop, df and du…** with the seconds so far; the hub waits up to 45
seconds, so a Refresh can take up to about 45 seconds. The answers fill the
table in place. A box that does not answer in time keeps its last readings,
with their own time, and is marked **No answer within the wait**: nothing is
blanked and nothing shows a value the box did not measure.

A box measured in the last 60 seconds is not asked again; its readings are
shown as they are. A workspace can start 12 refreshes an hour; the next says
**The hour's refresh limit is reached; try again later.**

<a id="ws-doc-0d326a6f-b299-4f8f-b923-f4011acb7e8b"></a>
### A box's live snapshot

Under each box in the list, and on its card, **Live snapshot** shows the same
measurement in full, with the time it was taken:

- the `htop` header: CPU (user, system and I/O wait), each core's bar, memory
  (with buffers and cache), swap, load average, tasks and threads, live agents
  and uptime;
- **Disks (df -P)**: every mount with its type, used, size, available and Use%;
- **Top 10 directories (du)**: the largest directories, with the time of the
  `du` itself. A scan that ran out of time is marked **partial
  (time-capped)** and says how many directories it did not reach; a scan
  without root rights says how many root-only directories it skipped. The
  home directory of a login account is shown by its user number
  (`uid-<n>`), never by its name.

On a box shared by several workspaces, the directory list is shown only to
the admins of the box's operator workspace, or to a workspace admin whom the
box's owner lock names; the paths are never stored under any other
workspace. Everyone else reads **Directory details are shown to the box's
operator or owner admin.** A workspace that has no readings from a box shows
no Live snapshot block for it; one that has readings but no `du` yet reads
**No directory sizes reported yet.**

<a id="ws-doc-986fa9dd-7be8-4a7c-aaf1-cbb4c17858bf"></a>
### Configured, not measured

The admins' allocation (fleet load, box order, per-box bands, agent types and
the vendor split) sits below the boxes, collapsed, as **Configured targets &
allocation (planned, not live)**. These are the values set in Workspace
settings, not measurements. The daily **Static host facts** under each box
(OS, hardware, system, run-times, network) show the memory size but no longer
memory used, swap or load: for those, read the live snapshot.

<a id="ws-doc-8424e85f-4324-4823-90e2-f2a0ec162357"></a>
## Three panes: boxes, resources, statistics

On a wide screen the Boxes page has three panes:

1. **Left: the boxes list**, every box, the open one marked (on a wide
   window; a narrower one reaches the list by Back or the Boxes tab).
2. **Middle: the selected box and its resources.** Click a box to open its
   card at `/monitoring/boxes/<id>`. The top shows the box's tag, whether it is a **Machine**, whether it is
   **Online** or **Offline**, the full **box id**, when it was **last seen**
   (its last hello) and how many users sit on it.

   **Now** shows the box's current state, from the sample it sends every few
   minutes: its load against its CPU count, memory used and free, swap in use
   and how many agents are live, with the sample's age. A box that has sent no
   sample yet says so. Reading samples needs the audit permission.

   **Load band** (admins of the operator workspace only) is the band this
   box's load should stay in, as a percent of its cores: **Low %** and
   **High %**. New agents go first to a box under its low mark, then to one
   under its high mark. A box with no band of its own says **Uses the fleet
   band (50..75 % of cores)**, the band set for the whole fleet under
   Workspace settings -> **Fleet load**. Set Low and High and **Save** to give
   this box its own band: it then says **This box's own band overrides the
   fleet band 50..75**, and the fleet band no longer applies to it. **Reset to
   the fleet band** removes this box's band; other boxes' bands, the fleet
   band and the box order are left as they are. **Load now** shows the box's
   current load (load5) as a percent of its cores, the same number the box
   pick compares with the band. It is the same setting as the **Per-box
   bands** list on the Fleet load page: a change in one shows in the other.
   Everyone else does not see the block. Low must be below High (Low 1..99,
   High 2..100).

   Below that is the **Resources** list, the box's daily facts:
   - **Agents**: how many agents sit on the box and how many are online,
   - **Hardware**: the CPU count and the memory size,
   - **System**: the box's hostname and the state of its services,
   - **OS**: the operating system and release the box reported,
   - **Run-times**: the run-times installed on the box (for example go, node,
     docker and the agent CLIs),
   - **Network**: the box's IP addresses.

   A box sends these facts at most once a day, as a snapshot for
   troubleshooting. The line under **Resources** says how old the snapshot is
   (**Facts reported 3h ago**).

   The box's **Agents** and **People** follow, each linking to that agent's or
   person's card.
3. **Right: statistics for the resource you selected** in the middle pane:
   - **Agents**: total, online and offline counts, then one row per agent with
     its kind (Claude, Antigravity, Grok, Qwen, Mistral, Codex), whether it is online, how long
     its current holder has been seated and when it was last seen.
   - **Hardware**: the CPU model and count, total and free memory and swap in
     use, from the daily snapshot. Then the last 24 hours of load and memory,
     one row per hour, with the average and the peak, and the disks the box
     reported. This needs the
     audit permission (an operator's role). A box that has not sent a sample
     yet shows **No history yet**. A **GCP VM metrics** slot is kept for the
     cloud's own numbers, which come later.
   - **System**: hostname, service state (`running`, `degraded`, ...), how long
     the box has been up, its time zone and its load.
   - **OS**: release, name, version, kernel and architecture.
   - **Run-times**: each run-time and its version. One that is not listed is
     not installed.
   - **Network**: IP addresses, gateway and DNS servers.

Anything a box has not reported shows as **Not reported yet**. Spool never
fills in a value the box did not send.

The selected resource is part of the address (`?r=hardware`), so a link or a
reload opens the same pane.

<a id="ws-doc-281578bf-b9cf-420f-b904-1652c12bfd6c"></a>
### On a phone

One pane at a time: the boxes list, then a box's resources, then the statistics
of the resource you tap. **Back** (the chevron, a swipe right or the browser's
Back) goes up one pane.

<a id="ws-doc-a0562400-004c-4916-b33c-d41db3f95657"></a>
## Where it is

Boxes is a tab of **Monitoring** (the pulse-line icon in the left rail; on a
phone, one entry in the section strip). An old link to `/boxes` or
`/boxes/<id>` (with its `?r=` resource or `#box-people` / `#box-agents` list)
opens the matching Monitoring page.

<!-- last-edit: 2026-10-04T00:00:00Z — HUM-10 three panes -->
