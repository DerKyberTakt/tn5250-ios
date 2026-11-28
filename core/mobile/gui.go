package mobile

import (
	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// The enhanced 5250 interface for the app: windows, selection fields and scroll bars as JSON
// to draw controls from, the cells those controls replace, and a tap on one of them.

// FlagControl is the flag bit of byte 7 of a cell (the spare byte): a control of the
// enhanced interface is drawn in place of this cell's character.
const FlagControl = 1 << 0

// SetEnhanced asks for the enhanced 5250 interface from the next Connect on: the host then
// sends windows, selection fields and scroll bars as such, and Gui describes them. Off (the
// default), the host draws all of it with characters.
func (t *Terminal) SetEnhanced(on bool) {
	t.mu.Lock()
	t.enhanced = on
	t.mu.Unlock()
}

type guiWindowJSON struct {
	Row         int    `json:"row"`
	Col         int    `json:"col"`
	Rows        int    `json:"rows"`
	Cols        int    `json:"cols"`
	Title       string `json:"title"`
	TitleAlign  string `json:"titleAlign"`
	Footer      string `json:"footer"`
	FooterAlign string `json:"footerAlign"`
}

type guiBarJSON struct {
	Row        int  `json:"row"`
	Col        int  `json:"col"`
	Horizontal bool `json:"horizontal"`
	Size       int  `json:"size"`
	Total      int  `json:"total"`
	Pos        int  `json:"pos"`
	Page       int  `json:"page"`
}

type guiChoiceJSON struct {
	Row       int    `json:"row"`
	Col       int    `json:"col"`
	Length    int    `json:"length"`
	Indicator int    `json:"indicator"`
	State     string `json:"state"`
	Empty     bool   `json:"empty"`
	NoBox     bool   `json:"noBox"`
	Mnemonic  int    `json:"mnemonic"`
}

type guiSelectionJSON struct {
	Style     string          `json:"style"`
	Cursor    int             `json:"cursor"`
	Choices   []guiChoiceJSON `json:"choices"`
	SepRow    int             `json:"sepRow"`
	SepCol    int             `json:"sepCol"`
	SepLength int             `json:"sepLength"`
}

type guiJSON struct {
	Windows    []guiWindowJSON    `json:"windows"`
	Bars       []guiBarJSON       `json:"bars"`
	Selections []guiSelectionJSON `json:"selections"`
}

func align(a string) string {
	if a == "left" || a == "right" {
		return a
	}
	return "center"
}

// Gui describes the controls of the enhanced interface on the screen, as JSON:
//
//	{"windows":    [{"row","col","rows","cols","title","titleAlign","footer","footerAlign"}],
//	 "bars":       [{"row","col","horizontal","size","total","pos","page"}],
//	 "selections": [{"style","cursor","choices":[{"row","col","length","indicator","state",
//	                 "empty","noBox","mnemonic"}],"sepRow","sepCol","sepLength"}]}
//
// Rows and columns count from 0. A window's rectangle includes its border. A bar's size is
// the cells it is long (a vertical one is three cells wide), total the rows or columns that
// can be scrolled through, pos how many come before the first shown, page how many show at
// once. A selection's style is "radio", "check", "button" or "plain"; cursor is the choice
// the selection cursor is on (-1 = none); a choice's state is "available", "selected" or
// "unavailable"; indicator is the column of its radio button or check box (-1 = none);
// mnemonic the offset of its mnemonic letter (-1 = none); sepRow -1 = no separator line.
// Empty text when the screen has none of these.
func (t *Terminal) Gui() string {
	s := t.current()
	if s == nil {
		return ""
	}
	snap := s.Snapshot()
	if len(snap.Windows) == 0 && len(snap.ScrollBars) == 0 && len(snap.Selections) == 0 {
		return ""
	}
	out := guiJSON{Windows: []guiWindowJSON{}, Bars: []guiBarJSON{}, Selections: []guiSelectionJSON{}}
	for _, w := range snap.Windows {
		out.Windows = append(out.Windows, guiWindowJSON{Row: w.Row, Col: w.Col, Rows: w.Rows, Cols: w.Cols,
			Title: w.Title, TitleAlign: align(w.TitleAlign), Footer: w.Footer, FooterAlign: align(w.FooterAlign)})
	}
	for _, b := range snap.ScrollBars {
		out.Bars = append(out.Bars, guiBarJSON{Row: b.Row, Col: b.Col, Horizontal: b.Horizontal, Size: b.Length,
			Total: b.Total, Pos: b.Pos, Page: b.Page})
	}
	for _, sel := range snap.Selections {
		js := guiSelectionJSON{Style: sel.Style, Cursor: sel.Cursor, Choices: []guiChoiceJSON{}, SepRow: -1}
		for _, c := range sel.Choices {
			state := "available"
			switch {
			case !c.Available:
				state = "unavailable"
			case c.Selected:
				state = "selected"
			}
			js.Choices = append(js.Choices, guiChoiceJSON{Row: c.Row, Col: c.Col, Length: c.Width, Indicator: c.IndicatorCol,
				State: state, Empty: c.Empty, NoBox: c.NoBox, Mnemonic: c.Mnemonic})
		}
		if sel.HasSeparator {
			js.SepRow, js.SepCol, js.SepLength = sel.Separator.Row, sel.Separator.Col, sel.Separator.Length
		}
		out.Selections = append(out.Selections, js)
	}
	return marshal(out)
}

// Click is a tap on a cell (0-based) for the enhanced interface: on a choice it moves the
// selection cursor there and selects it, on a push button it presses it, on a scroll bar it
// scrolls (an arrow by one line, the track by a page), and beside an open pull-down it
// closes that. False when the cell holds none of these: the tap is then an ordinary one.
func (t *Terminal) Click(row, col int) bool {
	if s := t.current(); s != nil {
		return s.Click(row, col)
	}
	return false
}

// markControls flags the cells whose characters a drawn control replaces: the border of a
// window (its top and bottom row and three columns at each side), the radio button or check
// box character of a choice, the < and > around a push button, and the line under a menu bar.
// The choice the selection cursor is on loses its reverse image: on a character display that
// is how the cursor shows, here a frame is drawn around the choice.
func markControls(cells []byte, snap tn5250.Snapshot) {
	rows, cols := snap.Rows, snap.Cols
	mark := func(row, col int) {
		if row < 0 || row >= rows || col < 0 || col >= cols {
			return
		}
		if p := (row*cols+col)*CellBytes + 7; p < len(cells) {
			cells[p] |= FlagControl
		}
	}
	for _, w := range snap.Windows {
		for r := 0; r < w.Rows; r++ {
			for c := 0; c < w.Cols; c++ {
				if r == 0 || r == w.Rows-1 || c < 3 || c >= w.Cols-3 {
					mark(w.Row+r, w.Col+c)
				}
			}
		}
	}
	for _, sel := range snap.Selections {
		for i, c := range sel.Choices {
			if c.Empty {
				continue
			}
			if i == sel.Cursor && c.Row >= 0 && c.Row < rows {
				for k := 0; k < c.Width && c.Col+k < cols; k++ {
					if p := (c.Row*cols+c.Col+k)*CellBytes + 5; c.Col+k >= 0 && p < len(cells) {
						cells[p] &^= FlagReverse
					}
				}
			}
			if c.IndicatorCol >= 0 && (sel.Style == tn5250.StyleRadio || sel.Style == tn5250.StyleCheck) {
				mark(c.Row, c.IndicatorCol)
			}
			if sel.Style == tn5250.StyleButton && !c.NoBox {
				open, closing := -1, -1
				for i := 0; i < c.Width; i++ {
					at := c.Row*cols + c.Col + i
					if c.Col+i >= cols || at >= len(snap.Cells) {
						break
					}
					switch snap.Cells[at].Ch {
					case '<':
						if open < 0 {
							open = i
						}
					case '>':
						closing = i
					}
				}
				if open >= 0 {
					mark(c.Row, c.Col+open)
				}
				if closing > open {
					mark(c.Row, c.Col+closing)
				}
			}
		}
		if sel.HasSeparator {
			for i := 0; i < sel.Separator.Length; i++ {
				mark(sel.Separator.Row, sel.Separator.Col+i)
			}
		}
	}
}
