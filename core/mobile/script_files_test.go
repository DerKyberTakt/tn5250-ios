package mobile

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	hs "github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver/db/dbtest"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver/ifs/ifstest"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver/rmtcmd/rmtcmdtest"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/runscript"
)

func scriptDB(sql string) any {
	s := strings.ToUpper(strings.TrimSpace(sql))
	switch {
	case strings.HasPrefix(s, "SELECT * FROM NOWHERE"):
		return dbtest.Fail{Class: 7, Code: -204, ID: "SQL0204", Text: "NOWHERE not found.", SQLCode: -204, SQLState: "42704"}
	case strings.HasPrefix(s, "SELECT"):
		return dbtest.Table{
			Cols: []dbtest.Col{{Name: "N", Type: 496, Length: 4, CCSID: 65535}, {Name: "NAME", Type: 449, Length: 10, CCSID: 37}},
			Rows: [][]any{{int64(1), "ONE"}, {int64(2), "TWO"}, {int64(3), "THREE"}},
		}
	case strings.HasPrefix(s, "INSERT"):
		return dbtest.Exec{Count: 2}
	}
	return dbtest.Fail{Class: 7, Code: -104, ID: "SQL0104", Text: "Token not valid.", SQLCode: -104, SQLState: "42601"}
}

func scriptCmd(command string) (uint16, []rmtcmdtest.Message) {
	if strings.HasPrefix(command, "SNDMSG") {
		return 0, []rmtcmdtest.Message{{ID: "CPC2301", Type: 1, Text: "Message sent to user QSYSOPR."}}
	}
	return 0x0400, []rmtcmdtest.Message{{ID: "CPF0006", Type: 15, Severity: 30, Text: "Errors occurred in command."}}
}

func newTestScript(t *testing.T) *Script {
	t.Helper()
	d, err := dbtest.New("127.0.0.1:0", "TESTUSER", "SECRET1", 2, scriptDB)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = d.Close() })
	c, err := rmtcmdtest.New("127.0.0.1:0", "TESTUSER", "SECRET1", 2, scriptCmd)
	if err != nil {
		t.Fatal(err)
	}
	c.JobName = "QZRCSRVS  TESTUSER  123456"
	t.Cleanup(func() { _ = c.Close() })
	s := newScript(runscript.Options{Host: "127.0.0.1", DatabasePort: d.Port(), CommandPort: c.Port(), User: "testuser", Password: "SECRET1"})
	t.Cleanup(s.Close)
	return s
}

func decodeResult(t *testing.T, js string) resultJSON {
	t.Helper()
	var r resultJSON
	if err := json.Unmarshal([]byte(js), &r); err != nil {
		t.Fatalf("not JSON: %v: %s", err, js)
	}
	return r
}

func TestScriptQueryReturnsRowsAsJSON(t *testing.T) {
	s := newTestScript(t)
	js, err := s.Run("select n, name from t", 2)
	if err != nil {
		t.Fatal(err)
	}
	r := decodeResult(t, js)
	if r.Kind != "rows" || !r.More || len(r.Rows) != 2 || len(r.Columns) != 2 || r.Columns[0] != "N" || r.Types[0] != "INTEGER" {
		t.Fatalf("first block: %s", js)
	}
	if r.Rows[1][0] == nil || *r.Rows[1][0] != "2" || *r.Rows[1][1] != "TWO" {
		t.Fatalf("cells: %s", js)
	}
	js, err = s.Fetch(2)
	if err != nil {
		t.Fatal(err)
	}
	r = decodeResult(t, js)
	if r.Kind != "rows" || len(r.Rows) != 1 || r.More || *r.Rows[0][1] != "THREE" {
		t.Fatalf("second block: %s", js)
	}
}

func TestScriptCountAndHostError(t *testing.T) {
	s := newTestScript(t)
	js, err := s.Run("insert into t values (1)", 0)
	if err != nil {
		t.Fatal(err)
	}
	if r := decodeResult(t, js); r.Kind != "count" || r.UpdateCount != 2 || r.Rows == nil || r.Messages == nil {
		t.Fatalf("insert: %s", js)
	}
	js, err = s.Run("select * from nowhere", 0)
	if err != nil {
		t.Fatal(err)
	}
	if r := decodeResult(t, js); r.Kind != "error" || len(r.Messages) == 0 || !strings.Contains(r.Messages[0], "SQL0204") {
		t.Fatalf("refused statement: %s", js)
	}
}

func TestScriptCLStatement(t *testing.T) {
	s := newTestScript(t)
	js, err := s.Run("CL: SNDMSG MSG('hi') TOUSR(QSYSOPR)", 0)
	if err != nil {
		t.Fatal(err)
	}
	r := decodeResult(t, js)
	if r.Kind == "error" || len(r.Messages) == 0 || !strings.Contains(r.Messages[0], "CPC2301") {
		t.Fatalf("CL result: %s", js)
	}
	if !strings.Contains(s.Job(), "QZRCSRVS") {
		t.Fatalf("job %q", s.Job())
	}
	js, err = s.Run("CL: DSPFOO", 0)
	if err != nil {
		t.Fatal(err)
	}
	if r := decodeResult(t, js); r.Kind != "error" {
		t.Fatalf("failing CL: %s", js)
	}
}

func TestScriptStatementsSplitsThree(t *testing.T) {
	s := NewScript("127.0.0.1", 1, false, false, "u", "p")
	text := "select * from a;\n\nCL: DSPLIBL\n\nQSH: ls -l /tmp\n"
	var got []statementJSON
	if err := json.Unmarshal([]byte(s.Statements(text)), &got); err != nil {
		t.Fatal(err)
	}
	if len(got) != 3 || got[0].Kind != "sql" || got[1].Kind != "cl" || got[2].Kind != "qsh" ||
		got[0].Text != "select * from a" || got[1].Text != "DSPLIBL" || got[2].Line != 4 {
		t.Fatalf("statements: %+v", got)
	}
	if s.Statements("   \n") != "[]" {
		t.Fatalf("empty script: %s", s.Statements("   \n"))
	}
}

func TestScriptSignonRefusedIsNotRetried(t *testing.T) {
	d, err := dbtest.New("127.0.0.1:0", "TESTUSER", "SECRET1", 2, scriptDB)
	if err != nil {
		t.Fatal(err)
	}
	s := newScript(runscript.Options{Host: "127.0.0.1", DatabasePort: d.Port(), User: "testuser", Password: "WRONG"})
	defer s.Close()
	_, err = s.Run("select 1 from t", 0)
	if err == nil || !strings.Contains(err.Error(), "password is not correct") {
		t.Fatalf("want a refusal, got %v", err)
	}
	_ = d.Close() // a second sign-on attempt would now fail differently
	_, err2 := s.Run("select 1 from t", 0)
	if err2 == nil || !strings.Contains(err2.Error(), "not signing on again") {
		t.Fatalf("second call: %v", err2)
	}
}

func TestScriptCloseFailsARunningCall(t *testing.T) {
	release := make(chan struct{})
	started := make(chan struct{}, 1)
	d, err := dbtest.New("127.0.0.1:0", "TESTUSER", "SECRET1", 2, func(sql string) any {
		if strings.HasPrefix(strings.ToUpper(strings.TrimSpace(sql)), "INSERT") {
			started <- struct{}{}
			<-release
		}
		return dbtest.Exec{Count: 1}
	})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { close(release); _ = d.Close() }()
	s := newScript(runscript.Options{Host: "127.0.0.1", DatabasePort: d.Port(), User: "testuser", Password: "SECRET1"})
	done := make(chan error, 1)
	go func() { _, err := s.Run("insert into t values (1)", 0); done <- err }()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("statement never reached the server")
	}
	s.Close()
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("the running call should fail")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("Close did not unblock the running call")
	}
}

func newTestFiles(t *testing.T, password string) (*Files, *ifstest.Server) {
	t.Helper()
	f, err := ifstest.New("127.0.0.1:0", "TESTUSER", "SECRET1", 1)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = f.Close() })
	fs := newFiles(hs.DialOptions{Host: "127.0.0.1", Port: f.Port(), User: "testuser", Password: password, Timeout: 5 * time.Second})
	t.Cleanup(fs.Close)
	return fs, f
}

func TestFilesListIncludingEmptyDirectory(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Dirs["/home/TESTUSER"] = true
	f.Dirs["/home/TESTUSER/empty"] = true
	f.Dirs["/home/TESTUSER/sub"] = true
	f.Files["/home/TESTUSER/a.txt"] = []byte("hello")
	js, err := fs.List("/home/TESTUSER")
	if err != nil {
		t.Fatal(err)
	}
	var es []entryJSON
	if err := json.Unmarshal([]byte(js), &es); err != nil {
		t.Fatal(err)
	}
	seen := map[string]entryJSON{}
	for _, e := range es {
		seen[e.Name] = e
	}
	if len(es) != 3 || !seen["sub"].Dir || !seen["empty"].Dir || seen["a.txt"].Dir || seen["a.txt"].Size != 5 {
		t.Fatalf("listing: %s", js)
	}
	js, err = fs.List("/home/TESTUSER/empty")
	if err != nil || js != "[]" {
		t.Fatalf("empty directory: %q %v", js, err)
	}
	f.EmptyDirNotFound = true
	js, err = fs.List("/home/TESTUSER/empty")
	if err != nil || js != "[]" {
		t.Fatalf("empty directory (host says not found): %q %v", js, err)
	}
	if _, err = fs.List("/home/TESTUSER/nowhere"); err == nil {
		t.Fatal("a missing directory is an error")
	}
}

func TestFilesReadText(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Files["/home/TESTUSER/a.txt"] = []byte("caf\xc3\xa9 au lait\nline 2\n")
	js, err := fs.ReadText("/home/TESTUSER/a.txt", 0)
	if err != nil {
		t.Fatal(err)
	}
	var r textJSON
	if err := json.Unmarshal([]byte(js), &r); err != nil {
		t.Fatal(err)
	}
	if r.Text != "café au lait\nline 2\n" || r.CCSID != 1208 || r.Truncated || r.Binary {
		t.Fatalf("text: %s", js)
	}
	f.Files["/home/TESTUSER/e.txt"] = []byte{0xC8, 0x85, 0x93, 0x93, 0x96, 0x15, 0xE3, 0x85, 0xA2, 0xA3} // "Hello\nTest" in CCSID 37
	f.CCSIDs["/home/TESTUSER/e.txt"] = 37
	js, _ = fs.ReadText("/home/TESTUSER/e.txt", 0)
	_ = json.Unmarshal([]byte(js), &r)
	if r.Text != "Hello\nTest" || r.CCSID != 37 {
		t.Fatalf("EBCDIC text: %s", js)
	}
	js, _ = fs.ReadText("/home/TESTUSER/a.txt", 6)
	r = textJSON{}
	_ = json.Unmarshal([]byte(js), &r)
	if !r.Truncated || r.Text != "café " {
		t.Fatalf("truncated: %s", js)
	}
	f.Files["/home/TESTUSER/b.bin"] = []byte{0x7F, 'E', 'L', 'F', 0, 1, 2, 0, 0, 9}
	f.CCSIDs["/home/TESTUSER/b.bin"] = 65535
	js, err = fs.ReadText("/home/TESTUSER/b.bin", 0)
	if err != nil {
		t.Fatal(err)
	}
	r = textJSON{}
	_ = json.Unmarshal([]byte(js), &r)
	if !r.Binary || !strings.HasPrefix(r.Text, "00000000  7F 45 4C 46 00 01 02 00  00 09") {
		t.Fatalf("binary: %s", js)
	}
}

func TestFilesUploadThenDownloadRoundTrip(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Dirs["/home/TESTUSER"] = true
	dir := t.TempDir()
	src := filepath.Join(dir, "in.bin")
	data := bytes.Repeat([]byte("0123456789abcdef\x00\xff"), 30000) // over one transfer block
	if err := os.WriteFile(src, data, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := fs.Upload(src, "/home/TESTUSER/up.bin"); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(f.Files["/home/TESTUSER/up.bin"], data) {
		t.Fatal("host holds different bytes")
	}
	dst := filepath.Join(dir, "out.bin")
	if err := fs.Download("/home/TESTUSER/up.bin", dst); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(dst)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("downloaded bytes differ (%v)", err)
	}
	if err := fs.Download("/home/TESTUSER/none.bin", filepath.Join(dir, "none.bin")); err == nil {
		t.Fatal("missing host file")
	}
	if _, err := os.Stat(filepath.Join(dir, "none.bin")); err == nil {
		t.Fatal("a failed download must not leave a local file")
	}
}

func TestFilesMakeDirRenameDelete(t *testing.T) {
	fs, f := newTestFiles(t, "SECRET1")
	f.Dirs["/home/TESTUSER"] = true
	f.Files["/home/TESTUSER/a.txt"] = []byte("x")
	if err := fs.MakeDir("/home/TESTUSER/d"); err != nil || !f.Dirs["/home/TESTUSER/d"] {
		t.Fatalf("mkdir: %v", err)
	}
	if err := fs.Rename("/home/TESTUSER/a.txt", "/home/TESTUSER/b.txt"); err != nil {
		t.Fatalf("rename: %v", err)
	}
	if _, ok := f.Files["/home/TESTUSER/b.txt"]; !ok {
		t.Fatal("renamed file missing")
	}
	if err := fs.Delete("/home/TESTUSER/b.txt"); err != nil {
		t.Fatalf("delete file: %v", err)
	}
	if err := fs.Delete("/home/TESTUSER/d"); err != nil || f.Dirs["/home/TESTUSER/d"] {
		t.Fatalf("delete directory: %v", err)
	}
	if err := fs.Delete("/home/TESTUSER/gone"); err == nil {
		t.Fatal("deleting a missing path is an error")
	}
}

func TestFilesSignonRefusedIsRemembered(t *testing.T) {
	fs, f := newTestFiles(t, "WRONG")
	_, err := fs.List("/home")
	if err == nil || !strings.Contains(err.Error(), "password is not correct") {
		t.Fatalf("want a refusal, got %v", err)
	}
	_ = f.Close() // a second sign-on attempt would fail with a connection error instead
	err2 := fs.MakeDir("/home/x")
	if err2 == nil || err2.Error() != err.Error() {
		t.Fatalf("later call: %v (first: %v)", err2, err)
	}
	if strings.Contains(err.Error(), "WRONG") {
		t.Fatal("the password must not appear in an error")
	}
}

func TestDecodeGuesses(t *testing.T) {
	if c := guessCCSID([]byte("plain ascii"), 0); c != 1208 {
		t.Fatalf("ascii untagged: %d", c)
	}
	if c := guessCCSID([]byte{0xFF, 0xFE, 'a', 0}, 1208); c != 1202 {
		t.Fatalf("BOM wins: %d", c)
	}
	if got := decodeText([]byte{'h', 0, 'i', 0}, 1202, false); got != "hi" {
		t.Fatalf("utf16le: %q", got)
	}
	if got := decodeText([]byte("ab\xc3"), 1208, true); got != "ab" {
		t.Fatalf("cut rune: %q", got)
	}
}
