package tn5250

import (
	"reflect"
	"strings"
	"testing"
)

// major describes a Define Selection Field major structure.
type major struct {
	flag1, flag2 int
	typ          int
	gui          int
	textSize     int
	rows, cols   int
	padding      int
	cancelAid    int
	withBar      bool
	total, pos   int
}

// dsf is the Define Selection Field structured field: major structure and minors.
func dsf(m major, minors ...string) string {
	flag2 := m.flag2
	if m.withBar {
		flag2 |= 0x80
	}
	head := hx(m.flag1) + hx(flag2) + "00" + hx(m.typ) + hx(m.gui) + "0000" + "0000" +
		hx(m.textSize) + hx(m.rows) + hx(m.cols) + hx(m.padding) + "00" + "00" + hx(m.cancelAid)
	if m.withBar {
		head += u32hex(m.total) + u32hex(m.pos)
	}
	return wdsfHex("d950" + head + strings.Join(minors, ""))
}

// choiceOpt are the options of a choice text minor.
type choiceOpt struct {
	f1, f2   int
	mnemonic int // -1 = none
	aid      int // -1 = none
	digits   string
}

// choice is a choice text minor for a GUI device.
func choice(text string, opts ...choiceOpt) string {
	o := choiceOpt{mnemonic: -1, aid: -1}
	if len(opts) > 0 {
		o = opts[0]
	}
	f1, extra := o.f1, ""
	if o.mnemonic >= 0 {
		f1 |= 0x08
		extra += hx(o.mnemonic)
	}
	if o.aid >= 0 {
		f1 |= 0x04
		extra += hx(o.aid)
	}
	if o.digits != "" {
		f1 |= len(o.digits)
		extra += e(o.digits)
	}
	body := "10" + hx(f1) + hx(o.f2) + "80" + extra + e(text)
	return hx(len(body)/2+1) + body
}

func mnemonic(n int) choiceOpt  { return choiceOpt{mnemonic: n, aid: -1} }
func withAid(aid int) choiceOpt { return choiceOpt{mnemonic: -1, aid: aid} }

// An entry field at row 2, then a single choice field (radio buttons) at row 5 col 5 with
// three choices, TextSize 10, one column.
var radioScreen = "04110028" + sba(2, 2) + "1d4000200003" + sba(5, 5) +
	dsf(major{typ: 0x11, textSize: 10, rows: 3, cols: 1}, choice("Red", mnemonic(0)), choice("Green", mnemonic(0)), choice("Blue", mnemonic(0))) +
	"04520000"

func TestSelectionLaysChoicesOutWithAttributeIndicatorAndText(t *testing.T) {
	r := newGUIRig(t)
	r.do(radioScreen)
	s := r.screen
	if len(s.selections) != 1 {
		t.Fatalf("selections = %d", len(s.selections))
	}
	sel := s.selections[0]
	if sel.kind != SelectionSingle || sel.indicators != indLeft || sel.rows != 3 || sel.cols != 1 || sel.textSize != 10 || sel.cursor != -1 {
		t.Errorf("selection = %+v", *sel)
	}
	var layout [][4]int
	for _, c := range sel.choices {
		layout = append(layout, [4]int{c.row, c.col, c.indicatorCol, c.textCol})
	}
	if want := [][4]int{{4, 2, 3, 5}, {5, 2, 3, 5}, {6, 2, 3, 5}}; !reflect.DeepEqual(layout, want) {
		t.Errorf("layout = %v, want %v", layout, want)
	}
	// The field address (col 4) is the text's leading attribute; the indicator pair sits to
	// its left. Row 5 (0-based 4): attr, '.', attr, "Red       ", attr.
	if s.buffer[s.addr(4, 2)] != 0x20 || s.buffer[s.addr(4, 4)] != 0x20 || s.buffer[s.addr(4, 15)] != 0x20 {
		t.Error("attribute cells of the first choice")
	}
	if r.row(4)[3:4] != "." || r.row(4)[5:15] != "Red       " {
		t.Errorf("row 4 = %q", r.row(4))
	}
	snap := s.snapshot(cp37)
	g := snap.Selections[0]
	if g.Style != StyleRadio || g.Cursor != -1 || g.Kind != SelectionSingle || g.Row != 4 || g.Col != 4 {
		t.Errorf("snapshot selection = %+v", g)
	}
	wantChoice := GUIChoice{Row: 6, Col: 5, Width: 10, IndicatorCol: 3, Text: "Blue", Available: true, Mnemonic: 0}
	if g.Choices[2] != wantChoice {
		t.Errorf("choice = %+v, want %+v", g.Choices[2], wantChoice)
	}
}

func TestSelectionTabEntersArrowsMoveSpaceSelectsEnterReturnsNumber(t *testing.T) {
	r := newGUIRig(t)
	r.do(radioScreen)
	s := r.screen
	if s.cursor != s.addr(1, 2) {
		t.Fatalf("cursor = %d", s.cursor)
	}
	r.kb.press(ActionTab)
	sel := s.selections[0]
	if sel.cursor != 0 || s.cursor != s.addr(4, 5) {
		t.Fatalf("selection cursor %d, cursor %d", sel.cursor, s.cursor)
	}
	if s.buffer[s.addr(4, 4)] != 0x21 { // selection cursor: reverse
		t.Errorf("attribute = %#x", s.buffer[s.addr(4, 4)])
	}
	r.kb.press(ActionDown)
	if sel.cursor != 1 || s.buffer[s.addr(4, 4)] != 0x20 || s.buffer[s.addr(5, 4)] != 0x21 {
		t.Errorf("after Down: cursor %d", sel.cursor)
	}
	r.kb.typeText(" ")
	if sel.choices[1].state != choiceSelected || r.row(5)[3:4] != "/" || !sel.mdt {
		t.Errorf("after Space: %+v", *sel.choices[1])
	}
	r.kb.press(ActionEnter)
	// Cursor at the selection cursor (row 6 col 6), Enter, SBA to the cell after the field
	// address, choice 2 -> X'0021'.
	if want := "0606" + "f1" + sba(5, 6) + "0021"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
	// Mnemonic: 'b' selects Blue; the previous choice is deselected in a single choice field.
	r.do("04520000")
	r.kb.press(ActionTab)
	r.kb.typeText("b")
	var states []string
	for _, c := range sel.choices {
		states = append(states, c.state)
	}
	if want := []string{choiceAvailable, choiceAvailable, choiceSelected}; !reflect.DeepEqual(states, want) || sel.cursor != 2 {
		t.Errorf("states %v cursor %d", states, sel.cursor)
	}
	// Tab leaves to the entry field and clears the selection cursor.
	r.kb.press(ActionTab)
	if sel.cursor != -1 || s.cursor != s.addr(1, 2) {
		t.Errorf("after Tab: selection cursor %d, cursor %d", sel.cursor, s.cursor)
	}
	r.kb.press(ActionEnter)
	if want := "0203" + "f1" + sba(5, 6) + "0022"; r.sent[1] != want {
		t.Errorf("sent = %s, want %s", r.sent[1], want)
	}
}

func TestSelectionMultipleChoiceTogglesCheckBoxes(t *testing.T) {
	r := newGUIRig(t)
	r.do("04110028" + sba(3, 3) + dsf(major{typ: 0x12, textSize: 6, rows: 2, cols: 2, padding: 1}, choice("One"), choice("Two"), choice("Three")) + "04520000")
	s := r.screen
	sel := s.selections[0]
	if sel.kind != SelectionMultiple {
		t.Fatalf("kind = %s", sel.kind)
	}
	// Two columns: the second starts after lead(3) + text(6) + end(1) + padding(1).
	var layout [][2]int
	for _, c := range sel.choices {
		layout = append(layout, [2]int{c.row, c.col})
	}
	if want := [][2]int{{2, 0}, {2, 11}, {3, 0}}; !reflect.DeepEqual(layout, want) {
		t.Errorf("layout = %v, want %v", layout, want)
	}
	if s.buffer[s.addr(2, 0)] != 0x24 { // check box indicator attribute: underscore
		t.Errorf("indicator attribute = %#x", s.buffer[s.addr(2, 0)])
	}
	if s.cursor != s.addr(2, 3) || sel.cursor != 0 { // the read homed to the first choice
		t.Errorf("cursor %d selection cursor %d", s.cursor, sel.cursor)
	}
	r.kb.typeText(" ")
	r.kb.press(ActionRight)
	r.kb.typeText(" ")
	r.kb.typeText(" ")
	var states []string
	for _, c := range sel.choices {
		states = append(states, c.state)
	}
	if want := []string{choiceSelected, choiceAvailable, choiceAvailable}; !reflect.DeepEqual(states, want) {
		t.Errorf("states = %v", states)
	}
	r.kb.press(ActionEnter)
	// The selection cursor stayed on the second choice (row 3, text col 15).
	if want := "030f" + "f1" + sba(3, 4) + "f1000000"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
}

func TestSelectionPushButtonsSendTheChoiceAIDAtOnce(t *testing.T) {
	r := newGUIRig(t)
	// flag1: auto-enter B'01' (0x04) + auto-select (0x02); gui 0x20 = push button box.
	r.do("04110028" + sba(20, 10) + dsf(major{flag1: 0x06, typ: 0x41, gui: 0x20, textSize: 12, rows: 1, cols: 2, padding: 1}, choice("Enter=OK", withAid(0x31)), choice("F12=Cancel", withAid(0x3c))) + "04520000")
	sel := r.screen.selections[0]
	if style := r.screen.snapshot(cp37).Selections[0].Style; style != StyleButton {
		t.Errorf("style = %s", style)
	}
	if got := r.row(19)[10:22]; got != "<Enter=OK>  " {
		t.Errorf("row 19 = %q", got)
	}
	r.kb.press(ActionRight)
	r.kb.typeText(" ")
	if r.sent[0][4:6] != "3c" || !strings.Contains(r.sent[0], sba(20, 11)+"0021") {
		t.Errorf("sent = %s", r.sent[0])
	}
	if sel.choices[1].state != choiceSelected {
		t.Errorf("state = %s", sel.choices[1].state)
	}
}

func TestSelectionMenuBarOneRowAndSeparator(t *testing.T) {
	r := newGUIRig(t)
	separator := "0809" + "00" + "01" + "28" + "00" + "00" + "00"
	r.do("04110028" + sba(1, 1) + dsf(major{typ: 0x01, gui: 0xf0, textSize: 10, rows: 1, cols: 3, padding: 1}, choice("File"), choice("Edit"), choice("Help"), separator) + "04520000")
	s := r.screen
	sel := s.selections[0]
	if sel.kind != SelectionMenuBar {
		t.Fatalf("kind = %s", sel.kind)
	}
	var layout [][3]int
	for _, c := range sel.choices {
		layout = append(layout, [3]int{c.col, c.textCol, c.textLen})
	}
	if want := [][3]int{{0, 1, 4}, {7, 8, 4}, {14, 15, 4}}; !reflect.DeepEqual(layout, want) {
		t.Errorf("layout = %v, want %v", layout, want)
	}
	if got := r.row(0)[0:20]; got != " File   Edit   Help " {
		t.Errorf("row 0 = %q", got)
	}
	if *sel.separator != (selSeparator{row: 1, col: 0, length: 40}) {
		t.Errorf("separator = %+v", *sel.separator)
	}
	if s.buffer[s.addr(1, 0)] != 0x3a || r.row(1)[1:39] != strings.Repeat("-", 38) {
		t.Errorf("separator row = %q", r.row(1))
	}
	g := s.snapshot(cp37).Selections[0]
	if !g.HasSeparator || g.Separator != (GUISeparator{Row: 1, Col: 0, Length: 40}) || g.Style != StylePlain {
		t.Errorf("snapshot = %+v", g)
	}
}

func TestSelectionListWithScrollBarReportsIncrementWithTheField(t *testing.T) {
	r := newGUIRig(t)
	list := "04110028" + sba(5, 5) + dsf(major{typ: 0x21, textSize: 8, rows: 4, cols: 1, withBar: true, total: 50, pos: 10}, choice("a"), choice("b"), choice("c"), choice("d")) + "04520000"
	r.do(list)
	s := r.screen
	sel := s.selections[0]
	if len(s.scrollBars) != 1 {
		t.Fatalf("scroll bars = %d", len(s.scrollBars))
	}
	bar := s.scrollBars[0]
	if bar.owner != sel.addr || bar.total != 50 || bar.pos != 10 || bar.size != 4 || bar.addr != s.addr(4, 4+1+8) {
		t.Fatalf("bar = %+v", *bar)
	}
	r.kb.scrollBar(bar.addr, true, 1)
	// The selection cursor is in the list (homed there), so the cursor stays; Roll Up with the
	// field data (nothing selected) and the increment, one SBA for the field.
	if want := "0506" + hx(AIDRollUp) + sba(5, 6) + "0000" + "00000001"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
	r.do("04110000" + sba(5, 5) + wdsfHex("d958"+"0000") + "04520000")
	if len(s.selections) != 0 || len(s.scrollBars) != 0 {
		t.Errorf("Remove GUI Selection Field left %d selections, %d bars", len(s.selections), len(s.scrollBars))
	}
	r.do(list)
	r.do("04110000" + "0107" + "00000018" + "000004" + "04520000")
	if len(s.selections) != 0 {
		t.Error("a new format left the selection field")
	}
}

func TestSelectionRedefinitionKeepsTheSelectionCursor(t *testing.T) {
	r := newGUIRig(t)
	r.do(radioScreen)
	r.kb.press(ActionTab)
	r.kb.press(ActionDown)
	sel := r.screen.selections[0]
	if sel.cursor != 1 {
		t.Fatalf("cursor = %d", sel.cursor)
	}
	r.do("04110000" + sba(5, 5) + dsf(major{typ: 0x11, textSize: 10, rows: 3, cols: 1}, choice("Red"), choice("Green"), choice("Blue")) + "04520000")
	if len(r.screen.selections) != 1 || r.screen.selections[0].cursor != 1 {
		t.Errorf("redefined selection cursor = %d", r.screen.selections[0].cursor)
	}
}

func TestSelectionStructureThatIsNotUsableIsIgnored(t *testing.T) {
	r := newGUIRig(t)
	// Unknown kind, no choices, and a field that runs off the screen.
	r.do("04110028" + sba(5, 5) + dsf(major{typ: 0x99, textSize: 10, rows: 1, cols: 1}, choice("x")) + "04520000")
	r.do("04110028" + sba(5, 5) + dsf(major{typ: 0x11, textSize: 10, rows: 1, cols: 1}) + "04520000")
	r.do("04110028" + sba(24, 5) + dsf(major{typ: 0x11, textSize: 10, rows: 2, cols: 1}, choice("a"), choice("b")) + "04520000")
	r.do("04110028" + sba(5, 75) + dsf(major{typ: 0x11, textSize: 10, rows: 1, cols: 1}, choice("a")) + "04520000")
	if len(r.screen.selections) != 0 {
		t.Errorf("selections = %d", len(r.screen.selections))
	}
}

func TestSelectionClickSelectsAndPullDownCancelAID(t *testing.T) {
	h := newHarness(t, Options{Enhanced: true})
	h.session.proc.process(h2b(t, "04110028"+sba(8, 20)+dsf(major{typ: 0x31, textSize: 8, rows: 2, cols: 1, cancelAid: 0x3c}, choice("Open"), choice("Save"))+"04520000"))
	sel := h.session.screen.selections[0]
	if !h.session.Click(8, 24) { // row 9 (0-based 8), on "Save"
		t.Fatal("Click on a choice returned false")
	}
	if sel.cursor != 1 || sel.choices[1].state != choiceSelected {
		t.Errorf("cursor %d state %s", sel.cursor, sel.choices[1].state)
	}
	if !h.session.Click(20, 2) {
		t.Fatal("Click outside an open pull-down returned false")
	}
	if len(h.sent) == 0 || !strings.Contains(h.sent[len(h.sent)-1].data, "3c") {
		t.Errorf("sent = %+v", h.sent)
	}
}
