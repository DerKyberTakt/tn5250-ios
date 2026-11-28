package mobile

import (
	"bytes"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"golang.org/x/text/encoding"
	"golang.org/x/text/encoding/charmap"
	"golang.org/x/text/encoding/japanese"
	"golang.org/x/text/encoding/korean"
	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/encoding/traditionalchinese"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/ebcdic"
)

// Text in IFS stream files: the file server moves bytes, the file's data CCSID says what
// they mean. The rules follow the desktop app's viewer: a tagged page is used as it is,
// otherwise a byte-order mark, UTF-16 without one, valid UTF-8, EBCDIC-looking bytes and
// finally Latin-1 decide.

const (
	ccsidUTF8    = 1208
	ccsidUTF16BE = 1200
	ccsidUTF16LE = 1202
	ccsidUTF32BE = 1232
	ccsidUTF32LE = 1234
	ccsidLatin1  = 819
	ccsidWin1252 = 1252
)

// browserPages are the non-EBCDIC pages decoded with the text package.
var browserPages = map[int]encoding.Encoding{
	923: charmap.ISO8859_15, 912: charmap.ISO8859_2, 915: charmap.ISO8859_5, 813: charmap.ISO8859_7,
	920: charmap.ISO8859_9, 1250: charmap.Windows1250, 1251: charmap.Windows1251, 1253: charmap.Windows1253,
	1254: charmap.Windows1254, 1255: charmap.Windows1255, 1256: charmap.Windows1256, 1257: charmap.Windows1257,
	1258: charmap.Windows1258, 878: charmap.KOI8R, 866: charmap.CodePage866,
	943: japanese.ShiftJIS, 932: japanese.ShiftJIS, 1386: simplifiedchinese.GBK, 1381: simplifiedchinese.GBK,
	950: traditionalchinese.Big5, 970: korean.EUCKR, 1363: korean.EUCKR, 33722: japanese.EUCJP,
}

func isUTF16(c int) bool { return c == ccsidUTF16BE || c == 13488 || c == 17584 || c == 61952 }

func isEBCDIC(c int) bool {
	_, err := ebcdic.Get(c)
	return err == nil
}

func knownCCSID(c int) bool {
	if isUTF16(c) || c == ccsidUTF16LE || c == ccsidUTF32BE || c == ccsidUTF32LE || c == ccsidUTF8 ||
		c == ccsidLatin1 || c == ccsidWin1252 || isEBCDIC(c) {
		return true
	}
	_, ok := browserPages[c]
	return ok
}

func bomCCSID(b []byte) int {
	switch {
	case bytes.HasPrefix(b, []byte{0xEF, 0xBB, 0xBF}):
		return ccsidUTF8
	case bytes.HasPrefix(b, []byte{0xFF, 0xFE}):
		return ccsidUTF16LE
	case bytes.HasPrefix(b, []byte{0xFE, 0xFF}):
		return ccsidUTF16BE
	}
	return 0
}

// utf16Guess recognises UTF-16 without a mark: Latin text has a NUL in every other byte.
func utf16Guess(b []byte) int {
	n := len(b)
	if n > 4096 {
		n = 4096
	}
	n &^= 1
	if n < 4 {
		return 0
	}
	even, odd := 0, 0
	for i := 0; i < n; i += 2 {
		if b[i] == 0 {
			even++
		}
		if b[i+1] == 0 {
			odd++
		}
	}
	pairs := float64(n / 2)
	if float64(odd)/pairs > 0.3 && even == 0 {
		return ccsidUTF16LE
	}
	if float64(even)/pairs > 0.3 && odd == 0 {
		return ccsidUTF16BE
	}
	return 0
}

// looksEBCDIC: EBCDIC text has most of its letters above X'80' and its blanks at X'40'.
func looksEBCDIC(b []byte) bool {
	n := len(b)
	if n > 4096 {
		n = 4096
	}
	if n == 0 {
		return false
	}
	high, blanks := 0, 0
	for _, c := range b[:n] {
		if c >= 0x81 {
			high++
		}
		if c == 0x40 {
			blanks++
		}
	}
	return float64(high)/float64(n) > 0.4 && blanks > 0
}

// guessCCSID is the page to decode with, given the CCSID the file server reports (0 or
// 65535 = untagged).
func guessCCSID(b []byte, reported int) int {
	if c := bomCCSID(b); c != 0 {
		return c
	}
	if reported != 0 && knownCCSID(reported) {
		head := b
		if len(head) > 8192 {
			head = head[:8192]
		}
		// Tagged UTF-16 but no NUL in sight: a PC file an earlier upload tagged 1200.
		if (isUTF16(reported) || reported == ccsidUTF16LE) && len(b) > 0 && !bytes.Contains(head, []byte{0}) {
			if utf8.Valid(b) {
				return ccsidUTF8
			}
			return ccsidLatin1
		}
		return reported
	}
	if c := utf16Guess(b); c != 0 {
		return c
	}
	if utf8.Valid(b) {
		return ccsidUTF8
	}
	if looksEBCDIC(b) {
		return 37
	}
	return ccsidLatin1
}

// isBinary: a file is binary when it has NULs where text would not (UTF-16/32 have them
// between the bytes of every character), or when more than a few of its bytes are control
// codes that text does not use. The name of the file plays no part.
func isBinary(b []byte, ccsid int) bool {
	if isUTF16(ccsid) || ccsid == ccsidUTF16LE || ccsid == ccsidUTF32BE || ccsid == ccsidUTF32LE {
		return false
	}
	if len(b) > 8192 {
		b = b[:8192]
	}
	if bytes.Contains(b, []byte{0}) {
		return true
	}
	if len(b) == 0 {
		return false
	}
	controls := 0
	if isEBCDIC(ccsid) && !knownText(ccsid) {
		for _, c := range b {
			// Below the blank, EBCDIC text has tab, the line ends, form feed and shift out/in.
			if c < 0x40 && c != 0x05 && c != 0x0C && c != 0x0D && c != 0x0E && c != 0x0F && c != 0x15 && c != 0x25 {
				controls++
			}
		}
		return controls*20 > len(b)
	}
	for _, c := range b {
		// Tab, the line ends, form feed, end of file (X'1A') and escape are text.
		if c < 0x20 && c != 0x09 && c != 0x0A && c != 0x0C && c != 0x0D && c != 0x1A && c != 0x1B {
			controls++
		}
	}
	return controls*50 > len(b)
}

// decodeText decodes b as the page. truncated says the bytes end mid-file, so a UTF-8
// character cut in two at the end is dropped.
func decodeText(b []byte, ccsid int, truncated bool) string {
	switch {
	case ccsid == ccsidUTF8:
		b = bytes.TrimPrefix(b, []byte{0xEF, 0xBB, 0xBF})
		if truncated {
			b = dropPartialRune(b)
		}
		return strings.ToValidUTF8(string(b), "�")
	case isUTF16(ccsid) || ccsid == ccsidUTF16LE:
		le := ccsid == ccsidUTF16LE
		if bomCCSID(b) == ccsid {
			b = b[2:]
		}
		u := make([]uint16, 0, len(b)/2)
		for i := 0; i+1 < len(b); i += 2 {
			if le {
				u = append(u, uint16(b[i])|uint16(b[i+1])<<8)
			} else {
				u = append(u, uint16(b[i])<<8|uint16(b[i+1]))
			}
		}
		return string(utf16.Decode(u))
	case ccsid == ccsidUTF32BE || ccsid == ccsidUTF32LE:
		var sb strings.Builder
		for i := 0; i+3 < len(b); i += 4 {
			var cp uint32
			if ccsid == ccsidUTF32LE {
				cp = uint32(b[i]) | uint32(b[i+1])<<8 | uint32(b[i+2])<<16 | uint32(b[i+3])<<24
			} else {
				cp = uint32(b[i])<<24 | uint32(b[i+1])<<16 | uint32(b[i+2])<<8 | uint32(b[i+3])
			}
			if cp > 0x10FFFF {
				sb.WriteRune('�')
			} else {
				sb.WriteRune(rune(cp))
			}
		}
		return sb.String()
	case ccsid == ccsidWin1252:
		return decodeWith(charmap.Windows1252, b)
	case ccsid == ccsidLatin1:
		return decodeLatin1(b)
	}
	if enc, ok := browserPages[ccsid]; ok {
		return decodeWith(enc, b)
	}
	if cp, err := ebcdic.Get(ccsid); err == nil {
		var sb strings.Builder
		for _, c := range b {
			switch c {
			case 0x15, 0x25: // NL, LF
				sb.WriteByte('\n')
			case 0x0D:
				sb.WriteByte('\r')
			case 0x05:
				sb.WriteByte('\t')
			case 0x40:
				sb.WriteByte(' ')
			default:
				sb.WriteRune(cp.Decode(c))
			}
		}
		return sb.String()
	}
	return decodeLatin1(b)
}

// dropPartialRune removes an incomplete UTF-8 sequence at the end of b.
func dropPartialRune(b []byte) []byte {
	for i := 1; i <= 3 && i <= len(b); i++ {
		tail := b[len(b)-i:]
		if utf8.RuneStart(tail[0]) {
			if !utf8.FullRune(tail) {
				return b[:len(b)-i]
			}
			return b
		}
	}
	return b
}

func decodeWith(enc encoding.Encoding, b []byte) string {
	out, err := enc.NewDecoder().Bytes(b)
	if err != nil {
		return decodeLatin1(b)
	}
	return string(out)
}

func decodeLatin1(b []byte) string {
	r := make([]rune, len(b))
	for i, c := range b {
		r[i] = rune(c)
	}
	return string(r)
}
