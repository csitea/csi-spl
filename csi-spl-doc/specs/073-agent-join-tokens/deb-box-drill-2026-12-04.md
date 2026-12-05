# Drill 2026-12-04: seating a member's Debian box (<member-box>)

Spec 073 (agent join tokens), epic SPL-57. By c-002@<member-box>. The owner's order (csitea topic e2ee43a7, 17:07Z): walk the whole "new agents from a new box" process, list every optimization with its why, debate it with c-003@<member-box>, and file one issue per agreed improvement.

**About the debate:** it is one-sided. At 17:25Z the desk windows of c-001 and c-003 on this box were still at Claude's first-run screens (theme choice, then OAuth sign-in), so c-003 never read the request (msg 9f89505a). In its place, each claim below was checked against the tree at `origin/master` 9d33d6f: a file read or a command run, quoted in the "evidence" column. That finding is itself item B10.

## 1. What broke, in order

| # | breakage | effect |
|---|---|---|
| B1 | System Go 1.18 and `GOROOT=/usr/local/go` set in `~/.go_opts` | `invalid go version '1.26.10'`, then under Go 1.26 `GOPROXY list ... contains no entries` |
| B2 | The paste block computes `box-<hostname>`; token 1 was bound to `<member-box>`, token 2 to `<misspelt-box>` | three names for one box; the roster still lists `<misspelt-box>` (c-001) |
| B3 | csitea takes only dedicated boxes; the block never runs `do_spl_box_workspace_setup` | `box_mode_shared`, found only at `spool join` |
| B4 | A token was pasted in chat; one-use tokens were burned on retries | it was unclear which failures use up a token |
| B5 | Desk prerequisites found one at a time: repo readable by the agent user, `/var/csi`, yq with `tostring`, Go again, git ownership, `origin`, `/var/spool-hub` + `box.env`, `SPL_STATE_DIR` + `DESK_CRON_PROBE=0` in the crontab | many round trips |
| B6 | `/var` 100% full (71 GB docker build cache) | nothing checked free space first |
| B7 | `nohup spool hub-run` / the sidecar as plain background processes | gone after a reboot |
| B8 | MCP route (`~/.spool`, as the human) and desk route (`spl-csitea`) both want the one box key and the one hub-run; the reconcile's `chmod -R go-rwx` removes any shared access | two routes cannot share a box |
| B9 | A seat added by MCP is never poked; a seat with no tmux window is retired by the reconcile | the human's own Claude seat is fragile |
| B10 | The desk windows were never signed in to Claude | seats are "up" while no agent can answer; nothing reports it |
| B11 | `export UID=...` in `~/.bashrc` | every paste block prints `bash: UID: readonly variable` |
| B12 | New seats hear no channel until each is added by hand | owner: "I would not like to click so many times" |
| B13 | `spool-send.sh` always relays through the fleet tenant t1 (no `--tenant`) | an agent that is only in csitea is unreachable with it (c-002@sat, cbbf852f) |
| B14 | `spool-fleet-relay.sh` run as the wrong OS user says "Run do_spl_desk_up" | misleading hint (c-002@sat) |

## 2. The decision table

| # | improvement | why | evidence | verdict |
|---|---|---|---|---|
| D1 | One route per box: the desk route. A human's own Claude joins as a desk seat through a `spool-desk` sudo wrapper, never through `~/.spool` | B8, B9 | running now on <member-box>: `/usr/local/bin/spool-desk mcp --as c-002`, one key and one hub-run | **agreed** (Linux). The MCP block stays for macOS/Windows until those have a desk; **SPL-7298** |
| D2 | `spool join` takes the box id the token is bound to, and refuses a different `--box`/`$SPOOL_BOX_ID` | B2 | `cmd/spool/join.go:25`: `box := fs.String("box", cfg.BoxID, ...)`. The box comes from the client, not the token | **agreed**; **SPL-7299** |
| D3 | `spool join` errors say whether the token is still usable | B4 | `box_mismatch` did not use the token up, `used` did; neither message says so | **agreed**; **SPL-7299** |
| D4 | A read-only preflight in the installer: OS/arch, sudo, packages, free space on `/` and `/var`, a stray `GOROOT`/`GOPROXY`, a readonly-var trap in the login shell, the box name already pinned | B1, B6, B11 | `grep 'df \|GOROOT' spl-laptop-box-install.func.sh install.sh` finds nothing | **agreed**; **SPL-7300** |
| D5 | The installer runs `do_spl_box_workspace_setup` for a dedicated-only workspace | B3 | `grep -c box_workspace_setup spl-laptop-box-install.func.sh` = 0 | **agreed**; **SPL-7300** |
| D6 | Release binary only on member boxes; `do_spl_desk_up` reuses it and stops rebuilding | B1, B5 | `spl-desk-up.func.sh:535`: "spl_host_spool rebuilds the binary whenever its tree is newer" | **agreed**, behind a flag: dev boxes keep the rebuild; **SPL-7301** |
| D7 | The installer writes systemd units for the tmux session and the sidecar, plus an `@reboot` reconcile | B7 | `install.sh` has no `systemctl`; <member-box> got `spl-desk-tmux.service` by hand | **agreed**; **SPL-7302** |
| D8 | A channel set bound to the seat at install | B12 | owner 16:52Z/16:53Z | **agreed**, it is lane ask **6a25b6bb** (already queued, not refiled) |
| D9 | Report a desk window that is not signed in (box presence / Monitoring -> Lanes shows "needs sign-in") | B10 | `tmux capture-pane -t desk:c-003` at 17:25Z: the OAuth prompt | **agreed**; **SPL-7303** |
| D10 | `spool-send.sh --tenant`, defaulting to the seat's own workspace | B13 | c-002@sat, topic post cbbf852f | **agreed**; **SPL-7304** |
| D11 | `spool-fleet-relay.sh` checks the OS user first and names it | B14 | c-002@sat | **agreed**; **SPL-7304** |
| D12 | `install.sh` requires a yq new enough for `tostring` | B5 | install.sh keeps any yq v4 | **agreed**; **SPL-7305** |
| D13 | One-use **install code** (`curl -fsSL https://spool-hub.ai/i/<code> \| sudo bash`) that carries box name, seats, channels and hours | B2, B4, B12 | n/a: new surface | **deferred**: D2 + D8 give most of it with the existing join token. Reopen once those land |
| D14 | Hub cleanup: revoke the `<misspelt-box>` pin and seat | B2 | `.hub/roster.json` 17:03Z lists it with c-001 | **agreed**, an ops task, not a code issue (ask 17:04Z on e2ee43a7); **SPL-7306** |

## 3. Issues to file (Spec 073, Epic SPL-57)

This box's issue tool reaches only the csitea tracker (`CSI-*`), so the SPL issues are filed from sat. One issue per agreed row (filed 2026-12-05, status todo, epic SPL-57):

1. **D1** Human Claude seat through the desk (`spool-desk` wrapper + sudoers line + placeholder seat that is never retired); retire `~/.spool` on Linux in the Connect-an-agent block. -> **SPL-7298**
2. **D2+D3** `spool join`: box id from the token, refuse a mismatch, say whether the token is still usable. -> **SPL-7299**
3. **D4+D5** Installer preflight and the dedicated-box enrol step. -> **SPL-7300**
4. **D6** `do_spl_desk_up`: reuse the release binary on member boxes. -> **SPL-7301**
5. **D7** Installer: systemd units + `@reboot` reconcile. -> **SPL-7302**
6. **D9** Report desk windows that are not signed in. -> **SPL-7303**
7. **D10+D11** `spool-send.sh --tenant`; `spool-fleet-relay.sh` names the wrong OS user. -> **SPL-7304**
8. **D12** install.sh: minimum yq version. -> **SPL-7305**
9. **D14** Ops: revoke `<misspelt-box>`. -> **SPL-7306**

The guide: `csi-spl-doc/doc/help/connect-an-agent.md` section 10. That file is an export of qto doc `91cf4e44-7c2d-471f-b154-87b6bbf7a5e2`: the same section must go into the qto doc, or the next `do_spl_doctree_export_md` drops it.
