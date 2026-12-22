/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_AVAL_SUM_TRANS.SAS
 * DESCRIPTION:       Macro will transpose the AVAL_SUM or AVAL_COUNT dataset.
 *                    It will create a output tranposed dataset with the suffix _TRANSSUFFIX.  
 *                    For example, AVAL_SUM2 will generate AVAL_SUM_TRANS2
 * DATA SETS USED:    - AVAL_SUMSUFFIX or COUNT_SUMSUFFIX 
 * Parameter: AVAL_INPUT (req) - Input SAS dataset name  (i.e. AVAL_SUM1 or AVAL_COUNT2)
 *            AVAL_OUTPUT (opt) - Output SAS dataset name  (i.e. AVAL_TRANS1)
 *            TRANS_BY (req) - Tranpose BY variables 
 *            TRANS_VAR (req) - Tranpose variables value
 *            TRANS_ID (req) - The ID variable used in the transpose
 *            TRT_VAR (opt) - Treatment variable used as prefix for transpose
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_AVAL_SUM_TRANS (AVAL_INPUT=, AVAL_OUTPUT=, TRANS_BY=, TRANS_VAR=, TRANS_ID=, TRT_VAR=, DEBUG=N);
   *** Document in log what parameter value specified ***;
   data _null_;
      aval_input = symget('AVAL_INPUT');
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: AVAL_INPUT PROCESSED - " aval_input;
      PUT "ALERT:I: AVAL_OUTPUT PROCESSED - &AVAL_OUTPUT.";
      PUT "ALERT:I: TRANS_BY PROCESSED - &TRANS_BY.";
      PUT "ALERT:I: TRANS_VAR PROCESSED - &TRANS_VAR.";
      PUT "ALERT:I: TRANS_ID PROCESSED - &TRANS_ID.";      
      PUT "ALERT:I: TRT_VAR PROCESSED - &TRT_VAR.";      
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_AVAL_SUM_TRANS] is currently running macro %m_aval_sum_trans version 1.0.';
      put " ";
   run;

   *** Capture datasets in the work library at the beginning of the macro ***;
   *** Stored as a dataset (not a macro variable/character string) so there is no length limit ***;
   %local _ast_outnm _ast_delcnt;
   %let _ast_outnm=;
   %let _ast_delcnt=0;
   proc sql noprint;
      create table _ast_snap as
      select distinct upcase(memname) as memname length=32
      from sashelp.vtable
      where upcase(libname) = 'WORK'
        and upcase(memtype) = 'DATA';
   quit;

   *** Initialize er ror checking condition ***;
   %let _err=no;

   data _null_;
      aval_input = strip(symget('AVAL_INPUT'));
      if aval_input = "" then do;
         put " ";
         put "ER" "ROR: [m_aval_sum_trans] is missing required parameter AVAL_INPUT. "
             "This specifies the name of the dataset used as input to be transposed.";
         put " ";
         call symput('_err','yes');
      end;
      if "&TRANS_VAR" = "" then do;
         put " ";
         put "ER" "ROR: [m_aval_sum_trans] is missing required parameter TRANS_VAR. "
             "This specifies the variable name which contains values to be transposed.";
         put " ";
         call symput('_err','yes');
      end;
      if "&TRANS_ID" = "" then do;
         put " ";
         put "ER" "ROR: [m_aval_sum_trans] is missing required parameter TRANS_ID. "
             "This specifies the name of the ID variable used to transpose the dataset.";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Added optional parameter TRT_VAR for prefix transpose variable ***;
   %if %length(&trt_var) %then %do;
      *** Verify if the variable exists ***;
      proc contents data = &aval_input out=v_trt_var noprint;
      run;

      data _null_;
         set v_trt_var end=eof;
         retain trtvar_exist 0;
         if upcase(name) = strip(upcase("&trt_var")) then trtvar_exist=1;
         if eof and trtvar_exist=0 then do;
            put "ER" "ROR: [m_aval_sum_trans] contains an invalid variable: &trt_var not found in dataset: &aval_input..";
            put " ";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;


   *** Check for invalid parameter AVAL_INPUT ***;
   data _null_;
      aval_input = strip(symget('AVAL_INPUT'));
      parens = index(aval_input,'(') ;
      if parens > 0 then aval_input = substr(aval_input,1,parens-1);

      if exist(aval_input) = 0 then do;
         curvar = symget('AVAL_INPUT');
         put " ";
         put "ER" "ROR: [m_aval_sum_trans] contains an invalid value for parameter AVAL_INPUT '" curvar +(-1) "'. "
             "This specifies the name of the dataset used as input to be transposed.";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;
   
   *** Check for invalid parameter TRANS_BY ***;
   data _null_;
      length curvar $100;
      aval_input = strip(symget('AVAL_INPUT'));
      parens = index(aval_input,'(') ;
      if parens > 0 then aval_input = substr(aval_input,1,parens-1);
      dsid=open(AVAL_INPUT, "i");

      *** Handle multiple TRANS_BY variables ***;
      TRANS_BY = strip("&TRANS_BY");
      count=countw(trans_by,' ');
      do i = 1 to count;
         curvar=scan(trans_by,i,' ');
         varpos=varnum(dsid, curvar);
         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_sum_trans] contains an invalid variable: " curvar "for parameter TRANS_BY '&TRANS_BY'. "
                "This specifies the name of the BY variables to be transposed.";
            put " ";
            call symput('_err','yes');
         end;
      end;

      *** Handle multiple TRANS_VAR variables ***;
      TRANS_VAR = strip("&TRANS_VAR");
      count=countw(TRANS_VAR,' ');
      do i = 1 to count;
         curvar=scan(TRANS_VAR,i,' ');
         varpos=varnum(dsid, curvar);
         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_sum_trans] contains an invalid variable: " curvar "for parameter TRANS_VAR '&TRANS_VAR'. "
                "This specifies the name of the transpose variables.";
            put " ";
            call symput('_err','yes');
         end;
      end;

      *** Handle multiple TRANS_ID variables ***;
      TRANS_ID = strip("&TRANS_ID");
      count=countw(TRANS_ID,' ');
      do i = 1 to count;
         curvar=scan(TRANS_ID,i,' ');
         varpos=varnum(dsid, curvar);
         if varpos = 0 then do;
            put " ";
            put "ER" "ROR: [m_aval_sum_trans] contains an invalid variable: " curvar "for parameter TRANS_ID '&TRANS_ID'. "
                "This specifies the name of the ID variable for transpose.";
            put " ";
            call symput('_err','yes');
         end;
      end;

      rc=close(dsid);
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

   proc contents data = &AVAL_INPUT
      out = vsort noprint;
   run;

   proc sort data = vsort;
      by sortedby;
   run;

   *** Verify if there are any labels ***;
   %let vlabel=;
   data _null_;
      set vsort;
      if compress(label) ne '' then
      call symputx('vlabel','_label_');
   run;

   *** Identify the treatment variable to be used for Prefix if not specified ***;
   %if %length(&trt_var)=0 %then %do;
      %let trt_var=;
      data _null_;
         set vsort;
         if index(lowcase(name),'trt') > 0 or 
            index(lowcase(label),'treat') > 0 then do;
            call symputx('trt_var',name);
         end;
      run;
   %end;
   
   ** Verify if there are sort variables ***;
   %let sortvars=_none_;
   data _null_;
      length sortvars $200;
      set vsort;
      retain sortvars;

      if sortedby = 1 then sortvars = trim(name);
      if sortedby > 1 then sortvars = trim(sortvars) || " " || trim(name);
      call symputx('sortvars',sortvars);
   run;

   %let _sorted=yes;
   data _null_;
      if "&sortvars" = "_none_" or "&sortvars" = "" then do;
         call symput('_sorted','no');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Identify the suffix of the input dataset ***;
   data _null_;
      aval_input = upcase(trim(symget('AVAL_INPUT')));
      suffix = tranwrd(aval_input,'AVAL_SUM','');
      suffix = tranwrd(suffix,'AVAL_COUNT','');
      suffix = tranwrd(suffix,'AVAL_ALLDATA','');
      
      *** Remove any where clauses ***;
      if index(suffix,'(') then do;
         suffix = substr(suffix,1,index(suffix,'(')-1);
      end;

      *** Verify if the suffix is numeric ***;
      v_suffix = suffix;
      v_suffix = tranwrd(v_suffix,'0','');
      v_suffix = tranwrd(v_suffix,'1','');
      v_suffix = tranwrd(v_suffix,'2','');
      v_suffix = tranwrd(v_suffix,'3','');
      v_suffix = tranwrd(v_suffix,'4','');
      v_suffix = tranwrd(v_suffix,'5','');
      v_suffix = tranwrd(v_suffix,'6','');
      v_suffix = tranwrd(v_suffix,'7','');
      v_suffix = tranwrd(v_suffix,'8','');
      v_suffix = tranwrd(v_suffix,'9','');
     
      if compress(v_suffix) ne '' then do;
        length aval_input $200;
         aval_input = symget('AVAL_INPUT');
         put " ";
         put "ER" "ROR: [m_aval_sum_trans] input dataset: " aval_input "is invalid or "
             "contains an invalid suffix number.";
         put " ";
         call symput('_err','yes');
      end;
      else call symputx('suffix',suffix);
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Create a copy of the input dataset so not change it ***;
   data _null_;
      curin = symget('AVAL_INPUT');
      if index(curin,'(') > 0 then
      curin = substr(curin,1,index(curin,'(')-1);
      curin = "cur_" || strip(curin);
      call symputx('CUR_INPUT', curin);
   run;

   data &CUR_INPUT;
      set &AVAL_INPUT.;
   run;

   *** Derive the output dataset based upon the input dataset ***;
   %if "&AVAL_OUTPUT" = "" %then %do;
   data _null_;
      length AVAL_OUTPUT $200;

      AVAL_INPUT = upcase(strip("&AVAL_INPUT"));
      AVAL_OUTPUT = AVAL_INPUT;
      AVAL_OUTPUT = tranwrd(AVAL_OUTPUT,'AVAL_SUM','AVAL_SUM_TRANS');
      AVAL_OUTPUT = tranwrd(AVAL_OUTPUT,'AVAL_COUNT','AVAL_COUNT_TRANS');
      call symputx('AVAL_OUTPUT',AVAL_OUTPUT);
   run;
   %end;

   *** Sort the dataset if it is not done so ***; 
   %if "&_sorted" = "no" %then %do;
      data _null_;
         sortvars = strip("&TRANS_VAR");
         call symputx('sortvars',sortvars);

         if compress("&trans_by") = '' then do;
            put "WA" "RNING: [m_aval_sum_trans] is missing required parameter TRANS_BY. "
            "This specifies the by variable names to be transposed. "
            "The following variables will be used: '" sortvars +(-1) "'.";
            put " ";

            call symputx('trans_by',sortvars);         
         end;
      run;
      
      proc sort data = &CUR_INPUT.;
         by %if "&subgrp" ne "" %then %do; &subgrp %end;         
            &TRANS_BY.;
      run;
   %end;

   *** Apply the transpose ***;
   proc transpose data=&CUR_INPUT. out=&AVAL_OUTPUT /*(drop=_name_ &vlabel)*/
      %if "&trt_var" ne "" %then %do;
      prefix=&trt_var
      %end;
      ;      
      by %if "&subgrp" ne "" %then %do; &subgrp %end;         
         &TRANS_BY.;
      var &TRANS_VAR.;
      id &TRANS_ID.;
   run;

   ** Check if we have 1 variable for all the treatment values in BIGN data. If the variable is missing then create variable with 0**;
   proc sql noprint;
      select distinct TYPE into: cur_jm_type 
      from &CUR_INPUT.
   quit;

   data _null_;
      call symputx("CUR_INPUT_XX",scan(symget('AVAL_INPUT'),1,'('));
   run;

   *** Create macro variable for Treatment Variables with integer suffix ***;
   proc sql noprint; 
      select distinct ("&trt_var."||strip(put(int(trtvarn),best.))) into: transtrtlist separated by ' '
      from &CUR_INPUT_XX.;
   quit;

   %put NOTE: The macro variable TRANSTRTLIST=&TRANSTRTLIST..;

   %if %upcase(&&cur_jm_type.)=COUNT %then %do;
      data &AVAL_OUTPUT.;
         set &AVAL_OUTPUT.;
            array __transarr{*} $ &transtrtlist.;                             
               do i=1 to dim(__transarr);                           
                  if __transarr(i) eq '' or 
                        (__transarr(i) ne '' and input(compress(__transarr(i),'', 'ACFHPU'),best.) in(.)) then __transarr(i)='0';
               end;                             
      run;
   %end;
   %if %upcase(&&cur_jm_type.)=SUMMARY %then %do;
      data &AVAL_OUTPUT.;
         set &AVAL_OUTPUT.;
            array __transarr{*} $ &transtrtlist.;                             
               do i=1 to dim(__transarr);                           
                  if upcase(_name_)='NC'  and (__transarr(i) eq '' or 
                        (__transarr(i) ne '' and input(compress(__transarr(i),'', 'ACFHPU'),best.) in(.))) then __transarr(i)='0';
               end;                             
      run;
   %end;

   *** Verify if _label_ is created ***;
   proc contents data= &AVAL_OUTPUT
      out=vlabel noprint;
   run;
   %let vlabel=no;
   data _null_;
      set vlabel;
      if upcase(name) = '_LABEL_' then
      call symput('vlabel','yes');
   run;
   %if "&vlabel" = "yes" %then %do;
      data &AVAL_OUTPUT;
         length AVAL_NAMEC $2000;
         set &AVAL_OUTPUT;

         *** Assign AVAL_NAMEC to _Label_ is missing ***;
         aval_namec = _label_;
         *** drop _label_;
      run;      
   %end;

   *** Sort if more than nine blocks with enhanced BLOCK number variable ***;
   data _null_;
      set &AVAL_OUTPUT;
      retain datcnt 0;
      datcnt=max(datcnt,input(block,best.));
      call symputx('datcnt',datcnt);
   run;

   %if &datcnt > 9 %then %do;
      data aval_output;
         set &AVAL_OUTPUT;
         datcnt=input(block,best.);
      run;

      proc sort data = aval_output;
         by datcnt;
      run;

      data &AVAL_OUTPUT;
         set aval_output;
         drop datcnt;
      run;
   %end;

   *** Keep Track of output dataset and TYPE for use in M_PGBRK ***;
   data _curout;
      length aval_output type $80;
      type=strip("&&cur_jm_type.");
      aval_output=strip("&aval_output");
   run;

   %if %sysfunc(exist(_OUT_TRANS)) %then %do;
      data _out_trans;
         set _out_trans _curout;
      run;
   %end;
   %else %do;
      data _out_trans;
         set _curout;
      run;
   %end;
   
   *** Mark the end of parameter checking ***;
   %endcheck:

   *** Clean up WORK library datasets unless the debug option is specified ***;
   *** The output dataset is always protected: derive its member name (without library or dataset options) ***;
   data _null_;
      length outnm $200;
      outnm = upcase(strip(scan(symget('AVAL_OUTPUT'),1,'(')));
      if index(outnm,'.') then outnm = scan(outnm,2,'.');
      call symputx('_ast_outnm',strip(outnm));
   run;

   %if "%upcase(&debug)" = "N" or "%upcase(&debug)" = "NO" %then %do;
      *** Anti-join: datasets now in WORK that were NOT in WORK when the macro started ***;
      *** The output dataset and _OUT_TRANS (used by M_PGBRK) are always excluded explicitly ***;
      proc sql noprint;
         create table _ast_del as
         select a.memname
         from (select distinct upcase(memname) as memname length=32
               from sashelp.vtable
               where upcase(libname) = 'WORK'
                 and upcase(memtype) = 'DATA') as a
              left join _ast_snap as b
              on a.memname = b.memname
         where b.memname is null
           and a.memname not in ('_OUT_TRANS', '_AST_SNAP', '_AST_DEL', "%upcase(&_ast_outnm)");
         select count(*) into :_ast_delcnt trimmed
         from _ast_del;
      quit;

      %if &_ast_delcnt > 0 %then %do;
         %put NOTE: [AVAL_SUM_TRANS] deleting &_ast_delcnt temporary dataset(s) from WORK (output dataset &_ast_outnm is retained).;
         *** CALL EXECUTE builds the DELETE list, so there is no macro variable length limit ***;
         data _null_;
            set _ast_del end=eof;
            if _n_ = 1 then call execute('proc datasets library=work nolist nowarn; delete');
            call execute(' ' || nliteral(strip(memname)));
            if eof then call execute('; quit;');
         run;
      %end;
   %end;

   *** Always remove the bookkeeping datasets created by this macro ***;
   proc datasets library=work nolist nowarn;
      delete _ast_snap _ast_del;
   quit;

%mend M_AVAL_SUM_TRANS;
