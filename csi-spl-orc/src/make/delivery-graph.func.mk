# The delivery-graph module (spec 211 section 3.4): the LangGraph model of the
# delivery flow in csi-spl-orc/lib/python/delivery-graph, run only inside its
# container (service delivery-graph of docker-compose-tf-infra.yaml), never on
# the host.
#
#   make do-setup-delivery-graph       build and start the container, wait for its installed .venv
#   make do-delivery-graph-test        pytest at 100% branch coverage, ruff, ruff format, mypy;
#                                      the checkpointer tests use a throwaway Postgres
#                                      (src/bash/scripts/delivery-graph-test-pg.sh)
#   make do-delivery-graph-export-dot  rewrite delivery_flow.dot and the generated parts of
#                                      csi-spl-doc/doc/md/AGENTS_WORKFLOW.md, then render the DOT with dot -Tsvg
#
# The ./run wrappers: do_delivery_graph_export (the export) and
# do_delivery_graph_check (the test target, which holds the drift tests).
#
# CON_DELIVERY_GRAPH names the container: a lane that runs its own copy from
# its worktree passes CON_PREFIX=<unique> COMPOSE_PROJECT_NAME=<unique> on the
# make command line, so it never touches the box's shared infra stack.
# do-setup-delivery-graph builds and starts this one service only: it never
# runs `down` and never rebuilds conf-validator, tpl-gen or tf-runner.
CON_DELIVERY_GRAPH ?= $(CON_PREFIX)-delivery-graph
DELIVERY_GRAPH_DIR := $(ORC_PROJ_PATH)/lib/python/delivery-graph
DELIVERY_GRAPH_WAIT_S ?= 600

.PHONY: do-setup-delivery-graph  ## @-> 03.01 build and start the delivery-graph container
do-setup-delivery-graph: do-create-network
	GITHUB_TOKEN="$${GITHUB_TOKEN:-not-used-by-delivery-graph}" \
	  $(DOCKER_COMPOSE_CMD) -f $(DOCKER_COMPOSE_FILE_WUI_INF) up -d --build delivery-graph
	@for i in $$(seq 1 $(DELIVERY_GRAPH_WAIT_S)); do \
	  docker exec $(CON_DELIVERY_GRAPH) test -f $(DELIVERY_GRAPH_DIR)/.venv/.installed 2>/dev/null && { echo "delivery-graph: .venv ready"; exit 0; }; \
	  [ "$$(docker inspect -f '{{.State.Running}}' $(CON_DELIVERY_GRAPH) 2>/dev/null)" = true ] || { echo "delivery-graph: container $(CON_DELIVERY_GRAPH) is not running"; docker logs --tail 30 $(CON_DELIVERY_GRAPH); exit 1; }; \
	  sleep 1; \
	done; echo "delivery-graph: no .venv after $(DELIVERY_GRAPH_WAIT_S) s"; exit 1

.PHONY: do-delivery-graph-test  ## @-> 03.02 delivery-graph: pytest (100% branch coverage), ruff, mypy
do-delivery-graph-test:
	@pg="$(CON_DELIVERY_GRAPH)-test-pg-$$$$"; \
	trap 'bash src/bash/scripts/delivery-graph-test-pg.sh stop "$$pg"' EXIT; \
	dsn="$$(bash src/bash/scripts/delivery-graph-test-pg.sh start "$$pg" $(CON_DELIVERY_GRAPH))" || exit 1; \
	docker exec -e DELIVERY_GRAPH_TEST_DSN="$$dsn" -w $(DELIVERY_GRAPH_DIR) $(CON_DELIVERY_GRAPH) /bin/bash -c 'set -euo pipefail; \
	  poetry run pytest --cov=delivery_graph --cov-branch --cov-report=term-missing --cov-fail-under=100; \
	  poetry run ruff check .; \
	  poetry run ruff format --check .; \
	  poetry run mypy delivery_graph tests'

.PHONY: do-delivery-graph-export-dot  ## @-> 03.03 delivery-graph: write delivery_flow.dot and AGENTS_WORKFLOW.md, render the DOT
do-delivery-graph-export-dot:
	docker exec -w $(DELIVERY_GRAPH_DIR) $(CON_DELIVERY_GRAPH) /bin/bash -c 'set -euo pipefail; \
	  poetry run python -m delivery_graph.export_dot; \
	  poetry run python -m delivery_graph.workflow_md; \
	  dot -Tsvg delivery_graph/delivery_flow.dot -o /dev/null; \
	  echo "delivery-graph: delivery_graph/delivery_flow.dot renders"'
