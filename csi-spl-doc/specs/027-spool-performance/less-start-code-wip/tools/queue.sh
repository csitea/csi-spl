#!/bin/bash
cd /tmp/claude-1004/s/468006579506/scratchpad/exp
for n in "$@"; do git checkout -q -- csi-spl-wui/src csi-spl-wui/nuxt.config.ts; if [ $n != plain ]; then python3 /tmp/claude-1004/s/468006579506/scratchpad/patch.py $n || { echo "patch $n failed"; continue; }; fi; /tmp/claude-1004/s/468006579506/scratchpad/xbuild.sh x-$n; done
