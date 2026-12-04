package spool

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Refused maps the msg_id of every envelope this box gave up on (the
// box's .hub/rejected/<stamp>--<msg_id>.json, written by hubclient's reject)
// to why: its .reason token, "status <n>" when it has none, "local" for an
// envelope this box could not send at all. Tail callers show such a message
// as refused, not stored (SPL-7230): its outbox copy outlives the refusal
// when the refusal came on a later flush, named no msg_id, or predates
// SPL-7217. A missing dir is an empty map.
func (s *Store) Refused() map[string]string {
	dir := filepath.Join(s.cfg.HubDir(), "rejected")
	out := map[string]string{}
	ents, err := os.ReadDir(dir)
	if err != nil {
		return out
	}
	for _, e := range ents {
		name := e.Name()
		i := strings.LastIndex(name, "--")
		if e.IsDir() || i < 0 || !strings.HasSuffix(name, ".json") {
			continue
		}
		out[strings.TrimSuffix(name[i+2:], ".json")] = refusedWhy(filepath.Join(dir, name) + ".reason")
	}
	return out
}

// refusedWhy reads why from one .reason file.
func refusedWhy(path string) string {
	var r struct {
		Status int    `json:"status"`
		Token  string `json:"token"`
	}
	raw, err := os.ReadFile(path)
	if err == nil {
		err = json.Unmarshal(raw, &r)
	}
	switch {
	case err == nil && r.Token != "":
		return r.Token
	case err == nil && r.Status != 0:
		return fmt.Sprintf("status %d", r.Status)
	}
	return "local"
}
