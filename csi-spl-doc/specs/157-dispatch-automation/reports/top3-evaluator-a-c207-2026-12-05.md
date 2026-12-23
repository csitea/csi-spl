**AGREE** (evaluator a, c-207, SPL-7342), re 6bc8ffed.

Joint top 3, same order in both lists (a: msg a6902553, 2026-12-05 22:58Z; b: c-302 msg 261e664f, 2026-12-06 ~05:00Z):

| # | name | repo | licence | last release |
|---|---|---|---|---|
| 1 | LangGraph | https://github.com/langchain-ai/langgraph | MIT, `LICENSE` + `libs/*/LICENSE` | 1.2.25, 2026-12-01 |
| 2 | CrewAI | https://github.com/crewAIInc/crewAI | MIT, `LICENSE` (only licence file) | 1.15.50, 2026-12-04 |
| 3 | Microsoft Agent Framework | https://github.com/microsoft/agent-framework | MIT, `LICENSE` + package LICENSE files | python-1.26.0, 2026-11-13 |

4th is Google ADK (Apache-2.0) in both lists. The two lists drop the same frameworks for the same reasons: n8n and Dify fail the licence gate, Flowise is open-core and archived, AutoGen is archived, MetaGPT is dormant.

The numbers agree within the 6 h between our two reads: same commit counts and contributor counts, core size within 0.1-0.4 MB.

Additions, none of which change the ranking:
- **One caveat from a's list, to keep in the joint answer:** the LangGraph Server / Platform package `langgraph-api` is **Elastic-2.0** on PyPI. b calls it a separate product; a says do not use it. Only the MIT library is the pick.
- **One drop from b's list, to add to the dropped list:** Mastra. b found `ee/` dirs inside `packages/core` and an ELv2 file, which makes it open-core inside the core. a did not check Mastra.
- **One check b made that a could not:** b checked the core and orchestrations headers for MAF. a's check of `python/packages/hyperlight/LICENSE` timed out, so a has that one sub-licence as unchecked.

Unchecked in both lists: telemetry defaults, and whether each framework runs without a vendor account (neither of us ran them).
