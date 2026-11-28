package mobile

import (
	"encoding/json"
	"strings"
)

// Delimited text (CSV and its relatives) as rows and cells for a grid, and back. The text
// is kept exactly when nothing is changed: which cells stood in quotes is remembered, and a
// file whose text would not come back the same is marked so (it is then shown, not edited).

type tableJSON struct {
	Delimiter string     `json:"delimiter"`
	Rows      [][]string `json:"rows"`
	// Quoted has one text per row with a '1' for each cell that stood in quotes.
	Quoted []string `json:"quoted"`
	// Final: the text ends with a line end.
	Final bool `json:"final"`
	// Exact: FormatTable gives the text back byte for byte.
	Exact bool `json:"exact"`
}

// delimiterOf picks the character that splits the first lines most evenly: a comma, a
// semicolon, a tab or a bar. A comma when nothing speaks for another.
func delimiterOf(text string) rune {
	lines := strings.SplitN(text, "\n", 22)
	if len(lines) > 20 {
		lines = lines[:20]
	}
	best, bestSame, bestCount := ',', 0, 0
	for _, d := range []rune{',', ';', '\t', '|'} {
		first, same := -1, 0
		for _, line := range lines {
			if strings.TrimSpace(line) == "" {
				continue
			}
			n, quoted := 0, false
			for _, r := range line {
				switch {
				case r == '"':
					quoted = !quoted
				case r == d && !quoted:
					n++
				}
			}
			if first < 0 {
				first = n
			}
			if n == first && n > 0 {
				same++
			}
		}
		if first > 0 && (same > bestSame || (same == bestSame && first > bestCount)) {
			best, bestSame, bestCount = d, same, first
		}
	}
	return best
}

func parseTable(text string) tableJSON {
	d := delimiterOf(text)
	t := tableJSON{Delimiter: string(d), Rows: [][]string{}, Quoted: []string{}}
	t.Final = strings.HasSuffix(text, "\n")
	body := text
	if t.Final {
		body = body[:len(body)-1]
	}
	var row []string
	var flags []byte
	var cell strings.Builder
	quoted, inQuotes := false, false
	endCell := func() {
		row = append(row, cell.String())
		if quoted {
			flags = append(flags, '1')
		} else {
			flags = append(flags, '0')
		}
		cell.Reset()
		quoted = false
	}
	endRow := func() {
		endCell()
		t.Rows = append(t.Rows, row)
		t.Quoted = append(t.Quoted, string(flags))
		row, flags = nil, nil
	}
	rs := []rune(body)
	for i := 0; i < len(rs); i++ {
		r := rs[i]
		switch {
		case inQuotes:
			if r == '"' {
				if i+1 < len(rs) && rs[i+1] == '"' {
					cell.WriteRune('"')
					i++
				} else {
					inQuotes = false
				}
			} else {
				cell.WriteRune(r)
			}
		case r == '"' && cell.Len() == 0 && !quoted:
			quoted, inQuotes = true, true
		case r == d:
			endCell()
		case r == '\n':
			endRow()
		default:
			cell.WriteRune(r)
		}
	}
	if len(body) > 0 || t.Final {
		endRow()
	}
	t.Exact = formatTable(t) == text
	return t
}

func formatTable(t tableJSON) string {
	d := t.Delimiter
	if d == "" {
		d = ","
	}
	var sb strings.Builder
	for i, row := range t.Rows {
		if i > 0 {
			sb.WriteByte('\n')
		}
		flags := ""
		if i < len(t.Quoted) {
			flags = t.Quoted[i]
		}
		for j, cell := range row {
			if j > 0 {
				sb.WriteString(d)
			}
			was := j < len(flags) && flags[j] == '1'
			if was || strings.Contains(cell, d) || strings.ContainsAny(cell, "\"\n\r") {
				sb.WriteByte('"')
				sb.WriteString(strings.ReplaceAll(cell, `"`, `""`))
				sb.WriteByte('"')
			} else {
				sb.WriteString(cell)
			}
		}
	}
	if t.Final {
		sb.WriteByte('\n')
	}
	return sb.String()
}

// ParseTable splits delimited text (the delimiter is worked out: comma, semicolon, tab or
// bar) into rows of cells. The JSON is {"delimiter", "rows" (arrays of text), "quoted" (per
// row a text with '1' for each cell that stood in quotes), "final" (the text ends with a
// line end), "exact" (FormatTable gives this very text back)}. Lines end in LF.
func ParseTable(text string) string {
	return marshal(parseTable(text))
}

// FormatTable is the opposite of ParseTable: the text of a table in the JSON of ParseTable
// (with cells changed). A cell is put in quotes when it stood in quotes before or needs
// them. Empty text when the JSON cannot be read.
func FormatTable(table string) string {
	var t tableJSON
	if err := json.Unmarshal([]byte(table), &t); err != nil {
		return ""
	}
	return formatTable(t)
}
