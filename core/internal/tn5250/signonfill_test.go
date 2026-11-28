package tn5250

import (
	"strings"
	"testing"
)

func hiddenFieldText(h *harness) string {
	for i, f := range h.screen().fields {
		if !f.bypass() && f.nondisplay() {
			return strings.TrimRight(h.fieldText(i), " ")
		}
	}
	return ""
}

func TestFillSignonTypesUserAndPassword(t *testing.T) {
	h := kbHarness(t, Options{ScreenSize: "27x132", CodePage: 37})
	h.session.Feed(loadCapture(t, "pub400-signon-3477fc").inbound(t))
	before := len(h.sent)
	if !h.session.FillSignon("alex", "secret", false) {
		t.Fatal("the PUB400 sign-on screen must be recognised")
	}
	if !strings.Contains(h.rowText(4), "ALEX") {
		t.Errorf("row 4 = %q, want the user", h.rowText(4))
	}
	if got := hiddenFieldText(h); !strings.EqualFold(got, "secret") {
		t.Errorf("password field holds %d characters, want 6", len(got))
	}
	if len(h.sent) != before {
		t.Errorf("without enter nothing may be sent")
	}
	// A second fill replaces what is there instead of appending to it.
	if !h.session.FillSignon("bob", "pw", true) {
		t.Fatal("second fill refused")
	}
	if strings.Contains(h.rowText(4), "ALEX") || !strings.Contains(h.rowText(4), "BOB") {
		t.Errorf("row 4 = %q, want only the new user", h.rowText(4))
	}
	if len(h.sent) != before+1 {
		t.Errorf("enter must send one record, sent %d", len(h.sent)-before)
	}
}

func TestFillSignonRefusesOtherScreens(t *testing.T) {
	h := kbHarness(t, Options{ScreenSize: "24x80", CodePage: 37})
	if h.session.FillSignon("alex", "secret", true) {
		t.Fatal("an empty screen is not a sign-on screen")
	}
	if len(h.sent) != 0 {
		t.Errorf("nothing may be sent")
	}
}
