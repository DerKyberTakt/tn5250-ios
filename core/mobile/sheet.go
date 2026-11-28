package mobile

import (
	"archive/zip"
	"bytes"
	"encoding/xml"
	"errors"
	"io"
	"math"
	"path"
	"strconv"
	"strings"
	"time"
)

// The first sheet of an Excel workbook (.xlsx, .xlsm) as rows of text, to show in a grid.
// A workbook is a zip of XML parts: the workbook names its sheets, the shared strings hold
// the texts, the styles say which numbers are dates.

const (
	maxSheetBytes = 16 << 20
	maxSheetRows  = 10000
	maxSheetCols  = 256
	maxPartBytes  = 64 << 20 // one XML part, unpacked
)

type sheetJSON struct {
	Sheet     string     `json:"sheet"`
	Sheets    int        `json:"sheets"`
	Rows      [][]string `json:"rows"`
	Truncated bool       `json:"truncated"`
}

// ReadSheet reads the workbook at path (at most 16 MB) and returns its first sheet as JSON:
// {"sheet" (its name), "sheets" (how many the workbook has), "rows" (arrays of text, each as
// long as the widest row), "truncated" (more than 10,000 rows or 256 columns: the rest is
// left out)}. Dates and times show as 2006-01-02 15:04:05; formulas show their last value.
func (f *Files) ReadSheet(path string) (string, error) {
	cl, err := f.client()
	if err != nil {
		return "", err
	}
	data, _, truncated, err := cl.ReadAll(path, maxSheetBytes)
	if err != nil {
		return "", f.done(cl, err)
	}
	if truncated {
		return "", errors.New("the workbook is larger than 16 MB; download it to open it")
	}
	sheet, err := parseWorkbook(data)
	if err != nil {
		return "", err
	}
	return marshal(sheet), nil
}

func zipPart(z *zip.Reader, name string) ([]byte, error) {
	name = strings.TrimPrefix(name, "/")
	for _, f := range z.File {
		if strings.EqualFold(f.Name, name) {
			r, err := f.Open()
			if err != nil {
				return nil, err
			}
			defer r.Close()
			b, err := io.ReadAll(io.LimitReader(r, maxPartBytes+1))
			if err != nil {
				return nil, err
			}
			if len(b) > maxPartBytes {
				return nil, errors.New("the workbook is too large to show; download it to open it")
			}
			return b, nil
		}
	}
	return nil, errors.New("not found: " + name)
}

func attr(se xml.StartElement, local string) string {
	for _, a := range se.Attr {
		if a.Name.Local == local {
			return a.Value
		}
	}
	return ""
}

// relID is the r:id of a sheet: the attribute named id that is in a namespace.
func relID(se xml.StartElement) string {
	for _, a := range se.Attr {
		if a.Name.Local == "id" && a.Name.Space != "" {
			return a.Value
		}
	}
	return ""
}

func parseWorkbook(data []byte) (sheetJSON, error) {
	out := sheetJSON{Rows: [][]string{}}
	notExcel := errors.New("this is not an Excel workbook that can be shown (.xlsx)")
	z, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return out, notExcel
	}
	wb, err := zipPart(z, "xl/workbook.xml")
	if err != nil {
		return out, notExcel
	}
	// The sheets in tab order, and the date system.
	firstID, date1904 := "", false
	dec := xml.NewDecoder(bytes.NewReader(wb))
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok {
			continue
		}
		switch se.Name.Local {
		case "sheet":
			out.Sheets++
			if out.Sheets == 1 {
				out.Sheet = attr(se, "name")
				firstID = relID(se)
			}
		case "workbookPr":
			v := attr(se, "date1904")
			date1904 = v == "1" || v == "true"
		}
	}
	if out.Sheets == 0 {
		return out, notExcel
	}
	target := "worksheets/sheet1.xml"
	if rels, err := zipPart(z, "xl/_rels/workbook.xml.rels"); err == nil && firstID != "" {
		dec := xml.NewDecoder(bytes.NewReader(rels))
		for {
			tok, err := dec.Token()
			if err != nil {
				break
			}
			if se, ok := tok.(xml.StartElement); ok && se.Name.Local == "Relationship" && attr(se, "Id") == firstID {
				target = attr(se, "Target")
			}
		}
	}
	if !strings.HasPrefix(target, "/") {
		target = path.Join("xl", target)
	}
	sheet, err := zipPart(z, target)
	if err != nil {
		return out, errors.New("the first sheet of the workbook is not a worksheet that can be shown")
	}
	var shared []string
	if part, err := zipPart(z, "xl/sharedStrings.xml"); err == nil {
		shared = sharedStrings(part)
	}
	var dates []bool
	if part, err := zipPart(z, "xl/styles.xml"); err == nil {
		dates = dateStyles(part)
	}
	out.Rows, out.Truncated = sheetRows(sheet, shared, dates, date1904)
	return out, nil
}

// sharedStrings reads the texts of the workbook: one per <si>, its <t> parts joined (the
// phonetic reading in <rPh> is not part of the text).
func sharedStrings(part []byte) []string {
	var out []string
	dec := xml.NewDecoder(bytes.NewReader(part))
	var sb strings.Builder
	inT, phonetic := false, 0
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch e := tok.(type) {
		case xml.StartElement:
			switch e.Name.Local {
			case "si":
				sb.Reset()
			case "rPh":
				phonetic++
			case "t":
				inT = phonetic == 0
			}
		case xml.EndElement:
			switch e.Name.Local {
			case "si":
				out = append(out, sb.String())
			case "rPh":
				phonetic--
			case "t":
				inT = false
			}
		case xml.CharData:
			if inT {
				sb.Write(e)
			}
		}
	}
	return out
}

// dateFormat: a number format that shows a date or a time.
func dateFormat(id int, code string) bool {
	if (id >= 14 && id <= 22) || (id >= 27 && id <= 36) || (id >= 45 && id <= 47) || (id >= 50 && id <= 58) {
		return true
	}
	if code == "" {
		return false
	}
	// Texts in quotes and parts in brackets ([Red], [$-409]) are not format letters.
	var sb strings.Builder
	quoted, bracket := false, false
	for i := 0; i < len(code); i++ {
		c := code[i]
		switch {
		case c == '\\':
			i++
		case c == '"':
			quoted = !quoted
		case quoted:
		case c == '[':
			bracket = true
		case c == ']':
			bracket = false
		case !bracket:
			sb.WriteByte(c)
		}
	}
	plain := strings.ToLower(sb.String())
	if strings.Contains(plain, "general") {
		return false
	}
	return strings.ContainsAny(plain, "ymdhs")
}

// dateStyles says for each cell style (the s of a cell) whether it shows a date or a time.
func dateStyles(part []byte) []bool {
	custom := map[int]string{}
	var out []bool
	dec := xml.NewDecoder(bytes.NewReader(part))
	inXfs := false
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch e := tok.(type) {
		case xml.StartElement:
			switch e.Name.Local {
			case "numFmt":
				if id, err := strconv.Atoi(attr(e, "numFmtId")); err == nil {
					custom[id] = attr(e, "formatCode")
				}
			case "cellXfs":
				inXfs = true
			case "xf":
				if inXfs {
					id, _ := strconv.Atoi(attr(e, "numFmtId"))
					out = append(out, dateFormat(id, custom[id]))
				}
			}
		case xml.EndElement:
			if e.Name.Local == "cellXfs" {
				inXfs = false
			}
		}
	}
	return out
}

// column is the 0-based column of a cell reference such as "BC12" (-1 when it has none).
func column(ref string) int {
	n := 0
	for _, c := range ref {
		switch {
		case c >= 'A' && c <= 'Z':
			n = n*26 + int(c-'A') + 1
		case c >= 'a' && c <= 'z':
			n = n*26 + int(c-'a') + 1
		default:
			return n - 1
		}
	}
	return n - 1
}

// serialDate turns the number Excel keeps for a date or a time into text.
func serialDate(v float64, date1904 bool) string {
	if math.IsNaN(v) || v < 0 || v > 2958466 {
		return strconv.FormatFloat(v, 'g', 15, 64)
	}
	days := math.Floor(v)
	seconds := int64(math.Round((v - days) * 86400))
	if seconds >= 86400 {
		days, seconds = days+1, 0
	}
	clock := time.Duration(seconds) * time.Second
	if days == 0 && !date1904 {
		return time.Date(2000, 1, 1, 0, 0, 0, 0, time.UTC).Add(clock).Format("15:04:05")
	}
	// Day 1 is 1900-01-01, and Excel counts a 29 February 1900 that never was.
	base := time.Date(1899, 12, 30, 0, 0, 0, 0, time.UTC)
	if date1904 {
		base = time.Date(1904, 1, 1, 0, 0, 0, 0, time.UTC)
	} else if days < 61 {
		days++
	}
	t := base.AddDate(0, 0, int(days)).Add(clock)
	if seconds == 0 {
		return t.Format("2006-01-02")
	}
	return t.Format("2006-01-02 15:04:05")
}

// sheetRows reads the cells of a worksheet into rows of the same width.
func sheetRows(part []byte, shared []string, dates []bool, date1904 bool) ([][]string, bool) {
	rows := [][]string{}
	truncated := false
	width := 0
	dec := xml.NewDecoder(bytes.NewReader(part))
	var (
		row       []string
		rowAt     = -1 // 0-based number of the row being read
		col       int
		kind      string
		style     int
		value     strings.Builder
		inline    strings.Builder
		inV, inT  bool
		inCell    bool
		skipRow   bool
		nextInRow int
	)
	put := func(text string) {
		if col < 0 || col >= maxSheetCols {
			if col >= maxSheetCols && text != "" {
				truncated = true
			}
			return
		}
		for len(row) <= col {
			row = append(row, "")
		}
		row[col] = text
	}
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch e := tok.(type) {
		case xml.StartElement:
			switch e.Name.Local {
			case "row":
				at := rowAt + 1
				if n, err := strconv.Atoi(attr(e, "r")); err == nil && n > 0 {
					at = n - 1
				}
				skipRow = at >= maxSheetRows
				if skipRow {
					truncated = true
					continue
				}
				// Rows the sheet leaves out are empty rows.
				for len(rows) < at {
					rows = append(rows, nil)
				}
				rowAt, row, nextInRow = at, nil, 0
			case "c":
				if skipRow {
					continue
				}
				inCell = true
				col = column(attr(e, "r"))
				if col < 0 {
					col = nextInRow
				}
				nextInRow = col + 1
				kind = attr(e, "t")
				style, _ = strconv.Atoi(attr(e, "s"))
				value.Reset()
				inline.Reset()
			case "v":
				inV = inCell
			case "t":
				inT = inCell
			}
		case xml.EndElement:
			switch e.Name.Local {
			case "v":
				inV = false
			case "t":
				inT = false
			case "c":
				if !inCell {
					continue
				}
				inCell = false
				v := value.String()
				switch kind {
				case "s":
					text := ""
					if i, err := strconv.Atoi(strings.TrimSpace(v)); err == nil && i >= 0 && i < len(shared) {
						text = shared[i]
					}
					put(text)
				case "inlineStr":
					put(inline.String())
				case "b":
					if strings.TrimSpace(v) == "1" {
						put("TRUE")
					} else {
						put("FALSE")
					}
				case "str", "e", "d":
					put(v)
				default:
					v = strings.TrimSpace(v)
					if v == "" {
						continue
					}
					n, err := strconv.ParseFloat(v, 64)
					switch {
					case err != nil:
						put(v)
					case style >= 0 && style < len(dates) && dates[style]:
						put(serialDate(n, date1904))
					default:
						put(strconv.FormatFloat(n, 'g', 15, 64))
					}
				}
			case "row":
				if skipRow {
					continue
				}
				for len(rows) <= rowAt {
					rows = append(rows, nil)
				}
				rows[rowAt] = row
				if len(row) > width {
					width = len(row)
				}
			}
		case xml.CharData:
			switch {
			case inV:
				value.Write(e)
			case inT:
				inline.Write(e)
			}
		}
	}
	// Empty rows at the end are not shown; every row gets the same width.
	for len(rows) > 0 && len(rows[len(rows)-1]) == 0 {
		rows = rows[:len(rows)-1]
	}
	for i, r := range rows {
		for len(r) < width {
			r = append(r, "")
		}
		rows[i] = r
	}
	return rows, truncated
}
