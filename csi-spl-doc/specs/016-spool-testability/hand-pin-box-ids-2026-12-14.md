# Hand pin: a box id is matched whole, against the known boxes (SPL-7944)

Part of [spec 016](spec.md). Issue SPL-7944, epic SPL-2402.

## 1. The failure

A dispatcher pins a queued lane to a box by its slug: `hand-<box>-<slug>` or
`<box>hand-<slug>` (SPL-2088). The placer's parser (`spl_spawn_place_slug`,
`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`) read `<box>` as letters
and digits only, `^hand-([a-z0-9]+)-(.+)$`. A box id with dashes was cut at
its first dash: `hand-<a>-<b>-<c>-<slug>` launched with `SPAWN_BOX=<a>`, the
hub refused it as `unpinned_box` (spawn-remote exit 3, 2026-12-14, ask
d53af3bb), and the brief lookup missed `<slug>.md`. The enqueue accepted the
pin, so the error showed only at launch. A box with a dashed id could never be
pinned.

## 2. The rule

- **A pin names a known box, matched whole, longest first.** The known boxes
  are this box (`LEASE_MACHINE`, `SPOOL_DESK_BOX`), the box lists of the fleet
  lease, `<spool root>/dispatch/lease.conf` (`LEASE_PRIORITY`,
  `LEASE_PRIORITY_ORCH`, `LEASE_PRIORITY_DISPATCH`, `LEASE_INTERMITTENT`,
  `LEASE_MACHINE`, `LEASE_DESK_BOX`), and `SPAWN_PLACE_BOXES` (comma or space
  separated, for a box none of those name). Longest first, so a box whose id
  starts with another box's id followed by a dash still wins over that box.
- **The enqueue refuses a pin that names no known box.** `do_spl_spawn_enqueue`
  checks a `SPAWN_PLACE` slug that starts `hand-` or `<box>hand-` (a box id
  may have dashes) (`spl_spawn_place_pin_unknown`). When the local list misses
  it, the BOX lines of `do_spl_box_pick` (the boxes the hub measures) are read
  once more. Still unknown: one FATAL line that names the known boxes, nothing
  queued: `FATAL SPAWN_PLACE=<vendor>:<slug> refused: its hand pin <slug>
  names no known box (known: ...)`.
- **A box only the hub names passes only without a dash.** Every other reader
  of the slug (the placer, the brief lookup, the share list) knows only the
  local list, and its old cut reads a dash-free id whole. A dashed id only
  `do_spl_box_pick` lists is refused at enqueue (`... names box <box>, which
  only do_spl_box_pick lists`): add it to `lease.conf` or `SPAWN_PLACE_BOXES`
  first (R7 W2).
- **No BOX line: the check fails open.** When `do_spl_box_pick` prints no BOX
  line (it is down), the box list cannot be trusted to be whole (a missing
  `lease.conf` leaves only this box): one WARN, `the hand pin <slug> is not
  checked`, and the pin is queued as before SPL-7944 (R7 W1).
- **A row queued before this rule keeps the old cut.** At placement a pin that
  names no known box is read as before (letters and digits up to the first
  dash), so such a row is held or launched as it was; only new pins are
  checked.
- One parser for every reader: `spl_spawn_place_pin_r` (builtins only, the
  per-row loops call it) behind `spl_spawn_place_slug`,
  `spl_spawn_place_brief_r` and `spl_spawn_share_slug_brief`.

- **A hand start keeps the pin too (SPL-10181).** `spawn-window.sh` reads the
  same parser: with no `SPAWN_BOX`, a slug or a brief file name pinned to a
  known box is that `SPAWN_BOX`. A `SPAWN_BOX` that is not the slug's pin, or a
  brief line `Box: <box> ONLY` that names another box than the chosen one, is
  refused with exit 10 and one line naming both boxes; nothing starts and the
  request is not claimed. A pin in the file name alone yields to `SPAWN_BOX`,
  which is how the placer moves a review seat off a full box (SPL-6617).
  Before, a hand start of a pinned row went where the load pick sent it
  (2026-12-30, ask 6eed491f). Test: `spawn-agents/tests/test-spawn-box-pin.sh`.

## 3. The test

`csi-spl-orc/src/bash/tests/spl-spawn-place-hand-pin.tst.sh`, n=28 checks: a
dashed box pins whole in both forms and its brief is found, longest first when
one box id is a prefix of another (`lab`, `lab-deb-box`); the existing pins
(`hand-sat-x`, `sathand-x`, a plain slug) read as before; the enqueue refuses
an unknown box (also `<dashed-box>hand-`), passes a known one and a dash-free
one only the hub names, refuses a dashed one only the hub names; with no BOX
line (an empty list, a missing `lease.conf`, this box alone) it passes the pin
with one WARN. RED on the tree before SPL-7944: 8 checks fail, the enqueue
check missing (`PLACE_PROJ_ROOT=<an orc tree at that sha>` runs the file
against it); RED on the first fix `c1fdad41c`: 5 checks (W1, W2, N1).

`spl-spawn-queue.tst.sh` case 12, end to end through `do_spl_spawn_enqueue`
and `do_spl_spawn_place`: `hand-lab-deb-box-qto-gap` launches with
`SPAWN_BOX=lab-deb-box` and the brief `qto-gap.md`; `hand-nobox-qto-gap` is
refused at enqueue, nothing queued. Its fixtures name the boxes they pin
(`SPAWN_PLACE_BOXES`), since its lease.conf lists none.

Not changed here: the orchestrator runbook (`runbook-orchestrator.md`, a qto
export: it is edited in its qto doc, not in this file).
