#!/bin/bash
export PATH=/var/tmp/c-015-node22/bin:$PATH; cd /tmp/claude-1004/s/468006579506/scratchpad
NETLOG=1 VISITS=first N=1 ARMS=group=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-group ./tr.sh /tmp/claude-1004/s/468006579506/scratchpad/netg.json > /tmp/claude-1004/s/468006579506/scratchpad/netg.txt 2>&1
LOG=netg.json node variants.mjs x-group
A=base=/tmp/claude-1004/s/468006579506/scratchpad/dist/base,group=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-group,early=/tmp/claude-1004/s/468006579506/scratchpad/dist/base-early,groupearly=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-group-early
export TMPDIR=/tmp/claude-1004/s/468006579506/scratchpad/tmp
for i in 1 2 3; do CPU=1 VISITS=first N=3 ARMS=$A ./calm-4,5.sh node trace.mjs /tmp/claude-1004/s/468006579506/scratchpad/w$i.json >/tmp/claude-1004/s/468006579506/scratchpad/w.txt 2>&1; done
python3 sum.py w1.json w2.json w3.json
