package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
)

// cmdFleetLoad is the box's read of the instance's fleet load target (rdb
// 0118), over the authenticated hello like `spool lane`:
//
//	fleet-load get                            {low, high, box_order, boxes, agent_kinds_off, agent_kinds_paused,
//	                                          runner_cpu_pct, ci_overflow, runner_cpus, slots, slot, source} as JSON
//	fleet-load pause <kind> <until> [reason]  pause an agent kind on this box until <until> (RFC 3339)
//	fleet-load unpause <kind> [<restarted> [<skipped>]]
//	                                          lift this box's pause of the kind; restarted is the
//	                                          seats it restarted, skipped a comma list of agent ids
//	                                          it could not restore (spec 192 row L5)
//
// boxes (rdb 0134) is the per-box band, {"<box>": {"low", "high"}}, that
// overrides low / high for the boxes it names. agent_kinds_off (rdb 0149) is
// the kinds no box starts a lane of; agent_kinds_paused the running pauses,
// {"<kind>": {until, reason, box}}, and agent_kind_box_pauses (rdb 0341)
// the box's workspace's running pauses per kind and box,
// {"<kind>": {"<box>": {until, reason, box}}}: a box reads its own entry
// (jq: .agent_kind_box_pauses[$kind][$box]) and falls back to
// agent_kinds_paused only on a hub without the field. runner_cpu_pct (rdb 0152) is the % of a
// box's cores CI runners plus agents may use, 1..100, default 80; a box's
// own is boxes.<box>.runner_cpu_pct (jq: .boxes[$box].runner_cpu_pct //
// .runner_cpu_pct). ci_overflow (rdb 0185, default true) lets CI overflow to
// the box runners; runner_cpus is the cores they may take, 0..256, default
// 0 = the box's cnf share; a box's own is boxes.<box>.runner_cpus (jq:
// .boxes[$box].runner_cpus // .runner_cpus).
//
// slots (rdb 0362, spec 074 section 14) are the bands per time slot of the
// day, UTC. The hub answers this read with the band IN FORCE: low, high,
// boxes, runner_cpu_pct and runner_cpus are those of the slot that holds the
// hub's clock (its own values over the single band), and slot names it ("" =
// no slots); a box reader needs no clock of its own.
//
// Only the operator workspace's admin changes the target, through
// PATCH /v1/operator/fleet-load; a box only reports a pause (a lane of that
// kind hit its usage limit, csi-spl-orc do_spl_lane_mix; its login is gone,
// do_spl_ws_vendor_restart) and lifts its own pause (a new login probes ok).
func cmdFleetLoad(cfg *config.Config, args []string) int {
	var op string
	var row json.RawMessage
	switch {
	case len(args) == 1 && args[0] == "get":
		op = "fleet_load_get"
	case len(args) >= 3 && args[0] == "pause":
		op = "fleet_load_pause"
		row, _ = json.Marshal(map[string]string{"kind": args[1], "until": args[2], "reason": strings.Join(args[3:], " ")})
	case len(args) >= 2 && len(args) <= 4 && args[0] == "unpause":
		op = "fleet_load_unpause"
		var ok bool
		if row, ok = unpauseRow(args[1:]); !ok {
			return fail(errors.New(fleetLoadUsage))
		}
	default:
		return fail(errors.New(fleetLoadUsage))
	}
	if cfg.HubURL == "" {
		return fail(errors.New("the fleet load target needs hub mode ($SPOOL_HUB_URL is not set)"))
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := hubclient.New(cfg).Lane(ctx, op, "", row)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

const fleetLoadUsage = "usage: spool fleet-load get | spool fleet-load pause <kind> <until RFC 3339> [reason] | " +
	"spool fleet-load unpause <kind> [<restarted> [<skipped agent ids, comma separated>]]"

// unpauseRow is the fleet_load_unpause lane of <kind> [<restarted> [<skipped>]];
// false: restarted is not a count.
func unpauseRow(a []string) (json.RawMessage, bool) {
	q := map[string]any{"kind": a[0]}
	if len(a) > 1 {
		n, err := strconv.Atoi(a[1])
		if err != nil || n < 0 {
			return nil, false
		}
		q["restarted"], q["skipped"] = n, []string{}
	}
	if len(a) > 2 && a[2] != "" {
		q["skipped"] = strings.Split(a[2], ",")
	}
	row, _ := json.Marshal(q)
	return row, true
}
