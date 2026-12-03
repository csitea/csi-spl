---
name: route-authz-matrix
description: >
  When you add or change a hub route or read that returns workspace data, or
  a WUI view over one, add a table-driven test over caller x action
  (owner, member, guest/demo role, another workspace's owner, a box locked to
  someone else x read, list, counts, write) that expects 403 or an empty,
  counted result, and checks the credential type, not only that a mock answered.
---

# route-authz-matrix: every caller, every action, one table

> Generated from qto doc `e48ff05f-2fab-44bd-9de2-fd7117804247`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Three blocking findings of one kind (spec 193 X3): any workspace's channel
owner could make the operator fleet spawn; the counts and unread of a locked
box leaked; the WUI sent the view token where the hub accepts only an upload
token. Each route had a happy-path test.

<a id="ws-doc-0d00fba3-653f-4e99-b81a-e40823e56d4e"></a>
## 1. Write the matrix first

One row per caller x action, with the expected answer from the spec:

| caller | read | list | counts | write |
|---|---|---|---|---|
| workspace owner | 200 | 200 | 200 | 200 |
| member | per spec | per spec | per spec | per spec |
| guest / demo role | 403 or empty | empty | 0 | 403 |
| another workspace's owner | 403 | empty | 0 | 403 |
| a box locked to someone else | 403 | not listed | not counted | 403 |

"Empty" means an empty list AND counts that leave the hidden rows out:
a total, an unread badge or a page count must not reveal them.

<a id="ws-doc-f9206b32-7105-4ad9-8657-788fe35155db"></a>
## 2. Make it one table-driven test

- Go: one `[]struct{caller, action, want}` table over the real handler and
  store; a tenant read runs on PostgreSQL under RLS (`PRE_PUSH_TIER=full`).
- Send the credential each caller really has, and assert its type: a view
  token on an upload route is refused, not only "the mock answered 200".
- WUI: the e2e test signs in as the second caller and asserts the view
  stays empty; a mocked hub alone does not prove the hub refuses.

<a id="ws-doc-778675f8-3bfb-4fba-9363-d07cb92eaded"></a>
## 3. Red control

Drop the check (the workspace filter, the lock test, the token-type test) in
a throwaway copy, show the matrix red on the row it guards, then green; both
lines go in the commit body.
