package mobile

import (
	"encoding/binary"
	"testing"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

func TestPackCarriesCharacterColourAndFlags(t *testing.T) {
	snap := tn5250.Snapshot{Rows: 1, Cols: 3, Cells: []tn5250.Cell{
		{Ch: 'A', Attr: 0x20},                  // green, plain
		{Ch: ' ', Attr: 0x24, Attribute: true}, // the attribute byte of an underlined field
		{Ch: 'é', Attr: 0x24, InField: true},   // underlined field data
	}}
	b := pack(snap)
	if len(b) != 3*CellBytes {
		t.Fatalf("len = %d, want %d", len(b), 3*CellBytes)
	}
	if ch := binary.LittleEndian.Uint32(b); ch != 'A' {
		t.Errorf("cell 0 character = %q", rune(ch))
	}
	if b[4] != ColorGreen || b[5] != 0 {
		t.Errorf("cell 0 colour/flags = %d/%08b", b[4], b[5])
	}
	if b[CellBytes+5]&FlagAttribute == 0 {
		t.Errorf("cell 1 must carry the attribute flag: %08b", b[CellBytes+5])
	}
	c2 := b[2*CellBytes:]
	if ch := binary.LittleEndian.Uint32(c2); ch != 'é' {
		t.Errorf("cell 2 character = %q", rune(ch))
	}
	if c2[5]&FlagInField == 0 || c2[5]&FlagUnderline == 0 {
		t.Errorf("cell 2 flags = %08b, want in-field and underline", c2[5])
	}
	if c2[6] != 0x24 {
		t.Errorf("cell 2 raw attribute = %#x", c2[6])
	}
}

func TestTerminalBeforeConnecting(t *testing.T) {
	term := NewTerminal(nil)
	if term.Rows() != 24 || term.Cols() != 80 || term.Connected() || term.Cells() != nil {
		t.Fatalf("a new terminal must be 24x80, not connected, without cells")
	}
	if term.Inhibited() != "none" {
		t.Errorf("Inhibited = %q", term.Inhibited())
	}
	term.Press("enter") // must not panic without a session
	term.TypeText("x")
	term.Close()
}

func TestSignonHelpersBeforeConnecting(t *testing.T) {
	term := NewTerminal(nil)
	if term.Hotspots() != nil || term.TapHotspot(0, 0) {
		t.Fatalf("without a session there are no hotspots")
	}
	if term.SignonScreen() || term.FillSignon("u", "p", true) {
		t.Fatalf("without a session there is no sign-on screen")
	}
}

// A wide terminal starts on a 24x80 screen and stays there until the host asks for 27x132.
// Rows, Cols and Cells must describe the same screen, or the app wraps the rows wrongly.
func TestSizeFollowsTheScreenNotTheRequest(t *testing.T) {
	session, err := tn5250.New(tn5250.Options{ScreenSize: "27x132", CodePage: 37}, tn5250.Events{})
	if err != nil {
		t.Fatal(err)
	}
	term := NewTerminal(nil)
	term.session = session
	if term.Rows() != 24 || term.Cols() != 80 {
		t.Fatalf("size = %dx%d, want 24x80", term.Rows(), term.Cols())
	}
	if got, want := len(term.Cells()), term.Rows()*term.Cols()*CellBytes; got != want {
		t.Fatalf("cells = %d bytes, want %d for the reported size", got, want)
	}
}

type quietListener struct{ changes int }

func (l *quietListener) ScreenChanged() { l.changes++ }
func (l *quietListener) Alarm()         {}
func (l *quietListener) Closed(string)  {}

func TestDemoScreenHasTheMenuAndItsHotspots(t *testing.T) {
	l := &quietListener{}
	term := NewTerminal(l)
	if err := term.Demo("menu"); err != nil {
		t.Fatal(err)
	}
	if !term.Connected() || term.Rows() != 24 || term.Cols() != 80 || l.changes == 0 {
		t.Fatalf("demo: connected=%v %dx%d changes=%d", term.Connected(), term.Rows(), term.Cols(), l.changes)
	}
	if term.Inhibited() != "none" {
		t.Fatalf("the demo keyboard is %q, want unlocked", term.Inhibited())
	}
	spots := term.Hotspots()
	options, keys := 0, 0
	for i := 0; i+HotspotBytes <= len(spots); i += HotspotBytes {
		switch spots[i+3] {
		case 1:
			options++
		case 2:
			keys++
		}
	}
	if options != 12 || keys != 6 {
		t.Fatalf("hotspots: %d options and %d keys, want 12 and 6: %s", options, keys, term.Text())
	}
	if term.CursorRow() != 19 || term.CursorCol() != 6 {
		t.Errorf("cursor at %d/%d, want the command line 19/6", term.CursorRow(), term.CursorCol())
	}
	// A tap on "5. Programming" types 5 on the command line and enters.
	if !term.TapHotspot(8, 12) {
		t.Fatal("the tap on option 5 was not taken")
	}
	if term.Inhibited() == "none" {
		t.Errorf("Enter was not pressed: the keyboard is still unlocked")
	}
}

// colours counts the cells of each colour in the row that holds the text.
func coloursOfRow(term *Terminal, row int) map[byte]int {
	out := map[byte]int{}
	cells := term.Cells()
	cols := term.Cols()
	for c := 0; c < cols; c++ {
		p := (row*cols + c) * CellBytes
		if binary.LittleEndian.Uint32(cells[p:]) != ' ' {
			out[cells[p+4]]++
		}
	}
	return out
}

func TestDemoSourceIsColoured(t *testing.T) {
	term := NewTerminal(&quietListener{})
	if err := term.Demo("source"); err != nil {
		t.Fatal(err)
	}
	// Row 5 (0-based) is "0002.00 // Order totals by customer": a comment, blue.
	comment := coloursOfRow(term, 5)
	if comment[ColorBlue] < 20 {
		t.Fatalf("the comment line has %d blue cells: %v\n%s", comment[ColorBlue], comment, term.Text())
	}
	// Row 13 is "0010.00 dow not %eof(ORDERS);": a keyword (turquoise) and a built-in (pink).
	loop := coloursOfRow(term, 13)
	if loop[ColorTurquoise] == 0 || loop[ColorPink] == 0 {
		t.Fatalf("the loop line has no keyword or built-in colour: %v", loop)
	}
	// The sequence numbers stay green, and so does everything with colouring off.
	if comment[ColorGreen] < 7 {
		t.Errorf("the sequence number must stay green: %v", comment)
	}
	term.SetSourceColors(false)
	if plain := coloursOfRow(term, 5); plain[ColorBlue] != 0 {
		t.Errorf("colouring is off, but the comment is still blue: %v", plain)
	}
	// The function keys of the screen are hotspots here too.
	if len(term.Hotspots()) < 6*HotspotBytes {
		t.Errorf("the key lines of the source screen have %d hotspots", len(term.Hotspots())/HotspotBytes)
	}
}

func TestColourSourceLeavesHostColoursAlone(t *testing.T) {
	cells := make([]byte, 3*CellBytes)
	cells[4] = ColorGreen                                                // plain green: takes the token colour
	cells[CellBytes+4] = ColorRed                                        // the host chose red: stays
	cells[2*CellBytes+4], cells[2*CellBytes+5] = ColorGreen, FlagReverse // reverse image: stays
	colourSource(cells, []byte{tn5250.TokKeyword, tn5250.TokKeyword, tn5250.TokKeyword})
	if cells[4] != ColorTurquoise || cells[CellBytes+4] != ColorRed || cells[2*CellBytes+4] != ColorGreen {
		t.Fatalf("colours = %d %d %d", cells[4], cells[CellBytes+4], cells[2*CellBytes+4])
	}
}

func TestNormalizeScan(t *testing.T) {
	for _, c := range []struct {
		symbology, payload string
		upc12              bool
		want               string
	}{
		{"VNBarcodeSymbologyEAN13", "0036000291452", true, "036000291452"},   // UPC-A as the camera reports it
		{"VNBarcodeSymbologyEAN13", "0036000291452", false, "0036000291452"}, // kept when the setting is off
		{"VNBarcodeSymbologyEAN13", "4006381333931", true, "4006381333931"},  // a real EAN-13 keeps 13 digits
		{"VNBarcodeSymbologyEAN8", "73513537", true, "73513537"},
		{"VNBarcodeSymbologyCode128", "0012345", true, "0012345"}, // only EAN-13 loses a zero
		{"VNBarcodeSymbologyCode128", " AB-12\r\n", true, "AB-12"},
		{"VNBarcodeSymbologyDataMatrix", "0109501101530003\x1d17250101", true, "010950110153000317250101"},
		{"VNBarcodeSymbologyQR", "", true, ""},
	} {
		if got := NormalizeScan(c.symbology, c.payload, c.upc12); got != c.want {
			t.Errorf("NormalizeScan(%q, %q, %v) = %q, want %q", c.symbology, c.payload, c.upc12, got, c.want)
		}
	}
}
