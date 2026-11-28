package tn5250

// The GUI constructs of the enhanced interface as a Snapshot shows them: value types only, so a
// UI can keep them and draw real controls over the character grid. Rows and columns are
// 0-based, like the other Snapshot fields.

// GUIWindow is a window the host created (Create Window). The character cells of the border
// are in Snapshot.Cells; a UI may draw the window its own way over the rectangle.
type GUIWindow struct {
	// Row and Col are the top-left cell of the border.
	Row, Col int
	// Rows and Cols are the outer size, border included.
	Rows, Cols int
	// Title and Footer are the decoded texts ("" = none); TitleAlign and FooterAlign are
	// "center", "left" or "right".
	Title, Footer           string
	TitleAlign, FooterAlign string
}

// GUIScrollBar is a scroll bar the host defined (Define Scroll Bar Field, DDS SFLEND(*SCRBAR)).
type GUIScrollBar struct {
	// Row and Col are the top-left cell. A vertical bar is 3 columns wide (attribute, bar,
	// attribute), a horizontal one 1 row.
	Row, Col int
	// Length is the rows (vertical) or columns (horizontal) the bar occupies, arrows included.
	Length int
	// Horizontal is true for a horizontal bar.
	Horizontal bool
	// Total is the rows (columns) the application can scroll through; Pos the rows (columns)
	// above (left of) the first one shown.
	Total, Pos int
	// Page is the rows (columns) one page shows (what the slider stands for): Length for a
	// vertical bar, Length-2 for a horizontal one. The slider is Page/Total of the track
	// (the Length minus the two arrow cells) long and sits Pos/Total along it.
	Page int
}

// GUIChoice is one choice of a selection field as laid out on the screen.
type GUIChoice struct {
	// Row and Col are the first text cell; Width the number of text cells (TextSize).
	Row, Col, Width int
	// IndicatorCol is the cell of the radio button or check box character (-1 = none).
	IndicatorCol int
	// Text is the decoded choice text (without the < > of a push button box).
	Text string
	// Digits is the number shown before the text of a numeric choice ("" = none).
	Digits string
	// Selected is true for a selected choice.
	Selected bool
	// Available is false for a choice that is greyed out (unavailable).
	Available bool
	// Cursor is true when the selection cursor is on this choice.
	Cursor bool
	// Empty is a gap in the layout: nothing is drawn and the cursor skips it.
	Empty bool
	// NoBox is a push button drawn without a box.
	NoBox bool
	// Mnemonic is the 0-based offset in Text of the character that selects the choice from
	// the keyboard (-1 = none).
	Mnemonic int
}

// GUISeparator is the line a menu bar draws under itself.
type GUISeparator struct{ Row, Col, Length int }

// GUISelection is a selection field the host defined (Define Selection Field).
type GUISelection struct {
	// Row and Col are the cell of the field address (the leading attribute of the upper-left
	// choice's text).
	Row, Col int
	// Kind is one of the Selection* constants.
	Kind string
	// Style says how to draw it: one of StyleRadio, StyleCheck, StyleButton, StylePlain.
	Style string
	// Cursor is the index in Choices of the choice the selection cursor is on, -1 when the
	// cursor is elsewhere.
	Cursor int
	// Choices are in the order the host sent them (row-major).
	Choices []GUIChoice
	// HasSeparator is true when Separator holds the menu bar separator line.
	HasSeparator bool
	Separator    GUISeparator
}

// guiSnapshot fills the GUI fields of a snapshot from the screen.
func (snap *Snapshot) guiSnapshot(s *screen) {
	for _, w := range s.windows {
		gw := GUIWindow{Row: w.row, Col: w.col, Rows: w.rows, Cols: w.cols}
		if w.title != nil {
			gw.Title, gw.TitleAlign = w.title.text, w.title.align
		}
		if w.footer != nil {
			gw.Footer, gw.FooterAlign = w.footer.text, w.footer.align
		}
		snap.Windows = append(snap.Windows, gw)
	}
	for _, b := range s.scrollBars {
		page := b.size
		if b.horizontal {
			page = b.size - 2
		}
		snap.ScrollBars = append(snap.ScrollBars, GUIScrollBar{
			Row: s.rowOf(b.addr), Col: s.colOf(b.addr), Length: b.size, Horizontal: b.horizontal,
			Total: b.total, Pos: b.pos, Page: page,
		})
	}
	for _, sel := range s.selections {
		style := StylePlain
		switch {
		case isPushButtons(sel.kind) || sel.indicators == indButton:
			style = StyleButton
		case sel.indicators == indLeft && isSingleChoice(sel.kind):
			style = StyleRadio
		case sel.indicators == indLeft:
			style = StyleCheck
		}
		gs := GUISelection{Row: s.rowOf(sel.addr), Col: s.colOf(sel.addr), Kind: sel.kind, Style: style, Cursor: sel.cursor}
		for _, c := range sel.choices {
			gs.Choices = append(gs.Choices, GUIChoice{
				Row: c.row, Col: c.textCol, Width: c.textLen, IndicatorCol: c.indicatorCol,
				Text: c.text, Digits: c.digits,
				Selected: c.state == choiceSelected, Available: c.state != choiceUnavailable,
				Cursor: sel.cursor >= 0 && sel.choices[sel.cursor] == c,
				Empty:  c.empty, NoBox: c.noBox, Mnemonic: c.mnemonic,
			})
		}
		if sel.separator != nil && sel.separator.row >= 0 {
			gs.HasSeparator = true
			gs.Separator = GUISeparator{Row: sel.separator.row, Col: sel.separator.col, Length: sel.separator.length}
		}
		snap.Selections = append(snap.Selections, gs)
	}
}
