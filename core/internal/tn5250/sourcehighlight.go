package tn5250

import (
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

// Syntax colouring for the SEU (Source Entry Utility) edit and browse screens:
// CL (and command definitions), DDS, RPG/RPGLE (fixed, free and fully free),
// DB2 SQL including SQL embedded in RPG, and C/C++ (QSYSINC headers, QCSRC).
//
// Colouring only: nothing is sent to the host. The language is worked out from
// the source file name in the SEU header (QRPGLESRC, QCLLESRC, QDDSSRC, QSQLSRC,
// H ...), then from SEU's FMT line (an RPG or DDS spec format), then from the
// code itself. A member that cannot be placed is left in the host's colours:
// wrong colours are worse than none.

// SourceLang is the language of a source member.
type SourceLang string

// Source languages. LangUnknown (the empty string) means "not known".
const (
	LangUnknown SourceLang = ""
	LangRPG     SourceLang = "rpg"
	LangCL      SourceLang = "cl"
	LangDDS     SourceLang = "dds"
	LangSQL     SourceLang = "sql"
	LangC       SourceLang = "c"
)

// Token kinds, one byte per screen cell. TokNone means "leave the host colour".
const (
	TokNone      byte = 0
	TokComment   byte = 1
	TokKeyword   byte = 2
	TokBuiltin   byte = 3
	TokString    byte = 4
	TokNumber    byte = 5
	TokSpecial   byte = 6
	TokVariable  byte = 7
	TokIndicator byte = 8
	TokName      byte = 9
	TokMarker    byte = 10
	TokSpec      byte = 11
)

// SeuLine is one visible source line of an SEU screen.
type SeuLine struct {
	// Row is the 0-based screen row.
	Row int
	// Col is the 0-based screen column of the first visible source character.
	Col int
	// Text is the source text from Col to the end of the row.
	Text string
}

// SeuScreen is what DetectSeu finds on an SEU edit or browse screen.
type SeuScreen struct {
	// Lang is LangUnknown when the language is not known: the screen is then left
	// in the host's colours.
	Lang SourceLang
	// FirstColumn is the source column of the first visible character
	// ("Columns . . . : 1 71").
	FirstColumn int
	// SourceFile is the source file name from the header (QRPGLESRC ...).
	SourceFile string
	Lines      []SeuLine
}

// ---------------------------------------------------------------------------
// Word lists

func words(s string) map[string]struct{} {
	m := map[string]struct{}{}
	for _, w := range strings.Fields(s) {
		m[strings.ToUpper(w)] = struct{}{}
	}
	return m
}

var rpgKeywords = words(`
  dcl-s dcl-c dcl-ds dcl-f dcl-pr dcl-pi dcl-proc dcl-subf dcl-parm dcl-enum end-ds end-pr end-pi end-proc end-enum
  ctl-opt if elseif else endif dow dou enddo for to downto by endfor select when when-is when-in other endsl
  monitor on-error on-exit endmon begsr endsr exsr leavesr return leave iter eval evalr eval-corr callp call callb
  chain read reade readp readpe readc setll setgt write update delete unlock open close commit rolbk exfmt
  sorta clear reset dsply dump except feod post in out acq rel force next test xml-into xml-sax data-into data-gen
  snd-msg sorta cab cabeq cabne caseq cas endcs comp do doweq downe doueq goto tag lookup mvr move movel movea
  add sub mult div z-add z-sub scan xlate check checkr cat subst time occur kfld klist plist parm define
  adddur subdur extrct bitoff biton testb testn testz shtdn deallocate alloc realloc
  char varchar graph vargraph ucs2 varucs2 int uns packed zoned bindec float date time timestamp ind pointer object
  like likeds likerec likefile dim qualified inz template const value options extpgm extproc export import based
  overlay pos static varying noopt ascend descend ctdata perrcd alt extname extfld prefix occurs nullind samepos
  dftactgrp actgrp bnddir option datfmt timfmt decedit copyright main nomain alwnull debug expropts ccsid text
  usropn infds infsr sfile rename extfile extmbr indds keyed usage workstn printer disk seq special oflind extdesc
  handler block commit maxdev devid sfile rcdlen saveds saveind ignore include pgmname procptr opdesc rtnparm
  nopass omit varsize string trim exact
`)

var sqlKeywords = words(`
  select insert update delete merge from where and or not in is null like between exists join left right inner
  outer full cross on using group by order having union intersect except all distinct as case when then else end
  into values set create replace table view index procedure function trigger alter drop declare cursor for open
  fetch close next prior first last rows row only with exec sql begin commit rollback savepoint label comment grant
  revoke return returns language specific deterministic called reads modifies contains data external name
  parameter style asc desc limit offset call if elseif while loop repeat until leave iterate signal resignal
  handler continue exit condition default primary key foreign references constraint unique check generated always
  identity char character varchar integer int bigint smallint decimal dec numeric date time timestamp clob blob
  double real float boolean graphic vargraphic varbinary binary current schema system nolock ur cs rs rr nc
  include sqlca sqlda describe prepare execute immediate get diagnostics connect disconnect release lock share
  exclusive mode result sets new old referencing each statement after before instead of option naming
`)

var cKeywords = words(`
  auto break case char const continue default do double else enum extern float for goto if inline int long
  register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
  _Bool _Complex _Imaginary _Packed _Noreturn
  class namespace template typename public private protected virtual new delete this true false nullptr bool
  try catch throw using operator friend explicit mutable constexpr static_cast dynamic_cast reinterpret_cast
`)

var ddsKeywordHint = regexp.MustCompile(`^[A-Z][A-Z0-9]{1,9}$`)

// extFactor2 lists the fixed-format C-spec operations whose factor 2 is an
// expression (columns 36-80).
var extFactor2 = words("eval evalr eval-corr if elseif dow dou when for callp return on-error sorta xml-into data-into data-gen dsply snd-msg on-exit when-is when-in")

// ---------------------------------------------------------------------------
// Small helpers

// paint sets out[from:to] (clamped to the slice) to kind.
func paint(out []byte, from, to int, kind byte) {
	for i := max(0, from); i < min(len(out), to); i++ {
		out[i] = kind
	}
}

// at is text[i], or 0 outside the text (JavaScript's undefined).
func at(text []rune, i int) rune {
	if i < 0 || i >= len(text) {
		return 0
	}
	return text[i]
}

func isLetter(c rune) bool     { return c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' }
func isASCIIDigit(c rune) bool { return c >= '0' && c <= '9' }

func isWordStart(c rune) bool {
	return isLetter(c) || c == '@' || c == '#' || c == '$' || c == '_'
}

func isWord(c rune) bool {
	return isWordStart(c) || isASCIIDigit(c) || c == '-'
}

// isPlainWord is a word character without the RPG hyphen.
func isPlainWord(c rune) bool { return isWordStart(c) || isASCIIDigit(c) }

// isWordAt is isWord for text[i]; a position outside the text counts as a space.
func isWordAt(text []rune, i int) bool {
	if i < 0 || i >= len(text) {
		return false
	}
	return isWord(text[i])
}

// jsSlice is text.slice(a, b) with JavaScript semantics (negative indexes count
// from the end, both ends are clamped).
func jsSlice(text []rune, a, b int) []rune {
	n := len(text)
	if a < 0 {
		a = max(0, n+a)
	}
	if b < 0 {
		b = max(0, n+b)
	}
	a = min(a, n)
	b = min(b, n)
	if a >= b {
		return nil
	}
	return text[a:b]
}

// indexFrom is the index of pat in text at or after from, or -1.
func indexFrom(text []rune, pat string, from int) int {
	p := []rune(pat)
	for i := max(0, from); i+len(p) <= len(text); i++ {
		match := true
		for k, r := range p {
			if text[i+k] != r {
				match = false
				break
			}
		}
		if match {
			return i
		}
	}
	return -1
}

func indexRune(text []rune, r rune, from int) int {
	for i := max(0, from); i < len(text); i++ {
		if text[i] == r {
			return i
		}
	}
	return -1
}

func trimmedEmpty(r []rune) bool {
	return strings.TrimSpace(string(r)) == ""
}

// reFind runs re on text and returns the submatch indexes converted to rune
// positions (pairs of start, end; -1 for a group that did not take part), or nil.
func reFind(re *regexp.Regexp, text []rune) []int {
	s := string(text)
	loc := re.FindStringSubmatchIndex(s)
	if loc == nil {
		return nil
	}
	return byteToRuneIdx(s, loc)
}

func byteToRuneIdx(s string, loc []int) []int {
	out := make([]int, len(loc))
	for i, b := range loc {
		if b < 0 {
			out[i] = -1
			continue
		}
		out[i] = utf8.RuneCountInString(s[:b])
	}
	return out
}

// readString reads a quoted string starting at i (a doubled quote is a literal
// quote). It returns the end index.
func readString(text []rune, i int, quote rune) int {
	j := i + 1
	for j < len(text) {
		if text[j] == quote {
			if at(text, j+1) == quote {
				j += 2
				continue
			}
			return j + 1
		}
		j++
	}
	return len(text)
}

// readCString reads a C string or character literal starting at i (backslash
// escapes). It returns the end index.
func readCString(text []rune, i int, quote rune) int {
	j := i + 1
	for j < len(text) {
		if text[j] == '\\' {
			j += 2
			continue
		}
		if text[j] == quote {
			return j + 1
		}
		j++
	}
	return len(text)
}

type exprOptions struct {
	keywords map[string]struct{}
	// slashComments: "//" starts a comment.
	slashComments bool
	// callsAreBuiltins: words followed by "(" that are not keywords count as functions.
	callsAreBuiltins bool
	// cl: "&NAME" variables, "%BUILTIN".
	cl bool
	// sql: ":host" variables, "--" comments.
	sql bool
	// c: "..." strings and 'c' characters with backslash escapes; no RPG
	// "*SPECIAL" / "%builtin" words.
	c bool
}

var indicatorWord = regexp.MustCompile(`(?i)^\*IN(\d\d|[A-Z]\d|LR|RT|H\d|U\d)$`)

// scanExpr tokenizes an expression region [from, to) of a line.
func scanExpr(text []rune, from, to int, out []byte, o exprOptions) {
	i := from
	end := min(to, len(text))
	for i < end {
		c := text[i]
		if c == ' ' {
			i++
			continue
		}
		if o.slashComments && c == '/' && at(text, i+1) == '/' {
			paint(out, i, end, TokComment)
			return
		}
		if o.sql && c == '-' && at(text, i+1) == '-' {
			paint(out, i, end, TokComment)
			return
		}
		if o.c && (c == '"' || c == '\'') {
			j := min(readCString(text, i, c), end)
			paint(out, i, j, TokString)
			i = j
			continue
		}
		if c == '\'' {
			j := min(readString(text, i, '\''), end)
			paint(out, i, j, TokString)
			i = j
			continue
		}
		if !o.c && c == '%' && isLetter(at(text, i+1)) {
			j := i + 1
			for j < end && (isLetter(text[j]) || isASCIIDigit(text[j])) {
				j++
			}
			paint(out, i, j, TokBuiltin)
			i = j
			continue
		}
		if !o.c && c == '*' && isLetter(at(text, i+1)) {
			j := i + 1
			for j < end && (isLetter(text[j]) || isASCIIDigit(text[j])) {
				j++
			}
			kind := TokSpecial
			if indicatorWord.MatchString(string(text[i:j])) {
				kind = TokIndicator
			}
			paint(out, i, j, kind)
			i = j
			continue
		}
		if o.cl && c == '&' && isWordStart(at(text, i+1)) {
			j := i + 1
			for j < end && isPlainWord(text[j]) {
				j++
			}
			paint(out, i, j, TokVariable)
			i = j
			continue
		}
		if o.sql && c == ':' && isWordStart(at(text, i+1)) {
			j := i + 1
			for j < end && (isPlainWord(text[j]) || text[j] == '.') {
				j++
			}
			paint(out, i, j, TokVariable)
			i = j
			continue
		}
		if isASCIIDigit(c) && !isWordAt(text, i-1) {
			j := i
			for j < end && (isASCIIDigit(text[j]) || text[j] == '.') {
				j++
			}
			if !isWordAt(text, j) {
				paint(out, i, j, TokNumber)
			}
			i = j
			continue
		}
		if isWordStart(c) {
			j := i
			// SQL, CL and C words have no "-" inside; RPG has dcl-s, end-proc, on-error ...
			plain := o.sql || o.cl || o.c
			for j < end && (isPlainWord(text[j]) || (!plain && text[j] == '-')) {
				j++
			}
			word := strings.ToUpper(string(text[i:j]))
			if _, ok := o.keywords[word]; ok {
				paint(out, i, j, TokKeyword)
			} else if o.callsAreBuiltins && at(text, j) == '(' {
				paint(out, i, j, TokBuiltin)
			}
			i = j
			continue
		}
		i++
	}
}

// ---------------------------------------------------------------------------
// SQL

type sqlState struct {
	inComment bool
}

func highlightSQLRange(text []rune, from int, out []byte, st *sqlState) {
	i := from
	for i < len(text) {
		if st.inComment {
			closeAt := indexFrom(text, "*/", i)
			j := len(text)
			if closeAt >= 0 {
				j = closeAt + 2
			}
			paint(out, i, j, TokComment)
			if closeAt < 0 {
				return
			}
			st.inComment = false
			i = j
			continue
		}
		open := indexFrom(text, "/*", i)
		stop := len(text)
		if open >= 0 {
			stop = open
		}
		scanExpr(text, i, stop, out, exprOptions{keywords: sqlKeywords, sql: true, callsAreBuiltins: true})
		// A "--" comment found by scanExpr hides any later "/*".
		if open < 0 || (stop-1 >= 0 && stop-1 < len(out) && out[stop-1] == TokComment) {
			return
		}
		st.inComment = true
		i = open
	}
}

func highlightSQL(lines []string) [][]byte {
	st := &sqlState{}
	res := make([][]byte, len(lines))
	for n, l := range lines {
		text := []rune(l)
		out := make([]byte, len(text))
		highlightSQLRange(text, 0, out, st)
		res[n] = out
	}
	return res
}

// ---------------------------------------------------------------------------
// CL

var (
	clStatement = regexp.MustCompile(`^(\s*)(?:([A-Za-z@#$][A-Za-z0-9@#$_]*):\s*)?((?:[A-Za-z@#$][A-Za-z0-9@#$_]*/)?[A-Za-z@#$][A-Za-z0-9@#$_]*)`)
	clFlowWord  = regexp.MustCompile(`(?i)\b(THEN|ELSE|EXEC|CMD)\b(\s*\(\s*|\s+)?([A-Za-z@#$][A-Za-z0-9@#$_]*)?`)
	clParmWord  = regexp.MustCompile(`([A-Za-z][A-Za-z0-9]*)\(`)
	thenElse    = regexp.MustCompile(`(?i)^(THEN|ELSE)$`)
)

// codeRanges splits a line into the ranges outside comments, tracking a
// block comment that spans lines. quoted reads a string literal at j.
func codeRanges(text []rune, out []byte, inComment *bool, quoted func(text []rune, j int, q rune) int, quotes string, lineComment bool) [][2]int {
	var code [][2]int
	i := 0
	for i < len(text) {
		if *inComment {
			closeAt := indexFrom(text, "*/", i)
			j := len(text)
			if closeAt >= 0 {
				j = closeAt + 2
			}
			paint(out, i, j, TokComment)
			if closeAt < 0 {
				break
			}
			*inComment = false
			i = j
			continue
		}
		// Skip strings so "/*" inside quotes is not a comment.
		j := i
		open := -1
		for j < len(text) {
			ch := text[j]
			if strings.ContainsRune(quotes, ch) {
				j = quoted(text, j, ch)
				continue
			}
			if ch == '/' && at(text, j+1) == '*' {
				open = j
				break
			}
			if lineComment && ch == '/' && at(text, j+1) == '/' {
				break // the rest is a line comment, scanExpr paints it
			}
			j++
		}
		end := len(text)
		if open >= 0 {
			end = open
		}
		code = append(code, [2]int{i, end})
		if open < 0 {
			break
		}
		*inComment = true
		i = open
	}
	return code
}

func highlightCL(lines []string) [][]byte {
	inComment := false
	continued := false
	res := make([][]byte, len(lines))
	for n, l := range lines {
		text := []rune(l)
		out := make([]byte, len(text))
		res[n] = out
		// Comments first (they can span lines); the rest is scanned around them.
		code := codeRanges(text, out, &inComment, readString, "'", false)
		for _, r := range code {
			scanExpr(text, r[0], r[1], out, exprOptions{keywords: map[string]struct{}{}, cl: true})
		}
		// Command names: the first word of a statement (after an optional label).
		if !continued && len(code) > 0 {
			first := code[0]
			seg := jsSlice(text, first[0], first[1])
			if m := reFind(clStatement, seg); m != nil {
				labelStart := first[0] + (m[3] - m[2])
				if m[4] >= 0 && m[5] > m[4] {
					paint(out, labelStart, labelStart+(m[5]-m[4])+1, TokName)
				}
				cmdLen := m[7] - m[6]
				cmdStart := first[0] + m[1] - cmdLen
				if cmdLen > 0 {
					paint(out, cmdStart, cmdStart+cmdLen, TokKeyword)
				}
			}
		}
		// The command inside THEN(...), EXEC(...), CMD(...) and after ELSE.
		s := string(text)
		for _, loc := range clFlowWord.FindAllStringSubmatchIndex(s, -1) {
			m := byteToRuneIdx(s, loc)
			idx := m[0]
			if idx < len(out) && (out[idx] == TokComment || out[idx] == TokString) {
				continue
			}
			kw := string(text[m[2]:m[3]])
			flow := thenElse.MatchString(kw)
			hasParen := m[4] >= 0 && strings.ContainsRune(string(text[m[4]:m[5]]), '(')
			if !flow && !hasParen {
				continue
			}
			kind := TokName
			if flow {
				kind = TokKeyword
			}
			paint(out, idx, idx+(m[3]-m[2]), kind)
			if m[6] >= 0 && m[4] >= 0 && (hasParen || strings.EqualFold(kw, "ELSE")) {
				st := m[1] - (m[7] - m[6])
				paint(out, st, st+(m[7]-m[6]), TokKeyword)
			}
		}
		// Parameter keywords: NAME( outside strings and comments.
		for _, loc := range clParmWord.FindAllStringSubmatchIndex(s, -1) {
			m := byteToRuneIdx(s, loc)
			if m[0] < len(out) && out[m[0]] == TokNone {
				paint(out, m[0], m[0]+(m[3]-m[2]), TokName)
			}
		}
		trimmed := text
		if k := indexFrom(text, "/*", 0); k >= 0 {
			trimmed = text[:k]
		}
		t := strings.TrimRightFunc(string(trimmed), unicode.IsSpace)
		// Only a trailing + or - continues the command; an open comment does not.
		continued = strings.HasSuffix(t, "+") || strings.HasSuffix(t, "-")
	}
	return res
}

// ---------------------------------------------------------------------------
// C / C++ (QSYSINC headers, QCSRC, QCPPSRC)

var (
	cPreproc = regexp.MustCompile(`^(\s*)#\s*([A-Za-z_]+)`)
	cInclude = regexp.MustCompile(`<[^>]*>`)
)

func highlightC(lines []string) [][]byte {
	inComment := false
	res := make([][]byte, len(lines))
	for n, l := range lines {
		text := []rune(l)
		out := make([]byte, len(text))
		res[n] = out
		code := codeRanges(text, out, &inComment, readCString, `"'`, true)
		for _, r := range code {
			scanExpr(text, r[0], r[1], out, exprOptions{keywords: cKeywords, slashComments: true, callsAreBuiltins: true, c: true})
		}
		// Preprocessor line: "#include", "# define" ... the directive word is a
		// marker, a <file> after include is a string.
		if pp := reFind(cPreproc, text); pp != nil && out[pp[3]-pp[2]] != TokComment {
			from := pp[3] - pp[2]
			paint(out, from, pp[1], TokMarker)
			if inc := reFind(cInclude, text[from:]); inc != nil && strings.EqualFold(string(text[pp[4]:pp[5]]), "include") {
				paint(out, from+inc[0], from+inc[1], TokString)
			}
		}
	}
	return res
}

// ---------------------------------------------------------------------------
// DDS (A-specs)

func highlightDDS(lines []string, firstColumn int) [][]byte {
	res := make([][]byte, len(lines))
	for n, l := range lines {
		text := []rune(l)
		out := make([]byte, len(text))
		res[n] = out
		atCol := func(c int) int { return c - firstColumn } // source column (1-based) -> index
		seg := func(c1, c2 int) string {
			return string(jsSlice(text, max(0, atCol(c1)), max(0, atCol(c2)+1)))
		}
		put := func(c1, c2 int, kind byte) {
			if strings.TrimSpace(seg(c1, c2)) != "" {
				paint(out, max(0, atCol(c1)), atCol(c2)+1, kind)
			}
		}
		put(1, 5, TokMarker)
		if seg(7, 7) == "*" {
			put(6, 6, TokSpec)
			paint(out, max(0, atCol(7)), len(text), TokComment)
			continue
		}
		put(6, 6, TokSpec)
		put(7, 7, TokKeyword) // A/O conditioning
		for _, c := range []int{8, 11, 14} {
			put(c, c+2, TokIndicator)
		}
		put(17, 17, TokKeyword) // R K S O J H
		put(19, 28, TokName)
		put(29, 29, TokSpecial)
		put(30, 34, TokNumber)
		put(35, 35, TokSpecial)
		put(36, 37, TokNumber)
		put(38, 38, TokSpecial)
		put(39, 44, TokNumber)
		// Functions area 45-80: keywords at paren depth 0, strings, numbers.
		from := max(0, atCol(45))
		to := min(len(text), atCol(80)+1)
		depth := 0
		i := from
		for i < to {
			c := text[i]
			if c == '\'' {
				j := min(readString(text, i, '\''), to)
				paint(out, i, j, TokString)
				i = j
				continue
			}
			if c == '(' {
				depth++
			} else if c == ')' {
				depth = max(0, depth-1)
			}
			if isWordStart(c) {
				j := i
				for j < to && isPlainWord(text[j]) {
					j++
				}
				w := strings.ToUpper(string(text[i:j]))
				if depth == 0 && ddsKeywordHint.MatchString(w) {
					paint(out, i, j, TokKeyword)
				}
				i = j
				continue
			}
			if c == '*' && isLetter(at(text, i+1)) {
				j := i + 1
				for j < to && (isLetter(text[j]) || isASCIIDigit(text[j])) {
					j++
				}
				paint(out, i, j, TokSpecial)
				i = j
				continue
			}
			if isASCIIDigit(c) && !isWordAt(text, i-1) {
				j := i
				for j < to && (isASCIIDigit(text[j]) || text[j] == '.') {
					j++
				}
				paint(out, i, j, TokNumber)
				i = j
				continue
			}
			i++
		}
		if len(text) > to {
			paint(out, to, len(text), TokComment)
		}
	}
	return res
}

// ---------------------------------------------------------------------------
// RPG (fixed, free, fully free; embedded SQL)

var (
	freeStart  = regexp.MustCompile(`(?i)^(\*\*free|dcl-|end-|ctl-opt\b|if\b|elseif\b|else\b|endif\b|dow\b|dou\b|enddo\b|for\b|endfor\b|select\b|when\b|other\b|endsl\b|monitor\b|on-error\b|endmon\b|begsr\b|endsr\b|exsr\b|return\b|leave\b|iter\b|exec\s+sql\b|//)`)
	freeMarker = regexp.MustCompile(`(?i)^\*\*free\b`)
	execSQL    = regexp.MustCompile(`(?i)exec\s+sql\b`)
	execSQLFix = regexp.MustCompile(`(?i)exec\s+sql`)
	fixExecSQL = regexp.MustCompile(`(?i)^/\s*exec\s+sql`)
	fixEndExec = regexp.MustCompile(`(?i)^/\s*end-exec`)
	rpgDirect  = regexp.MustCompile(`^/[A-Za-z-]+`)
	opWordRe   = regexp.MustCompile(`^[A-Za-z-]+`)
)

func isSpecLetter(c rune) bool {
	switch c {
	case 'H', 'F', 'D', 'I', 'C', 'O', 'P', 'h', 'f', 'd', 'i', 'c', 'o', 'p':
		return true
	}
	return false
}

func isFullyFree(lines [][]rune, firstColumn int) bool {
	if firstColumn != 1 {
		return false
	}
	free, fixed := 0, 0
	for _, t := range lines {
		if freeMarker.MatchString(string(t)) {
			return true
		}
		lead := -1
		for i, r := range t {
			if !unicode.IsSpace(r) {
				lead = i
				break
			}
		}
		if lead < 0 {
			continue
		}
		c6 := at(t, 5)
		c7 := at(t, 6)
		if isSpecLetter(c6) && (c7 == ' ' || c7 == '*' || c7 == '/' || c7 == '+') {
			fixed++
		} else if lead < 5 && freeStart.MatchString(string(t[lead:])) {
			free++
		}
	}
	return free > 0 && free >= fixed
}

type rpgState struct {
	sql        bool
	sqlComment sqlState
}

func freeLine(text []rune, from int, out []byte, st *rpgState) {
	start := from
	if st.sql {
		semi := indexRune(text, ';', start)
		stop := len(text)
		if semi >= 0 {
			stop = semi + 1
		}
		highlightSQLRange(jsSlice(text, 0, stop), start, out, &st.sqlComment)
		if semi < 0 {
			return
		}
		st.sql = false
		start = stop
	}
	if m := reFind(execSQL, jsSlice(text, start, len(text))); m != nil {
		s := start + m[0]
		scanExpr(text, start, s, out, exprOptions{keywords: rpgKeywords, slashComments: true})
		if s < len(out) && out[s] == TokComment {
			return
		}
		paint(out, s, s+(m[1]-m[0]), TokKeyword)
		st.sql = true
		freeLine(text, s+(m[1]-m[0]), out, st)
		return
	}
	scanExpr(text, start, len(text), out, exprOptions{keywords: rpgKeywords, slashComments: true})
}

func highlightRPG(lines []string, firstColumn int) [][]byte {
	st := &rpgState{}
	runes := make([][]rune, len(lines))
	for i, l := range lines {
		runes[i] = []rune(l)
	}
	res := make([][]byte, len(lines))
	if isFullyFree(runes, firstColumn) {
		for n, text := range runes {
			out := make([]byte, len(text))
			if freeMarker.MatchString(string(text)) {
				paint(out, 0, 6, TokKeyword)
			} else {
				freeLine(text, 0, out, st)
			}
			res[n] = out
		}
		return res
	}
	for n, text := range runes {
		out := make([]byte, len(text))
		res[n] = out
		atCol := func(c int) int { return c - firstColumn }
		seg := func(c1, c2 int) []rune {
			return jsSlice(text, max(0, atCol(c1)), max(0, atCol(c2)+1))
		}
		put := func(c1, c2 int, kind byte) {
			if !trimmedEmpty(seg(c1, c2)) {
				paint(out, max(0, atCol(c1)), atCol(c2)+1, kind)
			}
		}
		expr := func(c1, c2 int) {
			scanExpr(text, max(0, atCol(c1)), atCol(c2)+1, out, exprOptions{keywords: rpgKeywords})
		}
		tail := func() {
			if len(text) > atCol(80)+1 {
				paint(out, atCol(81), len(text), TokComment)
			}
		}

		put(1, 5, TokMarker)
		spec := strings.ToUpper(string(seg(6, 6)))
		c7 := string(seg(7, 7))

		// Embedded SQL in fixed form: C/EXEC SQL, C+ ..., C/END-EXEC.
		if spec == "C" && c7 == "/" && fixExecSQL.MatchString(string(seg(7, 80))) {
			put(6, 6, TokSpec)
			rest := jsSlice(text, atCol(7), len(text))
			var mi, ml int
			if m := reFind(execSQLFix, rest); m != nil {
				mi, ml = m[0], m[1]-m[0]
			}
			s := atCol(7) + mi
			paint(out, atCol(7), atCol(7)+1, TokKeyword)
			paint(out, s, s+ml, TokKeyword)
			highlightSQLRange(jsSlice(text, 0, atCol(80)+1), s+ml, out, &st.sqlComment)
			st.sql = true
			tail()
			continue
		}
		if spec == "C" && c7 == "/" && fixEndExec.MatchString(string(seg(7, 80))) {
			put(6, 6, TokSpec)
			put(7, 16, TokKeyword)
			st.sql = false
			continue
		}
		if spec == "C" && c7 == "+" && st.sql {
			put(6, 7, TokSpec)
			highlightSQLRange(jsSlice(text, 0, atCol(80)+1), max(0, atCol(8)), out, &st.sqlComment)
			tail()
			continue
		}

		if c7 == "*" && (spec == "" || spec == " " || (len(spec) == 1 && isSpecLetter(rune(spec[0])))) {
			put(6, 6, TokSpec)
			paint(out, max(0, atCol(7)), len(text), TokComment)
			continue
		}
		if c7 == "/" {
			put(6, 6, TokSpec)
			dirLen := 1
			if m := reFind(rpgDirect, seg(7, 80)); m != nil {
				dirLen = m[1]
				paint(out, atCol(7), atCol(7)+dirLen, TokKeyword)
			}
			expr(7+dirLen, 80)
			continue
		}

		switch spec {
		case "H":
			put(6, 6, TokSpec)
			expr(7, 80)
		case "F":
			put(6, 6, TokSpec)
			put(7, 16, TokName)
			for _, c := range []int{17, 18, 19, 20, 22, 28, 34, 35} {
				put(c, c, TokSpecial)
			}
			put(23, 27, TokNumber)
			put(29, 33, TokNumber)
			put(36, 42, TokKeyword)
			expr(44, 80)
		case "D", "P":
			put(6, 6, TokSpec)
			put(7, 21, TokName)
			put(22, 23, TokSpecial)
			put(24, 25, TokKeyword)
			put(26, 39, TokNumber)
			put(40, 40, TokSpecial)
			put(41, 42, TokNumber)
			expr(44, 80)
		case "C":
			put(6, 6, TokSpec)
			put(7, 8, TokIndicator)
			put(9, 11, TokIndicator)
			opcode := strings.TrimSpace(string(seg(26, 35)))
			opWord := strings.ToUpper(opWordRe.FindString(opcode))
			expr(12, 25)
			if opcode != "" {
				put(26, 35, TokKeyword)
			}
			if _, ext := extFactor2[opWord]; opcode == "" || ext {
				expr(36, 80)
			} else {
				expr(36, 49)
				expr(50, 63)
				put(64, 70, TokNumber)
				put(71, 76, TokIndicator)
			}
		case "I", "O":
			put(6, 6, TokSpec)
			expr(7, 80)
		default:
			// Columns 6-7 blank: free-form code in columns 8-80.
			if trimmedEmpty(seg(6, 7)) {
				freeLine(jsSlice(text, 0, atCol(80)+1), max(0, atCol(8)), out, st)
			}
		}
		tail()
	}
	return res
}

// ---------------------------------------------------------------------------
// Language detection

var (
	langRPG  = regexp.MustCompile(`RPG`)
	langCL   = regexp.MustCompile(`^Q?CL|CLLE|CLP|QCL|QCMDSRC`)
	langDDS  = regexp.MustCompile(`DDS|DSPF|PRTF|QPF|QLF`)
	langSQL  = regexp.MustCompile(`SQL`)
	langC    = regexp.MustCompile(`^(H|SYS|MIH|ARPA|NET|NETINET|NETNS)$|CSRC|CPPSRC|QCXX`)
	fmtRe    = regexp.MustCompile(`^\s*FMT\s+(\S+)`)
	fmtRPG   = regexp.MustCompile(`^[HFDCIOPE]$`)
	cPreLine = regexp.MustCompile(`^\s*#\s*(include|define|pragma|if|ifdef|ifndef|else|elif|endif|undef)\b`)
	cDeclLn  = regexp.MustCompile(`^\s*(typedef|struct|extern|static|void|int|char|unsigned)\b`)
	semiEnd  = regexp.MustCompile(`;\s*$`)
	braceRe  = regexp.MustCompile(`[{}]`)
	rpgFree  = regexp.MustCompile(`(?i)^\s*(\*\*free|dcl-|ctl-opt)`)
	clLine   = regexp.MustCompile(`(?i)^\s*(\w+:\s*)?(PGM|ENDPGM|DCL|DCLF|CHGVAR|MONMSG|CALL|SNDPGMMSG|RTVJOBA|OVRDBF|DLTOVR|GOTO|IF|ELSE|DO|ENDDO)\b`)
	sqlLine  = regexp.MustCompile(`(?i)^\s*(select|insert|update|delete|create|alter|drop|with|set|call|values|merge)\b`)
)

// LanguageFromFile gives the language from the source file name of the SEU
// header (QRPGLESRC, QCLLESRC ...), or LangUnknown.
func LanguageFromFile(sourceFile string) SourceLang {
	f := strings.ToUpper(sourceFile)
	switch {
	case langRPG.MatchString(f):
		return LangRPG
	case langCL.MatchString(f):
		return LangCL
	case langDDS.MatchString(f):
		return LangDDS
	case langSQL.MatchString(f):
		return LangSQL
	case langC.MatchString(f):
		// QSYSINC's C header files (H, SYS, MIH, ARPA, NET, NETINET, NETNS) and C/C++ source files.
		return LangC
	}
	return LangUnknown
}

// LanguageFromFormatLine gives the language SEU's format line gives away: an
// RPG spec letter (FMT H, FMT C ...) or FMT A for DDS.
func LanguageFromFormatLine(fmtLine string) SourceLang {
	m := fmtRe.FindStringSubmatch(fmtLine)
	if m == nil {
		return LangUnknown
	}
	f := strings.ToUpper(m[1])
	if f == "A" {
		return LangDDS
	}
	if fmtRPG.MatchString(f) {
		return LangRPG
	}
	return LangUnknown
}

// LanguageFromContent guesses the language from the visible lines (source file
// names are not always standard). firstColumn is the source column of the first
// character of each line.
func LanguageFromContent(lines []string, firstColumn int) SourceLang {
	rpg, dds, cl, sql, c := 0, 0, 0, 0, 0
	for _, t := range lines {
		runes := []rune(t)
		c6 := at(runes, 6-firstColumn)
		if cPreLine.MatchString(t) {
			c += 3
		}
		if cDeclLn.MatchString(t) || (semiEnd.MatchString(t) && braceRe.MatchString(t)) {
			c++
		}
		if rpgFree.MatchString(t) {
			rpg += 3
		}
		if (c6 == 'A' || c6 == 'a') && firstColumn <= 6 {
			dds++
		} else if (c6 == 'H' || c6 == 'F' || c6 == 'D' || c6 == 'C' || c6 == 'P' ||
			c6 == 'h' || c6 == 'f' || c6 == 'd' || c6 == 'c' || c6 == 'p') && firstColumn <= 6 {
			rpg++
		}
		if clLine.MatchString(t) {
			cl++
		}
		if sqlLine.MatchString(t) {
			sql++
		}
	}
	best := max(rpg, dds, cl, sql, c)
	switch {
	case best == 0:
		return LangUnknown
	case best == rpg:
		return LangRPG
	case best == dds:
		return LangDDS
	case best == cl:
		return LangCL
	case best == sql:
		return LangSQL
	}
	return LangC
}

// ---------------------------------------------------------------------------
// SEU screen detection

var (
	seuSeq       = regexp.MustCompile(`^(\d{4}\.\d{2}|\d{6,7}|'{7}|,{7})`)
	seuColumns   = regexp.MustCompile(`Columns\s*\.\s*\.\s*\.\s*:\s*(\d+)\s+(\d+)`)
	seuPrompt    = regexp.MustCompile(`SEU\s*==>`)
	seuFileName  = regexp.MustCompile(`(\S+)/(\S+)\s*$`)
	seuDataBound = regexp.MustCompile(`(?i)\*{5,}\s*(Beginning|End) of data`)
)

// seuHead returns the first n runes of s.
func seuHead(s string, n int) string {
	r := []rune(s)
	if len(r) > n {
		r = r[:n]
	}
	return string(r)
}

// DetectSeu recognises an SEU edit or browse screen and returns its source
// lines, or nil when the screen is not one.
func DetectSeu(s Snapshot) *SeuScreen {
	if s.Rows < 10 || s.Cols <= 0 || len(s.Cells) < s.Rows*s.Cols {
		return nil
	}
	head := s.RowText(0)
	cm := seuColumns.FindStringSubmatch(head)
	if cm == nil {
		return nil
	}
	seuLine := false
	fmtLang := LangUnknown
	for r := 0; r < 4; r++ {
		t := s.RowText(r)
		if seuPrompt.MatchString(t) {
			seuLine = true
		}
		if fmtLang == LangUnknown {
			fmtLang = LanguageFromFormatLine(t)
		}
	}
	if !seuLine {
		return nil
	}
	firstColumn := 0
	for _, d := range cm[1] {
		firstColumn = firstColumn*10 + int(d-'0')
	}
	sourceFile := ""
	if fm := seuFileName.FindStringSubmatch(head); fm != nil {
		sourceFile = fm[2]
	}

	// Long input fields per row: in edit mode each data line is
	// [sequence/line command][source].
	longFieldStart := map[int]int{}
	for _, f := range s.Fields {
		if f.Bypass || f.Length < 20 {
			continue
		}
		row := f.Start / s.Cols
		col := f.Start % s.Cols
		if col > 0 && col < 20 {
			if _, ok := longFieldStart[row]; !ok {
				longFieldStart[row] = col
			}
		}
	}
	var lines []SeuLine
	for r := 2; r < s.Rows-2; r++ {
		t := s.RowText(r)
		fieldCol, hasField := longFieldStart[r]
		seqOk := seuSeq.MatchString(seuHead(strings.TrimLeftFunc(t, unicode.IsSpace), 7)) ||
			seuSeq.MatchString(seuHead(t, 7))
		if !hasField && !seqOk {
			continue
		}
		if seuDataBound.MatchString(t) {
			continue
		}
		col := 8
		if hasField {
			col = fieldCol
		}
		runes := []rune(t)
		lines = append(lines, SeuLine{Row: r, Col: col, Text: string(jsSlice(runes, col, len(runes)))})
	}
	if len(lines) == 0 {
		return nil
	}
	lang := LanguageFromFile(sourceFile)
	if lang == LangUnknown {
		lang = fmtLang
	}
	if lang == LangUnknown {
		texts := make([]string, len(lines))
		for i, l := range lines {
			texts[i] = l.Text
		}
		lang = LanguageFromContent(texts, firstColumn)
	}
	return &SeuScreen{Lang: lang, FirstColumn: firstColumn, SourceFile: sourceFile, Lines: lines}
}

// HighlightLines gives the token kinds for each line of source text: one byte
// per character (rune) of each line. firstColumn is the source column of the
// first character of each line (1 for a full line). An unknown language is
// treated as RPG.
func HighlightLines(lang SourceLang, lines []string, firstColumn int) [][]byte {
	switch lang {
	case LangCL:
		return highlightCL(lines)
	case LangDDS:
		return highlightDDS(lines, firstColumn)
	case LangSQL:
		return highlightSQL(lines)
	case LangC:
		return highlightC(lines)
	}
	return highlightRPG(lines, firstColumn)
}

// Highlight returns one token byte per cell (len(Cells) bytes, row-major) for an
// SEU source screen, or nil when the screen is not one or its language is not
// known. A zero byte means "leave the host colour".
func (s Snapshot) Highlight() []byte {
	seu := DetectSeu(s)
	if seu == nil || seu.Lang == LangUnknown {
		return nil
	}
	cells := make([]byte, len(s.Cells))
	texts := make([]string, len(seu.Lines))
	for i, l := range seu.Lines {
		texts[i] = l.Text
	}
	kinds := HighlightLines(seu.Lang, texts, seu.FirstColumn)
	for i, l := range seu.Lines {
		k := kinds[i]
		base := l.Row*s.Cols + l.Col
		copy(cells[base:], k[:min(len(k), s.Cols-l.Col)])
	}
	return cells
}
