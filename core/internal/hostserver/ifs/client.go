// Package ifs is a client for the IBM i file server (the integrated file system),
// the host server ACS uses for its IFS browser. Path names travel as UTF-16
// (CCSID 1200); file data is transferred as binary.
package ifs

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"path"
	"strings"
	"sync"
	"time"
	"unicode/utf16"

	hs "github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver"
)

// Request ids.
const (
	reqOpen      uint16 = 0x0002
	reqRead      uint16 = 0x0003
	reqWrite     uint16 = 0x0004
	reqClose     uint16 = 0x0009
	reqList      uint16 = 0x000A
	reqDelete    uint16 = 0x000C
	reqMkdir     uint16 = 0x000D
	reqRmdir     uint16 = 0x000E
	reqRename    uint16 = 0x000F
	reqExchange  uint16 = 0x0016
	repReturn    uint16 = 0x8001
	repOpen      uint16 = 0x8002
	repRead      uint16 = 0x8003
	repClose     uint16 = 0x8004
	repList      uint16 = 0x8005
	repExchange  uint16 = 0x8009
	repWrite     uint16 = 0x800B
	cpName       uint16 = 0x0002
	cpDirName    uint16 = 0x0001
	cpOldName    uint16 = 0x0003
	cpNewName    uint16 = 0x0004
	cpData       uint16 = 0x0020
	cpCCSIDs     uint16 = 0x000A
	nameCCSID    uint16 = 1200
	rcNoMoreFile uint16 = 0x12
	rcNotFound   uint16 = 0x02
	rcNoMoreData uint16 = 0x16
)

// chunk is the transfer block size: large enough to be fast, small enough for smooth progress.
const chunk = 256 * 1024

// Entry is one directory entry.
type Entry struct {
	Name     string    `json:"name"`
	Dir      bool      `json:"dir"`
	Symlink  bool      `json:"symlink"`
	Size     uint64    `json:"size"`
	Modified time.Time `json:"modified"`
	Created  time.Time `json:"created"`
	// Type: 1 file, 2 directory, 3 symbolic link, 4 native object (QSYS.LIB), 5 FIFO, ...
	Type     uint16 `json:"type"`
	ReadOnly bool   `json:"readOnly"`
	Hidden   bool   `json:"hidden"`
}

// Client is one signed-on file server connection. Calls are serialised.
type Client struct {
	mu       sync.Mutex
	c        *hs.Conn
	level    uint16
	maxBlock uint32
}

// Error is a file server return code.
type Error struct {
	Code uint16
	Op   string
	Path string
}

var codeText = map[uint16]string{
	0x01: "the file is in use",
	0x02: "not found",
	0x03: "the path was not found",
	0x04: "an entry with that name already exists",
	0x05: "access denied",
	0x06: "invalid file handle",
	0x07: "the name is not valid",
	0x09: "the directory is not empty",
	0x0B: "a resource limit was exceeded",
	0x0C: "the resource is not available",
	0x0D: "access denied",
	0x0E: "the directory entry is damaged",
	0x10: "the request is not valid",
	0x13: "not supported by this file system",
	0x14: "not supported by this file system",
	0x17: "not supported by this file system",
	0x18: "the user profile is not valid",
	0x20: "sharing violation (the file is open elsewhere)",
	0x21: "lock violation (the file is locked)",
}

func (e *Error) Error() string {
	t, ok := codeText[e.Code]
	if !ok {
		t = fmt.Sprintf("file server error %d", e.Code)
	}
	if e.Path != "" {
		return fmt.Sprintf("%s %s: %s", e.Op, e.Path, t)
	}
	return fmt.Sprintf("%s: %s", e.Op, t)
}

// IsNotFound reports whether err means the file or path does not exist.
func IsNotFound(err error) bool {
	var e *Error
	return errors.As(err, &e) && (e.Code == 0x02 || e.Code == 0x03)
}

// Open signs on to the file server and negotiates attributes.
func Open(o hs.DialOptions) (*Client, error) {
	c, err := hs.Dial(hs.ServerFile, "as-file", o)
	if err != nil {
		return nil, err
	}
	cl := &Client{c: c}
	body := (&hs.Builder{}).U16(0).U16(16).U16(0x0006).U32(0xFFFFFFFF).Param(cpCCSIDs, []byte{0x04, 0xB0, 0x34, 0xB0, 0xF2, 0x00}).Bytes()
	rep, err := c.Request(&hs.Frame{TemplateLen: 10, ReqRepID: reqExchange, Body: body})
	if err != nil {
		_ = c.Close()
		return nil, fmt.Errorf("file server: %w", err)
	}
	if rep.ReqRepID != repExchange {
		_ = c.Close()
		return nil, fmt.Errorf("file server refused the session (reply %04X, code %d)", rep.ReqRepID, hs.At(rep.Body).U16(22))
	}
	b := hs.At(rep.Body)
	cl.level = b.U16(22)
	cl.maxBlock = b.U32(26)
	return cl, nil
}

// Close ends the session.
func (cl *Client) Close() error { return cl.c.Close() }

// Level is the negotiated datastream level.
func (cl *Client) Level() uint16 { return cl.level }

func utf16Name(s string) []byte {
	u := utf16.Encode([]rune(s))
	out := make([]byte, 2*len(u))
	for i, v := range u {
		out[2*i] = byte(v >> 8)
		out[2*i+1] = byte(v)
	}
	return out
}

func decodeName(b []byte, ccsid uint16) string {
	if ccsid == 1200 || ccsid == 13488 || ccsid == 61952 || ccsid == 0 {
		u := make([]uint16, len(b)/2)
		for i := range u {
			u[i] = uint16(b[2*i])<<8 | uint16(b[2*i+1])
		}
		return string(utf16.Decode(u))
	}
	return string(b)
}

// Clean normalises an IFS path: absolute, forward slashes, no trailing slash.
func Clean(p string) string {
	p = strings.ReplaceAll(strings.TrimSpace(p), "\\", "/")
	if !strings.HasPrefix(p, "/") {
		p = "/" + p
	}
	return path.Clean(p)
}

func (cl *Client) returnCode(rep *hs.Frame, op, p string) error {
	if rep.ReqRepID != repReturn {
		return nil
	}
	if code := hs.At(rep.Body).U16(22); code != 0 {
		return &Error{Code: code, Op: op, Path: p}
	}
	return nil
}

func when(b hs.At, off int) time.Time {
	secs := b.U32(off)
	if secs == 0 {
		return time.Time{}
	}
	return time.Unix(int64(secs), int64(b.U32(off+4))*1000).UTC()
}

func parseEntry(rep *hs.Frame) (Entry, bool) {
	b := hs.At(rep.Body)
	tmpl := int(rep.TemplateLen)
	params, _ := b.Params(hs.HeaderLen + tmpl)
	if len(params) == 0 {
		return Entry{}, false
	}
	e := Entry{
		Created:  when(b, 22),
		Modified: when(b, 30),
		Size:     uint64(b.U32(46)),
		Type:     b.U16(54),
	}
	attrs := b.U32(50)
	e.ReadOnly = attrs&0x01 != 0
	e.Hidden = attrs&0x02 != 0
	e.Dir = attrs&0x10 != 0 || e.Type == 2
	if tmpl >= 81+8-hs.HeaderLen {
		if large := b.U64(81); large > 0 {
			e.Size = large
		}
	}
	if tmpl >= 92-hs.HeaderLen {
		e.Symlink = b.U8(91) != 0 || e.Type == 3
	}
	e.Name = decodeName(params[0].Data, b.U16(73))
	return e, true
}

// MaxListEntries bounds one listing: a host that never says "done" must not grow the
// list without limit.
const MaxListEntries = 500000

// list sends one list-attributes request for name (a path, or a pattern like "/home/*").
func (cl *Client) list(name, op, display string) ([]Entry, error) {
	body := (&hs.Builder{}).U16(0).U32(0).U16(nameCCSID).U32(1).U16(0).U16(0xFFFF).U16(0x0001).U16(0).
		Param(cpName, utf16Name(name)).Bytes()
	if err := cl.c.Send(&hs.Frame{TemplateLen: 20, ReqRepID: reqList, Body: body}); err != nil {
		return nil, err
	}
	var out []Entry
	for {
		rep, err := cl.c.Read()
		if err != nil {
			return nil, err
		}
		switch rep.ReqRepID {
		case repList:
			if e, ok := parseEntry(rep); ok && e.Name != "." && e.Name != ".." {
				if len(out) >= MaxListEntries {
					return nil, fmt.Errorf("%s %s: the host listed more than %d entries; stopped", op, display, MaxListEntries)
				}
				out = append(out, e)
			}
		case repReturn:
			code := hs.At(rep.Body).U16(22)
			if code != 0 && code != rcNoMoreFile {
				return nil, &Error{Code: code, Op: op, Path: display}
			}
			return out, nil
		default:
			return nil, fmt.Errorf("%s %s: unexpected reply %04X", op, display, rep.ReqRepID)
		}
		if hs.At(rep.Body).U16(20)&1 == 0 {
			return out, nil
		}
	}
}

// List returns the entries of a directory.
func (cl *Client) List(dir string) ([]Entry, error) {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	dir = Clean(dir)
	pattern := dir + "/*"
	if dir == "/" {
		pattern = "/*"
	}
	es, err := cl.list(pattern, "list", dir)
	// A folder with nothing in it answers the wildcard with "not found" (nothing matched);
	// that is an empty listing when the folder itself is there.
	var e *Error
	if errors.As(err, &e) && e.Code == rcNotFound {
		if st, serr := cl.statLocked(dir); serr == nil && st.Dir {
			return []Entry{}, nil
		}
	}
	return es, err
}

// ListPattern returns the entries of dir whose names match pattern (* and ? wildcards,
// matched by the host), so a folder of tens of thousands of files is filtered before
// it comes over. A pattern without wildcards matches names containing it.
func (cl *Client) ListPattern(dir, pattern string) ([]Entry, error) {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	dir = Clean(dir)
	pattern = strings.TrimSpace(strings.ReplaceAll(pattern, "/", ""))
	if pattern == "" {
		pattern = "*"
	} else if !strings.ContainsAny(pattern, "*?") {
		pattern = "*" + pattern + "*"
	}
	p := dir + "/" + pattern
	if dir == "/" {
		p = "/" + pattern
	}
	return cl.list(p, "search", dir)
}

// Stat returns the entry for one path.
func (cl *Client) Stat(p string) (Entry, error) {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	return cl.statLocked(p)
}

func (cl *Client) statLocked(p string) (Entry, error) {
	p = Clean(p)
	es, err := cl.list(p, "stat", p)
	if err != nil {
		return Entry{}, err
	}
	if len(es) == 0 {
		return Entry{}, &Error{Code: 0x02, Op: "stat", Path: p}
	}
	return es[0], nil
}

func (cl *Client) simple(id, cp uint16, tmpl uint16, head *hs.Builder, name, op string) error {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	rep, err := cl.c.Request(&hs.Frame{TemplateLen: tmpl, ReqRepID: id, Body: head.Param(cp, utf16Name(name)).Bytes()})
	if err != nil {
		return err
	}
	return cl.returnCode(rep, op, name)
}

// Mkdir creates a directory.
func (cl *Client) Mkdir(p string) error {
	p = Clean(p)
	return cl.simple(reqMkdir, cpDirName, 8, (&hs.Builder{}).U16(0).U16(nameCCSID).U32(1), p, "create folder")
}

// Remove deletes a file, or an empty directory when dir is true.
func (cl *Client) Remove(p string, dir bool) error {
	p = Clean(p)
	if dir {
		// Delete directory (JTOpen IFSDeleteDirReq): CCSID at 22, working directory handle
		// at 24, flags at 28, template 10. With the 8-byte template of a file delete the
		// host answers 17 (data stream syntax error).
		return cl.simple(reqRmdir, cpDirName, 10, (&hs.Builder{}).U16(0).U16(nameCCSID).U32(1).U16(0), p, "delete folder")
	}
	return cl.simple(reqDelete, cpName, 8, (&hs.Builder{}).U16(0).U16(nameCCSID).U32(1), p, "delete")
}

// Rename renames or moves a file or directory.
func (cl *Client) Rename(from, to string, replace bool) error {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	from, to = Clean(from), Clean(to)
	flags := uint16(0)
	if replace {
		flags = 1
	}
	body := (&hs.Builder{}).U16(0).U16(nameCCSID).U16(nameCCSID).U32(1).U32(1).U16(flags).
		Param(cpOldName, utf16Name(from)).Param(cpNewName, utf16Name(to)).Bytes()
	rep, err := cl.c.Request(&hs.Frame{TemplateLen: 16, ReqRepID: reqRename, Body: body})
	if err != nil {
		return err
	}
	return cl.returnCode(rep, "rename", from)
}

// Open modes.
const (
	openRead    = iota // access read, open existing
	openReplace        // access write, create or replace
)

// Default data CCSID a file gets when it is created by an upload: the bytes come from a PC
// file, which is UTF-8 far more often than anything else. Binary files do not care.
const uploadCCSID uint16 = 1208

// open opens p and returns the file handle and the file's data CCSID (0 when the server does
// not say). dataCCSID goes into the request: it tags a file that is created; data itself is
// never converted (the conversion flag stays off).
func (cl *Client) open(p string, mode int, dataCCSID uint16) (uint32, uint16, error) {
	access, options := uint16(0x01), uint16(0x08)
	if mode == openReplace {
		access, options = 0x02, 0x02
	}
	b := (&hs.Builder{}).U16(0).U16(nameCCSID).U32(1).U16(dataCCSID).U16(access).U16(0).U16(0).U16(options).
		U32(0).U32(0).U16(1).U32(0).U32(0)
	tmpl := uint16(36)
	if cl.level >= 16 {
		b.U64(0)
		tmpl = 44
	}
	rep, err := cl.c.Request(&hs.Frame{TemplateLen: tmpl, ReqRepID: reqOpen, Body: b.Param(cpName, utf16Name(p)).Bytes()})
	if err != nil {
		return 0, 0, err
	}
	op := "open"
	if mode == openReplace {
		op = "write"
	}
	if err := cl.returnCode(rep, op, p); err != nil {
		return 0, 0, err
	}
	if rep.ReqRepID != repOpen {
		return 0, 0, fmt.Errorf("%s %s: unexpected reply %04X", op, p, rep.ReqRepID)
	}
	r := hs.At(rep.Body)
	// Open reply (JTOpen IFSOpenRep): file handle u32 at 22, file id 8 bytes at 26, the
	// file's data CCSID u16 at 34. (Reading the CCSID at 26 gave two bytes of the file id.)
	var ccsid uint16
	if len(rep.Body) >= 36-hs.HeaderLen { // offsets count from the frame start; Body starts after the header
		ccsid = r.U16(34)
	}
	return r.U32(22), ccsid, nil
}

func (cl *Client) closeHandle(h uint32) error {
	body := (&hs.Builder{}).U16(0).U32(h).U16(2).U16(0xFFFF).U16(0).U8(0).U64(0).Bytes()
	rep, err := cl.c.Request(&hs.Frame{TemplateLen: 21, ReqRepID: reqClose, Body: body})
	if err != nil {
		return err
	}
	if rep.ReqRepID == repClose || rep.ReqRepID == repReturn {
		if code := hs.At(rep.Body).U16(22); code != 0 {
			return &Error{Code: code, Op: "close"}
		}
	}
	return nil
}

// Download copies a file to w. progress (optional) gets the bytes done so far.
func (cl *Client) Download(p string, w io.Writer, progress func(done int64)) error {
	_, err := cl.download(p, w, progress)
	return err
}

// ErrTooLarge stops a read at the caller's limit; what was read so far is kept.
var ErrTooLarge = errors.New("too large")

// ReadAll returns the whole file (at most max bytes: truncated is set and the rest is left
// unread) and the file's data CCSID as the server reports it (0 = unknown). The connection
// stays usable after a truncated read.
func (cl *Client) ReadAll(p string, max int) (data []byte, ccsid uint16, truncated bool, err error) {
	var buf bytes.Buffer
	lw := &limitWriter{w: &buf, left: max}
	ccsid, err = cl.download(p, lw, nil)
	if errors.Is(err, ErrTooLarge) {
		return buf.Bytes(), ccsid, true, nil
	}
	return buf.Bytes(), ccsid, false, err
}

type limitWriter struct {
	w    io.Writer
	left int
}

func (l *limitWriter) Write(b []byte) (int, error) {
	if len(b) > l.left {
		_, _ = l.w.Write(b[:l.left])
		l.left = 0
		return 0, ErrTooLarge
	}
	n, err := l.w.Write(b)
	l.left -= n
	return n, err
}

// WriteAll replaces (or creates) the file at p with data, tagged with the data CCSID
// (0 = let the server choose).
func (cl *Client) WriteAll(p string, data []byte, ccsid uint16) error {
	return cl.upload(p, bytes.NewReader(data), nil, ccsid)
}

func (cl *Client) download(p string, w io.Writer, progress func(done int64)) (uint16, error) {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	p = Clean(p)
	h, ccsid, err := cl.open(p, openRead, nameCCSID)
	if err != nil {
		return 0, err
	}
	var done int64
	readErr := func() error {
		for {
			// Read request (JTOpen IFSReadReq): handle at 22, base offset at 26, relative
			// offset at 30, length at 34, pre-read length at 38 (template 22); from level
			// 16 the offsets are the 64-bit ones at 42 and 50 and the 32-bit ones stay zero.
			rb := (&hs.Builder{}).U16(0).U32(h).U32(0)
			tmpl := uint16(22)
			if cl.level >= 16 {
				rb.U32(0).U32(chunk).U32(0).U64(0).U64(uint64(done))
				tmpl = 38
			} else {
				rb.U32(uint32(done)).U32(chunk).U32(0)
			}
			if err := cl.c.Send(&hs.Frame{TemplateLen: tmpl, ReqRepID: reqRead, Body: rb.Bytes()}); err != nil {
				return err
			}
			got := 0
			// A writer that stops (the caller's size limit, a full disk) ends the download,
			// but the replies the server still chains to this request are read first: left
			// on the wire, the next request would get one of them as its answer.
			var stopped error
			for {
				rep, err := cl.c.Read()
				if err != nil {
					return err
				}
				b := hs.At(rep.Body)
				switch rep.ReqRepID {
				case repRead:
					n := int(b.U32(24)) - 6
					data := b.Slice(30, n)
					if n > 0 && data != nil && stopped == nil {
						if _, err := w.Write(data); err != nil {
							stopped = err
						} else {
							got += n
							done += int64(n)
							if progress != nil {
								progress(done)
							}
						}
					}
				case repReturn:
					code := b.U16(22)
					if stopped != nil {
						break
					}
					if code == rcNoMoreData {
						return nil
					}
					if code != 0 {
						return &Error{Code: code, Op: "download", Path: p}
					}
				default:
					return fmt.Errorf("download %s: unexpected reply %04X", p, rep.ReqRepID)
				}
				if b.U16(20)&1 == 0 {
					break
				}
			}
			if stopped != nil {
				return stopped
			}
			if got == 0 {
				return nil
			}
		}
	}()
	closeErr := cl.closeHandle(h)
	if readErr != nil {
		return ccsid, readErr
	}
	return ccsid, closeErr
}

// Upload writes r to the file at p, replacing it when it exists. progress (optional) gets bytes done.
// A file that is created is tagged CCSID 1208 (UTF-8).
func (cl *Client) Upload(p string, r io.Reader, progress func(done int64)) error {
	return cl.upload(p, r, progress, uploadCCSID)
}

func (cl *Client) upload(p string, r io.Reader, progress func(done int64), ccsid uint16) error {
	cl.mu.Lock()
	defer cl.mu.Unlock()
	p = Clean(p)
	h, _, err := cl.open(p, openReplace, ccsid)
	if err != nil {
		return err
	}
	var done int64
	buf := make([]byte, chunk)
	writeErr := func() error {
		for {
			n, rerr := io.ReadFull(r, buf)
			if n > 0 {
				// Write request (JTOpen IFSWriteReq): handle at 22, base offset at 26, relative
				// offset at 30, data flags at 34 (2 = reply wanted), data CCSID at 36 (template
				// 18). From level 16 the offsets are the 64-bit ones at 38 and 46 (template 34)
				// and the 32-bit ones must stay zero: with the offset in both, the host answers
				// 17 (data stream syntax error) to every block after the first.
				b := (&hs.Builder{}).U16(0).U32(h).U32(0)
				tmpl := uint16(18)
				if cl.level >= 16 {
					b.U32(0).U16(2).U16(0xFFFF).U64(0).U64(uint64(done))
					tmpl = 34
				} else {
					b.U32(uint32(done)).U16(2).U16(0xFFFF)
				}
				rep, err := cl.c.Request(&hs.Frame{TemplateLen: tmpl, ReqRepID: reqWrite, Body: b.Param(cpData, buf[:n]).Bytes()})
				if err != nil {
					return err
				}
				rb := hs.At(rep.Body)
				switch rep.ReqRepID {
				case repWrite:
					if code := rb.U16(22); code != 0 {
						return &Error{Code: code, Op: "upload", Path: p}
					}
					if left := rb.U32(28); left != 0 {
						return fmt.Errorf("upload %s: the host wrote %d of %d bytes (disk full or quota?)", p, n-int(left), n)
					}
				case repReturn:
					if code := rb.U16(22); code != 0 {
						return &Error{Code: code, Op: "upload", Path: p}
					}
				default:
					return fmt.Errorf("upload %s: unexpected reply %04X", p, rep.ReqRepID)
				}
				done += int64(n)
				if progress != nil {
					progress(done)
				}
			}
			if rerr == io.EOF || rerr == io.ErrUnexpectedEOF {
				return nil
			}
			if rerr != nil {
				return rerr
			}
		}
	}()
	closeErr := cl.closeHandle(h)
	if writeErr != nil {
		return writeErr
	}
	return closeErr
}
