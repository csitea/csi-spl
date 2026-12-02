package hub

// CloseIfUnrouted is a test hook: one look of the un-routed watch
// (ws_unrouted.go), the sockets it closed.
func (s *Server) CloseIfUnrouted() int { return s.closeIfUnrouted() }

// OpenSockets is a test hook: the box and browser sockets registered now.
func (s *Server) OpenSockets() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.sessions) + len(s.wui)
}
