     H DFTACTGRP(*NO) ACTGRP(*NEW)
      *****************************************************************
      * GUIMENU - drives GUIMENUFM (a menu bar and pull-downs).
      * Shows what the menu bar and the pull-down returned; File > Exit
      * or F3 ends.
      *****************************************************************
     FGUIMENUFM CF   E             WORKSTN
     D done            s               n
      /free
       dow not done;
         write BODY;
         // The system needs the CHCCTL values of the Edit pull-down
         // before the menu bar is shown (IBM: write the record first).
         write PULLEDIT;
         exfmt MENUBAR;
         if *in03;
           done = *on;
         else;
           SHOWED = *blanks;
           SHOWMB = MBCHC;
           SHOWPD = PDCHC;
           // Push button keys come back as response indicators.
           if *in04;
             SHOWED = 'F4 ';
           elseif *in05;
             SHOWED = 'F5 ';
           endif;
           // File (1) > Exit (4) ends as well.
           if MBCHC = 1 and PDCHC = 4;
             done = *on;
           endif;
           // PDCHC = -1: the pull-down is not a lone single-choice field,
           // read its record to get what the user did.
           if MBCHC = 2 and PDCHC = -1;
             read PULLEDIT;
             SHOWED = %char(ECTL1) + %char(ECTL2) + %char(ECTL3);
           endif;
           if MBCHC = 3 and PDCHC = -1;
             read PULLHELP;
             SHOWPD = HELPBTN;
           endif;
         endif;
       enddo;
       *inlr = *on;
      /end-free
