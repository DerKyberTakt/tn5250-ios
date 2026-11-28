package tn5250

import (
	"strings"
	"testing"
)

func spots(text string) []Hotspot { return rowHotspots([]rune(text)) }

func label(text string, h Hotspot) string { return string([]rune(text)[h.Col : h.Col+h.Length]) }

func TestRowHotspotsMenuOptions(t *testing.T) {
	row := "     1. User tasks                                                              "
	got := spots(row)
	if len(got) != 1 || got[0].Kind != HotspotOption || got[0].Value != 1 {
		t.Fatalf("got %+v", got)
	}
	if l := label(row, got[0]); l != "1. User tasks" {
		t.Errorf("label = %q: the whole option is the hotspot", l)
	}

	row = "    90. Sign off"
	got = spots(row)
	if len(got) != 1 || got[0].Value != 90 || label(row, got[0]) != "90. Sign off" {
		t.Fatalf("got %+v", got)
	}
}

func TestRowHotspotsTwoMenuColumns(t *testing.T) {
	row := "  1. Work with libraries          11. Work with output queues  "
	got := spots(row)
	if len(got) != 2 {
		t.Fatalf("got %+v, want two options", got)
	}
	if label(row, got[0]) != "1. Work with libraries" || got[0].Value != 1 {
		t.Errorf("first = %q %d", label(row, got[0]), got[0].Value)
	}
	if label(row, got[1]) != "11. Work with output queues" || got[1].Value != 11 {
		t.Errorf("second = %q %d", label(row, got[1]), got[1].Value)
	}
}

func TestRowHotspotsFunctionKeys(t *testing.T) {
	row := " F3=Exit   F4=Prompt   F9=Retrieve   F12=Cancel   F13=Information Assistant"
	got := spots(row)
	want := []struct {
		n    int
		text string
	}{{3, "F3=Exit"}, {4, "F4=Prompt"}, {9, "F9=Retrieve"}, {12, "F12=Cancel"}, {13, "F13=Information Assistant"}}
	if len(got) != len(want) {
		t.Fatalf("got %d hotspots %+v, want %d", len(got), got, len(want))
	}
	for i, w := range want {
		if got[i].Kind != HotspotKey || got[i].Value != w.n || label(row, got[i]) != w.text {
			t.Errorf("%d: %q key %d, want %q key %d", i, label(row, got[i]), got[i].Value, w.text, w.n)
		}
	}

	// One blank between labels, and the other spellings.
	row = "F3=Exit F12=Cancel PF5=Refresh FP6:Print"
	got = spots(row)
	if len(got) != 4 || label(row, got[0]) != "F3=Exit" || label(row, got[1]) != "F12=Cancel" ||
		got[2].Value != 5 || got[3].Value != 6 {
		t.Fatalf("got %+v", got)
	}
}

func TestRowHotspotsLeavesOrdinaryTextAlone(t *testing.T) {
	for _, row := range []string{
		"***** Welcome to IBM i 7.5 *****",
		"*** PUB400.COM is now 25 years old. Time to progress...",
		"Password (max. 128):",
		"File  . . . . . :   QRPGLESRC",
		"Press F3 to leave, or see option 5. Then go on.",
		"F25=Nothing   F0=Nothing   Fx=Nothing",
		"  123. Three digits are not a menu option",
		"  0. Zero is not a menu option",
	} {
		if got := spots(row); len(got) != 0 {
			t.Errorf("%q: got %+v, want no hotspot", row, got)
		}
	}
}

// menuScreen is a small menu: two options, a command line (an input field) and a key line.
func menuScreen(h *harness) {
	h.host("0440" + "04110008" +
		sba(3, 6) + e("1. User tasks") +
		sba(4, 6) + e("2. Office tasks") +
		sba(20, 2) + "1d" + "4000" + "20" + "0020" +
		sba(22, 2) + e("F3=Exit   F12=Cancel") +
		"04520000")
}

func TestHotspotsOfAScreen(t *testing.T) {
	h := kbHarness(t)
	menuScreen(h)
	if h.state().inputInhibited != inhibitNone {
		t.Fatalf("keyboard is %s, want unlocked", h.state().inputInhibited)
	}
	got := h.session.Snapshot().Hotspots()
	if len(got) != 4 {
		t.Fatalf("got %+v, want 2 options and 2 keys", got)
	}
	if got[0].Row != 2 || got[0].Col != 5 || got[0].Kind != HotspotOption || got[0].Value != 1 {
		t.Errorf("first = %+v", got[0])
	}
	if got[3].Row != 21 || got[3].Kind != HotspotKey || got[3].Value != 12 {
		t.Errorf("last = %+v", got[3])
	}
	if _, ok := h.session.Snapshot().HotspotAt(2, 12); !ok {
		t.Errorf("a tap on the words of the option must hit it")
	}
	if _, ok := h.session.Snapshot().HotspotAt(10, 10); ok {
		t.Errorf("an empty row has no hotspot")
	}
}

func TestTapMenuOptionTypesItAndEnters(t *testing.T) {
	h := kbHarness(t)
	menuScreen(h)
	h.session.Type("junk") // what was on the command line is replaced
	before := len(h.sent)
	if !h.session.TapHotspot(3, 12) {
		t.Fatal("the tap on option 2 was not taken")
	}
	if got := strings.TrimRight(h.fieldText(0), " \x00"); got != "2" {
		t.Errorf("command line = %q, want 2", got)
	}
	if len(h.sent) != before+1 {
		t.Fatalf("sent %d records, want 1 (Enter)", len(h.sent)-before)
	}
	// The keyboard is locked now: a second tap does nothing.
	if h.session.TapHotspot(2, 12) {
		t.Errorf("a tap while the keyboard is locked must not be taken")
	}
}

func TestTapFunctionKeyLabelPressesTheKey(t *testing.T) {
	h := kbHarness(t)
	menuScreen(h)
	before := len(h.sent)
	if !h.session.TapHotspot(21, 3) {
		t.Fatal("the tap on F3=Exit was not taken")
	}
	if len(h.sent) != before+1 {
		t.Fatalf("sent %d records, want 1", len(h.sent)-before)
	}
	if h.session.TapHotspot(10, 10) {
		t.Errorf("a tap on nothing must not be taken")
	}
}

func TestNoMenuOptionsWithoutACommandLine(t *testing.T) {
	h := kbHarness(t)
	h.host("0440" + "04110008" + sba(3, 6) + e("1. User tasks") + sba(22, 2) + e("F3=Exit") + "04520000")
	got := h.session.Snapshot().Hotspots()
	if len(got) != 1 || got[0].Kind != HotspotKey {
		t.Fatalf("got %+v, want only the key: there is no field to type an option into", got)
	}
}
