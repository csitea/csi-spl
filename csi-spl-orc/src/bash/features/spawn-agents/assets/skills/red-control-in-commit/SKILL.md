---
name: red-control-in-commit
description: >
  Prove a new or changed test can go red before you push it: plant the bug or
  revert the fix in a throwaway copy, run only the new cases (red), re-apply
  (green, zero skips), and write both lines into the commit body. Use whenever
  a commit adds or changes a test (*.tst.sh, test-*.sh, *_test.go, *.test.*,
  *.spec.*), and before every push of such a commit.
---

# red-control-in-commit

> Generated from qto doc `9dc08f1d-9abb-4409-aa32-f92db4d00541`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

A test that cannot go red proves nothing. Spec 193 T1: 5 of 45 sampled
review findings were tests that checked a mock, controls that stayed green,
or an e2e that ran on after an error.

<a id="ws-doc-0c8c3359-0f63-45ab-93d6-12f6270a127d"></a>
## Steps

1. **Plant the defect in a throwaway copy**, never in your tree: revert the
   fix (`git show origin/master:<file> > <scratch>/<file>`) or plant the bug
   in a copy (a mutant). The new test file stays the new one.
2. **Run only the new or changed cases** against that copy. Record the exit
   code and the failing count. A crash, a syntax error or `0 cases matched`
   is not a red: the case never ran.
3. **Re-apply the fix** and run the same cases. Record passed, failed and
   skipped. Any skip is not green.
4. **Write one pair of lines per changed test file** into the commit body,
   each naming the file (a Go test may be named by its package dir, `store/`):

       Red-control: <test> on <planted defect> -> rc=<n> failed=<n>
       Green: <test> -> rc=0 passed=<n> failed=0 skipped=0

   Add the n of runs in the prose around them when you ran more than one.
5. **Run the gate before the push** and fix every REFUSE it prints:

       cd csi-spl-orc && ./run -a do_spl_red_control_check

   It checks every outgoing commit (`RED_CONTROL_RANGE`, default
   `origin/master..HEAD`). A red with `rc=0` or `failed=0`, a green with a
   skip, `passed=0`, a failure or a count left out, or a file no line names,
   is refused like a missing line.

<a id="ws-doc-2a9515ec-9488-4fdf-991f-ac3454647492"></a>
## Never

- Never plant the defect in the worktree you commit from.
- Never call a control red when the case was skipped or not matched.
- Never let a control that would turn master red run on master: use a
  throwaway branch (rounds rulebook C2).
