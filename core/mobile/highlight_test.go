package mobile

import (
	"testing"
	"unicode/utf16"
)

func TestSourceLanguage(t *testing.T) {
	cases := map[string]string{
		"/home/me/ORDCHK.rpgle":                    "rpg",
		"/home/me/ordchk.SQLRPGLE":                 "rpg",
		"/home/me/nightly.clle":                    "cl",
		"/home/me/screen.dspf":                     "dds",
		"/home/me/report.sql":                      "sql",
		"/home/me/api.h":                           "c",
		"/home/me/orders.csv":                      "",
		"/home/me/notes.txt":                       "",
		"/home/me/README":                          "",
		"/QSYS.LIB/MYLIB.LIB/QRPGLESRC.FILE/A.MBR": "rpg",
		"/QSYS.LIB/MYLIB.LIB/QCLSRC.FILE/A.MBR":    "cl",
		"/QSYS.LIB/MYLIB.LIB/QDDSSRC.FILE/A.MBR":   "dds",
		"/QSYS.LIB/MYLIB.LIB/DATA.FILE/A.MBR":      "",
		"plain.sql":                                "sql",
	}
	for path, want := range cases {
		if got := SourceLanguage(path); got != want {
			t.Errorf("SourceLanguage(%q) = %q, want %q", path, got, want)
		}
	}
}

func TestHighlightTextCountsUTF16Units(t *testing.T) {
	texts := []string{
		"select * from mylib.orders -- all of them\nwhere name = 'Zoë'\n",
		"select '😀' as face,\r\n  42 from sysibm.sysdummy1",
		"",
		"\n\n",
	}
	for _, text := range texts {
		got := HighlightText("sql", text)
		if want := len(utf16.Encode([]rune(text))); len(got) != want {
			t.Errorf("HighlightText(%q): %d bytes, want %d", text, len(got), want)
		}
	}
}

func TestHighlightTextKinds(t *testing.T) {
	text := "select 42, 'a' from t -- note"
	got := HighlightText("sql", text)
	at := func(sub string) byte {
		for i := 0; i+len(sub) <= len(text); i++ {
			if text[i:i+len(sub)] == sub {
				return got[i]
			}
		}
		t.Fatalf("%q not in the text", sub)
		return 0
	}
	if k := at("select"); k != 2 {
		t.Errorf("select is kind %d, want 2 (keyword)", k)
	}
	if k := at("42"); k != 5 {
		t.Errorf("42 is kind %d, want 5 (number)", k)
	}
	if k := at("'a'"); k != 4 {
		t.Errorf("'a' is kind %d, want 4 (string)", k)
	}
	if k := at("-- note"); k != 1 {
		t.Errorf("the comment is kind %d, want 1", k)
	}
	if k := at(" from"); k != 0 {
		t.Errorf("a blank is kind %d, want 0", k)
	}
}

func TestHighlightTextUnknownLanguage(t *testing.T) {
	if got := HighlightText("", "select 1"); got != nil {
		t.Errorf("no language: got %d bytes, want nil", len(got))
	}
	if got := HighlightText("cobol", "select 1"); got != nil {
		t.Errorf("unknown language: got %d bytes, want nil", len(got))
	}
}

func TestHighlightTextOtherLanguages(t *testing.T) {
	for lang, text := range map[string]string{
		"rpg": "**free\ndcl-s total packed(7:2);\n// a note\ntotal = 0;\n",
		"cl":  "PGM\n  DCL VAR(&A) TYPE(*CHAR) LEN(10)\n  /* note */\nENDPGM\n",
		"dds": "     A          R HEADER\n     A            NAME          10A  O  2  2\n",
		"c":   "#include <stdio.h>\nint main(void) { return 0; } /* done */\n",
	} {
		got := HighlightText(lang, text)
		if len(got) != len(text) {
			t.Errorf("%s: %d bytes, want %d", lang, len(got), len(text))
			continue
		}
		coloured := false
		for _, k := range got {
			if k != 0 {
				coloured = true
			}
		}
		if !coloured {
			t.Errorf("%s: nothing is coloured", lang)
		}
	}
}
