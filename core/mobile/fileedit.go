package mobile

import (
	"bytes"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"unicode/utf16"

	"golang.org/x/text/encoding/charmap"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/ebcdic"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver/ifs"
)

// Saving the text of a file back. A file is only offered for editing when its bytes come
// back exactly from the text that was read: the form below says how (the page, the line
// ends, a byte-order mark), and ReadText checks it before it says a file can be edited.

// dumpBytes is how much of a file that is not text shows as a byte dump.
const dumpBytes = 64 << 10

// textForm is how the text of a file is laid down in bytes, and what the file looked like
// when it was read (its size and change time, to notice a change by someone else).
type textForm struct {
	ccsid    int
	bom      bool  // the file starts with a byte-order mark
	crlf     bool  // every line ends in CR LF: the text has LF only
	nl       bool  // EBCDIC: lines end in NL (X'15'), not LF (X'25')
	size     int64 // -1 = not known
	modified int64
}

func (f textForm) String() string {
	flag := func(b bool) string {
		if b {
			return "1"
		}
		return "0"
	}
	return fmt.Sprintf("ccsid=%d;bom=%s;crlf=%s;nl=%s;size=%d;mod=%d", f.ccsid, flag(f.bom), flag(f.crlf), flag(f.nl), f.size, f.modified)
}

func parseForm(s string) (textForm, error) {
	f := textForm{size: -1}
	seen := false
	for _, part := range strings.Split(s, ";") {
		key, value, ok := strings.Cut(part, "=")
		if !ok {
			continue
		}
		n, err := strconv.ParseInt(value, 10, 64)
		if err != nil {
			return f, errors.New("the form of the file is not valid")
		}
		switch key {
		case "ccsid":
			f.ccsid = int(n)
			seen = true
		case "bom":
			f.bom = n != 0
		case "crlf":
			f.crlf = n != 0
		case "nl":
			f.nl = n != 0
		case "size":
			f.size = n
		case "mod":
			f.modified = n
		}
	}
	if !seen {
		return f, errors.New("the form of the file is not valid")
	}
	return f, nil
}

// lineEnds looks at the line ends of decoded text: crlf when every line ends in CR LF (and
// there is no CR elsewhere), mixed when CR LF, LF or CR are used side by side.
func lineEnds(text string) (crlf, mixed bool) {
	cr := strings.Count(text, "\r")
	if cr == 0 {
		return false, false
	}
	pairs := strings.Count(text, "\r\n")
	if pairs == cr && pairs == strings.Count(text, "\n") {
		return true, false
	}
	return false, true
}

// encodeText is the opposite of decodeText: the bytes of text in the form f. A character the
// page does not have is an error (nothing is replaced in silence).
func encodeText(text string, f textForm) ([]byte, error) {
	if f.crlf {
		text = strings.ReplaceAll(text, "\n", "\r\n")
	}
	missing := func(r rune) error {
		return fmt.Errorf("the character %q cannot be written in CCSID %d", r, f.ccsid)
	}
	c := f.ccsid
	switch {
	case c == ccsidUTF8:
		out := []byte(text)
		if f.bom {
			out = append([]byte{0xEF, 0xBB, 0xBF}, out...)
		}
		return out, nil
	case isUTF16(c) || c == ccsidUTF16LE:
		le := c == ccsidUTF16LE
		units := utf16.Encode([]rune(text))
		out := make([]byte, 0, len(units)*2+2)
		if f.bom {
			if le {
				out = append(out, 0xFF, 0xFE)
			} else {
				out = append(out, 0xFE, 0xFF)
			}
		}
		for _, u := range units {
			if le {
				out = append(out, byte(u), byte(u>>8))
			} else {
				out = append(out, byte(u>>8), byte(u))
			}
		}
		return out, nil
	case c == ccsidUTF32BE || c == ccsidUTF32LE:
		out := make([]byte, 0, len(text)*4)
		for _, r := range text {
			u := uint32(r)
			if c == ccsidUTF32LE {
				out = append(out, byte(u), byte(u>>8), byte(u>>16), byte(u>>24))
			} else {
				out = append(out, byte(u>>24), byte(u>>16), byte(u>>8), byte(u))
			}
		}
		return out, nil
	case c == ccsidLatin1:
		out := make([]byte, 0, len(text))
		for _, r := range text {
			if r > 0xFF {
				return nil, missing(r)
			}
			out = append(out, byte(r))
		}
		return out, nil
	}
	enc := browserPages[c]
	if c == ccsidWin1252 {
		enc = charmap.Windows1252
	}
	if enc != nil {
		e := enc.NewEncoder()
		out, err := e.Bytes([]byte(text))
		if err != nil {
			// Find the character to name it.
			for _, r := range text {
				if _, err := enc.NewEncoder().Bytes([]byte(string(r))); err != nil {
					return nil, missing(r)
				}
			}
			return nil, fmt.Errorf("the text cannot be written in CCSID %d", c)
		}
		return out, nil
	}
	if cp, err := ebcdic.Get(c); err == nil {
		out := make([]byte, 0, len(text))
		for _, r := range text {
			switch r {
			case '\n':
				if f.nl {
					out = append(out, 0x15)
				} else {
					out = append(out, 0x25)
				}
			case '\r':
				out = append(out, 0x0D)
			case '\t':
				out = append(out, 0x05)
			case ' ':
				out = append(out, 0x40)
			default:
				b := cp.Encode(r)
				if (b == ebcdic.Substitute && r != '?') || r == ebcdic.Unprintable {
					return nil, missing(r)
				}
				out = append(out, b)
			}
		}
		return out, nil
	}
	return nil, fmt.Errorf("CCSID %d cannot be written", c)
}

// readForm decodes the bytes of a whole file and works out the form they are in. editable
// is false when the text would not give the same bytes back (bytes that are no characters,
// mixed line ends): such a file is shown, not changed.
func readForm(data []byte, ccsid int) (text string, form textForm, editable bool) {
	form = textForm{ccsid: ccsid, size: -1}
	form.bom = bomCCSID(data) != 0 && bomCCSID(data) == ccsid
	if isEBCDIC(ccsid) && !knownText(ccsid) {
		form.nl = bytes.IndexByte(data, 0x15) >= 0 && bytes.IndexByte(data, 0x25) < 0
	}
	text = decodeText(data, ccsid, false)
	crlf, mixed := lineEnds(text)
	if crlf {
		form.crlf = true
		text = strings.ReplaceAll(text, "\r\n", "\n")
	}
	if mixed {
		return text, form, false
	}
	again, err := encodeText(text, form)
	return text, form, err == nil && bytes.Equal(again, data)
}

// knownText: the pages decodeText handles before it looks for an EBCDIC table.
func knownText(c int) bool {
	if c == ccsidUTF8 || isUTF16(c) || c == ccsidUTF16LE || c == ccsidUTF32BE || c == ccsidUTF32LE ||
		c == ccsidWin1252 || c == ccsidLatin1 {
		return true
	}
	_, ok := browserPages[c]
	return ok
}

// WriteText replaces the file at path with text, laid down in the form ReadText gave for it
// (the same page, line ends and byte-order mark). It refuses when the file was changed on
// the host after it was read, and when the text has a character its page does not have. The
// result is the form of the file as it is now, for the next save.
func (f *Files) WriteText(path, text, form string) (string, error) {
	tf, err := parseForm(form)
	if err != nil {
		return "", err
	}
	data, err := encodeText(text, tf)
	if err != nil {
		return "", err
	}
	cl, err := f.client()
	if err != nil {
		return "", err
	}
	if tf.size >= 0 {
		st, err := cl.Stat(path)
		if err != nil {
			if !ifs.IsNotFound(err) {
				return "", f.done(cl, err)
			}
			return "", errors.New("the file is no longer on the host; nothing was saved")
		}
		if int64(st.Size) != tf.size || unixOf(st) != tf.modified {
			return "", errors.New("the file was changed on the host after it was opened; nothing was saved. Open it again")
		}
	}
	if err := cl.WriteAll(path, data, uint16(tf.ccsid)); err != nil {
		return "", f.done(cl, err)
	}
	tf.size, tf.modified = int64(len(data)), 0
	if st, err := cl.Stat(path); err == nil {
		tf.size, tf.modified = int64(st.Size), unixOf(st)
	} else {
		tf.size = -1
	}
	return tf.String(), nil
}

func unixOf(e ifs.Entry) int64 {
	if e.Modified.IsZero() {
		return 0
	}
	return e.Modified.Unix()
}

// hexDump shows bytes the way a dump does: the offset, sixteen bytes in hex, and the same
// bytes as characters (a period for a byte that is no printable ASCII character).
func hexDump(data []byte) string {
	var sb strings.Builder
	sb.Grow(len(data)/16*78 + 80)
	const digits = "0123456789ABCDEF"
	for at := 0; at < len(data); at += 16 {
		line := data[at:min(at+16, len(data))]
		fmt.Fprintf(&sb, "%08X  ", at)
		for i := 0; i < 16; i++ {
			if i < len(line) {
				sb.WriteByte(digits[line[i]>>4])
				sb.WriteByte(digits[line[i]&15])
			} else {
				sb.WriteString("  ")
			}
			sb.WriteByte(' ')
			if i == 7 {
				sb.WriteByte(' ')
			}
		}
		sb.WriteByte(' ')
		for _, b := range line {
			if b >= 0x20 && b < 0x7F {
				sb.WriteByte(b)
			} else {
				sb.WriteByte('.')
			}
		}
		sb.WriteByte('\n')
	}
	return sb.String()
}
