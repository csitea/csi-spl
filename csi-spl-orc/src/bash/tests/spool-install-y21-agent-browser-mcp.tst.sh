#!/usr/bin/env bash
# spool-install step Y21 (SPL-8554): no agent CLI MCP config drives the owner's browser; the
# feature test gates it: csi-spl-orc/src/bash/features/spool-install/tests/test-y21-agent-browser-mcp.sh.
exec bash "$(cd "$(dirname "$0")" && pwd)/../features/spool-install/tests/test-y21-agent-browser-mcp.sh"
