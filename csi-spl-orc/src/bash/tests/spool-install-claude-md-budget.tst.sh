#!/usr/bin/env bash
# spec 208 section 1.4 (SPL-9260): global CLAUDE.md and memory index line
# budget check; it: csi-spl-orc/src/bash/features/spool-install/tests/test-claude-md-budget.sh.
exec bash "$(cd "$(dirname "$0")" && pwd)/../features/spool-install/tests/test-claude-md-budget.sh"
