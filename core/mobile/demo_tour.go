package mobile

import (
	"fmt"
	"strings"
	"sync"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// The scenes of the tour (see Terminal.DemoScene).
const (
	sceneSignon = "signon"
	sceneMenu   = "menu"
	sceneOrders = "orders"
	sceneOrder  = "order"
	sceneSource = "source"
)

// Where the tour's screens have their entry fields (1-based row and column of the first
// data cell, as a read response names them).
const (
	tourUserRow, tourUserCol = 6, 54
	tourCommandRow           = 20
	tourCommandCol           = 7
	tourListRow              = 7 // the first row of the orders list
	tourOptCol               = 4
	tourPageRows             = 10
	tourOrders               = 30
	tourMessageRow           = 24
)

const tourNotAvailable = "Not available in the demo."

// tourHost is the canned host of Demo("tour"): it reads what the terminal sends for a key
// that asks the host (the cursor, the key, the fields that were typed into) and answers with
// the next screen, the way a system would. It talks to nothing: every screen and every row
// of data is made up here.
type tourHost struct {
	mu    sync.Mutex
	scene string
	page  int // the page of the orders list that is shown, from 0
	order int // the order Display Order shows, from 0
}

func newTourHost() *tourHost { return &tourHost{scene: sceneSignon} }

func (h *tourHost) sceneName() string {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.scene
}

// first is the screen a tour starts with.
func (h *tourHost) first() []byte { return tourSignon("") }

// tourInput is one read response: what a key sent to the host.
type tourInput struct {
	aid    byte
	fields map[[2]int]string // by row and column of the field's first cell, trailing blanks cut
}

// unframe takes the telnet framing off one outbound frame (tn5250 frameRecord: a data byte
// 255 is doubled, IAC EOR ends the record). False for anything that is not a record.
func unframe(b []byte) ([]byte, bool) {
	n := len(b)
	if n < 2 || b[n-2] != tn5250.IAC || b[n-1] != tn5250.TelnetEOR {
		return nil, false
	}
	b = b[:n-2]
	out := make([]byte, 0, len(b))
	for i := 0; i < len(b); i++ {
		out = append(out, b[i])
		if b[i] == tn5250.IAC && i+1 < len(b) && b[i+1] == tn5250.IAC {
			i++
		}
	}
	return out, true
}

// parseTourInput reads the data of a read response in the format of Read MDT Fields: cursor
// row, cursor column, the AID, then for each modified field Set Buffer Address, its row and
// column and its data (tn5250 processor.readResponse).
func parseTourInput(data []byte) (tourInput, bool) {
	if len(data) < 3 {
		return tourInput{}, false
	}
	in := tourInput{aid: data[2], fields: map[[2]int]string{}}
	cp := newDemoScreen().cp
	rest := data[3:]
	for len(rest) >= 3 {
		if rest[0] != 0x11 {
			rest = rest[1:]
			continue
		}
		key := [2]int{int(rest[1]), int(rest[2])}
		rest = rest[3:]
		end := 0
		for end < len(rest) && rest[end] != 0x11 {
			end++
		}
		in.fields[key] = strings.TrimRight(cp.DecodeBytes(rest[:end]), " \x00")
		rest = rest[end:]
	}
	return in, true
}

// receive takes one frame the terminal sent and feeds the host's answer to the session. The
// answer is worked out under the lock and fed without it: feeding may replay keys that were
// typed ahead, and those come straight back in here.
func (h *tourHost) receive(session *tn5250.Session, frame []byte) {
	if session == nil {
		return
	}
	raw, ok := unframe(frame)
	if !ok {
		return
	}
	rec, err := tn5250.ParseRecord(raw)
	if err != nil {
		return
	}
	var answer []byte
	if rec.Flags1&(tn5250.FlagATN|tn5250.FlagSRQ|tn5250.FlagTRQ) != 0 {
		// Attention, System Request, Test Request: they do not lock the keyboard and the
		// screen stays; the demo has no job to interrupt.
		answer = tourNote(tourNotAvailable)
	} else if rec.Opcode == tn5250.OpPutGet {
		in, ok := parseTourInput(rec.Data)
		if !ok {
			return
		}
		h.mu.Lock()
		answer = h.answer(in)
		h.mu.Unlock()
	}
	if answer != nil {
		session.Feed(answer)
	}
}

// answer moves the tour on for one key and returns the record to send. The caller holds
// h.mu.
func (h *tourHost) answer(in tourInput) []byte {
	switch h.scene {
	case sceneSignon:
		return h.onSignon(in)
	case sceneMenu:
		return h.onMenu(in)
	case sceneOrders:
		return h.onOrders(in)
	case sceneOrder:
		return h.onOrder(in)
	default:
		return h.onSource(in)
	}
}

func (h *tourHost) show(message string) []byte {
	switch h.scene {
	case sceneSignon:
		return tourSignon(message)
	case sceneMenu:
		return tourMenu(message)
	case sceneOrders:
		return tourOrdersPage(h.page, message)
	case sceneOrder:
		return tourOrder(h.order, message)
	default:
		return tourSource(message)
	}
}

func (h *tourHost) goTo(scene string) []byte {
	h.scene = scene
	return h.show("")
}

func (h *tourHost) onSignon(in tourInput) []byte {
	if in.aid != tn5250.AIDEnter {
		return h.show(tourNotAvailable)
	}
	if strings.TrimSpace(in.fields[[2]int{tourUserRow, tourUserCol}]) == "" {
		return h.show("User is required.")
	}
	return h.goTo(sceneMenu)
}

func (h *tourHost) onMenu(in tourInput) []byte {
	switch in.aid {
	case tn5250.AIDEnter:
	case tn5250.AIDPF1 + 2: // F3
		return h.goTo(sceneSignon)
	case tn5250.AIDPF1 + 11: // F12: there is no menu before this one
		return h.show("")
	default:
		return h.show(tourNotAvailable)
	}
	switch strings.TrimSpace(in.fields[[2]int{tourCommandRow, tourCommandCol}]) {
	case "":
		return h.show("")
	case "1":
		h.page = 0
		return h.goTo(sceneOrders)
	case "2":
		return h.goTo(sceneSource)
	case "90":
		return h.goTo(sceneSignon)
	}
	return h.show(tourNotAvailable)
}

func (h *tourHost) onOrders(in tourInput) []byte {
	last := (tourOrders - 1) / tourPageRows
	switch in.aid {
	case tn5250.AIDEnter:
	case tn5250.AIDPageDown: // Roll Up: the next page
		if h.page >= last {
			return tourRollError()
		}
		h.page++
		return h.show("")
	case tn5250.AIDPageUp:
		if h.page <= 0 {
			return tourRollError()
		}
		h.page--
		return h.show("")
	case tn5250.AIDPF1 + 2, tn5250.AIDPF1 + 11: // F3, F12
		return h.goTo(sceneMenu)
	case tn5250.AIDPF1 + 4: // F5=Refresh
		return h.show("")
	default:
		return h.show(tourNotAvailable)
	}
	// The first row with an option decides, from the top.
	for i := 0; i < tourPageRows; i++ {
		opt := strings.TrimSpace(in.fields[[2]int{tourListRow + i, tourOptCol}])
		if opt == "" {
			continue
		}
		index := h.page*tourPageRows + i
		if opt != "5" || index >= tourOrders {
			return h.show("Option " + opt + " is not valid. Type 5 to display an order.")
		}
		h.order = index
		return h.goTo(sceneOrder)
	}
	return h.show("")
}

func (h *tourHost) onOrder(in tourInput) []byte {
	switch in.aid {
	case tn5250.AIDEnter, tn5250.AIDPF1 + 2, tn5250.AIDPF1 + 11:
		return h.goTo(sceneOrders) // the page the order was picked on
	}
	return h.show(tourNotAvailable)
}

func (h *tourHost) onSource(in tourInput) []byte {
	switch in.aid {
	case tn5250.AIDPF1 + 2, tn5250.AIDPF1 + 11:
		return h.goTo(sceneMenu)
	case tn5250.AIDEnter:
		return h.show("")
	}
	return h.show(tourNotAvailable)
}

// ---- the screens ------------------------------------------------------------------------

// demoRecord wraps display commands as one host record: GDS header, data, IAC EOR.
func demoRecord(p []byte) []byte {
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

// input starts an entry field whose first cell is at row/col (the attribute sits before it)
// and ends it with a plain attribute. ffw2 is the second byte of the field format word
// (0x20 = monocase); attr is the field's attribute (0x27 hides what is typed).
func (d *demoScreen) input(row, col, length int, ffw2, attr byte) {
	d.at(row, col-1)
	d.p = append(d.p, 0x1d, 0x40, ffw2, attr, byte(length>>8), byte(length))
	if col+length <= 80 {
		d.at(row, col+length)
		d.p = append(d.p, demoGreen)
	}
}

// message blanks the message row and writes the text there in white; nothing for "".
func (d *demoScreen) message(text string) {
	if text == "" {
		return
	}
	d.at(tourMessageRow, 1)
	d.p = append(d.p, 0x02, tourMessageRow, 80, 0x40) // Repeat to Address: blanks to the end of the row
	d.text(tourMessageRow, 1, demoWhite, text)
}

// tourNote writes a message on the message row of the screen that is shown and touches
// nothing else: the answer to a key that does not ask for a new screen.
func tourNote(text string) []byte {
	d := &demoScreen{cp: newDemoScreen().cp}
	d.p = append(d.p, 0x04, 0x11, 0x00, 0x08) // Write To Display, unlock the keyboard
	d.message(text)
	return demoRecord(d.p)
}

// tourRollError is what a list answers when it is rolled past its first or last page: Write
// Error Code. The message goes on the error row and the keyboard waits for Reset.
func tourRollError() []byte {
	p := []byte{0x04, 0x21, demoWhite}
	p = append(p, newDemoScreen().cp.EncodeString("Roll up or down past the first or last record in file.")...)
	return demoRecord(p)
}

func tourSignon(message string) []byte {
	d := newDemoScreen()
	d.text(1, 35, demoWhite, "Sign On")
	d.text(2, 47, demoGreen, "System  . . . . . :   DEMO")
	d.text(3, 47, demoGreen, "Subsystem . . . . :   QINTER")
	d.text(4, 47, demoGreen, "Display . . . . . :   DEMODSP01")
	labels := []string{
		"User  . . . . . . . . . . . . . .",
		"Password  . . . . . . . . . . . .",
		"Program/procedure . . . . . . . .",
		"Menu  . . . . . . . . . . . . . .",
		"Current library . . . . . . . . .",
	}
	for i, label := range labels {
		d.text(tourUserRow+i, 16, demoGreen, label)
		attr := byte(demoField)
		if i == 1 {
			attr = 0x27 // non-display: the password is never shown
		}
		d.input(tourUserRow+i, tourUserCol, 10, 0x20, attr)
	}
	d.text(20, 1, demoBlue, "This is a demo. Nothing is sent anywhere: type any user and press Enter.")
	d.message(message)
	return d.record(tourUserRow, tourUserCol)
}

func tourMenu(message string) []byte {
	d := newDemoScreen()
	d.text(1, 1, demoGreen, "MAIN")
	d.text(1, 32, demoWhite, "Demo Main Menu")
	d.text(2, 61, demoGreen, "System:   DEMO")
	d.text(3, 1, demoBlue, "Select one of the following:")
	d.text(5, 4, demoGreen, " 1. Work with orders")
	d.text(6, 4, demoGreen, " 2. Display a source member")
	d.text(8, 4, demoGreen, "90. Sign off")
	d.text(19, 1, demoBlue, "Selection or command")
	d.text(tourCommandRow, 1, demoGreen, "===>")
	d.input(tourCommandRow, tourCommandCol, 73, 0x00, demoField)
	d.text(22, 1, demoBlue, "F3=Exit   F12=Cancel")
	d.message(message)
	return d.record(tourCommandRow, tourCommandCol)
}

// tourLine is one line of a canned order.
type tourLine struct {
	item, text string
	qty, cents int
}

var tourItems = []tourLine{
	{"A-1001", "Shipping carton, small", 0, 245},
	{"A-1002", "Shipping carton, large", 0, 410},
	{"B-2040", "Packing tape, 6 rolls", 0, 1375},
	{"C-3105", "Label printer ribbon", 0, 1890},
	{"D-4410", "Pallet wrap", 0, 2260},
	{"E-5007", "Hand truck", 0, 8950},
}

// tourOrderLines is what order i (from 0) holds: two to four lines, always the same.
func tourOrderLines(i int) []tourLine {
	n := 2 + i%3
	out := make([]tourLine, 0, n)
	for k := 0; k < n; k++ {
		line := tourItems[(i+k)%len(tourItems)]
		line.qty = 1 + (i*3+k*2)%7
		out = append(out, line)
	}
	return out
}

func tourOrderNumber(i int) int      { return 100123 + i*7 }
func tourOrderCustomer(i int) string { return fmt.Sprintf("Sample Customer %d", 1+i%7) }
func tourOrderStatus(i int) string   { return []string{"Open", "Shipped", "Open", "Held"}[i%4] }

func tourOrderCents(i int) int {
	total := 0
	for _, l := range tourOrderLines(i) {
		total += l.qty * l.cents
	}
	return total
}

func tourMoney(cents int) string { return fmt.Sprintf("%d.%02d", cents/100, cents%100) }

func tourOrdersPage(page int, message string) []byte {
	d := newDemoScreen()
	d.text(1, 31, demoWhite, "Work with Orders")
	d.text(1, 66, demoGreen, "System:   DEMO")
	d.text(3, 1, demoBlue, "Type options, press Enter.")
	d.text(4, 3, demoBlue, "5=Display")
	d.text(6, 2, demoWhite, "Opt  Order    Customer                    Amount   Status")
	first := page * tourPageRows
	for r := 0; r < tourPageRows && first+r < tourOrders; r++ {
		i := first + r
		d.input(tourListRow+r, tourOptCol, 1, 0x00, demoField)
		d.text(tourListRow+r, 7, demoGreen, fmt.Sprintf("%06d   %-24s %9s   %s",
			tourOrderNumber(i), tourOrderCustomer(i), tourMoney(tourOrderCents(i)), tourOrderStatus(i)))
	}
	if first+tourPageRows < tourOrders {
		d.text(18, 72, demoWhite, "More...")
	} else {
		d.text(18, 73, demoWhite, "Bottom")
	}
	d.text(22, 1, demoBlue, "F3=Exit   F5=Refresh   F12=Cancel")
	d.message(message)
	return d.record(tourListRow, tourOptCol)
}

func tourOrder(i int, message string) []byte {
	d := newDemoScreen()
	d.text(1, 33, demoWhite, "Display Order")
	d.text(1, 66, demoGreen, "System:   DEMO")
	d.text(3, 1, demoGreen, fmt.Sprintf("Order . . . . . . :   %06d", tourOrderNumber(i)))
	d.text(4, 1, demoGreen, "Customer  . . . . :   "+tourOrderCustomer(i))
	d.text(5, 1, demoGreen, "Status  . . . . . :   "+tourOrderStatus(i))
	d.text(7, 1, demoWhite, "Line  Item      Description                Qty       Price      Amount")
	lines := tourOrderLines(i)
	for k, l := range lines {
		d.text(8+k, 1, demoGreen, fmt.Sprintf("%4d  %-8s  %-24s %5d  %10s  %10s",
			k+1, l.item, l.text, l.qty, tourMoney(l.cents), tourMoney(l.qty*l.cents)))
	}
	d.text(9+len(lines), 1, demoGreen, fmt.Sprintf("Total . . . . . . :   %s", tourMoney(tourOrderCents(i))))
	d.text(21, 1, demoBlue, "Press Enter to continue.")
	d.text(22, 1, demoBlue, "F3=Exit   F12=Cancel")
	d.message(message)
	return d.record(21, 26)
}

func tourSource(message string) []byte {
	d := demoSourceScreen()
	d.message(message)
	return d.record(2, 9)
}
