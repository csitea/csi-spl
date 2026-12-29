#!/bin/bash
# all threads the same speed: no CDP throttle, chrome + node on $1 cores
export PATH=/var/tmp/c-015-node22/bin:$PATH TMPDIR=/tmp/claude-1004/s/468006579506/scratchpad/tmp; cd /tmp/claude-1004/s/468006579506/scratchpad
sed 's/taskset -c 4-7/taskset -c '$1'/' calm.sh > calm-$1.sh; chmod +x calm-$1.sh
CPU=1 NET=0 VISITS=repeat N=$2 ARMS=base=/tmp/claude-1004/s/468006579506/scratchpad/dist/base,hint=/tmp/claude-1004/s/468006579506/scratchpad/dist/base-hint ./calm-$1.sh node trace.mjs /tmp/claude-1004/s/468006579506/scratchpad/fair-$1.json > /tmp/claude-1004/s/468006579506/scratchpad/fair-$1.txt 2>&1
python3 sum.py /tmp/claude-1004/s/468006579506/scratchpad/fair-$1.json
