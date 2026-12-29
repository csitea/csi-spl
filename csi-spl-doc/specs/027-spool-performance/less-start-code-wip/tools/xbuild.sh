#!/bin/bash
# usage: build.sh <name> [ENV=..]
name=$1; shift
cd ${DIR:-/tmp/claude-1004/s/468006579506/scratchpad/exp/csi-spl-wui} || exit 1
export PATH=/var/tmp/c-015-node22/bin:/var/tmp/c-015-jq17:$PATH TMPDIR=/tmp/claude-1004/s/468006579506/scratchpad/tmp
export NUXT_PUBLIC_USE_MOCK=1 NUXT_PUBLIC_DEFAULT_LOCALE=en WUI_TEST_PAGES=1 NUXT_PUBLIC_REPO_WEB_URL=https://git.example.org/acme/spool NUXT_PUBLIC_REPO_COMMIT_PATH=/commit/ NUXT_PUBLIC_REPO_CLONE_URL=https://git.example.org/acme/spool NUXT_PUBLIC_REPO_HELP_PATH=/blob/master/csi-spl-doc/doc/help/
export NUXT_PUBLIC_BUILD_COMMIT=7fd169ad94be74f87a5a9596b3a705f83dda32c4
export EVAL_FAST=1
for a in "$@"; do export "$a"; done
s=$(date +%s)
/tmp/claude-1004/s/468006579506/scratchpad/calm.sh corepack pnpm run generate > /tmp/claude-1004/s/468006579506/scratchpad/build-$name.log 2>&1; rc=$?
echo "build $name rc=$rc $(($(date +%s)-s))s"
[ $rc = 0 ] && rm -rf /tmp/claude-1004/s/468006579506/scratchpad/dist/$name && cp -r .output/public /tmp/claude-1004/s/468006579506/scratchpad/dist/$name
exit $rc
