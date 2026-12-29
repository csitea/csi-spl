#!/bin/bash
# run one command when load1 < 16, on 4 CPUs, nice 19, one at a time
while (( $(cut -d. -f1 /proc/loadavg) >= 16 )); do sleep 10; done
exec flock /tmp/claude-1004/s/468006579506/scratchpad/heavy.lock nice -n 19 taskset -c 4-7 env GOMAXPROCS=4 RAYON_NUM_THREADS=4 UV_THREADPOOL_SIZE=4 "$@"
