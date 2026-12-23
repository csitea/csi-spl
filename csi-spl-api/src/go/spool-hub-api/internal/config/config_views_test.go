package config

import (
	"testing"
	"time"
)

// badViewsHub breaks every setting checkViews judges.
func badViewsHub() *Hub {
	return &Hub{
		Env: "prd", ViewDoor: "off", TopicHeads: "heads", LobbyTaskID: "ABC", WUIApexTenant: "t1",
		OperatorTenant: "Ops", NetvisorWorkspace: "Net", TaxWorkspace: "Tax", DemoEnabled: true, DemoWorkspace: "Demo",
		DemoProviders: []string{"google", "xai"}, ViewCORSOrigins: []string{"*"},
	}
}

// checkViews answers with the first bad setting, in this order and these
// words: each step sees its refusal, then repairs that one setting.
func TestCheckViewsOrderAndMessages(t *testing.T) {
	h := badViewsHub()
	for _, step := range []struct {
		want string
		fix  func()
	}{
		{`SPOOL_HUB_VIEW_DOOR=off is allowed only with SPOOL_HUB_ENV=lde or dev (got "prd")`, func() { h.ViewDoor = "open" }},
		{`SPOOL_HUB_VIEW_DOOR "open" must be token, session or off`, func() { h.ViewDoor = "session" }},
		{`SPOOL_HUB_TOPIC_HEADS "heads" must be off, shadow or on`, func() { h.TopicHeads = "on" }},
		{`SPOOL_HUB_TOPIC_HEADS_SAMPLE must be 1 or more (1 = every request), got 0`, func() { h.TopicHeadsSample = 1 }},
		{`SPOOL_HUB_LOBBY_TASK_ID "ABC" must be a lowercase UUID`, func() { h.LobbyTaskID = "" }},
		{`SPOOL_HUB_WUI_APEX_TENANT "t1" needs SPOOL_HUB_WUI_TENANT_HOSTS=true and a tenant id`, func() { h.WUITenantHosts, h.WUIApexTenant = true, "T1" }},
		{`SPOOL_HUB_WUI_APEX_TENANT "T1" needs SPOOL_HUB_WUI_TENANT_HOSTS=true and a tenant id`, func() { h.WUIApexTenant = "t1" }},
		{`SPOOL_HUB_OPERATOR_TENANT "Ops" must be a tenant id`, func() { h.OperatorTenant = "" }},
		{`SPOOL_HUB_NETVISOR_WORKSPACE "Net" must be a tenant id`, func() { h.NetvisorWorkspace = "" }},
		{`SPOOL_HUB_TAX_WORKSPACE "Tax" must be a tenant id`, func() { h.TaxWorkspace = "" }},
		{`SPOOL_HUB_DEMO_WORKSPACE "Demo" must be a tenant id`, func() { h.DemoEnabled = false }}, // off: the name is not judged
		{`SPOOL_HUB_DEMO_MAX_LIVE 0 must be at least 1`, func() { h.DemoMaxLive = 1 }},
		{`SPOOL_HUB_DEMO_MAX_STAY 0s must be at least 1m`, func() { h.DemoMaxStay = time.Minute }},
		{`SPOOL_HUB_DEMO_AGENT_TURNS 0 must be at least 1`, func() { h.DemoAgentTurns = 1 }},
		{`SPOOL_HUB_DEMO_POSTS_PER_MINUTE 0 and SPOOL_HUB_DEMO_POSTS_PER_DAY 0 must be at least 1`, func() { h.DemoPostsPerMinute = 1 }},
		{`SPOOL_HUB_DEMO_POSTS_PER_MINUTE 1 and SPOOL_HUB_DEMO_POSTS_PER_DAY 0 must be at least 1`, func() { h.DemoPostsPerDay = 1 }},
		{`SPOOL_HUB_DEMO_VISITS_PER_DAY 0 and SPOOL_HUB_DEMO_SIGNUPS_PER_IP 0 must be at least 1`, func() { h.DemoVisitsPerDay = 1 }},
		{`SPOOL_HUB_DEMO_VISITS_PER_DAY 1 and SPOOL_HUB_DEMO_SIGNUPS_PER_IP 0 must be at least 1`, func() { h.DemoSignupsPerIP = 1 }},
		{`SPOOL_HUB_DEMO_PROVIDERS "xai": only google, facebook, linkedin may open the demo`, func() { h.DemoProviders = nil }},
		{"SPOOL_HUB_EMBED_VISITORS_PER_IP_HOUR 0 must be at least 1", func() { fixEmbed(h) }},
		{"SPOOL_HUB_FILE_STREAMS_PER_BOX 0 must be at least 1", func() { fixFileStreams(h) }},
		{checkOrigin("*").Error(), func() { h.ViewCORSOrigins = []string{"https://wui.example.test"} }},
	} {
		if err := h.checkViews(); err == nil || err.Error() != step.want {
			t.Fatalf("checkViews() = %v, want %s", err, step.want)
		}
		step.fix()
	}
	if err := h.checkViews(); err != nil {
		t.Fatalf("every setting repaired: checkViews() = %v, want nil", err)
	}
}

// fixEmbed sets the smallest embed limits checkEmbed takes.
func fixEmbed(h *Hub) {
	h.EmbedVisitorsPerIPHour, h.EmbedVisitorsPerIPDay, h.EmbedPostsPerMinute, h.EmbedPostsPerDay = 1, 1, 1, 1
	h.EmbedMessageMaxBytes, h.EmbedTurnsPerDay, h.EmbedLiveVisitorsMax = 1, 1, 1
	h.EmbedChallengeAfterHits, h.EmbedBanAfterHits = 1, 1
	h.EmbedHitsWindow, h.EmbedBanFor, h.EmbedTokenIdleTTL, h.EmbedTokenMaxAge = time.Minute, time.Minute, time.Minute, time.Minute
}

// fixFileStreams sets the smallest file streams limits checkFileStreams takes.
func fixFileStreams(h *Hub) {
	h.FileStreamsPerBox, h.FileStreamsMaxWorkspaces, h.FileStreamsRatePerMin, h.FileStreamsGlobsPerBox = 1, 1, 1, 1
	h.FileStreamsMaxLinesPerWorkspace, h.FileStreamsMaxBytesPerWorkspace = 1, 1
	h.FileStreamsRetention, h.FileStreamsGlobAuditRetention = time.Hour, time.Hour
}
