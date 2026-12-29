package hub

import "net/http"

// CommunityAllowed and CommunityGate open the gate to hub_test: its list, and
// the gate around a mux with a route planted by the test.
var CommunityAllowed = communityAllowedRoutes

func (s *Server) CommunityGate(mux *http.ServeMux) http.Handler { return s.communityGate(mux) }
