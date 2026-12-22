/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_BIGN.SAS
 * DESCRIPTION:       Macro used to produce denominator in JM BIGN dataset 
 *                    for calculating percentages of count tables in M_AVAL_COUNT macro.
 * DATA SETS USED:    - None
 * Parameter: INDSN (req) - Input SAS dataset name  (i.e. ADSL)
 *                    should have vars: &CNTVAR &VAR &TRTVARN 
 *                    optional: &TRTVAR &BYVAR 
 *            CNTVAR (opt) - Primay Key, such as Subject Identifiers: USUBJID, SUBJID. (default: USUBJID)                
 *            TRTVARN (req) - Treatment variable name  (i.e. TRTN)                         
 *            TRTVAR (opt) - Character equivalent of &TRTVARN. (i.e. TRTNC)
 *            TRTFMT (opt) - Name of the format which will be applied to &TRTVARN 
 *                              in order to create BIGNXX.BIGN_LABEL
 *            BIGN_WHERE (opt) - Sub-setting criteria (sub- setting criteria without IF /WHERE clause and start without �(�)
 *            SUFFIX (req) - Suffix of the Output Datasets
 *            SUBGRP (opt) - Summarize the data by subgroup variable.
 *            DEBUG (opt) - Debug options invoked (Y or N). Default value: N. 
 *            VERSION (req) - Version of the macro. Default value: 1.0
 *            
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/
%macro M_BIGN (INDSN=, CNTVAR=usubjid, TRTVARN=, TRTVAR=, TRTFMT=, 
                    BIGN_WHERE=, SUFFIX=, DEBUG=N, SUBGRP=, VERSION=1.0);

   *** Handle case where BIGN_WHERE contains double quotes ***;
   data _null_;
      length curwhere $1000;
      curwhere = symget('BIGN_WHERE');
      if index(curwhere,'"') > 0 then do;
         curwhere=strip(tranwrd(curwhere,'"',"'"));
         call symputx('BIGN_WHERE',curwhere);
      end;
   run;

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN PROCESSED - &INDSN.";
      PUT "ALERT:I: CNTVAR PROCESSED - &CNTVAR.";
      PUT "ALERT:I: TRTVARN PROCESSED - &TRTVARN.";
      PUT "ALERT:I: TRTVAR PROCESSED - &TRTVAR.";
      PUT "ALERT:I: TRTFMT PROCESSED - &TRTFMT.";
      PUT "ALERT:I: BIGN_WHERE PROCESSED - &BIGN_WHERE.";
      PUT "ALERT:I: SUFFIX PROCESSED - &SUFFIX.";
      PUT "ALERT:I: SUBGRP PROCESSED - &SUBGRP.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_BIGN] is currently running macro %m_bign version 1.1.';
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

   *** Verify if debug is valid ***;
   %let _err=no;
   data _null_;
      debug=upcase(strip("&debug"));
      if debug not in("N","Y") then do;
         put ' ';
         put "ER" "ROR:[m_bign] An invalid character has specified to the parameter DEBUG=&DEBUG.. "
             'Only "Y" or "N" are permitted. Please specify proper DEBUG.';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Determine whether a usable treatment classification is available.        ***;
   *** Treatment is treated as undefined when any of the following is true:      ***;
   ***    - TRTVARN is blank                                                  ***;
   ***    - TRTVARN names a variable that is not on INDSN                  ***;
   ***    - TRTVARN is character and no TRTVAR was supplied                ***;
   ***    - TRTVARN is numeric but is missing on every observation            ***;
   ***    - TRTFMT cannot be loaded and no TRTVAR is available to rebuild it ***;
   %let _trtvarn_type=;
   %let _trtvarn_exists=0;
   %let _trtvarn_allmiss=0;
   %let _no_treatment=0;
   %let _trtfmt_ok=0;
   %let _trtfmt_built=0;
   %let _notrt_reason=;

   %if %length(%superq(TRTVARN)) = 0 %then %do;
      %let _no_treatment=1;
      %let _notrt_reason=TRTVARN was not specified;
   %end;
   %else %do;
      data _null_;
         length _type $1;
         dsid = open("&indsn",'I');
         if dsid > 0 then do;
            vnum = varnum(dsid,"&TRTVARN");
            if vnum > 0 then do;
               call symputx('_trtvarn_exists','1','L');
               _type = vartype(dsid,vnum);
               call symputx('_trtvarn_type',_type,'L');
            end;
            rc = close(dsid);
         end;
      run;

      %if &_trtvarn_exists = 0 %then %do;
         %let _no_treatment=1;
         %let _notrt_reason=TRTVARN=&TRTVARN is not a variable on &INDSN;
      %end;
      %else %if %upcase(%superq(_trtvarn_type)) = C and
                %length(%superq(TRTVAR)) = 0 %then %do;
         %let _no_treatment=1;
         %let _notrt_reason=TRTVARN=&TRTVARN is character and no TRTVAR was supplied;
      %end;
      %else %if %upcase(%superq(_trtvarn_type)) = N %then %do;
         *** A numeric treatment variable that is missing on every row cannot classify anything. ***;
         %let _trtvarn_allmiss=1;
         data _null_;
            set &indsn;
            if not missing(&TRTVARN) then do;
               call symputx('_trtvarn_allmiss','0','L');
               stop;
            end;
         run;
         %if &_trtvarn_allmiss = 1 %then %do;
            %let _no_treatment=1;
            %let _notrt_reason=TRTVARN=&TRTVARN is missing on every observation of &INDSN;
         %end;
      %end;
   %end;

   *** Resolve TRTFMT to an actual catalog entry and confirm its TYPE. ***;
   *** _TRTCLASS is numeric, so only a NUMERIC format can be applied to it. ***;
   *** %M_GEN_TRT_FMT builds its treatment format from a CHARACTER treatment ***;
   *** variable, which produces $<name> only. Applying that character format to the ***;
   *** numeric class variable caused SAS message 484-185 for format $TRT, resulting ***;
   *** in a single collapsed PROC MEANS class level and an incorrect TRTVAR value. ***;
   *** This resolution runs on every invocation, not only when DEBUG=Y. ***;
   %let _fmtbase=;
   %let _trtfmt_num=0;
   %let _trtfmt_chr=0;
   %let _lblvar=;
   %let _trtfmt_rows=0;

   %if &_no_treatment = 0 and %length(%superq(TRTFMT)) > 0 %then %do;
      %let _fmtbase=%upcase(%sysfunc(compress(%superq(TRTFMT),$.)));

      proc sql noprint;
         *** Numeric format, for example TRT. ***;
         select count(*) into :_trtfmt_num trimmed
         from dictionary.formats
         where fmttype = 'F'
           and substr(fmtname,1,1) ne '$'
           and upcase(fmtname) = "&_fmtbase";

         *** Character format of the same base name, for example $TRT. ***;
         select count(*) into :_trtfmt_chr trimmed
         from dictionary.formats
         where fmttype = 'F'
           and substr(fmtname,1,1) = '$'
           and upcase(substr(fmtname,2)) = "&_fmtbase";
      quit;

      %if &_trtfmt_num > 0 %then %let _trtfmt_ok=1;

      %if &_trtfmt_ok = 0 %then %do;
         data _null_;
            put ' ';
            put 'WAR' "NING:[m_bign] TRTFMT=&TRTFMT. is not loaded as a numeric format.";
            %if &_trtfmt_chr > 0 %then %do;
               put 'WAR' "NING:[m_bign] Only the character format $&_fmtbase.. is loaded. A character "
                   "format cannot be applied to the numeric class variable built from TRTVARN=&TRTVARN..";
            %end;
            put ' ';
         run;

         *** Identify a character variable that can supply the treatment label.         ***;
         *** TRTVAR is preferred. If TRTVAR is unspecified, use a character       ***;
         *** variable whose name matches the format base name, following the naming     ***;
         *** convention used by %M_GEN_TRT_FMT (format $TRT from variable TRT).        ***;
         %if %length(%superq(TRTVAR)) > 0 %then %let _lblvar=&TRTVAR;
         %else %do;
            data _null_;
               dsid = open("&indsn",'I');
               if dsid > 0 then do;
                  vnum = varnum(dsid,"&_fmtbase");
                  if vnum > 0 then do;
                     if vartype(dsid,vnum) = 'C' then
                        call symputx('_lblvar',"&_fmtbase",'L');
                  end;
                  rc = close(dsid);
               end;
            run;

            %if %length(%superq(_lblvar)) > 0 %then %do;
               data _null_;
                  put "NOTE: [m_bign] TRTVAR was not supplied. Character variable "
                      "&_lblvar. will be used to derive the treatment label.";
               run;
            %end;
         %end;

         *** Build the missing NUMERIC counterpart of the treatment format from the ***;
         *** TRTVARN and label-variable pairs present on the input dataset.       ***;
         %if %length(%superq(_lblvar)) > 0 and
             %upcase(%superq(_trtvarn_type)) = N %then %do;

            data _trtfmt_cntlin;
               length fmtname $32 type $1 start end $40 label $200;
               keep fmtname type start end label;
               set &indsn (keep=&TRTVARN &_lblvar);
               where not missing(&TRTVARN);
               fmtname = "&_fmtbase";
               type    = 'N';
               start   = strip(put(&TRTVARN,best.));
               end     = start;
               %if &_trtfmt_chr > 0 %then %do;
                  *** Route the label through the existing character format so that the ***;
                  *** numeric and character formats stay consistent with each other.     ***;
                  label = strip(put(&_lblvar, $&_fmtbase..));
               %end;
               %else %do;
                  label = strip(&_lblvar);
               %end;
               if missing(label) then label = strip(&_lblvar);
            run;

            proc sort data=_trtfmt_cntlin nodupkey;
               by start;
            run;

            data _null_;
               if 0 then set _trtfmt_cntlin nobs=_n;
               call symputx('_trtfmt_rows',_n,'L');
               stop;
            run;

            %if &_trtfmt_rows > 0 %then %do;
               proc format cntlin=_trtfmt_cntlin;
               run;

               %let TRTFMT=&_fmtbase;
               %let _trtfmt_ok=1;
               %let _trtfmt_built=1;

               data _null_;
                  put "NOTE: [m_bign] Numeric format &_fmtbase.. was built from TRTVARN=&TRTVARN "
                      "and &_lblvar. with &_trtfmt_rows. treatment level(s).";
               run;
            %end;
            %else %do;
               %let _no_treatment=1;
               %let _notrt_reason=No nonmissing TRTVARN values were available to build numeric format &_fmtbase.;
            %end;
         %end;
         %else %do;
            *** No numeric format and no character variable to derive labels from. ***;
            %let _no_treatment=1;
            %let _notrt_reason=Numeric format &_fmtbase. is not loaded and no character treatment variable is available to build it;
         %end;
      %end;
   %end;

   *** Neutralize TRTFMT whenever it is unusable so that no downstream PUT() ***;
   *** statement can reference a format that does not exist.                     ***;
   %if &_trtfmt_ok = 0 %then %let TRTFMT=;

   %if &_no_treatment = 1 %then %do;
      data _null_;
         put ' ';
         put "NOTE: [m_bign] No usable treatment classification is defined for this analysis.";
         put "NOTE: [m_bign] Reason: &_notrt_reason..";
         put "NOTE: [m_bign] A single treatment class labeled Total will be used.";
         put ' ';
      run;
   %end;
   %else %do;
      *** For a treatment analysis, require either a treatment format or character treatment variable. ***;
      data _null_;
         if compress("&TRTFMT") = '' and compress("&TRTVAR") = '' then do;
            put ' ';
            put 'ER' "ROR:[m_bign] Please specify either macro parameter TRTFMT or TRTVAR. ";
            put ' ';
            call symput('_err','yes');            
         end;     
      run;
   %end;

   *** Check for empty or missing values in the input dataset ***;
   *** Initialize NOBS because a DATA step does not iterate for a zero-row input. ***;
   %let nobs=0;
   %let vmiss=yes;
   data _null_;
      set &indsn end=eof;
      %if &_no_treatment = 1 %then %do;
         call symputx('vmiss','no');
      %end;
      %else %do;
         if not missing(&trtvarn) then call symputx('vmiss','no');
      %end;
      if eof then call symputx('nobs',_n_);
   run;

   data _null_;
      if &nobs = 0 then do;
         put ' ';
         put 'NOTE: [m_bign] Input dataset &indsn contains 0 observations.';
         put 'NOTE: [m_bign] An empty BIGN&SUFFIX output dataset will be created.';
         put ' ';
      end;
      else if "&vmiss" = "yes" then do;
         put ' ';
         put 'WAR' "NING:[m_bign] contains missing values for parameter TRTVARN=&trtvarn..";
         put ' ';
      end;
   run;

   *** Apply debugging er ror checking if specified ***;
   %if %upcase("&debug") = "Y" or %upcase("&debug") = "YES" %then %do;
      %let _err=no;
      data _null_;
         if compress("&INDSN") = '' then do;
            put ' ';
            put "ER" "ROR:[m_bign] Macro parameter INDSN is required. "
            "Please specify it.";
            put 'NOTE: Input dataset name, adam.adsl /test etc.  This can be two level or work dataset.';
            call symput('_err','yes');
         end;
         if compress("&CNTVAR") = '' then do;
            put ' ';
            put "WARNING:[m_bign] is missing required parameter: CNTVAR.";
            put "NOTE: The default 'usubjid' variable will be applied. Variable to be counted to produce Bign.";
            call symputx('cntvar',"usubjid");
         end;
         if compress("&TRTVARN") = '' and &_no_treatment = 0 then do;
            put ' ';
            put "ER" "ROR:[m_bign] Macro parameter TRTVARN is required. "
            "Please specify it.";
            put 'NOTE: Numeric version of the grouping variable.  Examples are: trt01an, trt01pn etc.';
            call symput('_err','yes');
         end;
         if compress("&SUFFIX") = '' then do;
            put ' ';
            put "ER" "ROR:[m_bign] The macro parameter SUFFIX is required. "
            "Please specify it.";
            put 'NOTE: Suffix of the Output Datasets.  For example, if &SUFFIX=2, then '
            'output dataset will be BIGN2.';
            call symput('_err','yes');
         end;
      
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Verify invalid parameter values ***;
      data _null_;
         if compress("&VERSION") not in("1","1.0") then do;
            put ' ';
            put "ER" "ROR:[m_bign] contains an invalid value for parameter: VERSION.";
            put 'NOTE: Version of the macro.  Default value: 1.0.';
            call symput('_err','yes');
         end;
         if upcase(compress("&DEBUG")) not in("N","Y","NO","YES") then do;
            put ' ';
            put "ER" "ROR:[m_bign] contains an invalid value for parameter: DEBUG.";
            put 'NOTE: Debug options invoked.  Default value: N. ';
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Identify formats currently defined ***;
      proc sql noprint;
         create table curfmt
         as select libname, fmtname, source
         from dictionary.formats
         where source='C' ;
      quit; 

      %let c_trtfmt=0;
      data _null_;
         curfmt = strip(upcase("&TRTFMT"));
         length fmtname2 $32;
         set curfmt;
         fmtname2 = compress(tranwrd(fmtname,'$',''));
         if curfmt = fmtname2 then call symputx('c_trtfmt','1');
      run;

      data _null_;
         if &_no_treatment = 0 and &c_trtfmt = 0 and compress("&TRTFMT") ne '' then do;
            put ' ';
            put "ER" "ROR:[m_bign] Format TRTFMT='%upcase(&trtfmt)' does not exist. "
            "Please specify correct TRTFMT.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Verify valid values for BIGN_WHERE ***;
      data _null_;
         length curwhere $1000;
         curwhere=strip(symget('BIGN_WHERE'));
         if index(upcase(curwhere),"IF") = 1 or
            index(upcase(curwhere),"WHERE") = 1 or
            index(upcase(curwhere),"(") = 1 then do;
            put ' ';
            put 'ER' 'ROR:[m_bign] macro parameter BIGN_WHERE cannot contain any WHERE/IF clause and cannot start'
                '      with "(". Specify the sub-setting criteria without them.';
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Verify valid values for SUFFIX ***;
      data _null_;
         suffix = input("&suffix",best.);
         if suffix = . or suffix < 0 or suffix > 99 or (int(suffix) ne suffix) then do;
            put ' ';
            put 'ER' "ROR:[m_bign] macro parameter SUFFIX=&SUFFIX should contain only integers >=0. "
            "Please specify proper SUFFIX."  ;
            call symput('_err','yes');
         end;

         *** Verify if the dataset already exists ***;
         if exist("BIGN&SUFFIX.") then do;
            put ' ';
            put 'WA' "RNING:[m_bign] Data set BIGN&SUFFIX exists prior to running "
            "this macro and will be overwritten."  ;
            put ' ';            
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Verify valid values for indsn ***;
      data _null_;
         *** Verify if the dataset exists ***;
         if exist("&indsn")=0 then do;
            put ' ';
            put 'ER' "ROR:[m_bign] Dataset INDSN=&INDSN does not exist. Please specify "
            "the proper dataset in INDSN parameter."  ;
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
 
      *** Verify the wrong variable type ***;
      %**let indsn=v_indsn;
      proc contents data = &indsn
         out= var_jm_indsn noprint;
      run;

      *** Verify variable type for TRTVAR and TRTVARN ***;
      data _null_;
         set var_jm_indsn;
         if upcase(name) = upcase("&TRTVAR") and type = 1 then do;
            put ' ';
            put 'ER' "ROR:[m_bign] Variable TRTVAR='&TRTVAR' should contain values "
            "in character format. Please specify proper TRTVAR.";
            call symput('_err','yes');
         end;
         if &_no_treatment = 0 and upcase(name) = upcase("&TRTVARn") and type = 2 then do;
            put ' ';
            put 'ER' "ROR:[m_bign] The variable specified as TRTVARN='&TRTVARN' must be of numeric type.  "
            "Please update the input dataset to contain the corrrect variable type.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      %let v_cntvar=0;
      %let v_trtvarn=0;
      %let v_trtvar=0;
      data _null_;
         set sashelp.vcolumn;

         length c_libname $8 c_memname $32;

         *** Decipher if the dataset is WORK area ***;
         if index("&indsn",".") > 0 then do;
            c_libname = upcase(substr("&indsn",1,index("&indsn",'.')-1));
            c_memname = upcase(substr("&indsn",index("&indsn",'.')+1));
         end;
         else do;
            c_libname = "WORK";
            c_memname = upcase(compress("&indsn"));
         end;

         if libname=c_libname and memname=c_memname then do;
            if compress(upcase("&cntvar")) = upcase(name) then
            call symputx('v_cntvar','1');        

            if compress(upcase("&TRTVARn")) = upcase(name) then
            call symputx('v_trtvarn','1');        

            if compress(upcase("&TRTVAR")) = upcase(name) then
            call symputx('v_trtvar','1');        
         end;
      run;

      data _null_;
        if &v_cntvar = 0 then do;
           put ' ';
           put 'ER' "ROR:[m_bign] Variable '&cntvar' is not in the dataset '&indsn.'. "
           "Please add variable '&cntvar' to the dataset '&indsn.'."  ;
           call symput('_err','yes');
           put ' ';
        end;
        if &_no_treatment = 0 and &v_trtvarn = 0 then do;
           put ' ';
           put 'ER' "ROR:[m_bign] Variable '&TRTVARn' is not in the dataset '&indsn.'. "
           "Please add variable '&TRTVARn' to the dataset '&indsn.'."  ;
           call symput('_err','yes');
           put ' ';
        end;
        if &v_trtvar = 0 and compress("&TRTVAR") ne '' then do;
           put ' ';
           put 'ER' "ROR:[m_bign] Variable '&TRTVAR' is not in the dataset '&indsn.'. "
           "Please add variable '&TRTVAR' to the dataset '&indsn.'."  ;
           call symput('_err','yes');
           put ' ';
        end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** Verify TRTVARn whether its numeric, >=0 and without any decimals. ***;
      %if &_no_treatment = 0 %then %do;
         proc contents data = &indsn
            out = v_JM_TRTVARn noprint;
         run; 

         data _null_;
            set v_JM_TRTVARn;
            if upcase(strip("&TRTVARn")) = upcase(name) and type = 2 then do;
               put ' ';
               put 'ER' "ROR:[m_bign] Variable TRTVARN=&TRTVARN should contain only integers >=0. "
                   'Please specify proper TRTVARN.'  ;
               put 'NOTE: The invalid value for ' &TRTVARN= 'at observation ' _n_ +(-1) '.';
               put ' ';
               call symput('_err','yes');
            end;
         run;
         %if "&_err" = "yes" %then %goto endcheck;

         data _null_;
            set &indsn;
            if (&TRTVARn < 0) or (int(&TRTVARn) ne &TRTVARn) then do;
               put ' ';
               put 'ER' "ROR:[m_bign] Variable TRTVARN=&TRTVARN should contain only integers >=0. "
                   'Please specify proper TRTVARN.'  ;
               put 'NOTE: The invalid value for ' &TRTVARN= 'at observation ' _n_ +(-1) '.';
               put ' ';
               call symput('_err','yes');
            end;
         run;
         %if "&_err" = "yes" %then %goto endcheck;
      %end;
 
      *** Verify if there is 1-1 correspondence between &TRTVARn and &TRTVAR ***;
      %if &_no_treatment = 0 and %length(%superq(TRTVAR)) > 0 %then %do; 
         proc sql;
            create table v_1to1 as 
            select distinct &TRTVAR, &TRTVARn
            from &indsn;
         quit;

         proc sort data = v_1to1;
            by &TRTVAR &TRTVARn;
         run;

         %let m_JM_TRTVARn=1;
         %let m_JM_TRTVAR=1;
         data _null_;
            set v_1to1;
            by &TRTVAR &TRTVARn;

            if _n_ > 1 then do;
               l_&TRTVAR = lag(&TRTVAR);
               l_&TRTVARn = lag(&TRTVARn);
               if &TRTVAR = l_&TRTVAR then call symputx('m_JM_TRTVAR','0');
               if &TRTVARn = l_&TRTVARn then call symputx('m_JM_TRTVARn','0');
            end; 
         run;

         data _null_;
            if &m_JM_TRTVAR = 0 then do;
               put ' ';
               put 'ER' 'ROR:[m_bign] There should be 1-1 correspondence between TRTVAR and TRTVARn.'
                   '      There are multiple TRTVAR values for a single TRTVARn value.'  ;
               call symput('_err','yes');
               put ' ';
            end; 
            if &m_JM_TRTVARn = 0 then do;
               put ' ';
               put 'ER' 'ROR:[m_bign] There should be 1-1 correspondence between TRTVARn and TRTVAR.'
                   '      There are multiple TRTVARn values for a single TRTVAR value.'  ;
               call symput('_err','yes');
               put ' ';
            end; 
         run; 
         %if "&_err" = "yes" %then %goto endcheck;

         *** Verify if &TRTVAR: is character ***;
         data _null_;
            set v_JM_TRTVARn;
            if upcase(strip("&TRTVAR")) = upcase(name) and type = 1 then do;
               put ' ';
               put 'ER' "ROR:[m_bign] Variable TRTVAR=&TRTVAR should contain values in character format. "
                   'Please specify proper TRTVAR.'  ;
               put ' ';
               call symput('_err','yes');
            end;
         run;
         %if "&_err" = "yes" %then %goto endcheck;

      %end;

      
      *** Verify if any of the values of TRTVARN is not in format ***;
      %if &_no_treatment = 0 and &_trtfmt_ok = 1 %then %do;
         *** Apply the format based upon the dataset upon the SAS format ***;
         PROC FORMAT library=work.formats
            cntlout=v_trtfmt;
         RUN;
        
         data v_trtfmt2 (keep=v_trtvarn);
            set v_trtfmt;
            length v_trtvarn $80;
            if upcase(fmtname) = upcase("&trtfmt") then do;
               v_trtvarn = strip(label);
               output;
            end;
         run;

         data v_trtfmt3;
            length v_trtvarn $80;
            set &indsn;
            v_trtvarn =put(&TRTVARn,&trtfmt..);
         run;

         proc sql;
            create table v_trtfmt4 as
            select distinct v_trtvarn
            from v_trtfmt3;
         quit;

         %let fmtlist=none;
          
         proc sort data = v_trtfmt2; by v_trtvarn; run;
         proc sort data = v_trtfmt4; by v_trtvarn; run;

         data v_trtfmt;
            merge v_trtfmt4 (in=A)
                  v_trtfmt2 (in=B);
            by v_trtvarn;

            length fmtlist $100;
            retain fmtlist;
            if (A) and not(B) then do;
               if fmtlist = '' then fmtlist=trim(v_trtvarn);
               else fmtlist = trim(fmtlist) || ", " || trim(v_trtvarn);
               call symputx('fmtlist',fmtlist);
            end;
         run;
            
         %if "&fmtlist" ne "none" %then %do;
            data _null_;
               put 'ER' "ROR:[m_bign] After applying format= TRTFMT (&TRTFMT) to "
               "TRTVARN=&TRTVARN, some values in column BIGN_LABEL "
               "are missing, which should not happen. Please either correct format "
               "TRTFMT=&TRTFMT, or specify a different format in TRTFMT. ";
               put "NOTE: The following TRTVARN values including: (&fmtlist) "
               "was not defined in format which contributes to BIGN_LABEL being missing.";
               put ' ';
               call symput('_err','yes');
            run;
            %if "&_err" = "yes" %then %goto endcheck; 
         %end;

      %end;

      data _null_;
         if exist("BIGN&SUFFIX.") then do;
            put 'WAR' "NING:[m_bign] The output dataset 'BIGN&SUFFIX.' already exist."
            "This macro will overwrite dataset BIGN&SUFFIX..";
         end;
      run;

   %end;

   *** Create the reverse $TRTC format only for an actual treatment analysis. ***;
   %if &_no_treatment = 0 and &_trtfmt_ok = 1 %then %do;
      PROC FORMAT library=work.formats
         cntlout=v_trtfmt2;
      RUN;

      %let trtc_exist=no;
      data _null_;
         set v_trtfmt2;
         if upcase(strip(fmtname)) = 'TRTC' then 
         call symput('trtc_exist','yes');
      run;

      %if "&trtc_exist" = "no" %then %do;
         *** Create $TRTC as the reverse mapping of the caller-specified numeric treatment format. ***;
         data trtcfmt (keep=FMTNAME START END LABEL);
            retain FMTNAME START END LABEL;
            length fmtname $8 label $50;
            length start end $40;
            set v_trtfmt2 (rename=
               (start=ostart end=oend label=olabel fmtname=ofmtname));
            where upcase(ofmtname) = upcase("&TRTFMT");
            
            fmtname = "$TRTC";
            start = strip(olabel);
            end = strip(olabel);
            label = strip(ostart);
         run;

         PROC FORMAT CNTLIN=trtcfmt;
         RUN;

         proc sql;
            drop table trtcfmt;
         quit;
      %end;

      proc sql;
         drop table v_trtfmt2;
      quit;
   %end;

   *** Create a work area dataset from the input dataset. ***;
   *** Use a uniquely named internal class variable so TRTVAR=TRT does not ***;
   *** collide with the former internal variable TRTVAR (SAS names are case-insensitive). ***;

   *** Build the DROP= option dynamically. SAS encounters an issue when a variable named in ***;
   *** an input DROP= option does not exist, so include only variables actually present. ***;
   %let _dropvars=;
   %let _dropopt=;
   %let _attr_dsid=%sysfunc(open(&indsn.,I));
   %if &_attr_dsid > 0 %then %do;
      %if %sysfunc(varnum(&_attr_dsid,_TRTCLASS)) > 0 %then
         %let _dropvars=&_dropvars _TRTCLASS;
      %if %sysfunc(varnum(&_attr_dsid,_count)) > 0 %then
         %let _dropvars=&_dropvars _count;
      %let _attr_rc=%sysfunc(close(&_attr_dsid));
   %end;

   %if %length(%sysfunc(compbl(%superq(_dropvars)))) > 0 %then
      %let _dropopt=(drop=%sysfunc(compbl(%superq(_dropvars))));

   data v_bign;
      *** Drop prior internal work variables only when they exist in the caller dataset. ***;
      *** This guarantees that _TRTCLASS can be recreated as numeric without causing ***;
      *** a problem when an internal variable is not present in the input dataset.         ***;
      set &indsn.&_dropopt;
      length _TRTCLASS 8;

      %if &_no_treatment = 1 %then %do;
         _TRTCLASS = 1;
      %end;
      %else %do;
         _TRTCLASS = &TRTVARn.;
      %end;
      _count=1;

      *** Apply the numeric treatment format only for a treatment analysis. ***;
      %if &_no_treatment = 0 and &_trtfmt_ok = 1 %then %do;
         format _TRTCLASS &TRTFMT..;
      %end;
   run;


   *** Sort and subset the dataset and retain only unique rows. ***;
   PROC SORT DATA=v_bign NODUPKEY;
      BY &TRTVAR &cntvar _TRTCLASS;
      %if %length(%superq(BIGN_WHERE)) > 0 %then %do; 
      WHERE %unquote(%superq(BIGN_WHERE));
      %end;
   RUN;

   *** Identify the number of records based upon unique rows ***;
   %LET DSID=%SYSFUNC(OPEN(WORK.v_bign,IN));
   %LET NOBS=%SYSFUNC(ATTRN(&DSID,NOBS));

   %IF &DSID > 0 %THEN %LET RC=%SYSFUNC(CLOSE(&DSID));

   *** Only summarize if the dataset has values ***;
   %IF &NOBS > 0 %THEN %DO; 
      %if "&subgrp" ne "" %then %do;
      proc sort data = v_bign;   
         by &subgrp;
      run;
      %end;

      *** Calculate simple statistics from the input dataset ***;
      *** PRELOADFMT is meaningful only when a numeric format is actually attached to ***;
      *** _TRTCLASS. Requesting it without a loaded format caused every observation ***;
      *** to collapse into a single class level.                                       ***;
      PROC MEANS DATA = v_bign completetypes nway NOPRINT;
         %if &_trtfmt_ok = 1 %then %do;
         CLASS _TRTCLASS / MLF preloadfmt;
         %end;
         %else %do;
         CLASS _TRTCLASS;
         %end;
         VAR _count;

         OUTPUT OUT = BIGN&SUFFIX. (drop=_TYPE_ _FREQ_) N=count;
         %if "&subgrp" ne "" %then %do;
         by &subgrp;
         %end;
      RUN;

      *** Determine the actual TYPE of _TRTCLASS on the PROC MEANS output before  ***;
      *** converting it to the character treatment label.                             ***;
      *** When CLASS uses the MLF option, PROC MEANS writes the FORMATTED class value  ***;
      *** to the OUT= data set, so _TRTCLASS returns as a CHARACTER variable        ***;
      *** already holding the treatment label even though the input class variable is ***;
      *** numeric. Applying the numeric treatment format to that character variable   ***;
      *** generated SAS message 484-185 for format $TRT and resulted in an incorrect  ***;
      *** TRTVAR value.                                                                ***;
      %let _class_type=;
      %let _class_len=200;
      data _null_;
         length _type $1;
         dsid = open("BIGN&SUFFIX.",'I');
         if dsid > 0 then do;
            vnum = varnum(dsid,'_TRTCLASS');
            if vnum > 0 then do;
               _type = vartype(dsid,vnum);
               call symputx('_class_type',_type,'L');
               if _type = 'C' then call symputx('_class_len',varlen(dsid,vnum),'L');
            end;
            rc = close(dsid);
         end;
      run;

      *** Preserve zero-count treatment levels defined in the loaded numeric treatment format. ***;
      *** PROC MEANS with COMPLETETYPES/PRELOADFMT normally emits these levels, but this      ***;
      *** explicit scaffold guarantees that a formatted treatment level is retained even      ***;
      *** when no input observation contributes to that level. Missing counts are set to 0.  ***;
      %if &_no_treatment = 0 and &_trtfmt_ok = 1 %then %do;
         PROC FORMAT library=work.formats cntlout=_bign_fmtlevels_raw;
         RUN;

         data _bign_fmtlevels;
            set _bign_fmtlevels_raw;
            where upcase(fmtname) = upcase("&_fmtbase")
              and upcase(type) = 'N'
              and strip(start) = strip(end)
              and index(upcase(hlo),'O') = 0;

            retain _level_order 0;
            _level_order + 1;

            %if %upcase(%superq(_class_type)) = C %then %do;
               length _TRTCLASS $&_class_len;
               _TRTCLASS = strip(label);
            %end;
            %else %do;
               length _TRTCLASS 8;
               _TRTCLASS = input(strip(start),best32.);
            %end;

            if not missing(_TRTCLASS);
            keep _TRTCLASS _level_order;
         run;

         proc sort data=_bign_fmtlevels nodupkey;
            by _TRTCLASS;
         run;

         %if %length(%superq(SUBGRP)) > 0 %then %do;
            proc sql;
               create table _bign_scaffold as
               select s.*, f._TRTCLASS, f._level_order
               from (select distinct &SUBGRP
                     from v_bign) as s,
                    _bign_fmtlevels as f;
            quit;
         %end;
         %else %do;
            data _bign_scaffold;
               set _bign_fmtlevels;
            run;
         %end;

         proc sort data=_bign_scaffold;
            by &SUBGRP _TRTCLASS;
         run;

         proc sort data=BIGN&SUFFIX.;
            by &SUBGRP _TRTCLASS;
         run;

         data BIGN&SUFFIX.;
            merge _bign_scaffold(in=_preloaded)
                  BIGN&SUFFIX.(in=_observed rename=(count=_observed_count));
            by &SUBGRP _TRTCLASS;

            if _preloaded or _observed;
            if _observed then count = _observed_count;
            else count = 0;

            *** Keep unexpected observed levels rather than dropping them. ***;
            if missing(_level_order) then _level_order = 999999;
            drop _observed_count;
         run;

         *** Restore treatment-format order after the merge. ***;
         proc sort data=BIGN&SUFFIX.;
            by &SUBGRP _level_order;
         run;

         data BIGN&SUFFIX.;
            set BIGN&SUFFIX.;
            drop _level_order;
         run;
      %end;

      *** Convert the internal class value to the character treatment label ***;
      *** expected by the remaining legacy processing. ***;
      data BIGN&SUFFIX.;
         *** Define TRTVAR before SET to preserve the legacy descriptor order. ***;
         *** For a formatted MLF class, retain the character length returned by PROC MEANS. ***;
         *** This mirrors the production TRTVAR attribute and avoids a later M_AVAL_COUNT ***;
         *** length-standardization rebuild that can disturb downstream prefix detection. ***;
         %if %upcase(%superq(_class_type)) = C %then %do;
            length TRTVAR $&_class_len;
         %end;
         %else %do;
            length TRTVAR $200;
         %end;
         set BIGN&SUFFIX.;
         %if &_no_treatment = 1 %then %do;
            TRTVAR = 'Total';
         %end;
         %else %if %upcase(%superq(_class_type)) = C %then %do;
            *** MLF already resolved the class value to its formatted label. ***;
            TRTVAR = strip(_TRTCLASS);
         %end;
         %else %if &_trtfmt_ok = 1 %then %do;
            TRTVAR = strip(put(_TRTCLASS,&TRTFMT..));
         %end;
         %else %do;
            TRTVAR = strip(put(_TRTCLASS,best.));
         %end;
         drop _TRTCLASS;
      run;
      
      *** Verify if treatment formats are valid. No format lookup is needed for Total-only analyses. ***;
      %if &_no_treatment = 0 and &_trtfmt_ok = 1 %then %do;
         PROC FORMAT library=work.formats
            cntlout=v_trtfmt2 ;
         RUN;

         data v_trtfmt3 (keep = trtvar);
            set v_trtfmt2;
            where upcase(fmtname)='TRTC';
            *** Update the treatment check variable length from 40 to 80. ***;
            length trtvar $80;
            trtvar = start;
         run;

         proc sort data = v_trtfmt3;
            by trtvar;
         run;

         proc sort data = BIGN&SUFFIX.
            out= v_trtfmt4;
            by trtvar;
         run;

         data _null_;
            length trtvar $200;
            merge v_trtfmt4 (in=A)
                  v_trtfmt3 (in=B);
            by trtvar;

            if (A) and not(B) then do;
               put ' ';
               put "WAR" "NING:[m_bign] contains a value '" trtvar +(-1) "' for the TRTVAR "
                   "variable but is not found in $TRTC format.";
               put ' ';
            end;
         run;
      %end;

      *** Summarize the N counts and update it into SAS format ***;
      DATA BIGN&SUFFIX.;
         *** Create grouping by variable if specified ***;
         %if %length(%superq(TRTVAR)) > 0 %then %do;
            length &TRTVAR. $40;
         %end;

         SET BIGN&SUFFIX.;

         *** if index(trtvar,'|') > 0 then do;
         ***   TRTVARN=input(put(trim(substr(TRTVAR,1,index(trtvar,'|')-1)), $TRTC.),best.); 
         *** end;

         %if &_no_treatment = 1 %then %do;
            TRTVARN = 1;
            TRTVAR = 'Total';
         %end;
         %else %if &_trtfmt_ok = 1 %then %do;
            TRTVARN=input(put(TRTVAR, $TRTC.),best.);
         %end;
         %else %do;
            TRTVARN = input(trtvar,best.);
         %end;
         format trtvarn;

         START=TRTVARN;
         LABEL=STRIP(TRTVAR)||" |(N="||TRIM(LEFT(PUT(COUNT,BEST.)))||")";
         END=  TRTVARN;

         *** Hold on to the N counts and name it BIGN ***;
         *** FMTNAME="&TRTFMT";
         FMTNAME="BIGNTRTF";
         RENAME COUNT=BIGN;

         *** Update the format names if there are multiple Sub Groups ***;
         %if "&SUBGRP" ne "" %then %do;
            retain bigncnt 0;
            l_bign = lag(&SUBGRP) ;
            if _n_ = 1 then bigncnt = 1;
            else do;
               if l_bign ne &SUBGRP then
               bigncnt = bigncnt + 1;
            end;
            fmtname = compress('BIGN' || put(bigncnt,best.) || '_');
            drop bigncnt l_bign;
         %end;

         *** Assign grouping by variable if specified ***;
         %if &_no_treatment = 0 and %length(%superq(TRTVAR)) > 0 and
             &_trtfmt_ok = 1 %then %do;            

            &TRTVAR. = put(trtvarn,&trtfmt..);

         %end;

         *** Hold onto original trtvarn when the caller supplied one. ***;
         %if %length(%superq(TRTVARN)) > 0 %then %do;
            &TRTVARN = trtvarn;
         %end;
      RUN;

      %GLOBAL TRTLAB0 TRTLAB1 TRTLAB2 TRTLAB3 TRTLAB4 TRTLAB5 TRTLAB99;

      data v_jm_bign;
         set BIGN&SUFFIX. ;
      run;


      *** Create the BIGN denominator format for populated output, including Total-only analyses. ***;
      PROC FORMAT CNTLIN=BIGN&SUFFIX.;
      RUN;

      *** Update the variable for standard naming for  ***;
      data BIGN&SUFFIX.;
         set BIGN&SUFFIX.;

         *** Update the label when no format is applied ***;
         if  "&trtfmt" = "" then do;
            *** if "&TRTVAR" ne '' then label = &TRTVAR;
         end;

         rename bign = AVAL_BIGN;
         rename start = AVAL_START;
         rename fmtname = AVAL_FMTNAME;
         rename label = AVAL_BIGN_LABEL;

         %if %length(%superq(BIGN_WHERE)) > 0 %then %do;
            length BIGN_WHERE $1000;
            BIGN_WHERE=strip(symget('BIGN_WHERE'));
         %end;

         %if "&subgrp" ne "" %then %do;
            length subgrp $80;
            subgrp = strip(upcase(symget('subgrp')));
         %end;
         drop end &trtvar ;
      run; 


      *** Retain the original TRTVAR if specified ***;
      *** Skipped for a Total-only analysis because TRTVARN may not exist on INDSN ***;
      *** and TRTVAR has already been set to Total.                                      ***;
      %if &_no_treatment = 0 and "&TRTVAR" ne "" %then %do;
         proc sql;
            create table trt1 as
            select distinct &trtvarn as _ORIG_TRTN,
               &trtvar as TRTVAR
            from &indsn;

            create table trt2 as
            select l.*, r.TRTVAR
            from BIGN&SUFFIX. as l left join
            trt1 as r on
            l.TRTVARN = r._ORIG_TRTN;
         quit;
            
         data BIGN&SUFFIX.;
            set trt2;
         run;          

         *** Drop temporary table ***;
         proc sql;
            drop table trt1;
            drop table trt2;
         quit;
      %end; 

      *** Preserve caller-facing treatment variable names only when the alias is missing. ***;
      *** The numeric caller variable (for example TRTN) is normally created above before ***;
      *** TRTVARN is renamed to TRTVARN. Avoid an unnecessary alias-creation DATA step here; ***;
      *** caller numeric treatment descriptor order is normalized once below. ***;
      %let _need_trtvarn_alias=0;
      %let _need_trtvar_alias=0;
      %let _alias_dsid=%sysfunc(open(BIGN&SUFFIX.,I));

      %if &_alias_dsid > 0 %then %do;
         %if %length(%superq(TRTVARN)) and
             %upcase(%superq(TRTVARN)) ne TRTVARN %then %do;
            %if %sysfunc(varnum(&_alias_dsid,%superq(TRTVARN))) = 0 %then
               %let _need_trtvarn_alias=1;
         %end;

         %if %length(%superq(TRTVAR)) and
             %upcase(%superq(TRTVAR)) ne TRTVAR %then %do;
            %if %sysfunc(varnum(&_alias_dsid,%superq(TRTVAR))) = 0 %then
               %let _need_trtvar_alias=1;
         %end;

         %let _alias_rc=%sysfunc(close(&_alias_dsid));
      %end;

      %if &_need_trtvarn_alias = 1 or &_need_trtvar_alias = 1 %then %do;
         data BIGN&SUFFIX.;
            %if &_need_trtvar_alias = 1 %then %do;
               length &TRTVAR $200;
            %end;

            set BIGN&SUFFIX.;

            %if &_need_trtvarn_alias = 1 %then %do;
               &TRTVARN = TRTVARN;
            %end;

            %if &_need_trtvar_alias = 1 %then %do;
               %if &_no_treatment = 1 %then %do;
                  *** Total-only analysis: TRTVAR was never populated from a join. ***;
                  if missing(TRTVAR) then TRTVAR = 'Total';
               %end;
               &TRTVAR = TRTVAR;
            %end;
         run;
      %end;

      *** Normalize caller numeric treatment alias to the final descriptor position. ***;
      *** M_AVAL_SUM_TRANS auto-detects a transpose prefix by scanning treatment-like ***;
      *** variables. Keeping the caller variable (for example TRTN) after internal TRTVAR ***;
      *** ensures the downstream transpose creates TRTN1-TRTNn as expected by table code. ***;
      %if &_no_treatment = 0 and
          %length(%superq(TRTVARN)) > 0 and
          %upcase(%superq(TRTVARN)) ne TRTVARN and
          %upcase(%superq(TRTVARN)) ne TRTVAR %then %do;

         %let _alias_dsid=%sysfunc(open(BIGN&SUFFIX.,I));
         %let _alias_vnum=0;
         %if &_alias_dsid > 0 %then %do;
            %let _alias_vnum=%sysfunc(varnum(&_alias_dsid,%superq(TRTVARN)));
            %let _alias_rc=%sysfunc(close(&_alias_dsid));
         %end;

         %if &_alias_vnum > 0 %then %do;
            data BIGN&SUFFIX.;
               set BIGN&SUFFIX.(rename=(&TRTVARN=__CALLER_TRTN));
               &TRTVARN = __CALLER_TRTN;
               drop __CALLER_TRTN;
            run;
         %end;
      %end;
 
      *** Create macro variables if specified ***;
      data _null_;
         if "&TRTVARN" ne '' then do;
            call symputx('TRTVARN',"&TRTVARN");
            %***global TRTVARn;
         end;

         if "&TRTVAR" ne '' then do;
            call symputx('TRTVAR',"&TRTVAR");
            %***global TRTVAR;
         end;
      run;

      *** Clean up intermediate dataset after processing BIGN ***;
      proc sql;
         drop table v_bign;
      quit;

   %END;
   %ELSE %DO;
      *** Preserve the macro contract for an empty input or empty post-WHERE result. ***;
      *** Create M_BIGN&SUFFIX with the standard final variables and zero rows. ***;
      data BIGN&SUFFIX.;
         length AVAL_BIGN 8
                AVAL_START 8
                AVAL_FMTNAME $32
                AVAL_BIGN_LABEL $200
                TRTVARN 8;

         *** Retain the original numeric treatment variable name in a zero-row output. ***;
         %if %length(%superq(TRTVARN)) and
             %upcase(%superq(TRTVARN)) ne TRTVARN %then %do;
            length &TRTVARN 8;
         %end;

         %if "&TRTVAR" ne "" %then %do;
            length TRTVAR $200;

            *** Retain the original character treatment variable name as well. ***;
            %if %upcase(%superq(TRTVAR)) ne TRTVAR %then %do;
               length &TRTVAR $200;
            %end;
         %end;

         %if %length(%superq(BIGN_WHERE)) > 0 %then %do;
            length BIGN_WHERE $1000;
         %end;

         %if "&SUBGRP" ne "" %then %do;
            length SUBGRP $80;
         %end;

         stop;
      run;

      *** Remove the temporary input copy, which also has zero rows. ***;
      proc datasets library=work nolist;
         delete v_bign;
      quit;
   %END;

   *** Apply debugging er ror checking if specified ***;
   %if %upcase("&debug") = "Y" or %upcase("&debug") = "YES" %then %do;
      *** Verify if any AVAL_BIGN_LABEL are missing **;
      data _null_;
         set BIGN&SUFFIX.;
         if compress(AVAL_BIGN_LABEL) = '' then do;
            put ' ';
            put 'ER' 'ROR: [m_bign] After applying format= TRTFMT (&TRTFMT) to TRTVARN=&TRTVARN,'
                '       some values in column AVAL_BIGN_LABEL are missing, which should not happen.'
                '       Please either correct format TRTFMT=&TRTFMT, or specify a different format in TRTFMT.';
            put 'NOTE: The missing label is assocated with: ' TRTVARN= AVAL_BIGN= aval_start=;
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;


   %end;

   *** Verify if dataset is created ***;
   data _null_;
     if exist("BIGN&SUFFIX.") then do;
        put ' ';
        put "NOTE: [m_bign] Macro: M_BIGN - Version 1.0 Executed successfully and Produced BIGN&SUFFIX. dataset.";

     end;
   run;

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
         prevdat = " " || upcase("BIGN&SUFFIX") || " " || strip(symget('_work_datasets')) || " ";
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
%MEND M_BIGN;
