package mobile

import (
	"strings"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/tn5250"
)

// The colouring of source text outside a 5250 screen: a file of the IFS and the script
// of Run SQL Scripts. The rules are the ones SEU screens are coloured with.

// sourceEndings gives the language of a stream file by the ending of its name.
var sourceEndings = map[string]tn5250.SourceLang{
	"rpgle": tn5250.LangRPG, "sqlrpgle": tn5250.LangRPG, "rpg": tn5250.LangRPG, "sqlrpg": tn5250.LangRPG,
	"rpgleinc": tn5250.LangRPG, "rpginc": tn5250.LangRPG,
	"clle": tn5250.LangCL, "clp": tn5250.LangCL, "cl": tn5250.LangCL, "cmd": tn5250.LangCL,
	"dspf": tn5250.LangDDS, "prtf": tn5250.LangDDS, "pf": tn5250.LangDDS, "lf": tn5250.LangDDS, "dds": tn5250.LangDDS,
	"sql": tn5250.LangSQL, "table": tn5250.LangSQL, "view": tn5250.LangSQL, "sqlprc": tn5250.LangSQL,
	"sqludf": tn5250.LangSQL, "sqltrg": tn5250.LangSQL,
	"c": tn5250.LangC, "h": tn5250.LangC, "cpp": tn5250.LangC, "hpp": tn5250.LangC, "cc": tn5250.LangC,
}

// SourceLanguage gives the language a file is coloured as: "rpg", "cl", "dds", "sql" or
// "c", by the ending of its name, or for a member under /QSYS.LIB by its source file
// (QRPGLESRC.FILE). Any other file gives "": it is shown plain, nothing is guessed.
func SourceLanguage(path string) string {
	name := path
	if i := strings.LastIndexByte(name, '/'); i >= 0 {
		name = name[i+1:]
	}
	if i := strings.LastIndexByte(name, '.'); i >= 0 {
		ending := strings.ToLower(name[i+1:])
		if lang, ok := sourceEndings[ending]; ok {
			return string(lang)
		}
		if ending == "mbr" {
			parts := strings.Split(strings.ToUpper(path), "/")
			if len(parts) >= 2 {
				if file, ok := strings.CutSuffix(parts[len(parts)-2], ".FILE"); ok {
					return string(tn5250.LanguageFromFile(file))
				}
			}
		}
	}
	return ""
}

// HighlightText gives the kind of every piece of a source text: one byte for each
// UTF-16 code unit of text (the unit a text view counts in), 0 for plain text and for
// the line ends, else a token kind (1 comment, 2 keyword, 3 builtin, 4 string, 5 number,
// 6 special, 7 variable, 8 indicator, 9 name, 10 marker, 11 spec). lang is a value of
// SourceLanguage; an unknown one gives nil. Lines end with a line feed; a carriage
// return before it counts as the last character of its line.
func HighlightText(lang, text string) []byte {
	switch tn5250.SourceLang(lang) {
	case tn5250.LangRPG, tn5250.LangCL, tn5250.LangDDS, tn5250.LangSQL, tn5250.LangC:
	default:
		return nil
	}
	lines := strings.Split(text, "\n")
	kinds := tn5250.HighlightLines(tn5250.SourceLang(lang), lines, 1)
	out := make([]byte, 0, len(text)+len(lines))
	for n, line := range lines {
		var kind []byte
		if n < len(kinds) {
			kind = kinds[n]
		}
		i := 0
		for _, r := range line {
			var k byte
			if i < len(kind) {
				k = kind[i]
			}
			i++
			out = append(out, k)
			if r >= 0x10000 {
				// Outside the basic plane a character takes two units.
				out = append(out, k)
			}
		}
		if n < len(lines)-1 {
			out = append(out, 0)
		}
	}
	return out
}
