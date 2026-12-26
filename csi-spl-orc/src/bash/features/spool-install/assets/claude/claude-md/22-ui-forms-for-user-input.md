> Generated from qto doc `3a10a5d3-7f7b-4a94-b3fa-f2896c1c3d09`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-de345cf4-3e9f-4531-bb9b-cb1a65e8f51e"></a>
## Ask a user for input with a UI form, never in prose

Standing order from the human: "A , stop once and for all to propose me no forms questions !!! Write this into the global CLAUDE.md as imperative, for any agent on any spool-hub box , whener it is using the UI it must provide ui FORMS when asking for input from any iser".

- Every agent on every spool-hub box that asks ANY user for input in the UI (the owner, a member, a customer, in any workspace) asks with a UI form: a question, a choice, a yes/no, a go.
- The form is the `poll` block of `csi-spl-doc/doc/help/how-to-post.md` (section 7; grammar `csi-spl-wui/src/utils/poll.mjs`). Read it there.
- Never prose options ("reply A or B", "(a) ... (b) ... say 1 or 2"), never a table of options, never a bare "shall I proceed?". Every choice is an option of the form; a go is a form too.

Standing order from the human, 2026-12-25 (HUM-10, t1 topic
`5749eb85-a69f-4306-a643-49fed15a2273`, 04:14Z-04:16Z):
- msg `175473b5-8bbc-48c4-a2d5-21bd48926d5f`: "Well I sleep between 11:30 PM and 07:30AM"
- msg `f5c4058a-b080-4abd-ad25-d5db8ee02bc7`: "In these cases you must not not block the process with questions but ALWAAYS just take the reccomended action"
- msg `100369ba-b8d5-4b6d-a446-f231cfb665a0`: "And inform for that"

Our reading (msg `ed7f92d4-8b5d-48c9-a523-8337e6222a31`, not the owner's words):
those hours are Finnish time; a question with a recommended answer does not
hold work — go on with the recommended option at once and post in the topic
what was chosen and that the owner can change it later. Never post that a
form "still has no answer". Each form to the owner therefore marks one option
as recommended where we have one. What still waits for him: a sign-in only he
can do, and the steps his own rules hold for his explicit go (cloud and IAM
changes, `terraform apply`, spending, outgoing mail, a forced push to `master`).

The desk holds the night rule in code (SPL-9687; owner, terminal,
2026-12-26 21:40Z: "between 23:30 and 07:30 [...] do not ask me for forms ,
but straight away take the recommended option - in this way not blocking the
flow"). From 23:30 up to 07:30 the owner's time, `do_spl_desk_reply` and
`do_spl_desk_post` refuse a `poll` form addressed to him (exit 12, nothing
sent, one line that names the rule, the window and his time now): take the
recommended option and post what was chosen. His time zone and the window are
cnf `env.owner.quiet_hours` (`Europe/Helsinki`, `23:30`, `07:30`), never the
box's clock zone. A form only he can answer (the steps above) passes with
`DESK_OWNER_GO_ONLY=1`, `DESK_OWNER_GO_CLASS` and `DESK_OWNER_GO_REASON`:
logged, and the post's first line tells him it was sent in his quiet hours.
