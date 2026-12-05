package hub

// SetLanePutRace is a test hook (SPL-7272): f runs in every lane put
// between its pause read and its store write.
func (s *Server) SetLanePutRace(f func()) { s.lanePutRace = f }
