package tn5250

// FillSignon types user and password into the fields of a sign-on screen and, when enter is
// set, presses Enter. It returns false and types nothing when the screen is not a sign-on
// screen (see SignonProbe), so a saved password never lands in a visible field. An empty
// user leaves the user field as it is.
func (s *Session) FillSignon(user, password string, enter bool) bool {
	if !s.SignonProbe().Screen {
		return false
	}
	snap := s.Snapshot()
	if snap.Cols <= 0 {
		return false
	}
	var inputs []FieldInfo
	for _, f := range snap.Fields {
		if !f.Bypass {
			inputs = append(inputs, f)
		}
	}
	pass := -1
	for i, f := range inputs {
		if f.Nondisplay {
			pass = i
			break
		}
	}
	if pass < 0 {
		return false
	}
	if user != "" && pass > 0 {
		f := inputs[0]
		s.SetCursor(f.Start/snap.Cols, f.Start%snap.Cols)
		s.Press(ActionEraseEOF)
		s.Type(user)
	}
	f := inputs[pass]
	s.SetCursor(f.Start/snap.Cols, f.Start%snap.Cols)
	s.Press(ActionEraseEOF)
	s.Type(password)
	if enter {
		s.Press(ActionEnter)
	}
	return true
}
