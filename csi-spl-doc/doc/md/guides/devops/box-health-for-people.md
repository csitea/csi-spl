# How the agents keep the boxes healthy

> Generated from qto doc `83acea76-a20a-437e-8ac4-3712fc58730d`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

For people: the owner, a member, anyone who wants to know what the agents do
to the machines the fleet runs on, and what is left to a person to decide.
It has no commands. The agents follow a separate, technical runbook in this
folder, "Box checks: agent runbook".

<a id="ws-doc-7ac31d0e-5af3-469e-8c40-f60f27cba83b"></a>
## 1 What a box is and why it needs care

The fleet runs on a few machines, called boxes. Each box carries the agents,
their work copies of the code, the test databases and the build caches. A box
that drifts away from how it was set up fails in quiet ways: a disk fills, a
security update waits for weeks, a protection that one box has is missing on
the other.

The agents watch the boxes and report. They do not change the operating
system of a box on their own.

<a id="ws-doc-4d30f596-5a2f-4fd4-8b0d-26c6a8b35f89"></a>
## 2 What we learned from the box review of 2026-12-05

The owner asked for a review of how the boxes are maintained and hardened.
The review (four daily runs, then one full pass over both boxes) changed
nothing on any box and taught us five things:

1. **A setting that lives only on a box is lost.** About fourteen operating
   system settings existed on one box only and were not written down anywhere
   in the code. A fix made by hand on the morning of the review had already
   drifted from the code by the afternoon.
2. **The two boxes were not the same.** One box installed its security
   updates by itself; the other did not, so the same warning came back in
   every run.
3. **Measure before you harden.** One protection (hiding other users'
   processes) could have made the fleet's own clean-up tools blind and let
   them delete live work. It was measured first, and only then approved, with
   conditions.
4. **A root change waits for a person.** Every change to the operating
   system is shown first as a dry run, then made only after the owner says go,
   one file and one box at a time.
5. **Disk that keeps coming back has a writer with no sweep.** The fix is a
   rule that cleans up by itself, not another clean-up by hand.

<a id="ws-doc-4e7231d7-36f2-4386-ad9f-551a8bfece08"></a>
## 3 What is checked, and how often

| check | what it looks at | how often |
|---|---|---|
| the box baseline | every operating system setting the fleet needs beyond a fresh install, compared with the copy kept in the code | once a day |
| the seat check | six protections a box needs before it may host a workspace seat: hidden processes, no process spying, no core dumps of secrets, safe core files, encrypted swap, memory-only runtime files | once a day |
| the reliability round | services that failed, a pending reboot, expiring certificates, the clock, the outside services, the agents' terminal sessions, stray processes, the CI runner, silent scheduled jobs, the box heartbeat | every few minutes to once a day, each on its own schedule |
| the disk guard | how full each disk is, and the sweeps that free it | every few minutes |

The first two run together as one daily job. When everything matches, nobody
hears about it. When something differs, the orchestrator gets one short note
naming each difference; the same note is not sent again until the findings
change, or a week has passed.

<a id="ws-doc-10e4b212-d15f-4a3d-85f7-569510ed7fd8"></a>
## 4 What the agents do, and what they never do

The agents:

- run the checks and read the results;
- write every setting a box needs into the code, so a new box is set up the
  same way and a drift is visible;
- prepare the exact change as a dry run, showing what would be written;
- bring that dry run to the owner and wait.

The agents never:

- change an operating system setting, a mount, a firewall rule or a package
  without the owner's go for that file on that box;
- clean up data another agent may still use;
- put a password, key, user name or machine name into a document or into
  the code.

<a id="ws-doc-b4b7032a-d5f4-4af1-b89a-88702a62340a"></a>
## 5 What the owner decides

- **Which changes go ahead.** A review ends with a short list, each item with
  its reason and its risk; the owner picks.
- **Each root change, per file and per box.** The owner sees the dry run and
  says go; the agent then applies exactly that.
- **When a risky change is measured first.** A change that could break the
  fleet's own tools gets a measuring step and a go / no-go before anything is
  changed.

<a id="ws-doc-22ae7504-23cb-4e2a-b6cd-dc51b1025da6"></a>
## 6 Where things stand

- The box baseline in the code, its apply step and its daily drift check:
  done.
- Security updates, the process-spying block and no core dumps: in the
  baseline, applied per box with the owner's go.
- Hidden processes (/proc hidepid): measured and approved with conditions;
  the lane that adds it to the baseline is in flight. It lands in the box
  baseline, and the daily check then reports any box without it.
- The daily check of the baseline and the seat check: wired into the
  reliability round, so it runs without anyone asking.
