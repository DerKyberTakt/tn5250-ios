package tn5250

import (
	"bytes"
	"fmt"
	"reflect"
	"strings"
	"testing"
)

// guiRig is a processor, a keyboard and the records the keyboard sends, for the enhanced
// interface: the structured fields are fed straight to the processor, as the TypeScript tests
// do.
type guiRig struct {
	t      testing.TB
	screen *screen
	state  *terminalState
	proc   *processor
	kb     *keyboard
	sent   []string
}

func newGUIRig(t testing.TB, terminalType ...string) *guiRig {
	tt := "IBM-3179-2"
	if len(terminalType) > 0 {
		tt = terminalType[0]
	}
	r := &guiRig{t: t, screen: newScreen(), state: newTerminalState()}
	r.proc = newProcessor(r.screen, r.state, tt, cp37, nil, nil)
	r.proc.enhanced = true
	r.kb = newKeyboard(r.screen, r.state, r.proc, cp37, func(_, _ byte, data []byte) {
		r.sent = append(r.sent, b2h(data))
	})
	return r
}

// do feeds a host stream to the processor and returns what it answers.
func (r *guiRig) do(stream string) []response {
	r.t.Helper()
	return r.proc.process(h2b(r.t, stream))
}

func (r *guiRig) row(i int) string { return r.screen.rowText(i, cp37) }

func (r *guiRig) buffer() []byte { return append([]byte(nil), r.screen.buffer...) }

func fieldStarts(s *screen) []int {
	var out []int
	for _, f := range s.fields {
		out = append(out, f.start)
	}
	return out
}

func sameInts(a, b []int) bool { return reflect.DeepEqual(a, b) }

// wdsfHex is the WDSF order and length around a D9 structured field body.
func wdsfHex(body string) string { return "15" + hx2(len(body)/2+2) + body }

func u32hex(n int) string { return fmt.Sprintf("%08x", n) }

// scrollBarHex is a Define Scroll Bar: flags, reserved, total, slider position, size.
func scrollBarHex(flags, total, pos, size int) string {
	return wdsfHex("d953" + hx(flags) + "00" + u32hex(total) + u32hex(pos) + hx(size))
}

// A subfile page: heading, an option field per row, a vertical scroll bar at row 5 col 77 (10
// rows, 120 records, the first shown is record 31), then Read MDT Fields.
var subfilePage = "04110028" + "0107" + "00000018" + "000004" +
	"110402" + "22" + e("Opt  Item") + "20" +
	"110502" + "1d4000200002" +
	"110602" + "1d4000200002" +
	"11054d" + scrollBarHex(0x00, 120, 30, 10) +
	"110f02" + "20" + e("F3=Exit") + "20" +
	"04520000"

func TestGUIScrollBarKeepsScreenOrderAndBlanksCellsUnderIt(t *testing.T) {
	r := newGUIRig(t)
	r.do(subfilePage)
	s := r.screen
	if len(s.scrollBars) != 1 {
		t.Fatalf("scroll bars = %d", len(s.scrollBars))
	}
	want := guiScrollBar{addr: s.addr(4, 76), total: 120, pos: 30, size: 10, owner: -1}
	if got := *s.scrollBars[0]; got != want {
		t.Errorf("bar = %+v, want %+v", got, want)
	}
	for row := 4; row < 14; row++ {
		if s.buffer[s.addr(row, 76)] != 0x20 || s.buffer[s.addr(row, 77)] != 0x00 || s.buffer[s.addr(row, 78)] != 0x20 {
			t.Errorf("row %d cells under the bar = %x %x %x", row, s.buffer[s.addr(row, 76)], s.buffer[s.addr(row, 77)], s.buffer[s.addr(row, 78)])
		}
	}
	// The text after the bar still lands where the host put it: the address did not move.
	if got := r.row(14)[2:9]; got != "F3=Exit" {
		t.Errorf("row 14 = %q", got)
	}
	snap := s.snapshot(cp37)
	wantSnap := []GUIScrollBar{{Row: 4, Col: 76, Length: 10, Total: 120, Pos: 30, Page: 10}}
	if !reflect.DeepEqual(snap.ScrollBars, wantSnap) {
		t.Errorf("snapshot bars = %+v, want %+v", snap.ScrollBars, wantSnap)
	}
}

func TestGUIScrollBarRedefineAndRemove(t *testing.T) {
	r := newGUIRig(t)
	r.do(subfilePage)
	r.do("04110000" + "11054d" + scrollBarHex(0x41, 120, 60, 10) + "04520000")
	if len(r.screen.scrollBars) != 1 {
		t.Fatalf("bars = %d", len(r.screen.scrollBars))
	}
	if b := r.screen.scrollBars[0]; b.pos != 60 || !b.moveCursor || !b.mdt {
		t.Errorf("redefined bar = %+v", *b)
	}
	// Remove GUI Scroll Bar takes the bar at the write address.
	r.do("04110000" + "11054d" + wdsfHex("d95b"+"0000") + "04520000")
	if len(r.screen.scrollBars) != 0 {
		t.Error("Remove GUI Scroll Bar left the bar")
	}
	// Remove All GUI Constructs, a new format (SOH), Clear Unit.
	for name, stream := range map[string]string{
		"Remove All GUI Constructs": "04110000" + wdsfHex("d95f"+"000000") + "04520000",
		"new format":                "04110000" + "0107" + "00000018" + "000004" + "04520000",
		"Clear Unit":                "0440",
	} {
		r.do(subfilePage)
		r.do(stream)
		if len(r.screen.scrollBars) != 0 {
			t.Errorf("%s left the bar", name)
		}
	}
}

func TestGUIScrollBarRejectsOneThatDoesNotFitOrIsTooSmall(t *testing.T) {
	r := newGUIRig(t)
	r.do("04110000" + "11144d" + scrollBarHex(0x00, 10, 0, 12) + "04520000")
	r.do("04110000" + "11054d" + scrollBarHex(0x00, 10, 0, 2) + "04520000")
	if len(r.screen.scrollBars) != 0 {
		t.Errorf("bars = %d", len(r.screen.scrollBars))
	}
}

func TestGUIScrollBarPointerUseSendsRollAIDAndIncrement(t *testing.T) {
	r := newGUIRig(t)
	r.do(subfilePage)
	addr := r.screen.addr(4, 76)
	r.kb.scrollBar(addr, true, 1)
	if len(r.sent) != 1 {
		t.Fatalf("sent = %v", r.sent)
	}
	// Cursor (homed to the first option field), AID Roll Up, then SBA 5,77 + 00000001; no
	// entry field had its MDT on.
	if want := "0503" + hx(AIDRollUp) + "11054d" + "00000001"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
	if b := r.screen.scrollBars[0]; b.mdt || b.increment != 0 {
		t.Errorf("reporting must reset the bar: %+v", *b)
	}
}

func TestGUIScrollBarDragPageAndLockedKeyboard(t *testing.T) {
	r := newGUIRig(t)
	r.do(subfilePage)
	addr := r.screen.addr(4, 76)
	r.kb.scrollBar(addr, false, 25)
	if want := "0503" + hx(AIDRollDown) + "11054d" + "00000019"; r.sent[0] != want {
		t.Errorf("drag back: %s, want %s", r.sent[0], want)
	}
	// The host unlocks and reads again.
	r.do("04520000")
	r.kb.scrollBar(addr, true, 0)
	if want := "0503" + hx(AIDRollUp) + "11054d" + "00000000"; r.sent[1] != want {
		t.Errorf("page: %s, want %s", r.sent[1], want)
	}
	// Locked keyboard: nothing goes out.
	if r.state.inputInhibited != inhibitSystem {
		t.Fatalf("inhibited = %s", r.state.inputInhibited)
	}
	r.kb.scrollBar(addr, true, 1)
	if len(r.sent) != 2 {
		t.Errorf("a locked keyboard sent %v", r.sent)
	}
}

func TestGUIScrollBarMovesCursorOntoBarAndReadInputReturnsBytesInPlace(t *testing.T) {
	r := newGUIRig(t)
	r.do("04110028" + "110502" + "1d4000200002" + "11054d" + scrollBarHex(0x40, 50, 0, 8) + "04420000")
	r.kb.scrollBar(r.screen.addr(4, 76), true, 1)
	if r.screen.cursor != r.screen.addr(5, 76) {
		t.Errorf("cursor = %d", r.screen.cursor)
	}
	// Read Input Fields: the 2-byte entry field (blanks) then the 4-byte increment, no SBAs.
	if want := "064d" + hx(AIDRollUp) + "4040" + "00000001"; r.sent[0] != want {
		t.Errorf("sent = %s, want %s", r.sent[0], want)
	}
}

func TestGUIHorizontalScrollBar(t *testing.T) {
	r := newGUIRig(t)
	r.do("04110028" + "11100a" + scrollBarHex(0x80, 200, 0, 20) + "04520000")
	bar := r.screen.scrollBars[0]
	if !bar.horizontal || bar.size != 20 || bar.addr != r.screen.addr(15, 9) {
		t.Fatalf("bar = %+v", *bar)
	}
	s := r.screen
	if s.buffer[s.addr(15, 9)] != 0x20 || s.buffer[s.addr(15, 10)] != 0x00 || s.buffer[s.addr(15, 28)] != 0x20 {
		t.Error("cells under the horizontal bar not blanked")
	}
	r.kb.scrollBar(bar.addr, true, 3)
	if !strings.Contains(r.sent[0], hx(AIDRollRight)+"11100a"+"00000003") {
		t.Errorf("sent = %s", r.sent[0])
	}
	r.do("04520000")
	r.kb.scrollBar(bar.addr, false, 1)
	if !strings.Contains(r.sent[1], hx(AIDRollLeft)+"11100a"+"00000001") {
		t.Errorf("sent = %s", r.sent[1])
	}
}

func TestGUIWindowTitleAndFooter(t *testing.T) {
	r := newGUIRig(t)
	border := "0d01" + "00" + "21" + "3b" + "4b604b4f4f7a607a"
	titleMinor := func(flags int, text string) string {
		tx := e(text)
		return hx(len(tx)/2+6) + "10" + hx(flags) + "00" + "00" + "00" + tx
	}
	body := "d951" + "00" + "0000" + "05" + "14" + border + titleMinor(0x00, "Options") + titleMinor(0x20|0x80, "F12=Cancel")
	r.do("04110000" + "11071e" + wdsfHex(body) + "04520000")
	if len(r.screen.windows) != 1 {
		t.Fatalf("windows = %d", len(r.screen.windows))
	}
	w := r.screen.windows[0]
	if *w.title != (guiText{"Options", "center"}) || *w.footer != (guiText{"F12=Cancel", "left"}) {
		t.Errorf("title %+v footer %+v", *w.title, *w.footer)
	}
	// Top border: 22 cells between the corners; "Options" centred in them.
	if got := r.row(6)[31:53]; got != "-------Options--------" {
		t.Errorf("top border = %q", got)
	}
	if got := r.row(12)[31:53]; got != "F12=Cancel------------" {
		t.Errorf("bottom border = %q", got)
	}
	snap := r.screen.snapshot(cp37)
	want := GUIWindow{Row: 6, Col: 29, Rows: 7, Cols: 26, Title: "Options", TitleAlign: "center", Footer: "F12=Cancel", FooterAlign: "left"}
	if len(snap.Windows) != 1 || snap.Windows[0] != want {
		t.Errorf("snapshot windows = %+v, want %+v", snap.Windows, want)
	}
}

// ---- windows ---------------------------------------------------------------

// Base screen: a label and an input field on row 8, a protected field on row 12.
var windowBase = "04110008" + "0107" + "00000018" + "000004" + "110802" + e("Name:") + "1d4000200008" + "110c02" + e("Below the window") + "04520000"

// Create Window (depth 5, width 20) at SBA 7,30 with a border minor structure: flags 0, mono
// 0x21, colour 0x3b, corners and edges '.', '-', '.', '|', '|', ':', '-', ':'.
var windowCreate = wdsfHex("d951" + "00" + "0000" + "05" + "14" + "0d01" + "00" + "21" + "3b" + "4b604b4f4f7a607a")

var (
	windowShown  = "04110000" + "11071e" + windowCreate + "110821" + e("In the window") + "1d4000200003" + "04520000"
	windowRemove = "04110000" + "11071e" + "15" + "0007" + "d959" + "000000" + "04520000"
	removeAllGUI = "04110000" + "15" + "0007" + "d95f" + "000000" + "04520000"
)

func withWindow(t testing.TB) (*guiRig, []byte) {
	r := newGUIRig(t, "IBM-3477-FC")
	r.do(windowBase)
	before := r.buffer()
	r.do(windowShown)
	return r, before
}

func TestGUIQueryAnsweredAsEnhanced(t *testing.T) {
	r := newGUIRig(t, "IBM-3477-FC")
	resp := r.do("04f30005d97000")
	if len(resp) != 1 || resp[0].opcode != OpNoop {
		t.Fatalf("responses = %+v", resp)
	}
	reply := resp[0].data
	if len(reply) != 67 || reply[4] != 0x40 {
		t.Fatalf("length %d byte 4 %#x", len(reply), reply[4])
	}
	// Pointer device, GUI-like characters, enhanced interface level 1.
	if reply[53] != 0x0e || reply[54] != 0x80 {
		t.Errorf("bytes 53, 54 = %#x %#x", reply[53], reply[54])
	}
	if got := cp37.DecodeBytes(reply[30:34]); got != "3477" || reply[50] != 0x31 {
		t.Errorf("machine %q byte 50 %#x", got, reply[50])
	}
	// The rest of the reply is the plain one.
	plain := newRig("IBM-3477-FC").do(t, "04f30005d97000")[0].data
	if !bytes.Equal(reply[5:53], plain[5:53]) || !bytes.Equal(reply[55:61], plain[55:61]) {
		t.Errorf("enhanced reply differs from the plain one outside the flag bytes:\n%x\n%x", reply, plain)
	}
	r.proc.enhanced = false
	if got := len(r.do("04f30005d97000")[0].data); got != 61 {
		t.Errorf("plain reply length %d", got)
	}
}

func TestGUICreateWindowDrawsBorderAndClearsInside(t *testing.T) {
	r, _ := withWindow(t)
	s := r.screen
	cell := func(row, col int) byte { return s.buffer[s.addr(row, col)] }
	// Top border: attribute, upper-left, dashes, upper-right, reset.
	for _, c := range []struct {
		row, col int
		want     byte
	}{
		{6, 29, 0x3b}, {6, 30, 0x4b}, {6, 31, 0x60}, {6, 30 + 22, 0x60}, {6, 30 + 23, 0x4b}, {6, 30 + 24, 0x20},
		// Side borders on the first usable row, bottom border row.
		{7, 30, 0x4f}, {7, 30 + 23, 0x4f}, {12, 30, 0x7a},
	} {
		if got := cell(c.row, c.col); got != c.want {
			t.Errorf("cell %d,%d = %#x, want %#x", c.row, c.col, got, c.want)
		}
	}
	// What the base screen had under the window is gone, the window's text is there.
	if got := r.row(7)[32:47]; got != "In the window  " {
		t.Errorf("row 7 = %q", got)
	}
	if got := r.row(11)[1:17]; got != "Below the window" {
		t.Errorf("row 11 = %q", got)
	}
	if len(s.windows) != 1 {
		t.Errorf("windows = %d", len(s.windows))
	}
	// The base field sits left of the window and stays; the window adds its own.
	if got, want := fieldStarts(s), []int{s.addr(7, 7), s.addr(7, 46)}; !sameInts(got, want) {
		t.Errorf("fields = %v, want %v", got, want)
	}
}

func TestGUIRemoveWindowRestoresCoveredCellsAndFields(t *testing.T) {
	r, before := withWindow(t)
	r.do(windowRemove)
	if !bytes.Equal(r.screen.buffer, before) {
		t.Error("buffer differs from before the window")
	}
	if len(r.screen.windows) != 0 {
		t.Error("window still open")
	}
	if got, want := fieldStarts(r.screen), []int{r.screen.addr(7, 7)}; !sameInts(got, want) {
		t.Errorf("fields = %v, want %v", got, want)
	}
}

func TestGUIRemoveAllClosesEveryWindowNewestFirst(t *testing.T) {
	r, before := withWindow(t)
	r.do("04110000" + "110a28" + windowCreate + "04520000")
	if len(r.screen.windows) != 2 {
		t.Fatalf("windows = %d", len(r.screen.windows))
	}
	r.do(removeAllGUI)
	if !bytes.Equal(r.screen.buffer, before) {
		t.Error("buffer differs from before the windows")
	}
	if len(r.screen.windows) != 0 {
		t.Error("windows left open")
	}
}

func TestGUIWindowThatDoesNotFitIsClippedAndEmptyOnesIgnored(t *testing.T) {
	r := newGUIRig(t)
	// Depth 0 or width 0: nothing is created.
	r.do("04110000" + "11071e" + wdsfHex("d951"+"00"+"0000"+"00"+"14") + wdsfHex("d951"+"00"+"0000"+"05"+"00") + "04520000")
	if len(r.screen.windows) != 0 {
		t.Fatalf("windows = %d", len(r.screen.windows))
	}
	// Near the lower right corner the rectangle is cut to the screen.
	r.do("04110000" + "11164c" + wdsfHex("d951"+"00"+"0000"+"05"+"14") + "04520000")
	if len(r.screen.windows) != 1 {
		t.Fatalf("windows = %d", len(r.screen.windows))
	}
	if w := r.screen.windows[0]; w.row != 21 || w.col != 75 || w.rows != 3 || w.cols != 5 {
		t.Errorf("window = %+v", *w)
	}
	r.do(removeAllGUI)
}

func TestGUIStructuredFieldsAreSkippedWithoutEnhanced(t *testing.T) {
	r := newGUIRig(t)
	r.proc.enhanced = false
	r.do(windowBase)
	before := r.buffer()
	r.do("04110000" + "11071e" + windowCreate + "04520000")
	if len(r.screen.windows) != 0 || !bytes.Equal(r.screen.buffer, before) {
		t.Error("a window was created without the enhanced interface")
	}
	h := newHarness(t, Options{})
	h.session.proc.process(h2b(t, windowBase+"11071e"+windowCreate))
	snap := h.session.Snapshot()
	if snap.Windows != nil || snap.ScrollBars != nil || snap.Selections != nil || snap.MouseEvents != nil {
		t.Errorf("plain snapshot carries GUI constructs: %+v", snap)
	}
	if h.session.Click(7, 31) || h.session.DoubleClick(7, 31) {
		t.Error("Click on a plain display must return false")
	}
}

func TestGUIWriteDataFillsEntryFieldAtWriteAddress(t *testing.T) {
	r := newGUIRig(t)
	r.do("04110028" + "11030a" + "1d4000200006" + e("abcdef") + "11030b" + wdsfHex("d954"+"80"+"00"+e("xy")) + "04520000")
	s := r.screen
	if got := b2h(s.buffer[s.addr(2, 10):s.addr(2, 16)]); got != e("xy")+"00000000" {
		t.Errorf("field = %s", got)
	}
	// Flag off, or not at the first position of a field: nothing happens.
	r.do("04110000" + "11030b" + wdsfHex("d954"+"00"+"00"+e("zz")) + "11030c" + wdsfHex("d954"+"80"+"00"+e("zz")) + "04520000")
	if got := r.row(2)[10:12]; got != "xy" {
		t.Errorf("field = %q", got)
	}
}
