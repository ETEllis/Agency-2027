package studiovoice

// Local first-run choices should never change a user's explicit cloud routing.
// Make the two local lanes follow installation only until separately configured.
func (s *Service) ChooseLocalModel(id string, explicit bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	p := s.prefs
	choose := func(old string) string {
		if old == "" || old == "local" || explicit && (old == "starter" || old == "apple") {
			return id
		}
		return old
	}
	p.Fast, p.Deep = choose(p.Fast), choose(p.Deep)
	if p.Fast == s.prefs.Fast && p.Deep == s.prefs.Deep {
		return nil
	}
	if err := p.validate(); err != nil {
		return err
	}
	if err := saveJSON(s.dir, "preferences.json", p); err != nil {
		return err
	}
	s.prefs = p
	return nil
}
func (s *Service) ReleaseLocalModel(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	p := s.prefs
	if p.Fast == id {
		p.Fast = ""
	}
	if p.Deep == id {
		p.Deep = ""
	}
	if p.Fast == s.prefs.Fast && p.Deep == s.prefs.Deep {
		return nil
	}
	if err := saveJSON(s.dir, "preferences.json", p); err != nil {
		return err
	}
	s.prefs = p
	return nil
}
