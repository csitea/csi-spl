# Contract: the poke line — what the recipient's pane shows

**Spec**: `../spec.md` FR-002, FR-004 · **Implemented by**:
`csi-spl-orc/src/bash/features/spawn-agents/lib/spool-notify.inc.sh`
(`spool_notify_render`, `spool_notify_poke`) · **Pinned by**:
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-notify.sh`

## 1. Shape

One line, sent to the pane with `send-keys -l` and then `Enter`:

```
: 'SPOOL <TO>: <KIND> from <FROM>[ task <TASK>][ msg <MSG>] :: <EXCERPT> :: run: spool recv --as <TO>'
```

| field | source | note |
|---|---|---|
| `<TO>` | the recipient agent id | also the id whose pane is resolved |
| `<KIND>` | `task` \| `result` \| `note` \| `reject` | `ping` when the caller gives none |
| `<FROM>` | the sender agent id | `?` when unknown. For a WUI human (014) this is the **session's** id, which is what the hub puts in `from` |
| `<TASK>` | `task_id` | omitted when empty |
| `<MSG>` | `msg_id` | omitted when empty |
| `<EXCERPT>` | the body, sanitised and bounded (§2) | `(no body)` when empty |
| the tail | literal | the command that prints the message in full |

The prefix `: 'SPOOL ` is load-bearing twice over: it makes the line inert in a
shell (`:` is the no-op builtin, the rest is one quoted argument), and
`spool-send.sh`'s unsent-text check treats a line already starting with it as a
previous poke rather than as a human's typing.

## 1.1 What a TUI prompt is given: the human's words, verbatim

**Owner rule, 2026-09-22** — "the input should be set on THIS here input where
a human would type this and an enter hit", "so that the communication would be
as a human would be typing into this chat textbox".

So the line above is not what an agent's prompt gets when the sender is a
human. `SPOOL_POKE_STYLE` decides:

| value | a TUI prompt is typed |
|---|---|
| `auto` (default) | the BODY verbatim when `from` is `HUM-*` / `GST-*`; the §1 poke line otherwise |
| `body` | the BODY verbatim, whoever sent it |
| `line` | the §1 poke line, whoever sent it |

Two limits are load-bearing, and each has a test that turns red without it.

**An agent sender keeps the §1 line.** `from` and the `run: spool recv --as
<TO>` tail ARE the inter-agent protocol; a bare body strips both and the
receiving agent cannot answer or find the message. Only a human's message is
the human's words.

**A verbatim body is typed ONLY into a pane whose `alternate_on` is 1.** This
is the whole safety argument for §1's inertness, not a tidy-up. The `: 'SPOOL
…'` line is shell-inert by construction; a raw body is not, and a pane sitting
at a shell prompt would EXECUTE it. A full-screen CLI paints on the alternate
screen buffer — every live agent pane on this box reported 1 and the one bare
shell reported 0 (measured 2026-09-21, recorded in `spool-poke-queue.inc.sh`).
So the verbatim body reaches a TUI input buffer, which parses nothing, and
never a shell. Anything not on the alternate screen falls back to the §1 line.

A verbatim body is one bracketed paste (`tmux paste-buffer -p`). Enter follows
once the start of that body is visible in the pane, capped at about 0.3s, so
Enter cannot land on an empty composer and leave the body sitting as unsent
text. The §1 poke line still uses `send-keys -l` and
`${SPOOL_NOTIFY_ENTER_DELAY:-0.3}`.

**A long body is rung as the §1 line, never pasted** (SPL-4737). Claude Code
2.1.292 shows a paste or a typed burst of over 800 characters as
`[Pasted text #N]` (measured 2026-11-03 in a test pane: 800 shown, 801
folded; characters, not bytes). §3's unsent check cannot tell that
placeholder from a person's draft, so one lost Enter left it in the composer
and every later poke was refused (code 6): a role seat stalled for hours. A
framed prompt longer than `SPOOL_NOTIFY_PASTE_MAX` (default 700) therefore
keeps the §1 line: it stays under the fold, it is exempt from the unsent check
if its Enter is lost, and its `spool recv` tail reads the whole body, which
the paste used to cut at 4000. The poke says so: `poke: <pane> (<TO>) - long
post (<n> chars): the poke line, read in full with spool recv`.

**Every poke is strictly ONE line before typing or pasting** (SPL-7645). Even
when a caller passes a multi-line line directly to `spool_notify_poke` or
`spool_notify_paste` (bypassing `spool_notify_render` / `spool_notify_clean`),
`spool_notify_one_line_var` folds every `\r\n`, `\n` and `\r` to a single space
before `SPOOL_POKE_LINE` is stored, pasted (`paste-buffer -p`) or typed
(`send-keys -l`). A multi-line poke can therefore never reach the CLI composer
and trigger a `[Pasted text #N +k lines]` fold.

The body is still made single-line-safe (§2 steps 1, 2, 4 and a
`SPOOL_NOTIFY_PROMPT_MAX` bound, default 4000). Step 3 — `'` becomes `"` —
is **not** applied: it exists to keep the body inside a single-quoted shell
argument, and a TUI prompt has no shell, so applying it would only mangle
every apostrophe the human typed (`don't` → `don"t`).

`spool_notify_poke` leaves the line it actually chose in `SPOOL_POKE_LINE`, so
a refusal (§3 code 6) queues what would have been typed rather than
re-deriving it.

## 2. Sanitisation and bounds

Applied to the body, and to every interpolated field, in this order:

1. **ESC sequences out** — `ESC[…<letter>` and a bare `ESC` are dropped, so a
   body that carries colour codes cannot repaint the pane.
2. **Control characters out** — every byte below 0x20 except tab/newline/CR,
   plus DEL, is dropped. Tab, newline and CR become a single space, so the line
   cannot submit early (`send-keys -l` would treat a newline as Enter).
3. **`'` becomes `"`** — the only character that could end the quoted argument
   and let the rest of the body reach the shell as code. A double quote inside
   single quotes is an ordinary character.
4. **Whitespace collapsed** — runs of spaces become one; ends trimmed.
5. **Bounded** — the excerpt is cut to `SPOOL_NOTIFY_BODY_MAX` characters
   (default 600), or less when the other fields leave less room, and gains a
   trailing ` …` when it was cut. The whole line stays within
   `SPOOL_NOTIFY_LINE_MAX` (default 780, under the 800-character paste fold
   of §1.1): the excerpt gives way first, so the `run: spool recv` tail is
   never cut.

A body that survives all five unchanged is shown verbatim, which is the common
case for the one- and two-line messages agents actually send.

## 3. Outcomes

`spool_notify_poke` prints one `poke:` line and returns:

| code | meaning | the message |
|---|---|---|
| `0` | typed into the pane | delivered and visible |
| `5` | no live window carries `<TO>`; a role seat id (`[acgmq]-00[1-3]`) with no window rings the seat its leases name for that number only when that seat reads `<TO>`'s inbox (no spool entry of its own, or one dir with `<TO>`); two real dirs are two inboxes, so nothing is rung (SPL-1692, SPL-8642) | delivered; read on the next `spool recv` |
| `6` | REFUSED: the pane holds unsent typed text, stands in a tmux mode that is not left, or took no keystroke (§3.3), or HELD: its poke lock stayed busy (§3.1) | delivered; never clobbered; it waits in the inbox. `spool-notify.sh` (the desk sidecar) and `spool-send.sh` queue the line, and `spool-poke-retry.sh` offers it every 2 s until the box is empty; `spool-send.sh` also logs `refused-<kind>` in `lifetime/input.log` and still exits 6 (SPL-9410) |
| `7` | the pane runs only shells, or sits at a bare shell prompt (the agent has exited) | delivered |

Every one of them means the file was written: the notification is the second
leg, and 002 keeps the file as the record.

A line `spool-send.sh` queued carries its message id in the entry's name. The
retry daemon drops it, unrung, once that message left the inbox (archived,
revoked), was shown by the agent's hook, or was typed by an earlier poke.
`--poke-only`, `SPOOL_POKE=0` and a seat's `.no-poke` queue nothing. A box that
stays busy past `SPOOL_POKE_MAX_AGE` (300 s) loses the ring, never the message:
the file waits in the inbox until the next ring or `spool recv`. Test:
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-send-refused-retry.sh`.

### 3.1 One poke at a time per pane (SPL-7370)

The composer check, the typing and the `Enter` run under one `flock` per tmux
pane id, `<fleet root>/.poke-lock/pane-<id>.lock`, in
`spool_notify_ring_locked`, the one step
every poke path goes through. Without it two pokers ringing one pane at once
(the desk sidecar's post poke and a local `spool-send`) both saw an empty
composer and dribbled their `send-keys -l` characters into it together; the
garbled line sat there as unsent text and every later poke was refused until
the watchdog took over (c-365 2026-12-05, g-223 2026-11-15). A poke that
cannot take the lock within `SPOOL_NOTIFY_LOCK_WAIT` seconds (default 5), or
cannot open it, types nothing: it prints `poke: HELD - …`, returns `6`, and
the message waits in the inbox. The lock lives in a subshell, so no fd of it
reaches a daemon the notifier starts.

The lock root is the box's spool root, from `spool_notify_fleet_root_var`:
`SPOOL_FLEET_ROOT` when set (a desk sidecar runs with its own desk spool as
`SPOOL_ROOT` and the box's root there), else `SPOOL_ROOT`, else
`/var/spool-hub`. So the sidecar and a local `spool-send` take the same lock
file; built from `SPOOL_ROOT` they took two and still interleaved (R7 a-220
W1). The dir and the file are made under `umask 007`: group rwx / rw, others
nothing, so another poker user of the group can open them even on a root
with no default ACL (R7 N1). Test:
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-poke-pane-lock.sh`.

### 3.2 Per-pane last-poke record and watchdog S6 (SPL-7645)

Inside the same per-pane `flock`, `spool_notify_type_line` writes
`<fleet root>/.poke-lock/pane-<key>.last` atomically (mode `660` under
`umask 007`) with `<epoch>\t<to>\t<pane>\t<chars>\t<mode>` (`paste` or `keys`)
whenever a poke actually reaches the pane. A refusal (code `6`) or a busy lock
never overwrites it, so it keeps the timestamp of the poke that typed.

If a CLI still folds our own poke into a placeholder (such as
`[Pasted text #1 +2 lines]`, `[Pasted text #2 +1 line]` or `[Pasted text #9]`)
and leaves it unsent, watchdog S6 (`s6.sh`, reading `$ctx/last_poke` copied by
`spl_wd_gather`) marks it `poke=1` (so `spl_wd_repoke` clears it with `C-c` on
a raw tty and re-pokes) **only** when all of these hold:

1. the composer holds ONLY that single placeholder (no extra words, no second
   line);
2. `last_poke` names this agent id and this pane;
3. its epoch matches when the placeholder first appeared (`since = now -
   input_age`, within `WD_S6_POKE_WINDOW` s before `since`, default `120`, and
   `WD_S6_POKE_SKEW` s after, default `10`);
4. no new turn started after that poke (`heartbeat.turn_since <= last_poke_ts`);
5. no human client was active in that window at or after that poke
   (`now - client_age < last_poke_ts - WD_S6_CLIENT_SLACK`, default `5`).

A human paste with no matching `last_poke`, a stale record, text beside the
placeholder, or human client activity at paste time stays `poke=0` and is never
cleared. By design, "human" means an attached client: a paste typed by a process
(with no attached client active) within the window counts as ours.

### 3.3 A pane that stands in a tmux mode (SPL-10429)

While a pane stands in a tmux mode (the window list `tree-mode`, `copy-mode`,
`client-mode`, `view-mode`, ...) tmux takes the keys itself and the agent gets
none. A pane left in the window list lost every ring for 24 minutes, each one
reported as rung (2027-01-02, one pane). In `copy-mode` with a client attached
the line's `:` opens tmux's goto prompt, and `send-keys` then waited for its
answer for good, under the pane's lock. So, inside the pane's lock and before
anything is typed, `spool_notify_refuse_unsent` reads `#{pane_in_mode}` and
`#{window_active_clients}` in the same tmux call as the screen:

| the pane | the poke |
|---|---|
| in no mode, or a tmux without the field | rings as always |
| in a mode, no client has that window as its current one | `copy-mode -q` leaves the mode (every kind, nested ones too), the pane is read again, then it rings; prints `poke: <pane> stood in <mode> with nobody looking: left it` |
| in a mode, a client looks at the window, or tmux cannot say | code `6`, the mode stays on: `poke: REFUSED - <TO> pane <pane> stands in <mode> and somebody may be looking at it; ...` |
| still in a mode after that | code `6`: `poke: REFUSED - <TO> pane <pane> stands in <mode> and did not leave it; ...` |

A client of the same session that shows another window does not count as
looking. A line tmux refuses to type (the pane closed after the check) is code
`6` too, `... took no keystroke (closed?) ...`: a poke never reports a ring
when nothing was typed. Not covered: a person who opens a mode in the instant
between the check and the `Enter`. Test:
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-poke-pane-mode.sh`.

## 4. What it must never do

- Resolve a target by window **index**. Indices renumber; `spool_pane_of`
  returns a pane id (`%NN`) and checks the window still carries the id.
- Poke a pane with unsent text **on a TUI input line**. `send-keys` appends to
  the input line and the `Enter` then submits whatever the human had
  half-typed. Measured 2026-09-21 on a real pane showing `❯ half typed and never
  sent`: exit 6, the line untouched, the message still delivered.

  A dim suggestion is not typed text. Claude draws an empty composer as
  `❯`, a no-break space, then an `ESC[2m` ghost (`hello from HUM-9` on the
  dev desk, 2026-09-23). The dim run is dropped before the check. The
  no-break space is not input: counting it refused every note until the
  retry dropped the doorbell at 300s. Characters after that gap are still
  unsent text.

  The check gives the same answer in every locale (SPL-9409): it drops the
  no-break space, its kin and the box characters as literal bytes. A sender
  under `LC_ALL=C` (`lane-rebase-tick.sh`) rings an idle pane like any other.

  **The bound, measured rather than assumed.** The detector reads the last line
  carrying a TUI input marker (`❯`, or `> ` at the start of a line). A pane
  sitting at a bare SHELL prompt (`bash-5.2$ …`) has no such line, so
  type-ahead there is NOT detected and the pane IS poked - confirmed on this box
  the same day. That is a bound, not an exposure: a pane whose tty runs only
  shells is skipped as an exited agent (next rule), so the only way to reach it
  is a shell pane with a foreground job, which is not an agent session. Widening
  the detector to arbitrary `$`/`#`/`%` prompts was rejected: a shell pane shows
  command OUTPUT on that line far more often than type-ahead, and a false
  refusal silently drops the terminal leg.
- Poke a pane that has lost its agent (only `bash`/`sh`/`zsh`/`dash`/`login` on
  its tty), or that sits at a bare shell prompt: the tty's foreground process
  group is led by a shell with no script and no `-c`, whatever else is on the
  tty (`spool_tty_at_shell`, SPL-7911: a child an exited CLI left behind made
  the pane read as live). `sudo` and `su` on that tty are NOT that case: the launcher hops
  through them and the CLI runs on its own pty.
- Send more than one line, or a line whose inertness depends on the body.

<!-- version: 1.3.3 · updated: 2026-12-14 · last-edit: 2026-12-14T02:49:49Z -->
