## Rebase every 5 minutes until merged

Standing order from the human, 2026-12-25 (HUM-10, t1 91e93445, msg 63f0fb81):
"REBASING MUST HAPPEN EVERY 5 MIN UNTILL THE FEATURE BRANH IS MERGED".

- Every branch with commits not on `master` is rebased onto `origin/master`
  every 5 minutes UNTIL IT IS MERGED, and once more right before every push
  (including the agent's own feature branch).
- This holds while building, waiting, in review, paused and holding for a
  release. No order, `HOLD` or `PAUSE` of a dispatcher or orchestrator lifts it.
- Use a plain `git rebase origin/master` (never `-i`); commit first, never
  `git stash`. The rebase starts no test run and no push; push when ready.
- On a conflict, `git rebase --abort` and report `BLOCKED BY rebase conflict
  with <sha / lane> IN <your topic>, BECAUSE <files>` to your topic and the
  orchestrator (msg 4fd9909e, 2026-12-17 08:55Z).
- If a branch already on `origin` was rebased and must go up again, you may
  force-push your OWN feature branch only as `--force-with-lease=<branch>:<sha>`,
  never `master` and never another agent's branch (msg 1e08fba6; allowed by the
  guard once `c001-prepush-require-rebased` has landed, until then use a new
  branch name). The orchestrator enforces this rule.
