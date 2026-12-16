# Every topic carries a done deployment issue

Owner HUM-10, t1 feb11733, msg 4e36d1f4: "foreach topic there MUST be at
least 1 deployment issue which MUST be done". Issue SPL-8233, epic SPL-2398,
[spec 206](../../specs/206-delivery-throughput/spec.md). When a deployment
issue counts as done (review PASS, GO, deployed) is SPL-8208's part, not
this page's.

## 1. What a deployment issue is

An issue linked to the topic (one of its discussions) that carries the
label of cnf `env.box.topic_deploy_issue_label` (`deploy`). A topic needs
`env.box.topic_deploy_issue_min_done` (1) of them in status `done`. Both
are in `csi-spl-cnf/csi-spl/all.env.yaml`; the env vars
`TOPIC_DEPLOY_LABEL` and `TOPIC_DEPLOY_MIN_DONE` replace them for one run.

File one on the topic, and close it once dev and prd serve the change:

```bash
cd csi-spl-orc && ENV=prd TENANT_ID=t1 DESK_AGENT=<id> ISSUE_TITLE='Deploy: <the change>' ISSUE_LABELS=deploy ISSUE_DISCUSSIONS=<topic uuid> ISSUE_EPIC=<SPL-n> DRY_RUN=0 ./run -a do_spl_issue_create
```

## 2. The check

```bash
cd csi-spl-orc && ENV=prd TENANT_ID=t1 DESK_AGENT=<id> TOPIC=<topic uuid> DRY_RUN=0 ./run -a do_spl_topic_deploy_issue_check
```

It reads every issue the topic links (`spool issue list --discussion
<topic>`, every status, every assignee) and prints one line,
`<topic> <verdict> <keys>`. Every linked issue without the label is a lane
issue.

| verdict | when | exit |
|---|---|---|
| `ok` | enough deployment issues are done | 0 |
| `pending` | a lane issue is still open (not done, not diss) | 0 |
| `no-lanes` | no lane issue, or every one diss: nothing landed | 0 |
| `MISSING` | the lane issues are closed, one is done, no deployment issue | 3 |
| `NOT-DONE` | the lane issues are closed, one is done, too few deployment issues done | 3 |

A hub read that fails is exit 1. The links are matched again on the box,
so a box `spool` built before `list --discussion` existed (it then reads
the whole list) answers the same.

## 3. The close is refused

`do_spl_topic_archive` runs the check before it archives a topic
(`DRY_RUN=0`). On exit 3 it refuses: exit 3, nothing sent to the hub, one
FATAL line naming the verdict and the command of section 1. That covers
every archive that goes through the action: the dispatch holder's, the
archive suggestion's (A) answer and the night's zombie sweep.

- `TOPIC_DEPLOY_OVERRIDE=<owner msg id>` archives that one topic anyway,
  with a WARN naming the message.
- A read that fails warns and archives: a flaky hub never holds a close.
- An unarchive is never checked.
- The WUI's Archive button does not run the action, so it is not checked.

## 4. Tests

`csi-spl-orc/src/bash/tests/spl-topic-deploy-issue-check.tst.sh`: the
verdicts, the cnf values, the read, the archive guard and two red
controls. The `list --discussion` flag:
`TestParseIssueArgs` in `csi-spl-api/src/go/spool-hub-api/cmd/spool/issue_test.go`.
