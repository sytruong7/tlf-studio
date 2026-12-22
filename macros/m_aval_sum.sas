/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_AVAL_SUM.SAS
 * DESCRIPTION:       Macro will calculate summary statistics for a variable and 
 *                    output them to dataset AVAL_SUMxx. Structure will be 
 *                    1 row per variable/trt number/by-variables.
 * DATA SETS USED:    - BIGNxx
 *                    - Dataset containing variables for which summary statistics 
 *                      will be calculated
 * Parameter: INDSN (req) - Input SAS dataset name  (i.e. ADSL)
 *                    should have vars: &CNTVAR &VAR &TRTVARN 
 *                    optional: &TRTVAR &BYVAR 
 *            CNTVAR (opt) - Primay Key, such as Subject Identifiers: USUBJID, SUBJID. (default: USUBJID)                
 *            BIGN (opt) - Dataset for the BIGN/Denominator.
 *            SECONDARY_WHERE (opt) - Condition by which &INDSN will be subset. (i.e. TRTN=2)            
 *            VAR (req) - Numeric variable for which macro will produce summary statistics.
 *            AVAL_LABEL (opt) - Label of the Analysis Value for Display. 
 *            BYVAR (opt) - By-Variables to define By-Value summaries, separated by spaces. (i.e. PERCAT)    
 *            BYVARFMT (opt) - Format applied to grouping variable  (i.e. PERF.)           
 *            BLOCK (req) - Output dataset name containing grouping variables (i.e. PEROUT)
 *            TRTVARN (req) - Treatment variable name  (i.e. TRTN)                         
 *            TRTVAR (opt) - Character equivalent of &TRTVARN. (i.e. TRTNC)
 *            ALPHA (opt) - Alpha for LCLM and UCLM (i.e. 95% CI for Mean). (Default 0.5)
 *            CAP_3DEC (req) - Will decimals for all summary statistics be capped at 3? Y/YES or N/NO. (default: Y)
 *            SIGD (opt) - Significant Digits for the Decimal Precision Of Min/Max (i.e. 0, 1, 2 or 3)
 *            SIGD_BYVAR (opt) - Variable from &BYVAR which Decimal Precision Of Min/Max (i.e. &SIGD) will be calculated 
 *            DEBUG (opt) Debug options invoked (Y or N). Default value: N. 
 *            VERSION (req) - Version of the macro. Default value: 1.0
 *            PKADA_PRECISION = option to apply the PK/ADA precision rules (i.e. Y, default N),
 *            FMT - format for variable VAR 
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_AVAL_SUM (INDSN=, CNTVAR=USUBJID, BIGN=, SECONDARY_WHERE=, VAR=, AVAL_LABEL=, 
                    BYVAR=, BYVARFMT=, BLOCK=, TRTVARN=, TRTVAR=, ALPHA=0.05, CAP_3DEC=Y, 
                    SIGD=, SIGD_BYVAR=, DEBUG=N, VERSION=1.0,PKADA_PRECISION=N, 
                    FMT=);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN PROCESSED - &INDSN.";
      PUT "ALERT:I: CNTVAR PROCESSED - &CNTVAR.";
      PUT "ALERT:I: BIGN PROCESSED - &BIGN.";
      SECONDARY_WHERE=symget('SECONDARY_WHERE');
      PUT "ALERT:I: SECONDARY_WHERE PROCESSED - " SECONDARY_WHERE;
      PUT "ALERT:I: VAR PROCESSED - &VAR.";
      PUT "ALERT:I: AVAL_LABEL PROCESSED - &AVAL_LABEL.";
      PUT "ALERT:I: BYVAR PROCESSED - &BYVAR.";
      PUT "ALERT:I: BYVARFMT PROCESSED - &BYVARFMT.";
      PUT "ALERT:I: BLOCK PROCESSED - &BLOCK.";
      PUT "ALERT:I: TRTVARN PROCESSED - &TRTVARN.";
      PUT "ALERT:I: TRTVAR PROCESSED - &TRTVAR.";
      PUT "ALERT:I: ALPHA PROCESSED - &ALPHA.";
      PUT "ALERT:I: CAP_3DEC PROCESSED - &CAP_3DEC.";
      PUT "ALERT:I: SIGD PROCESSED - &SIGD.";
      PUT "ALERT:I: SIGD_BYVAR PROCESSED - &SIGD_BYVAR.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      PUT "ALERT:I: PKADA_PRECISION PROCESSED - &PKADA_PRECISION.";
      PUT "ALERT:I: FMT PROCESSED - &FMT.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_AVAL_SUM] is currently running macro %m_aval_sum version 1.0.';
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

   *** Capture variables to be added to AVAL_ALLDATA ***;
   data add_alldata_&block;
      length VAR SECONDARY_WHERE SIGD BYVAR SUBGRP $200 block $10;
      VAR = strip(symget('VAR'));
      SECONDARY_WHERE=strip(symget('SECONDARY_WHERE'));
      SIGD=strip(symget('SIGD'));
      BYVAR=strip(symget('BYVAR'));
      %if %SYMEXIST(SUBGRP) %then %do;
      SUBGRP=strip(symget('SUBGRP'));
      %end;
      %else %do;
      SUBGRP="";
      %end;
      block=strip(symget('block'));
   run;

   %*include "C:\path\to\study\REPORT_DEFAULTS.SAS";
   *** hold onto original sigd ***;
   %global o_jm_sigd;
   %let o_jm_sigd=&sigd;

   *** Verify if a macro variable for reporting attributes exists ***;
   %let _err=no;
   data _null_;
      %if %symexist(_default_box)= 0 or 
          %symexist(_default_twips)= 0 or 
          %symexist(_DEFAULT_SPAN_HEAD)= 0 %then %do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] is missing default reporting attributes such as Box, Twips or Spanning Header. "
             "This is defined thru macro variables: _DEFAULT_BOX, _DEFAULT_TWIPS and _DEFAULT_SPAN_HEAD. " 
             "Update the autoexec.sas to include the REPORT_DEFAULTS.SAS program which define this.";
         put " ";
         call symput('_err','yes');
      %end;
   run;
   
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether all required parameters (INDSN,  CNTVAR, BIGN, VAR, SHOW_PERCENT, 
       SIGD, BLOCK, TRTVARN, DEBUG, VERSION) are not missing. ***;
   %let _err=no;
   data _null_;
      if compress("&INDSN") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter INDSN is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&CNTVAR") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter CNTVAR is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&VAR") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter VAR is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&BLOCK") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter BLOCK is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&TRTVARN") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter TRTVARN is required. Please specify it.";
         put " ";
         call symput('_err','yes');
      end;
      if compress("&CAP_3DEC") = "" then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Macro parameter CAP_3DEC is required. Please specify it.";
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
         put 'WAR' "NING:[m_aval_sum] contains an empty input dataset for: &indsn..";
         put ' ';
         call symputx('_err','yes');            
         call symputx('_empty','yes');            
      end;     
   run;

   *** Handle empty datasets by generating a "no record" entry for reporting purposes. ***;
   %if "&_empty" = "yes" %then %do;
      data aval_sum&BLOCK. (label="&VAR");
         length CIC MEANSTDC MEANSTDERRC PREC_DECM Q1C_Q3C
                RANGEC MEDIANC LCLMC MAXC MEANC MINC
                NC Q1C Q3C STDC STDERRC UCLMC $200;
         block = "&block";
         type = 'SUMMARY';
         *** Blank out character statistics due to missing input data according to spec ***;
         CIC = 'na, na';
         MEANSTDC = 'na (na)';
         MEANSTDERRC = 'na (na)';
         PREC_DECM = 'na';
         Q1C_Q3C = 'na, na';
         RANGEC = 'na, na';
         MEDIANC = 'na';

         *** Set numeric statistics to zero and character statistics to na for missing input data ***;
         LCLM = 0;
         LCLMC = 'na';
         MAX = 0;
         MAXC = 'na';
         MEAN = 0;
         MEANC = 'na';
         MEAN_ROUND = 0;
         MEDIAN = 0;
         MIN = 0;
         MINC = 'na';
         MIN_ROUND = 0;
         N = 0;
         NC = '0';
         Q1 = 0;
         Q3 = 0;
         Q1C = 'na';
         Q3C = 'na';
         STD = 0;
         STDC = 'na';
         STDERR = 0;
         STDERRC = 'na';
         STD_ROUND = 0;
         UCLM = 0;
         UCLMC = 'na';
      run;
   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   data _null_;
      if upcase(compress("&DEBUG")) not in ("Y","N") then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] DEBUG should be either Y or N. Please specify proper DEBUG.";
         put " ";
         call symput('_err','yes');
      end;

      *** Verify if it contains characters other than numbers or periods ***;
      o_JM_VERSION = strip("&VERSION");
      JM_VERSION = strip("&VERSION");
      JM_VERSION = tranwrd(JM_VERSION,'1','');
      JM_VERSION = tranwrd(JM_VERSION,'2','');
      JM_VERSION = tranwrd(JM_VERSION,'3','');
      JM_VERSION = tranwrd(JM_VERSION,'4','');
      JM_VERSION = tranwrd(JM_VERSION,'5','');
      JM_VERSION = tranwrd(JM_VERSION,'6','');
      JM_VERSION = tranwrd(JM_VERSION,'7','');
      JM_VERSION = tranwrd(JM_VERSION,'8','');
      JM_VERSION = tranwrd(JM_VERSION,'9','');
      JM_VERSION = tranwrd(JM_VERSION,'0','');
      JM_VERSION = tranwrd(JM_VERSION,'.','');

      if compress(jm_version) ne '' then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] VERSION should be a number > 0. Please specify proper VERSION.";
         put " ";
         call symput('_err','yes');
      end;
      else do;
         version = input(o_JM_VERSION,best.);
         if version <=0 then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] VERSION should be a number > 0. Please specify proper VERSION.";
         put " ";
         call symput('_err','yes');
         end;
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &INDSN exists ***;
   data _null_;
      if exist("&indsn") = 0 then do;
         put 'ER' "ROR: [M_AVAL_SUM]: Dataset INDSN = &INDSN does not exist. " 
         "Please specify proper dataset in INDSN parameter.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** BYVAR=&BYVAR: check whether variables are separated only by blanks. If not, issue er ror message. ***;
   proc contents data = &INDSN
      out=v_jm_indsn noprint;
   run;

   *** Verify if JMVAR has a label and is numeric ***;
   data _null_;
      set v_jm_indsn;
      length allvars $20000;
      retain allvars;
      allvars = strip(upcase(name)) || " " || allvars;
      call symputx('allvars',allvars);

      if upcase(name) = upcase("&var") then 
      call symputx('jmvar_label',label);

      if upcase(name) = upcase("&var") and type = 2 then do;
         put ' ';
         put "ER" "ROR:[M_AVAL_SUM] Variable VAR='&VAR.' in dataset INDSN='&INDSN.' should "
             "be numeric, please correct it.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   %if "&byvar" ne "" %then %do;
      data _null_;
         length allvars $20000;
         allvars = strip(upcase(symget('allvars')));
         byvar = upcase(strip("&byvar"));
         if index(allvars,byvar) = 0 then do;
            if length(compress(byvar)) ne length(byvar) then do;
               space = index(byvar,' ');
               do while (space > 0 );               
                  curvar = strip(substr(byvar,1,space));
                  byvar = substr(byvar,space+1);
                  space = index(byvar,' ');
                  if byvar='' then space=0;
                  test = index(allvars,curvar);
                  if index(allvars,compress(curvar)) = 0 then do;
                     put ' ';
                     put 'ER' "ROR: [M_AVAL_SUM]: Variables in BYVAR=&BYVAR " 
                         "should be separated only by blanks/spaces. Please specify proper BYVAR.";
                     put " ";
                     call symput('_err','yes');
                     space=0;
                  end;
               end;
            end;
         end;
      run;


      *** Check &BYVAR: &BYVAR should be the same in all other related datasets (AVAL_COUNTxx, AVAL_SUMxx) ***;
      %let e_byvar=no;
      data _null_;
         *** Check existince of previously defined BYVAR **;
         if exist('work.e_byvar') = 1 then 
         call symputx('e_byvar','yes');
      run; 

      *** Initialize datablock ***;
      %let datablock=;
      %if "&e_byvar" = "no" %then %do;
         data e_byvar (keep=&byvar datablock);
            set &indsn;
            length datablock $100;
            datablock = "AVAL_SUM&BLOCK.";
         run;
      %end;
      %else %do;
         *** Verify if the current BYVAR is the same as previously defined ***;
         proc sort data = e_byvar nodupkey;
            by &byvar;
         run;
           
         proc sort data = &indsn
            out=v_byvar nodupkey;
            by &byvar;
         run;

         %let same_prev=yes;
         data _null_; 
            length datablock $100;

            merge e_byvar (keep=datablock &byvar in=A)
                  v_byvar (in=B);
            by &byvar;

            if (A) and not(B) then do;
               call symputx('same_prev','no');
               call symputx('datablock',datablock);
            end; 
         run;

         *** Append new BYVAR ***;
         data e_byvar;
            set e_byvar
                v_byvar;
         run;

         data _null_;
            if "&same_prev" = "no" then do;
            put ' ';
            put 'ER' "ROR: [M_AVAL_SUM]: BYVAR=&BYVAR should be the same in all related datasets - "
                "AVAL_COUNTxx, AVAL_SUMxx. You declared BYVAR=&BYVAR, but in dataset "
                "[&datablock.]. "
                "Please make BYVAR consistent across all "
                "AVAL_COUNTxx, AVAL_SUMxx datasets. ";
            put " ";
            call symput('_err','yes');
            end;
         run;
      %end;

   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &BIGN exists ***;
   data _null_;
      if exist("&bign") = 0 then do;
         put 'ER' 'ROR: [M_AVAL_SUM]: Dataset BIGN = &BIGN does not exist. ' 
         "Please specify proper dataset in BIGN parameter.";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether SECONDARY_WHERE contains words IF or WHERE, or starts with parentheses. ***;
   data _null_;
      length v_where $200;
      v_where=upcase(strip(symget('SECONDARY_WHERE')));
      if index(v_where,"IF ") > 0 or
         index(v_where,"WHERE ") > 0 or
         index(v_where,"WHERE(") > 0 or
         substr(v_where,1,1) = '(' then do;

         put 'ER' "ROR: [M_AVAL_SUM]: Macro parameter SECONDARY_WHERE should not contain IF or WHERE, "
         "and should not start with parentheses. Please remove them." ;
         put " ";

         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check whether dataset &INDSN has the following variables: &CNTVAR, &TRTVARN, &BYVAR (if it was specified), &VAR. ***;
   data _null_;
      length CNTVAR TRTVARN VAR allvars $20000;
      CNTVAR=compress(upcase(symget('CNTVAR')));
      TRTVARN=compress(upcase(symget('TRTVARN')));
      VAR=compress(upcase(symget('VAR')));
      allvars = strip(symget('allvars'));
      if index(allvars,compress(CNTVAR)) = 0 and CNTVAR ne '' then do;
         put 'ER' "ROR: [M_AVAL_SUM]: " cntvar= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable CNTVAR to "
         " dataset INDSN=&INDSN..  ";
         put " ";
         call symput('_err','yes');
      end;
      if index(allvars,compress(TRTVARN)) = 0 and TRTVARN ne '' then do;
         put 'ER' "ROR: [M_AVAL_SUM]: " trtvarn= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable TRTVARN to "
         " dataset INDSN=&INDSN..  ";
         put " ";

         call symput('_err','yes');
      end;

      %if "&byvar" ne "" %then %do;
      byvar = strip(upcase("&byvar"));

      *** Handle single valriable ***;
      if byvar = compress(byvar) then do;
         if index(allvars,compress(BYVAR)) = 0 and BYVAR ne '' then do;
            put 'ER' "ROR: [M_AVAL_SUM]: " byvar= "is not in dataset INDSN=&INDSN.." 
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
               put 'ER' "ROR: [M_AVAL_SUM]: " curvar "is not in dataset INDSN=&INDSN.." 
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
         put 'ER' "ROR: [M_AVAL_SUM]: " var= "is not in dataset INDSN=&INDSN.." 
         " This variable is needed in order for macro to work properly. Please add variable VAR to "
         "dataset INDSN=&INDSN..  ";
         put " ";
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if subgroup (SUBGRP) was applied in BIGN ***;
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
         set &v_bign;

         %local dsid vnum;
         %let vnum=0;
         %let dsid = %sysfunc(open(&v_bign));
         %if &dsid %then %do;
            %let vnum = %sysfunc(varnum(&dsid,SUBGRP)); 
            %let dsid = %sysfunc(close(&dsid));
         %end;

         *** Only apply verification if the variable SUBGRP exists ***;
         %if &vnum ne 0 %then %do;
            if subgrp ne '' then call symputx('subgrp',subgrp);
         %end;
      run;
      %put NOTE: The SUBGRP dataset is: &SUBGRP;
   %end;

   *** Check whether dataset &INDSN has any duplicates for &CNTVAR/ &TRTVARN/ &BYVAR combination. ***;
   data _null_;
      CNTVAR=compress(upcase("&CNTVAR"));
      TRTVARN=compress(upcase("&TRTVARN"));

      %if "&byvar" ne "" %then %do;
      BYVAR=compress(upcase("&BYVAR"));
      %end;

      if (CNTVAR ne '' and (CNTVAR=TRTVARN 
         %if "&byvar" ne "" %then %do;
         or CNTVAR=BYVAR
         %end;
         )) or 
         (TRTVARN ne '' and (TRTVARN=CNTVAR 
         %if "&byvar" ne "" %then %do;
         or TRTVARN=BYVAR
         %end;
         )) 

         %if "&byvar" ne "" %then %do;
         or (BYVAR ne '' and (BYVAR=TRTVARN or BYVAR=CNTVAR)) 
         %end;

      then do;

         %if "&byvar" ne "" %then %do;
         put 'ER' "ROR: [M_AVAL_SUM]: in dataset INDSN=&INDSN, there are duplicates for CNTVAR/ "
         " TRTVARN/ &BYVAR combination. Please remove these duplicates." ;
         put " " ;
         %end;
         %else %do;
         put 'ER' "ROR: [M_AVAL_SUM]: in dataset INDSN=&INDSN, there are duplicates for CNTVAR/ "
         "TRTVARN combination. Please remove these duplicates." ;
         %end;
         put " ";

         call symput('_err','yes');
      end;

   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** TRTVARN+TRTVAR should be the same in all other related datasets. ***;
   *** Check TRTVARN: If TRTVARN in &INDSN has values which are not in any of the BIGNxx datasets ***;
   %if "&INDSN" ne "" and "&BIGN" ne "" %then %do;
      proc sql;
         create table v_jm_indsn as
         select distinct &TRTVARN from &indsn;

         create table v_jm_bign as
         select distinct &TRTVARN from &bign;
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
         if (A) and not(B) then output;
      run;

      %let trtlist=none;
      data _null_;
         set v_jm_trtvarn;
         curvar = &trtvarn;

         length trtlist $300;
         retain trtlist;

         trtlist = strip(trtlist) || " " || strip(put(&trtvarn,best.));
         call symputx('trtlist',trtlist);
      run;     

      %if "&trtlist" ne "none" %then %do;
         data _null_;
            put 'ER' "ROR: [M_AVAL_SUM]: TRTVARN=&TRTVARN should be in at least one BIGNxx dataset. "
            "However, none of the BIGNxx datasets have TRTVARN=[&trtlist.]. Please check TRTVARN.";

            call symput('_err','yes');
            put " ";

         run;
         %if "&_err" = "yes" %then %goto endcheck;
      %end;

   %end;

  *** Check TRTVAR in &INDSN is different from TRTVAR in (BIGNxx, AVAL_SUMxx) for the same TRTVARN ***;
  %let vdatcnt=0;
  data _null_;
     retain vdatcnt 0;
     set sashelp.vstable;
     where libname = "WORK" and (
     index(upcase(memname),"BIGN")=1 or
     index(upcase(memname),"AVAL_SUM")=1 or
     index(upcase(memname),"AVAL_COUNT")=1
     );

     vdatcnt = vdatcnt + 1;
     call symputx(compress('vdat'|| put(vdatcnt,best.)),memname);
     call symputx('vdatcnt',vdatcnt);
  run;
   
  %macro v_jm_trtvar (compdat=);
  *** Only perform this verificaton if optional TRTVAR is specified ***;
  %if "&INDSN" ne "" and "&compdat" ne "" and "&trtvar" ne ""  %then %do;
      *** Create original varaibles if not created ***;
      proc contents data = &compdat noprint
         out=_&compdat;
      run;

      %let varexist=no;
      data _null_;
         set _&compdat;
         if upcase(name) = upcase("&trtvar") then 
         call symput('varexist','yes');
      run;

      %if "&varexist" = "no" %then %do;
         data &compdat;
            set &compdat;
            &trtvar = TRTVAR;
            &trtvarn = TRTVARN;
         run;
      %end;
      
      proc sql;
         *** 1) Create V_JM_INDSN ***;
         create table v_jm_indsn as
         select distinct &TRTVARN, &TRTVAR from &indsn;

         *** 2) Create V_COMPDAT ***;
         create table v_compdat as
         select distinct &TRTVARN, &TRTVAR from &compdat;

         *** 3) Create V_JM_INDSN2 ***;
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
         if (A) and not(B) then output;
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

      %let trtlist2=none;
      data _null_;
         set v_jm_indsn2;

         length trtlist2 $300;
         retain trtlist2;

         if trtlist2 = '' then  trtlist2 = strip(&trtvar);
         else trtlist2 = strip(trtlist2) || ", " || strip(&trtvar);
         call symputx('trtlist2',trtlist2);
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
     
      %if "&trtlist" ne "none" %then %do;
         data _null_;
            put 'ER' "ROR: [M_AVAL_SUM]: TRTVARN+TRTVAR should be the same in all other related datasets. "
            "However, TRTVAR=[&trtlist2.] in INDSN=&INDSN is different from "
            "TRTVAR=[&trtlist3.] in dataset [&compdat].";
            put " ";

            call symput('_err','yes');
         run;
      %end;

   %end;
   %mend v_jm_trtvar;

   %if "&_err" = "yes" %then %goto endcheck;


   %do i = 1 %to &vdatcnt;      
      %v_jm_trtvar(compdat=&&vdat&i);
   %end;
   %if "&_err" = "yes" %then %goto endcheck;
   
   *** Check &AVAL_LABEL was populated: macro will check AVAL_LABEL in other related datasets - AVAL_SUMxx, AVAL_SUMxx, and if any of them have the same AVAL_LABEL ***;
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
         %let dsid = %sysfunc(open(&&vdat&i));
         data _null_;
            %if %sysfunc(varnum(&dsid,AVAL_LABEL)) %then %do;
               set &&vdat&i;
               if aval_label = "&aval_label" then
               call symput('vlabel','yes');
            %end;
         run;
         %let rc = %sysfunc(close(&dsid));

         data _null_;
            if "&vlabel" = "yes" then do;
               put ' ';
               put 'WAR' "NING: [M_AVAL_SUM]: AVAL_LABEL should be used only once across all AVAL_SUMxx and "
               "AVAL_COUNTxx datasets. However, you specified AVAL_LABEL='&AVAL_LABEL.', which already "
               "exists in dataset(s) [&&vdat&i]. Please specify a different label in AVAL_LABEL.";
               put " ";
               *** call symput('_err','yes');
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
            put 'ER' "ROR: [M_AVAL_SUM]: Please specify macro parameter AVAL_LABEL.";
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
               put 'WAR' "NING: [M_AVAL_SUM]: AVAL_LABEL should be used only once across all AVAL_SUMxx and "
                   "AVAL_SUMxx datasets. Since macro parameter AVAL_LABEL was left blank, macro used label of "
                   "VAR=&VAR and assigned AVAL_LABEL=[&jmvar_label]. However, this AVAL_LABEL already "
                   "exists in dataset [&&vlab&i]. Please specify a different label in AVAL_LABEL.";
               put " ";

               *** call symput('_err','yes');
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
            put 'ER' "ROR: [M_AVAL_SUM]: Macro parameter BLOCK='&BLOCK.' should be a number, please correct it.";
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
            put 'ER' "ROR: [M_AVAL_SUM]: BLOCK should be used only once across all AVAL_SUMxx "
            "and AVAL_COUNTxx datasets. However, you specified BLOCK=&BLOCK, which already "
            "exists in dataset(s) [AVAL_SUM&block]. Please specify a different block number in BLOCK.";
            put " ";
            call symput('_err','yes');          
         end;
         if exist("AVAL_COUNT&block") then do;
            put 'ER' "ROR: [M_AVAL_SUM]: BLOCK should be used only once across all AVAL_SUMxx "
            "and AVAL_COUNTxx datasets. However, you specified BLOCK=&BLOCK, which already "
            "exists in dataset(s) [AVAL_SUM&block]. Please specify a different block number in BLOCK.";
            put " ";
            call symput('_err','yes');          
         end;
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   
   %if "&ALPHA" ne "" %then %do;
      data _null_;
         alpha = input("&ALPHA",best.);
         if alpha < 0 or alpha > 1 then do;
           put 'ER' "ROR: [M_AVAL_SUM]: ALPHA should be a number between 0 and 1. Please specify proper ALPHA.";
           put " ";
           call symput('_err','yes');          
         end;
      run;
   %end;
   %if "&_err" = "yes" %then %goto endcheck;   

   data _null_;
      length cap_3dec_norm $3;
      cap_3dec_norm = upcase(strip("&CAP_3DEC"));

      if cap_3dec_norm not in("Y","YES","N","NO") then do;
         put 'ER' "ROR: [M_AVAL_SUM]: CAP_3DEC should be Y/YES or N/NO. Please specify proper CAP_3DEC.";
         put " ";
         call symput('_err','yes');          
      end;
      else do;
         if cap_3dec_norm = "YES" then cap_3dec_norm = "Y";
         else if cap_3dec_norm = "NO" then cap_3dec_norm = "N";

         *** Normalize CAP_3DEC so downstream checks handle mixed casing and YES/NO consistently ***;
         call symputx('CAP_3DEC', cap_3dec_norm);
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   %if "&CAP_3DEC" = "Y" and "&SIGD" ne "" %then %do;
      data _null_;
         JM_SIGD = strip("&SIGD");
         if JM_SIGD not in ("0" "1" "2" "3") then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Macro parameter CAP_3DEC = Y, which means that decimals for all "
            "summary statistics will be capped at 3. Therefore, please specify either 0 <= SIGD <= 3 , or "
            "CAP_3DEC = N.";
            put " ";
            call symput('_err','yes');          
         end;

         sigd = input(jm_sigd,best.);
         if int(sigd) ne sigd or sigd < 0 then do;
            put 'ER' "ROR: [M_AVAL_SUM]: SIGD should be an integer >=0. Please specify proper SIGD. ";
            put " ";
            call symput('_err','yes');          
         end;
      run;
   %end;
   %if "&_err" = "yes" %then %goto endcheck;   

   data _null_;
      if "&SIGD" ne "" and "&SIGD_BYVAR" ne "" then do;
         put 'ER' "ROR: [M_AVAL_SUM] Either SIGD_BYVAR should be specified or SIGD - but not both. ";
         put " ";
         call symput('_err','yes');          
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;   
 
   %if "&SIGD_BYVAR" ne "" %then %do;
      data _null_;
         SIGD_BYVAR=upcase(strip("&SIGD_BYVAR"));
         if compress(SIGD_BYVAR) ne SIGD_BYVAR then do;
            put 'ER' "ROR: [M_AVAL_SUM]: SIGD_BYVAR should have only 1 variable name. Please specify proper "
            "variable name. If you do need more than 1 variable name in SIGD_BYVAR, please create a new "
            "variable name (with 2+ variables concatenated).";
            put " ";
            call symput('_err','yes');          
         end;
         BYVAR=upcase("&BYVAR");
         if index(BYVAR,SIGD_BYVAR) = 0 then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Variable SIGD_BYVAR=&SIGD_BYVAR should be a part of "
            "BYVAR=&BYVAR.. Please specify proper SIGD_BYVAR and BYVAR.";
            put " ";
            call symput('_err','yes');          
         end;
      run;
   %end;
   %if "&_err" = "yes" %then %goto endcheck;   

   %if "&fmt" ne "" %then %do;
      *** Check &FMT: does character format $&FMT exist? ***;
      proc sql;
      create table v_fmt
      as select libname, fmtname, source, fmttype
      from dictionary.formats
      where libname = "WORK";
      quit;

      %let fmtexist=0;
      data _null_;
         set v_fmt;
         *** Remove any dollar signs ***;
         fmtname = tranwrd(fmtname,'$','');
         cfmtname=upcase("&fmt");
         cfmtname = tranwrd(cfmtname,'$','');
         if upcase(fmtname) = upcase(cfmtname) then 
         call symputx('fmtexist','1');
      run;

      data _null_;
         if &fmtexist = 0 then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Character format FMT=&FMT does not exist. " 
            "Please specify proper format in FMT.";
            put " ";
            call symput('_err','yes');          
         end;
      run;
      
      %if "&_err" = "yes" %then %goto endcheck;   
   %end;

   *** If &BYVAR is populated but &BYVARFMT is not populated, check whether user associated formats to var-s in &BYVAR prior to running this macro ***;
   %if "&byvar" ne "" and "&BYVARFMT" ne "" %then %do;
      proc contents data = &indsn 
         out=v_byvarfmt noprint;
      run;
       
      %let infmt=no;
      %let associate=no;
      data _null_;
         set v_byvarfmt ;
         length nofmt $200;
         retain nofmt;
         if upcase(format) = upcase("&byvarfmt") 
         then call symputx('associate',name);
         if format = '' then do;
            if nofmt = '' then nofmt = trim(name);
            else nofmt = trim(nofmt) || ', ' || trim(name);
            call symputx('nofmt',upcase(nofmt));
         end;
         
         byfmt = upcase("&byvarfmt");
         byfmt = tranwrd(byfmt,'*','');
         informat = tranwrd(informat,'.','');
         if upcase(informat) = byfmt then 
         call symputx('infmt',name);
      run;


      data _null_;
         if "&associate" = "no" then do;
            put 'WAR' "NING: [M_AVAL_SUM]: Since BYVAR is populated but BYVARFMT is not populated, "
            "macro checked whether user associated formats to var-s in BYVAR prior to running this macro "
            "(only for var-s proceeded by asterisks in &BYVAR). "
            "However, the following variable(s) don't have any formats associated with it: &nofmt.. "
            "Please either populate BYVARFMT, or assign formats to variables prior to running this macro, "
            "or remove asterisks in front of variable &BYVAR in BYVAR. Macro won't use these var-s in CLASS "
            "statement with PRELOADFMT option.";
            put " ";
         end;
         if "&infmt" ne "no" then do;
             put 'WAR' "NING: [M_AVAL_SUM]: Since BYVAR is populated but BYVARFMT is not populated, "
             "macro checked whether user associated formats to var-s in BYVAR prior to running this macro "
             "(only for var-s proceeded by asterisks in &BYVAR)."
             "However, variable '&infmt.' has informat '&BYVARFMT.' associated with it. Macro won_t accept informat. "
             "Please either populate BYVARFMT, or assign a format (instead of informat) to this variable prior "
             "to running this macro, or remove asterisks in front of variable '&byvar.' in BYVAR. Macro won't use "
             "these var-s in CLASS statement with PRELOADFMT option.";
         end;

      run;
   %end;

   *** Verify when BIGN is empty or missing ***;
   %let checkbig=0;
   %if "&bign" ne "" %then %do;
   data _null_;
      set &bign;
      retain checkbig 0;
      if aval_bign ne . then checkbig=checkbig+aval_bign;
      call symputx('checkbig',checkbig);
   run;
   %end;

   data _null_;
      if &checkbig=0 then do;
         put 'WAR' "NING: [m_aval_sum]: contains empty or missing values for "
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

   *** Check &BYVARFMT: are formats separated by blanks? If not, issue er ror ***;
   %if "&byvarfmt" ne "" %then %do;
      data _null_;
         byfmt = strip("&byvarfmt");
         *** Remove invalid characters used to separate  ***;
         byfmt = tranwrd(byfmt,'$','');
         byfmt = tranwrd(byfmt,'#','');
         byfmt = tranwrd(byfmt,'@','');

         if upcase(compress(byfmt)) ne upcase(compress("&byvarfmt")) then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Formats in BYVARFMT should be separated only by blanks." ;
            put " ";
            call symput('_err','yes');          
         end;
      run;

      %if "&_err" = "yes" %then %goto endcheck;   

      proc format library=work
         cntlout=v_fmt3;
         ***select &byvarfmt;
      run;

      %let byfmt=no;
      data _null_;
         set v_fmt3;
         if upcase("&byvarfmt") = upcase(fmtname) then 
         call symputx('byfmt','yes');
      run;

      data _null_;
         if "&byfmt" = "no" then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Format &byvarfmt in BYVARFMT does not exist. "
            "Please use appropriate format(s)." ;
            put " ";
            call symput('_err','yes');          
         end;
      run;
   %end;
   %if "&_err" = "yes" %then %goto endcheck;   

   %if "&fmt" ne "" %then %do;
      *** Remove $ from format name if specified ***;
      data _null_;
         fmt=upcase("&fmt");
         fmt = tranwrd(fmt,'$','');
         call symputx('fmt',fmt);
      run;

      *** Check &FMT: does it assign '-99' as one of its values? ***;
      proc format library=work
         cntlout=v_fmt2;
         ***select &fmt;
      run;

      data _null_;
         set v_fmt2;
         where upcase(fmtname) = strip(upcase("&fmt"));
         if start = "-99" or label="-99" then do;
            put 'ER' "ROR: [M_AVAL_SUM]: Character format FMT=&FMT should not assign '-99' to any value. "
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
         where upcase(fmtname) = strip(upcase("&fmt"));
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
            put 'ER' "ROR: [M_AVAL_SUM]: ): Character format FMT=&FMT should assign only numbers "
            "(it will be used to assign AVAL_NAMEN to sub-categories of VAR=&VAR.). "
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
         put 'ER' "ROR: [M_AVAL_SUM]: DEBUG should be either Y or N. Please specify proper DEBUG.";         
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
            put 'ER' "ROR: [M_AVAL_SUM]: VERSION should be a number >0. Please specify proper VERSION.";         
            put " ";
            call symput('_err','yes');          
         end;
      end;      
   run;
   %if "&_err" = "yes" %then %goto endcheck;   

   *** Verify if the input dataset is empty ***;
   data v_empty;
      set &indsn;
      *** Enhance check for missing macro variale using LENGTH function ***;
      %if %length(&SECONDARY_WHERE) > 0 %then %do;
      where &SECONDARY_WHERE;
      %end;
   run;

   %let dsid = %sysfunc( open(v_empty) );
   %let nobs = %sysfunc( attrn(&dsid,nobs) );
   %let rc = %sysfunc( close(&dsid) );
   %if &nobs = 0 %then %do;      
      %put NOTE: [aval_sum] has encountered an input dataset (&indsn) that has 0 observations. Please verify and re-run with data values.;
      %let v_empty=yes;
   %end;
   %else %let v_empty=no;

   *** If &SIGD_BYVAR is missing then macro will assign SIGD_BYVAR to the first variable in &BYVAR ***;
   %if "&SIGD"="" and "&SIGD_BYVAR"="" and "&BYVAR" ne "" %then %do;
      data _null_;
         length SIGD_BYVAR $40;
         BYVAR = strip(upcase("&BYVAR"));
         if index(BYVAR,' ') = 0 then SIGD_BYVAR = BYVAR;
         else SIGD_BYVAR = substr(BYVAR,1,index(BYVAR,' '));
         call symputx('SIGD_BYVAR',SIGD_BYVAR);
         put "NOTE: Since macro parameters SIGD and SIGD_BYVAR were left blank, macro will calculate number "
         "of decimals for each [&BYVAR] (taken from BYVAR=&BYVAR).";         
         put " ";
      run;
   %end;

   *** Verify if &SIGD_BYVAR is missing and &BYVAR is missing, then decimals will be calculated based on just &VAR ***;
   %IF &BYVARFMT. EQ %THEN %DO;
      %PUT "ALERT:I: GROUP FMT IS NOT PASSED TO THE MACRO";
   %END;

   data _null_;
      block = "&block";
      block = tranwrd(block,'.','_');
      call symputx('block',block);
   run;

   *** Merge dataset &INDSN with dataset &BIGN (from dataset &BIGN, keep only variables TRTVARN and BIGN_WHERE) ***;
   proc sort data = &INDSN
      out=cur_&indsn;
      by 
      %if "&subgrp" ne "" %then %do;
      &subgrp
      %end;
      &cntvar &var &trtvarn;
   run;

   %let bigwhere=no;

   *** Only merge with BIGN if specified since it is optional ***;
   %if "&BIGN" ne "" %then %do;
      proc sort data = &BIGN
         out=cur_&bign;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &trtvarn;
      run;
  
      *** Verify if &BIGN has BIGN_WHERE varaible ***;
      proc contents data = &BIGN
         out = v_jm_bign2 noprint;
      run;

      data _null_;
         set v_jm_bign2;
         if upcase(name) = 'BIGN_WHERE' then 
         call symputx('bigwhere','yes');
      run;
   %end;

   %if "&bigwhere" = "yes" %then %do;
      data _null_;
         set &BIGN;
         *** Create a local macro variable &BIGN_WHERE, equal to BIGN_WHERE ***;
         if bign_where ne '' then 
         call symputx('BIGN_WHERE',bign_where);
      run;

      *** Subset &INDSN by condition &BIGN_WHERE ***;
      data cur_&INDSN.;
         set cur_&INDSN.;
         if &BIGN_WHERE. then output ;
      run;
   %end;

   *** If &BYVAR was specified, sort to merge with BIGN ***;
   proc sort data = cur_&INDSN.;
      by 
      %if "&subgrp" ne "" %then %do;
      &subgrp
      %end;
      &trtvarn;
   run;

   %if "&bign" ne "" %then %do;
   data _null_;
      if "&bigwhere" = "no" then do;
         put "NOTE: [M_AVAL_SUM]: Is missing variable: BIGN_WHERE in dataset: "
         "&BIGN..  Please define this variable. ";
         put " ";
      end;
   run;
   %end;
 
   data count_prep1;
      *** Process option with BIGN option ***;
      %if "&bign" ne "" %then %do;
      merge cur_&bign (keep = &trtvarn AVAL_BIGN 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         %if "&bigwhere"="yes" %then %do;
            BIGN_WHERE 
         %end;
      in=B)
            cur_&indsn (in=A);
      by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &trtvarn;
      %end;
      %else %do;
      *** Process without BIGN option ***;
      set cur_&indsn (in=A);

      %end;

      *** Create a local macro variable &BIGN_WHERE, equal to BIGN_WHERE. ***;
      %***if "&bigwhere"="yes" %then %do;
      *** call symputx ('bign_where',bign_where);
      %***end;

      *** Keep only TRTVARN which are in  dataset &INDSN. 
      Note: since we decided *not* to make macro parameter TRTFMT required, 
      we can not produce missing statistics for TRTVARN which are not in &INDSN but are in BIGN. ***;
      length trtvarn 8;
      if (A) then do;
         TRTVARN=&trtvarn;
         output;
      end;
     
   run;

   *** Subset &INDSN by condition &BIGN_WHERE. ***;
   data count_prep2;
       set count_prep1;

       %if "&bigwhere" = "yes" %then %do;
       if &bign_where. then output;
       %end; 
   run;

   %if %length(&SECONDARY_WHERE) > 0 %then %do;         
      *** If &SECONDARY_WHERE is not blank then macro will subset dataset &INDSN by &SECONDARY_WHERE ***;
      data cur_&INDSN.;
         set cur_&INDSN.;
         if &SECONDARY_WHERE. then output;
      run;
   %end;    

   *** If &BYVAR was specified then sort &INDSN by &BYVAR.***;
   %if "&byvar" ne "" %then %do;
      proc sort data = count_prep2;
         by &byvar;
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

      %put fmt=&fmt;
      proc format library=work
         cntlout=v_fmt3;
         ***select &fmt;
      run;

      %if "&byvar" ne "" %then %do;
      data fmt_val (keep=&byvar);
         set v_fmt3;
         if fmtname = upcase("&BYVARFMT") then do;
            &byvar=start;
            output;
         end;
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
         select &byvar, &trtvarn
         from fmt_val, all_trtvarn;
         %end;
      quit;

   %end;
   


   *** Calculate counts for &CNTVAR, &TRTVARN,  &BYVAR, &VAR (all sub-categories), ***;

   *** Sort the dataset by key fields and remove duplicates ***;
   PROC SORT DATA=cur_&INDSN NODUPKEY;
      BY &cntvar 
      %if "&byvar" ne "" %then %do;
      &byvar 
      %end;
      &trtvarn;
      *** WHERE  &SECONDARY_WHERE.;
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
   %LET DSID=%SYSFUNC(OPEN(WORK.cur_&INDSN,IN));
   %LET NOBS=%SYSFUNC(ATTRN(&DSID,NOBS));

   %IF &DSID > 0 %THEN %LET RC=%SYSFUNC(CLOSE(&DSID));

   *** Only perform summary statistics if dataset has values ***;
   %IF &NOBS > 0 %THEN %DO;         
      *** Apply the format if specified ***;
      %if %length(&FMT)>0 %then %do;
          data cur_&indsn;
             set cur_&indsn;
             format &VAR &fmt..;
          run;
      %end;

      %if "&byvar" ne "" %then %do;
         proc sort data = cur_&indsn;
            BY 
               %if "&subgrp" ne "" %then %do;
               &subgrp
               %end;
               &byvar. 
               &trtvarn
               %if "&trtvar" ne "" %then %do;
               &trtvar
               %end;
               ;
         run;
      %end;
      %else %do;
         proc sort data = cur_&indsn;
            BY 
               %if "&subgrp" ne "" %then %do;
               &subgrp
               %end;
               &TRTVARN.
               %if "&trtvar" ne "" %then %do;
               &trtvar
               %end;
            ;
         run;
      %end;
    
      /*** PROCCESS PROC MEANS for M_AVAL_COUNT ***
      *** Process case with formated BYVAR ***;
      PROC MEANS DATA = &INDSN 
         completetypes NOPRINT;

         %if "&byvar" ne "" %then %do;
         BY &byvar.;
         %end;
         %else %do;
         BY &TRTVARN.;
         %end;

         %** if &VAR is not character, then we need VAR statement ***;
         %if &VAR_type ne CHAR %then %do;
            var &VAR;
         %end;

         %*** if user specified &FMT then this means that he wants to apply preloaded format for &VAR ***;
         %if %length(&FMT)>0 %then %do;
            class &VAR/MLF preloadfmt;
         %end;
         %else %do;
            class &VAR;
         %end;

         %if "&byvar" ne "" %then %do;
         class &BYVAR /MLF preloadfmt;
         %end;

         OUTPUT OUT = count_prep4 (drop=_ :) N=M_AVAL_SUM;
      RUN;
      ***/

      **** PROCESS PROC MEANS for M_AVAL_SUM ***;
      proc means data=cur_&INDSN ALPHA=&ALPHA completetypes noprint;
         %if "&byvar" ne "" %then %do;
               BY 
                  %if "&subgrp" ne "" %then %do;
                  &subgrp
                  %end;
                  &byvar. 
                  &trtvarn
                  %if "&trtvar" ne "" %then %do;
                  &trtvar
                  %end;
                  ;
         %end;
         %else %do;
               BY 
                  %if "&subgrp" ne "" %then %do;
                  &subgrp
                  %end;
                  &TRTVARN.
                  %if "&trtvar" ne "" %then %do;
                  &trtvar
                  %end;
               ;
         %end;


         %*** if user specified &FMT then this means that he wants to apply preloaded format for &VAR ***;
         %if %length(&FMT)>0 %then %do;
            class &VAR/MLF preloadfmt;
         %end;
         %else %do;
            class &VAR;
         %end;

         %** if &VAR is not character, then we need VAR statement ***;
         %if &VAR_type ne CHAR %then %do;
            var &VAR;
         %end;

         %*** Enhance with additional statistics for PK analysis ***;
         output out= AVAL_SUM_PRE  
         %if %upcase(&PKADA_PRECISION) = Y %then %do;
         N=N_GEO MEAN=LOG_MEAN STD=LOG_STD
         %end;
         %else %do;
         N=N MEAN=MEAN STD=STD  
         %end;
         MEDIAN=MEDIAN STDERR=STDERR 
         MIN=MIN MAX=MAX LCLM=LCLM UCLM=UCLM Q1=Q1 Q3=Q3;
      run;

      %if %upcase(&PKADA_PRECISION) = Y %then %do;
         *** Derive geometric statistics from log-transformed results ***;
         data AVAL_SUM_PRE; 
             set AVAL_SUM_PRE;
             length geomeanc geosdc geocvc cvc $40;

             if _type_ = 0 then do;
                 *** Geometric Mean = exp(mean of log values) ***;
                 if not missing(log_mean) then geomean = exp(log_mean);

                 *** Geometric SD = exp(SD of log values) ***;
                 if not missing(log_std) then geosd = exp(log_std);

                 *** Geometric CV% = 100 * sqrt(exp(variance of log) - 1) ***;
                 if not missing(log_std) then geocv = 100 * sqrt(exp(log_std**2) - 1);

                 *** CV% = 100 * SD / Mean on log scale ***;
                 if not missing(log_std) and log_mean > 0 then cv = (log_std / log_mean) * 100;

                 *** Character versions of numeric values ***;
                 if not missing(geomean) then geomeanc = strip(vvalue(geomean));
                 if not missing(geosd)   then geosdc   = strip(vvalue(geosd));
                 if not missing(geocv)   then geocvc   = strip(vvalue(geocv));
                 if not missing(cv)      then cvc      = strip(vvalue(cv));
                 output;
             end;
             label geomean  = "Geometric Mean"
                   geosd    = "Geometric Standard Deviation"
                   geocv    = "Geometric CV (%)"
                   cv       = "Coefficient of Variation (%)"
                   geomeanc = "Geometric Mean (Character)"
                   geosdc   = "Geometric Standard Deviation (Character)"
                   geocvc   = "Geometric CV (%) (Character)"
                   cvc      = "Coefficient of Variation (%) (Character)";
             drop log_mean log_std;
         run;
      %end;

      %if "&aval_label" = "" %then %do;
         proc contents data = cur_&indsn noprint
            out = v_label;
         run;

         data _null_;
            set v_label;
            if upcase(name) = upcase("&var") then do;
               *** Use label of &VAR to produce AVAL_LABEL ***;
               if compress(label) ne '' then do;
                  call symputx('aval_label',label);
                  put " ";
                  put "NOTE [M_AVAL_SUM]: Since macro parameter AVAL_LABEL was left blank, macro used label of VAR=&VAR"
                  " and assigned AVAL_LABEL='" label +(-1) "'.";
               end;
               else do;
                  *** if label for &VAR is not available (i.e. it is blank), macro will assign AVAL_LABEL=&VAR ***;
                  call symputx('aval_label',upcase(name));
                  put " ";
                  put "NOTE [M_AVAL_SUM]: Since macro parameter AVAL_LABEL was left blank, "
                  "and label of VAR=&VAR is blank as well, macro assigned AVAL_LABEL "
                  "to the name of the variable VAR=&VAR..";
               end;
            end;
         run;
      %end;

      *** Vefify if CNTVAR exists ***;
      data _null_;
         call symputx('cntvar_exist','no');
         dsid=open("AVAL_SUM_PRE", "i");
         if dsid ne 0 then do;
            num=attrn(dsid, "nvars");
            do i=1 to num;
               name=varname(dsid, i);
               if upcase(name) = upcase("&cntvar") then 
               call symputx('cntvar_exist','yes');
            end;
         end;
         rc=close(dsid);
      run; 


      *** Add the AVAL_LABEL to the dataset ***;
      data AVAL_SUM_PRE;
         length AVAL_LABEL $200 BLOCK $10 TRTVARN 8;
         %if "&TRTVAR" ne "" %then %do;
         length TRTVAR $40;
         %end;

         length TYPE $20;
         TYPE = "SUMMARY";

         AVAL_LABEL = strip("&AVAL_LABEL");
         BLOCK = strip("&BLOCK");

         set AVAL_SUM_PRE;

         *** 2026-08-26: Preserve full-precision PROC MEANS statistics before M_PREC_DECM applies rounding. ***;
         *** These values are used later by SIGD_BYVAR so precision is applied once, in the intended order. ***;
         %if %length(&sigd_byvar) %then %do;
         MIN_RAW    = MIN;
         MAX_RAW    = MAX;
         MEAN_RAW   = MEAN;
         MEDIAN_RAW = MEDIAN;
         LCLM_RAW   = LCLM;
         UCLM_RAW   = UCLM;
         Q1_RAW     = Q1;
         Q3_RAW     = Q3;
         STD_RAW    = STD;
         STDERR_RAW = STDERR;
         %end;

         %if "&TRTVAR" ne "" %then %do;
         TRTVAR = strip(&TRTVAR);
         drop &TRTVAR;
         %end;

         TRTVARN=&trtvarn;
         drop &trtvarn;
         %if "&cntvar_exist" = "yes" %then %do;
         drop &cntvar;
         %end;

         *** Output summary ***;
         if _type_ = 0 then output;
      run;

      *** Handle If "&sigd" is missing, then decimals will be calculated based on just &VAR. ***;
      %if "&sigd" = "" %then %do;
      data _null_;
         set &INDSN;
         *** Identify the decimal places based on VAR ***;
         retain maxsig 0;
         curvar = put(&var,best.);
         if index(curvar,'.') = 0 then sigd=0;
         else sigd = length(curvar)-index(curvar,'.');
         if maxsig < sigd then maxsig = sigd;

         *** If Decimal Cap = Y and a value has more than three decimals, limit it to three significant digits ***;
         if upcase("&CAP_3DEC")="Y" and maxsig > 3 then maxsig=3;
         call symputx('SIGD',maxsig);
      run;
      %end;


      *** Invoke %M_PREC_DECM with output from PROC MEANS ***;
      %M_PREC_DECM (AVAL_SUM_PRE=AVAL_SUM_PRE, VAR=&VAR, CAP_3DEC=&CAP_3DEC, 
                     SIGD=&SIGD, SIGD_BYVAR=&SIGD_BYVAR, BYVAR=&BYVAR, BLOCK=&BLOCK);

      *** 2026-08-26: Ensure a base output dataset exists before SIGD_BYVAR post-processing. ***;
      *** In some SIGD_BYVAR scenarios M_PREC_DECM does not create M_AVAL_SUM&BLOCK.. ***;
      *** Use the still-available full-precision AVAL_SUM_PRE as the safe base so later rounding ***;
      *** is applied from preserved raw statistics rather than failing on a missing output dataset. ***;
      %if %length(&sigd_byvar) %then %do;
         %let _sigd_out_exists=0;
         data _null_;
            if exist("WORK.AVAL_SUM&BLOCK") then call symputx('_sigd_out_exists',1,'L');
            else call symputx('_sigd_out_exists',0,'L');
         run;

         %if &_sigd_out_exists = 0 %then %do;
            data aval_sum&BLOCK.;
               length NC PREC_DECM $200;
               set AVAL_SUM_PRE;

               *** NC is required by later zero-count normalization and downstream reporting. ***;
               %if %upcase(&PKADA_PRECISION) = Y %then %do;
                  if not missing(N_GEO) then NC=strip(put(N_GEO,best.));
                  else NC='0';
               %end;
               %else %do;
                  if not missing(N) then NC=strip(put(N,best.));
                  else NC='0';
               %end;

               drop _TYPE_ _FREQ_;
            run;
         %end;
      %end;

      *** Handle the option to apply the PK/ADA precision rules ***;
      %if %upcase(&PKADA_PRECISION) = Y %then %do;
         data aval_sum&BLOCK.;
		    set aval_sum&BLOCK.;
		    n = 3; 

			if mean=0 then factor=.1;
		    else factor = 10**(floor(log10(abs(mean))) - (n-1));
		    mean2 = round(mean, factor);    

			if median=0 then factor=.1;
            else factor = 10**(floor(log10(abs(median))) - (n-1));
		    median2 = round(median, factor);       

			if std=0 then factor=.1;
            else factor = 10**(floor(log10(abs(std))) - (n-1));
		    std2 = round(std, factor);       

			if stderr=0 then factor=.1;
            else factor = 10**(floor(log10(abs(stderr))) - (n-1));
		    stderr2 = round(stderr, factor);       

            if min=0 then factor=.1;
            else factor = 10**(floor(log10(abs(min))) - (n-1));
		    min2 = round(min, factor);       

            if max=0 then factor=.1;
            else factor = 10**(floor(log10(abs(max))) - (n-1));
		    max2 = round(max, factor);

            *** 2026-04-28: Updated PK/ADA precision logic so magnitude-based rounding also refreshes geomeanc, geosdc, geocvc, and cvc ***;
            *** 3 significant digit rounding to geometric PK statistics and refresh  ***;
            *** the character display variables used in PK/ADA summary reporting.    ***;
            if geomean=0 then factor=.1;
            else if not missing(geomean) then factor = 10**(floor(log10(abs(geomean))) - (n-1));
            if not missing(geomean) then geomean2 = round(geomean, factor);

            if geosd=0 then factor=.1;
            else if not missing(geosd) then factor = 10**(floor(log10(abs(geosd))) - (n-1));
            if not missing(geosd) then geosd2 = round(geosd, factor);

            if geocv=0 then factor=.1;
            else if not missing(geocv) then factor = 10**(floor(log10(abs(geocv))) - (n-1));
            if not missing(geocv) then geocv2 = round(geocv, factor);

            if cv=0 then factor=.1;
            else if not missing(cv) then factor = 10**(floor(log10(abs(cv))) - (n-1));
            if not missing(cv) then cv2 = round(cv, factor);

            if not missing(MEAN) then MEANC   = strip(put(MEAN2,best.)); else MEANC = '';
            if not missing(MEDIAN) then MEDIANC = strip(put(MEDIAN2,best.)); else MEDIANC = '';
            if not missing(STD) then STDC    = strip(put(STD2,best.));
            if not missing(STDERR) then STDERRC = strip(put(STDERR2,best.));
            if not missing(MIN) then MINC   = strip(put(min2,best.));
            if not missing(MAX) then MAXC   = strip(put(max2,best.));
            if not missing(GEOMEAN) then GEOMEANC = strip(put(GEOMEAN2,best.)); else GEOMEANC = '';
            if not missing(GEOSD) then GEOSDC = strip(put(GEOSD2,best.)); else GEOSDC = '';
            if not missing(GEOCV) then GEOCVC = strip(put(GEOCV2,best.)); else GEOCVC = '';
            if not missing(CV) then CVC = strip(put(CV2,best.)); else CVC = '';

            length part1 part2 $20;
            length MEANSTDC $40;
	        if missing(meanc) then part1 = 'na';
	        else part1 = strip(meanc);
	        if missing(stdc) then part2 = 'na';
	        else part2 = strip(stdc);
	        MEANSTDC = strip(part1) || " (" || trim(part2) || ')';

	        length MEANSTDERRC $40;
	        if missing(meanc) then part1 = 'na';
	        else part1 = strip(meanc);
	        if missing(STDERRC) then part2 = 'na';
	        else part2 = strip(STDERRC);
	        MEANSTDERRC = strip(part1) || " (" || trim(part2) || ')';

            length RANGEC $40;
            if missing(MINC) then part1 = 'na';
            else part1 = strip(MINC);
            if missing(MAXC) then part2 = 'na';
            else part2 = strip(MAXC);
            RANGEC = strip(part1) || ", " || strip(part2);

            drop part1 part2 n factor mean2 median2 std2 stderr2 min2 max2
                 geomean2 geosd2 geocv2 cv2; 
		 run;
	  %end;

      *** Drop extra variable ***;
      data aval_sum&BLOCK. (label="&VAR");
         set aval_sum&BLOCK.;
         drop &var;
         length AVAL_NAMEC $2000; 
         AVAL_NAMEC = "&AVAL_LABEL";
      run;


      *** Remove temporary AVAL_SUM_PRE dataset ***;
      proc datasets noprint;
         delete aval_sum_pre;
      quit;

      /*** Post Process for AVAL_COUNT ***      
      *** Impute the significant ditit ***;
      data _null_;
         SIGD = &SIGD;
         part1 = 3+sigd;
         part2 =sigd;
         sigfmt = strip(put(part1,best.)) || "." || strip(put(part2,best.));
         call symputx('sigfmt',sigfmt);
      run;


      proc format library=work
         cntlout=rfmt;
      run;

      %let fmtcnt=0;
      %if "&byvar" ne "" and "&byvarfmt" ne "" %then %do;
      *** Capture all the formats to revert back to original label ***;
      data _null_;
         set rfmt;
         retain fmtcnt 0;
         if fmtname = upcase("&byvarfmt") then do;
            fmtcnt = fmtcnt + 1;
            curvar = compress('fmta' || put(fmtcnt,best.));
            call symputx(curvar,label);
            curvar = compress('fmtb' || put(fmtcnt,best.));
            call symputx(curvar,start);
            call symputx('fmtcnt',fmtcnt);
         end;
      run;
      %end;     

      *** Calculate AVAL_SUMC ***;
      data count_prep5;
         set count_prep4;

         length AVAL_LABEL AVAL_SUMC AVAL_NAMEC f_jm_byvar byvara byvarb $40 ;
         retain totalcnt namen 0;

         BLOCK = "&BLOCK";
         aval_label = "&aval_label";
         %if "&byvar" = "" %then %do;
            totalcnt = m_AVAL_SUM;
            if m_AVAL_SUM = 0 then AVAL_SUMc = "0 (0)";
            else AVAL_SUMc = strip(put(m_AVAL_SUM,best.)) || " (100)";
            AVAL_NAMEN = -99;
            AVAL_NAMEC = "&AVAL_LABEL";
            namen = 0;
         %end;
         %else %do;
            percent = (m_AVAL_SUM/totalcnt)*100;
            AVAL_SUMc = strip(put(m_AVAL_SUM,best.)) || " (" || strip(put(percent,&sigfmt.)) || ')';

            *** Define AVAL_NAMEC with slight indentation with reverted formated values ***;
            %do i = 1 %to &fmtcnt;
               byvara = "&&fmta&i";
               byvarb = "&&fmtb&i";
               if byvara = &byvar then f_jm_byvar = byvarb;
            %end;
               
            AVAL_NAMEC = "  " || strip(f_jm_byvar);

            namen = namen + 1;
            aval_namen = namen;
         %end;

         *** Assign TRTVARN (=&TRTVARN) ***;
         TRTVARN = &trtvarn;

         *** Assign BIGN_WHERE (=&BIGN_WHERE) ***;
         %if "&bigwhere" = "yes" %then %do;
            BIGN_WHERE = "&BIGN_WHERE";
         %end;

         *** Assign SECONDARY_WHERE  (=&SECONDARY_WHERE )  ***;
         %if "&SECONDARY_WHERE" ne "" %then %do;
            SECONDARY_WHERE = "&SECONDARY_WHERE";
         %end;

         drop percent totalcnt namen f_jm_byvar byvara byvarb &byvar &trtvarn;
      run;

      *** Merge back the TRTVAR if user defined it ***;
      proc sql;
         %if "&trtvar" ne "" %then %do;
            create table trtvar as 
            select distinct &trtvar, &trtvarn
            from &indsn;

            create table count_prep6 as
            select * from count_prep5 as a,
                          trtvar as b
            where (a.trtvarn = b.&trtvarn) ;         
         %end;
         %else %do;
            create table count_prep6 as
            select * from count_prep5;
         %end;
      quit;

      *** &TRTVAR Will become TRTVAR in dataset ***;
      data count_prep7;
         set count_prep6;

         %if "&trtvar" ne "" %then %do;
         length TRTVAR $40;
         TRTVAR = &trtvar;
         drop &trtvar;
         %end;

         drop &trtvarn;
      run;

      *** Assign AVAL_LABEL ***;
      data count_prep8;
         set count_prep7;
         AVAL_LABEL = strip("&AVAL_LABEL.");
      run;

      *** Generate the final output dataset ***;
      data M_AVAL_SUM&BLOCK;
         length TYPE $20;
         set count_prep8;
         TYPE = 'COUNT';

         *** Retain the original variable names ***;
         %if "&trtvar" ne "" %then %do;
            length &trtvar $40;  
            &trtvar = TRTVAR;
         %end;

         length &trtvarn 8;
         &trtvarn = TRTVARN;
      run;
      ***/
   %END;

   *** Verify if input dataset has any missing values ***;
   %let missing=yes;
   data _null_;
      set cur_&indsn ;
      if &var ne . then 
      call symputx('missing','no');
   run;

   %if "&missing" = "yes" and "&v_empty" = "no" %then %do;
      data aval_sum&BLOCK.  (label="&VAR");
         set aval_sum&BLOCK.;

         *** Blank out character statistics due to missing input data according to spec ***;
         CIC = 'na, na';
         MEANSTDC = 'na (na)';
         MEANSTDERRC = 'na (na)';
         PREC_DECM = 'na';
         Q1C_Q3C = 'na, na';
         RANGEC = 'na, na';
         MEDIANC = 'na';

         *** Set numeric statistics to zero and character statistics to na for missing input data ***;
         LCLM = 0;
         LCLMC = 'na';
         MAX = 0;
         MAXC = 'na';
         MEAN = 0;
         MEANC = 'na';
         MEAN_ROUND = 0;
         MEDIAN = 0;
         MIN = 0;
         MINC = 'na';
         MIN_ROUND = 0;
         N = 0;
         NC = '0';
         Q1 = 0;
         Q3 = 0;
         Q1C = 'na';
         Q3C = 'na';
         STD = 0;
         STDC = 'na';
         STDERR = 0;
         STDERRC = 'na';
         STD_ROUND = 0;
         UCLM = 0;
         UCLMC = 'na';
      run;
   %end;

   *** If &BYVAR was specified then sort &INDSN by &BYVAR.***;
   %if "&byvar" ne "" %then %do;
      proc sort data = &indsn;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &byvar;
      run;
   %end;

   *** Implement new SIGD_BYVAR algorithm ***;
   %if %length(&sigd_byvar) %then %do;
      *** 2026-08-26: Run precision post-processing only when the analysis subset produced output. ***;
      *** Use CUR_&INDSN so precision is derived from the same SECONDARY_WHERE subset used by PROC MEANS. ***;
      %let _sigd_post_exists=0;
      data _null_;
         if exist("WORK.AVAL_SUM&BLOCK") then call symputx('_sigd_post_exists',1,'L');
         else call symputx('_sigd_post_exists',0,'L');
      run;

      %if &NOBS > 0 and &_sigd_post_exists = 1 %then %do;
      data value_scan;
          set cur_&indsn;
          length value_char clean_char $100;
          length decimals sig_digits 8;

          *** Convert the stored numeric value to character without applying the assigned display format. ***;
          *** This prevents a format such as 8.0 from turning 2.7 into 3 before decimal precision is detected. ***;
          value_char = strip(put(&var,best.));
          clean_char = strip(value_char);

          *** Initialize ***;
          decimals   = .;
          sig_digits = .;

          *** Skip missing values ***;
          if not missing(&var) then do;

              *** Remove plus or minus sign ***;
              clean_char = compress(clean_char, '+-');

              *** Handle scientific notation if present ***;
              if index(lowcase(clean_char), 'e') > 0 then do;
                  clean_char = strip(put(&var, best32. -l));
                  clean_char = compress(clean_char, '+-');
              end;

              *** Count number of decimal places ***;
              if index(clean_char, '.') > 0 then
                  decimals = length(scan(clean_char, 2, '.'));
              else decimals = 0;

              *** Remove decimal point before counting significant digits ***;
              clean_char = compress(clean_char, '.');

              *** Remove leading zeros ***;
              clean_char = prxchange('s/^0+//', 1, clean_char);

              *** If all digits were zero, assign 1 significant digit ***;
              if missing(clean_char) then sig_digits = 1;
              else sig_digits = length(clean_char);
          end;
      run;

      proc sql;
          create table precision_summary as
          select
              &SIGD_BYVAR,
              max(decimals)   as max_decimals,
              max(sig_digits) as max_sig_digits
          from value_scan
          group by &SIGD_BYVAR
          order by &SIGD_BYVAR;
      quit;

      *** 2026-08-26: Join group-specific precision using the actual SIGD_BYVAR variable. ***;
      *** Preserve the existing output row order while avoiding the previous hard-coded PARAMN merge. ***;
      data aval_sum_sigd_prep;
          set aval_sum&BLOCK.;
          sigd_seq = _n_;
      run;

      proc sql;
          create table aval_sum_sigd_join as
          select a.*, b.max_decimals
          from aval_sum_sigd_prep as a
          left join precision_summary as b
            on a.&SIGD_BYVAR = b.&SIGD_BYVAR
          order by a.sigd_seq;
      quit;

      data aval_sum&BLOCK.;
          *** 2026-06-13: Define derived character statistics in uppercase so ***;
          *** PROC TRANSPOSE _NAME_ values remain uppercase for downstream page-break logic. ***;
          length
              MINC         MAXC         MEANC         MEDIANC
              LCLMC        UCLMC        Q1C           Q3C
              STDC         STDERRC       CIC
              MEANSTDC     MEANSTDERRC  RANGEC        Q1C_Q3C
              $200
          ;
          length fmt_keep fmt_plus1 fmt_plus2 $12;

          set aval_sum_sigd_join;

          *** Apply rounding and derive character variables ***;
          if not missing(max_decimals) then do;

              *** 2026-05-15: SIGD_BYVAR statistic-specific precision update. ***;
              *** 2026-08-26: Apply these rules from preserved full-precision PROC MEANS values. ***;
              *** Precision rules:
                  - Min, Max, and Range use max_decimals.
                  - Mean, Median, Q1, Q3, Q1-Q3, LCLM, and UCLM use max_decimals + 1.
                  - STD and STDERR use max_decimals + 2.
                  - Composite statistics use the precision of each component.
                  - When CAP_3DEC=Y/YES, cap each resulting decimal place at 3. ***;

              dec_keep  = max_decimals;
              dec_plus1 = max_decimals + 1;
              dec_plus2 = max_decimals + 2;

              if upcase(strip("&CAP_3DEC")) in ("Y","YES") then do;
                 if dec_keep  > 3 then dec_keep  = 3;
                 if dec_plus1 > 3 then dec_plus1 = 3;
                 if dec_plus2 > 3 then dec_plus2 = 3;
              end;

              fmt_keep  = cats('32.', dec_keep);
              fmt_plus1 = cats('32.', dec_plus1);
              fmt_plus2 = cats('32.', dec_plus2);

              *** Restore full-precision PROC MEANS values, then round once at the intended precision. ***;
              if not missing(MIN_RAW)    then MIN    = round(MIN_RAW   , 10**(-dec_keep ));
              if not missing(MAX_RAW)    then MAX    = round(MAX_RAW   , 10**(-dec_keep ));
              if not missing(MEAN_RAW)   then MEAN   = round(MEAN_RAW  , 10**(-dec_plus1));
              if not missing(MEDIAN_RAW) then MEDIAN = round(MEDIAN_RAW, 10**(-dec_plus1));
              if not missing(LCLM_RAW)   then LCLM   = round(LCLM_RAW  , 10**(-dec_plus1));
              if not missing(UCLM_RAW)   then UCLM   = round(UCLM_RAW  , 10**(-dec_plus1));
              if not missing(Q1_RAW)     then Q1     = round(Q1_RAW    , 10**(-dec_plus1));
              if not missing(Q3_RAW)     then Q3     = round(Q3_RAW    , 10**(-dec_plus1));
              if not missing(STD_RAW)    then STD    = round(STD_RAW   , 10**(-dec_plus2));
              if not missing(STDERR_RAW) then STDERR = round(STDERR_RAW, 10**(-dec_plus2));

              *** Keep precision metadata consistent with the corrected statistic-specific rules. ***;
              PREC_DECM = strip(put(dec_keep,best.));
              if dec_keep  = 0 then MIN_ROUND  = 0; else MIN_ROUND  = 10**(-dec_keep);
              if dec_plus1 = 0 then MEAN_ROUND = 0; else MEAN_ROUND = 10**(-dec_plus1);
              if dec_plus2 = 0 then STD_ROUND  = 0; else STD_ROUND  = 10**(-dec_plus2);

              *** Build character statistics from the corrected numeric values and preserve trailing zeroes. ***;
              if not missing(MIN)    then MINC    = strip(putn(MIN   , fmt_keep )); else MINC='';
              if not missing(MAX)    then MAXC    = strip(putn(MAX   , fmt_keep )); else MAXC='';
              if not missing(MEAN)   then MEANC   = strip(putn(MEAN  , fmt_plus1)); else MEANC='';
              if not missing(MEDIAN) then MEDIANC = strip(putn(MEDIAN, fmt_plus1)); else MEDIANC='';
              if not missing(LCLM)   then LCLMC   = strip(putn(LCLM  , fmt_plus1)); else LCLMC='';
              if not missing(UCLM)   then UCLMC   = strip(putn(UCLM  , fmt_plus1)); else UCLMC='';
              if not missing(Q1)     then Q1C     = strip(putn(Q1    , fmt_plus1)); else Q1C='';
              if not missing(Q3)     then Q3C     = strip(putn(Q3    , fmt_plus1)); else Q3C='';
              if not missing(STD)    then STDC    = strip(putn(STD   , fmt_plus2)); else STDC='';
              if not missing(STDERR) then STDERRC = strip(putn(STDERR, fmt_plus2)); else STDERRC='';

              *** Rebuild all composite character statistics from the corrected component values. ***;
              MEANSTDC    = strip(cat(coalescec(strip(MEANC)   , 'na'), ' (', coalescec(strip(STDC)   , 'na'), ')'));
              MEANSTDERRC = strip(cat(coalescec(strip(MEANC)   , 'na'), ' (', coalescec(strip(STDERRC), 'na'), ')'));
              RANGEC      = strip(cat(coalescec(strip(MINC)    , 'na'), ', ', coalescec(strip(MAXC)   , 'na')));
              Q1C_Q3C     = strip(cat(coalescec(strip(Q1C)     , 'na'), ', ', coalescec(strip(Q3C)    , 'na')));
              CIC         = strip(cat(coalescec(strip(LCLMC)   , 'na'), ', ', coalescec(strip(UCLMC)   , 'na')));
          end;

          drop max_decimals sigd_seq fmt_keep fmt_plus1 fmt_plus2
               dec_keep dec_plus1 dec_plus2
               MIN_RAW MAX_RAW MEAN_RAW MEDIAN_RAW LCLM_RAW UCLM_RAW
               Q1_RAW Q3_RAW STD_RAW STDERR_RAW;
      run;

      %end;
      %else %if &NOBS = 0 %then %do;
         %put NOTE: [AVAL_SUM] SIGD_BYVAR post-processing skipped because the analysis subset has 0 observations for BLOCK=&BLOCK..;
      %end;
      %else %do;
         %put WARNING: [AVAL_SUM] SIGD_BYVAR post-processing skipped because WORK.AVAL_SUM&BLOCK does not exist.;
      %end;
   %end;
   
   *** 2026-06-13: Normalize display values when there are no non-missing analysis values. ***;
   *** 2026-08-26: Normalize only when the summary output dataset exists. ***;
   %let _sum_out_exists=0;
   data _null_;
      if exist("WORK.AVAL_SUM&BLOCK") then call symputx('_sum_out_exists',1,'L');
      else call symputx('_sum_out_exists',0,'L');
   run;

   %if &_sum_out_exists = 1 %then %do;
   data aval_sum&BLOCK. (label="&VAR");
      set aval_sum&BLOCK.;

      *** NC remains 0, but other character statistics should display as na. ***;
      if strip(vvalue(NC)) = '0' then do;
         LCLMC        = 'na';
         UCLMC        = 'na';
         MINC         = 'na';
         MAXC         = 'na';
         MEANC        = 'na';
         MEDIANC      = 'na';
         Q1C          = 'na';
         Q3C          = 'na';
         STDC         = 'na';
         STDERRC      = 'na';
         PREC_DECM    = 'na';
         MEANSTDC     = 'na (na)';
         MEANSTDERRC  = 'na (na)';
         RANGEC       = 'na, na';
         Q1C_Q3C      = 'na, na';
         CIC          = 'na, na';
      end;
   run;
   %end;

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
         prevdat = " " || strip(symget('_work_datasets')) || " " || upcase("AVAL_SUM&BLOCK") || " " || upcase("add_alldata_&block") || " ";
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

%mend M_AVAL_SUM;
