package tn5250

import (
	"reflect"
	"strings"
	"testing"
)

// A screen with one 5-byte field at row 3 col 11 and a mouse button table: right button
// pressed (4) -> AID 0x71 with the cursor moved; middle pressed/released two-event (7, 8) ->
// AID 0x72 with a marker; shifted left double click (0x0C) -> 0x73 queued while locked.
var (
	mouseTable  = wdsfHex("d955" + "000000" + "40" + "04" + "00" + "71" + "c0" + "07" + "08" + "72" + "20" + "0c" + "00" + "73")
	mouseScreen = "04110028" + "11030a" + "1d4000200005" + e("ab") + mouseTable + "04520000"
)

func TestMouseButtonsTableAndSnapshotEvents(t *testing.T) {
	r := newGUIRig(t)
	r.do(mouseScreen)
	defs := r.state.mouseButtons
	if len(defs) != 3 {
		t.Fatalf("defs = %d", len(defs))
	}
	if want := (mouseButtonDef{moveCursor: true, first: 4, aid: 0x71}); defs[0] != want {
		t.Errorf("def 0 = %+v, want %+v", defs[0], want)
	}
	if d := defs[1]; !d.twoEvent || !d.moveCursor || d.first != 7 || d.second != 8 || d.aid != 0x72 {
		t.Errorf("def 1 = %+v", d)
	}
	h := newHarness(t, Options{Enhanced: true})
	h.session.proc.process(h2b(t, mouseScreen))
	if got := h.session.Snapshot().MouseEvents; !reflect.DeepEqual(got, []int{4, 7, 0x0c}) {
		t.Errorf("MouseEvents = %v", got)
	}
}

func TestMouseButtonsSingleEventMovesCursorAndSendsAIDWithFieldData(t *testing.T) {
	r := newGUIRig(t)
	r.do(mouseScreen)
	r.screen.fields[0].mdt = true
	if !r.kb.mouseEvent(4, 5, 7) {
		t.Fatal("event 4 not taken")
	}
	if r.screen.cursor != r.screen.addr(5, 7) {
		t.Errorf("cursor = %d", r.screen.cursor)
	}
	if want := "0608" + "71" + "11030b" + e("ab"); r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
	// An event the host did not program is not taken.
	if r.kb.mouseEvent(1, 0, 0) {
		t.Error("an event the host did not program was taken")
	}
}

func TestMouseButtonsTwoEventSequence(t *testing.T) {
	r := newGUIRig(t)
	r.do(mouseScreen)
	if !r.kb.mouseEvent(7, 2, 3) {
		t.Fatal("leading edge not taken")
	}
	if p := r.state.pendingMouse; p == nil || p.row != 2 || p.col != 3 {
		t.Fatalf("pending = %+v", p)
	}
	if len(r.sent) != 0 {
		t.Fatalf("sent early: %v", r.sent)
	}
	if !r.kb.mouseEvent(8, 9, 10) {
		t.Fatal("trailing edge not taken")
	}
	if r.screen.cursor != r.screen.addr(9, 10) {
		t.Errorf("cursor = %d", r.screen.cursor)
	}
	if want := "0a0b" + "80" + "0304" + "72"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
	if r.state.pendingMouse != nil {
		t.Error("pending sequence not cleared")
	}
	// A keystroke cancels a started sequence.
	r.do("04520000")
	r.kb.mouseEvent(7, 2, 3)
	r.kb.press(ActionRight)
	if r.state.pendingMouse != nil {
		t.Error("a keystroke did not cancel the sequence")
	}
}

func TestMouseButtonsTwoEventSecretRangesFollowTheInsertedBytes(t *testing.T) {
	r := newGUIRig(t)
	// A password field modified, then a two-event answer: the secret range must cover the text.
	r.do("04110028" + "11030a" + "1d4800270004" + e("pw12") + mouseTable + "04520000")
	r.kb.mouseEvent(7, 2, 3)
	r.sent = nil
	var data string
	r.kb.send = func(_, _ byte, d []byte) { data = b2h(d) }
	r.kb.mouseEvent(8, 9, 10)
	ranges := r.proc.takeSecretRanges()
	if len(ranges) != 1 {
		t.Fatalf("ranges = %v", ranges)
	}
	if got := data[ranges[0][0]*2 : ranges[0][1]*2]; got != e("pw12") {
		t.Errorf("secret range holds %s, want %s", got, e("pw12"))
	}
}

func TestMouseButtonsQueuedEventWaitsForUnlockAndClearUnitDropsTable(t *testing.T) {
	h := newHarness(t, Options{Enhanced: true})
	h.session.proc.process(h2b(t, mouseScreen))
	h.session.Press(ActionEnter)
	if h.state().inputInhibited != inhibitSystem {
		t.Fatalf("inhibited = %s", h.state().inputInhibited)
	}
	if !h.session.MouseEvent(0x0c, 1, 1) {
		t.Fatal("event not taken")
	}
	if h.state().queuedMouse == nil {
		t.Fatal("event not kept")
	}
	before := len(h.sent)
	// The host unlocks with a Read: the queued event goes out at once.
	h.host("04520000")
	if len(h.sent) != before+1 || !strings.Contains(h.sent[len(h.sent)-1].data, "73") {
		t.Errorf("sent = %+v", h.sent)
	}
	h.session.proc.process(h2b(t, "0440"))
	if len(h.state().mouseButtons) != 0 {
		t.Error("Clear Unit kept the mouse table")
	}
}

func TestMouseButtonsDoubleClick(t *testing.T) {
	h := newHarness(t, Options{Enhanced: true})
	// Left double click (3) -> AID 0x74, cursor moved.
	table := wdsfHex("d955" + "000000" + "40" + "03" + "00" + "74")
	h.session.proc.process(h2b(t, "04110028"+"11030a"+"1d4000200005"+table+"04520000"))
	if h.session.DoubleClick(0, 0) != true {
		t.Fatal("DoubleClick not taken")
	}
	if h.session.screen.cursor != h.session.screen.addr(0, 0) {
		t.Errorf("cursor = %d", h.session.screen.cursor)
	}
	if got := h.sent[len(h.sent)-1].data; got[4:6] != "74" {
		t.Errorf("sent = %s", got)
	}
	// Not programmed: nothing taken, nothing sent.
	h2 := newHarness(t, Options{Enhanced: true})
	h2.session.proc.process(h2b(t, "04110028"+"11030a"+"1d4000200005"+"04520000"))
	if h2.session.DoubleClick(3, 11) || len(h2.sent) != 0 {
		t.Error("DoubleClick taken without a table")
	}
}

func TestWindowWithRestrictFlagKeepsCursorTabAndClicksInside(t *testing.T) {
	r := newGUIRig(t)
	base := "04110028" + "110202" + "1d4000200004" + "04520000"
	r.do(base)
	// Window at row 8 col 20, depth 4, width 20, restrict cursor (flag 0x80), with a field inside.
	create := wdsfHex("d951" + "80" + "0000" + "04" + "14")
	window := "04110000" + "110814" + create + "110918" + "1d4000200005" + "04520000"
	r.do(window)
	s := r.screen
	inside := s.addr(8, 24)
	if s.cursor != inside {
		t.Fatalf("cursor = %d, want %d", s.cursor, inside)
	}
	if b, ok := s.cursorBounds(); !ok || b != (cursorBounds{top: 8, left: 22, bottom: 11, right: 41}) {
		t.Fatalf("bounds = %+v", b)
	}
	r.kb.press(ActionTab)
	if s.cursor != inside {
		t.Errorf("Tab left the window: %d", s.cursor)
	}
	r.kb.press(ActionUp)
	if s.cursor != s.addr(11, 24) {
		t.Errorf("Up wrapped to %d", s.cursor)
	}
	r.kb.press(ActionLeft)
	if s.cursor != s.addr(11, 23) {
		t.Errorf("Left moved to %d", s.cursor)
	}
	r.kb.press(ActionHome)
	if s.cursor != inside {
		t.Errorf("Home moved to %d", s.cursor)
	}
	// Clicks: SetCursor and Click outside the window leave the cursor alone.
	h := newHarness(t, Options{Enhanced: true})
	h.session.proc.process(h2b(t, base))
	h.session.proc.process(h2b(t, window))
	h.session.SetCursor(0, 0)
	if h.session.screen.cursor != inside {
		t.Errorf("SetCursor outside the window moved the cursor to %d", h.session.screen.cursor)
	}
	if h.session.Click(0, 0) {
		t.Error("Click outside the window returned true")
	}
	h.session.SetCursor(9, 30)
	if h.session.screen.cursor != h.session.screen.addr(9, 30) {
		t.Errorf("SetCursor inside moved the cursor to %d", h.session.screen.cursor)
	}
	// Unrestricted Window Cursor Movement lifts it.
	r.do("04110000" + wdsfHex("d952"+"0000") + "04520000")
	if _, ok := s.cursorBounds(); ok {
		t.Fatal("the window still restricts the cursor")
	}
	// The read after it homed to the first field of the whole screen; Tab reaches the window's field.
	if s.cursor != s.addr(1, 2) {
		t.Errorf("cursor after the lift = %d", s.cursor)
	}
	r.kb.press(ActionTab)
	if s.cursor != inside {
		t.Errorf("Tab went to %d", s.cursor)
	}
}

// ---- Click -------------------------------------------------------------------

func clickHarness(t *testing.T, stream string) *harness {
	h := newHarness(t, Options{Enhanced: true})
	h.session.proc.process(h2b(t, stream))
	return h
}

func (h *harness) lastSent() string {
	if len(h.sent) == 0 {
		return ""
	}
	return h.sent[len(h.sent)-1].data
}

func TestClickOnChoicesAndPlainCells(t *testing.T) {
	h := clickHarness(t, radioScreen)
	s := h.session.screen
	sel := s.selections[0]
	// A cell with no construct: false, and nothing changed.
	cursor := s.cursor
	if h.session.Click(10, 40) || s.cursor != cursor || len(h.sent) != 0 {
		t.Error("a click on plain screen was taken")
	}
	if h.session.Click(-1, 0) || h.session.Click(0, 80) || h.session.Click(24, 0) {
		t.Error("a click outside the screen was taken")
	}
	// A tap on the second radio button moves the selection cursor, selects it and leaves the
	// field for the host's next Enter.
	if !h.session.Click(5, 7) {
		t.Fatal("tap on a choice not taken")
	}
	if sel.cursor != 1 || sel.choices[1].state != choiceSelected || s.cursor != s.addr(5, 5) {
		t.Errorf("cursor %d state %s text cursor %d", sel.cursor, sel.choices[1].state, s.cursor)
	}
	// On the indicator cell of the first choice: it takes the selection over from the second.
	if !h.session.Click(4, 3) {
		t.Fatal("tap on an indicator not taken")
	}
	if sel.choices[0].state != choiceSelected || sel.choices[1].state != choiceAvailable {
		t.Errorf("states %s %s", sel.choices[0].state, sel.choices[1].state)
	}
	snap := h.session.Snapshot()
	if snap.Selections[0].Cursor != 0 || !snap.Selections[0].Choices[0].Cursor || !snap.Selections[0].Choices[0].Selected {
		t.Errorf("snapshot = %+v", snap.Selections[0])
	}
	// A click on a choice of a multiple choice field toggles it.
	h2 := clickHarness(t, "04110028"+sba(3, 3)+dsf(major{typ: 0x12, textSize: 6, rows: 2, cols: 2, padding: 1}, choice("One"), choice("Two"), choice("Three"))+"04520000")
	h2.session.Click(2, 6)
	h2.session.Click(2, 6)
	if h2.session.screen.selections[0].choices[0].state != choiceAvailable {
		t.Error("the second tap did not deselect")
	}
	h2.session.Click(2, 17)
	if h2.session.screen.selections[0].choices[1].state != choiceSelected {
		t.Error("tap on the second column did not select")
	}
}

func TestClickOnPushButtonSendsItsAID(t *testing.T) {
	h := clickHarness(t, "04110028"+sba(20, 10)+dsf(major{flag1: 0x06, typ: 0x41, gui: 0x20, textSize: 12, rows: 1, cols: 2, padding: 1}, choice("Enter=OK", withAid(0x31)), choice("F12=Cancel", withAid(0x3c)))+"04520000")
	if !h.session.Click(19, 25) { // on "<F12=Cancel>"
		t.Fatal("tap on a button not taken")
	}
	if got := h.lastSent(); got[4:6] != "3c" {
		t.Errorf("sent = %s", got)
	}
	if h.state().inputInhibited != inhibitSystem {
		t.Errorf("keyboard = %s", h.state().inputInhibited)
	}
	// Locked keyboard: the tap is on a construct but does nothing.
	before := len(h.sent)
	if !h.session.Click(19, 11) || len(h.sent) != before {
		t.Error("a tap on a button while the keyboard is locked sent something")
	}
}

func TestClickOnUnavailableChoiceIsAnOperatorError(t *testing.T) {
	h := clickHarness(t, "04110028"+sba(5, 5)+dsf(major{typ: 0x11, textSize: 10, rows: 2, cols: 1}, choice("Open"), choice("Grey", choiceOpt{f1: 0x80, mnemonic: -1, aid: -1}))+"04520000")
	if !h.session.Click(5, 7) {
		t.Fatal("tap not taken")
	}
	if h.state().inputInhibited != inhibitError || !strings.HasPrefix(h.state().errorMessage, "0004") {
		t.Errorf("state %s %q", h.state().inputInhibited, h.state().errorMessage)
	}
	if got := h.session.Snapshot().Selections[0].Choices[1]; got.Available || got.Selected {
		t.Errorf("choice = %+v", got)
	}
}

func TestClickOnScrollBarSendsRollAIDs(t *testing.T) {
	h := clickHarness(t, subfilePage)
	s := h.session.screen
	// The bar is rows 4..13, columns 76..78; 10 rows, 120 records, first shown 31: the slider is
	// short and sits near the top of the 8-cell track.
	unlock := func() { h.session.proc.process(h2b(t, "04520000")) }
	for _, c := range []struct {
		name      string
		row, col  int
		want, inc string
	}{
		{"start arrow", 4, 77, hx(AIDRollDown), "00000001"},
		{"end arrow", 13, 77, hx(AIDRollUp), "00000001"},
		{"track before the slider", 5, 76, hx(AIDRollDown), "00000000"},
		{"track after the slider", 10, 78, hx(AIDRollUp), "00000000"},
	} {
		unlock()
		before := len(h.sent)
		if !h.session.Click(c.row, c.col) {
			t.Fatalf("%s: not taken", c.name)
		}
		if len(h.sent) != before+1 {
			t.Fatalf("%s: sent %d records", c.name, len(h.sent)-before)
		}
		if want := "0503" + c.want + "11054d" + c.inc; h.lastSent() != want {
			t.Errorf("%s: sent %s, want %s", c.name, h.lastSent(), want)
		}
	}
	// The slider itself: taken, nothing sent.
	unlock()
	before := len(h.sent)
	if !h.session.Click(7, 77) || len(h.sent) != before {
		t.Error("a tap on the slider sent something")
	}
	// Column 75 and 79 are not the bar.
	if h.session.Click(8, 75) || h.session.Click(8, 79) {
		t.Error("a tap beside the bar was taken")
	}
	_ = s
}

func TestScrollSendsTheDragUnits(t *testing.T) {
	h := clickHarness(t, subfilePage)
	if h.session.Scroll(2, 2, true, 3) {
		t.Error("Scroll away from a bar returned true")
	}
	if !h.session.Scroll(7, 77, false, 25) {
		t.Fatal("Scroll on the slider returned false")
	}
	if want := "0503" + hx(AIDRollDown) + "11054d" + "00000019"; h.lastSent() != want {
		t.Errorf("sent = %s, want %s", h.lastSent(), want)
	}
}

func TestClickOnHorizontalScrollBarAndSelectionListBar(t *testing.T) {
	h := clickHarness(t, "04110028"+"11100a"+scrollBarHex(0x80, 200, 0, 20)+"04520000")
	// Row 16 (0-based 15), columns 9..28: the arrows are the first and last cell.
	if !h.session.Click(15, 28) {
		t.Fatal("end arrow not taken")
	}
	if got := h.lastSent(); !strings.Contains(got, hx(AIDRollRight)+"11100a"+"00000001") {
		t.Errorf("sent = %s", got)
	}
	h.host("04520000")
	if !h.session.Click(15, 9) || !strings.Contains(h.lastSent(), hx(AIDRollLeft)+"11100a"+"00000001") {
		t.Errorf("start arrow: %s", h.lastSent())
	}
	h.host("04520000")
	// Slider at the start: a tap on the track is after it.
	if !h.session.Click(15, 25) || !strings.Contains(h.lastSent(), hx(AIDRollRight)+"11100a"+"00000000") {
		t.Errorf("track: %s", h.lastSent())
	}
	// The bar of a selection list: the selection cursor is in the list, so the cursor stays.
	h2 := clickHarness(t, "04110028"+sba(5, 5)+dsf(major{typ: 0x21, textSize: 8, rows: 4, cols: 1, withBar: true, total: 50, pos: 10}, choice("a"), choice("b"), choice("c"), choice("d"))+"04520000")
	if !h2.session.Click(4, 14) { // end arrow region: row 4 is the first cell of the bar (start arrow)
		t.Fatal("tap on the list bar not taken")
	}
	if want := "0506" + hx(AIDRollDown) + sba(5, 6) + "0000" + "00000001"; h2.lastSent() != want {
		t.Errorf("sent = %s, want %s", h2.lastSent(), want)
	}
}

func TestClickOnProgrammedMouseButtonGoesToTheHost(t *testing.T) {
	h := clickHarness(t, "04110028"+"11030a"+"1d4000200005"+wdsfHex("d955"+"000000"+"40"+"01"+"00"+"75")+"04520000")
	if !h.session.Click(8, 8) {
		t.Fatal("left press programmed, Click not taken")
	}
	if got := h.lastSent(); got[4:6] != "75" {
		t.Errorf("sent = %s", got)
	}
	// Two-event left button: the press and the release of one Click complete the sequence.
	h2 := clickHarness(t, "04110028"+"11030a"+"1d4000200005"+wdsfHex("d955"+"000000"+"c0"+"01"+"02"+"76")+"04520000")
	if !h2.session.Click(2, 3) {
		t.Fatal("two-event Click not taken")
	}
	if got := h2.lastSent(); got != "0304"+"80"+"0304"+"76" {
		t.Errorf("sent = %s", got)
	}
}

func TestSnapshotGUIValuesDoNotShareEngineState(t *testing.T) {
	h := clickHarness(t, radioScreen)
	snap := h.session.Snapshot()
	snap.Selections[0].Choices[0].Text = "changed"
	snap.Selections[0].Choices[0].Selected = true
	again := h.session.Snapshot()
	if again.Selections[0].Choices[0].Text != "Red" || again.Selections[0].Choices[0].Selected {
		t.Error("a snapshot shares state with the engine")
	}
	if len(again.Windows) != 0 || len(again.ScrollBars) != 0 {
		t.Errorf("unexpected constructs: %+v %+v", again.Windows, again.ScrollBars)
	}
}

func TestSnapshotAllConstructs(t *testing.T) {
	h := clickHarness(t, windowBase)
	h.session.proc.process(h2b(t, windowShown))
	h.session.proc.process(h2b(t, "04110000"+"11054d"+scrollBarHex(0x00, 100, 20, 8)+"04520000"))
	snap := h.session.Snapshot()
	if len(snap.Windows) != 1 || snap.Windows[0].Row != 6 || snap.Windows[0].Col != 29 || snap.Windows[0].Rows != 7 || snap.Windows[0].Cols != 26 {
		t.Errorf("windows = %+v", snap.Windows)
	}
	if want := []GUIScrollBar{{Row: 4, Col: 76, Length: 8, Total: 100, Pos: 20, Page: 8}}; !reflect.DeepEqual(snap.ScrollBars, want) {
		t.Errorf("bars = %+v, want %+v", snap.ScrollBars, want)
	}
}

func TestSessionResetClearsGUI(t *testing.T) {
	h := clickHarness(t, radioScreen)
	h.session.proc.process(h2b(t, windowShown))
	h.session.Reset()
	snap := h.session.Snapshot()
	if snap.Windows != nil || snap.Selections != nil || snap.ScrollBars != nil || snap.MouseEvents != nil {
		t.Errorf("Reset kept GUI constructs: %+v", snap)
	}
}

func TestEnhancedSessionAnswersQueryWith67Bytes(t *testing.T) {
	h := newHarness(t, Options{Enhanced: true, ScreenSize: "27x132"})
	h.host("04f30005d97000")
	if len(h.sent) == 0 {
		t.Fatal("no answer")
	}
	if got := len(h.sent[len(h.sent)-1].data) / 2; got != 67 {
		t.Errorf("reply length = %d", got)
	}
	plain := newHarness(t, Options{ScreenSize: "27x132"})
	plain.host("04f30005d97000")
	if got := len(plain.sent[len(plain.sent)-1].data) / 2; got != 61 {
		t.Errorf("plain reply length = %d", got)
	}
}
