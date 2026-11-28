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
