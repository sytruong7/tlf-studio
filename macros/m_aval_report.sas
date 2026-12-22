/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_AVAL_REPORT.SAS
 * DESCRIPTION:       Generate ODS report according to pre-defined style and attributes 
 * DATA SETS USED:    &INDSN
 * Parameter: INDSN (req) - input SAS dataset name (i.e. AVAL_SUM1, AVAL_COUNT1)
 *            BIGNDSN - Input SAS dataset containing Big N denominator (i.e. AVAL_BIGN1)
 *                          Table treatment headers are read from AVAL_BIGN_LABEL in this dataset,
 *                          including the formatted treatment name, separator and (N=xx) text.
 *            COL2VAR - Optional user selected column variable for the report.                      
 *            BREAKVAR - Variable for breaking page (i.e. AVAL_LABEL)                               
 *            BREAKOPT - Option to define compute break before variable (i.e. Y)                    
 *            INDENTOPT - Left indentation option for column in report (i.e. Y)                     
 *            GROUPLABEL - Report label for grouping variable (i.e. Characteristic (unit)^nCategory)
 *            CELLWIDTH - Default cell width for reporting (i.e. 2.5in)                             
 *            TRTWIDTH - Treatment cell width for reporting (i.e. 1in, 1in 1.2in .9in 1.5in)                              
 *            SPANHEADOPT - Spanning header in report option. Valid values:
 *                   Y or N (YES/NO also accepted) - Original behavior: Y wraps all treatment columns in one
 *                          spanning header defined by &_DEFAULT_SPAN_HEAD (or a user defined span expression).
 *                   Explicit pipe-separated groups - List EVERY displayed column in each span,
 *                          separated by spaces; separate spanning headers with a vertical pipe.
 *                          Example: SPANHEADOPT=COL2 COL3 COL4 | COL5 COL7 COL8
 *                          The example creates two spans: (COL2,COL3,COL4) and (COL5,COL7,COL8).
 *                          COLn tokens must be written out individually; ranges (COL2-4) are invalid.
 *                          Column references are case-insensitive and cannot repeat between groups.
 *                          A single group can omit the pipe. Empty groups are invalid.
 *                          Column numbers refer to the ORIGINAL displayed column order:
 *                            Table:   COL1=AVAL_NAMEC, followed by COL2VAR, then treatment columns in
 *                                     the order of _REPORT_TRTVARS. COL1 cannot be spanned.
 *                            Listing: COLn is the nth variable in COL2VAR (NOPRINT variables are counted).
 *                          Within each span, the column list order is significant. For example,
 *                          COL2 COL4 COL3 | COL7 COL5 COL6 displays those groups in that exact order.
 *                          Each displayed column is emitted once, whether or not span members are sequential.
 *                          PROC REPORT requires members of a span to be adjacent. If nonadjacent COLn
 *                          values are listed, the macro moves them together in their declared order.
 *                          Any intervening unspanned columns move after the group, and a NOTE is logged.
 *                          The label of the kth span is taken from macro variable _DEFAULT_SPAN_HEADk
 *                          (i.e. %let _DEFAULT_SPAN_HEAD1=Arm A; %let _DEFAULT_SPAN_HEAD2=Arm B;).
 *                          If a label does not contain an RTF border code (\brdr), the underline prefix
 *                          ^R'\li70\ri350\brdrb\brdrs\brdrw4 ' is added. Override the prefix with a global
 *                          macro variable _SPAN_UNDERLINE. Labels must not contain double quotes.
 *                          SPANHEADBIGNOPT does not apply to multiple spanning headers.
 *                          Unspanned headings are placed in the same TOP row as span labels;
 *                          their lower-level column labels are blanked automatically.
 *            SPANHEADBIGNOPT - BIGN to be displayed in Spanning header in report option (i.e. Y)                               
 *            BYVAR - Optional first sort by variable used in summary 
 *            REPTYPE - Report type (i.e. Table, Listing) (Default=Table) 
 *            PAGE_SPLIT_TRT_COL - Optional treatment column number to split page (i.e. 5) 
 *            LIST_IDVAR - Optional ID variable to retain and variables to the left of it on all pages for listing. Specify only one variable.
 *                   (i.e. LIST_IDVAR=VAR5)
 *            LIST_PGBRK_VAR - Optional split variable(s) placing it onto next page for listing. Specify multiple variables separated by space.
 *                   (i.e. LIST_PGBRK_VAR=VAR5) or (i.e. LIST_PGBRK_VAR=VAR5 VAR10) 
 *            LIST_NOPRINT_VAR - Optional no print variable(s) for listing. Specify multiple variables separated by space.
 *                   (i.e. LIST_NOPRINT_VAR=VAR2) or (i.e. LIST_NOPRINT_VAR=VAR2 VAR4) 
 *            PGBRK_YN - Optional - Y/N for using standard PAGENO for creating a Page Break. Default is Y.
 *            LIST_GRPVAR - Optional list of variables for all COL2VAR variables up to LIST_IDVAR used for listings.
 *            FOOT_IN_BODY - Option to add custom footnotes within the report's first page body. (i.e. Y or N, default=N)
 *            COL_HEAD_JUST - Option to adjust Justify of the treatmnet column labels in the tables and all column headers in the listings
 *                               Default value is left. Other justify values include right, left, center (i.e. COL_HEAD_JUST=left)
 *                               Treatment headings inside Y or MULTI spans are always centered.
 *            COL_JUST - Option to adjust Justify of the treatmnet column values (data) in the tables and all columns data in the listings
 *                               Default value is left. Other justify values include right, left, center (i.e. COL_JUST=left)
 *            HANGINDENT - Hanging indentation for the first column: Indent wrapped text by a specified pixel value, approximating one 
 *                            character per 100 pixels withno indentiation by default. (i.e., 100, 200)
 *            PAIRALIGN - Option to decimal-align paired statistics (Q1, Q3 and Min, Max) in table treatment columns.
 *                           Y or YES (default) pads values with nonbreaking spaces so decimals and commas line up.
 *                           N or NO applies no padding and displays the paired values in their raw positions.
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
 *************************************************************************/

%macro M_AVAL_REPORT (INDSN=, BIGNDSN=, COL2VAR=, BREAKVAR=, BREAKOPT=, INDENTOPT=, 
       GROUPLABEL=, CELLWIDTH=, TRTWIDTH=, SPANHEADOPT=, BYVAR=, LIST_IDVAR=, LIST_PGBRK_VAR=, LIST_NOPRINT_VAR=, 
       REPTYPE=Table, SPANHEADBIGNOPT=, PAGE_SPLIT_TRT_COL=, PGBRK_YN=Y, LIST_GRPVAR=, FOOT_IN_BODY=N,COL_JUST=Left,
       COL_HEAD_JUST=left, HANGINDENT=, DEBUG=N, PAIRALIGN=Y);

   /* Local variables for spanning headers, denominator fallback,
      and row-specific paired-statistic formatting. */
   %local _span_top_vars _bign_nobs _pair_vars _pair_n
          _pair_widths;

   /* Initialize the promoted-header variable for every call because
      combined macro conditions may evaluate it outside MULTI mode. */
   %let _span_top_vars=;
   %let _bign_nobs=-1;
   %let _pair_vars=;

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN PROCESSED - &INDSN.";
      PUT "ALERT:I: BIGNDSN PROCESSED - &BIGNDSN.";
      PUT "ALERT:I: COL2VAR PROCESSED - &COL2VAR.";
      PUT "ALERT:I: BREAKVAR PROCESSED - &BREAKVAR.";
      PUT "ALERT:I: BREAKOPT PROCESSED - &BREAKOPT.";
      PUT "ALERT:I: INDENTOPT PROCESSED - &INDENTOPT.";
      PUT "ALERT:I: GROUPLABEL PROCESSED - &GROUPLABEL.";
      PUT "ALERT:I: CELLWIDTH PROCESSED - &CELLWIDTH.";
      PUT "ALERT:I: TRTWIDTH PROCESSED - &TRTWIDTH.";
      PUT "ALERT:I: SPANHEADOPT PROCESSED - &SPANHEADOPT.";
      PUT "ALERT:I: BYVAR PROCESSED - &BYVAR.";
      PUT "ALERT:I: LIST_IDVAR PROCESSED - &LIST_IDVAR.";
      PUT "ALERT:I: LIST_PGBRK_VAR PROCESSED - &LIST_PGBRK_VAR.";
      PUT "ALERT:I: LIST_NOPRINT_VAR PROCESSED - &LIST_NOPRINT_VAR.";
      PUT "ALERT:I: REPTYPE PROCESSED - &REPTYPE.";
      PUT "ALERT:I: SPANHEADBIGNOPT PROCESSED - &SPANHEADBIGNOPT.";
      PUT "ALERT:I: PGBRK_YN PROCESSED - &PGBRK_YN.";
      PUT "ALERT:I: LIST_GRPVAR PROCESSED - &LIST_GRPVAR.";
      PUT "ALERT:I: FOOT_IN_BODY PROCESSED - &FOOT_IN_BODY.";
      PUT "ALERT:I: HANGINDENT PROCESSED - &HANGINDENT.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: PAIRALIGN PROCESSED - &PAIRALIGN.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_AVAL_REPORT] is currently running macro %m_aval_report version 1.6.';
      put " ";
   run;

   *** Capture datasets in the work library at the beginning of the macro ***;
   %let _work_datasets=;
   data _null_;
      retain datasets;
      set sashelp.vstable;
      length datasets $3000;
      where upcase(libname) = 'WORK';
      datasets = upcase(trim(datasets)) || " " || upcase(trim(memname));
      call symputx('_work_datasets',datasets);
   run;

   *** Hold onto original dataset ***;
   data &INDSN._ori;
      set &INDSN.;
   run;

   *** Define standard defaults if not defined ***;   
   data _null_;
      if %SYMEXIST(_default_box) = 0 then call symputx('_default_box'," ");
      if %SYMEXIST(_default_twips) = 0 then call symputx('_default_twips',"560");
      if %SYMEXIST(_DEFAULT_SPAN_HEAD) = 0 then do;
         *** Default to a blank spanning header ***;
         *** span_head = ' ("^R' || "'\brdrb\brdrs\brdrw4 'Randomized Withdrawal Period" || '" trt0 trt1 trt2  trt99) ';
         span_head = ' ';
         call symput('_DEFAULT_SPAN_HEAD',span_head);
      end;
   run;

   *** Initialize er ror checking condition ***;
   %let _err=no;

   *** Normalize PAIRALIGN: blank or YES becomes Y, NO becomes N ***;
   %let PAIRALIGN=%upcase(%superq(PAIRALIGN));
   %if %length(%superq(PAIRALIGN))=0 or %superq(PAIRALIGN)=YES %then %let PAIRALIGN=Y;
   %else %if %superq(PAIRALIGN)=NO %then %let PAIRALIGN=N;
   %if %superq(PAIRALIGN) ne Y and %superq(PAIRALIGN) ne N %then %do;
      %put %str(ER)ROR: [AVAL_REPORT] contains an invalid value '%superq(PAIRALIGN)' for PAIRALIGN parameter. Valid values include Y, YES, N or NO.;
      %let _err=yes;
   %end;
   
   *** Verify if report type is valid ***; 
   data _null_;
      length hangindent $20;
      hangindent = symget('hangindent');
      if compress(hangindent) ne '' and anyalpha(hangindent) then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] contains an invalid value '&hangindent' for HANGINDENT parameter. "
             "Valid values include number of pixels for identation such as 100 or 200.";
         put " ";
         call symput('_err','yes');
      end;
      length reptype $200;
      reptype=lowcase(strip(symget('reptype')));
      if reptype not in('table','listing') then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] contains an invalid value '&reptype' for REPTYPE parameter. "
             "Valid values include Table or Listing.";
         put " ";
         call symput('_err','yes');
      end;
      if "&PAGE_SPLIT_TRT_COL" ne "" and anyalpha("&PAGE_SPLIT_TRT_COL") then do;
         put "ER" "ROR: [M_AVAL_REPORT] contains an invalid value '&page_split_trt_col' for "
             "PAGE_SPLIT_TRT_COL parameter. Valid value is a number such as 5.";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   data _null_;
      if "&INDSN" = "" then do;
         if exist('ALLREPORT') then do;
            put " ";
            put "NOTE: [M_AVAL_REPORT] is missing required parameter INDSN. "
                "However, the ALLREPORT dataset exist so it will be used for INDSN."
                "This specifies the input SAS dataset name (i.e. AVAL_SUM1, AVAL_COUNT1).";

            put " ";
            call symputx('INDSN', 'ALLREPORT');
         end;
         else do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] is missing required parameter INDSN. "
                "This is the input SAS dataset name (i.e. AVAL_SUM1, AVAL_COUNT1).";
            put " ";
            call symput('_err','yes');
         end;
      end;

      %if %lowcase("&reptype")="table" %then %do;
      if "&BIGNDSN" = "" then do;
         *** Apply defaults if it exists ***;
         if exist('BIGN') or exist('AVAL_BIGN') or exist('AVAL_BIGN1') then do;
            length BIGN $20;
            if exist('BIGN') then BIGN = 'BIGN';
            if exist('AVAL_BIGN') then BIGN = 'AVAL_BIGN';
            if exist('AVAL_BIGN1') then BIGN = 'AVAL_BIGN1';
            put " ";
            put "NOTE: [M_AVAL_REPORT] is missing required parameter BIGNDSN. "
                "However, the " BIGN "dataset exist so it will be used for BIGNDSN."
                "This is the input SAS dataset containing Big N denominator (i.e. AVAL_BIGN1).";
            put " ";
            call symputx('BIGN', BIGN);
         end;
         else do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] is missing required parameter BIGNDSN. "
                "This is the input SAS dataset containing Big N denominator (i.e. AVAL_BIGN1).";
            put " ";
            call symput('_err','yes');
         end;
      end;
      %end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify invalid parameter COL2VAR ***;
   data _null_;
      length curvar curvar2 $100;
      INDSN = strip(symget('INDSN'));
      parens = index(INDSN,'(') ;
      if parens > 0 then INDSN = substr(INDSN,1,parens-1);
      dsid=open(INDSN, "i");

      *** Handle multiple COL2VAR variables ***;
      COL2VAR = strip("&COL2VAR");
      count=countw(COL2VAR,' ');
      do i = 1 to count;
         curvar= scan(COL2VAR,i,' ');
         curvar2= compress("'" || scan(COL2VAR,i,' ') || "'");
         varpos=varnum(dsid, curvar);

         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_report] contains an invalid variable " curvar2 "for parameter COL2VAR. "
                "This specifies the column variable for the report.";
            put " ";
            *** call symput('_err','yes');
         end;
      end;

      *** Handle multiple BREAKVAR variables ***;
      BREAKVAR = strip("&BREAKVAR");
      count=countw(BREAKVAR,' ');
      do i = 1 to count;
         curvar=scan(BREAKVAR,i,' ');
         curvar2=compress( "'" || scan(BREAKVAR,i,' ') || "'");
         varpos=varnum(dsid, curvar);
         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_report] contains an invalid variable " curvar2 "for parameter BREAKVAR. "
                "This specifies the variable for breaking page (i.e. AVAL_LABEL).";
            put " ";
            *** call symput('_err','yes');
         end;
      end;

      *** Handle multiple BYVAR variables ***;
      BYVAR = strip("&BYVAR");
      count=countw(BYVAR,' ');
      do i = 1 to count;
         curvar= scan(BYVAR,i,' ');
         curvar2= compress("'" || scan(BYVAR,i,' ') || "'");
         varpos=varnum(dsid, curvar);
         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_report] contains an invalid variable " curvar2 "for parameter BYVAR. "
                "This specifies the sort by variable used in summary.";
            put " ";
            call symput('_err','yes');
         end;
      end;

      rc=close(dsid);
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify missing varaibles with defaults ***;
   data _null_;
      if "&GROUPLABEL" = "" then do;
         *** Apply default macro variable if it exists ***;
         %if %symexist(_default_box) ne 0 %then %do;
            %if "&_default_box" ne "" %then %do;
            put "NOTE: [M_AVAL_REPORT] is missing required parameter GROUPLABEL. "
                "However, the macro variable _DEFAULT_BOX (&_default_box) exist so it will be used for GROUPLABEL."
                "This is the report label for grouping variable (i.e. Characteristic (unit)^nCategory).";
            put " ";
            call symputx('GROUPLABEL', "&_default_box");
            %end;
         %end;
         %else %do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] is missing required parameter GROUPLABEL. "
                "This is the report label for grouping variable (i.e. Characteristic (unit)^nCategory).";
            put " ";
            call symput('_err','yes');      
         %end;
      end;      
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check missing defvault values for BYVAR ***;
   %if "&BYVAR"="" %then %do;
      data _null_;
         %if %symexist(_DEFAULT_BYVARS) ne 0 %then %do;
            if compress("&_DEFAULT_BYVARS") ne "" then do;
               put " ";
               put "NOTE: [M_AVAL_REPORT] is missing parameter BYVAR. "
                   "However the macro variable _DEFAULT_BYVARS defined with value (&_DEFAULT_BYVARS) will be used."
                   "This is the report label for grouping variable (i.e. Characteristic (unit)^nCategory).";
               put " ";
               call symputx('BYVAR',"&_DEFAULT_BYVARS");
            end;
         %end;
      run;
   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   data _null_;
      %if %symexist(_DEFAULT_BYVARS) = 0 %then %do;
         put " ";
         put "NOTE: [M_AVAL_REPORT] is missing macro variable _DEFAULT_BYVARS. "
             "This will be set to blank since it is not defined. ";
         put " ";
         call symputx('_DEFAULT_BYVARS',' ');
      %end;        
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Set default width if not specified ***;
   data _null_;
      if "&cellwidth" = "" then do;
         put " ";
         put "NOTE: [M_AVAL_REPORT] does not have a value specified for parameter CELLWIDTH. "
             "Thus, the default value (1.2in) is set for CELLWIDTH. "
             "This specifies the cell width for reporting.";
         put " ";        
         call symputx('CELLWIDTH','2.5in');
      end;
      if "&TRTWIDTH" = "" then do;
         put " ";
         put "NOTE: [M_AVAL_REPORT] does not have a value specified for parameter TRTWIDTH. "
             "Thus, the default value (1in) is set for TRTWIDTH. "
             "This specifies the treatment cell width for reporting.";
         put " ";        
         call symputx('TRTWIDTH','1in');
      end;
   run;

   *** Verify invalid values ***;
   data _null_;
      if exist("&INDSN") = 0 then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] specified dataset '&INDSN' for parameter INDSN does not exist. "
             "This is the input SAS dataset name (i.e. AVAL_SUM1, AVAL_COUNT1).";
         put " ";
         call symput('_err','yes');      
      end;

      if lowcase("&reptype") = "table" then do;
         if exist("&BIGNDSN") = 0 then do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] specified dataset '&BIGNDSN' for parameter BIGNDSN does not exist. "
                "This is the input SAS dataset containing Big N denominator (i.e. AVAL_BIGN1).";
            put " ";
            call symput('_err','yes');      
         end;
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if first column from M_PGBRK has spliting to apply hanging indent ***;
   %if %lowcase("&reptype")="table" %then %do;
      data _null_;
         set &INDSN;
         if index(aval_namec,'^{raw \~}') then do;
            if compress("&HANGINDENT") = '' then 
            call symputx('HANGINDENT',"400");
         end;
      run;
   %end;

   *** Verify existince of variables COL2VAR and BREAKVAR ***;
   %if "&COL2VAR" ne "" or "&BREAKVAR" ne "" or "&BYVAR" ne "" %then %do;
      proc contents data = &indsn
         out = v_indsn noprint;
      run;
     
      %let v_col2var=no;
      %let v_breakvar=no;
      %let v_byvar=no;
      %let v_namec=char;

      data _null_;
         set v_indsn;
         %if "&COL2VAR" ne "" %then %do;
         if upcase(name) = upcase(strip("&COL2VAR")) 
         then call symputx('v_col2var','yes');
         %end;
         %if "&BREAKVAR" ne "" %then %do;
         if upcase(name) = upcase(strip("&BREAKVAR")) 
         then call symputx('v_breakvar','yes');
         %end;
         %if "&BYVAR" ne "" %then %do;
         *** Check a single variable ***;
         if compress("&BYVAR") = "&BYVAR" then do;
            if upcase(name) = upcase(strip("&BYVAR")) 
            then call symputx('v_byvar','yes');
         end;
         else do;
            *** Check multiple variables ***;
            if index(upcase(strip("&BYVAR")), upcase(strip(name))) then  
            call symputx('v_byvar','yes');           
            test = index(upcase(strip("&BYVAR")), upcase(strip(name)));
         end;
         %end;

         *** Handle case of numeric AVAL_NAMEC **;
         if upcase(strip(name)) = 'AVAL_NAMEC' and type = 1 then 
         call symputx('v_namec','num');
      run;

      *** Update AVAL_NAMEC to be character if numeric ***;
      %if "&v_namec" = "num" %then %do;
         data &indsn;
            set &indsn (rename=(AVAL_NAMEC=n_JM_AVAL_NAMEC));
            length AVAL_NAMEC $2000;
            AVAL_NAMEC = strip(put(n_JM_AVAL_NAMEC,best.));
            drop n_JM_AVAL_NAMEC;
         run;

      %end;

      data _null_;
         %if %lowcase("&reptype")="table" %then %do;
         if "&COL2VAR" ne "" and "&v_col2var" = "no" then do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] specified variable for parameter COL2VAR " "(&COL2VAR) does not exist. "
                "This is the optional user selected column variable for the report. ";
            put " ";
            call symput('_err','yes');      
         end;       
         %end; 
         if "&BREAKVAR" ne "" and "&v_BREAKVAR" = "no" then do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] specified variable for parameter BREAKVAR (&BREAKVAR) does not exist. "
                "This is the variable use for breaking page (i.e. GROUPLABEL).";
            put " ";
            call symput('_err','yes');      
         end;

         if "&BYVAR" ne "" and "&v_BYVAR" = "no" then do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] specified variable for parameter BYVAR (&BYVAR) does not exist. "
                "This is the first sort by variable used in summary.";
            put " ";
            call symput('_err','yes');      
         end;
      run;

   %end;


   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify invalid values parameters oprional Y/N ***;
   data _null_;
      if "&BREAKOPT" ne "" and strip(upcase("&BREAKOPT")) not in ("Y","N","YES","NO") then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] Contain an invalid value '&BREAKOPT' for parameter BREAKOPT. "
             "This is option to define compute break before variable (i.e. Y).";
         put " ";
         call symput('_err','yes');      
      end; 
      if "&INDENTOPT" ne "" and strip(upcase("&INDENTOPT")) not in ("Y","N","YES","NO") then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] Contain an invalid value '&INDENTOPT' for parameter INDENTOPT. "
             "This is option to Left indentation option for column in report (i.e. Y).";
         put " ";
         call symput('_err','yes');      
      end; 
   run;

   *** SPANHEADOPT: classify as Y / N / blank / MULTI and parse explicit COLn groups ***;
   *** Each MULTI group contains space-delimited COLn tokens, the pipe separates groups. ***;
   *** COLn always refers to the ORIGINAL displayed column position. ***;
   %let _span_mode=;
   %let _span_cnt=0;
   data _null_;
      length spanopt group positions seen $32767 tok digits numtext $100;
      spanopt = upcase(compbl(strip(symget('spanheadopt'))));

      if spanopt in ('Y','YES') then
         call symputx('_span_mode','Y');
      else if spanopt in ('N','NO') then
         call symputx('_span_mode','N');
      else if spanopt ne '' then do;
         call symputx('_span_mode','MULTI');
         seen = '';
         ngroups = countw(spanopt,'|','m');
         call symputx('_span_cnt',ngroups);

         do k = 1 to ngroups;
            group = strip(scan(spanopt,k,'|','m'));
            positions = '';
            if missing(group) then do;
               put ' ';
               put 'ER' 'ROR: [M_AVAL_REPORT] SPANHEADOPT has an empty pipe-separated span group ' k +(-1) '.';
               call symputx('_err','yes');
            end;
            else do j = 1 to countw(group,' ');
               tok = scan(group,j,' ');
               digits = '';
               valid = 1;
               if length(tok) < 4 or substr(tok,1,3) ne 'COL' then valid = 0;
               else digits = substr(tok,4);
               if missing(digits) then valid = 0;
               else if notdigit(strip(digits)) ne 0 then valid = 0;
               if valid then do;
                  n = input(digits,best.);
                  if n < 1 or missing(n) then valid = 0;
               end;
               if not valid then do;
                  put ' ';
                  put 'ER' 'ROR: [M_AVAL_REPORT] Invalid SPANHEADOPT token "' tok +(-1) '". '
                      'Spell out each column as COLn, for example COL2 COL3 COL4 | COL5 COL7 COL8. '
                      'Hyphenated ranges are no longer supported.';
                  call symputx('_err','yes');
               end;
               else do;
                  numtext = strip(put(n,best.));
                  if findw(seen,numtext,' ') > 0 then do;
                     put ' ';
                     put 'ER' 'ROR: [M_AVAL_REPORT] COL' numtext +(-1)
                         ' is repeated in SPANHEADOPT. A displayed column can belong to only one spanning group.';
                     call symputx('_err','yes');
                  end;
                  else do;
                     seen = catx(' ',seen,numtext);
                     positions = catx(' ',positions,numtext);
                  end;
               end;
            end;
            call symputx(cats('_span_cols',k),positions);
         end;
      end;
   run;

   %put NOTE: [AVAL_REPORT] SPANHEADOPT=&spanheadopt resolved to _SPAN_MODE=&_span_mode (spans=&_span_cnt).;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify valid numerical values ***;
   data _null_;
      *** Verify the parameter CELLWIDTH ***;
      CELLWIDTH = lowcase(strip("&CELLWIDTH"));
      CELLWIDTH = tranwrd(CELLWIDTH,'0','');
      CELLWIDTH = tranwrd(CELLWIDTH,'1','');
      CELLWIDTH = tranwrd(CELLWIDTH,'2','');
      CELLWIDTH = tranwrd(CELLWIDTH,'3','');
      CELLWIDTH = tranwrd(CELLWIDTH,'4','');
      CELLWIDTH = tranwrd(CELLWIDTH,'5','');
      CELLWIDTH = tranwrd(CELLWIDTH,'6','');
      CELLWIDTH = tranwrd(CELLWIDTH,'7','');
      CELLWIDTH = tranwrd(CELLWIDTH,'8','');
      CELLWIDTH = tranwrd(CELLWIDTH,'9','');
      CELLWIDTH = tranwrd(CELLWIDTH,'.','');
      CELLWIDTH = tranwrd(CELLWIDTH,'in','');
      if CELLWIDTH ne '' then do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] contain invalid characters '" CELLWIDTH +(-1) "' for CELLWIDTH parameter. "
             "This specifies the cell width for reporting (i.e. 1.2in).";
         put " ";
         call symput('_err','yes');
      end;

      if lowcase("&reptype") = "table" then do;
         *** Verify the parameter TRTWIDTH ***;
         TRTWIDTH = lowcase(strip("&TRTWIDTH"));
         TRTWIDTH = tranwrd(TRTWIDTH,'0','');
         TRTWIDTH = tranwrd(TRTWIDTH,'1','');
         TRTWIDTH = tranwrd(TRTWIDTH,'2','');
         TRTWIDTH = tranwrd(TRTWIDTH,'3','');
         TRTWIDTH = tranwrd(TRTWIDTH,'4','');
         TRTWIDTH = tranwrd(TRTWIDTH,'5','');
         TRTWIDTH = tranwrd(TRTWIDTH,'6','');
         TRTWIDTH = tranwrd(TRTWIDTH,'7','');
         TRTWIDTH = tranwrd(TRTWIDTH,'8','');
         TRTWIDTH = tranwrd(TRTWIDTH,'9','');
         TRTWIDTH = tranwrd(TRTWIDTH,'.','');
         TRTWIDTH = tranwrd(TRTWIDTH,'in','');
         if TRTWIDTH ne '' then do;
            put " ";
            put "ER" "ROR: [M_AVAL_REPORT] contain invalid characters '" TRTWIDTH +(-1) "' for TRTWIDTH (&TRTWIDTH) parameter. "
                "This specifies the treatment cell width for reporting (i.e. 1in).";
            put " ";
            call symput('_err','yes');
         end;
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Count number of treatment columns and verify against TRTWIDTH ***;
   %let trtcnt=0;
   %if %length(&trtwidth) %then %do;      
      data _null_;
         set sashelp.vcolumn end=eof;
         where upcase(libname)='WORK' and upcase(memname) = upcase("&INDSN");
         retain trtcnt 0;
         if index(upcase(name),'TRT') then trtcnt = trtcnt + 1;
         if eof then do;
            _trtcnt = COUNTW(strip("&trtwidth")," ");
            call symputx('trtcnt',_trtcnt);
            if _trtcnt ne trtcnt and _trtcnt > 1 then do;
               put "ER" "ROR: [M_AVAL_REPORT] specified " _trtcnt "treatment widths in TRTWIDTH, which did not match the " trtcnt 
                   "treatment variables in the input dataset.";
               put " ";
               call symput('_err','yes');
            end;         
         end;      
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      %if &trtcnt = 1 %then %do;
         %let width1=&trtwidth;
      %end;
      %if &trtcnt > 1 %then %do;
         *** Capture treatment widths ***;
         data _null_;
            length curvar curwidth $20 ;
            trtwidth=strip(symget('trtwidth')) || " ";
            trtwidth = tranwrd(trtwidth,'  ',' ');
            do i = 1 to (&trtcnt-1);
               curvar = compress('width' || put(i,best.));
               curwidth = substr(trtwidth,1,index(trtwidth,' '));
               call symputx(curvar,curwidth);
               trtwidth = substr(trtwidth,index(trtwidth,' ')+1);
               put trtwidth= curwidth=;
            end;
            curvar = compress('width' || put(&trtcnt,best.));
            call symputx(curvar,trtwidth);
         run;
      %end;
   %end;

   data _null_;
      %if (%sysfunc(libref(TLFDATA)) ne 0) %then %do;
         put " ";
         put "ER" "ROR: [M_AVAL_REPORT] does not have the libref TLFDATA defined. "
             "This defines the libname to where the validation output SAS dataset will be generated.";
         put " ";
         call symput('_err','yes');
      %end;

      *** Verify the required Footnotes dataset ***;
      if exist('WORK.INFOOTS') = 0 then do;
         put " ";
         put 'ER' 'ROR: [M_AVAL_REPORT] is missing dataset WORK.INFOOTS ' 'created from macro %M_TF. '
             'Investigate PROC DATASETS or other potential processes responsible for its deletion.';
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if subgroup (SUBGRP) was applied in M_BIGN ***;
   %let v_bign=none;
   %let subgrp=;
   data _null_;
      if exist('bign3') then call symputx('v_bign','bign3');
      if exist('bign2') then call symputx('v_bign','bign2');
      if exist('bign1') then call symputx('v_bign','bign1');
      if exist('bign0') then call symputx('v_bign','bign0');
      if exist('bign') then call symputx('v_bign','bign');
   run;
   %put NOTE: The BIGN dataset is: &v_bign;

   %if "&v_bign" ne "none" %then %do;
      data _null_;
         length subgrp $80;
         set &v_bign;
         if subgrp ne '' then call symputx('subgrp',subgrp);
      run;
      %put NOTE: The SUBGRP dataset is: &SUBGRP;
   %end;

   %let grpcnt=1;

   *** Verify if there are treatment variables in the dataset ***;
   %if %lowcase("&reptype")="table" %then %do;
      proc contents data=&indsn. noprint 
         out=&indsn.repcont varnum;
      run;

      proc sort data=&indsn.repcont;
         by varnum;
      run;

      %let trtexist=no;
      data _null_;
         set &indsn.repcont;
         if index(upcase(name),'TRT') > 0 then 
         call symput('trtexist','yes');
      run;

      data _null_;
         if "&trtexist" = "no" then do;
            put " ";
            put "WAR" "NING: [M_AVAL_REPORT] No treatment variable(s) were found " 
                "in dataset INDSN (&INDSN). Treatment variables "
                "must contain 'TRT' as part of its name.";
            put " ";
            *** call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
       
      *************************************************************************;
      * Start to Generate report since passed er ror checking.                *;
      *************************************************************************;

      data orig_&indsn.repcont;
         set &indsn.repcont;
      run;

      *** The variable order (VARNUM) will be updated based on the numeric component of the variable name (NAME) ***;
      data &indsn.repcont;
         length num $40;
         set &indsn.repcont;
         temp = length(name);
         if anyalpha(substr(name,length(name)))=0 and substr(name,length(name)) ne '_' then do;            
            do i = length(name) to 1 by -1;
               if anyalpha(substr(name,i,1)) then do;
                  pos =i;
                  i = 1;
               end;
            end;
            num =substr(name,pos+1);
            num = compress(tranwrd(num,'_',''));
            varnum = input(num,best.);
         end;
         drop num;
      run;
             
      *** In order to display the columns in the correct order, sort the columns based on this variable. ***;
      proc sort data = &indsn.repcont;
         by varnum;
      run;

      *** Create a macro variable _REPORT_TRTVARS containing all the treatments in order ***;
      %let _REPORT_TRTVARS=;
      data _null_;
         length trtvars $800;
         retain trtvars;
         set &indsn.repcont ;
         where (find(name,"TRT","i") and index(upcase(name),'VARN') = 0);
         trtvars = trim(trtvars) || " " || trim(upcase(name));
         call symputx('_REPORT_TRTVARS',trtvars);
      run;

      %put NOTE: The reordered variables for _REPORT_TRTVARS=&_REPORT_TRTVARS..;

      *** Verify the M_BIGN treatment code and formatted label variables. ***;
      data _null_;
         length src $200;
         src = symget('BIGNDSN');
         dsid = open(src,'i');
         if dsid > 0 then do;
            /* Count actual, non-deleted observations in the denominator dataset.
               Zero means a TRTVAR0 fallback cannot have a joined Big N label. */
            call symputx('_bign_nobs',attrn(dsid,'NLOBS'),'L');
            if varnum(dsid,'TRTVARN') = 0 or
               varnum(dsid,'AVAL_BIGN_LABEL') = 0 then do;
               put 'ER' 'ROR: [M_AVAL_REPORT] BIGNDSN=' src
                   ' must contain TRTVARN and AVAL_BIGN_LABEL.';
               call symputx('_err','yes','L');
            end;
            rc = close(dsid);
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Merge input dataset with M_BIGN by Treatment ***;
      *** A trailing _n in a treatment column represents a decimal ***;
      *** treatment code (TRTN1_1=1.1, TRTN99_1=99.1), not 11 or 991. ***;
      data &indsn.repcont;
         length _trt_base _trt_suffix $32;
         set &indsn.repcont;
         where find(upcase(name),"TRT","i");
         _trt_base=compress(scan(name,1,'_'),'','KD');
         _trt_suffix=scan(name,2,'_');
         if missing(_trt_base) then TRTVARN=.;
         else if missing(_trt_suffix) then
            TRTVARN=input(_trt_base,best.);
         else if notdigit(strip(_trt_suffix))=0 then
            TRTVARN=input(cats(_trt_base,'.',_trt_suffix),best.);
         else TRTVARN=.;
         keep name TRTVARN varnum;
      run;

      proc sql undo_policy=none;
         create table &indsn.repcont as
         select a.name, a.varnum, b.*
         from &indsn.repcont as a left join &bigndsn. as b
         on a.TRTVARN=b.TRTVARN
         order by a.varnum;
      quit;

      *** One TRTVn per report column, even when M_BIGN has subgroup rows. ***;
      %let tottrtv=%sysfunc(countw(%superq(_REPORT_TRTVARS),%str( )));
      data _null_;
         length trtvars $32767;
         trtvars = symget('_REPORT_TRTVARS');
         do t = 1 to countw(trtvars,' ');
            call symputx(cats('trtv',t),scan(trtvars,t,' '),'L');
            call symputx(cats('TRTLAB',t),'','L');
            call symputx(cats('TRTLABQ',t),'','L');
         end;
      run;

      *** Obtain the complete formatted label by treatment variable name. ***;
      *** Preserve colon text and the M_BIGN-generated |(N=xx) line break. ***;
      data _null_;
         length trtvars $32767 fmtlabel $2000 qlabel $4000;
         trtvars = symget('_REPORT_TRTVARS');
         set &indsn.repcont;
         do t = 1 to countw(trtvars,' ');
            if upcase(name) = upcase(scan(trtvars,t,' ')) then do;
               fmtlabel = strip(AVAL_BIGN_LABEL);
               if not missing(fmtlabel) and missing(symget(cats('TRTLAB',t))) then do;
                  qlabel = tranwrd(fmtlabel,'"','""');
                  call symputx(cats('TRTLAB',t),fmtlabel,'L');
                  call symputx(cats('TRTLABQ',t),qlabel,'L');
               end;
               leave;
            end;
         end;
      run;

      *** Use existing report-column caption as fallback if a Big N label is absent. ***;
      *** TRTVAR0 with an empty Big N dataset is a no-data condition, not ***;
      *** a failed label match. Preserve warnings for all other cases. ***;
      data _null_;
         length trtvars $32767 var $32 bignsrc $200;
         trtvars = symget('_REPORT_TRTVARS');
         bignsrc = symget('BIGNDSN');
         do t = 1 to countw(trtvars,' ');
            if missing(symget(cats('TRTLAB',t))) then do;
               var = scan(trtvars,t,' ');
               if upcase(var) = 'TRTVAR0' and symget('_bign_nobs') = '0' then
                  put 'NOTE: [M_AVAL_REPORT] Denominator dataset ' bignsrc +(-1)
                      ' has zero observations. Retaining TRTVAR0 as the column heading;'
                      ' no AVAL_BIGN_LABEL is available.';
               else
                  put 'WAR' 'NING: [M_AVAL_REPORT] No AVAL_BIGN_LABEL found for '
                      var +(-1) '; using the column name.';
               call symputx(cats('TRTLAB',t),var,'L');
               call symputx(cats('TRTLABQ',t),var,'L');
            end;
         end;
      run;

      *** Handle sub group ***;
      %let grpcnt=1;
      %if "&subgrp" ne "" %then %do;
         *** Handle one by variable ***;
         proc sql;
            create table subgrp as 
            select distinct &subgrp
            from &indsn.repcont ;
         quit;

         data _null_;
            set subgrp;
            length curvar $20;
            curvar = compress('where' || _n_);
            if vtype(&subgrp.) eq 'N' then do;
               *** Handle missing values ***;
               if &subgrp = . then call symputx(curvar,"&subgrp = ." );
               else call symputx(curvar,"&subgrp = " || &subgrp );
            end;
            else call symputx(curvar,"&subgrp = '" || &subgrp || "'");
            call symputx('grpcnt',_n_);
         run;
         %put NOTE: grpcnt=&grpcnt;
      %end;    
   %end;

   %if %lowcase("&reptype")="listing" %then %do;
      *** Count number of variables ***;
      %let varcnt=%sysfunc(countw(%superq(COL2VAR))); 

      data &indsn.;
         set &indsn.;
         _page=pageno;
         _bottom_line_=pageno;
         _ord_=_n_;
      run;
   %end;
   %else %do;
      *** Verify if pageno has been imputed ***;
      %let v_pageno=no;
      proc contents data = &indsn 
         out=v_pageno noprint;
      run;
      
      data _null_;
         set v_pageno;
         if upcase(name)='PAGENO' then
         call symputx('v_pageno','yes');
      run; 

      data &indsn.;
         set &indsn.;

         *** Define pageno if not yet imputed ***;
         %if "&v_pageno" = "no" %then %do;
            pageno = 1;
         %end;

         *** Legacy code from original TLFM.SAS within %TF Macro which is no longer used ***;
         *** array temp $ &_REPORT_TRTVARS.;
         *** do over temp;
         ***    if _TYPE_="FREQ" and strip(upcase(AVAL_NAMEC)) ne "SCREEN FAILURES" and missing(temp) then
         ***    temp="0";
         *** end;

         _page=pageno;
         _bottom_line_=pageno;
         _ord_=_n_;

         length _temp $40;
         if find(AVAL_NAMEC,":") then do;
            _temp = scan(AVAL_NAMEC,1,":");
            if NOTDIGIT(TRIM(LEFT(_temp)))=0 then do;
               AVAL_NAMEN=input(scan(AVAL_NAMEC,1,":"),best.);
               AVAL_NAMEC=strip(scan(AVAL_NAMEC,2,":"));
            end;
         end;
         drop _temp;
      run;
   %end;

   *** Capture the current program name to be used as output validation dataset ***;
   %let _valoutnm=%m_get_pgmname;

   *** Identify the validation output based on output name ***;
   %let valout=;
   data _null_;
      set tf_titft;
      pgmname = lowcase("&_valoutnm");
      pgmname = strip(tranwrd(pgmname,'.sas',''));

      valoutnm = lowcase(strip(symget('_valoutnm')));
      %if "&_valoutnm" ne "" %then %do;
 
      *** Improved handling of PROGRAM column in TOC for user-added extensions (.sas) ***;
      if index(lowcase(program),'.sas') then program = strip(tranwrd(lowcase(program),'.sas',''));
 
      if lowcase(program) = lowcase(pgmname) then do;
         valout = strip(name);
         valout=prxchange('s/[^[:alnum:][:space:]]+/_/',-1,valout);
         call symputx('valout',valout);
      end;
      %end;
      %else %do;
      if lowcase(name) = lowcase(valoutnm) then do;
         valout = strip(name);
         valout=prxchange('s/[^[:alnum:][:space:]]+/_/',-1,valout);
         call symputx('valout',valout);
      end;
      %end;
      *** Enhanced to use OUTPUTNM global variable defined in M_TF for TOCVER=2 ***;
      %if %length(&outputnm) %then %do;
         valout = tranwrd("&outputnm",'-','_');
         call symputx('valout',valout);
      %end;
   run;

   %if "&valout" = "" %then %let valout=&_valoutnm;

   *** Update dashes and other special characters to underscore for QC dataset name ***;
   data _null_;
      valout=strip(symget('valout'));
      valout=prxchange('s/[^[:alnum:][:space:]]+/_/',-1,valout);
      call symputx('valout',valout);
   run;

   *** Verify if dataset exists ***;
   %let v_exist=no;
   data _null_;
      if exist("TLFDATA.&valout.") then
      call symputx('v_exist','yes');
      /***
      else do;
         put ' ';
         put "WAR" "NING: [M_AVAL_REPORT] is not able to generate the dataset for program '&valout.' "
             "since this program has not been defined in the CANDID_TOC.XLSX file.";
         put ' ';
      end;
      ***/
   run;
   %put NOTE: Verify QC dataset exist v_exist=&v_exist..;

   %if "&v_exist" = "yes" %then %do;
      *** Append report data to QC dataset ***;
      proc datasets lib=TLFDATA nodetails noprint;
         delete &valout.;
      run;

      data TLFDATA.&valout. ;
         set &indsn. 
         %if %lowcase("&reptype")="table" %then %do;
         (keep=AVAL_NAMEC AVAL_LABEL tr: BLOCK &_DEFAULT_BYVARS.)
         %end; 
         ;
      run;

      /***
      PROC APPEND data=&indsn. 
         %if %lowcase("&reptype")="table" %then %do;
         (keep=AVAL_NAMEC AVAL_LABEL tr: BLOCK &_DEFAULT_BYVARS.)
         %end; 
         base=TLFDATA.&valout. FORCE;
      RUN;
      ***/

      *** Create the QC dataset with selected variables ***;
      data TLFDATA.&valout.;
         set TLFDATA.&valout.;
         %if %lowcase("&reptype")="table" %then %do;
         keep /*SECONDARY_WHERE BIGN_WHERE*/ AVAL_NAMEC AVAL_LABEL tr: BLOCK &_DEFAULT_BYVARS.;
         %end;
      run;
   %end;
   %else %do;
      *** Create the first version of the QC dataset ***;
      data TLFDATA.&valout.;
         set &indsn.;
         %if %lowcase("&reptype")="table" %then %do;
         keep AVAL_NAMEC AVAL_LABEL tr: BLOCK &_DEFAULT_BYVARS.;
         %end;
      run;
   %end;

   %if "&BYVAR" ne "" %then %do;
      *** Sort the input dataset by: &BYVAR ***;
      data &indsn.;
         set &indsn.;
         newobs=_n_;
      run;
      proc sort data=&indsn.;
         by  %if "&subgrp" ne "" %then %do; &subgrp %end;
         &BYVAR. newobs;
      run;
      data &indsn.;
         set &indsn.;
         drop newobs;
      run;
   %end;
   %else %do;
      %if "&subgrp" ne "" %then %do; 
      *** Sort the input dataset by: &subgrp ***;
      data &indsn.;
         set &indsn.;
         newobs=_n_;
      run;
      proc sort data=&indsn.;
         by &subgrp newobs;
      run;
      data &indsn.;
         set &indsn.;
         drop newobs;
      run;
      %end;
   %end;

   *** Process multiple spanning headers with explicit per-group column membership ***;
   %if "&_span_mode" = "MULTI" %then %do;
      *** Build the ORIGINAL list of displayed columns ***;
      %if %lowcase("&reptype")="table" %then
         %let _span_dispcols=AVAL_NAMEC &COL2VAR &_REPORT_TRTVARS;
      %else %let _span_dispcols=&COL2VAR;

      *** Verify every COLn reference against its original displayed-column position ***;
      data _null_;
         length dispcols positions ptxt $32767;
         dispcols = symget('_span_dispcols');
         ndisp = countw(dispcols,' ');
         do k = 1 to &_span_cnt;
            positions = symget(cats('_span_cols',k));
            do t = 1 to countw(positions,' ');
               ptxt = scan(positions,t,' ');
               p = input(ptxt,best.);
               if p > ndisp then do;
                  put ' ';
                  put 'ER' 'ROR: [M_AVAL_REPORT] SPANHEADOPT group ' k
                     'references COL' p +(-1) ', but this report has only ' ndisp
                     'displayed columns: ' dispcols;
                  call symputx('_err','yes');
               end;
               %if %lowcase("&reptype")="table" %then %do;
               if p = 1 then do;
                  put ' ';
                  put 'ER' 'ROR: [M_AVAL_REPORT] SPANHEADOPT cannot include COL1 '
                      '(AVAL_NAMEC row labels) for tables.';
                  call symputx('_err','yes');
               end;
               %end;
            end;
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      %if %upcase("&SPANHEADBIGNOPT")="Y" or %upcase("&SPANHEADBIGNOPT")="YES" %then %do;
         %put NOTE: [AVAL_REPORT] SPANHEADBIGNOPT is not applied to multiple spanning headers. Include (N=xx) in _DEFAULT_SPAN_HEADk labels if needed.;
      %end;

      *** Warn if a treatment-column page split divides members of the same span ***;
      %if "&page_split_trt_col" ne "" and %lowcase("&reptype")="table" %then %do;
      data _null_;
         length positions $32767;
         ncol2 = countw(symget('col2var'),' ');
         do i = &page_split_trt_col + 1 to &tottrtv by &page_split_trt_col;
            brk = i + 1 + ncol2;   *** Original displayed column starting the next page ***;
            do k = 1 to &_span_cnt;
               positions = symget(cats('_span_cols',k));
               before = 0;
               after = 0;
               do t = 1 to countw(positions,' ');
                  p = input(scan(positions,t,' '),best.);
                  if p < brk then before = 1;
                  else after = 1;
               end;
               if before and after then do;
                  put ' ';
                  put 'WAR' 'NING: [M_AVAL_REPORT] PAGE_SPLIT_TRT_COL divides spanning header ' k
                      '(at original displayed column ' brk '). The span may be split across pages.';
                  put ' ';
               end;
            end;
         end;
      run;
      %end;

      *** The COLUMNS fragment is generated inside the subgroup loop below. ***;
      *** This is necessary because the treatment labels (TRTLABn) can vary by subgroup. ***;
   %end;

   *** Process spanning headers to decipher user defined span headers ***;
   %let span_user=No;
   %if "&_span_mode"="Y" %then %do;
      data _null_;
         length spanh $200;
         spanh = trim(symget('_DEFAULT_SPAN_HEAD'));

         *** Check for multiple parenthsis to classify as user defined ***;
         parens=0;
         do i = 1 to length(spanh);
            if substr(spanh,i,1) = '(' then
            parens = parens + 1;
         end;
         quotes =0;
         if index(spanh,'"') then quotes=quotes+1;
         if index(spanh,"'") then quotes=quotes+1;

         if parens > 1 and quotes>0 then call symputx('span_user','Yes');
         else call symputx('span_user','No');
      run;
      %put NOTE: Macro variable SPAN_USER=&span_user;
   %end;

   *** Identify the total number of page counts ***;
   %let tot_page=0;
   data _null_;
      set &indsn ;
      retain tot_page 0;
      if tot_page < pageno then tot_page = pageno;
      call symputx('tot_page',tot_page);
   run;

   *** Check for cases with No Data for Summary Tables  ***;
   %if %lowcase("&reptype")="table" %then %do;
      %let c_anydata=no;
      data _null_;
         set &indsn;
         aval_namec = tranwrd(aval_namec,'.','');
         if compress(aval_label) ne '' or aval_namec ne '' 
         then call symputx('c_anydata','yes');

         *** Handle data listing ***;
         if lowcase(substr("&valout",1,1)) = "l" then do;
            if _n_ > 2 then call symputx('c_anydata','yes');
         end; 

         if aval_label = 'NO DATA TO REPORT' then call symputx('c_anydata','no');
      run;
   %end;

   *** Check for cases with No Data for Listings ***;
   %if %lowcase("&reptype")="listing" %then %do;
      *** Create comma delimited variable list ***;
      data _null_;
         length col2var $200;
         col2var = compbl("&col2var");
         v_col2var = tranwrd(trim(col2var),' ',', ');
         varcount = countw(v_col2var,',');
         call symputx('varcount',varcount);
         call symputx('v_col2var',v_col2var);
         l_col1 = substr("&col2var",1,index("&col2var",' '));
         call symputx('l_col1',l_col1);
      run;

      %let c_anydata=no;
      data _null_;
         set &indsn (keep=&col2var);
         count = cmiss (&v_col2var);
         if cmiss (&v_col2var) < &varcount then call symput('c_anydata','yes');
      run;

      %if "&c_anydata" = "no" %then %do;
          data &indsn ;
             set &indsn ;
             aval_label = 'NO DATA TO REPORT' ;
             aval_namec = 'NO DATA TO REPORT' ;
             &l_col1 = 'NO DATA TO REPORT' ;
             if _n_ =1 then output;
          run;

          %if "&BYVAR" ne "" %then %do;
             proc sort data = &indsn ;
                *** Option BYVAR = &BYVAR ***;
                by &BYVAR. &subgrp;
             run;
          %end;

      %end;
   %end;

   %let _default_nodata=;
   %if "&c_anydata" = "no" %then %do;
      %let _default_nodata=NO DATA TO REPORT;

      *** Create row for empty data ***;
      data empty;
         length aval_label aval_namec $2000;
         *** Set label for reporting of empty data ***;
         aval_namec = "&_default_nodata";
         aval_label = " ";

         *** Insert Listing no data report ***;
         %if %lowcase("&reptype")="listing" %then %do;
            &l_col1 = 'NO DATA TO REPORT' ;
         %end;
      run;

      data &indsn;
         set &indsn 
            empty
         ;
      run;

      %if "&BYVAR" ne "" %then %do;
         proc sort data = &indsn ;
            *** Option BYVAR = &BYVAR ***;
            by &BYVAR. &subgrp;
         run;
      %end;
   %end;

   %if %lowcase("&reptype")="table" %then %do;
      *** Update indentations with RTF indent control words ***;
      data &indsn;
         /*length AVAL_NAMEC $2000;*/
         set &indsn;

         *** Handle Three Spaces indentation ***;
         if substr(aval_namec,1,3) = '   ' then do;
            *** Add indentation RTF code but retain extra spaces ***;
            *** aval_namec = '^R"\li600 "' || substr(aval_namec,4);
            aval_namec = '^{nbspace 3}' || substr(aval_namec,4);
         end;
         else if substr(aval_namec,1,2) = '  ' then do;
            *** Handle Two Spaces indentation ***;
            aval_namec = '^{nbspace 2}' || substr(aval_namec,3);
         end;
         **Sy Truong added below code on 10/31/2023 **;
         %if &INDENTOPT=Y %then %do;
            *** 12/11/2023 Replaced strip with left function to avoid substr in-valid argument ***;
            if lowcase(substr(left(aval_namec),3,7)) ne 'nbspace' then aval_namec = '^{nbspace 2}' || strip(aval_namec);
         %end;
      run;
   %end;

   *** Verify if user has defined underscore to their spanning headers ***;
   %let hasunder=no;
   data _null_;
     span = symget('_DEFAULT_SPAN_HEAD');
     if index(lowcase(span),'\brdr') then
     call symputx('hasunder','yes');
   run;
   %let _ORIG_DEFAULT_SPAN_HEAD=&_DEFAULT_SPAN_HEAD.;

   *** Multiple spanning headers carry their own underline so avoid a continuous bottom border ***;
   %if "&_span_mode"="MULTI" %then %let hasunder=yes;

   *** Loop through subgroups ***;
   %do j = 1 %to &grpcnt;
      %if "&subgrp" ne "" %then %do;
         *** Redefine spanning header label for BIGN for subgroups ***;
         *** Refresh exact M_BIGN labels for the current subgroup. ***;
         *** Never index by _N_: rows can be reordered or repeated. ***;
         data _null_;
            length trtvars $32767;
            trtvars = symget('_REPORT_TRTVARS');
            do t = 1 to countw(trtvars,' ');
               call symputx(cats('TRTLAB',t),'','L');
               call symputx(cats('TRTLABQ',t),'','L');
            end;
         run;

         data _null_;
            length trtvars $32767 fmtlabel $2000 qlabel $4000;
            trtvars = symget('_REPORT_TRTVARS');
            set &indsn.repcont;
            where &&where&j ;
            do t = 1 to countw(trtvars,' ');
               if upcase(name) = upcase(scan(trtvars,t,' ')) then do;
                  fmtlabel = strip(AVAL_BIGN_LABEL);
                  if not missing(fmtlabel) and missing(symget(cats('TRTLAB',t))) then do;
                     qlabel = tranwrd(fmtlabel,'"','""');
                     call symputx(cats('TRTLAB',t),fmtlabel,'L');
                     call symputx(cats('TRTLABQ',t),qlabel,'L');
                  end;
                  leave;
               end;
            end;
         run;

         *** When subgroup Big N is unavailable, use a visible fallback. ***;
         data _null_;
            length trtvars $32767 var $32;
            trtvars = symget('_REPORT_TRTVARS');
            do t = 1 to countw(trtvars,' ');
               if missing(symget(cats('TRTLAB',t))) then do;
                  var = scan(trtvars,t,' ');
                  put 'WAR' 'NING: [M_AVAL_REPORT] No subgroup AVAL_BIGN_LABEL found for '
                      var +(-1) '; using the column name.';
                  call symputx(cats('TRTLAB',t),var,'L');
                  call symputx(cats('TRTLABQ',t),var,'L');
               end;
            end;
         run;

         *** Handle option for imputing BIGN for each sug-group within spanning header ***;
         %if &SPANHEADBIGNOPT.=Y %then %do;
            proc sql noprint;
               select count(distinct aval_bign) into: spanhead_bign_cnt
               from &indsn.repcont
               where &&where&j;
            quit;
            %if &spanhead_bign_cnt. = 1 %then %do;
               %if %nrbquote(&_ORIG_DEFAULT_SPAN_HEAD.) ne %nrbquote() %then %do;
                  proc sql noprint;
                     select "&_ORIG_DEFAULT_SPAN_HEAD.^n(N="||strip(put(aval_bign,best.))||")" into: _DEFAULT_SPAN_HEAD
                     from &indsn.repcont
                     where &&where&j;
                  quit;
               %end;
            %end;
         %end;
      %end;

      *** Handle the case of empty dataset or 'No data available' ***;
      proc sql noprint;
          select count(*) into :obscount from &indsn;
      quit;

      %if &obscount = 0 %then %do;
         data nodata;
            length aval_label $2000;
            aval_label = 'No data available';
         run;

         data &indsn ;
            set &indsn nodata;
         run;
      %end;

      %if "&subgrp" ne "" %then %do;
      OPTIONS NOBYLINE;
      %end;
      /*
      %if %lowcase("&reptype")="listing" %then %do;
         %if &list_idvar ne %str() %then %do;
            data _null_;
               colvar="&col2var.";
               idvar="&list_idvar.";
               length x $100;
               x=strip(substr("&col2var.",1,indexw("&col2var.","&list_idvar.")-1))||' '||strip("&list_idvar.");
               call symputx("LIST_GRPVAR",STRIP(X));
            run;
         %end;
         %else %do;
            data _null_;
               call symputx("LIST_GRPVAR","");
            run;
         %end;
      %end;*/

	   *** Check for the existence of the standard AVAL_NAMEC variable ***;
	   %let e_namec=0;
	   data _null_;
	      set sashelp.vcolumn;
		   where libname='WORK' and upcase(memname) = upcase("&indsn");
		   if upcase(name)="AVAL_NAMEC" then call symputx('e_namec','1');
      run;

      *** Identify NO DATA REPORT and prepare the data ***;
      %let nodata=no;
      %if &e_namec %then %do;
      data _null_;
        set &indsn.;
        if aval_namec= 'NO DATA TO REPORT' then call symputx('nodata','yes');
      run;
      %end;

      %if "&nodata" = "yes" %then %do;
         data &indsn.;
            set &indsn.;
            where aval_namec = 'NO DATA TO REPORT';
            if aval_namec = 'NO DATA TO REPORT' then call symputx('grouplabel','');
         run;
      %end;
    
      *** Handle the FOOT_IN_BODY option and only do it once ***;
      %if (%upcase("&foot_in_body")="Y" or %upcase("&foot_in_body")="YES") and %sysfunc(exist(footbody))=0 %then %do;
         data footbody;
            set infoots;
            if _n_= 1 then call symputx('newfoot',progfoot);
            label foot ="Footnotes";
            drop progfoot;
            pageno=1;
            _page=1;
            _bottom_line_=pageno;
         run;

         *** Reassign footnote ***;
         footnote;
         footnote1 j=l "&newfoot";

         *** Identify BYVAL titles ***;
         %let any_byval=no;
         proc sql;
            create table dicttit as
            select *
            from dictionary.titles
            where index(upcase(text),'#BYVAL') gt 0 and type='T'
            order by number;
         quit;
         data _null_;
            set dicttit end=eos;
            by number;
            if index(upcase(text),'#BYVAL') then do;
               call symputx('any_byval','yes');
               call symputx('byval'||strip(put(number,best.)),text);
               call symputx('byvalnum'||strip(put(number,best.)),number);
               if _n_=1 then call symputx('min_byvalnum',strip(put(number,best.)));
               if eos then call symputx('max_byvalnum',strip(put(number,best.)));
            end;
         run;

         %if "&any_byval" = "yes" %then %do;
            *** Clear out by val title ***;
           %do i=&min_byvalnum. %to &max_byvalnum.;
               title&&&byvalnum&i. ;
            %end;
         %end;
      
         *** Generate footnote inside the body of the first page ***;
         proc report data=footbody nowd  CENTER style(header)=[just=center 
            protectspecialchars=off Just=left outputwidth=9.25 in ]
            missing headline headskip nowd split='|' spacing=1 out=tempreport;
            columns pageno _page _bottom_line_ foot;
            define foot /display style(header)=[just=left] flow 
                   style(column)=[protectspecialchars=off 
                   just=left asis=on cellwidth=1 in] ;
            define pageno /order order=internal noprint;
            define _page /order order=internal noprint;
            define _bottom_line_/order order=internal noprint;
            compute before pageno;
               line " ";
            endcomp;
            break after pageno/page;
            compute after _bottom_line_/
               style=[protectspecialchars=off just=r font_size=8pt /*borderbottomstyle=solid height=1px*/];
               line "\brdrb\brdrs\brdrw1";
            endcomp;
         run;      

         %if "&any_byval" = "yes" %then %do;
            *** Set back by val title ***;
              %do i=&min_byvalnum. %to &max_byvalnum.;
               title&&&byvalnum&i. j=l "&&&byval&i.";;
            %end;      
         %end;
         %let foot_in_body_done=done;
      %end;
  
      *** For MULTI spans, PROC REPORT creates two distinct header levels. ***;
      *** Promote unspanned labels to their own single-column top-row parents. ***;
      *** Rebuild for each subgroup to retain its own treatment (N=...) labels. ***;
      *** Emit span members in the exact user-specified order, including nonsorted COLn. ***;
      %if "&_span_mode"="MULTI" %then %do;
         %let _span_columns=;
         %let _span_unspanned_vars=;
         %let _span_top_vars=;
         data _null_;
            length dispcols trtvars cols rendered $32767;
            length unspanned promoted vars positions $32767;
            length lab under hdr var $2000;
            length expected actual $2000;
            *** Array records whether a spanning group was already emitted. ***;
            array _span_emitted[&_span_cnt] _temporary_;
            dispcols = symget('_span_dispcols');
            trtvars = symget('_REPORT_TRTVARS');
            under = "^R'\li70\ri350\brdrb\brdrs\brdrw4 '";
            if symexist('_SPAN_UNDERLINE') then under = symget('_SPAN_UNDERLINE');
            unspanned = '';
            promoted = '';
            rendered = '';
            cols = '';
            dsid = open(symget('indsn'),'i');

            *** Scan original display positions once. Numeric comparison avoids ***;
            *** misclassification of out-of-order membership tokens. ***;
            do c = 1 to countw(dispcols,' ');
               groupnum = 0;
               do k = 1 to &_span_cnt;
                  positions = symget(cats('_span_cols',k));
                  do member = 1 to countw(positions,' ');
                     memberpos = input(scan(positions,member,' '),best.);
                     if memberpos = c then do;
                        groupnum = k;
                        leave;
                     end;
                  end;
                  if groupnum > 0 then leave;
               end;

               if groupnum = 0 then link add_unspanned;
               else if _span_emitted[groupnum] ne 1 then do;
                  _span_emitted[groupnum] = 1;
                  positions = symget(cats('_span_cols',groupnum));
                  vars = '';
                  *** Use exact declared member order, not sorted numeric order. ***;
                  do member = 1 to countw(positions,' ');
                     memberpos = input(scan(positions,member,' '),best.);
                     var = scan(dispcols,memberpos,' ');
                     vars = catx(' ',vars,var);
                     rendered = catx(' ',rendered,var);
                  end;
                  lab = '';
                  if symexist(cats('_DEFAULT_SPAN_HEAD',groupnum)) then
                     lab = symget(cats('_DEFAULT_SPAN_HEAD',groupnum));
                  if index(lowcase(lab),'\brdr')=0 then lab = trim(under) || left(lab);
                  cols = catx(' ',cols,'("' || trim(lab) || '"',vars,')');
               end;
            end;
            if dsid > 0 then rc = close(dsid);

            *** Check that no displayed column was lost or repeated. ***;
            if countw(rendered,' ') ne countw(dispcols,' ') then do;
               put 'ER' 'ROR: [M_AVAL_REPORT] Invalid spanning layout: the output column count differs from the input.';
               call symputx('_err','yes');
            end;
            do chk = 1 to countw(dispcols,' ');
               expected = scan(dispcols,chk,' ');
               occurrences = 0;
               do current = 1 to countw(rendered,' ');
                  actual = scan(rendered,current,' ');
                  if upcase(actual) = upcase(expected) then occurrences + 1;
               end;
               if occurrences ne 1 then do;
                  put 'ER' 'ROR: [M_AVAL_REPORT] Spanning layout contains ' occurrences
                      ' copies of displayed variable ' expected +(-1) ' (expected exactly one).';
                  call symputx('_err','yes');
               end;
            end;
            call symputx('_span_columns',cols);
            call symputx('_span_unspanned_vars',unspanned);
            call symputx('_span_top_vars',promoted);
            put 'NOTE: [M_AVAL_REPORT] Explicit pipe-group spanning header COLUMNS: ' cols;
            put 'NOTE: [M_AVAL_REPORT] Non-spanned top-level heading variables: ' promoted;
            if upcase(compbl(strip(rendered))) ne upcase(compbl(strip(dispcols))) then
               put 'NOTE: [M_AVAL_REPORT] Explicit SPANHEADOPT column order has been applied.' /
                   '   Original display column order: ' dispcols /
                   '   New display column order: ' rendered;
            stop;

         add_unspanned:
            var = scan(dispcols,c,' ');
            if missing(var) then return;
            rendered = catx(' ',rendered,var);
            unspanned = catx(' ',unspanned,var);
            hdr = '';
            if upcase(var)='AVAL_NAMEC' then do;
               hdr = symget('grouplabel');
            end;
            else do;
               *** Table treatment labels are generated from M_BIGN. ***;
               do t = 1 to countw(trtvars,' ');
                  if upcase(scan(trtvars,t,' '))=upcase(var) then do;
                     hdr = symget(cats('TRTLAB',t));
                     leave;
                  end;
               end;
               *** Listing and custom table columns use dataset labels. ***;
               if t > countw(trtvars,' ') and dsid > 0 then do;
                  vnum = varnum(dsid,var);
                  if vnum > 0 then do;
                     hdr = varlabel(dsid,vnum);
                     if missing(hdr) then hdr = var;
                  end;
               end;
            end;
            if not missing(hdr) then do;
               *** Escape embedded double quotes in SAS string literals. ***;
               hdr = tranwrd(trim(hdr),'"','""');
               *** Parent ("label" variable) places label in the FIRST header row. ***;
               cols = catx(' ',cols,'("' || trim(hdr) || '" ' || trim(var) || ')');
               promoted = catx(' ',promoted,var);
            end;
            else cols = catx(' ',cols,var);
            return;
         run;
         %if "&_err" = "yes" %then %goto endcheck;
      %end;

      /* Render Q1/Q3 and Min/Max pairs on ONE line in each treatment cell.
         Measure two independent decimal anchors per treatment column. The
         second anchor also accounts for different first-value precision.
         Insert only raw RTF nonbreaking spaces (\\~); do not use the ODS
         NEWLINE escape or the literal ^{nbspace n} markup. Paired cells
         use a monospaced font at the standard report font size; long
         values may wrap within the treatment column.
         PAIRALIGN=N skips this step, so paired values keep their raw
         text and no paired-cell style override is generated. */
      %if %lowcase("&reptype")="table" and "&PAIRALIGN"="N" %then %do;
         %let _pair_vars=;
         %put NOTE: [AVAL_REPORT] PAIRALIGN=N - paired-statistic alignment not applied, raw values displayed.;
      %end;
      %if %lowcase("&reptype")="table" and "&PAIRALIGN"="Y" %then %do;
         %let _pair_vars=;
         %let _pair_widths1=;
         %let _pair_fracs1=;
         %let _pair_widths2=;
         data _null_;
            length _names $32767 _name $32;
            _dsid=open("&indsn.",'i');
            if _dsid > 0 then do;
               do _i=1 to countw(symget('_REPORT_TRTVARS'),' ');
                  _name=scan(symget('_REPORT_TRTVARS'),_i,' ');
                  _vnum=varnum(_dsid,_name);
                  if _vnum > 0 and vartype(_dsid,_vnum)='C' then
                     _names=catx(' ',_names,_name);
               end;
               _rc=close(_dsid);
            end;
            else put 'WAR' 'NING: [M_AVAL_REPORT] Unable to inspect report dataset for paired-statistic alignment.';
            call symputx('_pair_vars',_names,'L');
         run;
         %if %length(%superq(_pair_vars)) %then %do;
            %let _pair_n=%sysfunc(countw(%superq(_pair_vars)));
            %put NOTE: [AVAL_REPORT] Paired-statistic columns: &_pair_vars..;

            /* First pass: determine both decimal positions per column across
               every Q1/Q3 and Min/Max row. Keep fractional widths separately
               so the second decimal also lines up between Q1/Q3 and Min/Max.
               The IF 0 THEN SET defines the treatment columns with their
               actual lengths before the ARRAY statement; otherwise the $
               array defaults them to $8 and SAS warns about multiple lengths. */
            data _null_;
               if 0 then set &indsn.;
               length _pair_txt _pair_row $2000
                      _pair_num1 _pair_num2 $200
                      _list1 _listf _list2 $32767;
               array _pair_cells {*} $ &_pair_vars.;
               array _max1 {&_pair_n} _temporary_;
               array _frac1 {&_pair_n} _temporary_;
               array _max2 {&_pair_n} _temporary_;
               do until(_pair_eof);
                  set &indsn. end=_pair_eof;
                  _pair_row=upcase(catx(' ',aval_namec,aval_label));
                  if index(_pair_row,'Q1, Q3') > 0 or
                     index(_pair_row,'MIN, MAX') > 0 then do;
                     do _i=1 to dim(_pair_cells);
                        _pair_txt=strip(_pair_cells[_i]);
                        if prxmatch('/^\s*[-+]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\s*,\s*[-+]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\s*$/',
                                    _pair_txt) then do;
                           _pair_num1=strip(scan(_pair_txt,1,','));
                           _pair_num2=strip(scan(_pair_txt,2,','));
                           _dot1=index(_pair_num1,'.');
                           _dot2=index(_pair_num2,'.');
                           if _dot1 > 0 then do;
                              _int1=_dot1-1;
                              _dec1=lengthn(_pair_num1)-_dot1;
                           end;
                           else do;
                              _int1=lengthn(_pair_num1);
                              _dec1=0;
                           end;
                           if _dot2 > 0 then _int2=_dot2-1;
                           else _int2=lengthn(_pair_num2);
                           _max1[_i]=max(_max1[_i],_int1);
                           _frac1[_i]=max(_frac1[_i],_dec1);
                           _max2[_i]=max(_max2[_i],_int2);
                        end;
                     end;
                  end;
               end;
               do _i=1 to dim(_pair_cells);
                  _list1=catx(' ',_list1,put(max(1,_max1[_i]),best.));
                  _listf=catx(' ',_listf,put(_frac1[_i],best.));
                  _list2=catx(' ',_list2,put(max(1,_max2[_i]),best.));
               end;
               call symputx('_pair_widths1',_list1,'L');
               call symputx('_pair_fracs1',_listf,'L');
               call symputx('_pair_widths2',_list2,'L');
            run;

            %if %length(%superq(_pair_widths1)) %then %do;
               %put NOTE: [AVAL_REPORT] Paired-statistic first decimal widths: &_pair_widths1..;
               %put NOTE: [AVAL_REPORT] Paired-statistic second decimal widths: &_pair_widths2..;
               data &indsn.;
                  set &indsn. end=_pair_eof;
                  length _pair_txt _pair_row $2000
                         _pair_num1 _pair_num2 $200
                         _pair_disp1 _pair_disp2
                         _pair_rendered $2000;
                  array _pair_cells {*} $ &_pair_vars.;
                  array _max1 {&_pair_n} _temporary_ (&_pair_widths1.);
                  array _frac1 {&_pair_n} _temporary_ (&_pair_fracs1.);
                  array _max2 {&_pair_n} _temporary_ (&_pair_widths2.);
                  retain _pair_formatted _pair_skipped 0;
                  _pair_row=upcase(catx(' ',aval_namec,aval_label));
                  if index(_pair_row,'Q1, Q3') > 0 or
                     index(_pair_row,'MIN, MAX') > 0 then do;
                     do _i=1 to dim(_pair_cells);
                        _pair_txt=strip(_pair_cells[_i]);
                        if prxmatch('/^\s*[-+]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\s*,\s*[-+]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\s*$/',
                                    _pair_txt) then do;
                           _pair_num1=strip(scan(_pair_txt,1,','));
                           _pair_num2=strip(scan(_pair_txt,2,','));
                           _dot1=index(_pair_num1,'.');
                           _dot2=index(_pair_num2,'.');
                           if _dot1 > 0 then do;
                              _int1=_dot1-1;
                              _dec1=lengthn(_pair_num1)-_dot1;
                           end;
                           else do;
                              _int1=lengthn(_pair_num1);
                              _dec1=0;
                           end;
                           if _dot2 > 0 then _int2=_dot2-1;
                           else _int2=lengthn(_pair_num2);
                           _pad1=max(0,_max1[_i]-_int1);
                           _padmid=max(0,_frac1[_i]-_dec1);
                           _pad2=max(0,_max2[_i]-_int2);
                           _pair_disp1=strip(_pair_num1);
                           _pair_disp2=strip(_pair_num2);
                           if _pad1 > 0 then
                              _pair_disp1=cats(repeat('\~',_pad1-1),_pair_disp1);
                           if _padmid > 0 then
                              _pair_disp1=cats(_pair_disp1,repeat('\~',_padmid-1));
                           if _pad2 > 0 then
                              _pair_disp2=cats(repeat('\~',_pad2-1),_pair_disp2);
                           /* A nonbreaking comma separator prevents the
                              second value wrapping onto another line. */
                           _pair_rendered=cats(_pair_disp1,',\~',_pair_disp2);
                           if lengthn(_pair_rendered) <=
                              vlength(_pair_cells[_i]) then do;
                              _pair_cells[_i]=_pair_rendered;
                              _pair_formatted+1;
                           end;
                           else _pair_skipped+1;
                        end;
                     end;
                  end;
                  if _pair_eof then do;
                     put 'NOTE: [M_AVAL_REPORT] Single-line decimal-aligned paired-statistic cells: '
                         _pair_formatted;
                     if _pair_skipped then
                        put 'WAR' 'NING: [M_AVAL_REPORT] Paired-stat cells too short for single-line display: '
                            _pair_skipped;
                  end;
                  drop _pair_: _int1 _int2 _dec1 _dot1 _dot2 _pad1 _padmid _pad2 _i;
               run;
            %end;
         %end;
         %else %do;
            %put NOTE: [AVAL_REPORT] No character treatment columns eligible for paired-statistic alignment.;
         %end;
      %end;

      /* Keep the original decimal-tab pretext for all non-paired cells. */
      proc report data=&indsn. nowd  CENTER style(header)=[just=center 
         %* For MULTI spanning headers, each span supplies its own underline. ;
         %* Suppress the full-width top border so only the individual span lines are shown. ;
         %if "&_span_mode" = "MULTI" %then %do;
         BORDERTOPWIDTH=0 verticalalign=top
         %end;
         %else %if "&span_user" = "No" %then %do;
         BORDERTOPWIDTH=2
         %end; 

         %if "&hasunder" = "no" %then %do;
         BORDERBOTTOMWIDTH=2
         %end;
         ] 
         style(report)=[asis=on 
         %if "&span_user" = "Yes" %then %do;
         /*** Optional removal of ovelrine has been removed July 19, 2022 ***/
         /*rules=none frame=void*/  
         %end;
         protectspecialchars=off Just=left outputwidth=9.25 in ]
         missing headline headskip nowd split='|' spacing=1 out=tempreport;;

         %if "&subgrp" ne "" %then %do;
         where &&where&j ;
         %end;

         *** Define Report of type: Table ***;
         %if %lowcase("&reptype")="table" %then %do;
            %if "&_span_mode"="N" %then %do;
            *** Option SPANHEADOPT = N ***;
            columns PAGENO _page _bottom_line_ BLOCK AVAL_LABEL AVAL_NAMEN AVAL_NAMEC &COL2VAR. &_REPORT_TRTVARS. ;
            %end;
            %else %if "&_span_mode"="Y" %then %do;
               *** Option SPANHEADOPT = Y ***;
               %if "&span_user" = "Yes" %then %do;
                  %if %length(&_DEFAULT_SPAN_HEAD) ne 0 %then %do;
            columns  PAGENO _page _bottom_line_ BLOCK 
                     AVAL_LABEL AVAL_NAMEN AVAL_NAMEC &_DEFAULT_SPAN_HEAD.;          
                  %end;
                  %else %do;
            columns  PAGENO _page _bottom_line_ BLOCK 
                     AVAL_LABEL AVAL_NAMEN AVAL_NAMEC ;          
                  %end;
               %end;
               %else %do;
                  %if %length(&_DEFAULT_SPAN_HEAD) ne 0 %then %do;
            columns  PAGENO _page _bottom_line_ BLOCK 
                     AVAL_LABEL AVAL_NAMEN AVAL_NAMEC ("&_DEFAULT_SPAN_HEAD" &COL2VAR. &_REPORT_TRTVARS. );
                  %end;
                  %else %do;
            columns  PAGENO _page _bottom_line_ BLOCK 
                     AVAL_LABEL AVAL_NAMEN AVAL_NAMEC 
                     %if "&COL2VAR" ne "" or "&_REPORT_TRTVARS" ne  "" %then %do;
                     (&COL2VAR. &_REPORT_TRTVARS. )
                     %end;
                     ;
                  %end;
               %end;
            %end;
            %else %if "&_span_mode"="MULTI" %then %do;
            *** Option SPANHEADOPT = multiple spanning headers (&spanheadopt) ***;
            columns PAGENO _page _bottom_line_ BLOCK AVAL_LABEL AVAL_NAMEN &_span_columns. ;
            %end;
            %else %do;
            columns PAGENO _page _bottom_line_ BLOCK AVAL_LABEL AVAL_NAMEN AVAL_NAMEC &COL2VAR. ;
            %end;
         %end;

         *** Define Report of type: Listing ***;
         %if %lowcase("&reptype")="listing" %then %do;
            %if "&_span_mode"="N" %then %do;
            *** Option SPANHEADOPT = N ***;
            columns PAGENO _page _bottom_line_  &COL2VAR.;
            %end;
            %else %if "&_span_mode"="Y" %then %do;
               *** Option SPANHEADOPT = Y ***;
               %if "&span_user" = "Yes" %then %do;
                  %if %length(&_DEFAULT_SPAN_HEAD) ne 0 %then %do;
            columns PAGENO _page _bottom_line_  &_DEFAULT_SPAN_HEAD. ;
                  %end;
                  %else %do;
            columns PAGENO _page _bottom_line_  ;
                  %end;
               %end;
               %else %do;
                  %if %length(&_DEFAULT_SPAN_HEAD) ne 0 %then %do;
            columns  PAGENO _page _bottom_line_ ("&_DEFAULT_SPAN_HEAD" &COL2VAR. )  ;
                  %end;
                  %else %do;
            columns  PAGENO _page _bottom_line_ ( &COL2VAR. ) ;
                  %end;
               %end;
            %end;
            %else %if "&_span_mode"="MULTI" %then %do;
            *** Option SPANHEADOPT = multiple spanning headers (&spanheadopt) ***;
            columns PAGENO _page _bottom_line_ &_span_columns. ;
            %end;
            %else %do;
            columns PAGENO _page _bottom_line_ &COL2VAR.  ;
            %end;
         %end;

         %if "&BYVAR" ne "" %then %do;
            *** Option BYVAR = &BYVAR ***;
            by &BYVAR. &subgrp;
         %end;
         %else %do;
            %if "&subgrp" ne "" %then %do;
            *** Apply subgroup as BYVAR ***;
            by &subgrp;
            %end;
         %end;
         define pageno /order order=internal noprint;
         define _page /order order=internal noprint;
         define _bottom_line_/order order=internal noprint;

         *** Define variables for Report Type: Table ***;
   /* Sy Truong 12Jul2022 - replace all order=internal to order=data to avoid unwanted sorting. */
         %if %lowcase("&reptype")="table" %then %do;
            define BLOCK/order order=data NOPRINT;
            define AVAL_LABEL/order order=data noprint;
            define AVAL_NAMEN/order order=internal noprint;
            define AVAL_NAMEC/order order=data
            %if "&_span_mode"="MULTI" and
                %sysfunc(indexw(%upcase(&_span_top_vars),AVAL_NAMEC)) gt 0 %then %do;
               " "
            %end;
            %else %do;
               "&grouplabel. "
            %end;
            style(header)=[just=left asis=on
            %if "&_span_mode"="MULTI" %then %do;
               verticalalign=top
            %end;
            ] flow 
            style(column)=[protectspecialchars=off just=left asis=on cellwidth=&cellwidth. 
            %if %length(&hangindent) %then %do;
            pretext="\pnhang\fi-&hangindent\li&hangindent " 
            %end;
            ]

            /*Sy Truong commented this on 10/31/2023
               %if &INDENTOPT=Y %then %do;
            /*** Option INDENTOPT = Y ***/
            /*style(column)=[cellwidth=&cellwidth. protectspecialchars=off just=left pretext='^{nbspace 2}']
            %end;  */
            ID   
            ;
            %if "&COL2VAR" NE "" %then %do;
            define &COL2VAR. /order order=data
            %if "&_span_mode"="MULTI" and
                %sysfunc(countw(&COL2VAR.))=1 and
                %sysfunc(indexw(%upcase(&_span_top_vars),%upcase(&COL2VAR.))) gt 0 %then %do;
               " "
            %end;
            %if "&_span_mode"="MULTI" %then %do;
               %if %sysfunc(indexw(%upcase(&_span_unspanned_vars),%upcase(&COL2VAR.))) gt 0 %then %do;
                  style(header)=[verticalalign=top]
               %end;
            %end;
            ;
            %end;

            %do i= 1 %to &tottrtv.;
               *** A promoted top-level header must have a blank leaf DEFINE label. ***;
               *** Styling alone cannot lift a lower-row header into the upper row. ***;
               *** Use the escaped M_BIGN label in the leaf DEFINE caption. ***;
               %let _span_trt_label=%superq(TRTLABQ&i);
               %if "&_span_mode"="MULTI" %then %do;
                  %if %sysfunc(indexw(%upcase(&_span_top_vars),%upcase(&&trtv&i..))) gt 0 %then %do;
                     %let _span_trt_label=%str( );
                  %end;
               %end;
               *** Retain vertical alignment for blank leaf cells and any unpromoted headers. ***;
               %let _span_trt_top=;
               %if "&_span_mode"="MULTI" %then %do;
                  %if %sysfunc(indexw(%upcase(&_span_unspanned_vars),%upcase(&&trtv&i..))) gt 0 %then %do;
                     %let _span_trt_top=verticalalign=top;
                  %end;
               %end;
               *** Center treatment leaf headings when inside a spanning header. ***;
               *** An RTF decimal-tab HEADER pretext overrides horizontal centering. ***;
               *** Preserve decimal-tab DATA pretext and nonspanning header settings. ***;
               %let _span_trt_header_just=&COL_HEAD_JUST.;
               %let _span_trt_header_pretext=pretext="^R'\tqdec\tx&_default_twips.  '";
               %if "&_span_mode"="Y" %then %do;
                  %let _span_trt_header_just=center;
                  %let _span_trt_header_pretext=;
               %end;
               %else %if "&_span_mode"="MULTI" %then %do;
                  %if %sysfunc(indexw(%upcase(&_span_unspanned_vars),%upcase(&&trtv&i..))) = 0 %then %do;
                     %let _span_trt_header_just=center;
                     %let _span_trt_header_pretext=;
                  %end;
               %end;
               *** A promoted MULTI column has a blank leaf label: no decimal-tab header pretext. ***;
               %if "&_span_mode"="MULTI" %then %do;
                  %if %sysfunc(indexw(%upcase(&_span_top_vars),%upcase(&&trtv&i..))) gt 0 %then %do;
                     %let _span_trt_header_pretext=;
                  %end;
               %end;
               %if "&page_split_trt_col" ne "" %then %do;
                  *** Handle first page wihtout splitting ***;
                  %if &i. <= &page_split_trt_col. %then %do;
                     define &&trtv&i.. / display   style(header)=[just=&_span_trt_header_just. &_span_trt_top. &_span_trt_header_pretext.]  
                     style(column)=[protectspecialchars=off just=&COL_JUST. 
                     %if &trtcnt = 1 %then %do;
                     cellwidth=&trtwidth. 
                     %end;
                     %else %do;
                     cellwidth=&&width&i
                     %end;
                     pretext="^R'\tqdec\tx&_default_twips.  '"] "%superq(_span_trt_label)";
                  %end;
                  %else %do;
                     *** Perform split if the remainder of the current column is zero ***;
                     %if %sysfunc(mod(&i. - 1, &page_split_trt_col.)) eq 0 %then %do;
                        define &&trtv&i.. / display   style(header)=[just=&_span_trt_header_just. &_span_trt_top. &_span_trt_header_pretext.]  
                        style(column)=[protectspecialchars=off just=&COL_JUST. 
                        %if &trtcnt = 1 %then %do;
                        cellwidth=&trtwidth. 
                        %end;
                        %else %do;
                        cellwidth=&&width&i
                        %end;
                        pretext="^R'\tqdec\tx&_default_twips.  '"] "%superq(_span_trt_label)" PAGE;
                     %end;
                     %else %do;
                        *** Otherise do not perform a split ***;
                        define &&trtv&i.. / display   style(header)=[just=&_span_trt_header_just. &_span_trt_top. &_span_trt_header_pretext.]  
                        style(column)=[protectspecialchars=off just=&COL_JUST. 
                        %if &trtcnt = 1 %then %do;
                        cellwidth=&trtwidth. 
                        %end;
                        %else %do;
                        cellwidth=&&width&i
                        %end;
                        pretext="^R'\tqdec\tx&_default_twips.  '"] "%superq(_span_trt_label)";
                     %end;
                  %end;
               %end;
               %else %do;
                  *** Generate the columns without splitting ***;
                  define &&trtv&i.. / display   style(header)=[just=&_span_trt_header_just. &_span_trt_top. &_span_trt_header_pretext.]  
                  style(column)=[protectspecialchars=off just=&COL_JUST. 
                  %if &trtcnt = 1 %then %do;
                  cellwidth=&trtwidth. 
                  %end;
                  %else %do;
                  cellwidth=&&width&i
                  %end;
                  pretext="^R'\tqdec\tx&_default_twips.  '"] "%superq(_span_trt_label)";
               %end;
            %end;

            /* Only transformed paired-statistic cells override the fixed
               decimal tab. Monospaced formatting keeps nonbreaking-space
               alignment; no font size reduction is applied, so wide
               values may wrap within their treatment columns. */
            %if %length(%superq(_pair_vars)) %then %do i=1 %to &tottrtv.;
               %if %sysfunc(indexw(%upcase(%superq(_pair_vars)),%upcase(&&trtv&i..))) gt 0 %then %do;
                  compute &&trtv&i..;
                     if index(&&trtv&i..,',\~') > 0 then do;
                        call define(_col_,'style/replace',
                           "style=[protectspecialchars=off asis=on just=left " ||
                           "font_face='Courier New' " ||
                           %if &trtcnt = 1 %then %do;
                              "cellwidth=&trtwidth. pretext='']"
                           %end;
                           %else %do;
                              "cellwidth=&&width&i pretext='']"
                           %end;
                        );
                     end;
                  endcomp;
               %end;
            %end;
         %end;

         *** Enhance use of INDEXW rather than INDEX function at: %sysfunc(indexw(%upcase(&LIST_NOPRINT_VAR)... ***;
         *** Define variables for Report Type: Listing ***;
         %if %lowcase("&reptype")="listing" %then %do;
            %do i = 1 %to &varcnt;          
               %let dispvar&i=%qscan(%superq(COL2VAR),&i,%str( ));
               %let cellwdisp&i=%qscan(%superq(CELLWIDTH),&i,%str( ));
               %let grpvar&i=%qscan(%superq(LIST_GRPVAR),&i,%str( ));
              
                %*** Initialize the Cell Width values if they are not specified;
                %if %length(&&cellwdisp&i..)=0 %then %do;
                     %let &&cellwdisp&i=1;
                %end;
                                            
                define %unquote(&&dispvar&i..)/  %if %index(%upcase("&LIST_GRPVAR"),%upcase(&&dispvar&i..)) eq 0 %then %do;display   %end;
                                style(header)=[just=&COL_HEAD_JUST.
                                %if "&_span_mode"="MULTI" %then %do;
                                   %if %sysfunc(indexw(%upcase(&_span_unspanned_vars),%upcase(&&dispvar&i..))) gt 0 %then %do;
                                      verticalalign=top
                                   %end;
                                %end;
                                ] flow 
                                style(column)=[protectspecialchars=off just=&COL_JUST. asis=on cellwidth=%unquote(&&cellwdisp&i..) in
                %if &i=1 and %length(&hangindent) %then %do;
                pretext="\pnhang\fi-&hangindent\li&hangindent " 
                %end;
                ]

                %if %index(%upcase("&LIST_GRPVAR"),%upcase(&&dispvar&i..)) gt 0 %then %do;
                group order order=data
                %end;
                %if %upcase("&LIST_IDVAR")=%upcase("&&dispvar&i..") %then %do;
                ID 
                %end;

                %if %index(%upcase("&LIST_PGBRK_VAR"),%upcase(&&dispvar&i..)) gt 0 %then %do;
                PAGE
                %end;
                %if %sysfunc(indexw(%upcase(&LIST_NOPRINT_VAR),%upcase(&&dispvar&i..))) gt 0 %then %do;
                NOPRINT ORDER ORDER = DATA
                %end;
                %if "&_span_mode"="MULTI" %then %do;
                   %if %sysfunc(indexw(%upcase(&_span_top_vars),%upcase(&&dispvar&i..))) gt 0 %then %do;
                      " "
                   %end;
                %end;
                ;
            %end;  
         %end;

         %if &breakopt=Y %then %do;
            %if &tot_page = 1 and %upcase("&breakvar") = "PAGENO" %then %do;
            *** Option BREAKOPT NE "Y" ***;
            COMPUTE before &breakvar.;
               line " ";
            ENDCOMP;
            %end;
            %else %do;
            *** Option BREAKOPT = Y ***;
            COMPUTE before &breakvar.;
               line @1 " ";
               line @1 &breakvar. $150.;
            ENDCOMP;
            %end;
         %end;
         %else %do;
            COMPUTE before pageno;
               line " ";
            ENDCOMP;
         %end;

         %if &PGBRK_YN. ne N %then %do;BREAK AFTER PAGENO/PAGE; %end;

         compute after _bottom_line_/
            style=[protectspecialchars=off just=r font_size=8pt /*borderbottomstyle=solid height=1px*/];
            line "\brdrb\brdrs\brdrw1";
         endcomp;
      run;
   %end;


   *** Retain and put back original dataset ***;
   data &INDSN.;
      set &INDSN._ori;
   run; 

   *** Mark the end of parameter checking ***;
   %endcheck:


   *** Clean up WORK library datasets unless the debug option is specified ***;
   %if "&debug" = "N" or %upcase("&debug") = "NO" %then %do;
      %let datcnt=0;
      data _null_;
         length curvar $20 prevdat $3000;
         retain datcnt 0;
         set sashelp.vstable;
         where upcase(libname) = 'WORK';
         prevdat = " " || strip(symget('_work_datasets')) || " ";
         if index(upcase(prevdat)," " || strip(upcase(memname)) || " ")=0 then do;
            datcnt = datcnt +1;
            curvar = compress('dat' || put(datcnt,best.));
            call symputx(curvar,memname);
            call symputx('datcnt',datcnt);
         end;
      run;
      %if &datcnt %then %do;
         proc datasets library=work nolist;
            delete 
            %do i=1 %to &datcnt;
            &&dat&i
            %end;
             ;
         quit; 
      %end;
   %end;

%mend M_AVAL_REPORT;
