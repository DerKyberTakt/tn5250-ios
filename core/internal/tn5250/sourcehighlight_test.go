package tn5250

import (
	"fmt"
	"strings"
	"testing"
)

// kindOf is the token kind of the first character of needle in line text.
// lines are the lines highlighted together (default: just text).
func kindOf(t *testing.T, lang SourceLang, text, needle string, lines ...string) byte {
	t.Helper()
	if len(lines) == 0 {
		lines = []string{text}
	}
	idx := -1
	for i, l := range lines {
		if l == text {
			idx = i
			break
		}
	}
	if idx < 0 {
		t.Fatalf("line %q not in lines", text)
	}
	kinds := HighlightLines(lang, lines, 1)[idx]
	b := strings.Index(text, needle)
	if b < 0 {
		t.Fatalf("%q not in %q", needle, text)
	}
	at := len([]rune(text[:b]))
	return kinds[at]
}

type kindCase struct {
	lang   SourceLang
	text   string
	needle string
	want   byte
	lines  []string
}

func runKindCases(t *testing.T, cases []kindCase) {
	t.Helper()
	for _, c := range cases {
		if got := kindOf(t, c.lang, c.text, c.needle, c.lines...); got != c.want {
			t.Errorf("%s %q in %q: token %d, want %d", c.lang, c.needle, c.text, got, c.want)
		}
	}
}

func col(n int, s string) string { return strings.Repeat(" ", n-1) + s }

func TestRPGFixedSpecsOpcodesIndicators(t *testing.T) {
	c := "     C     *ENTRY        PLIST"
	ind := "     C   N50CUSTNO        CHAIN     CUSTMAST                           90"
	runKindCases(t, []kindCase{
		{LangRPG, c, "C", TokSpec, nil},
		{LangRPG, c, "*ENTRY", TokSpecial, nil},
		{LangRPG, c, "PLIST", TokKeyword, nil},
		{LangRPG, ind, "N50", TokIndicator, nil},
		{LangRPG, ind, "CHAIN", TokKeyword, nil},
		{LangRPG, ind, "90", TokIndicator, nil},
	})
}

func TestRPGFixedExtendedFactor2(t *testing.T) {
	eval1 := "     C                   EVAL      TOTAL = %TRIM(NAME) + 'X'"
	runKindCases(t, []kindCase{
		{LangRPG, eval1, "EVAL", TokKeyword, nil},
		{LangRPG, eval1, "%TRIM", TokBuiltin, nil},
		{LangRPG, eval1, "'X'", TokString, nil},
		{LangRPG, eval1, "TOTAL", TokNone, nil},
	})
}

func TestRPGFixedCommentsMarkersDirectives(t *testing.T) {
	runKindCases(t, []kindCase{
		{LangRPG, "     C* a comment", "a comment", TokComment, nil},
		{LangRPG, "KW1  C                   EVAL      X = 1", "KW1", TokMarker, nil},
		{LangRPG, "      /COPY QRPGLESRC,MYCOPY", "/COPY", TokKeyword, nil},
	})
}

func TestRPGFixedDAndFSpecs(t *testing.T) {
	d := "     D CUSTREC         DS                  QUALIFIED"
	f := "     FCUSTMAST  IF   E           K DISK    USROPN"
	runKindCases(t, []kindCase{
		{LangRPG, d, "CUSTREC", TokName, nil},
		{LangRPG, d, "DS ", TokKeyword, nil},
		{LangRPG, d, "QUALIFIED", TokKeyword, nil},
		{LangRPG, f, "CUSTMAST", TokName, nil},
		{LangRPG, f, "DISK", TokKeyword, nil},
		{LangRPG, f, "USROPN", TokKeyword, nil},
	})
}

func TestRPGFixedEmbeddedSQL(t *testing.T) {
	lines := []string{"     C/EXEC SQL", "     C+ SELECT NAME INTO :WNAME FROM CUSTMAST", "     C/END-EXEC"}
	runKindCases(t, []kindCase{
		{LangRPG, lines[0], "EXEC", TokKeyword, nil},
		{LangRPG, lines[1], "SELECT", TokKeyword, lines},
		{LangRPG, lines[1], ":WNAME", TokVariable, lines},
		{LangRPG, lines[2], "END-EXEC", TokKeyword, lines},
	})
}

func TestRPGFreeColumnLimited(t *testing.T) {
	line := "       dcl-s total packed(9:2) inz(0); // running total"
	runKindCases(t, []kindCase{
		{LangRPG, line, "dcl-s", TokKeyword, nil},
		{LangRPG, line, "packed", TokKeyword, nil},
		{LangRPG, line, "9", TokNumber, nil},
		{LangRPG, line, "// running", TokComment, nil},
	})
}

func TestRPGFullyFree(t *testing.T) {
	lines := []string{"**FREE", "if %found(custmast) and name <> *blanks;", "  exec sql update custmast set name = 'A' where id = :id;", "endif;"}
	runKindCases(t, []kindCase{
		{LangRPG, lines[0], "**FREE", TokKeyword, lines},
		{LangRPG, lines[1], "if", TokKeyword, lines},
		{LangRPG, lines[1], "%found", TokBuiltin, lines},
		{LangRPG, lines[1], "*blanks", TokSpecial, lines},
		{LangRPG, lines[2], "update", TokKeyword, lines},
		{LangRPG, lines[2], ":id", TokVariable, lines},
		{LangRPG, lines[3], "endif", TokKeyword, lines},
	})
}

func TestRPGFreeEmbeddedSQLAcrossLines(t *testing.T) {
	lines := []string{"       exec sql", "         select count(*) into :n", "           from custmast;", "       n += 1;"}
	runKindCases(t, []kindCase{
		{LangRPG, lines[1], "select", TokKeyword, lines},
		{LangRPG, lines[1], "count", TokBuiltin, lines},
		{LangRPG, lines[2], "from", TokKeyword, lines},
		{LangRPG, lines[3], "1", TokNumber, lines},
	})
}

func TestCLLabelsCommandsParameters(t *testing.T) {
	line := "LOOP:       CHGVAR     VAR(&COUNT) VALUE(&COUNT + 1)"
	ifl := "            IF         COND(&X *EQ 'Y') THEN(GOTO CMDLBL(END))"
	mon := "            MONMSG     MSGID(CPF0000) EXEC(GOTO CMDLBL(ERROR))"
	runKindCases(t, []kindCase{
		{LangCL, line, "LOOP", TokName, nil},
		{LangCL, line, "CHGVAR", TokKeyword, nil},
		{LangCL, line, "VAR(", TokName, nil},
		{LangCL, line, "&COUNT", TokVariable, nil},
		{LangCL, line, "1)", TokNumber, nil},
		{LangCL, ifl, "*EQ", TokSpecial, nil},
		{LangCL, ifl, "'Y'", TokString, nil},
		{LangCL, ifl, "THEN", TokKeyword, nil},
		{LangCL, ifl, "GOTO", TokKeyword, nil},
		{LangCL, mon, "MONMSG", TokKeyword, nil},
		{LangCL, mon, "GOTO", TokKeyword, nil},
	})
}

func TestCLCommentsAndContinuations(t *testing.T) {
	lines := []string{"/* start of a", "   long comment */ PGM", "            SNDPGMMSG  MSG('one') +", "                         MSGTYPE(*INFO)"}
	runKindCases(t, []kindCase{
		{LangCL, lines[1], "long", TokComment, lines},
		{LangCL, lines[1], "PGM", TokKeyword, lines},
		// The continued line does not start a new command.
		{LangCL, lines[3], "MSGTYPE", TokName, lines},
		{LangCL, lines[3], "*INFO", TokSpecial, lines},
	})
}

func TestCLCommentOpenerInString(t *testing.T) {
	line := "            CHGVAR     VAR(&P) VALUE('/*ALL')"
	runKindCases(t, []kindCase{{LangCL, line, "'/*ALL'", TokString, nil}})
}

func TestDDSRecordNamesIndicatorsKeywords(t *testing.T) {
	r := col(6, "A          R SCREEN1                   SFL")
	k := col(6, "A N83                                  DSPATR(HI) TEXT('Customer')")
	f := col(6, "A            CUSNO          7S 0B  5 10")
	runKindCases(t, []kindCase{
		{LangDDS, r, "R ", TokKeyword, nil},
		{LangDDS, r, "SCREEN1", TokName, nil},
		{LangDDS, r, "SFL", TokKeyword, nil},
		{LangDDS, k, "N83", TokIndicator, nil},
		{LangDDS, k, "DSPATR", TokKeyword, nil},
		{LangDDS, k, "'Customer'", TokString, nil},
		{LangDDS, col(6, "A* a comment"), "a comment", TokComment, nil},
		{LangDDS, f, "7S", TokNumber, nil},
		{LangDDS, f, "S 0", TokSpecial, nil},
	})
}

func TestSQLKeywordsFunctionsStringsComments(t *testing.T) {
	lines := []string{"SELECT TRIM(NAME), 42 FROM MYLIB.CUSTMAST -- customers", "WHERE STATUS = 'A' /* active", "   only */ ORDER BY NAME;"}
	runKindCases(t, []kindCase{
		{LangSQL, lines[0], "SELECT", TokKeyword, lines},
		{LangSQL, lines[0], "TRIM", TokBuiltin, lines},
		{LangSQL, lines[0], "42", TokNumber, lines},
		{LangSQL, lines[0], "-- customers", TokComment, lines},
		{LangSQL, lines[1], "'A'", TokString, lines},
		{LangSQL, lines[2], "only", TokComment, lines},
		{LangSQL, lines[2], "ORDER", TokKeyword, lines},
	})
}

func TestLanguageFromFile(t *testing.T) {
	cases := map[string]SourceLang{
		"QRPGLESRC": LangRPG,
		"QSQLRPGLE": LangRPG,
		"QCLLESRC":  LangCL,
		"QCLSRC":    LangCL,
		"QDDSSRC":   LangDDS,
		"QSQLSRC":   LangSQL,
		"QCMDSRC":   LangCL,
		"H":         LangC,
		"SYS":       LangC,
		"QCSRC":     LangC,
		"QCPPSRC":   LangC,
		"MYSRC":     LangUnknown,
	}
	for in, want := range cases {
		if got := LanguageFromFile(in); got != want {
			t.Errorf("LanguageFromFile(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestLanguageFromFormatLine(t *testing.T) {
	cases := []struct {
		in   string
		want SourceLang
	}{
		{" FMT H  HKeywords++++++++++++++++++++++++++++++", LangRPG},
		{" FMT C  CL0N01Factor1+++++++Opcode&ExtFactor2+++", LangRPG},
		{" FMT A  AAN01N02N03T.Name++++++RLen++TDpBLinPosFunctions+++", LangDDS},
		{" FMT **  ...+... 1 ...+... 2 ...+... 3", LangUnknown},
		{" SEU==>", LangUnknown},
	}
	for _, c := range cases {
		if got := LanguageFromFormatLine(c.in); got != c.want {
			t.Errorf("LanguageFromFormatLine(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestLanguageFromContentFallback(t *testing.T) {
	cases := []struct {
		lines []string
		want  SourceLang
	}{
		{[]string{"             PGM", "             DCL        VAR(&A) TYPE(*CHAR)"}, LangCL},
		{[]string{col(6, "A          R REC1"), col(6, "A            FLD1          10A")}, LangDDS},
		{[]string{"     C                   EVAL      X = 1"}, LangRPG},
		{[]string{"select * from t"}, LangSQL},
		{[]string{"#include <stdio.h>", "typedef struct {", "  int a;", "} T;"}, LangC},
	}
	for _, c := range cases {
		if got := LanguageFromContent(c.lines, 1); got != c.want {
			t.Errorf("LanguageFromContent(%q) = %q, want %q", c.lines, got, c.want)
		}
	}
}

func TestLanguageFromContentUnplaceable(t *testing.T) {
	for _, lines := range [][]string{
		{"/*                  Qus_OBJD0100                          */", "/* Function Prototype List: QUSROBJD                      */"},
		{"Dear Sir,", "this is a text member."},
	} {
		if got := LanguageFromContent(lines, 1); got != LangUnknown {
			t.Errorf("LanguageFromContent(%q) = %q, want unknown", lines, got)
		}
	}
}

func TestCCommentsStringsKeywordsPreprocessor(t *testing.T) {
	lines := []string{"#include <stdio.h>", "typedef struct { /* layout", "  int  a; */ char *p;", `  char s[] = "a /* not a comment */";`, "  return printf(\"%d\\n\", 'x'); // done"}
	runKindCases(t, []kindCase{
		{LangC, lines[0], "#include", TokMarker, lines},
		{LangC, lines[0], "<stdio.h>", TokString, lines},
		{LangC, lines[1], "typedef", TokKeyword, lines},
		{LangC, lines[1], "/* layout", TokComment, lines},
		{LangC, lines[2], "int", TokComment, lines},
		{LangC, lines[2], "char", TokKeyword, lines},
		{LangC, lines[2], "*p", TokNone, lines},
		{LangC, lines[3], `"a /*`, TokString, lines},
		{LangC, lines[3], "not a", TokString, lines},
		{LangC, lines[4], "printf", TokBuiltin, lines},
		{LangC, lines[4], "'x'", TokString, lines},
		{LangC, lines[4], "// done", TokComment, lines},
	})
}

const defaultFmt = " FMT **  ...+... 1 ...+... 2 ...+... 3 ...+... 4 ...+... 5 ...+... 6 ...+... 7"

// seuScreen builds a synthetic 24x80 SEU edit screen: a sequence-number field
// and a source field per data line.
func seuScreen(file string, source []string, fmtLine string) Snapshot {
	const rows, cols = 24, 80
	lines := make([]string, rows)
	for i := range lines {
		lines[i] = strings.Repeat(" ", cols)
	}
	pad := func(s string) string {
		r := []rune(s + strings.Repeat(" ", cols))
		return string(r[:cols])
	}
	var fields []FieldInfo
	lines[0] = pad(fmt.Sprintf(" Columns . . . :    1  71           Edit                       MYLIB/%s", file))
	lines[1] = pad(" SEU==>                                                              MYMBR")
	fields = append(fields, FieldInfo{Start: 1*cols + 8, Length: 60})
	lines[2] = pad(fmtLine)
	lines[3] = pad("        *************** Beginning of data *************************************")
	for i, s := range source {
		r := 4 + i
		lines[r] = pad(fmt.Sprintf("%04d.00", i+1) + " " + s)
		fields = append(fields, FieldInfo{Start: r * cols, Length: 7})
		fields = append(fields, FieldInfo{Start: r*cols + 8, Length: 71})
	}
	lines[4+len(source)] = pad("        ****************** End of data ****************************************")
	lines[21] = pad(" F3=Exit   F4=Prompt   F5=Refresh   F9=Retrieve   F10=Cursor   F11=Toggle")
	snap := Snapshot{Rows: rows, Cols: cols, Fields: fields}
	for _, l := range lines {
		for _, r := range l {
			snap.Cells = append(snap.Cells, Cell{Ch: r})
		}
	}
	snap.Cursor.Row, snap.Cursor.Col = 4, 8
	return snap
}

func TestSEUDetectionFindsLinesColumnAndLanguage(t *testing.T) {
	s := seuScreen("QCLLESRC", []string{"             PGM", "             SNDPGMMSG  MSG('Hi')", "             ENDPGM"}, defaultFmt)
	seu := DetectSeu(s)
	if seu == nil {
		t.Fatal("DetectSeu returned nil")
	}
	if seu.Lang != LangCL {
		t.Errorf("lang = %q, want cl", seu.Lang)
	}
	if seu.FirstColumn != 1 {
		t.Errorf("firstColumn = %d, want 1", seu.FirstColumn)
	}
	if seu.SourceFile != "QCLLESRC" {
		t.Errorf("sourceFile = %q", seu.SourceFile)
	}
	var rows []int
	for _, l := range seu.Lines {
		rows = append(rows, l.Row)
	}
	if fmt.Sprint(rows) != "[4 5 6]" {
		t.Errorf("rows = %v, want [4 5 6]", rows)
	}
	if seu.Lines[0].Col != 8 {
		t.Errorf("col = %d, want 8", seu.Lines[0].Col)
	}
}

func allZero(b []byte) bool {
	for _, v := range b {
		if v != 0 {
			return false
		}
	}
	return true
}

func TestSEUColoursCellsOnScreen(t *testing.T) {
	s := seuScreen("QCLLESRC", []string{"             PGM"}, defaultFmt)
	cells := s.Highlight()
	if cells == nil {
		t.Fatal("Highlight returned nil")
	}
	if len(cells) != len(s.Cells) {
		t.Fatalf("len = %d, want %d", len(cells), len(s.Cells))
	}
	pgmCol := 8 + 13
	if cells[4*80+pgmCol] != TokKeyword {
		t.Errorf("PGM token = %d, want keyword", cells[4*80+pgmCol])
	}
	// Header and function-key rows are left alone.
	if !allZero(cells[:4*80]) {
		t.Error("header rows are not all zero")
	}
	if !allZero(cells[21*80 : 22*80]) {
		t.Error("function-key row is not all zero")
	}
}

func TestSEULanguageFromFormatLine(t *testing.T) {
	s := seuScreen("MYSRC", []string{"     C                   EVAL      X = 1"}, " FMT C  CL0N01Factor1+++++++Opcode&ExtFactor2+++++++++++++++++++++++++++")
	seu := DetectSeu(s)
	if seu == nil || seu.Lang != LangRPG {
		t.Errorf("DetectSeu = %+v, want lang rpg", seu)
	}
}

func TestSEUUnplaceableMemberLeftInHostColours(t *testing.T) {
	s := seuScreen("H", []string{"/*                  Qus_OBJD0100                          */", "/* Function Prototype List: QUSROBJD                      */"}, defaultFmt)
	seu := DetectSeu(s)
	if seu == nil || seu.Lang != LangC {
		t.Fatalf("DetectSeu = %+v, want lang c", seu)
	}
	cells := s.Highlight()
	if cells == nil || cells[4*80+8] != TokComment {
		t.Errorf("header comment token wrong: %v", cells != nil)
	}
	unknown := seuScreen("MYSRC", []string{"Dear Sir,", "this is a text member."}, defaultFmt)
	if u := DetectSeu(unknown); u == nil || u.Lang != LangUnknown {
		t.Errorf("DetectSeu(unknown) = %+v, want unknown language", u)
	}
	if unknown.Highlight() != nil {
		t.Error("Highlight on an unplaceable member should be nil")
	}
}

func TestSEUIgnoresScreensThatAreNotSEU(t *testing.T) {
	s := seuScreen("QCLLESRC", []string{"             PGM"}, defaultFmt)
	plain := s
	plain.Cells = append([]Cell(nil), s.Cells...)
	for i := 0; i < 80; i++ {
		plain.Cells[i] = Cell{Ch: ' '}
	}
	if DetectSeu(plain) != nil {
		t.Error("DetectSeu should be nil for a screen without the SEU header")
	}
	if plain.Highlight() != nil {
		t.Error("Highlight should be nil for a screen without the SEU header")
	}
}
