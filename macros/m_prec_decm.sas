/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_PREC_DECM.SAS
 * DESCRIPTION:       Macro will apply decimal precision to numeric summary statistics. 
 *                    It will create summary statistics in character format (NC, MEANC, etc.)
 * DATA SETS USED:    - AVAL_SUM_PRE 
 *                    - Dataset containing summary from PROC MEANS resulting from %M_AVAL_SUM
 * Parameter: AVAL_SUM_PRE (req) - Input SAS dataset name  (i.e. AVAL_SUM_PRE)
 *            VAR (req) - Numeric variable for which this macro will produce summary statistics.
 *            CAP_3DEC (req) - Will decimals for all summary statistics be capped at 3 (Default Y)
 *            SIGD (opt) - Significant Digits for the Decimal Precision Of Min/Max (i.e. 0, 1, 2 or 3)
 *            SIGD_BYVAR (opt) - Variable from &BYVAR which Decimal Precision Of Min/Max (i.e. &SIGD) will be calculated 
 *            BYVAR (opt) - By-Variables to define By-Value summaries, separated by spaces. (i.e. PERCAT)    
 *            BLOCK (req) - Output dataset name containing grouping variables (i.e. 101)
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_PREC_DECM (AVAL_SUM_PRE=, VAR=, CAP_3DEC=Y, 
                    SIGD=, SIGD_BYVAR=, BYVAR=, BLOCK=);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: AVAL_SUM_PRE PROCESSED - &AVAL_SUM_PRE.";
      PUT "ALERT:I: VAR PROCESSED - &VAR.";
      PUT "ALERT:I: CAP_3DEC PROCESSED - &CAP_3DEC.";
      PUT "ALERT:I: SIGD PROCESSED - &SIGD.";
      PUT "ALERT:I: SIGD_BYVAR PROCESSED - &SIGD_BYVAR.";
      PUT "ALERT:I: BYVAR PROCESSED - &BYVAR.";
      PUT "ALERT:I: BLOCK PROCESSED - &BLOCK.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_PREC_DECM] is currently running macro %m_prec_decm version 1.0.';
      put " ";
   run;

   *** Initialize er ror checking condition ***;
   %let _err=no;


   *** Checking for missing required parameters ***;
   data _null_;
      if compress("&AVAL_SUM_PRE") = '' then do;
         put ' ';
         put 'ER' 'ROR:[M_PREC_DECM] is missing required parameter AVAL_SUM_PRE. '
             'This specifies the input SAS dataset name (i.e. AVAL_SUM_PRE).';
         put ' ';
         call symput('_err','yes');
      end;
      if compress("&VAR") = '' then do;
         put ' ';
         put 'ER' 'ROR:[M_PREC_DECM] is missing required parameter VAR. '
             'This specifies the numeric variable for '
             'which this macro will produce summary statistics.';
         put ' ';
         call symput('_err','yes');
      end;
      if compress("&BLOCK") = '' then do;
         put ' ';
         put 'ER' 'ROR:[M_PREC_DECM] is missing required parameter BLOCK. '
             'This specifies the output dataset name '
             'containing grouping variables (i.e. 101).';
         put ' ';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Checking for invalid required parameters BLOCK ***;
   data _null_;
      check=input("&BLOCK",best.);
      if check = . then do;
         put ' ';
         put 'ER' "ROR:[M_PREC_DECM] contains an invalid value '&block' for parameter BLOCK. "
             'This specifies the output dataset name '
             'containing grouping variables (i.e. 101).';
         put ' ';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Checking for invalid required parameters AVAL_SUM_PRE ***;
   data _null_;
      if exist("&AVAL_SUM_PRE") = 0 then do;
         put ' ';
         put 'ER' "ROR:[M_PREC_DECM] contains an invalid value for AVAL_SUM_PRE '&aval_sum_pre'. "
             'This specifies the input SAS dataset name (i.e. AVAL_SUM_PRE).';
         put ' ';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check invalid parameter VAR ***;
   %let dsid=%sysfunc(open(&AVAL_SUM_PRE, i));
   %let varpos=%sysfunc(varnum(&dsid, &var));
   %let rc=%sysfunc(close(&dsid));
   data _null_;
      if &varpos = 0 then do;
         put ' ';
         put 'ER' "ROR:[M_PREC_DECM] contains an invalid value for VAR '&var'. "
             'This specifies the numeric variable for '
             'which this macro will produce summary statistics.';
         put ' ';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check invalid parameter CAP_3DEC ***;
   data _null_;
      CAP_3DEC = upcase("&CAP_3DEC");
      if CAP_3DEC ne '' and CAP_3DEC not in("Y","N") then do;
         put ' ';
         put 'ER' "ROR:[M_PREC_DECM] contains an invalid value for CAP_3DEC '&CAP_3DEC'. "
             'This specifies the option to apply to all summary statistics to '
             'be capped at 3 (Default Y).';
         put ' ';
         call symput('_err','yes');

      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Check invalid parameter SIGD ***;
   %if "&SIGD" ne "" %then %do;
      data _null_;
         SIGD = input("&SIGD",best.);
         if missing(SIGD) or  SIGD < 0 or SIGD > 20 then do;
            put ' ';
            put 'ER' "ROR:[M_PREC_DECM] contains an invalid value for SIGD '&SIGD'. "
                'This specifies the Significant Digits for the Decimal '
                'Precision Of Min/Max (i.e. 0, 1, 2 or 3).';
            put ' ';
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;

   *** Check invalid parameter SIGD_BYVAR ***;
   %if "&SIGD_BYVAR" ne "" %then %do;
      %let dsid=%sysfunc(open(&AVAL_SUM_PRE, i));
      %let varpos=%sysfunc(varnum(&dsid, &SIGD_BYVAR));
      %let rc=%sysfunc(close(&dsid));
      data _null_;
         if &varpos = 0 then do;
            put ' ';
            put 'ER' "ROR:[M_PREC_DECM] contains an invalid value for SIGD_BYVAR '&SIGD_BYVAR.'. "
                'This specifies the variable which imputes the Decimal Precision '
                'Of Min/Max (i.e. &SIGD) will be calculated.';
            put ' ';
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;

   *** Process Scenario 3) ***;
   %let _err=no;

   %if %upcase("&CAP_3DEC") = "Y" and "&o_jm_sigd" = "2" %then %do;
      *** Verify codition ***;
      data _null_;
         SIGD_BYVAR = strip(upcase("&SIGD_BYVAR"));
         BYVAR = strip(upcase("&BYVAR"));
         if SIGD_BYVAR = "PARAMCD" then do;
            if index(BYVAR,"PARAMCD") > 0 and
            index(BYVAR,"AVISITN") > 0 and
            index(BYVAR,"AVISIT") > 0 then do;
               put ' ';
               put "ER" "ROR:[M_PREC_DECM] Either SIGD_BYVAR should be specified or SIGD - but not both.";
               call symput('_err','yes');
            end;
         end;
      run;  
   %end;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Process Scenario 6) ***;
   %if %upcase("&CAP_3DEC") = "Y" and "&SIGD" = "" and "&SIGD_BYVAR" ne "" and "&BYVAR" ne "" %then %do;
      *** Verify Variable SIGD_BYVAR= &SIGD_BYVAR should be a part of BYVAR=&BYVAR.. Please specify proper SIGD_BYVAR and BYVAR ***;
      data _null_;
         SIGD_BYVAR=upcase(strip("&SIGD_BYVAR"));
         BYVAR=upcase(strip("&BYVAR"));
         if index(BYVAR,SIGD_BYVAR) = 0 then do;
            put ' ';
            put "ER" "ROR:[M_PREC_DECM] Variable SIGD_BYVAR=''&SIGD_BYVAR. should be a part "
            "of BYVAR=&BYVAR.. Please specify proper SIGD_BYVAR and BYVAR.";
            put " ";
            call symput('_err','yes');
         end;
      run;  
   %end;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Process Scenario 7) ***;
   *** Verify SIGD_BYVAR should have only 1 variable name. ***;
   data _null_;
      if  upcase("&CAP_3DEC") = "Y" and compress("&SIGD") = "" and compress("&SIGD_BYVAR") ne "" 
      and compress("&BYVAR") ne "" then do;
         SIGD_BYVAR=upcase(strip("&SIGD_BYVAR"));
         if index(SIGD_BYVAR,' ') > 0 then do;
            put ' ';
            put "ER" "ROR:[M_PREC_DECM] SIGD_BYVAR should have only 1 variable name. "
            "Please specify proper variable name. If you do need more than 1 variable name "
            "in SIGD_BYVAR, please create a new variable name "
            "(with 2+ variables concatenated).";
            put " ";
            call symput('_err','yes');
         end;
      end;
   run;  
   %if "&_err" = "yes" %then %goto endcheck;

   *** Process Scenario 4) ***;
   %if %upcase("&CAP_3DEC") = "Y" and "&SIGD" = "4" and "&SIGD_BYVAR"="" %then %do;
      *** Verify codition ***;
      data _null_;
         SIGD_BYVAR = strip(upcase("&SIGD_BYVAR"));
         BYVAR = strip(upcase("&BYVAR"));
         if index(BYVAR,"PARAMCD") > 0 and
            index(BYVAR,"AVISITN") > 0 and
            index(BYVAR,"AVISIT") > 0 then do;
               put ' ';
               put "ER" "ROR:[M_PREC_DECM] Macro parameter CAP_3DEC = Y, which means that decimals "
               "for all summary statistics will be capped at 3. Therefore, please specify either "
               "0<=SIGD<=3 , or CAP_3DEC = N";
               put " ";
               call symput('_err','yes');
         end;
      run;  
   %end;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Process Scenario 1) ***;
   %if %upcase("&CAP_3DEC") = "Y" and "&SIGD" = "2" and "&SIGD_BYVAR" = "" and "&BYVAR" = "" %then %do;
      *** Calculate summary statistics for &VAR with the following decimals: min/max: 2 decimals and all other stats - 3 decimals ***;
      data aval_sum&BLOCK.;
         set &aval_sum_pre;
         *** Check for missing values before applying rounding ***;
         if min    ne . then min    = round(min,    .01);
         if max    ne . then max    = round(max,    .01);
         if mean   ne . then mean   = round(mean,   .001);
         if median ne . then median = round(median,  .001);
         if std    ne . then std    = round(std,     .001);
         if stderr ne . then stderr = round(stderr,  .001);
         if lclm   ne . then lclm   = round(lclm,   .001);
         if uclm   ne . then uclm   = round(uclm,   .001);
         if q1     ne . then q1     = round(q1,     .001);
         if q3     ne . then q3     = round(q3,     .001);
      run;
   %end;

   *** Process Scenario 2) ***;
   %if %upcase("&CAP_3DEC") = "N" and "&SIGD" = "2" and "&SIGD_BYVAR" = "" and "&BYVAR" = "" %then %do;
      *** Calculate summary statistics for &VAR with the following decimals: min/max: 2 decimals, mean: 3, std: 4 (i.e. macro will not cap decimals at 3) ***;
      data aval_sum&BLOCK.;
         set &aval_sum_pre;
         *** Check for missing values before applying rounding ***;
         if min    ne . then min    = round(min,    .01);
         if max    ne . then max    = round(max,    .01);
         if mean   ne . then mean   = round(mean,   .001);
         if median ne . then median = round(median,  .001);
         if std    ne . then std    = round(std,     .0001);
         if stderr ne . then stderr = round(stderr,  .0001);
         if lclm   ne . then lclm   = round(lclm,   .001);
         if uclm   ne . then uclm   = round(uclm,   .001);
         if q1     ne . then q1     = round(q1,     .001);
         if q3     ne . then q3     = round(q3,     .001);
      run;
   %end;

   *** Process Scenario 5) ***;   
   *** Enhance to allow SIGD_BYVAR to apply to any numeric variable ***;
   %if %upcase("&CAP_3DEC") = "Y" and (&SIGD = %str() or &SIGD = 0)  and %length(&SIGD_BYVAR) > 0 %then %do;
      %let byvars=no;
      data _null_;
         SIGD_BYVAR = strip(upcase("&SIGD_BYVAR"));
         BYVAR = strip(upcase("&BYVAR"));
         if SIGD_BYVAR = "PARAMCD" then do;
            if index(BYVAR,"PARAMCD") > 0 and
            index(BYVAR,"AVISITN") > 0 and
            index(BYVAR,"AVISIT") > 0 then 
            call symput('byvars','yes');
         end;

         *** Allow for by variables to not be restricted by specific variables ***;
         call symput('byvars','yes');
      run;

      %if "&byvars" = "yes" %then %do;
         *** 1) Assign &SIGD from data – i.e. it will calculate number of decimals based on max number of decimals available for &VAR – by &SIGD_BYVAR. ***;
         data _null_;
            set &aval_sum_pre;

            length curvar $30 signig $20;
            curvar = put(&SIGD_BYVAR,best.);
            retain maxcnt 0;
            if index(curvar,'.') = 0 then signig = "1";
            else do;
               *** Define default very long 16 significant digits ***;
               max = ".0000000000000000";
               digcnt = length(substr(curvar,index(curvar,'.')+1));
               if maxcnt < digcnt then do;
                  maxcnt = digcnt;
               end;
               signig = substr(max,1,maxcnt) || "1";
            end;

            %if %upcase("&CAP_3DEC") = "Y" %then %do;
            *** 2) Macro will cap all decimals at 3 and will issue a note in the log. ***;
            if maxcnt > 3 then do;
               put ' ';
               put "NOTE: [M_PREC_DECM] contains a SIGD_BYVAR value with significant digits exceeding maximum of 3."
               "A cap is set at 3 significant digits.";
               put "NOTE: Number of decimals for all statistics were capped at 3 (because CAP_3DEC=Y). " ;
               maxcnt = 3;
               signig = substr(max,1,maxcnt) || "1";
            end;
            %end;
            call symputx('signig',signig);
         run;
 
         data aval_sum&BLOCK.;
            set &aval_sum_pre;
            *** Check for missing values before applying rounding ***;
            if min    ne . then min    = round(min,    &signig.);
            if max    ne . then max    = round(max,    &signig.);
            if mean   ne . then mean   = round(mean,   &signig.);
            if median ne . then median = round(median,  &signig.);
            if std    ne . then std    = round(std,     &signig.);
            if stderr ne . then stderr = round(stderr,  &signig.);
            if lclm   ne . then lclm   = round(lclm,   &signig.);
            if uclm   ne . then uclm   = round(uclm,   &signig.);
            if q1     ne . then q1     = round(q1,     &signig.);
            if q3     ne . then q3     = round(q3,     &signig.);
         run;
      %end;
   %end;

   *** Process Scenario 8) ***;
   %if %upcase("&CAP_3DEC") = "Y" and "&SIGD" = "3" and "&SIGD_BYVAR"="" and "&BYVAR" = "" %then %do;
      data aval_sum&BLOCK.;
         set &aval_sum_pre;
         *** Check for missing values before applying rounding ***;
         if min    ne . then min    = round(min,    .001);
         if max    ne . then max    = round(max,    .001);
         if mean   ne . then mean   = round(mean,   .001);
         if median ne . then median = round(median,  .001);
         if std    ne . then std    = round(std,     .001);
         if stderr ne . then stderr = round(stderr,  .001);
         if lclm   ne . then lclm   = round(lclm,   .001);
         if uclm   ne . then uclm   = round(uclm,   .001);
         if q1     ne . then q1     = round(q1,     .001);
         if q3     ne . then q3     = round(q3,     .001);
      run;
      *** To be clarified by Sy Truong ***;
      *** 1) assign &SIGD from data – i.e. it will calculate number of decimals based on max number of decimals available for &VAR – by &SIGD_BYVAR. ***;
      *** 2) macro will assign &SIGD_BYVAR to the first variable in &BYVAR, and will issue a note in the LOG. ***;
      *** 3) Macro will cap all decimals at 3 and will issue a note in the log. ***;

   %end;

   *** Process 1.1) If &SIGD_BYVAR is missing and &BYVAR is missing, then decimals will be calculated based on just &VAR. ***;
   %if "&SIGD"="" and "&SIGD_BYVAR" = "" and "&BYVAR" = "" %then %do;
      data _null_;
         set &aval_sum_pre;

         length curvar $30 signig $20;
         curvar = put(&VAR,best.);
         retain maxcnt 0;

         if index(curvar,'.') = 0 then signig = "1";
         else do;
            *** Define default very long 16 significant digits ***;
            max = ".0000000000000000";
            digcnt = length(substr(curvar,index(curvar,'.')+1));
            if maxcnt < digcnt then do;
               maxcnt = digcnt;
            end;
            signig = substr(max,1,maxcnt) || "1";
         end;

         %if %upcase("&CAP_3DEC") = "Y" %then %do;
         *** 2) Macro will cap all decimals at 3 and will issue a note in the log. ***;
         if maxcnt > 3 then do;
            put ' ';
            put "NOTE: [M_PREC_DECM] contains a VAR value with signifcant digits exceeding maximum of 3. "
            "A cap is set at 3 significant digits.";
            put "NOTE: Number of decimals for all statistics were capped at 3 (because CAP_3DEC=Y). " ;
            maxcnt = 3;
            signig = substr(max,1,maxcnt) || "1";
         end;
         %end;

         call symputx('signig',signig);
      run;
 
      data _null_;
         put " ";
         put "NOTE: [M_PREC_DECM] User did not specify SIGD (i.e. number of decimals for min/max). "
         "Therefore, macro calculated SIGD from VAR=&VAR.:  SIGD=[&signig.].";
         put " ";
      run;

      *** Create the output summary dataset based on AVAL_SUM_PRE ***;
      data aval_sum&BLOCK.;
         set &aval_sum_pre;
         *** Check for missing values before applying rounding ***;
         if min    ne . then min    = round(min,    &signig.);
         if max    ne . then max    = round(max,    &signig.);
         if mean   ne . then mean   = round(mean,   &signig.);
         if median ne . then median = round(median,  &signig.);
         if std    ne . then std    = round(std,     &signig.);   
         if stderr ne . then stderr = round(stderr,  &signig.);
         if lclm   ne . then lclm   = round(lclm,   &signig.);
         if uclm   ne . then uclm   = round(uclm,   &signig.);
         if q1     ne . then q1     = round(q1,     &signig.);
         if q3     ne . then q3     = round(q3,     &signig.);
      run;
   %end;

   *** Set Significant digit to 2 as the default if it is set to missing ***;
   *** data _null_;
   ***    if compress("&SIGD") = "" then do;
   ***      call symputx('SIGD',"2");
   ***      put "NOTE:[M_PREC_DECM] Since SIGD is not specified, the default value of '2' is set as default.";
   ***   end;
   *** run;             

   *** Process 2) &SIGD will be used to derive variables MIN_ROUND, MEAN_ROUND, and STD_ROUND, STDERR_ROUND in dataset AVAL_SUMxx ***; 
   %if "&SIGD" ne "" %then %do;
      %let fexist=no;
      *** Verify if final dataset is already created ***;
      data _null_;
         if exist("WORK.aval_sum&BLOCK.") then
         call symput('fexist','yes');
      run;
    
      *** Define the format for correct display of number digits based upon rounding ***;
      data _null_;
         %if "&fexist" = "no" %then %do;         
         set &aval_sum_pre;
         %end;
         %else %do;
         set aval_sum&BLOCK.;
         %end;

         *** &SIGD will become variable M_PREC_DECM ***;
         length PREC_DECM $20;
         PREC_DECM = strip("&SIGD");

         *** Calculate MIN_ROUND, MEAN_ROUND, STD_ROUND and STDERR_ROUND ***;
         %if %upcase("&CAP_3DEC") = "N" %then %do;
            if &SIGD=0 then do;
               MIN_ROUND = 0;
               MEAN_ROUND = 0.1;
               STD_ROUND = 0.01;
            end;
            if &SIGD=1 then do;
               MIN_ROUND = 0.1;
               MEAN_ROUND = 0.01;
               STD_ROUND = 0.001;
            end;
            if &SIGD=2 then do;
               MIN_ROUND = 0.01;
               MEAN_ROUND = 0.001;
               STD_ROUND = 0.0001;
            end;
            if &SIGD=3 then do;
               MIN_ROUND = 0.001;
               MEAN_ROUND = 0.0001;
               STD_ROUND = 0.00001;
            end;
            *** Enhanced to handle significant digits greater than 3 ***;
            MIN_ROUND = 1 * 10**-(&SIGD);
            MEAN_ROUND = 1 * 10**-(&SIGD + 1);
            STD_ROUND = 1 * 10**-(&SIGD + 2);      
         %end;
         %else %do;
            if &SIGD=0 then do;
               MIN_ROUND = 0;
               MEAN_ROUND = 0.1;
               STD_ROUND = 0.01;
            end;
            if &SIGD=1 then do;
               MIN_ROUND = 0.1;
               MEAN_ROUND = 0.01;
               STD_ROUND = 0.001;
            end;
            if &SIGD=2 then do;
               MIN_ROUND = 0.01;
               MEAN_ROUND = 0.001;
               *** Enhance rounding logic to increase precision by one additional decimal place but cap at 3***;
               STD_ROUND = 0.001;
            end;
            if &SIGD=3 then do;
               MIN_ROUND = 0.001;
               *** Enhance rounding logic to increase precision by one additional decimal place but cap at 3 ***;
               MEAN_ROUND = 0.001;
               STD_ROUND = 0.001;
            end;
         %end; 

         *** Define format for mean ***;
         if mean_round=0 then call symputx('meanfmt', "10.0");
         if mean_round=0.1 then call symputx('meanfmt', "10.1");
         if mean_round=0.01 then call symputx('meanfmt', "10.2");
         if mean_round=0.001 then call symputx('meanfmt', "10.3");
         if mean_round=0.0001 then call symputx('meanfmt', "11.4");
         if mean_round=0.00001 then call symputx('meanfmt', "12.5");
         if mean_round=0.000001 then call symputx('meanfmt', "12.6");
         if mean_round=0.0000001 then call symputx('meanfmt', "13.7");

         *** Define format for min ***;
         if min_round=0 then call symputx('minfmt', "10.0");
         if min_round=0.1 then call symputx('minfmt', "10.1");
         if min_round=0.01 then call symputx('minfmt', "10.2");
         if min_round=0.001 then call symputx('minfmt', "10.3");
         if min_round=0.0001 then call symputx('minfmt', "11.4");
         if min_round=0.00001 then call symputx('minfmt', "12.5");
         if min_round=0.000001 then call symputx('minfmt', "12.6");
         if min_round=0.0000001 then call symputx('minfmt', "13.7");

         *** Define format for std ***;
         if std_round=0 then call symputx('stdfmt', "10.0");
         if std_round=0.1 then call symputx('stdfmt', "10.1");
         if std_round=0.01 then call symputx('stdfmt', "10.2");
         if std_round=0.001 then call symputx('stdfmt', "10.3");
         if std_round=0.0001 then call symputx('stdfmt', "11.4");
         if std_round=0.00001 then call symputx('stdfmt', "12.5");
         if std_round=0.000001 then call symputx('stdfmt', "12.6");
         if std_round=0.0000001 then call symputx('stdfmt', "13.7");
      run;

      data aval_sum&BLOCK.;
         %if "&fexist" = "no" %then %do;         
         set &aval_sum_pre;
         %end;
         %else %do;
         set aval_sum&BLOCK.;
         %end;

         *** &SIGD will become variable M_PREC_DECM ***;
         length PREC_DECM $20;
         PREC_DECM = strip("&SIGD");

         *** Calculate MIN_ROUND, MEAN_ROUND, STD_ROUND and STDERR_ROUND ***;
         %if %upcase("&CAP_3DEC") = "N" %then %do;
            if &SIGD=0 then do;
               MIN_ROUND = 0;
               MEAN_ROUND = 0.1;
               STD_ROUND = 0.01;
            end;
            if &SIGD=1 then do;
               MIN_ROUND = 0.1;
               MEAN_ROUND = 0.01;
               STD_ROUND = 0.001;
            end;
            if &SIGD=2 then do;
               MIN_ROUND = 0.01;
               MEAN_ROUND = 0.001;
               STD_ROUND = 0.0001;
            end;
            if &SIGD=3 then do;
               MIN_ROUND = 0.001;
               MEAN_ROUND = 0.0001;
               STD_ROUND = 0.00001;
            end;
            *** Extend significant digit handling up to five digits ***;
            if &SIGD=4 then do;
               MIN_ROUND = 0.0001;
               MEAN_ROUND = 0.00001;
               STD_ROUND = 0.000001;
            end;
            if &SIGD=5 then do;
               MIN_ROUND = 0.00001;
               MEAN_ROUND = 0.000001;
               STD_ROUND = 0.0000001;
            end;
            *** Enhanced to handle significant digits greater than 3 ***;
            MIN_ROUND = 1 * 10**-(&SIGD);
            MEAN_ROUND = 1 * 10**-(&SIGD + 1);
            STD_ROUND = 1 * 10**-(&SIGD + 2);   
         %end;
         %else %do;
            if &SIGD=0 then do;
               MIN_ROUND = 0;
               MEAN_ROUND = 0.1;
               STD_ROUND = 0.01;
            end;
            if &SIGD=1 then do;
               MIN_ROUND = 0.1;
               MEAN_ROUND = 0.01;
               STD_ROUND = 0.001;
            end;
            if &SIGD=2 then do;
               MIN_ROUND = 0.01;
               MEAN_ROUND = 0.001;
               STD_ROUND = 0.001;
            end;
            *** Extend significant digit handling up to five digits ***;
            if &SIGD=>3 then do;
               MIN_ROUND = 0.001;
               MEAN_ROUND = 0.001;
               STD_ROUND = 0.001;
            end;
         %end; 

         if _n_ = 1 then do;
            put " ";
            put "NOTE: [M_PREC_DECM] Macro assigned MIN_ROUND=" MIN_ROUND +(-1) ", MEAN_ROUND=" MEAN_ROUND +(-1) 
            ", STD_ROUND=" STD_ROUND ;
         end;

         *** Process 4.1) MIN_ROUND will be used to derive MINC and MAXC. ***;
         if min_round = 0 then do;
            if not missing(MIN) then MINC   = strip(put(round(MIN),10.1));
            if not missing(MAX) then MAXC   = strip(put(round(MAX),10.1));
         end;
         else do;
            if not missing(min) then MINC   = strip(put(round(min  , min_round),&minfmt.));
            if not missing(max) then MAXC   = strip(put(round(max  , min_round),&minfmt.));
         end;
 
         *** Process 4.2) MEAN_ROUND will be used to derive MEANC, MEDIANC, Q1C, Q3C, LCLMC, UCLMC. ***;
         if mean_round = 0 then do;
            *** Enhance handling if missing values for statistics ***;
            if not missing(MEAN) then MEANC   = strip(put(round(MEAN),10.1)); else MEANC = '';
            if not missing(MEDIAN) then MEDIANC = strip(put(round(MEDIAN),10.1)); else MEDIANC = '';
            if not missing(LCLM) then LCLMC   = strip(put(round(LCLM),10.1)); else LCLMC = '';
            if not missing(UCLM) then UCLMC   = strip(put(round(UCLM),10.1)); else UCLMC = '';
            if not missing(Q1) then Q1C     = strip(put(round(Q1),10.1)); else Q1C = '';
            if not missing(Q3) then Q3C     = strip(put(round(Q3),10.1)); else Q3C = '';
         end;
         else do;
            if not missing(mean) then MEANC   = strip(put(round(mean  , mean_round),&meanfmt.));
            if not missing(median) then MEDIANC = strip(put(round(median, mean_round),&meanfmt.));
            if not missing(lclm) then LCLMC   = strip(put(round(lclm  , mean_round),&meanfmt.));
            if not missing(uclm) then UCLMC   = strip(put(round(uclm  , mean_round),&meanfmt.));
            if not missing(q1) then Q1C     = strip(put(round(q1    , mean_round),&meanfmt.));
            if not missing(q3) then Q3C     = strip(put(round(q3    , mean_round),&meanfmt.));
         end;

         *** Process 4.3) STD_ROUND will be used to derive STDC and STDERRC. ***;
         if std_round = 0 then do;
            if not missing(STD) then STDC    = strip(put(round(STD),10.1));
            if not missing(STDERR) then STDERRC = strip(put(round(STDERR),10.1));
         end;
         else do;
            if not missing(std) then STDC    = strip(put(round(std   , STD_ROUND),&stdfmt.));
            if not missing(stderr) then STDERRC = strip(put(round(stderr, STD_ROUND),&stdfmt.));
         end;

         *** Process 4.4) &SIGD=0 MIN_ROUND=0, MEAN_ROUND=0.1, STD_ROUND=.01. ***;
         *** MINC will have no decimals, MEANC will have 1 decimal, STDC will have 2 decimals ***;
         if &sigd=0 and MIN_ROUND=0 and MEAN_ROUND=0.1 and STD_ROUND=.01 then do;
            if not missing(min) then MINC   = strip(put(round(min), best.));
            if not missing(max) then MAXC   = strip(put(round(max), best.));
            if not missing(MEAN) then MEANC   = strip(put(round(MEAN,.1),10.1));
            if not missing(MEDIAN) then MEDIANC = strip(put(round(MEDIAN,.1),10.1));
            if not missing(Q1) then Q1C     = strip(put(round(Q1,.1),10.1));
            if not missing(Q3) then Q3C     = strip(put(round(Q3,.1),10.1));
            if not missing(STD) then STDC    = strip(put(round(STD,.01),10.2));
         end;

         *** Process 5) NC will be just a copy of N ***;
         NC = strip(put(N,best.));

         *** Process 6) MEANSTDC will be calculated as a concatenation of MEANC and STDC, where STDC is enclosed in brackets. Example: xxx (yyyy). ***;
         length part1 part2 $20;
         length MEANSTDC $40;
         *** Enhance checking for missing values ***;
         if missing(meanc) then part1 = 'na';
         else part1 = strip(meanc);
         if missing(stdc) then part2 = 'na';
         else part2 = strip(stdc);
         MEANSTDC = strip(part1) || " (" || trim(part2) || ')';

         *** Process 7) MEANSTDERRC will be calculated as a concatenation of MEANC and STDERRC, where STDERRC is enclosed in brackets. Example: xxx (yyyy).***;
         length MEANSTDERRC $40;
         if missing(meanc) then part1 = 'na';
         else part1 = strip(meanc);
         if missing(STDERRC) then part2 = 'na';
         else part2 = strip(STDERRC);
         MEANSTDERRC = strip(part1) || " (" || trim(part2) || ')';

         *** Process 8) RANGEC will be calculated as a concatenation of MINC and MAXC, separated by commas, without brackers. Example: xxx, yyyy. ***;
         length RANGEC $40;
         if missing(MINC) then part1 = 'na';
         else part1 = strip(MINC);
         if missing(MAXC) then part2 = 'na';
         else part2 = strip(MAXC);
         RANGEC = strip(part1) || ", " || strip(part2);

         *** Process 9) Q1C_Q3C will be calculated as a concatenation of Q1C and Q3C, separated by commas, without brackers. Example: xxx, yyyy. ***;
         length Q1C_Q3C $40;
         if missing(Q1C) then part1 = 'na';
         else part1 = strip(Q1C);
         if missing(Q3C) then part2 = 'na';
         else part2 = strip(Q3C);
         Q1C_Q3C = strip(part1) || ", " || strip(part2) ;

         *** Process 10) CIC will be calculated as a concatenation of LCLMC and UCLMC, separated by commas, without brackers. Example: xxx, yyyy. ***;
         length CIC $40;
         if missing(LCLMC) then part1 = 'na';
         else part1 = strip(LCLMC);
         if missing(UCLMC) then part2 = 'na';
         else part2 = strip(UCLMC);
         CIC = strip(part1) || ", " || strip(part2);
         
         drop part1 part2;

         *** Label variables ***;
         label LCLM = "Lower Confidence Limit for Mean";
         label LCLMC = "Lower Confidence Limit for Mean";
         label MAX = "Max";
         label MAXC = "Max";
         label MEAN = "Mean";
         label MEANC = "Mean";
         label MEANSTDC = "Mean (SD)";
         label MEANSTDERRC = "Mean (SE)";
         label MEAN_ROUND = "Mean Round";
         label MEDIAN = "Median";
         label MEDIANC = "Median";
         label MIN = "Min";
         label MINC = "Min";
         label MIN_ROUND = "Min Round";
         label N = "n";
         label NC = "n";
         label Q1 = "Q1";
         label Q3 = "Q3";
         label Q1C = "Q1";
         label Q1C_Q3C = "Q1, Q3";
         label Q3C = "Q3C";
         label RANGEC = "Min, Max";
         label STD = "SD";
         label STDC = "SD";
         label STDERR = "SE";
         label STDERRC = "SE";
         label STD_ROUND = "SD Round";
         label UCLM = "Upper Confidence Limit for Mean";
         label UCLMC = "Upper Confidence Limit for Mean";
      run;      
   %end;

   %let datexist=no;
   data _null_;
      if exist ("aval_sum&BLOCK.") then 
      call symput('datexist','yes');
   run;

   *** Process 2.6) Output Datasets /Macro Variables/ Global Macro Variables/Formats ***;
   %if "&datexist" = "yes" %then %do;
      data aval_sum&BLOCK.;
         set aval_sum&BLOCK.;
         drop _type_ _freq_;
      run;
   %end;
   

   *** Process 3) Macro will provide a note in the log, stating (for each &SIGD_BYVAR, if &SIGD_BYVAR is not missing) ***; 
   data _null_;
      SIGD = strip("&SIGD");
      if SIGD ne '' then do;
         put "NOTE: [M_PREC_DECM] User specified '&SIGD' for parameter SIGD. ";
         put ' ';
      end;
   run;

   
   *** Mark the end of parameter checking ***;
   %endcheck:

%mend M_PREC_DECM;
