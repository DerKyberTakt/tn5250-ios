package tn5250

// Pointer use for a touch or mouse UI. The cells are 0-based, like SetCursor.

// scrollPart is the part of a scroll bar a cell is on.
type scrollPart int

const (
	partBack        scrollPart = iota // the arrow at the start (up / left)
	partForward                       // the arrow at the end (down / right)
	partThumb                         // the slider
	partTrackBefore                   // the track before the slider
	partTrackAfter                    // the track after the slider
)

// scrollBarHit finds the scroll bar covering a cell and which part of it the cell is on. A
// vertical bar owns its 3 columns (attribute, bar, attribute), a horizontal one its row. The
// arrows are one cell each, the track runs between them, and the slider stands for Page/Total
// of the track at Pos/Total along it (the geometry of the TypeScript renderer, in cells).
func (s *screen) scrollBarHit(row, col int) (*guiScrollBar, scrollPart, bool) {
	for _, b := range s.scrollBars {
		r0, c0 := s.rowOf(b.addr), s.colOf(b.addr)
		var rel int // the cell's offset along the bar
		if b.horizontal {
			if row != r0 || col < c0 || col >= c0+b.size {
				continue
			}
			rel = col - c0
		} else {
			if col < c0 || col >= c0+3 || row < r0 || row >= r0+b.size {
				continue
			}
			rel = row - r0
		}
		switch {
		case rel == 0:
			return b, partBack, true
		case rel == b.size-1:
			return b, partForward, true
		}
		// On the track: the cell's centre against the slider.
		length := float64(b.size - 2)
		page := b.size
		if b.horizontal {
			page = b.size - 2
		}
		total := float64(max(1, b.total))
		pg := float64(max(1, min(int(total), page)))
		pos := float64(max(0, min(int(total-pg), b.pos)))
		thumbLen := length * pg / total
		thumbLen = min(max(thumbLen, 1), length)
		pxPerUnit := 0.0
		if total > pg {
			pxPerUnit = (length - thumbLen) / (total - pg)
		}
		offset := pxPerUnit * pos
		y := float64(rel-1) + 0.5
		switch {
		case y < offset:
			return b, partTrackBefore, true
		case y >= offset+thumbLen:
			return b, partTrackAfter, true
		}
		return b, partThumb, true
	}
	return nil, 0, false
}

// Click is a tap or left click at a cell. It does what a mouse click does on the GUI constructs
// of the enhanced interface, and reports whether the cell held one:
//
//   - on a host scroll bar, an arrow sends the roll AID (Roll Down / Left for the start arrow,
//     Roll Up / Right for the end arrow, with the scroll increment 1), the track beside the
//     slider a page (increment 0); the slider itself does nothing (see Scroll);
//   - the host's Programmable Mouse Buttons table gets the left button events (pressed, then
//     released) and answers with its AID;
//   - on a choice of a selection field, the selection cursor moves there and the choice is
//     selected (a push button is pressed with its AID);
//   - anywhere else while a pull-down is open, the pull-down's cancel AID goes to the host.
//
// Click returns false when the cell holds no such construct (or lies outside the screen or the
// window that restricts the cursor, or the keyboard is locked for the cancel AID), and does
// nothing then, so the caller falls back to its own cursor handling (SetCursor). Without
// Options.Enhanced there are no constructs and it always returns false.
func (s *Session) Click(row, col int) bool {
	taken := false
	s.do(func() {
		if taken = s.click(row, col); taken {
			s.notify()
		}
	})
	return taken
}

func (s *Session) click(row, col int) bool {
	scr := s.screen
	if row < 0 || col < 0 || row >= scr.rows || col >= scr.cols {
		return false
	}
	// Scroll bars first, then the pointer events the host programmed, then the ordinary click.
	if bar, part, ok := scr.scrollBarHit(row, col); ok {
		switch part {
		case partBack:
			s.kb.scrollBar(bar.addr, false, 1)
		case partForward:
			s.kb.scrollBar(bar.addr, true, 1)
		case partTrackBefore:
			s.kb.scrollBar(bar.addr, false, 0)
		case partTrackAfter:
			s.kb.scrollBar(bar.addr, true, 0)
		}
		return true
	}
	if s.kb.mouseEvent(mouseLeftPressed, row, col) {
		s.kb.mouseEvent(mouseLeftReleased, row, col)
		return true
	}
	released := s.kb.mouseEvent(mouseLeftReleased, row, col)
	addr := scr.addr(row, col)
	if !scr.cursorAllowed(addr) {
		return released
	}
	if hit, ok := scr.selectionAt(addr); ok {
		s.kb.clearError()
		s.kb.clickChoice(hit.sel, hit.choice)
		return true
	}
	// Pointer use outside an open pull-down: the host asked for its cancel AID.
	for _, sel := range scr.selections {
		if sel.cancelAid != 0 && isPulldown(sel.kind) && s.state.inputInhibited == inhibitNone {
			s.kb.clearError()
			scr.cursor = addr
			s.state.cursorPastEnd = false
			s.state.autoAdvanced = false
			s.kb.pressAid(byte(sel.cancelAid))
			return true
		}
	}
	return released
}

// Pointer event codes of the Programmable Mouse Buttons table.
const (
	mouseLeftPressed     = 1
	mouseLeftReleased    = 2
	mouseLeftDoubleClick = 3
)

// DoubleClick is a double tap or double click at a cell. It returns true when the host
// programmed the left double click event (Programmable Mouse Buttons) and took it, which sends
// its AID; otherwise false and nothing happens (the TypeScript engine selects a word on screen,
// which is the UI's business).
func (s *Session) DoubleClick(row, col int) bool {
	return s.MouseEvent(mouseLeftDoubleClick, row, col)
}

// MouseEvent reports a pointer event the host programmed (Programmable Mouse Buttons): event is
// the 5250 event code (1 = left pressed, 2 = left released, 3 = left double click, 4-6 the
// right button, 7-9 the middle button, 0x0A-0x12 the same with Shift held) at a 0-based cell.
// Snapshot.MouseEvents lists the codes the host asked for. It returns true when the host took
// the event (an AID went out, a two-event sequence is under way, or a single event is kept for
// the next unlock), so the caller does not treat it as an ordinary click.
func (s *Session) MouseEvent(event, row, col int) bool {
	taken := false
	s.do(func() {
		if row < 0 || col < 0 || row >= s.screen.rows || col >= s.screen.cols {
			return
		}
		if taken = s.kb.mouseEvent(event, row, col); taken {
			s.notify()
		}
	})
	return taken
}

// Scroll is pointer use of the host scroll bar that covers the cell, for the slider (a drag
// stands for units rows or columns) and for custom arrows: it sends Roll Up / Roll Right when
// forward, Roll Down / Roll Left otherwise, and the next read reports units at the bar. 1 is
// an arrow, 0 a page. It returns false when no scroll bar covers the cell.
func (s *Session) Scroll(row, col int, forward bool, units int) bool {
	found := false
	s.do(func() {
		bar, _, ok := s.screen.scrollBarHit(row, col)
		if !ok {
			return
		}
		found = true
		s.kb.scrollBar(bar.addr, forward, units)
		s.notify()
	})
	return found
}
