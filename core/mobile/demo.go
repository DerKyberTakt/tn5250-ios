package mobile

import (
	"fmt"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/ebcdic"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// Demo puts a built-in screen on the terminal without a host: the look of the screen, its
// hotspots, the source colours and the keyboard can be shown (and photographed in a
// simulator run) with no network. kind is "menu" (a main menu, the default), "source"
// (a source member in SEU) or "window" (the enhanced interface: a list with a scroll bar
// under a window with radio buttons and push buttons). On those three nothing answers: a
// key that asks the host leaves the keyboard locked.
//
// kind "tour" is a session with a canned host (see tourHost): a sign-on screen, a menu, a
// list of orders that rolls, the display of one order and a source member, each answering
// the keys the way a system does. DemoScene says which of them is shown.
func (t *Terminal) Demo(kind string) error {
	t.Close()
	var host *tourHost
	if kind == "tour" {
		host = newTourHost()
	}
	var session *tn5250.Session
	var err error
	session, err = tn5250.New(tn5250.Options{ScreenSize: "24x80", CodePage: 37, Enhanced: kind == "window"}, tn5250.Events{
		Send: func(b, _ []byte) {
			if host != nil {
				host.receive(session, b)
			}
		},
		Update: func() { t.listener.ScreenChanged() },
		Alarm:  func() { t.listener.Alarm() },
	})
	if err != nil {
		return err
	}
	switch kind {
	case "tour":
		session.Feed(host.first())
	case "source":
		session.Feed(demoSource())
	case "window":
		session.Feed(demoWindow())
		session.Click(11, 37) // the second radio button is the chosen one
	default:
		session.Feed(demoMenu())
	}
	t.mu.Lock()
	t.session, t.conn, t.demo, t.tour = session, nil, true, host
	t.mu.Unlock()
	t.listener.ScreenChanged()
	return nil
}

// DemoScene is the screen a tour shows: "signon", "menu", "orders", "order" or "source".
// It is "" when the terminal is not in a tour (connected to a host, or one of the still
// demo screens).
func (t *Terminal) DemoScene() string {
	t.mu.Lock()
	host, demo := t.tour, t.demo
	t.mu.Unlock()
	if host == nil || !demo {
		return ""
	}
	return host.sceneName()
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
func demoSource() []byte { return demoSourceScreen().record(2, 9) }

// demoSourceScreen is the SEU screen before its cursor is placed.
func demoSourceScreen() *demoScreen {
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
	return d
}

// wdsf appends a Write to Display Structured Field order of class D9 with the given type.
func (d *demoScreen) wdsf(kind byte, body ...byte) {
	n := len(body) + 4
	d.p = append(d.p, 0x15, byte(n>>8), byte(n), 0xd9, kind)
	d.p = append(d.p, body...)
}

// choice is the choice text minor structure of a selection field; aid is the key a push
// button sends (0 = none).
func (d *demoScreen) choice(text string, aid byte) []byte {
	flags := byte(0)
	extra := []byte{}
	if aid != 0 {
		flags |= 0x04
		extra = append(extra, aid)
	}
	body := append([]byte{0x10, flags, 0x00, 0x80}, extra...)
	body = append(body, d.cp.EncodeString(text)...)
	return append([]byte{byte(len(body) + 1)}, body...)
}

// demoWindow is a list with a scroll bar and, on top of it, a window with a title, radio
// buttons and two push buttons: what a program with DDS windows and selection fields sends
// to a terminal with the enhanced interface.
func demoWindow() []byte {
	d := newDemoScreen()
	d.text(1, 31, demoWhite, "Work with Orders")
	d.text(3, 2, demoBlue, "Opt  Order    Customer                    Amount   Status")
	customers := []string{"Northwind Traders", "Blue Harbor Foods", "Alpine Outfitters", "Cedar Lane Books", "Summit Hardware",
		"Lakeside Dairy", "Orchard Supply", "Granite Tools", "Harvest Bakery", "Coastal Marine"}
	for i, name := range customers {
		d.field(5+i, 3, 1)
		d.text(5+i, 6, demoGreen, fmt.Sprintf("%06d   %-24s %9.2f   %s", 100123+i*7, name, 184.50+float64(i)*61.25,
			[]string{"Open", "Shipped", "Open", "Held"}[i%4]))
	}
	// A vertical scroll bar beside the list: 120 records, the first shown is the 31st.
	d.at(5, 77)
	d.wdsf(0x53, 0x00, 0x00, 0, 0, 0, 120, 0, 0, 0, 30, 10)
	d.text(22, 2, demoBlue, "F3=Exit   F5=Refresh   F6=Add   F12=Cancel")

	// The window: 9 rows and 30 columns inside, a border, a centred title.
	title := d.cp.EncodeString("Shipping")
	window := []byte{0x00, 0x00, 0x00, 9, 30,
		0x0d, 0x01, 0x00, 0x21, 0x3b, 0x4b, 0x60, 0x4b, 0x4f, 0x4f, 0x7a, 0x60, 0x7a}
	window = append(window, byte(len(title)+6), 0x10, 0x00, 0x00, 0x00, 0x00)
	window = append(window, title...)
	d.at(7, 30)
	d.wdsf(0x51, window...)
	d.text(9, 33, demoBlue, "Ship order 100137 by:")
	// Radio buttons: a single choice field, three rows.
	d.at(11, 37)
	radio := []byte{0x00, 0x00, 0x00, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 12, 3, 1, 0, 0x00, 0x00, 0x00}
	for _, text := range []string{"Ground", "Two day", "Overnight"} {
		radio = append(radio, d.choice(text, 0)...)
	}
	d.wdsf(0x50, radio...)
	// Push buttons: one row, two columns; each sends its key.
	d.at(15, 35)
	buttons := []byte{0x06, 0x00, 0x00, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00, 12, 1, 2, 1, 0x00, 0x00, 0x00}
	buttons = append(buttons, d.choice("Enter=OK", 0x31)...)
	buttons = append(buttons, d.choice("F12=Cancel", 0x3c)...)
	d.wdsf(0x50, buttons...)
	return d.record(11, 38)
}
