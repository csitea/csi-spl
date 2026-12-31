package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// gateStore records what the hub switches on.
type gateStore struct {
	*store.Memory
	on    int
	op    string
	knobs store.ClusterShareKnobs
}

func (g *gateStore) EnforceClusterShare(op string, k store.ClusterShareKnobs) {
	g.on, g.op, g.knobs = g.on+1, op, k
}

// TestEnforceClusterShare: spec 199 3.2, one log line per start; a bad value
// leaves the gate off, with an error that names its key.
func TestEnforceClusterShare(t *testing.T) {
	want := store.ClusterShareKnobs{SampleMaxAge: 900 * time.Second, WaitingMaxAge: 180 * time.Second, LaneCPUCores: 0.036, LaneRAMMB: 274}
	for _, c := range []struct {
		name   string
		change func(*config.Hub)
		on     bool
		log    string // in the one line
	}{
		{"on", func(*config.Hub) {}, true, `"info"`},
		{"off", func(h *config.Hub) { h.ClusterShareEnabled = "false" }, false, `"info"`},
		{"nothing set", func(h *config.Hub) { *h = config.Hub{} }, false, `"info"`},
		{"off with a bad number", func(h *config.Hub) { h.ClusterShareEnabled, h.ClusterShareLaneRAMMB = "false", "x" }, false, `"info"`},
		{"a bad switch", func(h *config.Hub) { h.ClusterShareEnabled = "yes" }, false, `["cluster_share.enabled"]`},
		{"no number", func(h *config.Hub) { h.ClusterShareSampleMaxAgeS = "" }, false, `["cluster_share.sample_max_age_s"]`},
		{"a part of a second", func(h *config.Hub) { h.ClusterShareWaitingMaxAgeS = "1.5" }, false, `["cluster_share.waiting_max_age_s"]`},
		{"too many seconds", func(h *config.Hub) { h.ClusterShareWaitingMaxAgeS = "99999999999" }, false, `["cluster_share.waiting_max_age_s"]`},
		{"zero", func(h *config.Hub) { h.ClusterShareLaneCPUCores = "0" }, false, `["cluster_share.lane_estimate.cpu_cores"]`},
		{"NaN and Inf", func(h *config.Hub) { h.ClusterShareLaneCPUCores, h.ClusterShareLaneRAMMB = "NaN", "Inf" }, false,
			`["cluster_share.lane_estimate.cpu_cores","cluster_share.lane_estimate.ram_mb"]`},
		{"no operator", func(h *config.Hub) { h.OperatorTenant = "" }, false, `["the operator workspace"]`},
	} {
		t.Run(c.name, func(t *testing.T) {
			hc := &config.Hub{OperatorTenant: "ops", ClusterShareEnabled: "true", ClusterShareSampleMaxAgeS: "900",
				ClusterShareWaitingMaxAgeS: "180", ClusterShareLaneCPUCores: "0.036", ClusterShareLaneRAMMB: "274"}
			c.change(hc)
			var log bytes.Buffer
			g := &gateStore{Memory: store.NewMemory()}
			enforceClusterShare(context.Background(), zerolog.New(&log), g, hc)
			if (g.on == 1) != c.on || c.on && (g.op != "ops" || g.knobs != want) {
				t.Errorf("switched on %d times for %q with %+v, want on = %v", g.on, g.op, g.knobs, c.on)
			}
			line := log.String()
			if strings.Count(line, "\n") != 1 || !strings.Contains(line, c.log) || strings.Contains(line, `"error"`) != strings.Contains(c.log, "[") {
				t.Errorf("log %q, want one line with %s", line, c.log)
			}
		})
	}
}

// TestEnforceClusterShareFlaggedOperator: the database's flag wins over the cnf.
func TestEnforceClusterShareFlaggedOperator(t *testing.T) {
	ctx, g := context.Background(), &gateStore{Memory: store.NewMemory()}
	if err := g.CreateTenant(ctx, store.Tenant{ID: "flagged", RootPubKey: make([]byte, 32)}); err != nil {
		t.Fatal(err)
	}
	if id, err := g.ClaimOperatorTenant(ctx, "flagged"); err != nil || id != "flagged" {
		t.Fatal(id, err)
	}
	enforceClusterShare(ctx, zerolog.Nop(), g, &config.Hub{OperatorTenant: "ops", ClusterShareEnabled: "true", ClusterShareSampleMaxAgeS: "900",
		ClusterShareWaitingMaxAgeS: "180", ClusterShareLaneCPUCores: "0.036", ClusterShareLaneRAMMB: "274"})
	if g.on != 1 || g.op != "flagged" {
		t.Errorf("operator %q, want flagged", g.op)
	}
}
