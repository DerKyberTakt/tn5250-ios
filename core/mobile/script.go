package mobile

import (
	"encoding/json"
	"errors"
	"strings"

	"github.com/DerKyberTakt/tn5250-ios/core/internal/runscript"
)

// defaultBlock is the number of rows a query returns when the caller passes no block size.
const defaultBlock = 200

// Script runs the statements of a Run SQL Scripts page against one host: SQL on the
// database host server, CL, Qshell and PASE commands on the remote command host server.
// Calls block until the host answers; Cancel and Close may be called from another thread
// while a call is running.
type Script struct {
	sess *runscript.Session
}

// NewScript prepares a script session; nothing connects until the first statement. Port 0
// uses the host's default ports (the port mapper, then the well-known ports; the secure
// ones when useTLS is set).
func NewScript(host string, port int, useTLS, trustAnyCertificate bool, user, password string) *Script {
	return newScript(runscript.Options{Host: host, Port: port, TLS: useTLS,
		TrustAnyCertificate: trustAnyCertificate, User: user, Password: password})
}

// newScript is the constructor with every option; tests name the fake servers' ports here.
func newScript(o runscript.Options) *Script {
	return &Script{sess: runscript.New(o)}
}

type statementJSON struct {
	Text    string `json:"text"`
	Kind    string `json:"kind"`
	Line    int    `json:"line"`
	EndLine int    `json:"endLine"`
}

// Statements splits a whole script into its statements. The result is a JSON array of
// {"text", "kind" ("sql", "cl", "qsh" or "pase"), "line", "endLine"}; line and endLine
// are 0-based line numbers of the first and last line of the statement. A script with no
// statement is "[]".
func (s *Script) Statements(text string) string {
	out := []statementJSON{}
	for _, st := range runscript.Split(text) {
		out = append(out, statementJSON{Text: st.Text, Kind: strings.ToLower(st.Kind.String()), Line: st.Line, EndLine: st.EndLine})
	}
	return marshal(out)
}

type resultJSON struct {
	Kind        string      `json:"kind"`
	Columns     []string    `json:"columns"`
	Types       []string    `json:"types"`
	Rows        [][]*string `json:"rows"`
	More        bool        `json:"more"`
	UpdateCount int         `json:"updateCount"`
	Messages    []string    `json:"messages"`
	ElapsedMs   int64       `json:"elapsedMs"`
}

func resultOf(r runscript.Result) string {
	out := resultJSON{Kind: r.Kind, Columns: r.Columns, Types: r.Types, Rows: r.Rows, More: r.More,
		UpdateCount: r.UpdateCount, Messages: r.Messages, ElapsedMs: r.Elapsed.Milliseconds()}
	if out.Kind == "" {
		out.Kind = "none"
	}
	if out.Columns == nil {
		out.Columns = []string{}
	}
	if out.Types == nil {
		out.Types = []string{}
	}
	if out.Rows == nil {
		out.Rows = [][]*string{}
	}
	if out.Messages == nil {
		out.Messages = []string{}
	}
	return marshal(out)
}

// Run runs ONE statement (a prefix such as "CL:" or "QSH:" selects the kind, otherwise it is
// guessed). block is the number of rows a query returns at first (0 = 200); Fetch brings the
// next ones. The JSON is {"kind" ("rows", "count", "none" or "error"), "columns", "types",
// "rows" (cells are strings, null for NULL), "more", "updateCount", "messages", "elapsedMs"}.
// A statement the host refuses is kind "error" with the reason in messages, not an error;
// an error means the connection or the sign-on failed.
func (s *Script) Run(text string, block int) (string, error) {
	if block <= 0 {
		block = defaultBlock
	}
	r, err := s.sess.Run(runscript.Classify(text), block)
	if err != nil {
		return "", readable(err)
	}
	return resultOf(r), nil
}

// Fetch brings the next block of the open query, in the shape of Run.
func (s *Script) Fetch(block int) (string, error) {
	if block <= 0 {
		block = defaultBlock
	}
	r, err := s.sess.Fetch(block)
	if err != nil {
		return "", readable(err)
	}
	return resultOf(r), nil
}

// Cancel asks the host to stop the SQL statement that is running. It does not wait.
func (s *Script) Cancel() {
	go func() { _ = s.sess.Cancel() }()
}

// Job is the name of the remote command server job ("number/user/name" style text as the
// host reports it), empty until a CL, Qshell or PASE statement has run.
func (s *Script) Job() string { return s.sess.Job() }

// Close ends the session. A call that is running fails at once (Close returns after it has).
func (s *Script) Close() {
	s.sess.Abort()
	s.sess.Close()
}

func marshal(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		return "null"
	}
	return string(b)
}

// readable turns an internal error into a short sentence for the app: the first line,
// without a trailing period problem.
func readable(err error) error {
	if err == nil {
		return nil
	}
	msg := strings.TrimSpace(err.Error())
	if i := strings.IndexByte(msg, '\n'); i >= 0 {
		msg = msg[:i]
	}
	if msg == "" {
		msg = "the request failed"
	}
	return errors.New(msg)
}
