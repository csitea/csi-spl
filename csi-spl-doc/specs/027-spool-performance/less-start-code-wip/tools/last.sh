#!/bin/bash
# fair mode: every thread at the same speed on 2 cores
export PATH=/var/tmp/c-015-node22/bin:$PATH TMPDIR=/tmp/claude-1004/s/468006579506/scratchpad/tmp; cd /tmp/claude-1004/s/468006579506/scratchpad
A=plain=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-plain,n471=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-nuxt471,cmap=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-cmapfix,rare=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-rare,group=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-group
for i in 1 2 3; do CPU=1 NET=0 VISITS=repeat N=2 ARMS=$A ./calm-4,5.sh node trace.mjs /tmp/claude-1004/s/468006579506/scratchpad/u$i.json >/tmp/claude-1004/s/468006579506/scratchpad/u$i.txt 2>&1; CPU=1 VISITS=first N=2 ARMS=$A ./calm-4,5.sh node trace.mjs /tmp/claude-1004/s/468006579506/scratchpad/v$i.json >/tmp/claude-1004/s/468006579506/scratchpad/v$i.txt 2>&1; done
python3 sum.py u1.json u2.json u3.json; python3 sum.py v1.json v2.json v3.json
