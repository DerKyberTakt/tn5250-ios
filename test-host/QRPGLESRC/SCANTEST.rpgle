**free
// SCANTEST - barcode scan test for a 5250 terminal with a scanner.
//
// One entry field and a list. Every code that arrives with Enter goes to the
// top of the list with its kind (by length), the result of the GS1 check
// digit test and the time. A scanner (or the terminal's camera scan) that
// types the code and presses Enter fills the list one scan after the other;
// the cursor is back in the entry field each time.
//
// Compile:  CRTBNDRPG PGM(lib/SCANTEST) SRCFILE(lib/QRPGLESRC) SRCMBR(SCANTEST)
// Run:      CALL lib/SCANTEST          F3 = exit, F5 = clear the list
//
// Display file: SCANDSPF (QDDSSRC).

ctl-opt dftactgrp(*no) actgrp(*new) option(*srcstmt : *nodebugio);

dcl-f SCANDSPF workstn sfile(SFLREC : rrn) indds(keys);

dcl-ds keys len(99);
  exitKey   ind pos(3);
  clearKey  ind pos(5);
  sflDsp    ind pos(31);
  sflDspCtl ind pos(32);
  sflClr    ind pos(33);
  sflEnd    ind pos(34);
end-ds;

dcl-c MAXSCANS 100;

dcl-ds scan_t qualified template;
  code  char(30);
  kind  char(10);
  check char(12);
  time  char(8);
end-ds;

dcl-ds scans likeds(scan_t) dim(MAXSCANS);
dcl-s shown int(10) inz(0);    // entries in the list (at most MAXSCANS)
dcl-s total int(10) inz(0);    // scans since the start or the last F5
dcl-s rrn   packed(4 : 0) inz(0);

RESULT = 'Waiting for the first scan';
COUNT = 0;
loadList();
write FOOTER;

dow not exitKey;
  exfmt SFLCTL;
  if exitKey;
    leave;
  endif;
  if clearKey;
    shown = 0;
    total = 0;
    COUNT = 0;
    CODE = *blanks;
    RESULT = 'List cleared';
    loadList();
    iter;
  endif;
  if CODE <> *blanks;
    addScan(%trim(CODE));
    CODE = *blanks;
    loadList();
  endif;
enddo;

*inlr = *on;
return;

// addScan puts a code on top of the list.
dcl-proc addScan;
  dcl-pi *n;
    code varchar(30) const;
  end-pi;
  dcl-s i int(10);
  dcl-ds entry likeds(scan_t);

  entry.code = code;
  entry.kind = kindOf(code);
  entry.check = checkOf(code);
  entry.time = %char(%time() : *hms);

  if shown < MAXSCANS;
    shown += 1;
  endif;
  for i = shown downto 2;
    scans(i) = scans(i - 1);
  endfor;
  scans(1) = entry;

  total += 1;
  COUNT = total;
  RESULT = code + '  ' + %trim(entry.kind) + '  ' + %trim(entry.check);
end-proc;

// loadList writes the list into the subfile, newest scan first.
dcl-proc loadList;
  dcl-s i int(10);

  sflClr = *on;
  sflDsp = *off;
  sflDspCtl = *off;
  write SFLCTL;
  sflClr = *off;

  for i = 1 to shown;
    rrn = i;
    SSEQ = total - i + 1;
    SCODE = scans(i).code;
    STYPE = scans(i).kind;
    SCHECK = scans(i).check;
    STIME = scans(i).time;
    write SFLREC;
  endfor;

  sflDsp = (shown > 0);
  sflDspCtl = *on;
  sflEnd = *on;
end-proc;

// allDigits says whether a code holds digits only.
dcl-proc allDigits;
  dcl-pi *n ind;
    code varchar(30) const;
  end-pi;
  return %len(code) > 0 and %check('0123456789' : code) = 0;
end-proc;

// kindOf names the kind of code by its length: the GS1 item numbers are
// all digits.
dcl-proc kindOf;
  dcl-pi *n char(10);
    code varchar(30) const;
  end-pi;

  if not allDigits(code);
    return 'Text';
  endif;
  select;
    when %len(code) = 8;
      return 'EAN-8';
    when %len(code) = 12;
      return 'UPC-A';
    when %len(code) = 13;
      return 'EAN-13';
    when %len(code) = 14;
      return 'GTIN-14';
    other;
      return 'Number';
  endsl;
end-proc;

// checkOf tests the GS1 check digit (the last digit) of an 8, 12, 13 or 14
// digit code: from the right, the digits before it weigh 3, 1, 3, 1 ...;
// the sum plus the check digit is a multiple of 10.
dcl-proc checkOf;
  dcl-pi *n char(12);
    code varchar(30) const;
  end-pi;
  dcl-s i int(10);
  dcl-s sum int(10) inz(0);
  dcl-s weight int(10) inz(3);
  dcl-s length int(10);
  dcl-s expected int(10);

  length = %len(code);
  if not allDigits(code)
     or (length <> 8 and length <> 12 and length <> 13 and length <> 14);
    return 'not checked';
  endif;

  for i = length - 1 downto 1;
    sum += %int(%subst(code : i : 1)) * weight;
    weight = 4 - weight;
  endfor;
  expected = %rem(10 - %rem(sum : 10) : 10);

  if expected = %int(%subst(code : length : 1));
    return 'OK';
  endif;
  return 'WRONG (' + %char(expected) + ')';
end-proc;
