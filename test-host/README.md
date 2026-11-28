# Test programs for a host

Small IBM i programs to try terminal features against. They hold no data and need nothing
but a library of your own, for example on PUB400.COM.

## SCANTEST: barcode scan test

One entry field and a list. Every code that arrives with Enter goes to the top of the list
with its kind (EAN-8, UPC-A, EAN-13, GTIN-14 by length), the result of the GS1 check digit
test and the time. The cursor is back in the entry field after each scan, so a scanner that
types the code and presses Enter fills the list scan after scan.

| Member | Source file | Type |
|---|---|---|
| `QDDSSRC/SCANDSPF.dspf` | QDDSSRC | DSPF |
| `QRPGLESRC/SCANTEST.rpgle` | QRPGLESRC | RPGLE |

Put the two members into your library (Code for IBM i: upload; or type them in SEU), then,
with your library in place of `MYLIB`:

```
CRTDSPF FILE(MYLIB/SCANDSPF) SRCFILE(MYLIB/QDDSSRC) SRCMBR(SCANDSPF) RSTDSP(*YES)
CRTBNDRPG PGM(MYLIB/SCANTEST) SRCFILE(MYLIB/QRPGLESRC) SRCMBR(SCANTEST)
ADDLIBLE MYLIB
CALL SCANTEST
```

Compile the display file first: the program is built against it.

Keys: Enter = take the code, F5 = clear the list, F3 = exit.

Codes to try by hand:

| Code | Expect |
|---|---|
| `036000291452` | UPC-A, check digit OK |
| `4006381333931` | EAN-13, check digit OK |
| `73513537` | EAN-8, check digit OK |
| `036000291453` | UPC-A, WRONG (2) |
| `ABC-123` | Text, not checked |

## GUISEL and GUIMENU: the enhanced interface

Two programs whose screens use the enhanced 5250 interface. A terminal that asks for it
(in the app: Enhanced interface in the connection) gets windows, selection fields and
scroll bars as such; any other terminal gets the same screens drawn with characters.

| Member | Source file | Type | Shows |
|---|---|---|---|
| `QDDSSRC/GUISELFM.dspf` | QDDSSRC | DSPF | radio buttons, check boxes, push buttons, a selection list with a scroll bar, a window |
| `QRPGLESRC/GUISEL.rpgle` | QRPGLESRC | RPGLE | its program |
| `QDDSSRC/GUIMENUFM.dspf` | QDDSSRC | DSPF | a menu bar with three pull-downs |
| `QRPGLESRC/GUIMENU.rpgle` | QRPGLESRC | RPGLE | its program |

```
CRTDSPF FILE(MYLIB/GUISELFM) SRCFILE(MYLIB/QDDSSRC) SRCMBR(GUISELFM) RSTDSP(*YES)
CRTBNDRPG PGM(MYLIB/GUISEL) SRCFILE(MYLIB/QRPGLESRC) SRCMBR(GUISEL)
CRTDSPF FILE(MYLIB/GUIMENUFM) SRCFILE(MYLIB/QDDSSRC) SRCMBR(GUIMENUFM) RSTDSP(*YES)
CRTBNDRPG PGM(MYLIB/GUIMENU) SRCFILE(MYLIB/QRPGLESRC) SRCMBR(GUIMENU)
CALL GUISEL
CALL GUIMENU
```

GUISEL: pick a size, tick options, pick a list item, Enter: the lower rows show what came
back. F6 (the key or its push button) asks in a window; F12 clears; F3 ends.

GUIMENU: pick File, Edit or Help on the menu bar and a choice in its pull-down; the body
shows the numbers that came back. File > Exit or F3 ends.
