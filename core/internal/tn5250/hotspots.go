package tn5250

import "strconv"

// HotspotKind says what a tap on a hotspot does.
type HotspotKind int

const (
	// HotspotOption is a menu option ("5. Programming"): the tap types the number on the
	// command line and presses Enter.
	HotspotOption HotspotKind = 1
	// HotspotKey is a function key label ("F3=Exit"): the tap presses the key.
	HotspotKey HotspotKind = 2
)

// Hotspot is a stretch of one row that acts on a tap.
type Hotspot struct {
	Row, Col int // 0-based position of the first cell
	Length   int // number of cells
	Kind     HotspotKind
	Value    int // the option number, or the function key number (1-24)
}

// Hotspots finds the menu options and function key labels of the screen. The whole label
// is the hotspot ("5. Programming", "F3=Exit"), not only the number: a finger needs room.
// Text inside an input field is never a hotspot, and a screen without an input field has
// no menu options (there is no command line to type the number on).
func (s Snapshot) Hotspots() []Hotspot {
	if s.Cols <= 0 || len(s.Cells) < s.Rows*s.Cols {
		return nil
	}
	input := make([]bool, len(s.Cells))
	hasInput := false
	for _, f := range s.Fields {
		if f.Bypass {
			continue
		}
		hasInput = true
		for i := f.Start; i < f.Start+f.Length && i < len(input); i++ {
			if i >= 0 {
				input[i] = true
			}
		}
	}
	var out []Hotspot
	row := make([]rune, s.Cols)
	for r := 0; r < s.Rows; r++ {
		base := r * s.Cols
		for c := 0; c < s.Cols; c++ {
			ch := s.Cells[base+c].Ch
			if ch == 0 || input[base+c] {
				ch = ' ' // field text is not a label; a blank also ends a label there
			}
			row[c] = ch
		}
		for _, h := range rowHotspots(row) {
			if h.Kind == HotspotOption && !hasInput {
				continue
			}
			h.Row = r
			out = append(out, h)
		}
	}
	return out
}

// HotspotAt is the hotspot at a 0-based position, if there is one.
func (s Snapshot) HotspotAt(row, col int) (Hotspot, bool) {
	for _, h := range s.Hotspots() {
		if h.Row == row && col >= h.Col && col < h.Col+h.Length {
			return h, true
		}
	}
	return Hotspot{}, false
}

func isDigit(r rune) bool { return r >= '0' && r <= '9' }

// number reads one or two digits at i; n is 0 when there is none or a third digit follows.
func number(row []rune, i int) (n, next int) {
	j := i
	for j < len(row) && j < i+2 && isDigit(row[j]) {
		n = n*10 + int(row[j]-'0')
		j++
	}
	if j == i || (j < len(row) && isDigit(row[j])) {
		return 0, i
	}
	return n, j
}

// labelEnd is the column after a label that starts at i: it runs to the first gap of
// `gap` blanks or to the end of the text, without trailing blanks.
func labelEnd(row []rune, i, gap int) int {
	end, blanks := i, 0
	for j := i; j < len(row); j++ {
		if row[j] == ' ' {
			blanks++
			if blanks >= gap {
				break
			}
			continue
		}
		blanks = 0
		end = j + 1
	}
	return end
}

// keyAt reads a function key label that starts at i: F, PF or FP, the key number 1-24, then
// "=" or ":".
func keyAt(row []rune, i int) (n int, ok bool) {
	is := func(j int, upper rune) bool {
		return j < len(row) && (row[j] == upper || row[j] == upper+('a'-'A'))
	}
	j := i
	switch {
	case is(j, 'P') && is(j+1, 'F'), is(j, 'F') && is(j+1, 'P'):
		j += 2
	case is(j, 'F'):
		j++
	default:
		return 0, false
	}
	n, next := number(row, j)
	if n < 1 || n > 24 || next >= len(row) || (row[next] != '=' && row[next] != ':') {
		return 0, false
	}
	return n, true
}

// rowHotspots finds the hotspots of one row of text; Row is left 0.
func rowHotspots(row []rune) []Hotspot {
	var out []Hotspot
	blankSoFar := true
	for i := 0; i < len(row); i++ {
		ch := row[i]
		if ch == ' ' {
			continue
		}
		atWord := i == 0 || row[i-1] == ' '
		// The start of the row, or a new column of a menu with two columns.
		atColumn := blankSoFar || (i >= 2 && row[i-1] == ' ' && row[i-2] == ' ')
		blankSoFar = false
		if !atWord {
			continue
		}

		// F3=Exit, PF3=Exit, FP3=Exit, F3:Exit
		if n, ok := keyAt(row, i); ok {
			end := labelEnd(row, i, 2)
			// "F3=Exit F4=Prompt": one blank between labels still makes two hotspots.
			for k := i + 1; k < end; k++ {
				if row[k-1] == ' ' {
					if _, next := keyAt(row, k); next {
						end = k - 1
						break
					}
				}
			}
			out = append(out, Hotspot{Col: i, Length: end - i, Kind: HotspotKey, Value: n})
			i = end
			continue
		}

		// 5. Programming
		if isDigit(ch) && atColumn {
			n, next := number(row, i)
			if n >= 1 && next+2 < len(row) && row[next] == '.' && row[next+1] == ' ' {
				text := next + 1
				for text < len(row) && row[text] == ' ' {
					text++
				}
				if text < len(row) && text-next <= 4 {
					end := labelEnd(row, text, 3)
					out = append(out, Hotspot{Col: i, Length: end - i, Kind: HotspotOption, Value: n})
					i = end
				}
			}
		}
	}
	return out
}

// TapHotspot acts on the hotspot at a 0-based position: a menu option is typed on the
// command line (the first input field) and entered, a function key label presses its key.
// It returns false, and does nothing, when there is no hotspot there or the keyboard is
// locked.
func (s *Session) TapHotspot(row, col int) bool {
	h, ok := s.Snapshot().HotspotAt(row, col)
	if !ok {
		return false
	}
	if o := s.OIA(true); o.InputInhibited != "" && o.InputInhibited != "none" {
		return false
	}
	switch h.Kind {
	case HotspotKey:
		a := PF(h.Value)
		if a == "" {
			return false
		}
		s.Press(a)
	case HotspotOption:
		s.Press(ActionHome)
		s.Press(ActionEraseEOF)
		s.Type(strconv.Itoa(h.Value))
		s.Press(ActionEnter)
	default:
		return false
	}
	return true
}
