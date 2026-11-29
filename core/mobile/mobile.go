// Package mobile is the surface the iOS app sees (gomobile bind): one 5250 display session
// with its socket. Everything crosses the language border as numbers, strings and byte
// slices, which is all gomobile carries.
package mobile

import (
	"context"
	"encoding/binary"
	"strings"
	"sync"
	"time"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/client"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// CellBytes is the size of one cell in the slice Cells returns.
const CellBytes = 8

// Flag bits of byte 5 of a cell.
const (
	FlagAttribute  = 1 << 0 // the attribute byte sits here: a blank without decoration
	FlagNull       = 1 << 1 // a null cell
	FlagInField    = 1 << 2 // a data cell of a field
	FlagReverse    = 1 << 3
	FlagUnderline  = 1 << 4
	FlagBlink      = 1 << 5
	FlagColumnSep  = 1 << 6
	FlagNondisplay = 1 << 7
)

// Colour numbers of byte 4 of a cell.
const (
	ColorGreen = iota
	ColorWhite
	ColorRed
	ColorTurquoise
	ColorYellow
	ColorPink
	ColorBlue
)

var colorIndex = map[string]byte{
	"green": ColorGreen, "white": ColorWhite, "red": ColorRed, "turquoise": ColorTurquoise,
	"yellow": ColorYellow, "pink": ColorPink, "blue": ColorBlue,
}

// Listener gets the events of a Terminal. The calls come from background threads.
type Listener interface {
	// ScreenChanged: the screen or the status line changed; read it with the getters.
	ScreenChanged()
	// Alarm: the host asked for the terminal alarm.
	Alarm()
	// Closed: the connection ended; reason is empty for a clean close.
	Closed(reason string)
}

// Terminal is one 5250 session and its connection.
type Terminal struct {
	listener Listener

	mu      sync.Mutex
	session *tn5250.Session
	conn    *client.Conn
	demo    bool      // the built-in screen is shown: no socket, but "connected" for the app
	tour    *tourHost // the canned host of Demo("tour"); nil for any other session
	plain   bool      // source colouring is switched off
	// enhanced asks for the enhanced 5250 interface at the next Connect (see SetEnhanced).
	enhanced bool
}

// NewTerminal makes a terminal that is not connected yet.
func NewTerminal(listener Listener) *Terminal {
	return &Terminal{listener: listener}
}

// Connect opens the connection and starts the session. wide asks for 27x132. codePage 0 is
// 37; deviceName may be empty. It blocks until the socket is open or the attempt failed.
func (t *Terminal) Connect(host string, port int, useTLS, trustAnyCertificate, wide bool, codePage int, deviceName string) error {
	t.Close()
	size := "24x80"
	if wide {
		size = "27x132"
	}

	var conn *client.Conn
	var connMu sync.Mutex
	var early [][]byte // frames the session wants to send before Dial has returned

	t.mu.Lock()
	enhanced := t.enhanced
	t.mu.Unlock()
	session, err := tn5250.New(tn5250.Options{ScreenSize: size, CodePage: codePage, DeviceName: deviceName, Enhanced: enhanced}, tn5250.Events{
		Send: func(b, _ []byte) {
			connMu.Lock()
			c := conn
			if c == nil {
				early = append(early, append([]byte(nil), b...))
			}
			connMu.Unlock()
			if c != nil {
				_ = c.Write(b)
			}
		},
		Update: func() { t.listener.ScreenChanged() },
		Alarm:  func() { t.listener.Alarm() },
		Error: func(err error) {
			t.closeWith(err)
		},
	})
	if err != nil {
		return err
	}

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	c, err := client.Dial(ctx, client.Options{
		Host: host, Port: port, TLS: useTLS, TrustAnyCertificate: trustAnyCertificate,
		KeepAlive: true,
		OnData:    func(b []byte) { session.Feed(b) },
		OnClosed: func(err error) {
			t.mu.Lock()
			mine := t.session == session
			if mine {
				t.conn = nil
			}
			t.mu.Unlock()
			if mine {
				reason := ""
				if err != nil {
					reason = err.Error()
				}
				t.listener.Closed(reason)
				t.listener.ScreenChanged()
			}
		},
	})
	if err != nil {
		return err
	}

	connMu.Lock()
	conn = c
	pending := early
	early = nil
	connMu.Unlock()
	for _, b := range pending {
		_ = c.Write(b)
	}

	t.mu.Lock()
	t.session, t.conn, t.demo = session, c, false
	t.mu.Unlock()
	t.listener.ScreenChanged()
	return nil
}

func (t *Terminal) closeWith(err error) {
	t.mu.Lock()
	c := t.conn
	t.mu.Unlock()
	if c != nil {
		_ = c.Close()
	}
	_ = err
}

// Close ends the connection; the last screen stays readable.
func (t *Terminal) Close() {
	t.closeWith(nil)
}

// Probe sends a telnet no-operation (IAC NOP). The host ignores it; a connection that died
// while the app was paused answers with an error, so Closed comes now and not at the next key.
func (t *Terminal) Probe() {
	t.mu.Lock()
	c := t.conn
	t.mu.Unlock()
	if c != nil {
		_ = c.Write([]byte{0xff, 0xf1})
	}
}

// Connected reports whether the socket is open.
func (t *Terminal) Connected() bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.conn != nil || t.demo
}

func (t *Terminal) current() *tn5250.Session {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.session
}

// Rows is the number of rows of the screen as it is now (24 or 27). A wide terminal still
// gets 24x80 screens: the host chooses the size per screen, so this follows the screen, not
// what Connect asked for.
func (t *Terminal) Rows() int {
	if s := t.current(); s != nil {
		return s.Snapshot().Rows
	}
	return 24
}

// Cols is the number of columns of the screen as it is now (80 or 132); see Rows.
func (t *Terminal) Cols() int {
	if s := t.current(); s != nil {
		return s.Snapshot().Cols
	}
	return 80
}

// Cells returns the screen, CellBytes bytes per cell in row order: the character as a
// little-endian 32-bit code point, the colour number, the flag bits, the raw 5250
// attribute byte and a byte whose bit FlagControl says that a control of the enhanced
// interface is drawn in place of the cell (see Gui). Empty before the first connection.
func (t *Terminal) Cells() []byte {
	t.mu.Lock()
	s, plain := t.session, t.plain
	t.mu.Unlock()
	if s == nil {
		return nil
	}
	snap := s.Snapshot()
	out := pack(snap)
	if !plain {
		colourSource(out, snap.Highlight())
	}
	markControls(out, snap)
	return out
}

// SetSourceColors switches the colouring of source code in SEU on or off (on by default).
func (t *Terminal) SetSourceColors(on bool) {
	t.mu.Lock()
	t.plain = !on
	t.mu.Unlock()
}

// tokenColor is the 5250 colour of each source token (tn5250.TokNone ... TokSpec): the same
// choice as the desktop terminal.
var tokenColor = [...]byte{
	tn5250.TokNone:      ColorGreen,
	tn5250.TokComment:   ColorBlue,
	tn5250.TokKeyword:   ColorTurquoise,
	tn5250.TokBuiltin:   ColorPink,
	tn5250.TokString:    ColorYellow,
	tn5250.TokNumber:    ColorWhite,
	tn5250.TokSpecial:   ColorPink,
	tn5250.TokVariable:  ColorWhite,
	tn5250.TokIndicator: ColorRed,
	tn5250.TokName:      ColorWhite,
	tn5250.TokMarker:    ColorBlue,
	tn5250.TokSpec:      ColorWhite,
}

// colourSource gives the cells of source code their token colour. Only plain green cells
// change: a colour or a reverse image the host chose (an error line, a found string) stays.
func colourSource(cells, tokens []byte) {
	for i, tok := range tokens {
		p := i * CellBytes
		if tok == 0 || int(tok) >= len(tokenColor) || p+CellBytes > len(cells) {
			continue
		}
		if cells[p+4] == ColorGreen && cells[p+5]&FlagReverse == 0 {
			cells[p+4] = tokenColor[tok]
		}
	}
}

func pack(snap tn5250.Snapshot) []byte {
	out := make([]byte, len(snap.Cells)*CellBytes)
	for i, c := range snap.Cells {
		p := out[i*CellBytes:]
		ch := c.Ch
		if ch == 0 {
			ch = ' '
		}
		binary.LittleEndian.PutUint32(p, uint32(ch))
		a := tn5250.DecodeAttr(c.Attr)
		p[4] = colorIndex[a.Color]
		var f byte
		if c.Attribute {
			f |= FlagAttribute
		}
		if c.Null {
			f |= FlagNull
		}
		if c.InField {
			f |= FlagInField
		}
		if a.Reverse {
			f |= FlagReverse
		}
		if a.Underline {
			f |= FlagUnderline
		}
		if a.Blink {
			f |= FlagBlink
		}
		if a.ColumnSeparators {
			f |= FlagColumnSep
		}
		if a.Nondisplay {
			f |= FlagNondisplay
		}
		p[5] = f
		p[6] = c.Attr
	}
	return out
}

// CursorRow is the 0-based cursor row.
func (t *Terminal) CursorRow() int {
	if s := t.current(); s != nil {
		return s.Snapshot().Cursor.Row
	}
	return 0
}

// CursorCol is the 0-based cursor column.
func (t *Terminal) CursorCol() int {
	if s := t.current(); s != nil {
		return s.Snapshot().Cursor.Col
	}
	return 0
}

// Text is the screen as lines of text (for search, hotspots and tests).
func (t *Terminal) Text() string {
	if s := t.current(); s != nil {
		return s.Snapshot().Text()
	}
	return ""
}

// Press presses a key by its action name ("enter", "tab", "fieldExit", "pageDown", ...).
func (t *Terminal) Press(action string) {
	if s := t.current(); s != nil {
		s.Press(tn5250.Action(action))
	}
}

// PressPF presses function key n (1-24).
func (t *Terminal) PressPF(n int) {
	if s := t.current(); s != nil {
		if a := tn5250.PF(n); a != "" {
			s.Press(a)
		}
	}
}

// TypeText types text at the cursor.
func (t *Terminal) TypeText(text string) {
	if s := t.current(); s != nil {
		s.Type(text)
	}
}

// SetCursor moves the cursor (0-based).
func (t *Terminal) SetCursor(row, col int) {
	if s := t.current(); s != nil {
		s.SetCursor(row, col)
	}
}

func (t *Terminal) oia() tn5250.OIA {
	t.mu.Lock()
	s, connected := t.session, t.conn != nil
	t.mu.Unlock()
	if s == nil {
		return tn5250.OIA{InputInhibited: "none"}
	}
	return s.OIA(connected)
}

// Inhibited is "none", "system" (the host has the keyboard) or "error" (press Reset).
func (t *Terminal) Inhibited() string { return t.oia().InputInhibited }

// Message is the operator or host error text of the status line.
func (t *Terminal) Message() string { return t.oia().Message }

// InsertMode reports insert mode.
func (t *Terminal) InsertMode() bool { return t.oia().Insert }

// MessageWaiting is the message waiting light.
func (t *Terminal) MessageWaiting() bool { return t.oia().MessageWaiting }

// DeviceName is the device name the host assigned.
func (t *Terminal) DeviceName() string { return t.oia().DeviceName }

// HotspotBytes is the size of one hotspot in the slice Hotspots returns.
const HotspotBytes = 6

// Hotspots returns the labels of the screen that act on a tap, HotspotBytes bytes each:
// row, column, length, kind (1 = menu option, 2 = function key), the option or key number,
// one spare byte.
func (t *Terminal) Hotspots() []byte {
	s := t.current()
	if s == nil {
		return nil
	}
	spots := s.Snapshot().Hotspots()
	out := make([]byte, 0, len(spots)*HotspotBytes)
	for _, h := range spots {
		if h.Row > 255 || h.Col > 255 || h.Length > 255 || h.Value > 255 {
			continue
		}
		out = append(out, byte(h.Row), byte(h.Col), byte(h.Length), byte(h.Kind), byte(h.Value), 0)
	}
	return out
}

// TapHotspot acts on the hotspot at a 0-based position: a menu option is typed on the
// command line and entered, a function key label presses its key. False when there is no
// hotspot there or the keyboard is locked.
func (t *Terminal) TapHotspot(row, col int) bool {
	if s := t.current(); s != nil {
		return s.TapHotspot(row, col)
	}
	return false
}

// SignonScreen reports whether the screen is a sign-on screen (a user field and one hidden
// password field).
func (t *Terminal) SignonScreen() bool {
	if s := t.current(); s != nil {
		return s.SignonProbe().Screen
	}
	return false
}

// FillSignon types user and password into a sign-on screen and presses Enter when enter is
// set. False, and nothing typed, on any other screen.
func (t *Terminal) FillSignon(user, password string, enter bool) bool {
	if s := t.current(); s != nil {
		return s.FillSignon(user, password, enter)
	}
	return false
}

// NormalizeScan turns what a barcode reader delivered into the text to type. symbology is
// the reader's name of the code kind (the camera reports "VNBarcodeSymbologyEAN13" and the
// like). Control characters go: a GS1 separator or a line end must not reach a 5250 field.
// With upc12, a UPC-A code, which a reader of EAN-13 reports with a leading zero, is typed
// as its 12 digits.
func NormalizeScan(symbology, payload string, upc12 bool) string {
	var b strings.Builder
	for _, r := range payload {
		if r >= 0x20 && r != 0x7f {
			b.WriteRune(r)
		}
	}
	text := strings.TrimSpace(b.String())
	if upc12 && strings.HasSuffix(strings.ToUpper(symbology), "EAN13") && len(text) == 13 && text[0] == '0' && allDigits(text) {
		text = text[1:]
	}
	return text
}

func allDigits(s string) bool {
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return s != ""
}
