#!/bin/bash
# append the machine-made tables to the raw numbers file
S=/tmp/claude-1004/s/468006579506/scratchpad; D=/var/spool-hub/dispatch/spl-9955; cd $S
[ -f raw-head.md ] || cp raw-numbers.md raw-head.md
{ cat raw-head.md; echo; echo "## Later rounds, straight from tools/sum.py (median [min..max])"
echo; echo "Fair mode, /channel/alerts, repeat then first visit (u, v); direct comparison of preload and one frame file (w)"; echo '```'; python3 sum.py u[123].json; python3 sum.py v[123].json; echo; python3 sum.py w[123].json; echo; echo "all p+q rounds, n=12"; python3 sum.py q[123].json; python3 sum.py p[123].json; echo '```'
echo; echo "4x mode, start page / (m first, n repeat)"; echo '```'; python3 sum.py m[123].json; python3 sum.py n[123].json; echo '```'
cat <<'X'

## One frame file and releases
Today two files hold the names of the others and change with nearly every release: 93 KB + 39 KB = 132 KB gzip.
With one frame file they are 91 KB + 128 KB = 219 KB. Computed from one build each, not from real releases.
The frame file holds 201 of our source files. In the last 7 days 32 of 155 commits under csi-spl-wui/src and i18n touched one of them.
In the 6 CI steps above, 2 touched one. With stable file names only those would re-download the frame file ; built once: with the frame file and stable names, a small settings edit changed 2 of 859 files, 3 KB gzip.
X
} > $D/raw-numbers.md
