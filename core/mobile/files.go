package mobile

import (
	"errors"
	"fmt"
	"os"
	"sync"
	"time"

	hs "github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver"
	"github.com/DerKyberTakt/tn5250-ios/core/internal/hostserver/ifs"
)

// maxReadText caps ReadText: a text view never needs more than this.
const maxReadText = 16 << 20

// Files browses and moves the files of the host's integrated file system (the IBM i file
// host server). Calls block until the host answers; Close may be called from another thread
// while a call is running and makes it fail at once.
type Files struct {
	opts hs.DialOptions

	mu      sync.Mutex
	cl      *ifs.Client
	refused error // the first sign-on the host turned down: never tried again
	closed  bool
}

// NewFiles prepares a file session; nothing connects until the first call. Port 0 uses the
// host's default port (the port mapper, then the well-known one; the secure one with useTLS).
func NewFiles(host string, port int, useTLS, trustAnyCertificate bool, user, password string) *Files {
	return newFiles(hs.DialOptions{Host: host, Port: port, TLS: useTLS, TrustAnyCertificate: trustAnyCertificate,
		Timeout: 20 * time.Second, User: user, Password: password})
}

// newFiles is the constructor with every option; tests name the fake server's port here.
func newFiles(o hs.DialOptions) *Files { return &Files{opts: o} }

// client returns the open connection, signing on first when there is none. A sign-on the
// host refused is remembered and returned for every later call: each wrong password counts
// toward disabling the profile.
func (f *Files) client() (*ifs.Client, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.closed {
		return nil, errors.New("the file session was closed")
	}
	if f.refused != nil {
		return nil, f.refused
	}
	if f.cl != nil {
		return f.cl, nil
	}
	cl, err := ifs.Open(f.opts)
	if err != nil {
		var refused *hs.SignonRefused
		if errors.As(err, &refused) {
			f.refused = readable(err)
			return nil, f.refused
		}
		return nil, readable(fmt.Errorf("file server: %w", err))
	}
	f.cl = cl
	return cl, nil
}

// done drops the connection after an error that is not a host answer (a lost or reset
// connection), so the next call signs on again.
func (f *Files) done(cl *ifs.Client, err error) error {
	if err == nil {
		return nil
	}
	var he *ifs.Error
	if !errors.As(err, &he) {
		f.drop(cl)
	}
	return readable(err)
}

// drop closes cl and forgets it when it is still the open connection.
func (f *Files) drop(cl *ifs.Client) {
	f.mu.Lock()
	if f.cl == cl {
		f.cl = nil
	}
	f.mu.Unlock()
	_ = cl.Close()
}

// Close ends the session. A call that is running fails at once.
func (f *Files) Close() {
	f.mu.Lock()
	f.closed = true
	cl := f.cl
	f.cl = nil
	f.mu.Unlock()
	if cl != nil {
		_ = cl.Close()
	}
}

type entryJSON struct {
	Name     string `json:"name"`
	Dir      bool   `json:"dir"`
	Size     uint64 `json:"size"`
	Modified int64  `json:"modified"`
	Link     bool   `json:"link,omitempty"`
}

// List returns the entries of a directory as a JSON array of {"name", "dir", "size",
// "modified" (Unix seconds, 0 when unknown), "link" (only when true: a symbolic link)}.
// An empty directory is "[]".
func (f *Files) List(dir string) (string, error) {
	cl, err := f.client()
	if err != nil {
		return "", err
	}
	es, err := cl.List(dir)
	if err != nil {
		return "", f.done(cl, err)
	}
	out := make([]entryJSON, 0, len(es))
	for _, e := range es {
		j := entryJSON{Name: e.Name, Dir: e.Dir, Size: e.Size, Link: e.Symlink}
		if !e.Modified.IsZero() {
			j.Modified = e.Modified.Unix()
		}
		out = append(out, j)
	}
	return marshal(out), nil
}

type textJSON struct {
	Text      string `json:"text"`
	CCSID     int    `json:"ccsid"`
	Truncated bool   `json:"truncated"`
	Binary    bool   `json:"binary"`
	Size      int64  `json:"size"`
	Form      string `json:"form"`
	Editable  bool   `json:"editable"`
}

// ReadText reads up to maxBytes of a file (0 = 1 MB, at most 16 MB) and decodes it by the
// file's CCSID, whatever the name of the file is. The JSON is {"text", "ccsid" (the one used
// to decode, 0 for binary), "truncated" (only the first part is in text), "binary", "size"
// (the bytes of the file on the host, -1 when not known), "form" (to hand to WriteText),
// "editable" (the text gives the same bytes back, so it can be changed and saved)}. Lines
// end in LF when the file has CR LF throughout. A file that is not text has binary true and
// a dump of its first 64 KB as text (offset, bytes in hex, characters).
func (f *Files) ReadText(path string, maxBytes int) (string, error) {
	if maxBytes <= 0 {
		maxBytes = 1 << 20
	}
	if maxBytes > maxReadText {
		maxBytes = maxReadText
	}
	cl, err := f.client()
	if err != nil {
		return "", err
	}
	size, modified := int64(-1), int64(0)
	if st, err := cl.Stat(path); err == nil {
		size, modified = int64(st.Size), unixOf(st)
	}
	data, reported, truncated, err := cl.ReadAll(path, maxBytes)
	if err != nil {
		return "", f.done(cl, err)
	}
	ccsid := guessCCSID(data, int(reported))
	if isBinary(data, ccsid) {
		shown := data
		if len(shown) > dumpBytes {
			shown, truncated = shown[:dumpBytes], true
		}
		return marshal(textJSON{Text: hexDump(shown), Truncated: truncated, Binary: true, Size: size}), nil
	}
	if truncated {
		return marshal(textJSON{Text: decodeText(data, ccsid, true), CCSID: ccsid, Truncated: true, Size: size}), nil
	}
	text, form, editable := readForm(data, ccsid)
	form.size, form.modified = size, modified
	return marshal(textJSON{Text: text, CCSID: ccsid, Size: size, Form: form.String(), Editable: editable}), nil
}

// Download copies a host file to a local file, byte for byte. A partial local file is
// removed when the transfer fails.
func (f *Files) Download(path, localPath string) error {
	cl, err := f.client()
	if err != nil {
		return err
	}
	out, err := os.Create(localPath)
	if err != nil {
		return fmt.Errorf("cannot create the local file: %w", pathErr(err))
	}
	err = cl.Download(path, out, nil)
	if cerr := out.Close(); err == nil && cerr != nil {
		err = fmt.Errorf("cannot write the local file: %w", pathErr(cerr))
	}
	if err != nil {
		_ = os.Remove(localPath)
		return f.done(cl, err)
	}
	return nil
}

// Upload copies a local file to the host, replacing the file there. A file that is created
// is tagged CCSID 1208 (UTF-8), as the desktop app does.
func (f *Files) Upload(localPath, path string) error {
	in, err := os.Open(localPath)
	if err != nil {
		return fmt.Errorf("cannot open the local file: %w", pathErr(err))
	}
	defer in.Close()
	cl, err := f.client()
	if err != nil {
		return err
	}
	return f.done(cl, cl.Upload(path, in, nil))
}

// MakeDir creates a directory.
func (f *Files) MakeDir(path string) error {
	cl, err := f.client()
	if err != nil {
		return err
	}
	return f.done(cl, cl.Mkdir(path))
}

// Delete deletes a file or an empty directory.
func (f *Files) Delete(path string) error {
	cl, err := f.client()
	if err != nil {
		return err
	}
	st, err := cl.Stat(path)
	if err != nil {
		return f.done(cl, err)
	}
	return f.done(cl, cl.Remove(path, st.Dir))
}

// Rename renames or moves a file or directory; it fails when the target exists.
func (f *Files) Rename(from, to string) error {
	cl, err := f.client()
	if err != nil {
		return err
	}
	return f.done(cl, cl.Rename(from, to, false))
}

// pathErr strips the local path from an os error, leaving the reason.
func pathErr(err error) error {
	var pe *os.PathError
	if errors.As(err, &pe) {
		return pe.Err
	}
	return err
}
