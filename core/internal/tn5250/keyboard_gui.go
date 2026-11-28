package tn5250

import "strings"

// The keyboard and pointer behaviour of the enhanced interface: selection fields, host scroll
// bars and the Programmable Mouse Buttons table.

// scrollBar is pointer use of a host scroll bar: the bar's MDT goes on with the increment to
// report (1 = an arrow, more = a slider drag, 0 = a page), the cursor moves onto the bar when
// the host asked for that, and a Roll AID goes to the host: Roll Up / Roll Right toward the
// end, Roll Down / Roll Left back.
func (k *keyboard) scrollBar(addr int, forward bool, increment int) {
	bar := k.screen.scrollBarAt(addr)
	if bar == nil || k.state.inputInhibited != inhibitNone {
		return
	}
	bar.mdt = true
	bar.increment = max(0, increment)
	// The cursor goes onto the bar when the host asked for it, unless the selection cursor is
	// already in the list the bar belongs to (the host then knows which list to scroll).
	inOwner := false
	if bar.owner >= 0 {
		if hit, ok := k.screen.selectionAt(k.screen.cursor); ok && hit.sel.addr == bar.owner {
			inOwner = true
		}
	}
	if bar.moveCursor && !inOwner {
		if bar.horizontal {
			k.screen.cursor = bar.addr + 1
		} else {
			k.screen.cursor = bar.addr + k.screen.cols
		}
	}
	var aid byte
	switch {
	case bar.horizontal && forward:
		aid = AIDRollRight
	case bar.horizontal:
		aid = AIDRollLeft
	case forward:
		aid = AIDRollUp
	default:
		aid = AIDRollDown
	}
	k.sendAid(aid)
}

// ---- selection fields ----------------------------------------------------------

// activeSelection is the selection field whose choice the cursor is on, with the choice index
// the selection cursor stands on.
func (k *keyboard) activeSelection() (*guiSelection, int, bool) {
	hit, ok := k.screen.selectionAt(k.screen.cursor)
	if !ok {
		return nil, 0, false
	}
	if hit.sel.cursor < 0 {
		hit.sel.cursor = hit.choice
	}
	return hit.sel, hit.sel.cursor, true
}

// enterSelection puts the selection cursor on a choice: the text cursor goes to its first text
// cell.
func (k *keyboard) enterSelection(sel *guiSelection, idx int) {
	if idx < 0 || idx >= len(sel.choices) {
		return
	}
	c := sel.choices[idx]
	sel.cursor = idx
	k.screen.cursor = k.screen.addr(c.row, c.textCol)
	refreshSelection(sel, k.screen)
}

// leaveSelection clears the selection cursor of the field the cursor is leaving, if any.
func (k *keyboard) leaveSelection() {
	for _, sel := range k.screen.selections {
		if sel.cursor >= 0 {
			sel.cursor = -1
			refreshSelection(sel, k.screen)
		}
	}
}

// applyChoice selects (or toggles, in a multiple choice field) the choice, refreshes the field
// and runs auto-enter: the choice's own AID, or Enter, goes to the host at once.
func (k *keyboard) applyChoice(sel *guiSelection, idx int, toggle bool) {
	if idx < 0 || idx >= len(sel.choices) {
		return
	}
	c := sel.choices[idx]
	if c.empty {
		return
	}
	if c.state == choiceUnavailable {
		k.error("0004")
		return
	}
	deselected := false
	if toggle && c.state == choiceSelected {
		// Space on an already selected choice deselects it, in a single choice field too.
		deselectChoice(sel, idx)
		deselected = true
	} else {
		selectChoice(sel, idx)
	}
	refreshSelection(sel, k.screen)
	numeric := numericIndicators(sel)
	var autoEnter bool
	if sel.autoEnter == 1 || sel.autoEnter == 3 {
		autoEnter = !deselected && !(sel.autoEnter == 3 && numeric)
	} else {
		autoEnter = sel.autoEnter == 2
	}
	if autoEnter && !(numeric && sel.indicators == indNumeric2) {
		aid := byte(AIDEnter)
		if !deselected && c.aid >= 0 && sel.autoSelect {
			aid = byte(c.aid)
		}
		k.sendAid(aid)
	}
}

// clickChoice is a pointer click on a choice: the selection cursor moves there and the choice
// is selected (as Space does).
func (k *keyboard) clickChoice(sel *guiSelection, idx int) {
	if k.state.inputInhibited != inhibitNone || idx < 0 || idx >= len(sel.choices) || sel.choices[idx].noCursor {
		return
	}
	k.leaveSelection()
	k.enterSelection(sel, idx)
	k.applyChoice(sel, idx, !isSingleChoice(sel.kind))
}

// selectionKey handles the keys that mean something inside a selection field; true when
// handled.
func (k *keyboard) selectionKey(action Action) bool {
	sel, choice, ok := k.activeSelection()
	if !ok {
		return false
	}
	s := k.screen
	goTo := func(idx int) bool {
		if idx < 0 {
			return false
		}
		k.enterSelection(sel, idx)
		return true
	}
	c := sel.choices[choice]
	first := sel.choices[0]
	switch action {
	case ActionLeft, ActionFastLeft:
		if c.left {
			k.sendAid(AIDRollLeft)
			return true
		}
		if goTo(stepChoice(sel, choice, -1)) {
			return true
		}
		if sel.keepCursor {
			return true
		}
		k.leaveSelection()
		s.cursor = s.addr(c.row, c.col)
		return false
	case ActionRight, ActionFastRight:
		if c.right {
			k.sendAid(AIDRollRight)
			return true
		}
		if goTo(stepChoice(sel, choice, 1)) {
			return true
		}
		if sel.keepCursor {
			return true
		}
		k.leaveSelection()
		s.cursor = s.addr(c.row, c.textCol+c.textLen)
		return false
	case ActionUp, ActionFastUp:
		if c.top {
			k.sendAid(AIDRollDown)
			return true
		}
		if goTo(stepRow(sel, choice, -1)) {
			return true
		}
		if sel.keepCursor {
			return true
		}
		k.leaveSelection()
		return false
	case ActionDown, ActionFastDown:
		if c.last {
			k.sendAid(AIDRollUp)
			return true
		}
		if goTo(stepRow(sel, choice, 1)) {
			return true
		}
		if sel.keepCursor {
			return true
		}
		k.leaveSelection()
		return false
	case ActionTab, ActionFieldExit, ActionFieldPlus, ActionFieldMinus:
		if sel.charAdvance && action == ActionTab && goTo(stepChoice(sel, choice, 1)) {
			return true
		}
		k.moveToField(k.nextField(s.addr(first.row, first.col)))
		return true
	case ActionBacktab:
		if sel.charAdvance && goTo(stepChoice(sel, choice, -1)) {
			return true
		}
		k.moveToField(k.prevField(s.addr(first.row, first.col)), true)
		return true
	case ActionDelete:
		if deselectChoice(sel, choice) {
			refreshSelection(sel, s)
			if sel.autoEnter == 2 {
				k.sendAid(AIDEnter)
			}
		}
		return true
	case ActionEnter:
		if sel.autoSelect && c.state != choiceSelected && c.state != choiceUnavailable {
			selectChoice(sel, choice)
			refreshSelection(sel, s)
		}
		return false // the normal Enter follows
	case ActionInsert, ActionBeginningOfField, ActionEndOfField, ActionEraseEOF, ActionEraseField,
		ActionBackspace, ActionDeleteWord, ActionDup, ActionFieldMark:
		return true
	}
	return false
}

// selectionType handles typed characters inside a selection field: Space and / select, letters
// match mnemonics, digits numeric choices; true when handled.
func (k *keyboard) selectionType(ch rune) bool {
	sel, choice, ok := k.activeSelection()
	if !ok {
		return false
	}
	if ch == ' ' {
		k.applyChoice(sel, choice, true)
		return true
	}
	if ch == '/' {
		k.applyChoice(sel, choice, false)
		return true
	}
	if numericIndicators(sel) {
		idx := -1
		for i, c := range sel.choices {
			if !c.noCursor && c.digits != "" && strings.TrimSpace(c.digits) == string(ch) {
				idx = i
				break
			}
		}
		if idx >= 0 {
			k.enterSelection(sel, idx)
			k.applyChoice(sel, idx, false)
		} else {
			k.error("0004")
		}
		return true
	}
	if idx := mnemonicChoice(sel, ch); idx >= 0 {
		k.enterSelection(sel, idx)
		k.applyChoice(sel, idx, false)
		return true
	}
	k.error("0004")
	return true
}

// ---- programmable mouse buttons --------------------------------------------------

// mouseEvent is a pointer event the host programmed (Programmable Mouse Buttons): event is the
// 5250 event code (1 = left pressed ... 0x12 = shifted middle double click) at a cell
// (0-based). It returns true when the event was taken (an AID went out or is pending), so the
// caller does not also treat it as an ordinary click. A single event while the keyboard is
// locked is kept when the definition says so and sent at the next unlock.
func (k *keyboard) mouseEvent(event, row, col int) bool {
	s := k.screen
	st := k.state
	if pending := st.pendingMouse; pending != nil {
		if pending.def.second != event {
			return true // still waiting for the trailing edge
		}
		st.pendingMouse = nil
		if st.inputInhibited != inhibitNone {
			return true
		}
		if pending.def.moveCursor {
			s.cursor = s.addr(row, col)
		}
		// Two-event inbound: cursor, X'80', where the first event was, then the host's AID and
		// (as for that AID) the field data.
		kind := readMDT
		switch st.pendingRead {
		case readInput:
			kind = readInput
		case readMDTAlt:
			kind = readMDTAlt
		}
		data := k.proc.readResponse(kind, pending.def.aid)
		out := make([]byte, 0, len(data)+3)
		out = append(out, data[0], data[1], aidTwoEvent, byte(pending.row+1), byte(pending.col+1))
		out = append(out, data[2:]...)
		// The three bytes inserted before the AID shift the non-display ranges.
		for i := range k.proc.secretRanges {
			k.proc.secretRanges[i][0] += 3
			k.proc.secretRanges[i][1] += 3
		}
		st.pendingRead = readNone
		st.inputInhibited = inhibitSystem
		k.send(OpPutGet, 0, out)
		return true
	}
	var def *mouseButtonDef
	for i := range st.mouseButtons {
		if st.mouseButtons[i].first == event {
			def = &st.mouseButtons[i]
			break
		}
	}
	if def == nil {
		return false
	}
	if def.twoEvent {
		if st.inputInhibited != inhibitNone {
			return false
		}
		st.pendingMouse = &pendingMouse{def: *def, row: row, col: col}
		return true
	}
	if st.inputInhibited != inhibitNone {
		if def.queue {
			st.queuedMouse = &pendingMouse{def: *def, row: row, col: col}
		}
		return true
	}
	if def.moveCursor {
		s.cursor = s.addr(row, col)
	}
	k.sendAid(def.aid)
	return true
}

// pressAid sends a host-defined AID (pull-down cancel, programmed buttons) with the usual read
// response.
func (k *keyboard) pressAid(aid byte) {
	if k.state.inputInhibited != inhibitNone {
		return
	}
	k.sendAid(aid)
}

// flushQueuedMouse sends a single mouse event kept while the keyboard was locked (called on
// unlock).
func (k *keyboard) flushQueuedMouse() {
	q := k.state.queuedMouse
	if q == nil || k.state.inputInhibited != inhibitNone {
		return
	}
	k.state.queuedMouse = nil
	if q.def.moveCursor {
		k.screen.cursor = k.screen.addr(q.row, q.col)
	}
	k.sendAid(q.def.aid)
}
