package mobile

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

func readText(t *testing.T, fs *Files, path string) textJSON {
	t.Helper()
	js, err := fs.ReadText(path, 0)
	if err != nil {
		t.Fatal(err)
	}
	var r textJSON
	if err := json.Unmarshal([]byte(js), &r); err != nil {
		t.Fatal(err)
	}
	return r
}

func TestFilesAnyNameReadsAsText(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	// The name says nothing: a .ready file with delimited text is text.
	f.Files["/home/TESTUSER/orders.ready"] = []byte("100,ACME,12.50\r\n101,BOLT,3.00\r\n")
	f.CCSIDs["/home/TESTUSER/orders.ready"] = 1252
	r := readText(t, fs, "/home/TESTUSER/orders.ready")
	if r.Binary || !r.Editable || r.Text != "100,ACME,12.50\n101,BOLT,3.00\n" || r.Size != 31 {
		t.Fatalf("delimited text: %+v", r)
	}
	if !strings.Contains(r.Form, "ccsid=1252") || !strings.Contains(r.Form, "crlf=1") {
		t.Fatalf("form: %q", r.Form)
	}
}

func TestFilesBinaryShowsADump(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Files["/home/TESTUSER/lib.a"] = append([]byte("!<arch>\n"), 0, 1, 2, 0xFF, 'A', 'B', 0, 0, 0x7F, 0x80)
	r := readText(t, fs, "/home/TESTUSER/lib.a")
	want := "00000000  21 3C 61 72 63 68 3E 0A  00 01 02 FF 41 42 00 00  !<arch>.....AB..\n" +
		"00000010  7F 80                                             ..\n"
	if !r.Binary || r.Editable || r.Text != want || r.Truncated {
		t.Fatalf("dump:\n%s\n%+v", r.Text, r)
	}
	// More than the dump shows: marked as the first part only.
	big := make([]byte, dumpBytes+100)
	f.Files["/home/TESTUSER/big.o"] = big
	r = readText(t, fs, "/home/TESTUSER/big.o")
	if !r.Binary || !r.Truncated || strings.Count(r.Text, "\n") != dumpBytes/16 {
		t.Fatalf("large dump: %d lines, truncated %v", strings.Count(r.Text, "\n"), r.Truncated)
	}
	// Control codes without a NUL are not text either.
	f.Files["/home/TESTUSER/odd.dat"] = bytes.Repeat([]byte{0x01, 0x02, 'a', 0x03}, 50)
	if r = readText(t, fs, "/home/TESTUSER/odd.dat"); !r.Binary {
		t.Fatalf("control codes: %+v", r)
	}
}

func TestFilesWriteTextKeepsTheForm(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	cases := []struct {
		name  string
		ccsid uint16
		data  []byte
		text  string
	}{
		{"utf8.txt", 1208, []byte("caf\xc3\xa9\nzwei\n"), "café\nzwei\n"},
		{"bom.txt", 1208, []byte("\xef\xbb\xbfa\r\nb\r\n"), "a\nb\n"},
		{"win.csv", 1252, []byte("a;\xe9\r\nb;\x80"), "a;é\nb;€"},
		{"ebcdic.txt", 37, []byte{0xC8, 0x85, 0x93, 0x93, 0x96, 0x15, 0xE3, 0x85, 0xA2, 0xA3, 0x40, 0xF1, 0x15}, "Hello\nTest 1\n"},
		{"ebcdiclf.txt", 37, []byte{0xC1, 0x05, 0xC2, 0x0D, 0x25, 0xC3}, "A\tB\nC"},
		{"utf16.txt", 1200, []byte{0xFE, 0xFF, 0, 'h', 0, 'i', 0, '\n'}, "hi\n"},
	}
	for _, c := range cases {
		p := "/home/TESTUSER/" + c.name
		f.Files[p] = c.data
		f.CCSIDs[p] = c.ccsid
		r := readText(t, fs, p)
		if r.Text != c.text || !r.Editable {
			t.Fatalf("%s: read %q editable %v form %q", c.name, r.Text, r.Editable, r.Form)
		}
		// Saved unchanged, the bytes are the same.
		form, err := fs.WriteText(p, r.Text, r.Form)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if !bytes.Equal(f.Files[p], c.data) {
			t.Fatalf("%s: bytes changed: % X", c.name, f.Files[p])
		}
		// A second save with the form of the first one goes through.
		if _, err := fs.WriteText(p, r.Text, form); err != nil {
			t.Fatalf("%s: second save: %v", c.name, err)
		}
	}
	// A change comes back in the page and with the line ends of the file.
	p := "/home/TESTUSER/win.csv"
	r := readText(t, fs, p)
	if _, err := fs.WriteText(p, "a;é\nb;€\nc;x\n", r.Form); err != nil {
		t.Fatal(err)
	}
	if string(f.Files[p]) != "a;\xe9\r\nb;\x80\r\nc;x\r\n" || f.CCSIDs[p] != 1252 {
		t.Fatalf("changed: % X ccsid %d", f.Files[p], f.CCSIDs[p])
	}
}

func TestFilesWriteTextRefuses(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	p := "/home/TESTUSER/a.txt"
	f.Files[p] = []byte("one\n")
	f.CCSIDs[p] = 819
	r := readText(t, fs, p)
	// A character the page does not have: nothing is written.
	if _, err := fs.WriteText(p, "one €\n", r.Form); err == nil || !strings.Contains(err.Error(), "819") {
		t.Fatalf("missing character: %v", err)
	}
	if string(f.Files[p]) != "one\n" {
		t.Fatalf("written anyway: %q", f.Files[p])
	}
	// Someone else changed the file after it was read.
	f.Files[p] = []byte("one\ntwo\n")
	if _, err := fs.WriteText(p, "mine\n", r.Form); err == nil || !strings.Contains(err.Error(), "changed on the host") {
		t.Fatalf("changed on the host: %v", err)
	}
	if string(f.Files[p]) != "one\ntwo\n" {
		t.Fatalf("overwritten: %q", f.Files[p])
	}
	delete(f.Files, p)
	if _, err := fs.WriteText(p, "mine\n", r.Form); err == nil {
		t.Fatal("a file that is gone: want an error")
	}
	if _, err := fs.WriteText(p, "x", "nonsense"); err == nil {
		t.Fatal("a form that is no form: want an error")
	}
}

func TestFilesNotEditable(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	// Mixed line ends, bytes that are no characters of the page, and a part of a file.
	f.Files["/home/TESTUSER/mixed.txt"] = []byte("a\r\nb\nc\r\n")
	if r := readText(t, fs, "/home/TESTUSER/mixed.txt"); r.Editable || r.Binary {
		t.Fatalf("mixed line ends: %+v", r)
	}
	f.Files["/home/TESTUSER/bad.txt"] = []byte("ok \xff\xfe? no\n")
	f.CCSIDs["/home/TESTUSER/bad.txt"] = 1208
	if r := readText(t, fs, "/home/TESTUSER/bad.txt"); r.Editable || r.Binary {
		t.Fatalf("invalid UTF-8: %+v", r)
	}
	f.Files["/home/TESTUSER/ctl.txt"] = append(bytes.Repeat([]byte{0xC1}, 60), 0x3F, 0x15)
	f.CCSIDs["/home/TESTUSER/ctl.txt"] = 37
	if r := readText(t, fs, "/home/TESTUSER/ctl.txt"); r.Editable || r.Binary {
		t.Fatalf("EBCDIC control byte: %+v", r)
	}
	f.Files["/home/TESTUSER/long.txt"] = []byte("0123456789")
	js, _ := fs.ReadText("/home/TESTUSER/long.txt", 4)
	var r textJSON
	_ = json.Unmarshal([]byte(js), &r)
	if r.Editable || !r.Truncated || r.Text != "0123" || r.Size != 10 {
		t.Fatalf("part of a file: %+v", r)
	}
}

func TestTableKeepsTheTextExactly(t *testing.T) {
	texts := []string{
		"",
		"\n",
		"a,b,c\n1,2,3\n",
		"a,b,c\n1,2,3",
		"\"a\",\"b\"\n\"1\",\"2\"\n",
		"name;city\n\"Smith; John\";\"Ann \"\"Arbor\"\"\"\n;\n",
		"a\tb\tc\n\n1\t\t3\n",
		"k|v\nx|\"two\nlines\"\n",
		"one column\nonly\n",
		"a,\"\",c\n",
	}
	for _, text := range texts {
		var tb tableJSON
		if err := json.Unmarshal([]byte(ParseTable(text)), &tb); err != nil {
			t.Fatal(err)
		}
		if !tb.Exact {
			t.Fatalf("%q: not exact: %+v", text, tb)
		}
		if got := FormatTable(marshal(tb)); got != text {
			t.Fatalf("%q came back as %q", text, got)
		}
	}
	var tb tableJSON
	_ = json.Unmarshal([]byte(ParseTable("name;city\n\"Smith; John\";\"Ann \"\"Arbor\"\"\"\n;\n")), &tb)
	if tb.Delimiter != ";" || len(tb.Rows) != 3 || tb.Rows[1][0] != "Smith; John" || tb.Rows[1][1] != `Ann "Arbor"` ||
		tb.Quoted[1] != "11" || len(tb.Rows[2]) != 2 || !tb.Final {
		t.Fatalf("parsed: %+v", tb)
	}
	_ = json.Unmarshal([]byte(ParseTable("a\tb,c\td\n1\t2\t3\n")), &tb)
	if tb.Delimiter != "\t" || len(tb.Rows[0]) != 3 || tb.Rows[0][1] != "b,c" {
		t.Fatalf("tab: %+v", tb)
	}
	// A changed cell gets quotes when it needs them, and only then.
	_ = json.Unmarshal([]byte(ParseTable("a,b\n1,2\n")), &tb)
	tb.Rows[1][0] = "one, two"
	tb.Rows[1][1] = "plain"
	if got := FormatTable(marshal(tb)); got != "a,b\n\"one, two\",plain\n" {
		t.Fatalf("changed: %q", got)
	}
	// Text that would not come back the same is marked.
	for _, text := range []string{"a,\"b\"x\n", "a,b\"c\n"} {
		_ = json.Unmarshal([]byte(ParseTable(text)), &tb)
		if tb.Exact {
			t.Fatalf("%q: marked exact", text)
		}
	}
	if FormatTable("not json") != "" {
		t.Fatal("bad JSON: want empty text")
	}
}

// workbook builds a small .xlsx: the sheet "Orders" (the second part of the zip, to prove
// the relationship is followed) and one more sheet.
func workbook(t *testing.T) []byte {
	t.Helper()
	parts := map[string]string{
		"[Content_Types].xml": `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>`,
		"xl/workbook.xml": `<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<sheets><sheet name="Orders" sheetId="5" r:id="rId7"/><sheet name="Notes" sheetId="2" r:id="rId2"/></sheets></workbook>`,
		"xl/_rels/workbook.xml.rels": `<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId2" Type="x" Target="worksheets/sheet1.xml"/><Relationship Id="rId7" Type="x" Target="worksheets/sheet2.xml"/></Relationships>`,
		"xl/sharedStrings.xml": `<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Item</t></si><si><r><t>Qty </t></r><r><t>ordered</t></r><rPh><t>no</t></rPh></si><si><t xml:space="preserve"> A &amp; B </t></si></sst>`,
		"xl/styles.xml": `<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts><numFmt numFmtId="164" formatCode="yyyy\-mm\-dd\ hh:mm"/><numFmt numFmtId="165" formatCode="#,##0.00 &quot;days&quot;"/></numFmts>
<cellStyleXfs><xf numFmtId="14"/></cellStyleXfs><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="20"/></cellXfs></styleSheet>`,
		"xl/worksheets/sheet1.xml": `<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="str"><v>wrong sheet</v></c></row></sheetData></worksheet>`,
		"xl/worksheets/sheet2.xml": `<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>
<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>inline</t></is></c></row>
<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>12</v></c><c r="C2" s="1"><v>45000</v></c><c r="D2" s="2"><v>45000.75</v></c></row>
<row r="4"><c r="A4" t="b"><v>1</v></c><c r="B4"><f>B2*0.1</f><v>0.30000000000000004</v></c><c r="C4" s="3"><v>2.5</v></c><c r="D4" s="4"><v>0.5</v></c><c r="E4" t="str"><f>"x"</f><v>text</v></c></row>
</sheetData></worksheet>`,
	}
	var buf bytes.Buffer
	z := zip.NewWriter(&buf)
	for _, name := range []string{"[Content_Types].xml", "xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/sharedStrings.xml",
		"xl/styles.xml", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"} {
		w, err := z.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = w.Write([]byte(parts[name]))
	}
	if err := z.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestFilesReadSheet(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Files["/home/TESTUSER/orders.xlsx"] = workbook(t)
	js, err := fs.ReadSheet("/home/TESTUSER/orders.xlsx")
	if err != nil {
		t.Fatal(err)
	}
	var s sheetJSON
	if err := json.Unmarshal([]byte(js), &s); err != nil {
		t.Fatal(err)
	}
	want := [][]string{
		{"Item", "Qty ordered", "", "inline", ""},
		{" A & B ", "12", "2023-03-15", "2023-03-15 18:00:00", ""},
		{"", "", "", "", ""},
		{"TRUE", "0.3", "2.5", "12:00:00", "text"},
	}
	if s.Sheet != "Orders" || s.Sheets != 2 || s.Truncated || len(s.Rows) != len(want) {
		t.Fatalf("sheet: %s", js)
	}
	for i := range want {
		if strings.Join(s.Rows[i], "|") != strings.Join(want[i], "|") {
			t.Fatalf("row %d: %q, want %q", i+1, s.Rows[i], want[i])
		}
	}
	// Something that is no workbook says so; the session stays usable.
	f.Files["/home/TESTUSER/fake.xlsx"] = []byte("just text")
	if _, err := fs.ReadSheet("/home/TESTUSER/fake.xlsx"); err == nil || !strings.Contains(err.Error(), "not an Excel workbook") {
		t.Fatalf("no workbook: %v", err)
	}
	if _, err := fs.ReadSheet("/home/TESTUSER/orders.xlsx"); err != nil {
		t.Fatalf("after a refusal: %v", err)
	}
}

func TestSerialDate(t *testing.T) {
	cases := map[float64]string{1: "1900-01-01", 59: "1900-02-28", 61: "1900-03-01", 44927: "2023-01-01",
		0.25: "06:00:00", 45000.999999: "2023-03-16"}
	for v, want := range cases {
		if got := serialDate(v, false); got != want {
			t.Fatalf("%v: %s, want %s", v, got, want)
		}
	}
	if got := serialDate(0, true); got != "1904-01-01" {
		t.Fatalf("1904 system: %s", got)
	}
}
