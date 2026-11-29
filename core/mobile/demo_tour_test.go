package mobile

import (
	"fmt"
	"strings"
	"testing"
)

// tourStep fails the test unless the tour shows the scene, the keyboard is free and the
// screen holds every text in want.
func tourStep(t *testing.T, term *Terminal, step, scene string, want ...string) {
	t.Helper()
	if got := term.DemoScene(); got != scene {
		t.Fatalf("%s: scene = %q, want %q\n%s", step, got, scene, term.Text())
	}
	if got := term.Inhibited(); got != "none" {
		t.Fatalf("%s: the keyboard is %q, want unlocked", step, got)
	}
	text := term.Text()
	for _, w := range want {
		if !strings.Contains(text, w) {
			t.Fatalf("%s: the screen lacks %q\n%s", step, w, text)
		}
	}
}

func newTour(t *testing.T) *Terminal {
	t.Helper()
	term := NewTerminal(&quietListener{})
	if err := term.Demo("tour"); err != nil {
		t.Fatal(err)
	}
	return term
}

func TestTourWalksFromSignOnToSignOff(t *testing.T) {
	term := newTour(t)
	if !term.Connected() || term.Rows() != 24 || term.Cols() != 80 {
		t.Fatalf("tour: connected=%v %dx%d", term.Connected(), term.Rows(), term.Cols())
	}
	tourStep(t, term, "start", "signon", "Sign On", "User  . . .", "Password")
	if !term.SignonScreen() {
		t.Fatalf("the first screen of the tour must count as a sign-on screen")
	}

	// Enter without a user: the screen stays and says why.
	term.Press("enter")
	tourStep(t, term, "empty user", "signon", "User is required.")
	if !term.SignonScreen() {
		t.Fatalf("after the error the screen is still a sign-on screen")
	}

	// Sign on the way the app does it for a saved password.
	if !term.FillSignon("demo", "secret", true) {
		t.Fatalf("FillSignon must work on the tour's sign-on screen")
	}
	tourStep(t, term, "signed on", "menu", "Demo Main Menu", " 1. Work with orders", "90. Sign off", "===>")
	if strings.Contains(term.Text(), "secret") {
		t.Fatalf("the password must not be on any screen")
	}

	// Option 1: the list of orders, page 1 of 3.
	term.TypeText("1")
	term.Press("enter")
	tourStep(t, term, "orders", "orders", "Work with Orders", "5=Display", fmt.Sprintf("%06d", tourOrderNumber(0)),
		fmt.Sprintf("%06d", tourOrderNumber(9)), "More...")
	if strings.Contains(term.Text(), fmt.Sprintf("%06d", tourOrderNumber(10))) {
		t.Fatalf("page 1 must end with the tenth order\n%s", term.Text())
	}

	// Roll up twice: page 3 is the bottom.
	term.Press("pageDown")
	tourStep(t, term, "page 2", "orders", fmt.Sprintf("%06d", tourOrderNumber(10)), "More...")
	term.Press("pageDown")
	tourStep(t, term, "page 3", "orders", fmt.Sprintf("%06d", tourOrderNumber(29)), "Bottom")

	// Past the bottom: an error the operator resets, the page stays.
	term.Press("pageDown")
	if term.Inhibited() != "error" || !strings.Contains(term.Message(), "Roll up or down past") {
		t.Fatalf("rolling past the bottom: keyboard %q, message %q", term.Inhibited(), term.Message())
	}
	term.Press("reset")
	tourStep(t, term, "after reset", "orders", fmt.Sprintf("%06d", tourOrderNumber(29)), "Bottom")
	if term.Message() != "" {
		t.Fatalf("Reset must clear the message, got %q", term.Message())
	}

	// Roll down: page 2 again.
	term.Press("pageUp")
	tourStep(t, term, "page 2 again", "orders", fmt.Sprintf("%06d", tourOrderNumber(10)), fmt.Sprintf("%06d", tourOrderNumber(19)))

	// Option 5 on the third row of page 2: that order, with its lines and its total.
	term.Press("tab")
	term.Press("tab")
	term.TypeText("5")
	term.Press("enter")
	picked := 12
	tourStep(t, term, "order", "order", "Display Order", fmt.Sprintf("%06d", tourOrderNumber(picked)), tourOrderCustomer(picked),
		"Total . . . . . . :   "+tourMoney(tourOrderCents(picked)), "Press Enter to continue.")
	for _, line := range tourOrderLines(picked) {
		if !strings.Contains(term.Text(), line.item) {
			t.Fatalf("the order lacks the line %s\n%s", line.item, term.Text())
		}
	}

	// Enter goes back to the page the order was picked on.
	term.Press("enter")
	tourStep(t, term, "back on page 2", "orders", fmt.Sprintf("%06d", tourOrderNumber(10)), fmt.Sprintf("%06d", tourOrderNumber(19)))

	// An option the list does not know.
	term.TypeText("4")
	term.Press("enter")
	tourStep(t, term, "option 4", "orders", "Option 4 is not valid.", fmt.Sprintf("%06d", tourOrderNumber(10)))

	// F12 leaves the list.
	term.PressPF(12)
	tourStep(t, term, "menu again", "menu", "Demo Main Menu")

	// An option the menu does not have, and a command.
	term.TypeText("7")
	term.Press("enter")
	tourStep(t, term, "option 7", "menu", tourNotAvailable, "Demo Main Menu")
	term.TypeText("wrkactjob")
	term.Press("enter")
	tourStep(t, term, "a command", "menu", tourNotAvailable)

	// Option 2: the source member; F3 back.
	term.TypeText("2")
	term.Press("enter")
	tourStep(t, term, "source", "source", "ORDTOT", "dcl-f ORDERS keyed usage(*input);", "F3=Exit")
	term.PressPF(3)
	tourStep(t, term, "menu after source", "menu", "Demo Main Menu")

	// Sign off.
	term.TypeText("90")
	term.Press("enter")
	tourStep(t, term, "signed off", "signon", "Sign On")
	if !term.SignonScreen() {
		t.Fatalf("after signing off the sign-on screen is back")
	}
}

func TestTourKeysThatHaveNoAnswerLeaveTheKeyboardFree(t *testing.T) {
	term := newTour(t)
	term.FillSignon("demo", "", true)
	tourStep(t, term, "menu", "menu", "Demo Main Menu")

	for _, key := range []string{"help", "pageDown", "pageUp", "clear", "print"} {
		term.Press(key)
		tourStep(t, term, key, "menu", tourNotAvailable)
	}
	term.PressPF(4)
	tourStep(t, term, "F4", "menu", tourNotAvailable)

	// F12 on the first menu has nowhere to go; F3 signs off.
	term.PressPF(12)
	tourStep(t, term, "F12", "menu", "Demo Main Menu")
	if strings.Contains(term.Text(), tourNotAvailable) {
		t.Fatalf("F12 on the menu shows the menu again without a message\n%s", term.Text())
	}

	// System Request and Attention go out of band: the screen stays, a note says why.
	term.Press("sysreq")
	tourStep(t, term, "sysreq", "menu", tourNotAvailable, "Demo Main Menu")
	term.Press("attn")
	tourStep(t, term, "attn", "menu", tourNotAvailable)

	term.PressPF(3)
	tourStep(t, term, "F3", "signon", "Sign On")
	term.PressPF(3)
	tourStep(t, term, "F3 on sign-on", "signon", tourNotAvailable)
}

func TestTourMenuOptionsAreHotspots(t *testing.T) {
	term := newTour(t)
	term.FillSignon("demo", "x", true)
	tourStep(t, term, "menu", "menu")
	spots := term.Hotspots()
	tapped := false
	for i := 0; i+HotspotBytes <= len(spots); i += HotspotBytes {
		if spots[i+3] == 1 && spots[i+4] == 1 { // menu option 1
			tapped = term.TapHotspot(int(spots[i]), int(spots[i+1])+1)
		}
	}
	if !tapped {
		t.Fatalf("option 1 of the tour's menu must be a hotspot: % x", spots)
	}
	tourStep(t, term, "tap on option 1", "orders", "Work with Orders")

	// On the first page there is nothing above: Roll Down is the same error.
	term.Press("pageUp")
	if term.Inhibited() != "error" {
		t.Fatalf("rolling above the first page: keyboard %q", term.Inhibited())
	}
	term.Press("reset")

	// The function key labels act on a tap as well.
	tapped = false
	spots = term.Hotspots()
	for i := 0; i+HotspotBytes <= len(spots); i += HotspotBytes {
		if spots[i+3] == 2 && spots[i+4] == 3 { // F3
			tapped = term.TapHotspot(int(spots[i]), int(spots[i+1]))
		}
	}
	if !tapped {
		t.Fatalf("F3=Exit of the list must be a hotspot: % x", spots)
	}
	tourStep(t, term, "tap on F3", "menu", "Demo Main Menu")
}

func TestDemoSceneIsEmptyOutsideATour(t *testing.T) {
	term := NewTerminal(&quietListener{})
	if term.DemoScene() != "" {
		t.Fatalf("a new terminal is in no tour")
	}
	for _, kind := range []string{"menu", "source", "window"} {
		if err := term.Demo(kind); err != nil {
			t.Fatal(err)
		}
		if got := term.DemoScene(); got != "" {
			t.Fatalf("Demo(%q): scene = %q, want none", kind, got)
		}
	}
	if err := term.Demo("tour"); err != nil {
		t.Fatal(err)
	}
	if term.DemoScene() != "signon" {
		t.Fatalf("a tour starts on its sign-on screen")
	}
	// A still demo after a tour ends the tour.
	if err := term.Demo("menu"); err != nil {
		t.Fatal(err)
	}
	if term.DemoScene() != "" {
		t.Fatalf("the tour must be over after Demo(\"menu\")")
	}
}

// The still demo screens are what the pictures of a simulator run show: the tour must not
// have changed a byte of them.
func TestTourSourceIsTheStillSourceScreen(t *testing.T) {
	if string(tourSource("")) != string(demoSource()) {
		t.Fatalf("the tour's source screen without a message must equal the still one")
	}
}

func TestUnframeUndoublesAndWantsAnEndOfRecord(t *testing.T) {
	got, ok := unframe([]byte{1, 0xff, 0xff, 2, 0xff, 0xef})
	if !ok || string(got) != string([]byte{1, 0xff, 2}) {
		t.Fatalf("unframe = % x, %v", got, ok)
	}
	if _, ok := unframe([]byte{0xff, 0xfb, 0x18}); ok {
		t.Fatalf("a telnet command is not a record")
	}
}
