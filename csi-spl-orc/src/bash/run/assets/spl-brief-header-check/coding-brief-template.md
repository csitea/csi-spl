# Lane brief: <one line: what the lane builds>

Issue: <KEY, e.g. SPL-123, or an Issue-Note: line saying the spawn files it>
Epic: SPL-<n>
Spec: csi-spl-doc/specs/<NNN-slug>
Class: <ci|refactor|bug|feature>
Kind: <simple_coding|complex_coding|tests>
Topic: <the discussion uuid>
Report to: the CURRENT dispatch lease holder, kind result

<!--
The template of a coding brief (spec 208 section 1.2, SPL-9259). Copy it to
/var/spool-hub/dispatch/briefs/<slug>.md and fill every <...>. The header
lines above are checked by do_spl_brief_header_check (spec 193 O3). For the
kinds of cnf env.box.brief_contract.kinds the same check reads the five
contract sections below: each needs a body, as a `## <Field>` section or a
`<Field>: <text>` line. An empty one, TBD, TODO, n/a, a <placeholder> or a
bare "none" counts as missing; write "none (<why>)" when there is truly
nothing. Check a brief before you queue it:
  cd csi-spl-orc && BRIEF_FILE=<brief> ./run -a do_spl_brief_header_check

Does landing this change need the owner's go for a reason its files do not
show? Then add the line `Needs-owner-go: <why>` to the header, at the start of
a line (here it is not, so a copy of this comment holds nothing). It holds the
automatic GO until the brief also has `Owner-go: <his message id>`.
Terraform, access rights and key files are held without it; no other word of
the brief holds a change (spec 206 section 2.19).
-->

## Do
<the task, in a few numbered steps>

## Inputs
<what the code reads: env vars and their defaults, files, cnf keys, hub endpoints, flags>

## Outputs
<what it writes or prints: files, log lines, exit codes, hub rows, messages>

## Edge cases
<each case and what must happen: missing, empty, malformed, a failed read, two runs at once, a dry run>

## Touched modules
<the paths the lane edits, and the paths it must NOT touch>

## Red test
<the test file and its cases: which fail on origin/master and pass on the lane's head>
