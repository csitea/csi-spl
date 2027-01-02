# Plan: a new work machine, ready within 10 minutes after one order

SPL-10437, epic SPL-2398. A plan: nothing here is built, started or ordered. HUM-10, 2027-01-02 (t1, msg `e0edfbbc`): "I would like to gain the capability to have it for 10 minutes."

**In short.** Today it takes about 1 hour (an estimate), and most of it is installing programs. We install them beforehand into a ready image, renewed every week. One order then starts a machine from that image, brings it up to date, gives it its sign-ins and its first agent: 9 minutes planned, 1 in reserve. It costs about 9 USD a month while nothing runs and about 1.71 USD an hour while it runs. **Recommended: way A, the ready image.**

**The other reading, "a machine for only 10 minutes":** the same order with the end set 10 minutes after the first agent works. With start and removal it exists for about 25 minutes, about 0.71 USD (estimate).

**Words.** *Order*: one command with a price limit and an end time. *Ready*: the first agent on the new machine has answered. *Ordering machine*: the one of our machines where the order is given. *Step 063*: the first temporary machine (SPL-10415; its page: [temp-box.md](temp-box.md)). *Setup*: the Ansible playbook of step 060, which 063 also uses. *Main machine*: the one that renews the Claude login for all.

## 1. Today, from the order to the first agent

Step 063 had not been run when this was written (holder, 2027-01-02), so **every minute here is the estimate of its page**, not a measurement. Its first real run records the times; they then replace this column.

| # | step | minutes | in the 10-minute way |
|---|---|---|---|
| 1 | make the ssh key pair | 1 | beforehand |
| 2 | show the plan of what will be created | 2 | part of the order |
| 3 | create network, service account, budget alert, disks, machine | 5 | only disks and machine; the rest beforehand |
| 4 | setup: packages, programs, repository, container images | 30 | beforehand, in the image |
| 5 | check that no agent or timer runs | 1 | part of the order |
| 6 | join the hub, install the server side | 10 | programs beforehand, the join in the order |
| 7 | the Claude sign-in, by HUM-10 in person | 5 | a sealed copy, no person |
| 8 | fleet file, first lane | 5 | part of the order |
| | **total, with the 5 minutes of the sign-in (row 7), without the wait until the person is there** | **59** | |

Measured, as a hint only: packages, clone, our installer and the Claude program took 27 + 7 + 73 + 23 = 130 seconds in a bare container (n=1, [research 10](../072-rapid-deployability/research/10-box-agent-install.md) 1.1). That is without scanners, container images, browser and cloud tools. A hand reset brought sat back in 1 minute (n=1, [vm-auto-reset.md](vm-auto-reset.md)).

## 2. Target: 10 minutes

| # | step in the order | budget, minutes |
|---|---|---|
| 1 | check: limit, end time, free quota, a new machine name, age of the image | 0.5 |
| 2 | create two disks from the image, and the machine | 2.5 |
| 3 | start, until ssh answers | 1 |
| 4 | fetch the current code; rebuild only what changed since the image | 1.5 |
| 5 | send the sign-ins (section 3) | 1 |
| 6 | join the hub, write the fleet file | 1 |
| 7 | quiet check, start the first agent in its tmux window, it answers | 1.5 |
| | **sum, and reserve** | **9 + 1** |

All are budgets, none is measured. Step 2 is the least certain: a new disk may read slowly while its data still arrives from the image, and I found no number for it in Google's pages.

**Done beforehand, once:** ssh key, network with its way out to the internet, service account, budget alert.

**Done beforehand, every week: the image.** A small machine runs the setup without the sign-in parts, is cleaned, is searched for secrets, is saved as two images (system disk, data disk) and is removed.
- **In it:** Debian, all programs, the repository, the package stores, the container images, our server side switched off.
- **Never in it:** a sign-in, a key, a token, a machine key, a machine name, a history file. One hit in the search = no image is saved.
- **Age:** 14 changes in 30 days touched the programs it holds (master `4ed956c87d`, 2027-01-02: `git log --oneline --since='30 days ago' -- csi-spl-wui/pnpm-lock.yaml csi-spl-api/src/go/spool-hub-api/go.mod csi-spl-iac/src/terraform/060-gcp-vm-satellite csi-spl-iac/src/bash/run/install-lint-tools.func.sh csi-spl-orc/src/bash/features/spool-install/install.sh`). So: renewed weekly, and at once when one of these changes the Go or Node version. The last two are kept. Older than 14 days, the order says so and does not promise 10 minutes.

## 3. Sign-ins and secrets, without a person

Nothing secret is in the image, in git, in terraform state, in the machine's cloud settings or in a log.

1. **The way in.** The ordering machine sends files over ssh, inside Google's own tunnel; the new machine has no public address. Terraform sees only the public half of the ssh key. Files go through the encrypted line as data, never as command words, into files only their user can read. The setup of 060 does this today (role `06_secrets`, its output is hidden).
2. **The name on the hub.** The new machine makes its own key; the private half never leaves it. The ordering machine confirms the public half with the workspace key it already holds, as the [installation guide](../../doc/md/guides/installation-and-configuration-guide.md) 18.3 describes. A name is never used twice.
3. **The first Claude login.** The ordering machine copies its live login the same way. Before that, the new machine is set to "does not renew" (`SPOOL_LOGIN_RENEW=0`), so the renewal token is dropped before the file is written ([auth-replicator.md](../058-multi-machine-fleet/auth-replicator.md), SPL-9559).
4. **Every later login.** A login lasts about 8 hours. The new machine gets the next ones from the Auth Replicator: sealed to its own key, unreadable for the hub. For this it must be on the trusted list, and HUM-10 or an admin decides that (section 8). Waiting for the Replicator already in step 5 would break the budget: it may wait up to 30 minutes on a machine with no login (the same page, 2.5). Hence the copy in point 3.
5. **At the end** its trust and its hub name are withdrawn, and its copies go with its disks. The project keys and the GitHub token stay valid. Better: a token of its own that can be withdrawn (J6).

## 4. One order, a price limit, an end time

`order: limit 50 USD, end 20:00` is the whole input. The machine type is a setting.

- **The limit becomes a time.** Longest run = (limit - one day of kept disks) x 0.9 / price per hour. For 50 USD that is 25 hours. The end is the earlier of the two; the order prints it and the highest cost, and refuses without a limit. The 10 % is for traffic (0.045 USD per GiB through the network's way out, more for data sent to the internet), which no setting can cap.
- **Who keeps it.** Google stops the machine at the end time (`termination_time`, as in step 063). This needs no program on the machine and none of ours to be on. It is at most 30 seconds late. A start after that time fails, so nobody restarts it by mistake.
- **Before the end.** 60 minutes before: no new lanes. 30 and 10 minutes before: each agent is told to push to its own branch. 5 minutes before: a job pushes what is committed.
- **At the end.** The machine stops, and agents still working stop with it. The disks stay for 24 hours (2.42 to 2.58 USD, inside the limit) so that forgotten work can be fetched. Then a job on one of our other machines removes everything and reads back that nothing is left that costs. If that job cannot run, the disks go on costing that much a day, and the budget alert tells.
- **Longer:** a new order with a new limit. A new end time on the same machine needs a stop and a start, so its agents stop for some minutes.
- The budget alert only tells, and hours late. It is not the limit.

## 5. Cost

USD list prices without tax, Finland, read 2027-01-02 from Google's pages for [machines](https://cloud.google.com/products/compute/pricing/general-purpose), [disks and images](https://cloud.google.com/compute/disks-image-pricing) and [NAT](https://cloud.google.com/nat/pricing). A month is 730 hours. Traffic is extra.

| machine | machine | disks, 230 GB | network | **per hour** | per 24 hours |
|---|---|---|---|---|---|
| like step 063: n4-standard-32, 32 vCPU, 128 GB | 1.5979 | 0.1009 | 0.0064 | **1.71** | 40.93 |
| like sat: e2-standard-16, 16 vCPU, 64 GB | 0.5902 | 0.0347 | 0.0064 | **0.63** | 15.15 |

| way A when nothing runs | per month |
|---|---|
| two generations of the image, 40 GB each at 0.055 per GB (a high estimate: container images, Go and package stores are about 10 GB on our third machine, the system and programs come on top) | 4.40 |
| the weekly build, 1 hour on an e2-standard-4 (4 vCPU, 16 GB) at 0.1476 per hour ([Google's machine prices](https://cloud.google.com/products/compute/pricing/general-purpose), Finland, read 2027-01-02) x 730 / 168 hours; the hour is an estimate, the machine's disks for that hour are not counted | 0.64 |
| the address of the network's way out, 0.005 per hour | 3.65 |
| **total** | **8.69** |

## 6. Three ways

| | A. ready image | B. a stopped machine, started on order | C. a second machine that always runs |
|---|---|---|---|
| ready after | 9 to 10 minutes | about 5 | 1 to 2 |
| USD per month when not used | **about 9** | 74 to 78 with the fast disks of step 063; about 25 with basic ones | 1245 like step 063; 461 like sat |
| USD per hour when used | 1.71 | 1.60 more | 0 more |
| what can go wrong | the image is old or its build failed; no free machine in the zone | no free machine in **its** zone, and the disks are tied to it; old programs; sign-ins lie on its disks all the time; only one | money; one more machine to care for every day |
| several at once | yes | no | no |

All minutes are estimates. **Recommended: A.** It is the cheapest, holds no secret while it waits, can try another zone, and each machine is new and the same. B saves about 5 minutes for about 17 to 70 USD more a month. C is right only if a second machine is needed every day.

## 7. What can go wrong with an order

| case | what the order does |
|---|---|
| no free machine of that type | tries the next zone of Finland, then a 16-vCPU machine; at most 3 tries, about 1 minute each. Then it stops, removes what it made and says so. The 10 minutes hold only for the first try. Only a paid reservation would guarantee a machine |
| quota | read in step 1: too little = refused before anything is created. N4 had 200 vCPU in the region on 2027-01-02 (`temp-box.md`), so 6 machines of 32 |
| image older than the code | step 4 fetches the code and runs only the setup parts that changed; 14 days: section 2 |
| one login on two machines at once | normal today: main, sat and others share it. The danger is two machines **renewing** it, and the new one cannot (section 3). They share one usage limit, so more agents reach it sooner |
| the Claude login has ended everywhere | the machine starts, its agents do not. The order says so before it creates anything |
| sat is down | the order is given on another machine. It needs the cloud access, the ssh key, the terraform container and the workspace key. The setup gives sat no access to the cloud project it lives in (role `06_secrets`; not read on sat itself), so with the main machine off, sat probably **cannot** order today: J9 |
| the hub is down | the machine starts, but cannot join. The order stops there and keeps it until the end time |
| a step fails half way | the order ends with the step's name. Ordered again with the same order number, it goes on and makes no second machine |

## 8. The trial, with a stopwatch

- **From:** the moment the order command is started, HUM-10's go already given. **To:** the hub's time on the first message of the first agent, which names the current master commit it has checked out. Each step of section 2 writes its start and end.
- **Three runs** on different days: one with the main machine off, one with an image at least 6 days old, one with the first zone blocked in a setting (only this one may take 12 minutes).
- **Passed:** the two normal runs in 10 minutes or less; no step done by a person; no secret found in the image, state and logs; the machine stopped by itself at its end time; after the removal nothing left that costs; the billed cost of each run within its limit, read two days later.
- **Not passed:** the slowest step is repaired and all three runs are done again.
- **Cost:** three runs of 1 hour, removed at once: about 5 USD (estimate).

## 9. The jobs, about 200 lines each

| job | needs HUM-10's go? |
|---|---|
| J1. Stopwatch: each step of the order writes start and end, one table at the end. First used on the run of step 063 | no |
| J2. The standing part (network, service account, alert, ssh key) as its own terraform step; the order then creates only disks and machine | **yes**: cloud, 3.65 USD a month |
| J3. The setup in image mode: no sign-ins, clean-up, search for secrets. Red test: a planted fake key stops it | no |
| J4. Weekly build of the image, the last two kept, an alert when it fails or is 14 days old | **yes**: cloud, about 5 USD a month |
| J5. The order: limit, end time, quota, zones, going on after a failure. Red test: no limit = refused | no for the code; **yes for each order**, or one standing go up to a limit |
| J6. Sign-ins in one step, the trust, and both withdrawn at the end; its own GitHub token | **yes**: access rights |
| J7. Join, fleet file and first agent without a person; leaving at the end | no |
| J8. The warnings before the end, the last push, the removal after 24 hours | **yes**: a standing go to remove only these machines |
| J9. sat may order too, and only this kind of machine | **yes**: access rights |
| J10. The trial | **yes**: about 5 USD |

Order: J1, J3, J2, J4, J5, J6, J7, J8, J9, J10. J1 to J5 alone already bring the hour down to about 25 minutes (estimate); the sign-in and the join are then still done by hand.

## 10. What HUM-10 decides

1. **Way A, at about 9 USD a month?** Recommended: yes.
2. **How strong?** Recommended: like step 063 (1.71 USD an hour). Like sat it is 0.63.
3. **One standing go for orders up to a limit, so that no order waits for him?** Recommended: yes, 50 USD an order, one machine at a time.
4. **May each ordered machine get the Claude login, and may sat order too** (J6, J9)? Recommended: yes to both; without them a person is needed, or the main machine must be on.
