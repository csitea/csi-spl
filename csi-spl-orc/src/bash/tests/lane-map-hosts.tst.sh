#!/usr/bin/env bash
# SPL-10382 (spec 159 5.3): a box's load row says which customer workspaces it
# hosts (ws=, a hash and never the name) and whether each has an agy sign-in;
# the lane map answers it as `hosts`, also from an old row, and `load` is as
# before. Hermetic: a stubbed hub, sudo and stat, fixture claims and homes.
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
fails=0
is() { if [[ "$2" == "$1" ]]; then echo "PASS: $3"; else echo "FAIL: $3: want '$1', got '$2'"; fails=$((fails + 1)); fi; }
T=$(mktemp -d); trap 'chmod -R u+rwx "$T"; rm -rf "$T"' EXIT
export SPOOL_TEST=1 T FB="$T/fleet" LOGIN_STATE_DIR="$T/login-state" SPL_PRIVATE_CNF="$T/none.yaml" SPL_PRIVATE_WARN=0
mkdir -p "$T/bin" "$T/spool"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == lane && " $* " != *" --scope "* ]] && { cat "$T/lanes"; exit; }
while (($#)); do [[ "$1" == --scope ]] && printf '%s' "$2" >"$T/scope"; shift; done
STUB
cat >"$T/bin/sudo" <<'STUB'
#!/usr/bin/env bash
# sudo -n -H -u u-<W> CMD: that user's home; u-slow never answers, u-no is refused
echo "$*" >>"$T/sudo.log"; w="${4#u-}"; shift 4
case "$w" in slow) exec sleep 30 ;; no) exit 1 ;; esac
HOME="$FB/$w/$w" exec "$@"
STUB
cat >"$T/bin/stat" <<STUB
#!/usr/bin/env bash
[[ "\$1 \$2 \$3" == "-c %U $FB/"* ]] && { echo "u-\${3##*/}"; exit; }
exec $(command -v stat) "\$@"
STUB
chmod +x "$T/bin/"*
host() { mkdir -p "$FB/$1/$1"; echo "$1" >"$FB/$1/claim"; }
sign_in() { mkdir -p "$FB/$1/$1/.gemini/antigravity-cli"; echo SECRET >"$FB/$1/$1/.gemini/antigravity-cli/antigravity-oauth-token-unified"; : >"$FB/$1/$1/.gemini/antigravity-unified-session"; }
hash() { printf '%s' "$1" | sha256sum | cut -c1-12; }
map() {  # IDS SNIPPET: the lane-map functions on a pretend box
  env PATH="$T/bin:$PATH" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" LANE_PANES_CMD=true SPL_FLEET_WS_BASE="$FB" \
    SPL_WS_BASE="$T/novm" LANE_CI_CMD="echo 0" LANE_QUOTA_CMD=echo HWLOAD_ENABLED=0 IDS="$1" bash -c 'set -uo pipefail; do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"; LANE_MODE=hub LANE_HUB_STATE=ok LANE_BOX=box-a; '"$2" 2>"$T/log"
}
ws() {  # [IDS]: the ws= of the row the box writes
  rm -f "$T/scope"; map "${1:-[\"c-201\"]}" 'spl_lane_box_report "[]" "$IDS" "[{\"box\":\"box-a\",\"mem_kb\":1,\"clis\":null,\"cordon\":{}}]"'
  grep -oE ' ws=[^ ]* ' "$T/scope" | tr -d ' '
}

# 1. the row
is "ws=-" "$(ws)" "1. a box that hosts none says so"
host wsa; host wsb; sign_in wsa
is "ws=$(hash wsa):y,$(hash wsb):n" "$(ws)" "1. each hosted workspace by its hash, y with an agy sign-in and n without"
is "" "$(grep -oE 'wsa|wsb|SECRET' "$T/scope")" "1. no workspace name and no login content in the row"
is "" "$(grep -vE '^-n -H -u u-ws[ab] sh -c ' "$T/sudo.log"; grep -wE 'su|agy|bash' "$T/sudo.log")" "1. the probe starts no login shell and no agy"
is "ws=$(hash wsa):y,$(hash wsb):n" "$(ws "$(jq -nc '[range(200) | "c-\(200 + .)"]')")" "1. a row cut at 500 characters keeps it"
host no; is "ws=$(hash no):?,$(hash wsa):y,$(hash wsb):n" "$(ws)" "1. a probe that is refused is ?, not n"
rm -r "$FB/no"; host slow; s=$SECONDS
is "ws=$(hash slow):?,$(hash wsa):y,$(hash wsb):n" "$(ws)" "1. a probe that hangs is ?"
is 1 "$((SECONDS - s < 20))" "1. ... and is cut, the row still goes out"
rm -r "$FB/slow"; mkdir "$FB/wsc"; : >"$FB/wsc/claim"
is "ws=$(hash wsa):y,$(hash wsb):n,?" "$(ws)" "1. a claim that names nothing is a ? of its own"
if [[ "$(id -u)" != 0 ]]; then rm "$FB/wsc/claim"; chmod 000 "$FB/wsc"; is "ws=$(hash wsa):y,$(hash wsb):n,?" "$(ws)" "1. so is a claim directory it cannot read"; fi

# 2. what the map answers
A="$(hash wsa)" B="$(hash wsb)"
row() { jq -nc --arg b "$1" --argjson a "$2" --arg s "$3" '{agent_id: "BOX-0", agent_box: $b, repo: "", branch: "", scope: $s, files: [], topic: "", state: "live", age_s: $a}'; }
rows() { jq -sc . <<<"$(row box-b 60 "mem_kb=1 $1live=c-301"; row box-c 90000 "mem_kb=1 ws=$B:y live=c-302"; row box-d 60 "mem_kb=1 live=c-303")"; }
hosts() { map "$1" 'spl_lane_hosts "$IDS"' | jq -c "$2"; }
R="$(rows "ws=$A:y,$B:?,? ")"
is "{\"box\":\"box-b\",\"age_s\":60,\"ws\":{\"$A\":\"y\",\"$B\":\"?\"},\"unread\":true}" "$(hosts "$R" '.[0]')" "2. a fresh row: its workspaces, and that a claim was not read"
is "{\"box\":\"box-c\",\"age_s\":90000,\"ws\":{\"$B\":\"y\"},\"unread\":false}" "$(hosts "$R" '.[1]')" "2. a row of 25 h still names its box, with its age"
is '{"box":"box-d","age_s":60,"ws":null,"unread":false}' "$(hosts "$R" '.[2]')" "2. a row with no ws= is unknown, not none"
is '{}' "$(hosts "$(rows 'ws=- ')" '.[0].ws')" "2. ws=- is none"
is null "$(hosts "$(rows 'ws=wsa:y ')" '.[0].ws')" "2. a ws= that does not read is unknown"
is null "$(hosts "$(jq -sc . <<<"$(row box-b 60 "mem_kb=1 ws=$A:y")")" '.[0].ws')" "2. a ws= the cut may have shortened is unknown"
load() { map "$1" 'spl_lane_load "$IDS" "[]" "[]"' | jq -c 'map(del(.mem, .mem_kb))'; }
is "$(load "$(rows '')")" "$(load "$R")" "2. the load is the same with and without ws="
is '["box-a","box-b","box-d"]' "$(load "$R" | jq -c 'map(.box)')" "2. the old row adds no box to the load"
jq -c '{lanes: .}' <<<"$R" >"$T/lanes"
is 3 "$(map '' 'spl_lane_local_rows() { echo "[]"; }; LANE_FORMAT=json do_spl_lane_map' | tail -1 | jq '.hosts | length')" "2. LANE_FORMAT=json answers hosts"

if ((fails > 0)); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
