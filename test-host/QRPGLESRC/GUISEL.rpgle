     H DFTACTGRP(*NO) ACTGRP(*NEW)
      *****************************************************************
      * GUISEL - drives GUISELFM (radio buttons, check boxes, push
      * buttons, a selection list with a scroll bar, a window).
      * Loads 30 list items (SFLSIZ 30 / SFLPAG 6, so the system scrolls
      * the list and positions the scroll bar) and shows what came back
      * on Enter, F6 or a push button. F6 asks in a window. F3 ends.
      *****************************************************************
     FGUISELFM  CF   E             WORKSTN SFILE(LISTSFL:rrn)
     D rrn             s              4  0
     D i               s             10i 0
     D done            s               n
     D f6              s               n
     D f12             s               n
      /free
       // Fill the selection list once.
       *in31 = *off;
       write LISTCTL;
       for i = 1 to 30;
         rrn = i;
         LSTCTL = 0;
         LSTTXT = 'List item ' + %char(i);
         write LISTSFL;
       endfor;
       *in31 = *on;
       *in32 = *on;
       LSTRRN = 1;
       dow not done;
         exfmt LISTCTL;
         // Keep the keys now: reading the list records below resets
         // the response indicators of the file.
         f6 = *in06;
         f12 = *in12;
         if *in03;
           done = *on;
         else;
           // The chosen list record: the one whose control field is 1.
           SHOWLST = 0;
           for i = 1 to 30;
             chain i LISTSFL;
             if %found and LSTCTL = 1;
               SHOWLST = i;
               leave;
             endif;
           endfor;
           // Keep the page the user was on (the system pages the list).
           if SHOWLST > 0;
             LSTRRN = SHOWLST;
           endif;
           SHOWSIZ = SIZECHC;
           SHOWOPT = %char(OCTL1) + %char(OCTL2) + %char(OCTL3);
           // F6 (the key or its push button): ask in a window.
           SHOWCNF = *blanks;
           if f6;
             CNFBTN = 0;
             exfmt CONFIRM;
             SHOWCNF = 'Accepted';
             if *in12 or CNFBTN = 2;
               SHOWCNF = 'Cancelled';
             endif;
             BTNCHC = 0;
           endif;
           if BTNCHC = 2 or f12;
             SIZECHC = 0;
             OCTL1 = 0;
             OCTL2 = 0;
             OCTL3 = 0;
           endif;
         endif;
       enddo;
       *inlr = *on;
      /end-free
