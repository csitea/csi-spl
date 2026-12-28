# Contract: CLI verb ↔ MCP tool (012)

Binding source: `../../../doc/md/SPEC-spool-box-api.md` §3-§4. Field-level
detail of each verb stays in `../../002-box-agent-messaging/contracts/cli.md`
and `mcp-tools.md`; this table is the 1:1 check, not a restatement.

## 1. Mapping

| CLI | MCP tool | MCP input (JSON) | Result (JSON) |
|---|---|---|---|
| `spool put-file <path>` | `spool_put_file` | `path` | `file_id`, `sha256`, `bytes`, `name` (+ `kind`) |
| `spool send --from --to [--task] --kind --body [--file-id …] [--to-box]` | `spool_send` | `from`, `to`, `task_id`, `kind`, `body`, `file_ids`, `to_box` | `msg_id`, `task_id`, `ts` (+ `delivery`) |
| `spool recv --as [--ack]` | `spool_recv` | `as`, `ack` | array of messages. Readers accept `v:1` and `v:2` (020 FR-001). The MCP description string still says `v:1` |
| `spool get-file <file_id> <dest>` | `spool_get_file` | `file_id`, `dest` | `path`, `bytes`, `sha256` (+ `file_id`) |
| `spool tail [--task] [--json]` | `spool_tail` | `task_id`, `json` | human lines, or NDJSON of the stored object (`v:1` or `v:2`) |
| `spool view list` | `spool_view` | `op`=`list` | `views`: this box's saved searches (spec 209, [views-v1](../../209-wui-views-section/contracts/views-v1.md) section 2) |
| `spool view save --name --q [--sort] [--types]` | `spool_view` | `op`=`save`, `name`, `q`, `sort`, `types` | `view` |
| `spool view run <name\|id>` | `spool_view` | `op`=`run`, `view` | the answer of `GET /v1/view/search` for the saved line, as it is |
| `spool view rm <name\|id>` | `spool_view` | `op`=`delete`, `view` | `deleted`: the `view_id` |

`spool view` is hub mode only and speaks with the box's own token: every agent
of a box shares its views, and a person's view is `not_found`. A name matches
as the hub compares names (case and accents folded). `run` searches as this
box (SPL-9573): it finds only the messages, topics and files the box may
already read, and every other section is empty with the notice
`agent_section_closed` ([search-v1](../../003-spool-message-bus/contracts/search-v1.md)
section 1.1).

`(+ …)` marks additive fields (003 OQ-01): allowed, never renamed.
`--to-box` / `to_box` are hub-mode only.

CLI-only by design: `send --file-ref|--dir-blob|--dir-ref|--put-file`,
`put-dir`, `get-dir`, `keygen`, `pin` and the hub/operator verbs. The narrative
names five tools. The additions are `spool_issue` (hub mode, == `spool issue
<op> --as`, specs/039 issues-v1 §6, 2026-09-26) and `spool_flow` (hub mode,
== `spool flow --as --json`, spec 130 section 5, 2026-10-11), then
`spool_read_link`, `spool_reply`, `spool_note_add`, `spool_topic_pdf` and
`spool_view` (spec 209 section 8, 2026-12-25). The canonical-names check lists
all twelve, and a thirteenth would break it.

## 2. Exit codes

| code | CLI | MCP |
|---|---|---|
| 0 | ok | result |
| 78 | verify/refuse: hash mismatch, unpinned box, bad signature | tool error, text ends `(exit 78)` |
| 1 | anything else | tool error, text ends `(exit 1)` |

## 3. What pins this

| Row | Test |
|---|---|
| every row of §1 but `spool view`, identical files and text | `TestSC004MCPEqualsCLI` (`internal/mcp/mcp_test.go`) |
| exactly the twelve tool names | `TestToolNamesAreCanonical` |
| 78 on the CLI and as a tool error | `TestSC004MCPEqualsCLI` (corrupted blob) |
| `spool view` through a real hub, a person's view `not_found`, `run` behind the session door | `cmd/spool/view_test.go`; the tool: `TestViewTool` |
| partial recv output + error | `TestRecvMalformedIsToolError` |

<!-- version: 0.8.1 · updated: 2026-12-28 · last-edit: 2026-12-28T02:44:04Z -->
