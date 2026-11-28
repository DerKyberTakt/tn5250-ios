package mobile

import (
	"encoding/json"
	"strings"
	"testing"
)

func demoGui(t *testing.T, kind string) (*Terminal, guiJSON) {
	t.Helper()
	term := NewTerminal(&quietListener{})
	if err := term.Demo(kind); err != nil {
		t.Fatal(err)
	}
	var g guiJSON
	if js := term.Gui(); js != "" {
		if err := json.Unmarshal([]byte(js), &g); err != nil {
			t.Fatalf("Gui: %v in %s", err, js)
		}
	}
	return term, g
}

func TestGuiIsEmptyOnAPlainScreen(t *testing.T) {
	term, _ := demoGui(t, "menu")
	if js := term.Gui(); js != "" {
		t.Errorf("Gui on a plain screen = %s", js)
	}
	for i, b := range term.Cells() {
		if i%CellBytes == 7 && b != 0 {
			t.Fatalf("cell %d is flagged as a control on a plain screen", i/CellBytes)
		}
	}
	if term.Click(4, 10) {
		t.Error("a click on a plain screen was taken")
	}
}

func TestGuiDescribesTheEnhancedDemoScreen(t *testing.T) {
	term, g := demoGui(t, "window")
	if len(g.Windows) != 1 || len(g.Bars) != 1 || len(g.Selections) != 2 {
		t.Fatalf("windows %d, bars %d, selections %d", len(g.Windows), len(g.Bars), len(g.Selections))
	}
	if w := g.Windows[0]; w.Row != 6 || w.Col != 29 || w.Rows != 11 || w.Cols != 36 || w.Title != "Shipping" || w.TitleAlign != "center" {
		t.Errorf("window = %+v", w)
	}
	if b := g.Bars[0]; b.Row != 4 || b.Col != 76 || b.Horizontal || b.Size != 10 || b.Total != 120 || b.Pos != 30 || b.Page != 10 {
		t.Errorf("bar = %+v", b)
	}
	radio, buttons := g.Selections[0], g.Selections[1]
	if radio.Style != "radio" || len(radio.Choices) != 3 || radio.SepRow != -1 {
		t.Fatalf("radio = %+v", radio)
	}
	// Demo chose the second radio button with a click.
	if radio.Choices[0].State != "available" || radio.Choices[1].State != "selected" || radio.Cursor != 1 {
		t.Errorf("radio states = %+v, cursor %d", radio.Choices, radio.Cursor)
	}
	if c := radio.Choices[1]; c.Row != 11 || c.Col != 37 || c.Length != 12 || c.Indicator != 35 {
		t.Errorf("second radio choice = %+v", c)
	}
	if buttons.Style != "button" || len(buttons.Choices) != 2 || buttons.Choices[1].Row != 14 {
		t.Fatalf("buttons = %+v", buttons)
	}
	// Both buttons stay inside the window (its inner columns are 32 to 61).
	for _, c := range buttons.Choices {
		if c.Col < 32 || c.Col+c.Length-1 > 61 {
			t.Errorf("button outside the window: %+v", c)
		}
	}
	if !strings.Contains(term.Text(), "<Enter=OK>") {
		t.Errorf("the buttons are not on the character screen:\n%s", term.Text())
	}
}

func TestCellsFlagWhatAControlReplaces(t *testing.T) {
	term, g := demoGui(t, "window")
	cells := term.Cells()
	flagged := func(row, col int) bool { return cells[(row*80+col)*CellBytes+7]&FlagControl != 0 }
	char := func(row, col int) rune {
		p := (row*80 + col) * CellBytes
		return rune(uint32(cells[p]) | uint32(cells[p+1])<<8 | uint32(cells[p+2])<<16 | uint32(cells[p+3])<<24)
	}
	w := g.Windows[0]
	for _, c := range []struct {
		name     string
		row, col int
		want     bool
	}{
		{"top left corner", w.Row, w.Col + 1, true},
		{"top edge", w.Row, w.Col + 10, true},
		{"left edge", w.Row + 3, w.Col + 1, true},
		{"right edge", w.Row + 3, w.Col + w.Cols - 2, true},
		{"bottom edge", w.Row + w.Rows - 1, w.Col + 10, true},
		{"text in the window", 8, 34, false},
		{"radio indicator", 11, 35, true},
		{"radio text", 11, 37, false},
		{"list text beside the window", 5, 10, false},
	} {
		if flagged(c.row, c.col) != c.want {
			t.Errorf("%s (%d,%d): flagged = %v, want %v", c.name, c.row, c.col, !c.want, c.want)
		}
	}
	// The radio button under the selection cursor is not shown in reverse image: its frame
	// is drawn instead. Its attribute byte still says reverse.
	cursor := g.Selections[0].Choices[g.Selections[0].Cursor]
	if p := (cursor.Row*80 + cursor.Col) * CellBytes; cells[p+5]&FlagReverse != 0 || cells[p+6] != 0x21 {
		t.Errorf("cursor choice: flags %02x, attribute %02x", cells[p+5], cells[p+6])
	}
	// The < and > of each push button are replaced by its drawn box; its text is not.
	for _, b := range g.Selections[1].Choices {
		for i := 0; i < b.Length; i++ {
			ch := char(b.Row, b.Col+i)
			if (ch == '<' || ch == '>') != flagged(b.Row, b.Col+i) {
				t.Errorf("button cell (%d,%d) %q: flagged = %v", b.Row, b.Col+i, ch, flagged(b.Row, b.Col+i))
			}
		}
	}
}

func TestClickSelectsAChoiceAndLeavesPlainCellsAlone(t *testing.T) {
	term, _ := demoGui(t, "window")
	if !term.Click(12, 38) {
		t.Fatal("a click on the third radio button was not taken")
	}
	var g guiJSON
	if err := json.Unmarshal([]byte(term.Gui()), &g); err != nil {
		t.Fatal(err)
	}
	if c := g.Selections[0].Choices; c[1].State != "available" || c[2].State != "selected" || g.Selections[0].Cursor != 2 {
		t.Errorf("after the click: %+v, cursor %d", c, g.Selections[0].Cursor)
	}
	// Inside the window but on no control.
	if term.Click(8, 40) {
		t.Error("a click on plain window text was taken")
	}
}
