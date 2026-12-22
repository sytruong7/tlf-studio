/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_ODSCLOSE.SAS
 * DESCRIPTION:       Close out of the ODS destinations
 * DATA SETS USED:    None
 * Parameter: ODSTYPE - ODS Report output file type  (i.e. RTF)
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

*** Define additional macro to remove extra page break creating blank page ***;
%macro rem_blkpg(source=xxx);
   *** Read the RTF file into a temporary dataset ***;
   data temp ;
      length line $1800;
      infile &source length=lg lrecl=1800 end=eof;
      input @1 line $varying1800. lg;
   run;

   *** Identify and remove the page break RTF code ***;
   data _null_;
      set temp ;
      if (index(line,"\page\par") > 0) then
          line = tranwrd(line,"{\page\par}",' ');
      if (index(line,"{\par}\trowd\trkeep\trqc") > 0) then
          line = tranwrd(line,"{\par}",' ');
      file  &source;
      put line ;
   run;
%mend rem_blkpg;


%macro M_ODSCLOSE (ODSTYPE=rtf);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: ODSTYPE PROCESSED - &ODSTYPE.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_ODSCLOSE] is currently running macro %m_odsclose version 1.0.';
      put " ";
   run;

   *** Initialize er ror checking condition ***;
   %let _err=no;
   
   data _null_;
      if "&ODSTYPE" = "" then do;
         call symputx('ODSTYPE',"rtf");
         put "NOTE: [M_ODSCLOSE] is missing parameter ODSTYPE. "
             "However, the default was set to: RTF.";
         put " ";
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify invalid values ***;
   data _null_;
      odstype=upcase(strip("&ODSTYPE"));
      if odstype ne '' and odstype not in("RTF","PDF") then do;
         put " ";
         put "ER" "ROR: [M_ODSCLOSE] contain invalid value '&ODSTYPE' for ODSTYPE parameter. "
             "This specifies the ODS Report output file type (i.e. RTF).";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Close the ODS Destination ***;
   ods &odstype. close;

   *** Remove extra page breaks creating blank page at the bottom ***;
   %rem_blkpg(source=_fixrtf );


   *** Mark the end of parameter checking ***;
   %endcheck:

%mend M_ODSCLOSE;
