# A lander pushes on try 1 when the ack and the push run as different users (SPL-8469)

Measured 2026-12-18, n = 2 (SPL-8435, SPL-8401): on a box where only the
agent user holds the push credential, each lander landed on its 3rd try.

1. The seed said `sudo -u <box user>` for the push; the box user has no push
   credential there.
2. Run as the agent user, the pre-push hook refused: the developer-guide ack
   was in the box user's per-user store, which the agent user cannot read.
3. Try 3 landed.

## 1. The box's git user

`box.env` key `SPOOL_GIT_USER` (write it with
`csi-spl-orc/src/bash/features/spawn-agents/scripts/box-config.sh SPOOL_GIT_USER=<agent user>`)
names the OS user that holds the box's push credential. A seed then names
that user for all git, the developer-guide ack, `do_spl_review_ready`,
`do_spl_push_master` and the ff-merge of the main checkout. The lease show
stays the box user's. Unset, the seed text is as before.

The task seeds of `spawn-claude-task.sh` and `spawn-grok-task.sh` name the
same user (SPL-8515). The value lands in `sudo -u` lines, so `spool_git_user`
(`csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh`) refuses
anything but an OS user name (`^[a-z_][a-z0-9_-]{0,31}$`): the spawn stops
before any side effect, with one stderr line naming the key.

## 2. One ack per seat on a box

`do_dev_guide_ack` by an agent id also writes the line to the box store
`${SPOOL_ROOT:-/var/spool-hub}/dev-guide-ack.tsv` (group `spool-agents`,
override `DEV_GUIDE_ACK_BOX_FILE`), and the pre-push check reads it after
the per-user store. So one ack counts for the seat whichever OS user of the
box pushes. An ack keyed by `$USER` stays per user; an explicit
`DEV_GUIDE_ACK_FILE` alone pins that one store (the tests use it).

Guards: `csi-spl-orc/src/bash/tests/dev-guide-ack.tst.sh` section 8,
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-dev-guide.sh`
(the deb-shaped rows), `.../tests/test-seed-git-user.sh` (the check and the task seeds).
