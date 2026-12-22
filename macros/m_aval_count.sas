/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_AVAL_COUNT.SAS
 * DESCRIPTION:       Macro calculate counts and percentages for a variable and 
 *                    output them to dataset AVAL_COUNTxx. Structure will be 1 row 
 *                    per sub-categories of variable/trt number
 * DATA SETS USED:    
 * Parameter: INDSN (req) - Input SAS dataset name  (i.e. ADSL)                            
 *                    should have vars: &CNTVAR &VAR &TRTVARN 
 *                    optional: &TRTVAR &BYVAR 
 *            CNTVAR (opt) - Primary Key, such as Subject Identifiers: USUBJID, SUBJID. (default: USUBJID)                
 *            BIGN (req) - Name of BIGN dataset produced from macro %M_BIGN (i.e. BIGN2)
 *            SMALLN (opt) - Name of user defined SMALLN dataset (i.e. SMALLN2)
 *            SECONDARY_WHERE (opt) - Where clause to subset data (i.e. TRTN=2)            
 *            VAR (req) - The main numeric analysis variable used by PROC MEANS (i.e.  USUBJID)
 *            FMT (opt) - The format applied to the analysis variable &VAR
 *            SHOW_PERCENT (opt) - Option to display percentages (Default=Y, i.e. Y, N)
 *            ZERO_ROW (opt) - Option to create one zero-count row per treatment arm when no
 *                                observations remain after filtering (Default=N, i.e. Y, N)
 *            ONLY_TOTALS (opt) - Option to display total summary statistics (Default=N, i.e. Y, N)
 *            SHOW_OVERALL_PERCENT (opt) - Option to display over all percentage statistic (Default=N, i.e. Y, N)
 *            SIGD (opt) - Significant digits applied to resulting statistics (i.e. 1, 2)
 *            AVAL_LABEL - Descriptive label associated with analysis variable &VAR
 *            BYVAR (opt) - Grouping variable used in CLASS of PROC MEANS (i.e. PERCAT)    
 *            BYVARFMT (opt) - Format applied to grouping variable  (i.e. PERFMT.)           
 *            BLOCK (req) - Output dataset post name number (i.e. 3)
 *            TRTVARN (req) - Treatment variable name  (i.e. TRTN)                         
 *            TRTVAR (opt) - Character equivalent of &TRTVARN. (i.e. TRTNC)
 *            SUBGRP (opt) - Summarize the data by a subgroup variable.
 *            DEBUG (opt) - Debug options invoked (Y or N). Default value: N. 
 *            VERSION (req) - Version of the macro. Default value: 1.0
*************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_AVAL_COUNT (INDSN= , CNTVAR= , BIGN= , SMALLN= , SECONDARY_WHERE= , VAR= , FMT= , SHOW_PERCENT=Y ,
                      ZERO_ROW=N , ONLY_TOTALS=N , SHOW_OVERALL_PERCENT=N , SIGD=1 , AVAL_LABEL= , BYVAR= ,
                      BYVARFMT= , BLOCK= , TRTVARN= , TRTVAR= , SUBGRP=, DEBUG=N , VERSION=1.0);

   *** Document in log what parameter value specified ***;
   data _null_;
      SECONDARY_WHERE = symget('SECONDARY_WHERE');
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN PROCESSED - &INDSN.";
      PUT "ALERT:I: CNTVAR PROCESSED - &CNTVAR.";
      PUT "ALERT:I: BIGN PROCESSED - &BIGN.";
      PUT "ALERT:I: SMALLN PROCESSED - &SMALLN.";
      PUT "ALERT:I: SECONDARY_WHERE PROCESSED - " SECONDARY_WHERE;
      PUT "ALERT:I: VAR PROCESSED - &VAR.";
      PUT "ALERT:I: FMT PROCESSED - &FMT.";
      PUT "ALERT:I: SHOW_PERCENT PROCESSED - &SHOW_PERCENT.";
      PUT "ALERT:I: ZERO_ROW PROCESSED - &ZERO_ROW.";
      PUT "ALERT:I: ONLY_TOTALS PROCESSED - &ONLY_TOTALS.";
      PUT "ALERT:I: SHOW_OVERALL_PERCENT PROCESSED - &SHOW_OVERALL_PERCENT.";
      PUT "ALERT:I: SIGD PROCESSED - &SIGD.";
      PUT "ALERT:I: AVAL_LABEL PROCESSED - &AVAL_LABEL.";
      PUT "ALERT:I: BYVAR PROCESSED - &BYVAR.";
      PUT "ALERT:I: BYVARFMT PROCESSED - &BYVARFMT.";
      PUT "ALERT:I: BLOCK PROCESSED - &BLOCK.";
      PUT "ALERT:I: TRTVARN PROCESSED - &TRTVARN.";
      PUT "ALERT:I: TRTVAR PROCESSED - &TRTVAR.";
      PUT "ALERT:I: SUBGRP PROCESSED - &SUBGRP.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_AVAL_COUNT] is currently running macro %m_aval_count version 1.2.';
      put " ";
   run;

   *** Capture datasets in the work library at the beginning of the macro ***;
   %let _work_datasets=;
   data _null_;
      retain datasets;
      set sashelp.vstable;
      length datasets $9000;
      where upcase(libname) = 'WORK';
      datasets = upcase(trim(datasets)) || " " || upcase(trim(memname));
      call symputx('_work_datasets',datasets);
   run;

   *** Capture variables to be added to AVAL_ALLDATA ***;
   data add_alldata_&block;
      length VAR SECONDARY_WHERE SIGD BYVAR SUBGRP $200 block $10;
      VAR = strip(symget('VAR'));
      SECONDARY_WHERE=strip(symget('SECONDARY_WHERE'));
      SIGD=strip(symget('SIGD'));
      BYVAR=strip(symget('BYVAR'));
      SUBGRP=strip(symget('SUBGRP'));
      block=strip(symget('block'));
   run;

   *** Check whether all required/defaulted parameters (INDSN, CNTVAR, BIGN, VAR, SHOW_PERCENT,
       ZERO_ROW, ONLY_TOTALS, SHOW_OVERALL_PERCENT, SIGD, BLOCK, TRTVARN, DEBUG, VERSION) are not missing. ***;
   %let _err=no;
   data _null_;
      if compress("&INDSN") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter INDSN is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&CNTVAR") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter CNTVAR is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&BIGN") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter BIGN is required. Please specify it.";
         put "  ";
         call symput('_err','yes');
      end;
      if compress("&VAR") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter VAR is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&SHOW_PERCENT") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter SHOW_PERCENT is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&ZERO_ROW") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter ZERO_ROW is required. Please specify Y or N.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&ONLY_TOTALS") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter ONLY_TOTALS is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&SHOW_OVERALL_PERCENT") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter SHOW_OVERALL_PERCENT is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&SIGD") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter SIGD is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&BLOCK") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter BLOCK is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&TRTVARN") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter TRTVARN is required. " "Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&DEBUG") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter DEBUG is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&VERSION") = "" then do;
         put ' ';
         put "ER" "ROR:[m_aval_count] Macro parameter VERSION is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Check for empty or missing values in the input dataset ***;
   data _null_;
      if eof then call symputx('nobs',_n_-1);
      set &indsn end=eof;
   run;

   %let _empty=no;
   data _null_;
      if &nobs = 0 then do;
         put ' ';
         put 'WAR' "NING:[m_aval_count] contains an empty input dataset for: &indsn..";
         put ' ';
         call symputx('_err','yes');            
         call symputx('_empty','yes');            
      end;     
   run;

   *** Handle empty datasets by generating a "no record" entry for reporting purposes. ***;
   %if "&_empty" = "yes" %then %do;
      data aval_count&BLOCK. (label="&VAR");        
         type = 'COUNT';
         aval_label = 'No Data to Report';
         aval_countc = 'No Data to Report';
         aval_namec = 'No Data to Report';
         block = "&block";
         bign_where = 'na';
         trtvar = 'na';
         aval_count = 0;
         aval_bign = 0;
         trtvarn = 0;
         aval_namen = 0;
         secondary_where = 'na';
      run;
   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if Sub Group was applied consistently ***;
   data _null_;
      set &bign;

      %local dsid vnum;
      %let vnum=0;
      %let dsid = %sysfunc(open(&bign));
      %if &dsid %then %do;
         %let vnum = %sysfunc(varnum(&dsid,SUBGRP)); 
         %let dsid = %sysfunc(close(&dsid));
      %end;
 
      *** Only apply verification if the variable SUBGRP exists ***;
      %if &vnum ne 0 %then %do;
         if _n_ = 1 then do;
            if upcase(subgrp) ne upcase("&subgrp") and compress(subgrp) ne '' then do;
               put ' ';
               put "ER" "ROR:[m_aval_count] specified SUBGRP='&subgrp' which is different from SUBGRP='" subgrp
                   +(-1) "' specified in " "%" "M_BIGN macro call.";
               put " ";
               call symput('_err','yes');
            end;
         end;        
      %end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;
  
   *** Check &SIGD: if it contains characters other than integers ***;
   data _null_;
      SIGD=compress("&SIGD");
      o_jm_sigd = sigd;
      if SIGD ne '' then do;
         *** Remove numbers to test ***;
         sigd = tranwrd(sigd,'1','');
         sigd = tranwrd(sigd,'2','');
         sigd = tranwrd(sigd,'3','');
         sigd = tranwrd(sigd,'4','');
         sigd = tranwrd(sigd,'5','');
         sigd = tranwrd(sigd,'6','');
         sigd = tranwrd(sigd,'7','');
         sigd = tranwrd(sigd,'8','');
         sigd = tranwrd(sigd,'9','');
         sigd = tranwrd(sigd,'0','');
         if compress(sigd) ne '' then do;
            put ' ';
            put "ER" "ROR:[m_aval_count] SIGD: " o_jm_sigd "should be an integer >=0. Please specify proper SIGD.";
            put " ";
            call symput('_err','yes');
         end;
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &INDSN exists ***;
   data _null_;
      if exist("&indsn") = 0 then do;
         put 'ER' "ROR:[m_aval_count]: Dataset INDSN = &INDSN does not exist. " 
         "Please specify proper dataset in INDSN parameter.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if the input dataset is empty ***;
   %let dsid = %sysfunc( open(&indsn) );
   %let nobs = %sysfunc( attrn(&dsid,nobs) );
   %let rc = %sysfunc( close(&dsid) );
   %if &nobs = 0 %then %do;      
      %put NOTE: [aval_count] has encountered an input dataset "&indsn" that has 0 observations. Please verify and re-run with data values.;
   %end;

   *** BYVAR=&BYVAR: check whether variables are separated only by blanks. If not, issue er ror message. ***;
   proc contents data = &INDSN
      out=v_jm_indsn noprint;
   run;

   *** Verify if JMVAR has a label ***;
   data _null_;
      set v_jm_indsn;
      length allvars $20000;
      retain allvars;
      allvars = strip(upcase(name)) || " " || allvars;
      call symputx('allvars',allvars);

      if upcase(name) = upcase("&var") then 
      call symputx('jmvar_label',label);
   run;

   *** Initialize first BYVAR ***;
   %let byvar1=;

   %if "&byvar" ne "" %then %do;
   data _null_;
      length allvars $20000;
      byvar = upcase(strip("&byvar"));
     
      *** Remove extra spaces **;
      byvar = strip(tranwrd(byvar,'  ',' '));
      byvar = strip(tranwrd(byvar,'  ',' '));
      byvar = strip(tranwrd(byvar,'  ',' '));

      allvars = strip(symget('allvars'));
      if countw(strip(compbl(byvar)),' ') gt 1 then do;
         if length(compress(byvar)) ne length(byvar) then do;
            space = index(byvar,' ');
            cnt = 1;
            do while (space > 0 );               
               curvar = strip(substr(byvar,1,space));
               byvar = substr(byvar,space+1);

               *** Hold onto first byvar ***;
               if cnt = 1 then do;
                  call symputx('byvar1',curvar);
               end;
               cnt = cnt + 1;
               space = index(byvar,' ');
               if byvar='' then space=0;
               if index(allvars,compress(curvar)) = 0 then do;
                  put ' ';
                  put 'ER' "ROR: [m_aval_count]: Variables in BYVAR=&BYVAR should be separated " 
                      "only by blanks/spaces. Please specify proper BYVAR.";
                  put " ";
                  call symput('_err','yes');
                  space=0;
               end;
            end;
         end;
      end;
   run;
   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &BIGN exists ***;
   data _null_;
      if exist("&bign") = 0 then do;
         put 'ER' "ROR: [m_aval_count]: Dataset BIGN = &BIGN does not exist. " 
         "Please specify proper dataset in BIGN parameter.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &SMALLN exists ***;
   data _null_;      
      if compress("&smalln") ne '' and exist("&smalln") = 0 then do;
         put 'ER' "ROR: [m_aval_count]: Dataset SMALLN = &SMALLN does not exist. " 
         "Please specify proper dataset in SMALLN parameter.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether &SECONDARY_WHERE contains words IF or WHERE, or starts with parentheses. ***;
   data _null_;
      length v_where $400;
      v_where=upcase(strip(symget('SECONDARY_WHERE')));
      if index(v_where,"IF ") > 0 or
         index(v_where,"WHERE ") > 0 or
         index(v_where,"WHERE(") > 0 or
         substr(v_where,1,1) = '(' then do;

         put 'ER' "ROR: [m_aval_count]: Macro parameter SECONDARY_WHERE should not contain IF or WHERE, "
         "and should not start with parentheses. Please remove them." ;
         put " ";

         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &INDSN has the following variables: &CNTVAR, &TRTVARN, &BYVAR (if it was specified), &VAR. ***;
   data _null_;
      CNTVAR=compress(upcase("&CNTVAR"));
      TRTVARN=compress(upcase("&TRTVARN"));
      VAR=compress(upcase("&VAR"));
      length allvars $20000;
      allvars = strip(upcase(symget('allvars')));

      if index(allvars,compress(CNTVAR)) = 0 and CNTVAR ne '' then do;
         put 'ER' "ROR: [m_aval_count]: " cntvar= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable CNTVAR to dataset INDSN=&INDSN..  ";
         put " ";
         call symput('_err','yes');
      end;
      if index(allvars,compress(TRTVARN)) = 0 and TRTVARN ne '' then do;
         put 'ER' "ROR: [m_aval_count]: " trtvarn= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable TRTVARN to dataset INDSN=&INDSN..  ";
         put " ";

         call symput('_err','yes');
      end;

      %if "&byvar" ne "" %then %do;
      byvar = strip(upcase("&byvar"));

      *** Remove extra spaces **;
      byvar = strip(tranwrd(byvar,'  ',' '));
      byvar = strip(tranwrd(byvar,'  ',' '));
      byvar = strip(tranwrd(byvar,'  ',' '));

      *** Handle single valriable ***;
      if byvar = compress(byvar) then do;
         if index(allvars,compress(BYVAR)) = 0 and BYVAR ne '' then do;
            put 'ER' "ROR: [m_AVAL_COUNT]: " byvar= "is not in dataset INDSN=&INDSN.." 
            " This variable is needed in order for macro to work properly. Please add variable BYVAR to " 
            " dataset INDSN=&INDSN..  ";
            put " ";
            call symput('_err','yes');
         end;
      end;
      else do;
         *** Handle multiple variables separated by spaces ***;
         do while((index(byvar,' ') > 0) and compress(byvar) ne '');
            curvar = substr(byvar,1,index(byvar,' '));

            if index(allvars,compress(curvar)) = 0 then do;
               put 'ER' "ROR: [m_AVAL_COUNT]: " curvar "is not in dataset INDSN=&INDSN.." 
               " This variable is needed in order for macro to work properly. Please add variable BYVAR to " 
               " dataset INDSN=&INDSN..  ";
               put " ";
               call symput('_err','yes');
            end;
            byvar = substr(byvar,index(byvar,' ')+1);
         end;
      end;

      %end;

      if index(allvars,compress(VAR)) = 0 and VAR ne '' then do;
         put 'ER' "ROR: [m_aval_count]: " var= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable VAR to dataset INDSN=&INDSN..  ";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &INDSN has any duplicates for &CNTVAR/ &TRTVARN/ &BYVAR combination. ***;
   data _null_;
      CNTVAR=compress(upcase("&CNTVAR"));
      TRTVARN=compress(upcase("&TRTVARN"));

      %if "&byvar" ne "" %then %do;
      BYVAR=compress(upcase("&BYVAR"));
      %end;
      %else %do;
      BYVAR="";
      %end;

      if (CNTVAR ne '' and (CNTVAR=TRTVARN or CNTVAR=BYVAR)) or 
         (TRTVARN ne '' and (TRTVARN=CNTVAR or TRTVARN=BYVAR)) 


         %if "&byvar" ne "" %then %do;
         or (BYVAR ne '' and (BYVAR=TRTVARN or BYVAR=CNTVAR)) 
         %end;

      then do;

         %if "&byvar" ne "" %then %do;
         put 'ER' "ROR: [m_aval_count]: in dataset INDSN=&INDSN, there are duplicates for CNTVAR/ TRTVARN/ &BYVAR combination. " 
         "Please remove these duplicates." ;
         %end;
         %else %do;
         put 'ER' "ROR: [m_aval_count]: in dataset INDSN=&INDSN, there are duplicates for CNTVAR/ TRTVARN combination. " 
         "Please remove these duplicates." ;
         %end;
         put " ";

         call symput('_err','yes');
      end;

   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify when BIGN is empty or missing ***;
   %let checkbig=0;
   data _null_;
      set &bign;
      retain checkbig 0;
      if aval_bign ne . then checkbig=checkbig+aval_bign;
      call symputx('checkbig',checkbig);
   run;

   data _null_;
      if &checkbig=0 then do;
         put 'ER' "ROR: [m_aval_count]: contains empty or missing values for "
             "BIGN in dataset '&bign'. "
             "This may result in missing percentage summaries.";
      end;
   run;

   *** Update the label of BIGN for empty cases ***;
   %if &checkbig=0 %then %do;
      data &bign;
         set &bign;
         if index(aval_bign_label,'(N=') then do;
            aval_bign_label=substr(aval_bign_label,1,
            index(aval_bign_label,'(N=')-1) || '(N=0)';
         end;
      run;
   %end;

   *** TRTVARN+TRTVAR should be the same in all other related datasets. ***;
   *** Check TRTVARN: If TRTVARN in &INDSN has values which are not in any of the BIGNxx datasets ***;
   %if "&INDSN" ne "" and "&BIGN" ne "" %then %do;
      data v_jm_bign1;
         set &bign;
         if &trtvarn = . then 
         &trtvarn = trtvarn;
      run; 

      proc sql;
         create table v_jm_indsn as
         select distinct &TRTVARN from &indsn;

         create table v_jm_bign as
         select distinct &TRTVARN from v_jm_bign1;
      quit;

      proc sort data = v_jm_indsn;
         by &TRTVARN;
      run;

      proc sort data = v_jm_bign;
         by &TRTVARN;
      run;

      data v_jm_trtvarn;
         merge v_jm_indsn (in=A)
               v_jm_bign (in=B);
         by &TRTVARN;
         if (A) and not(B) then do;
            output;
         end;
      run;

      %let trtlist=none;
      data _null_;
         set v_jm_trtvarn;
         curvar = &trtvarn;

         length trtlist $300;
         retain trtlist;

         trtlist = strip(trtlist) || " " || strip(put(&trtvarn,best.));
         *** Check the treatment number only when it is not missing. ***;
         if compress(trtlist) ne '.' then call symputx('trtlist',trtlist);
      run;

      %if "&trtlist" ne "none" %then %do;
         data _null_;
            put 'WAR' "NING: [m_aval_count]: TRTVARN=&TRTVARN should be in at least one BIGNxx dataset. "
            "However, none of the BIGNxx datasets have TRTVARN=[&trtlist.]. Please check TRTVARN.";

            put "NOTE [m_aval_count]: This can sometimes happen due to merging with ADSL resulting in extra "
                "observations without treatment values.";
            put " ";
         run;
      %end;
   %end;

   *** Check TRTVAR in &INDSN is different from TRTVAR in ( BIGNxx, AVAL_SUMxx, AVAL_COUNTxx) for the same TRTVARN ***;
   %let vdatcnt=0;
   data _null_;
      retain vdatcnt 0;
      set sashelp.vstable;
      where libname = "WORK" and (
      index(memname,"BIGN")=1 or
      index(memname,"AVAL_SUM")=1 or
      index(memname,"AVAL_COUNT")=1
      );

      vdatcnt = vdatcnt + 1;
      call symputx(compress('vdat'|| put(vdatcnt,best.)),memname);
      call symputx('vdatcnt',vdatcnt);
   run;
    
   %macro v_jm_trtvar (compdat=);
      *** Only perform this verificaton if optional TRTVAR is specified ***;
      %if "&INDSN" ne "" and "&compdat" ne "" and "&trtvar" ne ""  %then %do;
         *** Identify case where TRTVAR is numeric with format ***;      
         proc contents data = &indsn
            out=v_jm_indsn2 noprint; 
         run; 

         %let trt_num=no;
         data _null_;
            set v_jm_indsn2;
            if upcase(name) = upcase("&trtvar") and type = 1 then do;
               call symputx('trt_num','yes');
               call symputx('trt_fmt',format);
            end;
         run;
               
         *** Standardize user defined variables ***;
         data v_compdat1;
            set &compdat;
            &TRTVARN = trtvarn;
      
            *** Handle character treatment variable ***;
            %if "&trt_num" = "no" %then %do;
            &trtvar = trtvar;
            %end;

            *** Handle numeric treatment variable by assigning format ***;
            %if "&trt_num" = "yes" %then %do;
            &trtvar = trtvarn;
            format &trtvar &trt_fmt..;
            %end;
         run;

         proc sql;
            create table v_jm_indsn as
            select distinct &TRTVARN, &TRTVAR from &indsn;

            create table v_compdat as
            select distinct &TRTVARN, &TRTVAR from v_compdat1;

            create table v_jm_indsn2 as
            select distinct &TRTVAR from &indsn;
         quit;

         proc sort data = v_jm_indsn;
            by &TRTVARN &TRTVAR;
         run;

         proc sort data = v_compdat;
            by &TRTVARN &TRTVAR;
         run;

         data v_jm_trtvarn;
            merge v_jm_indsn (in=A)
                  v_compdat (in=B);
            by &TRTVARN &TRTVAR;
            if (A) and not(B) then do;
               output;
            end;
         run;

         proc sort data = v_jm_trtvarn;
            by &trtvar;
         run;

         %let trtlist=none;
         data _null_;
            set v_jm_trtvarn;
            curvar = &trtvarn;

            length trtlist $300;
            retain trtlist;

            if trtlist = '' then  trtlist = strip(&trtvar);
            else trtlist = strip(trtlist) || ", " || strip(&trtvar);

            call symputx('trtlist',trtlist);
         run;

         proc sort data = v_jm_indsn2;
            by &trtvar;
         run;

         %let trtlist2=none;
         data _null_;
            set v_jm_indsn2;

            length trtlist2 $300;
            retain trtlist2;

            if trtlist2 = '' then  trtlist2 = strip(&trtvar);
            else trtlist2 = strip(trtlist2) || ", " || strip(&trtvar);
            call symputx('trtlist2',trtlist2);
         run;

         proc sort data = &compdat;
            by &trtvar;
         run;

         *** Capture the list of variables for compared dataset ***;
         data _null_;
            set &compdat;

            length trtlist3 $300;
            retain trtlist3;
            if trtlist3 = '' then  trtlist3 = strip(&trtvar);
            else trtlist3 = strip(trtlist3) || ", " || strip(&trtvar);
            call symputx('trtlist3',trtlist3);        
         run;
        
         %if "&trtlist" ne "none" and "&trtlist2" ne "&trtlist3" %then %do;
            data _null_;
               put 'ER' "ROR: [m_aval_count]: TRTVARN+TRTVAR should be the same in all other related datasets. "
               "However, TRTVAR=[&trtlist2.] in INDSN=&INDSN is different from "
               "TRTVAR=[&trtlist3.] in dataset [&compdat].";
               put " ";

               call symput('_err','yes');
            run;
         %end;
      %end;
   %mend v_jm_trtvar;

   %do i = 1 %to &vdatcnt;      
      %v_jm_trtvar(compdat=&&vdat&i);
   %end;
   %if "&_err" = "yes" %then %goto endcheck;
   
   *** Check &AVAL_LABEL was populated: macro will check AVAL_LABEL in other related datasets - AVAL_SUMxx, AVAL_COUNTxx, and if any of them have the same AVAL_LABEL ***;
   %if "&AVAL_LABEL" ne "" %then %do;
      data _null_;
         retain vdatcnt 0;
         set sashelp.vstable;
         where libname = "WORK" and (
         index(memname,"AVAL_SUM")=1 or
         index(memname,"AVAL_COUNT")=1
         );
   
         vdatcnt = vdatcnt + 1;
         call symputx(compress('vdat'|| put(vdatcnt,best.)),memname);
         call symputx('vdatcnt',vdatcnt);
      run;

      *** Verify labels for all datsets ***;
      %do i = 1 %to &vdatcnt
         %let vlabel=no;
         data _null_;
            length aval_label $2000;
            aval_label = ' ';
            set &&vdat&i;
            if aval_label = "&aval_label" then
            call symput('vlabel','yes');
         run;

         data _null_;
            if "&vlabel" = "yes" then do;
               put ' ';
               put 'ER' "ROR: [m_aval_count]: AVAL_LABEL should be used only once across all AVAL_SUMxx and "
               "AVAL_COUNTxx datasets. However, you specified AVAL_LABEL=&AVAL_LABEL, which already "
               "exists in dataset [&&vdat&i]. Please specify a different label in AVAL_LABEL.";
               put " ";

               call symput('_err','yes');
            end;
         run;
      %end;
      %if "&_err" = "yes" %then %goto endcheck;   
   %end;
   %else %do;
      
      *** If &AVAL_LABEL was left blank: macro will check whether label of &VAR exists ***;
      proc contents data = &indsn noprint
         out = v_label;
      run;

      data _null_;
         set v_label;
         if upcase(name) = upcase("&var") and label='' then do;
            put 'ER' "ROR: [m_aval_count]: Please specify macro parameter AVAL_LABEL.";
            put " ";

            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;   
           
   %end;

   *** Macro will check AVAL_LABEL  in other related datasets - AVAL_SUMxx, AVAL_COUNTxx, and if any of them have the same AVAL_LABEL ***;
   %if "&jmvar_label" ne "" and "&AVAL_LABEL" = "" %then %do;
      %let vlabcnt=0;
      data v_label;
         set sashelp.vcolumn;
         where libname = "WORK" and (
         index(upcase(memname),"AVAL_SUM") or
         index(upcase(memname),"AVAL_COUNT")
         );

         length curvar $40;
         retain vlabcnt 0;
         if upcase(name) = "AVAL_LABEL" then do;
            vlabcnt = vlabcnt + 1;
            curvar = compress('vlab' || put(vlabcnt,best.));
            call symputx(curvar,memname);
            call symputx('vlabcnt',vlabcnt);
         end;
      run;

      %do i = 1 %to &vlabcnt;
         data _null_;
            set &&vlab&i;
            if aval_label = "&jmvar_label" then do;
               put 'ER' "ROR: [m_aval_count]: AVAL_LABEL should be used only once across all AVAL_SUMxx and "
                   "AVAL_COUNTxx datasets. Since macro parameter AVAL_LABEL was left blank, macro used label of "
                   "VAR=&VAR and assigned AVAL_LABEL=[&jmvar_label]. However, this AVAL_LABEL already "
                   "exists in dataset [&&vlab&i]. Please specify a different label in AVAL_LABEL.";
               put " ";

               call symput('_err','yes');
            end;
         run;
      %end;
      %if "&_err" = "yes" %then %goto endcheck;   
   %end;

   *** Check BLOCK: if it is not numeric ***;
   %if "&block" ne "" %then %do;
      data _null_;
         v_block = input("&block",best.);
         if v_block = . then do;
            put 'ER' "ROR: [m_aval_count]: Macro parameter BLOCK=&BLOCK should be a number, please correct it.";
            put " ";
            call symput('_err','yes');          
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;   
   %end;

   *** Check BLOCK in other related datasets - AVAL_SUMxx, AVAL_COUNTxx, and if any of them have the same BLOCK ***;
   data _null_;
      if compress("&block") ne '' then do;
         if exist("AVAL_SUM&block") then do;
            put 'ER' "ROR: [m_aval_count]: BLOCK should be used only once across all AVAL_SUMxx "
            "and AVAL_COUNTxx datasets. However, you specified BLOCK=&BLOCK, which already "
            "exists in dataset(s) [AVAL_SUM&block]. Please specify a different block number in BLOCK.";
            put " ";
            call symput('_err','yes');          
         end;
         if exist("AVAL_COUNT&block") then do;
            put 'ER' "ROR: [m_aval_count]: BLOCK should be used only once across all AVAL_SUMxx "
            "and AVAL_COUNTxx datasets. However, you specified BLOCK=&BLOCK, which already "
            "exists in dataset(s) [AVAL_COUNT&block]. Please specify a different block number in BLOCK.";
            put " ";
            call symput('_err','yes');          
         end;
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   


   %if "&fmt" ne "" %then %do;
      *** Check &FMT: does character format $&FMT exist? ***;
      proc sql;
      create table v_fmt
      as select libname, fmtname, source, fmttype
      from dictionary.formats
      where libname = "WORK";
      quit;

      %let fmttype=;
      %let fmtexist=0;
      data _null_;
         set v_fmt;

         origname = fmtname;
         v_fmt = strip(upcase("&fmt"));

         *** Remove any dollar signs ***;
         fmtname = tranwrd(fmtname,'$','');
         fmtname = tranwrd(fmtname,'.','');
         v_fmt = tranwrd(v_fmt,'$','');
         v_fmt = tranwrd(v_fmt,'.','');
         if compress(upcase(fmtname)) = compress(upcase(v_fmt)) then  do;
            call symputx('fmtexist','1');
            if index(origname,'$') then call symputx('fmttype','$');
         end;
      run;
   
      data _null_;
         if &fmtexist = 0 then do;
            put 'ER' "ROR: [m_aval_count]: Character format FMT=&FMT does not exist. " 
            "Please specify proper format in FMT.";
            put " ";
            call symput('_err','yes');          
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;   

      *** Remove extra characters from format name ***;
      data _null_;
         curfmt = "&fmt";
         curfmt = tranwrd(curfmt,'.','');
         curfmt = tranwrd(curfmt,'$','');
         call symputx('fmt2',curfmt);
      run;

      *** Check &FMT: does it assign "-99" as one of its values? ***;
      %***let fmt=vfmt;
      proc format library=work
         cntlout=v_fmt2;
         select &fmttype.&fmt2.;
      run;

      data _null_;
         set v_fmt2;
         if start = "-99" or label="-99" then do;
            put 'ER' "ROR: [m_aval_count]: Character format FMT=&FMT should not assign '-99' to any value. "
            "Reason: This format will be used to assign AVAL_NAMEN to sub-categories of VAR=&VAR.. "
            "However, AVAL_NAMEN=-99 is reserved for totals counts, not sub-category counts -99. Please modify your format &FMT..";
            put " ";
            call symput('_err','yes');          
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;   
 
      *** Check &FMT: does it assign only numbers, negative signs and decimals? ***;
      %let validnum=1;
      data _null_;
         set v_fmt2;
         *** Remove numbers to test ***;
         label = tranwrd(label,'1','');
         label = tranwrd(label,'2','');
         label = tranwrd(label,'3','');
         label = tranwrd(label,'4','');
         label = tranwrd(label,'5','');
         label = tranwrd(label,'6','');
         label = tranwrd(label,'7','');
         label = tranwrd(label,'8','');
         label = tranwrd(label,'9','');
         label = tranwrd(label,'0','');
         label = tranwrd(label,'-','');
         label = tranwrd(label,'.','');
         if compress(label) ne '' and type = 'C' then call symput('validnum','0');
      run;

      data _null_;
         if &validnum = 0 then do;
            put 'ER' "ROR: [m_aval_count]: Character format FMT=&FMT " 
            "should assign only numbers (it will be used to assign " 
            "AVAL_NAMEN to sub-categories of VAR=&VAR.). "
            "Please correct format &FMT..";
            put " ";
            call symput('_err','yes');          
         end;
      run;
         
      %if "&_err" = "yes" %then %goto endcheck;   
   %end;

   *** Check &DEBUG: if it is not Y or N **;
   data _null_;
      debug=compress("&debug");
      if debug ne '' and upcase(debug) not in('Y','N') then do;
         put 'ER' "ROR: [m_aval_count]: DEBUG should be either Y or N. Please specify proper DEBUG.";         
         put " ";
         call symput('_err','yes');          
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   *** Check VERSION: if it contains characters other than numbers or periods ***;
   data _null_;
      version=compress("&version");
      if compress(version) ne '' then do;
         *** Remove numbers and periods to verify ***;
         version = tranwrd(version,'1','');
         version = tranwrd(version,'2','');
         version = tranwrd(version,'3','');
         version = tranwrd(version,'4','');
         version = tranwrd(version,'5','');
         version = tranwrd(version,'6','');
         version = tranwrd(version,'7','');
         version = tranwrd(version,'8','');
         version = tranwrd(version,'9','');
         version = tranwrd(version,'0','');
         version = tranwrd(version,'.','');
         if compress(version) ne '' then do;
            put 'ER' "ROR: [m_aval_count]: VERSION should be a number >0. Please specify proper VERSION.";         
            put " ";
            call symput('_err','yes');          
         end;
      end;
      
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   *** Check &SHOW_PERCENT: if it is not Y or N ***;
   data _null_;
      show_percent=compress("&show_percent");
      if show_percent ne '' and upcase(show_percent) not in('Y','N') then do;
         put 'ER' "ROR: [m_aval_count]: SHOW_PERCENT should be either Y or N. "
         "Please specify proper SHOW_PERCENT.";         
         put " ";
         call symput('_err','yes');          
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check &ZERO_ROW: if it is not Y or N ***;
   data _null_;
      zero_row=compress("&ZERO_ROW");
      if zero_row ne '' and upcase(zero_row) not in('Y','N') then do;
         put 'ER' "ROR: [m_aval_count]: ZERO_ROW should be either Y or N. "
         "Please specify proper ZERO_ROW.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;


   *** Check &SHOW_OVERALL_PERCENT: if it is not Y or N ***;
   data _null_;
      show_overall_percent=compress("&show_overall_percent");
      if show_overall_percent ne '' and upcase(show_overall_percent) not in('Y','N') then do;         
         put 'ER' "ROR: [m_aval_count]: SHOW_OVERALL_PERCENT should be either Y or N. "  
         "Please specify proper SHOW_OVERALL_PERCENT.";
         put " ";
         call symput('_err','yes');          
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   *** Check &ONLY_TOTALS: if it is not Y or N ***;
   data _null_;
      ONLY_TOTALS=compress("&ONLY_TOTALS");
      if ONLY_TOTALS ne '' and upcase(ONLY_TOTALS) not in('Y','N') then do;         
         put 'ER' "ROR: [m_aval_count]: ONLY_TOTALS should be either Y or N. "  
         "Please specify proper ONLY_TOTALS.";
         put " ";
         call symput('_err','yes');          
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   %IF &BYVARFMT. EQ %THEN %DO;
      %PUT "ALERT:I: GROUP FMT IS NOT PASSED TO THE MACRO";
   %END;

   *** Handle case where SECONDARY_WHERE contains double quotes ***;
   data _null_;
      length curwhere $400;
      curwhere = symget('SECONDARY_WHERE');
      if index(curwhere,'"') > 0 then do;
         curwhere=strip(tranwrd(curwhere,'"',"'"));
         call symputx('SECONDARY_WHERE',curwhere);
      end;
   run;

   *** Create a dataset which defines the grouping variable and apply formats ***;
   data &INDSN._&BLOCK.;
      set &INDSN.;
      trtVAR= &TRTVARN.;
      _count=1;

      *** Assign grouping variable ***;
      grpvar=&VAR.;
      length grplabel $200;
      grplabel=VLABEL(&VAR.);      
      box=VLABEL(&VAR.);

      %IF &FMT. NE %THEN %DO;
         FORMAT grpvar &FMT.;
      %END;

      *** Apply treatment format to treatment variable ***;
      format TRTVAR trt.;
   run;

   *** Merge dataset &INDSN with dataset &BIGN (from dataset &BIGN, keep only variables TRTVARN and BIGN_WHERE) ***;
   proc sort data = &INDSN
      out=cur_&indsn;

      %if %upcase("&cntvar") = %upcase("&var") %then %do;
      by  &trtvarn &var;
      %end;
      %else %do;
      by &trtvarn &cntvar &var ;
      %end;
   run;

   *** Set the user specified treatment numeric variable ***;
   data cur_jm_bign2;
      set &BIGN;
      &trtvarn = trtvarn;
   run;

   proc sort data = cur_jm_bign2
      out=cur_&bign;
      by &trtvarn;
   run;

   *** Verify what variables exists in BIGN ***;   
   proc contents data = cur_&bign
      out=v_bign noprint;
   run;

   %let v_where=no;
   %let v_cntvar=no;
   %let v_var=no;
   %let v_jm_trtvar=no;
   data _null_;
      set v_bign;
      if upcase(name) = "BIGN_WHERE" then call symputx('v_where','yes');
      if upcase(name) = "&cntvar" then call symputx('v_cntvar','yes');
      if upcase(name) = "&var" then call symputx('v_var','yes');
      if upcase(name) = "TRTVAR" then call symputx('v_jm_trtvar','yes');
   run;

   %if "&v_jm_trtvar" = "yes" %then %do;
   data cur_&bign;
      set cur_&bign;
      trtvar = TRTVAR;
   run;
   %end;
   PROC SORT data=cur_&bign;
      by    %if "&subgrp" ne "" %then %do;
               &subgrp
            %end;
            &trtvarn;
   run;
   PROC SORT data=cur_&indsn;
      by    %if "&subgrp" ne "" %then %do;
               &subgrp
            %end;
            &trtvarn;
   run;

   data count_prep1;
      merge cur_&bign (keep = &trtvarn 
            %if "&v_where" = "yes" %then %do;
               BIGN_WHERE
            %end;
            %if "&subgrp" ne "" %then %do;
               &subgrp
            %end;
            %if "&v_cntvar" = "yes" %then %do;
               &cntvar
            %end;
            %if "&v_var" = "yes" %then %do;
               &var
            %end;  
            in=B)
            cur_&indsn (in=A);
      by    %if "&subgrp" ne "" %then %do;
               &subgrp
            %end;
            &trtvarn;

      *** Create a local macro variable &BIGN_WHERE, equal to BIGN_WHERE. ***;
      call symputx ('bign_where',bign_where);

      *** Keep only TRTVARN which are in  dataset &INDSN. 
      Note: since we decided *not* to make macro parameter TRTFMT required, 
      we can not produce missing statistics for TRTVARN which are not in &INDSN but are in BIGN. ***;
      length trtvarn 8;
      if (A) then do;
         TRTVARN=&trtvarn;
         output;
      end;
     
   run;

   *** Set where clause to missing if it is ***;
   %if %symexist(BIGN_WHERE) %then %do;
   data _null_;
      length curwhere $200;
      curwhere = strip("&BIGN_WHERE");
      if curwhere = '.' then curwhere = '';
      call symputx('BIGN_WHERE',curwhere);
   run;
   %end;

   *** Subset &INDSN by condition &BIGN_WHERE. ***;
   data count_prep2;
       set count_prep1;
       %if %symexist(BIGN_WHERE) %then %do;
       where &bign_where. ;
       %end;

       *** If &SECONDARY_WHERE is not blank then subset dataset &INDSN by &SECONDARY_WHERE ***;
       *** Enhance check for missing macro variale using LENGTH function ***;
       %if %length(&SECONDARY_WHERE) > 0 %then %do;
          if &SECONDARY_WHERE then output;
       %end;
   run;

   *** If &BYVAR was specified then sort &INDSN by &BYVAR.***;
   %if "&byvar" ne "" %then %do;
      proc sort data = count_prep2;
         by %if "&subgrp" ne "" %then %do;               
            &subgrp
            %end;
            &byvar;
      run;
   %end;

   *** If &BLOCK has decimals then macro will convert decimals to underscores ***;
   data _null_;
      if index("&block",'.') > 0 then do;
         block = tranwrd("&block",'.','_');
         call symputx('block',block);
      end;
   run;

   *** Capture the value of the formats in order to fill in missing values ***;
   %if "&fmt" ne "" %then %do;
      data _null_;
         fmt=strip(upcase("&fmt"));
         call symputx('fmt',fmt);
      run;

      proc format library=work
         cntlout=v_fmt3;
         ***select &fmt;
      run;

      %let mvarcnt=0;
      *** Identify case of multiple BYVAR ***;
      data _null_;
         length m_jm_byvar $200;
         byvar = strip("&byvar");
         if index(byvar," ") then do;
            m_jm_byvar = tranwrd(byvar," ",", ");
            call symputx('m_jm_byvar',m_jm_byvar);

            startpos = 1;
            cnt = 0;
            do i = 1 to length(m_jm_byvar);
               if substr(m_jm_byvar,i,1) = ' ' then do;
                  curvar = substr(m_jm_byvar,startpos,i-startpos-1);
                  cnt = cnt + 1;
                  mvar = compress('mvar' || put(cnt,best.));
                  call symputx(mvar,curvar);
                  startpos = i;
               end;
            end;
            curvar = substr(m_jm_byvar,startpos);
            cnt = cnt + 1;
            mvar = compress('mvar' || put(cnt,best.));
            call symputx(mvar,curvar);
            call symputx('mvarcnt',cnt);
         end;
         else call symputx('m_jm_byvar',byvar);
      run;

      %if "&byvar" ne "" and &mvarcnt = 0 %then %do;
      data fmt_val (keep=&byvar);
         set v_fmt3;
         if fmtname = upcase("&BYVARFMT") then do;
            &byvar=start;
            output;
         end;
      run;
      %end;

      %if "&byvar" ne "" and &mvarcnt > 0 %then %do;
      data fmt_val (keep=&byvar);
         set v_fmt3;
         %do k = 1 %to &mvarcnt;
         if fmtname = upcase("&&mvar&k") then do;
            &&mvar&k = start;
            output;
         end;
         %end;
      run;
      %end; 

      *** Identify all values of trtvarn ***;
      proc sql;
         create table all_trtvarn as 
         select distinct &trtvarn 
         from &indsn;

         %if "&byvar" ne "" %then %do;
         *** Create all possible values to filling missing ***;
         create table allval as
         select &m_jm_byvar, &trtvarn
         from fmt_val, all_trtvarn;
         %end;
      quit;

   %end;
   
   *** Verify the variable type of BIGN_WHERE ***;
   proc contents data = count_prep2 varnum
      out=v_bign_where noprint;
   run;

   %let _vartype=char;
   data _null_;   
      set v_bign_where;
      where upcase(name) = 'BIGN_WHERE';
      if type = 1 then call symputx('_vartype','num');
   run;

   *** Calculate counts for &CNTVAR, &TRTVARN,  &BYVAR, &VAR (all sub-categories), ***;
   *** Final dataset created by macro � will be M_AVAL_COUNT&BLOCK ***;
   data AVAL_COUNT&BLOCK (label="&VAR");
      set count_prep2
      %if "&_vartype" = "num" %then %do;
      (rename=bign_where=_bign_where)
      %end;
      ;

      *** Add logic here to check for BIGN_WHERE type char ***;
      %if "&_vartype" = "num" %then %do;
         length bign_where $200;
         if _bign_where = . then bign_where = '';
         else bign_where = put(_bign_where,best.);
         drop _bign_where;
      %end;
   run;
      
   *** Sort the dataset by key fields and remove duplicates ***;
   PROC SORT DATA=&INDSN._&BLOCK. NODUPKEY;
      BY %if "&subgrp" ne "" %then %do;
            &subgrp
         %end;
         &var &cntvar 
      %if "&byvar" ne "" %then %do;
      &byvar 
      %end;
      &trtvarn;

      *** Enhance check for missing macro variale using LENGTH function ***;
      %if %length(&SECONDARY_WHERE) > 0 %then %do;
      WHERE  &SECONDARY_WHERE.;
      %end;
   RUN;


   %** VAR: check whether it is a char;
   %local VAR_type;
   %let VAR_type=%str();

   proc sql noprint;
      select upcase((type)) into : VAR_type 
         from  sashelp.vcolumn 
            where    libname = "WORK"
               and      upcase(name) = upcase("&VAR")
               and   upcase(memname) = "%upcase(&INDSN)"
      ;
   quit;
   
   %put VAR_type=&VAR_type;

   *** Capture the number of observations from the dataset ***;
   %LET DSID=%SYSFUNC(OPEN(WORK.&INDSN._&BLOCK,IN));
   %LET NOBS=%SYSFUNC(ATTRN(&DSID,NOBS));

   %IF &DSID > 0 %THEN %LET RC=%SYSFUNC(CLOSE(&DSID));

   *** Only perform summary statistics if dataset has values ***;
   %IF &NOBS > 0 %THEN %DO;         
      *** Apply the format if specified ***;
      %if %length(&FMT)>0 %then %do;
          data &indsn;
             set &indsn;

             *** Apply format ***;
             format &VAR. &fmt. ;
          run;
      %end;

      *** Subset by condition &BIGN_WHERE. ***;
      data &INDSN._&BLOCK. ;
         set &INDSN._&BLOCK. ;
         %if "&bign_where" ne "" and "&bign_where" ne "." %then %do;
         where &bign_where. ;
         %end;
      run;
     
      proc sort data = &INDSN._&BLOCK. ;
         BY 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &byvar GRPLABEL;
      run;
    
      *** Identify if variable has format ***;
      proc contents data = &INDSN._&BLOCK.
        out=v_hasfmt noprint;
      run;

      %let hasfmt=no;
      data _null_; 
         set v_hasfmt;
         where upcase(name) = "GRPVAR";
         if format ne '' then call symputx('hasfmt','yes');
      run;

      *** Process case with formated BYVAR ***;
      PROC MEANS DATA = &INDSN._&BLOCK.
         %if %length(&SECONDARY_WHERE) > 0 %then %do;         
         (where = ( &SECONDARY_WHERE )  )
         %end;    
         
         completetypes nway NOPRINT;

         BY
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &byvar GRPLABEL;

         CLASS TRTVAR GRPVAR/MLF 
         %if "&hasfmt" = "yes" %then %do;
         preloadfmt
         %end;
         ;
         VAR _count;
         OUTPUT OUT = count_prep4 (drop=_freq_ ) N=AVAL_COUNT;
      RUN;

      *** Impute the significant ditit ***;
      data _null_;
         SIGD = &SIGD;
         part1 = 4+sigd;
         part2 =sigd;
         sigfmt = strip(put(part1,best.)) || "." || strip(put(part2,best.));
         call symputx('sigfmt',sigfmt);
      run;      

      %if "&aval_label" = "" %then %do;
         proc contents data = &indsn noprint
            out = v_label;
         run;

         data _null_;
            set v_label;
            if upcase(name) = upcase("&var") then do;
               *** Use label of &VAR to produce AVAL_LABEL ***;
               if compress(label) ne '' then do;
                  call symputx('aval_label',label);
                  put " ";
                  put "NOTE [m_aval_count]: Since macro parameter AVAL_LABEL was left blank, macro used label of VAR=&VAR"
                  " and assigned AVAL_LABEL=[" label +(-1) "].";
               end;
               else do;
                  *** if label for &VAR is not available (i.e. it is blank), macro will assign AVAL_LABEL=&VAR ***;
                  call symputx('aval_label',upcase(name));
                  put " ";
                  put "NOTE [m_aval_count]: Since macro parameter AVAL_LABEL was left blank, "
                  "and label of VAR=&VAR is blank as well, macro assigned AVAL_LABEL "
                  "to the name of the variable VAR=&VAR..";
               end;
            end;
         run;
      %end;

      proc format library=work
         cntlout=rfmt;
      run;

      %if "&byvar" ne "" and "&byvarfmt" ne "" %then %do;
      *** Capture all the formats to revert back to original label ***;
      data _null_;
         set rfmt;
         retain fmtcnt 0;
         length byvarfmt $32;
         byvarfmt = upcase("&byvarfmt");
         byvarfmt = compress(tranwrd(byvarfmt,'.',''));
         if upcase(fmtname) = byvarfmt then do;
            fmtcnt = fmtcnt + 1;
            curvar = compress('fmta' || put(fmtcnt,best.));
            call symputx(curvar,label);
            curvar = compress('fmtb' || put(fmtcnt,best.));
            call symputx(curvar,start);
            call symputx('fmtcnt',fmtcnt);
         end;
      run;

      %end;
      
    
      data count_prep4a;
         set count_prep4;
      run;
      
      
      *** Calculate total count if BYVAR is specified ***;
      %if "&byvar" ne "" %then %do;
         data count_prep4b;
            set count_prep4;
            where _type_ in(2,3);
         run;

         proc sort data = count_prep4b;
            by &byvar _type_ trtvar grpvar aval_count;
         run;

         data count_prep4c;
            set count_prep4b;
            by &byvar _type_ trtvar grpvar aval_count;

            retain order 0;
            if _type_ = 2 then AVAL_NAMEN = -99;
            if _type_ = 3 then do;
               *** if first.&trtvarn. then do;
               ***    order = 1;
               *** end;
               *** else do;
               ***    order = order + 1;
               *** end;
               order = order + 1;
               AVAL_NAMEN = order;              
            end;

            
            drop order _type_;
         run;


         data count_prep4;
            set count_prep4c;
         run;
        
      %end;
          
      *** Capture the format order for AVAL_NAMEN ***;
      proc format library=work
         cntlout=v_fmt3;
      run;

      proc sort data = v_fmt3;
         by fmtname start label;
      run;

      data _null_;
         set v_fmt3;
         by fmtname start label;
         curfmt = upcase("&byvarfmt");
         curfmt = tranwrd(curfmt,'.','');

         *** Handle case when no BYVARFMT was specified ***;
         if compress(curfmt) = '' then
         call symputx('namen',"&AVAL_LABEL"); 
 
         if curfmt = fmtname and first.fmtname then 
         call symputx('namen',label);
      run;

      *** Standardize TRTVAR length across both merge inputs. ***;
      *** COUNT_PREP4 and CUR_&BIGN can inherit different TRTVAR lengths
          from different source variables, which causes a BY-variable length warning. ***;
      %local _trtvar_type_count _trtvar_type_bign _trtvar_len_count _trtvar_len_bign
             _trtvar_len _trtvar_fmt_count _trtvar_fmt_bign;
      %let _trtvar_type_count=;
      %let _trtvar_type_bign=;
      %let _trtvar_len_count=;
      %let _trtvar_len_bign=;
      %let _trtvar_fmt_count=;
      %let _trtvar_fmt_bign=;

      proc sql noprint;
         select type, length, format
            into :_trtvar_type_count trimmed,
                 :_trtvar_len_count trimmed,
                 :_trtvar_fmt_count trimmed
         from sashelp.vcolumn
         where libname = 'WORK'
           and memname = 'COUNT_PREP4'
           and upcase(name) = 'TRTVAR';

         select type, length, format
            into :_trtvar_type_bign trimmed,
                 :_trtvar_len_bign trimmed,
                 :_trtvar_fmt_bign trimmed
         from sashelp.vcolumn
         where libname = 'WORK'
           and memname = upcase("CUR_&bign")
           and upcase(name) = 'TRTVAR';
      quit;

      %if %length(%superq(_trtvar_type_count)) > 0 and
          %length(%superq(_trtvar_type_bign)) > 0 and
          %upcase(&_trtvar_type_count) = %upcase(&_trtvar_type_bign) and
          &_trtvar_len_count ne &_trtvar_len_bign %then %do;

         %if &_trtvar_len_count >= &_trtvar_len_bign %then
            %let _trtvar_len=&_trtvar_len_count;
         %else
            %let _trtvar_len=&_trtvar_len_bign;

         data count_prep4;
            %if %upcase(&_trtvar_type_count) = CHAR %then %do;
               length __trtvar_new $&_trtvar_len;
            %end;
            %else %do;
               length __trtvar_new &_trtvar_len;
            %end;
            set count_prep4(rename=(trtvar=__trtvar_old));
            __trtvar_new = __trtvar_old;
            %if %length(%superq(_trtvar_fmt_count)) > 0 %then %do;
               format __trtvar_new &_trtvar_fmt_count;
            %end;
            drop __trtvar_old;
            rename __trtvar_new=trtvar;
         run;

         data cur_&bign;
            %if %upcase(&_trtvar_type_bign) = CHAR %then %do;
               length __trtvar_new $&_trtvar_len;
            %end;
            %else %do;
               length __trtvar_new &_trtvar_len;
            %end;
            set cur_&bign(rename=(trtvar=__trtvar_old));
            __trtvar_new = __trtvar_old;
            %if %length(%superq(_trtvar_fmt_bign)) > 0 %then %do;
               format __trtvar_new &_trtvar_fmt_bign;
            %end;
            drop __trtvar_old;
            rename __trtvar_new=trtvar;
         run;
      %end;

      *** Sort data in order to have group totals appear first for total counts ***;
      proc sort data = count_prep4;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         trtvar grpvar ;
      run;

      proc sort data = cur_&bign;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         trtvar;
      run;
      
      *** Capture the number digits for m_aval_count ***;
      proc sort data = count_prep4
         out = digits (keep=aval_count);
         by aval_count;
      run;

      *** Set default CNTFMT format to 'best.' in event no values are specified ***;
      %let cntfmt=best.;
      data _null_;
         set digits end=eof;
         by aval_count;
         if eof then do;
            digits = ceil(log10(aval_count + 1));
            *** Set default to 1 when missing ***;
            if digits = 0 then digits = 1; 
            cntfmt = put(digits,best.) || ".0";
            call symputx('cntfmt',cntfmt);
         end;
      run;

      *** Verify Variable &byvar1 Type ***;
      data _null_;
         set sashelp.vcolumn;
         where libname = 'WORK' and upcase(memname)='COUNT_PREP4';
         if upcase(name) = upcase("&byvar1") then call symputx('t_jm_byvar1',type);
      run;

      *** Calculate AVAL_COUNTC ***;
      data count_prep5;
         length AVAL_LABEL AVAL_COUNTC AVAL_NAMEC $2000 BLOCK $10 BIGN_WHERE $200;
         merge count_prep4 (in=A)
               cur_&bign (keep= trtvar aval_bign
               %if "&subgrp" ne "" %then %do;
               &subgrp
               %end;
               );
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         trtvar;

         retain namen 0;

         BIGN_WHERE = "&bign_where";
         TRTVARN = input(put(trtvar,$trtc.),best.);

         BLOCK = strip("&BLOCK");
         aval_label = strip(symget('aval_label'));
         if aval_label = '' then aval_label = grplabel;
         %if "&byvar" ne "" %then %do;
            if aval_count = 0 then percent = 0;
            else do;
               if aval_bign = 0 then percent = 0;
               else do;
                  *** Enhance calculation identifying missing values ***;
                  if aval_count = . then percent = 0;
                  else percent = (aval_count/aval_bign)*100;
               end;
            end;

            if upcase("&SHOW_PERCENT") = "N" then AVAL_COUNTC = put(aval_count,&cntfmt.);
            else do;
               if percent = 100 then AVAL_COUNTC = put(aval_count,&cntfmt.) || " (100)";
               else AVAL_COUNTC = put(aval_count,&cntfmt.) || " (" || put(percent,&sigfmt.) || ')';
            end;

            if aval_count = 0 then do;
               aval_countc = put(aval_count,&cntfmt.) ;
            end;
            
            drop percent;

            *** Assign format if specified ***;
            %if "&BYVARFMT" ne "" %then %do;
               *** Assign label with proper BY variable ***;
               if AVAL_NAMEN = -99 then AVAL_NAMEC = strip(put(&byvar., &byvarfmt.));   
               else AVAL_NAMEC = "   " || strip(put(&byvar.,&byvarfmt.)); 
            %end;
            %else %do;
               *** Handle multiple BYVAR ***;
               %if "&byvar1" ne "" %then %do;
                  %if %lowcase("&t_jm_byvar1")="num" %then %do;
                     *** Assign label with proper BY variable ***;
                     if AVAL_NAMEN = -99 then AVAL_NAMEC = strip(put(&byvar1,best.));   
                     else AVAL_NAMEC = "   " || strip(put(&byvar1,best.)); 
                  %end;
                  %else %do;
                     *** Assign label with proper BY variable ***;
                     if AVAL_NAMEN = -99 then do;
                        %if %upcase("&t_jm_byvar1") = "NUM" %then %do;
                        AVAL_NAMEC = strip(put(&byvar1,best.));   
                        %end;
                        %else %do;
                        AVAL_NAMEC = strip(&byvar1);   
                        %end;
                     end;
                     else do;
                        %if %upcase("&t_jm_byvar1") = "NUM" %then %do;
                        AVAL_NAMEC = "   " || strip(put(&byvar1,best.)); 
                        %end;
                        %else %do;
                        AVAL_NAMEC = "   " || strip(&byvar1); 
                        %end;
                     end;
                  %end;
               %end;
               %else %do;
                  *** Assign label with proper BY variable ***;
                  if AVAL_NAMEN = -99 then AVAL_NAMEC = strip(&byvar);   
                  else AVAL_NAMEC = "   " || strip(&byvar); 
               %end;
            %end;

            
         %end;
         %else %do;
            aval_label = symget('AVAL_LABEL');
            if _type_ = 2 then do;
               AVAL_NAMEC = grplabel;
               AVAL_NAMEN = -99;
               if percent = 100 then AVAL_COUNTC = put(aval_count,&cntfmt.) || " (100)";
               else if aval_count = 0 then aval_countc = put(aval_count,&cntfmt.) ;
               else AVAL_COUNTC = put(aval_count,&cntfmt.) || " (" || put(percent,&sigfmt.) || ')';
            end;
            if _type_ = 3 then do;
               AVAL_NAMEC = "   " || grpvar;

               *** Define variable sorting order based on format ***;
               if grpvar = "&namen" then namen=1;
               else namen = namen + 1;
               AVAL_NAMEN = namen;

               if aval_bign = 0 then percent=0;
               else percent = (aval_count/aval_bign)*100;
              
               if percent = 100 then AVAL_COUNTC = put(aval_count,&cntfmt.) || " (100)";
               else if aval_count = 0 then aval_countc = put(aval_count,&cntfmt.) ;
               else AVAL_COUNTC = put(aval_count,&cntfmt.) || " (" || put(percent,&sigfmt.) || ')';
            end;

            *** Only output summary not pertaining to overall accross treatment counts ***;            
            if _type_ = 3 then output;
         %end;

         *** Assign BIGN_WHERE (=&BIGN_WHERE) ***;
         %if "&BIGN_WHERE" ne "" %then %do;
            BIGN_WHERE = "&BIGN_WHERE";
         %end;

         *** Assign SECONDARY_WHERE (=&SECONDARY_WHERE )  ***;
         %if %length(&SECONDARY_WHERE) > 0 %then %do;         
            length SECONDARY_WHERE $200;
            SECONDARY_WHERE = "&SECONDARY_WHERE";
         %end;

         *** Keep the original BYVAR display width after merging on the full treatment label. ***;
         %if "&byvar" ne "" and "&trtvar" ne "" %then %do;
            length __trtvar_new $40;
            __trtvar_new = trtvar;
            drop trtvar;
            rename __trtvar_new=trtvar;
         %end;

         if (A);

         %if "&byvar" = "" %then %do;
         drop _type_ grplabel grpvar namen percent ;
         %end;
         %else %do;
         drop grplabel /*grpvar*/ namen percent ;
         %end;
      run;

      *** Sort the data by treament and then JMAVAL_NAMEN ***;
      proc sort data = count_prep5;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         AVAL_NAMEN AVAL_NAMEC TRTVARN ;
      run;

      *** Generate the final output dataset ***;
      data AVAL_COUNT&BLOCK (label="&VAR");
         length TYPE $20; 
         set count_prep5;
         TYPE = 'COUNT';

         *** Handle case of empty of missing BIGN ***;
         if &checkbig=0 then do;
            aval_countc = tranwrd(aval_countc,'(.)','(No Data)');
            aval_countc = tranwrd(aval_countc,'(0.0)','(No Data)');
         end;
      run;

      *** Update counts if SMALLN is specified ***;
      %if "&smalln" ne "" %then %do;
         *** Handle optional BYVAR if specified ***;
         data _null_;
            *** Default the BY variable to be TRTVARN ***;
            if compress("&byvar") = '' then 
            call symputx('smalln_by',"trtvarn");
            else call symputx('smalln_by',"&byvar trtvarn");*Sy Truong updated this to add TRTVARN to smalln_by on 12/2/2023. Otherwise
                     merging will not be done by trtvarn;
         run;

         *** Merge the Small N with final dataset ***;
         proc sort data = &smalln (keep= &smalln_by aval_smalln)
            out=smalln1;
            by &smalln_by;
         run;

         proc sort data = AVAL_COUNT&BLOCK
            out=final1;
            by &smalln_by;
         run;

         data final2;
            merge smalln1 (in=A)
                  final1 (in=B);
            by &smalln_by;

            *** Re-Calculate counts based upon Small N ***;
            if aval_count = 0 then percent = 0;
            else do;
               if aval_smalln = 0 then percent = 0;
               else percent = (aval_count/aval_smalln)*100;
            end;
            if upcase("&SHOW_PERCENT") = "N" then do;
               AVAL_COUNTC = strip(put(aval_count,best.));
               if aval_count = 0 then aval_countc = "0";
            end;
            else do;
               if percent = 100 then AVAL_COUNTC = put(aval_count,&cntfmt.) || " (100)";
               else AVAL_COUNTC = put(aval_count,&cntfmt.) || " (" || put(percent,&sigfmt.) || ')';
               if aval_count = 0 then aval_countc = put(aval_count,&cntfmt.) ;
            end;
            drop percent;
         run;

         *** Sort by original order ***;
         proc sort data = final2;
            by aval_namen;
         run;

         data _null_;
            set final2;
            *** Hold onto the first value ***;
            if _n_=1 then call symputx('firstval',aval_namec);
         run;

         *** Create the first row to be the count for Small N ***;
         data final3;
            set final2;
            if strip(aval_namec) = strip("&firstval") then do;
               o_namec = aval_namec;
               o_countc = aval_countc;
                
               if index(aval_namec,':') then do;
                  *** Replace number for sorting ***;
                  aval_namec = tranwrd(aval_namec,'1:','0:');
                  aval_namec = substr(aval_namec,1,index(aval_namec,':')+1) || ' n';
                  aval_namen = aval_namen - .5;                                    
                  aval_countc = strip(put(aval_smalln,best.));
                  output;
               end;
               else do;
                  aval_namec = 'n';
                  aval_namen = aval_namen - .5;
                  output;
               end;
               aval_namen = aval_namen + .5;
               aval_namec = o_namec;
               aval_countc = o_countc;
               output;
               drop o_namec o_countc;

            end;
            else output;
            drop aval_smalln ;
         run;

         *** Generate the final output dataset ***;
         data AVAL_COUNT&BLOCK (label="&VAR");
            set final3;

         run;
      %end;

   %END;

   *** ZERO_ROW=Y: if the requested count produced no rows, create one zero row per treatment arm. ***;
   %if %upcase("&ZERO_ROW") = "Y" %then %do;
      %local _zero_dsid _zero_nobs _zero_rc _zero_namec _zero_label;
      %let _zero_nobs=0;
      %let _zero_namec=;
      %let _zero_label=;

      *** Verify whether the current output dataset is empty. ***;
      %let _zero_dsid=%sysfunc(open(WORK.AVAL_COUNT&BLOCK,IN));
      %if &_zero_dsid > 0 %then %do;
         %let _zero_nobs=%sysfunc(attrn(&_zero_dsid,NOBS));
         %let _zero_rc=%sysfunc(close(&_zero_dsid));
      %end;

      %if &_zero_nobs = 0 %then %do;

         *** Capture a display value for AVAL_NAMEC from VAR when one is available. ***;
         data _null_;
            set &INDSN(keep=&VAR);
            length _zero_namec $2000;
            if not missing(&VAR) then do;
               _zero_namec = strip(vvalue(&VAR));
               if not missing(_zero_namec) then do;
                  call symputx('_zero_namec',_zero_namec,'L');
                  stop;
               end;
            end;
         run;

         *** Resolve AVAL_LABEL from the parameter, then fall back to the source variable label/name. ***;
         data _null_;
            set &INDSN(obs=1);
            length _zero_label $2000;
            _zero_label = strip(symget('AVAL_LABEL'));
            if _zero_label = '' then do;
               _zero_label = strip(vlabel(&VAR));
               if _zero_label = '' then _zero_label = upcase("&VAR");
            end;
            call symputx('_zero_label',_zero_label,'L');
            stop;
         run;

         *** Build the treatment-arm template from the original BIGN dataset. ***;
         *** Preserve the BIGN row order so treatment display order is retained. ***;
         *** TRTVARN is taken directly from BIGN and AVAL_NAMEN is assigned 1..N. ***;
         data _zero_trt;
            set &BIGN
               (keep=
                  %if "&SUBGRP" ne "" %then %do;
                     &SUBGRP
                  %end;
                  TRTVARN trtvar);

            retain _zero_order 0;

            %if "&SUBGRP" ne "" %then %do;
               by &SUBGRP;
               if first.&SUBGRP then _zero_order = 0;
            %end;

            _zero_order + 1;
            AVAL_NAMEN = _zero_order;
         run;

         *** Replace the empty result with one zero-count row for each treatment arm. ***;
         data AVAL_COUNT&BLOCK (label="&VAR");
            length TYPE $20
                   AVAL_LABEL AVAL_COUNTC AVAL_NAMEC $2000
                   BLOCK $10
                   BIGN_WHERE SECONDARY_WHERE $200;
            set _zero_trt;

            TYPE = 'COUNT';
            AVAL_LABEL = symget('_zero_label');
            AVAL_COUNTC = '0';
            AVAL_NAMEC = symget('_zero_namec');
            BLOCK = strip("&BLOCK");
            BIGN_WHERE = symget('BIGN_WHERE');
            AVAL_COUNT = 0;
            AVAL_BIGN = 0;

            *** TRTVARN is retained from BIGN so every treatment arm has its proper unique ID. ***;
            *** AVAL_NAMEN is retained from _ZERO_TRT as the sequential display order 1..N. ***;
            SECONDARY_WHERE = symget('SECONDARY_WHERE');

            drop _zero_order;
         run;

         %put NOTE: [aval_count] ZERO_ROW=Y created zero-count rows for all treatment arms in AVAL_COUNT&BLOCK..;
      %end;
   %end;

   *** Mark the end of parameter checking ***;
   %endcheck:

   *** Clean up WORK library datasets unless the debug option is specified ***;
   %if "&debug" = "N" or %upcase("&debug") = "NO" %then %do;
      %let datcnt=0;
      data _null_;
         *** Updated this WORK area datasets to 9000 rather than 3000 in length ***;
         length curvar $20 prevdat $9000;
         retain datcnt 0;
         set sashelp.vstable;
         where upcase(libname) = 'WORK';
         prevdat = " " || upcase("AVAL_COUNT&BLOCK") || " " || upcase("add_alldata_&block") || " " || strip(symget('_work_datasets')) || " " ;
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
%mend M_AVAL_COUNT;


