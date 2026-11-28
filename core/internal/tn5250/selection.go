package tn5250

import (
	"strings"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/ebcdic"
)

// Selection fields of the enhanced 5250 interface (Define Selection Field, D9 50): menu bars,
// single and multiple choice fields and lists, pull-downs and push buttons. The model keeps
// what the host sent, lays the choices out on the screen the way a 5494 does for a character
// display (attribute cells, indicator characters, text) and knows the inbound format; the
// keyboard and a UI work on it.

// The kinds of a selection field (GUISelection.Kind).
const (
	// SelectionMenuBar is a menu bar.
	SelectionMenuBar = "menuBar"
	// SelectionSingle is a single choice field (radio buttons).
	SelectionSingle = "single"
	// SelectionMultiple is a multiple choice field (check boxes).
	SelectionMultiple = "multiple"
	// SelectionSingleList is a single choice selection list.
	SelectionSingleList = "singleList"
	// SelectionMultipleList is a multiple choice selection list.
	SelectionMultipleList = "multipleList"
	// SelectionSinglePulldown is a single choice pull-down.
	SelectionSinglePulldown = "singlePulldown"
	// SelectionMultiplePulldown is a multiple choice pull-down.
	SelectionMultiplePulldown = "multiplePulldown"
	// SelectionPushButtons is a row of push buttons.
	SelectionPushButtons = "pushButtons"
	// SelectionPushButtonsPulldown is a pull-down of push buttons.
	SelectionPushButtonsPulldown = "pushButtonsPulldown"
)

// The ways a UI should draw a selection field (GUISelection.Style).
const (
	// StyleRadio draws radio buttons.
	StyleRadio = "radio"
	// StyleCheck draws check boxes.
	StyleCheck = "check"
	// StyleButton draws push buttons.
	StyleButton = "button"
	// StylePlain draws text only (menu bars, lists, numeric choices).
	StylePlain = "plain"
)

// Choice states.
const (
	choiceAvailable   = "available"
	choiceSelected    = "selected"
	choiceUnavailable = "unavailable"
)

// How choices are marked.
const (
	indNone     = "none"
	indLeft     = "left"
	indButton   = "button"
	indNumeric1 = "numeric1"
	indNumeric2 = "numeric2"
)

type guiChoice struct {
	text  string
	state string
	// newRow: menu bar, this choice starts a new row.
	newRow bool
	// noCursor: the selection cursor skips this choice.
	noCursor bool
	// top, last, left, right: Cursor Up / Down / Left / Right on this choice sends Roll Down /
	// Up / Left / Right.
	top, last, left, right bool
	// noBox: push button without a box.
	noBox bool
	// mnemonic is the 0-based offset of the mnemonic character in the text (-1 = none).
	mnemonic int
	// aid is the AID sent instead of Enter when this choice is selected (-1 = none).
	aid int
	// digits is the single or double digit shown before the text (numeric selection).
	digits string
	// empty: a gap the cursor skips.
	empty bool
	// Layout, filled by layoutSelection: 0-based cells. col is the leading cell of the choice
	// (its indicator attribute, or the leading text attribute); textCol and textLen are the
	// first text cell and the number of text cells (TextSize); indicatorCol is the cell of the
	// indicator character (radio or check box), -1 if the field has none.
	row, col, textCol, textLen, indicatorCol int
}

type selSeparator struct{ row, col, length int }

type guiSelection struct {
	// addr is the buffer offset of the field's first cell (the SBA address of the structured
	// field).
	addr       int
	kind       string
	indicators string
	rows, cols int
	textSize   int
	padding    int
	// autoEnter: 0 none, 1 on select, 2 on select or deselect, 3 on select (not numeric).
	autoEnter   int
	autoSelect  bool
	mdt         bool
	keepCursor  bool
	charAdvance bool
	// cancelAid is the AID sent when the pointer is used outside a pull-down (0 = none).
	cancelAid int
	choices   []*guiChoice
	// cursor is the index of the choice the selection cursor is on, -1 when it is elsewhere.
	cursor int
	// scrollBarAddr is the scroll bar beside a list: the address of the guiScrollBar that
	// reports with this field (-1 = none).
	scrollBarAddr int
	// hasBar: the host sent TotalRows and SliderPos.
	hasBar     bool
	total, pos int
	// separator is the menu bar separator line, if the host drew one.
	separator *selSeparator
}

func isSingleChoice(k string) bool {
	return k != SelectionMultiple && k != SelectionMultipleList && k != SelectionMultiplePulldown
}

func isPulldown(k string) bool {
	return k == SelectionSinglePulldown || k == SelectionMultiplePulldown || k == SelectionPushButtonsPulldown
}

func isPushButtons(k string) bool {
	return k == SelectionPushButtons || k == SelectionPushButtonsPulldown
}

var selectionKinds = map[byte]string{
	0x01: SelectionMenuBar,
	0x11: SelectionSingle,
	0x12: SelectionMultiple,
	0x21: SelectionSingleList,
	0x22: SelectionMultipleList,
	0x31: SelectionSinglePulldown,
	0x32: SelectionMultiplePulldown,
	0x41: SelectionPushButtons,
	0x51: SelectionPushButtonsPulldown,
}

// Attributes a 5494 uses for a colour display (Choice Presentation Display Attributes defaults).
const (
	attrReverse      = 0x21
	attrWhite        = 0x22
	attrWhiteReverse = 0x23
	attrUnderline    = 0x24
	attrBlue         = 0x3a
	attrBlueReverse  = 0x3b
)

const (
	ebcdicPeriod = 0x4b
	ebcdicSlash  = 0x61
	ebcdicDash   = 0x60
)

// at is data[i], zero when i is outside data (the structured field may be cut short).
func byteAt(data []byte, i int) byte {
	if i >= 0 && i < len(data) {
		return data[i]
	}
	return 0
}

// slice is data[from:to] clamped to data.
func subBytes(data []byte, from, to int) []byte {
	from = min(max(from, 0), len(data))
	to = min(max(to, from), len(data))
	return data[from:to]
}

func u32(data []byte, i int) int {
	return int(uint32(byteAt(data, i))<<24 | uint32(byteAt(data, i+1))<<16 | uint32(byteAt(data, i+2))<<8 | uint32(byteAt(data, i+3)))
}

// parseSelection parses a Define Selection Field major structure (the bytes after class and
// type) with its minor structures. It returns nil when the structure is not usable.
func parseSelection(data []byte, addr int, cp *ebcdic.CodePage) *guiSelection {
	if len(data) < 16 {
		return nil
	}
	flag1, flag2 := data[0], data[1]
	kind, ok := selectionKinds[data[3]]
	if !ok {
		return nil
	}
	gui := data[4]
	indicatorBits := (gui >> 4) & 0x0f
	technique := gui & 0x07
	indicators := indNone
	switch {
	case indicatorBits == 0x0:
		indicators = indLeft
	case indicatorBits >= 0x2 && indicatorBits <= 0x6:
		indicators = indButton
	case indicatorBits == 0x8:
		if technique == 0x5 {
			indicators = indNumeric2
		} else {
			indicators = indNumeric1
		}
	}
	if isPushButtons(kind) && indicators == indLeft {
		indicators = indButton
	}
	if kind == SelectionMenuBar {
		indicators = indNone
	}
	withScrollBar := flag2&0x80 != 0
	i := 16
	sel := &guiSelection{
		addr:          addr,
		kind:          kind,
		indicators:    indicators,
		rows:          max(1, int(data[10])),
		cols:          max(1, int(data[11])),
		textSize:      max(1, int(data[9])),
		padding:       int(data[12]),
		autoEnter:     int(flag1>>2) & 0x03,
		autoSelect:    flag1&0x02 != 0,
		mdt:           flag1&0x01 != 0,
		keepCursor:    flag2&0x04 != 0,
		charAdvance:   flag2&0x08 != 0,
		cancelAid:     int(data[15]),
		cursor:        -1,
		scrollBarAddr: -1,
	}
	if withScrollBar && len(data) >= 24 {
		sel.hasBar = true
		sel.total = u32(data, 16)
		sel.pos = u32(data, 20)
		i = 24
	}
	// Choice text comes in device-class variants (flag byte 3: bit 0 GUI, bit 1 NWS with
	// underscores, bit 2 NWS without); use the best class any choice offers.
	type minor struct {
		typ  byte
		body []byte
	}
	var minors []minor
	for i+1 < len(data) {
		n := int(data[i])
		typ := data[i+1]
		if n < 2 {
			break
		}
		minors = append(minors, minor{typ, subBytes(data, i+2, i+n)})
		i += n
	}
	var anyGUI, anyNWS bool
	for _, m := range minors {
		if m.typ == 0x10 {
			c := byteAt(m.body, 2)
			anyGUI = anyGUI || c&0x80 != 0
			anyNWS = anyNWS || c&0x40 != 0
		}
	}
	want := byte(0x20)
	if anyGUI {
		want = 0x80
	} else if anyNWS {
		want = 0x40
	}
	for _, m := range minors {
		switch {
		case m.typ == 0x10:
			b := m.body
			if len(b) < 3 || b[2]&want == 0 {
				continue
			}
			f1, f2 := b[0], b[1]
			p := 3
			c := &guiChoice{
				state:        choiceAvailable,
				newRow:       f1&0x20 != 0,
				noCursor:     f2&0x80 != 0,
				top:          f2&0x40 != 0,
				last:         f2&0x20 != 0,
				left:         f2&0x10 != 0,
				right:        f2&0x08 != 0,
				noBox:        f2&0x04 != 0,
				mnemonic:     -1,
				aid:          -1,
				indicatorCol: -1,
			}
			switch f1 >> 6 {
			case 1:
				c.state = choiceSelected
			case 2:
				c.state = choiceUnavailable
			}
			if f1&0x08 != 0 {
				if p < len(b) {
					c.mnemonic = int(b[p])
				}
				p++
			}
			if f1&0x04 != 0 {
				if p < len(b) {
					c.aid = int(b[p])
				}
				p++
			}
			if digits := int(f1 & 0x03); digits == 1 || digits == 2 {
				c.digits = cp.DecodeBytes(subBytes(b, p, p+digits))
				p += digits
			}
			c.text = strings.ReplaceAll(cp.DecodeBytes(subBytes(b, p, len(b))), "\x00", " ")
			c.empty = p >= len(b)
			if c.empty {
				c.noCursor = true
			}
			sel.choices = append(sel.choices, c)
		case m.typ == 0x09 && len(m.body) >= 3:
			sel.separator = &selSeparator{
				row:    -1,
				col:    max(0, int(m.body[1])-1),
				length: max(1, int(m.body[2])-int(m.body[1])+1),
			}
		}
	}
	if len(sel.choices) == 0 {
		return nil
	}
	if sel.kind == SelectionMenuBar {
		sel.cols = max(sel.cols, len(sel.choices))
	}
	return sel
}

// leadCells is the number of cells a choice takes left of its text: the leading attribute and
// an indicator pair.
func leadCells(sel *guiSelection, colIndex int) int {
	switch sel.indicators {
	case indLeft, indNumeric1:
		return 3
	case indNumeric2:
		if colIndex == 0 {
			return 4
		}
		return 3
	}
	return 1
}

// layoutSelection places the choices on the screen starting at the field address, row-major.
func layoutSelection(sel *guiSelection, s *screen) {
	baseRow := s.rowOf(sel.addr)
	baseCol := s.colOf(sel.addr)
	if sel.kind == SelectionMenuBar {
		row, col := baseRow, baseCol
		for i, c := range sel.choices {
			if c.newRow && i > 0 {
				row++
				col = baseCol
			}
			n := max(1, min(sel.textSize, max(1, len([]rune(c.text)))))
			c.row = row
			c.col = col
			c.textCol = col + 1
			c.textLen = n
			col += n + 2 + sel.padding
		}
		if sel.separator != nil {
			sel.separator.row = row + 1
		}
		return
	}
	// The field address is the leading attribute of the upper-left choice's text; the
	// indicator cells (check box, radio button, numeric field) sit to the left of it
	// (5494 Functions Reference, Define Selection Field). Every further column is lead cells
	// + text + ending attribute after the previous one, then padding.
	starts := make([]int, 0, sel.cols)
	x := baseCol + 1 - leadCells(sel, 0)
	for ci := 0; ci < sel.cols; ci++ {
		starts = append(starts, x)
		x += leadCells(sel, ci) + sel.textSize + 1 + sel.padding
	}
	for i, c := range sel.choices {
		ci := i % sel.cols
		c.row = baseRow + i/sel.cols
		c.col = starts[ci]
		c.textCol = c.col + leadCells(sel, ci)
		c.textLen = sel.textSize
		if sel.indicators == indLeft {
			c.indicatorCol = c.col + 1
		}
	}
}

// selectionRightEdge is the right edge (exclusive) of the field: where a list's scroll bar
// attribute goes.
func selectionRightEdge(sel *guiSelection) int {
	edge := 0
	for _, c := range sel.choices {
		edge = max(edge, c.textCol+c.textLen+1)
	}
	return edge
}

func numericIndicators(sel *guiSelection) bool {
	return sel.indicators == indNumeric1 || sel.indicators == indNumeric2
}

func indicatorChar(sel *guiSelection, c *guiChoice) byte {
	switch {
	case c.state == choiceSelected:
		return ebcdicSlash
	case !isSingleChoice(sel.kind):
		return ebcdicBlank
	}
	return ebcdicPeriod
}

// writeSelection writes the choices (attributes, indicators, text) into the screen buffer.
func writeSelection(sel *guiSelection, s *screen, cp *ebcdic.CodePage) {
	put := func(row, col int, b byte) {
		if row >= 0 && row < s.rows && col >= 0 && col < s.cols {
			s.buffer[s.addr(row, col)] = b
		}
	}
	for i, c := range sel.choices {
		if sel.kind != SelectionMenuBar {
			// Clear the whole choice area first (a redefinition may have fewer choices).
			for k := c.col; k < c.textCol+c.textLen+1; k++ {
				put(c.row, k, 0)
			}
		}
		if c.empty && sel.kind != SelectionMenuBar {
			put(c.row, c.textCol-1, AttrNormal)
			put(c.row, c.textCol+c.textLen, AttrNormal)
			continue
		}
		onCursor := sel.cursor == i
		switch {
		case sel.indicators == indLeft && c.indicatorCol >= 0:
			var attr byte = AttrNormal
			if !isSingleChoice(sel.kind) && c.state != choiceUnavailable {
				attr = attrUnderline
			}
			put(c.row, c.col, attr)
			put(c.row, c.indicatorCol, indicatorChar(sel, c))
		case numericIndicators(sel):
			var attr byte = AttrNormal
			if i == 0 {
				attr = attrUnderline
			}
			put(c.row, c.col, attr)
			width := 1
			if sel.indicators == indNumeric2 && i%sel.cols == 0 {
				width = 2
			}
			for k := 0; k < width; k++ {
				put(c.row, c.col+1+k, 0)
			}
		}
		put(c.row, c.textCol-1, leadingAttribute(sel, c, onCursor))
		text := []rune(c.text)
		if numericIndicators(sel) {
			digits := c.digits
			if digits == "" {
				digits = " "
			}
			text = []rune(digits + ". " + c.text)
		}
		if sel.indicators == indButton {
			inner := text
			if len(text) >= c.textLen {
				inner = text[:c.textLen]
			}
			if c.noBox {
				text = []rune(" " + string(inner) + " ")
			} else {
				text = []rune("<" + string(inner[:min(len(inner), max(0, c.textLen-2))]) + ">")
			}
		}
		switch {
		case len(text) > c.textLen:
			text = text[:c.textLen]
		case sel.kind != SelectionMenuBar:
			text = []rune(string(text) + strings.Repeat(" ", c.textLen-len(text)))
		}
		bytes := cp.EncodeString(string(text))
		for k := 0; k < c.textLen; k++ {
			b := byte(ebcdicBlank)
			if k < len(bytes) {
				b = bytes[k]
			}
			put(c.row, c.textCol+k, b)
		}
		put(c.row, c.textCol+c.textLen, AttrNormal)
	}
	if sel.separator != nil && sel.separator.row >= 0 {
		row, col, length := sel.separator.row, sel.separator.col, sel.separator.length
		put(row, col, attrBlue)
		for k := 1; k < length-1; k++ {
			put(row, col+k, ebcdicDash)
		}
		put(row, col+length-1, AttrNormal)
	}
}

// leadingAttribute is the attribute in front of a choice's text: selection cursor, selected,
// unavailable or plain.
func leadingAttribute(sel *guiSelection, c *guiChoice, onCursor bool) byte {
	hasIndicators := sel.indicators != indNone
	if onCursor {
		if c.state == choiceUnavailable {
			return attrBlueReverse
		}
		if c.state == choiceSelected && !hasIndicators {
			return attrWhiteReverse
		}
		return attrReverse
	}
	if c.state == choiceUnavailable {
		return attrBlue
	}
	if c.state == choiceSelected && !hasIndicators {
		return attrWhite
	}
	return AttrNormal
}

// refreshSelection refreshes only the attribute and indicator cells after a state or cursor
// change.
func refreshSelection(sel *guiSelection, s *screen) {
	for i, c := range sel.choices {
		if c.empty {
			continue
		}
		s.buffer[s.addr(c.row, c.textCol-1)] = leadingAttribute(sel, c, sel.cursor == i)
		if c.indicatorCol >= 0 {
			s.buffer[s.addr(c.row, c.indicatorCol)] = indicatorChar(sel, c)
		}
	}
}

// choiceAt is the index of the choice whose cells (indicator, text) contain the address, -1
// if none.
func choiceAt(sel *guiSelection, s *screen, addr int) int {
	row, col := s.rowOf(addr), s.colOf(addr)
	for i, c := range sel.choices {
		if !c.empty && c.row == row && col >= c.col && col <= c.textCol+c.textLen {
			return i
		}
	}
	return -1
}

// firstCursorChoice is the index of the first choice the selection cursor may rest on (-1 if
// none), counted from the end when fromEnd.
func firstCursorChoice(sel *guiSelection, fromEnd bool) int {
	n := len(sel.choices)
	for k := 0; k < n; k++ {
		i := k
		if fromEnd {
			i = n - 1 - k
		}
		if !sel.choices[i].noCursor {
			return i
		}
	}
	return -1
}

// stepChoice is the next cursor-accepting choice in sequence order (dir +1 / -1), or -1 at
// the end.
func stepChoice(sel *guiSelection, from, dir int) int {
	for i := from + dir; i >= 0 && i < len(sel.choices); i += dir {
		if !sel.choices[i].noCursor {
			return i
		}
	}
	return -1
}

// stepRow is the cursor-accepting choice in the same column one row up (-1) or down (+1), or -1.
func stepRow(sel *guiSelection, from, dir int) int {
	if from < 0 || from >= len(sel.choices) {
		return -1
	}
	if sel.kind == SelectionMenuBar {
		i := from
		for {
			i = stepChoiceRow(sel, i, dir)
			if i < 0 {
				return -1
			}
			if !sel.choices[i].noCursor {
				return i
			}
		}
	}
	colIndex := from % sel.cols
	for i := from + dir*sel.cols; i >= 0 && i < len(sel.choices); i += dir * sel.cols {
		if i%sel.cols == colIndex && !sel.choices[i].noCursor {
			return i
		}
	}
	return -1
}

func stepChoiceRow(sel *guiSelection, from, dir int) int {
	row, col := sel.choices[from].row, sel.choices[from].col
	best, bestDist := -1, -1
	for i, c := range sel.choices {
		if c.row != row+dir {
			continue
		}
		if d := abs(c.col - col); bestDist < 0 || d < bestDist {
			best, bestDist = i, d
		}
	}
	return best
}

// selectChoice applies a selection to choice i: single-choice fields deselect the previous
// choice. It returns false when the choice cannot be selected (unavailable or empty).
func selectChoice(sel *guiSelection, i int) bool {
	if i < 0 || i >= len(sel.choices) {
		return false
	}
	c := sel.choices[i]
	if c.empty || c.state == choiceUnavailable {
		return false
	}
	if isSingleChoice(sel.kind) {
		for _, o := range sel.choices {
			if o != c && o.state == choiceSelected {
				o.state = choiceAvailable
			}
		}
	}
	c.state = choiceSelected
	sel.mdt = true
	return true
}

func deselectChoice(sel *guiSelection, i int) bool {
	if i < 0 || i >= len(sel.choices) {
		return false
	}
	c := sel.choices[i]
	if c.state != choiceSelected {
		return false
	}
	c.state = choiceAvailable
	sel.mdt = true
	return true
}

// selectionBytes are the inbound bytes of the field: the choice number (single) or one byte
// per choice (multiple); the scroll increment is added by the caller.
func selectionBytes(sel *guiSelection) []byte {
	if isSingleChoice(sel.kind) {
		for i, c := range sel.choices {
			if c.state == choiceSelected {
				n := i + 0x20
				return []byte{byte(n >> 8), byte(n)}
			}
		}
		return []byte{0x00, 0x00}
	}
	slots := sel.rows * sel.cols
	if sel.kind == SelectionMenuBar {
		slots = sel.cols
	}
	out := make([]byte, slots)
	for i := range out {
		if i < len(sel.choices) && sel.choices[i].state == choiceSelected {
			out[i] = 0xf1
		}
	}
	return out
}

// mnemonicChoice is the index of the choice whose mnemonic character is ch, or -1.
func mnemonicChoice(sel *guiSelection, ch rune) int {
	want := strings.ToUpper(string(ch))
	if want == "" {
		return -1
	}
	for i, c := range sel.choices {
		if c.empty || c.state == choiceUnavailable || c.mnemonic < 0 {
			continue
		}
		if rs := []rune(c.text); c.mnemonic < len(rs) && strings.ToUpper(string(rs[c.mnemonic])) == want {
			return i
		}
	}
	return -1
}
