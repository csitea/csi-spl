# The delivery-graph container (spec 211 section 3.3): Python 3.10, poetry and
# graphviz, so the delivery_graph module, its tests and the `dot -Tsvg` render
# of delivery_flow.dot run here and nothing is installed on the host.
# Modeled on ../conf-validator/Dockerfile: the same non-root APPUSR:APPGRP with
# the host's UID:GID, the same poetry, the module's .venv in a named volume
# (delivery-graph-venv, docker-compose-tf-infra.yaml), installed at runtime by
# src/bash/scripts/docker-init-delivery-graph.sh. No COPY: compose mounts the tree.
FROM python:3.10-slim-bookworm

# START ::: vars
ARG GID
ARG UID
ARG APPUSR
ARG APPGRP
ARG DOCKER_HOME
ARG APP_PATH
ARG ORC_PROJ_PATH
ARG HOME_ORC_PROJ_PATH
ARG ORG_APP

ENV MODULE='delivery-graph'
ENV ORG_APP=$ORG_APP
ENV PS1='`date "+%F %T"` \u@\h  \w \n\n  '
# STOP  ::: vars

# START ::: OS utils; graphviz gives `dot` (owner, spec 211 section 4 item 3),
# git and procps run the land train of tests/test_land_train_e2e.py
RUN apt-get update && apt-get install -y --no-install-recommends \
  git graphviz make perl procps sudo \
  && rm -rf /var/lib/apt/lists/*
# STOP  ::: OS utils

SHELL ["/bin/bash", "-c"]

# START ::: add-os-user (as ../conf-validator/Dockerfile)
RUN GID="${GID:-1000}" ; if getent group $GID ; then groupmod -g $((GID+3333)) $(getent group $GID | cut -d: -f1); fi

RUN set -x ; \
  UID="${UID:-1000}" ; GID="${GID:-1000}" ; \
  groupadd -g "$GID" "${APPGRP}" && \
  useradd \
  --gid "$GID" \
  --non-unique \
  --shell "/bin/bash" \
  --home-dir "${DOCKER_HOME}" \
  --uid "$UID" \
  --groups "${APPGRP}" "${APPUSR}" && exit 0 ; exit 1

RUN mkdir -p "${DOCKER_HOME}" && chown "${APPUSR}":"${APPGRP}" "${DOCKER_HOME}"
RUN echo "${APPUSR} ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers
RUN echo "export PS1=\"$PS1\"" >> $DOCKER_HOME/.bashrc && \
  chown -R ${APPUSR}:${APPGRP} "${DOCKER_HOME}" && \
  chmod -R 0775 "${DOCKER_HOME}"
ENV PATH="${PATH}:${DOCKER_HOME}/.local/bin/"
# STOP  ::: add-os-user

# The module's .venv is the named volume delivery-graph-venv. A new named
# volume copies owner and mode from the image dir it is mounted on: without
# this dir it is created root:root and the appusr init cannot write it (as
# ../conf-validator/Dockerfile).
RUN mkdir -p "${ORC_PROJ_PATH}/lib/python/delivery-graph/.venv" \
  && chown "$APPUSR":"$APPGRP" "${ORC_PROJ_PATH}/lib/python/delivery-graph/.venv"

USER ${APPUSR}

# START ::: install-poetry (the version of ../conf-validator/Dockerfile)
ENV POETRY_VERSION=2.3.2
RUN pip install --no-cache-dir --user poetry==$POETRY_VERSION
# STOP  ::: install-poetry

WORKDIR ${ORC_PROJ_PATH}/lib/python/delivery-graph
