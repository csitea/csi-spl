package main

import (
	"context"
	"math"
	"strconv"
	"strings"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// enforceClusterShare hands cnf cluster_share to the store before it serves
// (spec 199 3.2, SPL-7152) and logs one line, on or off. Switched on with a
// missing or bad value the gate stays off, and that line is an error that names
// the key: a typo here never stops the hub.
func enforceClusterShare(ctx context.Context, log zerolog.Logger, st store.Store, hc *config.Hub) {
	var bad []string
	number := func(key, raw string) float64 {
		n, err := strconv.ParseFloat(strings.TrimSpace(raw), 64)
		if err != nil || !(n > 0) || math.IsInf(n, 0) {
			bad = append(bad, "cluster_share."+key)
		}
		return n
	}
	seconds := func(key, raw string) time.Duration {
		n, err := strconv.ParseInt(strings.TrimSpace(raw), 10, 32) // 32 bits: no Duration overflow
		if err != nil || n <= 0 {
			bad = append(bad, "cluster_share."+key)
		}
		return time.Duration(n) * time.Second
	}
	k := store.ClusterShareKnobs{
		SampleMaxAge:  seconds("sample_max_age_s", hc.ClusterShareSampleMaxAgeS),
		WaitingMaxAge: seconds("waiting_max_age_s", hc.ClusterShareWaitingMaxAgeS),
		LaneCPUCores:  number("lane_estimate.cpu_cores", hc.ClusterShareLaneCPUCores),
		LaneRAMMB:     number("lane_estimate.ram_mb", hc.ClusterShareLaneRAMMB),
	}
	raw := strings.TrimSpace(hc.ClusterShareEnabled)
	on, err := strconv.ParseBool(raw)
	if err != nil && raw != "" {
		on, bad = true, append(bad, "cluster_share.enabled")
	}
	op := ""
	if on {
		if op, err = operatorInForce(ctx, st, hc); op == "" {
			bad = append(bad, "the operator workspace")
		}
	}
	line := func(ev *zerolog.Event) *zerolog.Event {
		return ev.Str("operator", op).Str("sample_max_age_s", hc.ClusterShareSampleMaxAgeS).Str("waiting_max_age_s", hc.ClusterShareWaitingMaxAgeS).
			Str("lane_cpu_cores", hc.ClusterShareLaneCPUCores).Str("lane_ram_mb", hc.ClusterShareLaneRAMMB)
	}
	gate, ok := st.(store.ClusterShareEnforcer)
	switch {
	case !on:
		line(log.Info()).Msg("cluster share gate off")
	case len(bad) > 0 || !ok:
		line(log.Error()).AnErr("read", err).Strs("bad", bad).Msg("cluster share gate off: switched on with a missing or bad value")
	default:
		gate.EnforceClusterShare(op, k)
		line(log.Info()).Msg("cluster share gate on")
	}
}

// operatorInForce is the hub's operatorTenant before there is a server: the
// workspace the database flags, else the cnf's.
func operatorInForce(ctx context.Context, st store.Store, hc *config.Hub) (string, error) {
	if f, ok := st.(store.OperatorFlag); ok {
		if id, err := f.OperatorTenant(ctx); err != nil || id != "" {
			return id, err
		}
	}
	return hc.OperatorWorkspace(), nil
}
