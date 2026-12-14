package config

import (
	"testing"
	"time"
)

// Spec 003 OQ-13 (contracts/limits.md): each retention comes from its own env
// key, so raising the channels' leaves #alerts at 7 days; with no key set the
// built-in defaults hold.
func TestRetentionFromEnv(t *testing.T) {
	const day = 24 * time.Hour
	for _, tc := range []struct {
		name                        string
		env                         map[string]string
		channels, alerts, committed time.Duration
	}{
		{"defaults", nil, 30 * day, 7 * day, 30 * day},
		{"90-day channels", map[string]string{
			"SPOOL_HUB_RETENTION_CHANNELS":  "2160h",
			"SPOOL_HUB_COMMITTED_RETENTION": "2160h",
		}, 90 * day, 7 * day, 90 * day},
	} {
		t.Run(tc.name, func(t *testing.T) {
			setHubBase(t)
			for k, v := range tc.env {
				t.Setenv(k, v)
			}
			h, err := LoadHub()
			if err != nil {
				t.Fatal(err)
			}
			if h.RetentionChannels != tc.channels || h.RetentionAlerts != tc.alerts || h.CommittedRetention != tc.committed {
				t.Fatalf("channels %v alerts %v committed %v, want %v %v %v", h.RetentionChannels, h.RetentionAlerts,
					h.CommittedRetention, tc.channels, tc.alerts, tc.committed)
			}
		})
	}
}
