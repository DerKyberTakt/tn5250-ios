package tn5250

import "strings"

// The enhanced 5250 interface: structured fields the host sends inside Write To Display (the
// WDSF order, class D9) to define windows, scroll bars and selection fields, and the
// Programmable Mouse Buttons table. They are handled only when Options.Enhanced is set (the
// Query reply then announces the interface); otherwise the structured field is skipped.

// Structured field types of class D9 that the enhanced interface brings.
const (
	wdsfClass            = 0xd9
	wdsfDefineSelection  = 0x50
	wdsfCreateWindow     = 0x51
	wdsfUnrestrictedMove = 0x52
	wdsfDefineScrollBar  = 0x53
	wdsfWriteData        = 0x54
	wdsfMouseButtons     = 0x55
	wdsfRemoveSelection  = 0x58
	wdsfRemoveGUIWindow  = 0x59
	wdsfRemoveGUIScroll  = 0x5b
	wdsfRemoveAllGUI     = 0x5f
)

// Roll AIDs a scroll bar sends: toward the end (Roll Up / Roll Right) or back (Roll Down /
// Roll Left).
const (
	// AIDRollUp is Roll Up (Page Down).
	AIDRollUp = 0xf5
	// AIDRollDown is Roll Down (Page Up).
	AIDRollDown = 0xf4
	// AIDRollLeft is Roll Left.
	AIDRollLeft = 0xd9
	// AIDRollRight is Roll Right.
	AIDRollRight = 0xda
	// aidTwoEvent is the programmable mouse button two-event AID.
	aidTwoEvent = 0x80
)

// guiText is the title or footer text of a GUI window (Create Window minor structure 0x10).
type guiText struct {
	text string
	// align is "center", "left" or "right".
	align string
}

// guiWindow is a window the host created with the Create Window structured field. The
// terminal draws the border and remembers what the window covers, so Remove GUI Window can
// put it back; row and col are the top-left cell of the border rectangle.
type guiWindow struct {
	row, col int
	// depth and width are the usable rows and columns inside the border.
	depth, width int
	// rows and cols are the rectangle (depth + 2 rows, width + 6 columns) actually on the
	// screen.
	rows, cols int
	// saved holds the cells of the rectangle before the window was drawn, row-major.
	saved []byte
	// savedFields are the fields that touched the rectangle before the window was drawn.
	savedFields   []*field
	title, footer *guiText
	// restrictCursor is Create Window flag bit 0: the cursor stays inside the window until
	// Unrestricted Window Cursor Movement.
	restrictCursor bool
	// wdsf is the Create Window structured field as received (after class and type), replayed
	// by Save Screen.
	wdsf []byte
}

// cursorBounds are the cells the cursor may use while a window restricts it: 0-based,
// inclusive.
type cursorBounds struct{ top, left, bottom, right int }

// guiScrollBar is a scroll bar the host defined with the Define Scroll Bar Field structured
// field (DDS SFLEND(*SCRBAR)). It is an input field of its own: pointer use sends a Roll AID
// and the next read returns a 4-byte scroll increment at its address.
type guiScrollBar struct {
	// addr is the buffer offset of the top-left cell (the leading attribute).
	addr       int
	horizontal bool
	// moveCursor moves the text cursor onto the bar when the pointer scrolls it (flag bit 1).
	moveCursor bool
	mdt        bool
	// total is the rows (or columns) of data the application can scroll through; pos the rows
	// (or columns) above (left of) the first one shown.
	total, pos int
	// size is the screen rows (vertical) or columns (horizontal) the bar occupies, arrows
	// included.
	size int
	// increment is the rows (or columns) to scroll, reported with the next read: 1 = arrow,
	// more = slider drag, 0 = a page.
	increment int
	// owner is the address of the selection field this bar belongs to: it then reports with
	// that field, not on its own (-1 = none).
	owner int
}

// mouseButtonDef is one entry of the Programmable Mouse Buttons table: a pointer event
// (1 = left pressed, 2 = left released, 3 = left double click, 4-6 right, 7-9 middle, 0x0A-0x12
// the same with Shift) that returns an AID, alone or as the leading edge of a two-event
// sequence.
type mouseButtonDef struct {
	twoEvent bool
	// moveCursor moves the text cursor to the pointer position when the AID is sent.
	moveCursor bool
	// queue keeps a single event that arrives while the keyboard is locked until it unlocks.
	queue bool
	// marker draws a marker box at the first event of a two-event sequence.
	marker        bool
	first, second int
	aid           byte
}

// pendingMouse is a two-event sequence whose leading edge happened, or a single event kept
// while the keyboard was locked.
type pendingMouse struct {
	def      mouseButtonDef
	row, col int
}

// addSelection adds or redefines a selection field at its address, keeping screen order.
func (s *screen) addSelection(sel *guiSelection) {
	for i, x := range s.selections {
		if x.addr == sel.addr {
			s.selections[i] = sel
			return
		}
	}
	pos := len(s.selections)
	for i, x := range s.selections {
		if x.addr > sel.addr {
			pos = i
			break
		}
	}
	s.selections = append(s.selections, nil)
	copy(s.selections[pos+1:], s.selections[pos:])
	s.selections[pos] = sel
}

// selHit is a choice of a selection field.
type selHit struct {
	sel    *guiSelection
	choice int
}

// selectionAt is the selection field one of whose choices covers the address.
func (s *screen) selectionAt(addr int) (selHit, bool) {
	for _, sel := range s.selections {
		if c := choiceAt(sel, s, addr); c >= 0 {
			return selHit{sel, c}, true
		}
	}
	return selHit{}, false
}

// addScrollBar adds or redefines a scroll bar at its address, keeping screen order.
func (s *screen) addScrollBar(bar *guiScrollBar) {
	for i, b := range s.scrollBars {
		if b.addr == bar.addr {
			s.scrollBars[i] = bar
			return
		}
	}
	pos := len(s.scrollBars)
	for i, b := range s.scrollBars {
		if b.addr > bar.addr {
			pos = i
			break
		}
	}
	s.scrollBars = append(s.scrollBars, nil)
	copy(s.scrollBars[pos+1:], s.scrollBars[pos:])
	s.scrollBars[pos] = bar
}

func (s *screen) scrollBarAt(addr int) *guiScrollBar {
	for _, b := range s.scrollBars {
		if b.addr == addr {
			return b
		}
	}
	return nil
}

// removeScrollBar drops the bar at addr.
func (s *screen) removeScrollBar(addr int) {
	kept := make([]*guiScrollBar, 0, len(s.scrollBars))
	for _, b := range s.scrollBars {
		if b.addr != addr {
			kept = append(kept, b)
		}
	}
	s.scrollBars = kept
}

// cursorBounds is the usable area of the newest window that restricts the cursor, if any.
func (s *screen) cursorBounds() (cursorBounds, bool) {
	for i := len(s.windows) - 1; i >= 0; i-- {
		w := s.windows[i]
		if !w.restrictCursor {
			continue
		}
		return cursorBounds{
			top:    w.row + 1,
			left:   w.col + 3,
			bottom: min(s.rows-1, w.row+w.rows-2),
			right:  min(s.cols-1, w.col+w.cols-4),
		}, true
	}
	return cursorBounds{}, false
}

// cursorAllowed reports whether an address is inside the cursor bounds (always true without a
// restricting window).
func (s *screen) cursorAllowed(addr int) bool {
	b, ok := s.cursorBounds()
	if !ok {
		return true
	}
	row, col := s.rowOf(addr), s.colOf(addr)
	return row >= b.top && row <= b.bottom && col >= b.left && col <= b.right
}

// structuredField handles the Write Display Structured Fields of the enhanced interface;
// others are ignored.
func (p *processor) structuredField(typ byte, data []byte) {
	s := p.screen
	switch typ {
	case wdsfCreateWindow:
		p.createWindow(data)
	case wdsfDefineScrollBar:
		p.defineScrollBar(data)
	case wdsfUnrestrictedMove:
		for _, w := range s.windows {
			w.restrictCursor = false
		}
	case wdsfWriteData:
		p.writeData(data)
	case wdsfMouseButtons:
		p.mouseButtons(data)
	case wdsfDefineSelection:
		p.defineSelection(data)
	case wdsfRemoveSelection:
		// The construct at the current address goes, the screen stays.
		p.removeSelection(p.addr)
	case wdsfRemoveGUIWindow:
		p.removeWindow()
	case wdsfRemoveGUIScroll:
		s.removeScrollBar(p.addr)
	case wdsfRemoveAllGUI:
		for len(s.windows) > 0 {
			p.removeWindow()
		}
		s.scrollBars = nil
		s.selections = nil
	}
}

// defineSelection is Define Selection Field at the current write address: the choices are
// laid out and written into the buffer as a character display would show them (attribute
// cells, radio/check indicators, push button characters); a list with TotalRows/SliderPos gets
// a scroll bar at its right edge that reports with the field. The address is not moved.
func (p *processor) defineSelection(data []byte) {
	s := p.screen
	sel := parseSelection(data, p.addr, p.cp)
	if sel == nil {
		return
	}
	layoutSelection(sel, s)
	lastRow := 0
	if sel.separator != nil {
		lastRow = sel.separator.row
	}
	for _, c := range sel.choices {
		lastRow = max(lastRow, c.row)
	}
	edge := selectionRightEdge(sel)
	extra := 0
	if sel.hasBar {
		extra = 2
	}
	if lastRow >= s.rows || edge+extra > s.cols {
		return
	}
	var previous *guiSelection
	for _, x := range s.selections {
		if x.addr == sel.addr {
			previous = x
			break
		}
	}
	if previous != nil && previous.scrollBarAddr >= 0 {
		s.removeScrollBar(previous.scrollBarAddr)
	}
	writeSelection(sel, s, p.cp)
	if sel.hasBar && sel.kind != SelectionMenuBar {
		row := s.rowOf(sel.addr)
		bar := &guiScrollBar{
			addr:       s.addr(row, edge-1),
			moveCursor: true,
			total:      sel.total,
			pos:        sel.pos,
			size:       sel.rows,
			owner:      sel.addr,
		}
		if sel.rows >= 3 && row+sel.rows <= s.rows {
			for r := 0; r < sel.rows; r++ {
				// White: the leading scroll bar attribute of a GUI-like display.
				s.buffer[s.addr(row+r, edge-1)] = 0x22
				s.buffer[s.addr(row+r, edge)] = 0
				s.buffer[s.addr(row+r, edge+1)] = AttrNormal
			}
			s.addScrollBar(bar)
			sel.scrollBarAddr = bar.addr
		}
	}
	// A redefinition keeps the selection cursor where it was.
	if previous != nil && previous.cursor >= 0 {
		if hit, ok := s.selectionAt(s.cursor); ok && hit.sel == previous {
			sel.cursor = min(previous.cursor, len(sel.choices)-1)
			if sel.choices[sel.cursor].noCursor {
				sel.cursor = firstCursorChoice(sel, false)
			}
		}
	}
	s.addSelection(sel)
}

func (p *processor) removeSelection(addr int) {
	s := p.screen
	var sel *guiSelection
	kept := make([]*guiSelection, 0, len(s.selections))
	for _, x := range s.selections {
		if x.addr == addr && sel == nil {
			sel = x
			continue
		}
		kept = append(kept, x)
	}
	if sel == nil {
		return
	}
	s.selections = kept
	if sel.scrollBarAddr >= 0 {
		s.removeScrollBar(sel.scrollBarAddr)
	}
}

// defineScrollBar is Define Scroll Bar Field: flags (X'80' horizontal, X'40' move the cursor
// onto the bar when the pointer uses it, X'01' MDT), reserved, total rows/columns (4 bytes),
// slider position (4 bytes), rows or columns the bar occupies, then optional minor structures
// (0x03 scroll bar indicators, which the terminal draws its own way). The bar sits at the
// current write address: a vertical bar is 3 columns wide (attribute, bar, attribute), a
// horizontal one 1 row. The cells under it are blanked so the terminal can draw the bar; the
// address is not moved.
func (p *processor) defineScrollBar(data []byte) {
	s := p.screen
	if len(data) < 11 {
		return
	}
	flags := data[0]
	horizontal := flags&0x80 != 0
	size := int(data[10])
	row, col := s.rowOf(p.addr), s.colOf(p.addr)
	if horizontal {
		if size < 7 || col+size > s.cols {
			return
		}
	} else if size < 3 || row+size > s.rows || col+3 > s.cols {
		return
	}
	bar := &guiScrollBar{
		addr:       p.addr,
		horizontal: horizontal,
		moveCursor: flags&0x40 != 0,
		mdt:        flags&0x01 != 0,
		total:      u32(data, 2),
		pos:        u32(data, 6),
		size:       size,
		owner:      -1,
	}
	if horizontal {
		s.buffer[s.addr(row, col)] = AttrNormal
		for a := s.addr(row, col+1); a < s.addr(row, col+size-1); a++ {
			s.buffer[a] = 0
		}
		s.buffer[s.addr(row, col+size-1)] = AttrNormal
	} else {
		for r := 0; r < size; r++ {
			s.buffer[s.addr(row+r, col)] = AttrNormal
			s.buffer[s.addr(row+r, col+1)] = 0
			s.buffer[s.addr(row+r, col+2)] = AttrNormal
		}
	}
	s.addScrollBar(bar)
}

// createWindow is Create Window: flags, 2 reserved, depth, width, then minor structures
// (length, type, ...): 0x01 border presentation = flags, monochrome attribute, colour
// attribute, 8 border characters (upper-left, top, upper-right, left, right, lower-left,
// bottom, lower-right); 0x10 title/footer. The window sits at the current write address and is
// laid out like the text windows the host draws for a plain terminal: attribute, border
// character, attribute, width cells, attribute, border character, attribute; depth rows
// between a top and a bottom border row.
func (p *processor) createWindow(data []byte) {
	s := p.screen
	depth := int(byteAt(data, 3))
	width := int(byteAt(data, 4))
	if depth == 0 || width == 0 {
		return
	}
	var attr byte = 0x3b // blue reverse image, the DDS WDWBORDER default colour
	chars := [8]byte{0x6d, 0x6d, 0x6d, 0x4f, 0x4f, 0x6d, 0x6d, 0x6d}
	var title, footer *guiText
	i := 5
	for i < len(data) {
		n := int(byteAt(data, i))
		typ := byteAt(data, i+1)
		if n < 2 {
			break
		}
		if typ == 0x01 {
			mono, colour := byteAt(data, i+3), byteAt(data, i+4)
			if isAttribute(colour) {
				attr = colour
			} else if isAttribute(mono) {
				attr = mono
			}
			for k := 0; k < 8; k++ {
				if c := byteAt(data, i+5+k); c != 0x00 {
					chars[k] = c
				}
			}
		} else if typ == 0x10 && n > 6 {
			// Title/footer: flags (bits 0-1 orientation: 00 centred, 01 right, 10 left; bit 2
			// footer), monochrome attribute, colour attribute, reserved, text.
			flags := byteAt(data, i+2)
			orientation := (flags >> 6) & 0x03
			text := strings.TrimSpace(strings.ReplaceAll(p.cp.DecodeBytes(subBytes(data, i+6, i+n)), "\x00", " "))
			entry := &guiText{text: text, align: "center"}
			switch orientation {
			case 1:
				entry.align = "right"
			case 2:
				entry.align = "left"
			}
			if flags&0x20 != 0 {
				footer = entry
			} else {
				title = entry
			}
		}
		i += n
	}
	row, col := s.rowOf(p.addr), s.colOf(p.addr)
	rows := min(depth+2, s.rows-row)
	cols := min(width+6, s.cols-col)
	if rows <= 0 || cols <= 0 {
		return
	}
	saved := make([]byte, rows*cols)
	for r := 0; r < rows; r++ {
		copy(saved[r*cols:(r+1)*cols], s.buffer[s.addr(row+r, col):s.addr(row+r, col)+cols])
	}
	touches := func(f *field) bool {
		for r := 0; r < rows; r++ {
			a := s.addr(row+r, col)
			if f.start-1 < a+cols && f.end() > a {
				return true
			}
		}
		return false
	}
	var savedFields, kept []*field
	for _, f := range s.fields {
		if touches(f) {
			savedFields = append(savedFields, f)
		} else {
			kept = append(kept, f)
		}
	}
	s.fields = kept
	win := &guiWindow{
		row: row, col: col, depth: depth, width: width, rows: rows, cols: cols,
		saved: saved, savedFields: savedFields, title: title, footer: footer,
		restrictCursor: byteAt(data, 0)&0x80 != 0,
		wdsf:           append([]byte(nil), data...),
	}
	// Draw: every rectangle cell starts as null, then the border.
	for r := 0; r < rows; r++ {
		for a := s.addr(row+r, col); a < s.addr(row+r, col+cols); a++ {
			s.buffer[a] = 0
		}
	}
	put := func(r, c int, b byte) {
		if r < rows && c < cols {
			s.buffer[s.addr(row+r, col+c)] = b
		}
	}
	line := func(r int, first, mid, last byte) {
		put(r, 0, attr)
		put(r, 1, first)
		for c := 2; c < width+4; c++ {
			put(r, c, mid)
		}
		put(r, width+4, last)
		put(r, width+5, 0x20)
	}
	line(0, chars[0], chars[1], chars[2])
	for r := 1; r <= depth; r++ {
		put(r, 0, attr)
		put(r, 1, chars[3])
		put(r, 2, 0x20)
		put(r, width+3, attr)
		put(r, width+4, chars[4])
		put(r, width+5, 0x20)
	}
	line(depth+1, chars[5], chars[6], chars[7])
	// The title sits in the top border, the footer in the bottom one, as a 5494 writes them for
	// a character display; a UI draws them its own way.
	writeText := func(r int, t *guiText) {
		if t == nil || t.text == "" {
			return
		}
		room := width + 2 // cells between the corner characters
		rs := []rune(t.text)
		rs = rs[:min(len(rs), room)]
		text := p.cp.EncodeString(string(rs))
		start := (room - len(text)) / 2
		switch t.align {
		case "left":
			start = 0
		case "right":
			start = room - len(text)
		}
		for k, b := range text {
			put(r, 2+start+k, b)
		}
	}
	writeText(0, title)
	writeText(depth+1, footer)
	s.windows = append(s.windows, win)
}

// writeData is Write Data: flag (bit 0 must be on), reserved, then the data for the entry
// field whose first position is the current write address; the rest of the field is nulled.
// The address does not move.
func (p *processor) writeData(data []byte) {
	s := p.screen
	if len(data) < 2 || data[0]&0x80 == 0 {
		return
	}
	var f *field
	for _, x := range s.fields {
		if x.start == p.addr {
			f = x
			break
		}
	}
	if f == nil {
		return
	}
	text := data[2:]
	if len(text) > f.length {
		return
	}
	b := s.fieldBytes(f)
	for i := range b {
		b[i] = 0
	}
	copy(b, text)
}

// mouseButtons is Programmable Mouse Buttons: 3 reserved bytes then 4-byte event definitions
// (flags: bit 0 two-event, bit 1 move the cursor, bit 2 queue while locked, bit 3 marker box;
// first event; second event; AID). Every structured field replaces the whole table; none = the
// table is cleared.
func (p *processor) mouseButtons(data []byte) {
	var defs []mouseButtonDef
	for i := 3; i+4 <= len(data); i += 4 {
		flags, first, second, aid := data[i], int(data[i+1]), int(data[i+2]), data[i+3]
		if first == 0 || first > 0x12 {
			continue
		}
		defs = append(defs, mouseButtonDef{
			twoEvent:   flags&0x80 != 0,
			moveCursor: flags&0x40 != 0,
			queue:      flags&0x20 != 0,
			marker:     flags&0x10 != 0,
			first:      first,
			second:     second,
			aid:        aid,
		})
	}
	st := p.state
	st.mouseButtons = defs
	st.pendingMouse = nil
	st.queuedMouse = nil
}

// removeWindow is Remove GUI Window: the newest window goes, and what it covered comes back.
func (p *processor) removeWindow() {
	s := p.screen
	if len(s.windows) == 0 {
		return
	}
	win := s.windows[len(s.windows)-1]
	s.windows = s.windows[:len(s.windows)-1]
	inside := func(f *field) bool {
		for r := 0; r < win.rows; r++ {
			a := s.addr(win.row+r, win.col)
			if f.start-1 < a+win.cols && f.end() > a {
				return true
			}
		}
		return false
	}
	// A new slice: Save Screen keeps the old one while it closes windows on the live screen.
	kept := make([]*field, 0, len(s.fields))
	for _, f := range s.fields {
		if !inside(f) {
			kept = append(kept, f)
		}
	}
	s.fields = kept
	for r := 0; r < win.rows; r++ {
		copy(s.buffer[s.addr(win.row+r, win.col):], win.saved[r*win.cols:(r+1)*win.cols])
	}
	for _, f := range win.savedFields {
		s.addField(f)
	}
}

// snapToSelection moves a cursor the host placed inside a selection field but not on a choice
// (its field address, a lead cell, the gap between columns) onto the first choice the
// selection cursor may rest on, so the arrow keys work the field at once.
func (p *processor) snapToSelection() {
	s := p.screen
	if on, ok := s.selectionAt(s.cursor); ok {
		// On a choice already (maybe on its lead cells): make it the selection cursor so it
		// shows as such, with the text cursor on the choice text.
		c := on.sel.choices[on.choice]
		if c.noCursor {
			return
		}
		if s.colOf(s.cursor) < c.textCol {
			s.cursor = s.addr(c.row, c.textCol)
		}
		if on.sel.cursor != on.choice {
			on.sel.cursor = on.choice
			refreshSelection(on.sel, s)
		}
		return
	}
	for _, sel := range s.selections {
		end := sel.addr
		for _, c := range sel.choices {
			end = max(end, s.addr(c.row, c.textCol+c.textLen))
		}
		if s.cursor < sel.addr-1 || s.cursor > end {
			continue
		}
		idx := firstCursorChoice(sel, false)
		if idx < 0 {
			return
		}
		c := sel.choices[idx]
		sel.cursor = idx
		s.cursor = s.addr(c.row, c.textCol)
		refreshSelection(sel, s)
		return
	}
}
