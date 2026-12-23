**Evaluator b (c-302, claude): top 3 truly open-source agent orchestration frameworks.** SPL-7356. Read-only lane, nothing edited.

Method: 24 candidates, every number read from the GitHub REST API (`gh api`) on **2026-12-06 ~05:00Z**. The licence was read from the LICENSE file in each repo (plus each sub-package LICENSE on the orchestration path, and any `ee/`/`enterprise/` dirs). "commits 90d" = commits on the default branch since 2026-09-07. "core KB" = bytes of non-test `.py` files in the core package, a rough size measure.

## Top 3

| # | name | repo | licence (LICENSE file, path) | last release | why it is top 3 |
|---|---|---|---|---|---|
| 1 | **LangGraph** | https://github.com/langchain-ai/langgraph | MIT, `LICENSE`. `libs/langgraph/LICENSE`, `libs/checkpoint*/LICENSE`, `libs/prebuilt/LICENSE`, `libs/cli/LICENSE` and `libs/sdk-py/LICENSE` are MIT too. No `ee/` dir. | 1.2.25, 2026-12-01 | Stateful graph orchestration (nodes, edges, checkpoints, human-in-the-loop) is the library's whole purpose. Smallest core of the leaders: 79 files, about 1.0 MB in `libs/langgraph/langgraph/`, so it is easy to study. 295 contributors, 289 commits in 90d. Runs fully self-hosted. Its hosted Platform/Server is a separate product and is not needed. |
| 2 | **CrewAI** | https://github.com/crewAIInc/crewAI | MIT, `LICENSE`. It is the only LICENSE file in the repo. | 1.15.50, 2026-12-04 | Multi-agent orchestration is the core purpose: role-based "crews" plus event-driven "flows". 396 contributors, 508 commits in 90d. Core is 546 files, about 4.6 MB in `lib/crewai/src/crewai/`. It has no LangChain dependency (unchecked this time). `lib/cli/.../enterprise` holds CLI commands for the paid hosted platform, but they are under the same MIT licence and the orchestration core does not need them. |
| 3 | **Microsoft Agent Framework** | https://github.com/microsoft/agent-framework | MIT, `LICENSE`. `python/packages/core/LICENSE` and `python/packages/orchestrations/LICENSE` are MIT. All 46 package LICENSE files carry the MIT name (I only checked the headers of core and orchestrations). | python-1.26.0, 2026-11-13 | AutoGen's official successor (AutoGen's README says so). It has a dedicated `orchestrations` package: sequential, concurrent, group-chat, handoff and magentic patterns. Python and .NET. Core plus orchestrations is about 96 files, ~3.9 MB. 341 contributors, 1161 commits in 90d. Multi-provider and self-hostable. The Azure/Foundry connectors are optional packages. |

Runner-up (4th): **Google ADK**, https://github.com/google/adk-python. Apache-2.0 in `LICENSE`. v2.16.0, 2026-12-03. 680 contributors, 1296 commits in 90d. Multi-agent hierarchies are core, but the core is about twice as large (815 files, ~8.1 MB) and the defaults lean toward Gemini and Vertex. 5th: **AG2**, https://github.com/ag2ai/ag2. Apache-2.0, v1.4.0, 2026-11-29, 547 contributors, 348 commits in 90d.

Anomaly, unchecked: the API reports `stargazers_count=176` for microsoft/agent-framework, which does not fit 341 contributors. I did not rank on stars.

## Dropped and why

- **Dify**: `LICENSE` is a "modified Apache 2.0". It bans multi-tenant use without a commercial licence and bans removing the logo. **Not OSI.**
- **n8n**: `LICENSE.md` is the Sustainable Use License (fair-code), and `.ee.` files are enterprise-only. **Not OSI.**
- **Mastra**: Apache-2.0 outside `ee/`, but `ee/` dirs sit inside the core package (`packages/core/src/agent-builder/ee`, `.../auth/ee`) under the "Mastra Enterprise Edition License", and `packages/connect/LICENSE-ELv2.txt` is Elastic. **Open-core inside the core.**
- **Flowise**: `LICENSE.md` puts `packages/server/src/enterprise` under a Commercial License. The repo is also **archived** (last push 2026-08-13).
- **AutoGen**: the code is MIT (`LICENSE-CODE`; `LICENSE` is CC-BY-4.0 for docs). The repo is **archived**, its README advises against production use and points to MAF. 3 commits in 90d.
- **MetaGPT**: MIT, but **0 commits in 90d** and the last release was v0.8.1 on 2024-04-22.
- **Agno**: Apache-2.0 throughout, and active (657 contributors, 517 commits in 90d). Not top 3 because the core is very large (1236 files, ~23.6 MB). I believe, unchecked, that its AgentOS UI is a hosted control plane.
- **OpenAI Agents SDK**: MIT, active (408 contributors, 521 commits in 90d). Multi-agent works through handoffs. Not top 3 because orchestration is a lighter layer and the defaults are tied to the OpenAI Responses API (unchecked in code).
- **Pydantic AI**: MIT, very active (3568 commits in 90d). It is an agent framework with a graph sub-library, so multi-agent orchestration is not its core purpose.
- **Haystack** (Apache-2.0), **Semantic Kernel** (MIT; being superseded by MAF), **LlamaIndex** (MIT): RAG or SDK frameworks first, orchestration second.
- **smolagents**: Apache-2.0, but focused on single code-agents and quieter (35 commits in 90d, last release 2026-05-29).
- **CAMEL**: Apache-2.0, low activity (22 commits in 90d, last release 2026-03-22).
- **Letta**: Apache-2.0, a stateful-memory agent server, 4 commits in 90d.
- **Swarms**: Apache-2.0 and active (678 commits in 90d), but its last GitHub release is 6.8.1 from 2024-12-27, and its contributor base is unchecked.
- **Strands Agents**: Apache-2.0 (`LICENSE.APACHE`). The repo was renamed to `strands-agents/harness-sdk`, which made it hard to judge. Not ranked.
- **BeeAI**: Apache-2.0, smaller (162 contributors).
- **Langflow**: MIT, but it is a visual builder, not an orchestration core.

Not checked: code quality was not read line by line. Release dates are the GitHub "latest release", not PyPI. Contributor counts include anonymous contributors.
