#!/bin/bash
cd /tmp/claude-1004/s/468006579506/scratchpad; A=plain=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-plain,group=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-group,late=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-late,lazyhyd=/tmp/claude-1004/s/468006579506/scratchpad/dist/x-lazyhyd
for i in 1 2 3; do VISITS=repeat N=2 ARMS=$A ./tr.sh /tmp/claude-1004/s/468006579506/scratchpad/k$i.json > /tmp/claude-1004/s/468006579506/scratchpad/k$i.txt 2>&1; VISITS=first N=2 ARMS=$A ./tr.sh /tmp/claude-1004/s/468006579506/scratchpad/l$i.json > /tmp/claude-1004/s/468006579506/scratchpad/l$i.txt 2>&1; done
python3 sum.py k1.json k2.json k3.json; python3 sum.py l1.json l2.json l3.json
