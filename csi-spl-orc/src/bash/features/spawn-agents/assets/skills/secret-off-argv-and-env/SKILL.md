---
name: secret-off-argv-and-env
description: >
  Before you push a diff that hands a token, key or password to a child
  process, a TUI or a log: keep it off argv (pass it by fd, stdin or a 0600
  file), unset every alias of its variable before exec, mask the whole value
  before wrapping, and prove it with a test that reads the child's
  /proc/<pid>/cmdline and environ.
---

# secret-off-argv-and-env: no secret on argv, in a child's env or in a wrapped log

> Generated from qto doc `1d046e18-9088-41b6-a6a6-81a2e2e135f7`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

`lint-gitleaks` and `lint-trufflehog` find secrets in files, not on argv or in
a child's environment. Three of 45 sampled review findings were exactly that
(spec 193 K1): a bearer token on curl argv, an alias of the token variable
left exported in 18 actions, a masked value whose tail leaked on a hard wrap.

<a id="ws-doc-78631c0d-642c-48ab-9809-7ce02392f73a"></a>
## 1. Never on argv

Every user on the box can read `/proc/<pid>/cmdline`, and `ps` prints it.
Pass the secret by file descriptor, stdin or a 0600 file:

```bash
hdr=$(mktemp) && chmod 600 "$hdr" && printf 'Authorization: Bearer %s\n' "$TOKEN" >"$hdr"
curl -sS -H @"$hdr" "$URL"; rm -f "$hdr"
```

```bash
printf '%s' "$TOKEN" | some-cli login --token-stdin
```

Not `curl -H "Authorization: Bearer $TOKEN"`, not `--password "$PW"`, not a
`tmux send-keys` of the value: each lands on an argv.

<a id="ws-doc-f478f92e-bb50-4ac8-ae13-996823fe459a"></a>
## 2. Unset every alias before exec

A child inherits the whole environment. List every name the value travels
under (the canonical one, its legacy names, a `_FILE` twin, what a wrapper
re-exports) and drop them all, not only the one you read:

```bash
env -u <TOKEN_VAR> -u <TOKEN_VAR_ALIAS> -u <LEGACY_TOKEN_VAR> child-cmd
```

`grep -rn '<TOKEN_VAR>\|<TOKEN_VAR_ALIAS>' <tree>` finds the other sites
that export it; fix them in the same diff.

<a id="ws-doc-6e836cdc-47a5-4e8d-9dc7-9600f764e190"></a>
## 3. Mask the whole value, then wrap

Mask on the full string first, then fold, wrap or truncate it. Masking line
by line after a wrap misses the part of the value that went to the next line.
A test logs a value longer than the wrap width and asserts no 4-character
piece of it is in the output.

<a id="ws-doc-f138fabc-8338-4a91-8b82-ce9b85fcf4f1"></a>
## 4. The test reads /proc

Replace the child with a stub that copies its own `/proc` files, run the
real code path, then grep for the value:

```bash
printf '#!/bin/bash\ncat /proc/$$/cmdline >%q/cmdline; cat /proc/$$/environ >%q/environ\n' "$T" "$T" >"$T/child"
chmod +x "$T/child"
```

```bash
! grep -aqF "$SECRET" "$T/cmdline" "$T/environ" && echo PASS || echo FAIL
```

Red control: put the value back on argv (or leave one alias exported) and
show the same test FAIL, then PASS on the fix; both lines go in the commit
body. Use a made-up value (`<TOKEN>`, `test-not-a-secret-123`), never a real one.
