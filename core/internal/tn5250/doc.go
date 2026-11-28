// Package tn5250 is a 5250 display emulation engine: telnet framing (RFC 1205, 2877, 4777),
// GDS records, Write To Display orders, the read and save/restore commands, fields and the
// keyboard model (field exit, mandatory enter, auto enter, command attention keys, operator
// errors).
//
// It is a port of the TypeScript engine of tn5250-terminal and has no I/O: bytes from the
// socket go in through Session.Feed, bytes for the socket come out through Events.Send. By
// default the engine answers the host's Query as a plain 5250 display, so the host draws windows
// and menus as text. With Options.Enhanced it announces the enhanced user interface instead:
// the host then sends windows, scroll bars, selection fields (menu bars, choice fields, push
// buttons, pull-downs) and a pointer table as structured fields, the engine keeps them (see the
// Windows, ScrollBars and Selections of a Snapshot) and Session.Click, DoubleClick,
// MouseEvent and Scroll are the pointer actions for them.
//
// A Session is safe for use from several goroutines. Callbacks in Events run after the
// session's lock is released, in the order the engine produced them, so a callback may call
// back into the Session (for example Update calling Snapshot).
package tn5250
