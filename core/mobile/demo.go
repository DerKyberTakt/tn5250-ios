package mobile

import (
	"fmt"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/ebcdic"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// Demo puts a built-in screen on the terminal without a host: the look of the screen, its
// hotspots, the source colours and the keyboard can be shown (and photographed in a
// simulator run) with no network. kind is "menu" (a main menu, the default) or "source"
// (a source member in SEU). Nothing answers: a key that asks the host leaves the keyboard
// locked.
func (t *Terminal) Demo(kind string) error {
	t.Close()
	session, err := tn5250.New(tn5250.Options{ScreenSize: "24x80", CodePage: 37}, tn5250.Events{
		Send:   func(_, _ []byte) {},
		Update: func() { t.listener.ScreenChanged() },
		Alarm:  func() { t.listener.Alarm() },
	})
	if err != nil {
		return err
	}
	if kind == "source" {
		session.Feed(demoSource())
	} else {
		session.Feed(demoMenu())
	}
	t.mu.Lock()
	t.session, t.conn, t.demo = session, nil, true
	t.mu.Unlock()
	t.listener.ScreenChanged()
	return nil
}

// 5250 attribute bytes used by the demo screens.
const (
	demoGreen = 0x20
	demoWhite = 0x22
	demoBlue  = 0x3a
	demoField = 0x24 // green, underlined
)

// demoScreen collects the orders of one Write To Display.
type demoScreen struct {
	cp *ebcdic.CodePage
	p  []byte
}

func newDemoScreen() *demoScreen {
	d := &demoScreen{cp: ebcdic.MustGet(37)}
	d.p = append(d.p, 0x04, 0x40)             // Clear Unit
	d.p = append(d.p, 0x04, 0x11, 0x00, 0x08) // Write To Display, unlock the keyboard
	return d
}

// at is Set Buffer Address (1-based row and column).
func (d *demoScreen) at(row, col int) { d.p = append(d.p, 0x11, byte(row), byte(col)) }

// text writes an attribute byte at row/col and the text after it, then back to green.
func (d *demoScreen) text(row, col int, attr byte, s string) {
	d.at(row, col)
	d.p = append(d.p, attr)
	d.p = append(d.p, d.cp.EncodeString(s)...)
	d.p = append(d.p, demoGreen)
}

// field starts an input field of the given length after row/col.
func (d *demoScreen) field(row, col, length int) {
	d.at(row, col)
	d.p = append(d.p, 0x1d, 0x40, 0x00, demoField, byte(length>>8), byte(length))
}

// record wraps the orders as one host record: GDS header, data, IAC EOR.
func (d *demoScreen) record(cursorRow, cursorCol int) []byte {
	p := append(d.p, 0x13, byte(cursorRow), byte(cursorCol)) // Insert Cursor
	total := 10 + len(p)
	out := []byte{byte(total >> 8), byte(total), 0x12, 0xa0, 0, 0, 4, 0, 0, tn5250.OpPutGet}
	for _, b := range p {
		out = append(out, b)
		if b == 0xff {
			out = append(out, 0xff) // telnet: a data byte 255 is doubled
		}
	}
	return append(out, 0xff, 0xef)
}

// demoMenu is a main menu with a command line.
func demoMenu() []byte {
	d := newDemoScreen()
	d.text(1, 1, demoGreen, "MAIN")
	d.text(1, 32, demoWhite, "IBM i Main Menu")
	d.text(2, 61, demoGreen, "System:   DEMO")
	d.text(3, 1, demoBlue, "Select one of the following:")
	options := []string{
		" 1. User tasks", " 2. Office tasks", " 3. General system tasks",
		" 4. Files, libraries, and folders", " 5. Programming", " 6. Communications",
		" 7. Define or change the system", " 8. Problem handling", " 9. Display a menu",
		"10. Information Assistant options", "11. IBM i Access tasks",
	}
	for i, o := range options {
		d.text(5+i, 4, demoGreen, o)
	}
	d.text(17, 4, demoGreen, "90. Sign off")
	d.text(19, 1, demoBlue, "Selection or command")
	d.text(20, 1, demoGreen, "===>")
	d.field(20, 6, 73)
	d.text(22, 1, demoBlue, "F3=Exit   F4=Prompt   F9=Retrieve   F12=Cancel   F13=Information Assistant")
	d.text(23, 1, demoBlue, "F23=Set initial menu")
	return d.record(20, 7)
}

// demoSource is a free-form RPG member in SEU browse mode.
func demoSource() []byte {
	d := newDemoScreen()
	d.text(1, 1, demoGreen, "Columns . . . :    1  71            Browse                  DEMOLIB/QRPGLESRC")
	d.text(2, 1, demoGreen, "SEU==>")
	d.field(2, 8, 50)
	d.text(2, 72, demoGreen, "ORDTOT")
	d.text(3, 1, demoGreen, "FMT **  ...+... 1 ...+... 2 ...+... 3 ...+... 4 ...+... 5 ...+... 6 ...+... 7")
	d.text(4, 8, demoGreen, "*************** Beginning of data *************************************")
	source := []string{
		"**free",
		"// Order totals by customer",
		"ctl-opt dftactgrp(*no) actgrp(*new);",
		"dcl-f ORDERS keyed usage(*input);",
		"dcl-s total packed(11:2) inz(0);",
		"dcl-s name varchar(30);",
		"",
		"setll *loval ORDERS;",
		"read ORDERS;",
		"dow not %eof(ORDERS);",
		"  if ORSTAT = 'O' and ORAMT > 100.00;",
		"    total += ORAMT;",
		"  endif;",
		"  read ORDERS;",
		"enddo;",
		"exec sql select CUNAME into :name from CUSTOMER where CUNO = 1001;",
		"*inlr = *on;",
	}
	for i, line := range source {
		// No attribute byte in front: the sequence number starts in column 1 and the
		// source in column 9, as on a real SEU screen.
		d.at(5+i, 1)
		d.p = append(d.p, d.cp.EncodeString(fmt.Sprintf("%04d.00 %s", i+1, line))...)
	}
	d.text(23, 1, demoBlue, "F3=Exit   F5=Refresh   F9=Retrieve   F10=Cursor   F11=Toggle   F12=Cancel")
	d.text(24, 1, demoBlue, "F16=Repeat find       F24=More keys")
	return d.record(2, 9)
}
