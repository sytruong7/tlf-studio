/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/**************************************************************************
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_PGBRK.SAS
 * DESCRIPTION:       Calculate the page break by evaluating grouping variables
 * DATA SETS USED:    &INDSN1 &INDSN2
 * Parameter: INDSN1 (req) - First input SAS dataset name (i.e. AVAL_SUM1)                   
 *            INDSN2 (req) - Second input SAS dataset name (i.e. AVAL_COUNT1)               
 *            BREAKCNT - The position count used to break page (i.e. 14)                   
 *            CONTOPT - Option to apply the continue portion of the report (i.e. Y)        
 *            GROUPOPT - Option to sort and report by default grouping variables (i.e. Y)  
 *            OUTDSN - Output SAS dataset name  (i.e. COUNTTFL)                            
 *            REPTYPE - Report type (i.e. Table, Listing) (Default=Table) 
 *            fcol_width - First Colum Width (Optional: Default= 55)
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_PGBRK (INDSN1=, INDSN2=, BREAKCNT=12, CONTOPT=N, GROUPOPT=Y, OUTDSN=, REPTYPE=Table,FCOL_WIDTH=55, DEBUG=N);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN1 PROCESSED - &INDSN1.";
      PUT "ALERT:I: INDSN2 PROCESSED - &INDSN2.";
      PUT "ALERT:I: BREAKCNT PROCESSED - &BREAKCNT.";
      PUT "ALERT:I: CONTOPT PROCESSED - &CONTOPT.";
      PUT "ALERT:I: GROUPOPT PROCESSED - &GROUPOPT.";
      PUT "ALERT:I: OUTDSN PROCESSED - &OUTDSN.";
      PUT "ALERT:I: REPTYPE PROCESSED - &REPTYPE.";
      PUT "ALERT:I: FCOL_WIDTH PROCESSED - &FCOL_WIDTH.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_PGBRK] is currently running macro %m_pgbrk version 1.1.';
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

   *** Initialize er ror checking condition ***;
   %let _err=no;
   
   data _null_;
      *** Apply default if not specified ***;
      if "&INDSN1" = "" and "&INDSN2" = "" then do;
         put " ";
         put "ER" "ROR: [M_PGBRK] is missing required parameter INDSN1 and INDSN2. "
             "They can not both be missing. This specifies the input " 
             "SAS dataset name (i.e. AVAL_SUM1, AVAL_COUNT1).";
         put " ";
         call symput('_err','yes');
      end;

      if "&OUTDSN" = "" then do;
         put " ";
         put "ER" "ROR: [M_PGBRK] is missing required parameter OUTDSN. "
             "This specifies the output SAS dataset name (i.e. COUNTTFL).";
         put " ";
         call symput('_err','yes');
      end;

   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify invalid values ***;
   data _null_;
      breakcnt = strip("&BREAKCNT");
      breakcnt = tranwrd(breakcnt,'0','');
      breakcnt = tranwrd(breakcnt,'1','');
      breakcnt = tranwrd(breakcnt,'2','');
      breakcnt = tranwrd(breakcnt,'3','');
      breakcnt = tranwrd(breakcnt,'4','');
      breakcnt = tranwrd(breakcnt,'5','');
      breakcnt = tranwrd(breakcnt,'6','');
      breakcnt = tranwrd(breakcnt,'7','');
      breakcnt = tranwrd(breakcnt,'8','');
      breakcnt = tranwrd(breakcnt,'9','');
      breakcnt = tranwrd(breakcnt,'.','');
      if breakcnt ne '' then do;
         put " ";
         put "ER" "ROR: [M_PGBRK] contain invalid characters (" breakcnt +(-1) ") for BREAKCNT parameter. "
             "This specifies the position count used to break page (i.e. 14).";
         put " ";
         call symput('_err','yes');
      end;

      CONTOPT=upcase(strip("&CONTOPT"));
      if CONTOPT ne '' and CONTOPT not in("Y","YES", "N","NO") then do;
         put " ";
         put "ER" "ROR: [M_PGBRK] contain invalid value for CONTOPT parameter. "
             "This specifies the option to apply the continue portion of the report (i.e. Y).";
         put " ";
         call symput('_err','yes');
      end;

      GROUPOPT=upcase(strip("&GROUPOPT"));
      if GROUPOPT ne '' and GROUPOPT not in("Y","YES", "N","NO") then do;
         put " ";
         put "ER" "ROR: [M_PGBRK] contain invalid value for GROUPOPT parameter. "
             "This specifies the option to sort and report by default grouping variables (i.e. Y).";
         put " ";
         call symput('_err','yes');
      end;      
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Obtain dataset for type SUMMARY or COUNT from output from M_AVAL_SUM_TRANS ***;
   %let sum_data=;
   %if %sysfunc(exist(_OUT_TRANS)) %then %do;
      data _null_;
         set _out_trans;
         *** Verify if INDSN1 is not type SUMMARY ***;
         if upcase(type) = 'COUNT' and upcase(aval_output) = upcase("&indsn1") then do;
            put "NOTE: The dataset currently assigned to INDSN1=&indsn1 is not of type SUMMARY. " "Please reassign &indsn1 to the INDSN2 parameter.";
            put " ";
         end;
         *** Verify if INDSN2 is type COUNT ***;
         if upcase(type) = 'SUMMARY' and upcase(aval_output) = upcase("&indsn2") then do;
            put "NOTE: The dataset currently assigned to INDSN2=&indsn2 is not of type COUNT. " "Please reassign &indsn2 to the INDSN1 parameter.";
            put " ";
         end;
      run;
   %end;

   *** Verify if $STATSF format exists ***;
   %if %length(&indsn1) and %lowcase("&reptype")="table"  %then %do;
      proc sql noprint;
         create table v_formats2
         as select libname, fmtname, source
         from dictionary.formats
         where upcase(fmtname) = "$STATSF";
      quit;

      %let fmtexist=no;
      data _null_;
         set v_formats2;
         *** Check format $STATSF redardless of upper or lower case ***;
         if upcase(fmtname) = "$STATSF" then
         call symputx('fmtexist','yes');
      run;

      data _null_;
         if "&fmtexist" = "no" then do;
            put " ";
            put "ER" "ROR: [M_PGBRK] is missing format $STATSF which used with input dataset: &indsn1..";
            put " ";
            call symput('_err','yes');
         end;
      run;      
   %end;

   %if "&_err" = "yes" %then %goto endcheck;

   %if %lowcase("&reptype")="table" %then %do;
      *** Verify missing _DEFAULT_BYVARS ***;
      %if "&groupopt"="Y" or "&groupopt"="YES" or "&contopt"="Y" or "&contopt"="YES" %then %do;
         data _null_;
            %if %symexist(_DEFAULT_BYVARS)=0 %then %do;
               put " ";
               put "ER" "ROR: [M_PGBRK] is missing macro variable _DEFAULT_BYVARS definition. "
                   "This is used to define sort data when GROUPOPT is set to 'Y'.";
               put " ";
               call symput('_err','yes');
            %end;
            %else %do;
               if compress("&_DEFAULT_BYVARS") = "" then do;
               put " ";
               put "NOTE: [M_PGBRK] is missing macro variable _DEFAULT_BYVARS definition. "
                   "This is used to sort data when GROUPOPT or CONTOPT is set to 'Y'.";
               put " ";
               *** call symput('_err','yes');
               end;
            %end;
         run;
      %end;
   %end;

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

   *** Identify the optional keyword 'descending' for _DEFAULT_BYVARS ***;
   %let _default_byvar2=;
   data _null_;
      byvars = symget('_default_byvars');
      call symputx('_default_byvars2',byvars);
      byvars = upcase(byvars);
      if index(byvars,'DESCENDING') then do;
         byvars2 = tranwrd(byvars,'DESCENDING','');
         call symputx('_default_byvars2',byvars2);
      end;
   run;

   %if "&indsn1" ne "" %then %do;
      proc contents data = &indsn1 noprint
         out = v_indata;
      run;

      %let v_name=no;
      %let v_namec=char;

      data _null_;
         set v_indata;
         if lowcase(name) = '_name_' then 
         call symputx('v_name','yes');

         *** Handle case of numeric AVAL_NAMEC **;
         if upcase(strip(name)) = 'AVAL_NAMEC' and type = 1 then 
         call symputx('v_namec','num');
      run;

      *** Update AVAL_NAMEC to be character if numeric ***;
      %if "&v_namec" = "num" %then %do;
         data &indsn1;
            set &indsn1 (rename=(AVAL_NAMEC=n_JM_AVAL_NAMEC));
            length AVAL_NAMEC $2000;
            AVAL_NAMEC = strip(put(n_JM_AVAL_NAMEC,best.));
            drop n_JM_AVAL_NAMEC;
         run;
      %end;

      %if "&v_name" = "yes" %then %do;
         *** Verify if formats for STATSF are valid ***;
         PROC FORMAT library=work.formats
            cntlout=v_trtfmt2 ;
         RUN;

         data v_trtfmt3 (keep = _name_);
            set v_trtfmt2;
            where upcase(fmtname)='STATSF';
            length _name_ $40;
            _name_ = start;
         run;

         proc sort data = &indsn1.
            out= v_trtfmt4;
            by _name_;
         run;

         data _null_;
            length _name_ $40;
            merge v_trtfmt4 (in=A)
                  v_trtfmt3 (in=B);
            by _name_;

            if (A) and not(B) then do;
               put ' ';
               put "WAR" "NING:[m_pgbrk] contains a value '" _name_ +(-1) "' as a the statistic in _NAME_ "
                   "variable but is not found in $STATSF format. ";
               put ' ';
            end;
         run;
      %end;

      %if %lowcase("&reptype")="table" %then %do;
         *** Define group variable for Summary dataset ***;
         DATA &indsn1.;
            LENGTH GROUPVAR GROUPLABEL AVAL_NAMEC $2000;
            SET &indsn1.;

            GROUPVAR=aval_namec;
            GROUPLABEL=AVAL_LABEL;

            *** Assign the statistics format order only for M_AVAL_SUM ***;
            if upcase(_name_) = 'AVAL_COUNTC' then GROUPVARN = 0;
            else if upcase(_name_) = 'COLVAL' then GROUPVARN = .5;
            else GROUPVARN=INPUT(PUT(_name_,$STATSF.),BEST.);
            aval_namen=GROUPVARN;

            _TYPE_="SUMM";
         RUN;
      %end;

   %end;

   %if "&indsn2" ne "" %then %do;
      *** Define group variable for Count dataset ***;
      data &indsn2.;
         set &indsn2.;
         if missing(GROUPvarn) then
         GROUPVARN=1;
         _TYPE_="FREQ";
      run;

   %end;

   *** Standardize treatment variable lengths ***;
   %if "&indsn1" ne "" %then %do;
      %let length_stmt=;
      *** Create a macro variable containing the LENGTH statement ***;
      proc sql noprint;
         select catx(' ', 'length', name, '$2000;') into :length_stmt separated by ' '
         from sashelp.vcolumn
         where libname='WORK' and upcase(memname)=upcase("&indsn1") and upcase(name) like 'TRT%' and lowcase(type) = 'char';
      quit;

      *** Apply the generated LENGTH statement in the DATA step ***;
      data &indsn1;
         &length_stmt; 
         set &indsn1;
      run;
   %end;
   %if "&indsn2" ne "" %then %do;
      %let length_stmt=;
      *** Create a macro variable containing the LENGTH statement ***;
      proc sql noprint;
         select catx(' ', 'length', name, '$2000;') into :length_stmt separated by ' '
         from sashelp.vcolumn
         where libname='WORK' and upcase(memname)=upcase("&indsn2") and upcase(name) like 'TRT%' and lowcase(type) = 'char';
      quit;

      *** Apply the generated LENGTH statement in the DATA step ***;
      data &indsn2;
         &length_stmt; 
         set &indsn2;
      run;
   %end;

   *** Check for transformed dataset with _NAME_ variable ***;
   %let _name_exist=0;
   data _null_;
      set sashelp.vcolumn;
	  where upcase(libname)='WORK';
      if (upcase(memname) = upcase("&indsn1") or  upcase(memname) = upcase("&indsn2"))
      and upcase(name) = '_NAME_' then do;
         call symput('_name_exist','1');
      end;
   run; 

   *** Combine the input datasets ***;
   data &outdsn;
      length _name_ $80;
      set
      %if "&indsn1" ne "" %then %do;
          &indsn1.
      %end;

      %if "&indsn2" ne "" %then %do;
          &indsn2.
      %end;
      ;

      %if &_name_exist=0 %then %do;
         *** Initialize variable ***;
	     _name_ = " ";
	  %end;
      orig_rec_num=_n_;
   run;

   *** Verify if the AVAL_NAMEC variable exists and apply it if used. ***;
   %let namec_exist=no;
   data _null; 
      set sashelp.vcolumn;
      where upcase(libname) = 'WORK' and upcase(memname) = upcase("&outdsn");
      if upcase(name) = 'AVAL_NAMEC' then call symputx('namec_exist','yes');
   run;   

   %let split_lenxx=&FCOL_WIDTH.;
   data &outdsn.__; 
      set &outdsn. end=eos;

      *** Check and skip AVAL_NAMEC variables for listings ***;
      %if "&namec_exist" = "yes" %then %do;
      if _n_=1 then first_len=length(strip(aval_namec));
      %end;
      retain first_len 0;
      pref_len=max(first_len,&FCOL_WIDTH.);
      if eos then call symputx("split_lenxx",strip(put(pref_len,best.)));
   run;

   data &outdsn.__x;
      set &outdsn.__;
      length nystr $&split_lenxx. ;

      %if "&namec_exist" = "no" %then %do;
         nystr = ' ';
      %end;
      %else %do;
         *** Identify leading space ***;
         length lspace $40 part1 part2 $&split_lenxx. ;
         lspace = "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~";
         do i = 1 to length(aval_namec);
            if substr(aval_namec,i,1) ne ' ' then do;
               if i = 1 then lspace = '';
               else lspace = substr(lspace,1,i);
               i = length(aval_namec);
            end;
         end;
         str = compbl(aval_namec);
         do i = 1 to countw(str,' ');
            word = scan(str,i,' ');
            if length(nystr) + length(word) + 1 > &split_lenxx. then do;
               output;
               nystr = word;
            end;
            else do;
               nystr = catx(' ',nystr,scan(str,i,' '));
            end;
         end;

         *** Handle case where last line is longer than split length ***;
         if (length(nystr) + length(lspace) ) > &split_lenxx then do;
            pos = length(nystr);
            do i = length(nystr) to 1 by -1;
               if substr(nystr,i,1) = ' ' then do;
                  if i <= &split_lenxx then do;
                     part1 = substr(nystr,1,i);
                     part2 = substr(nystr,i+1);
                     nystr  = trim(tranwrd(trim(lspace) || trim(part1),'~',' ') ); 
                     output;
                     nystr  = trim(tranwrd(trim(lspace) || trim(part2),'~',' ') ); 
                     output;
                     i = 1;
                  end;
               end; 
            end;
         end;
         else do;
            if nystr ne '' then do;
               *** Insert back leading space ***;
               if lspace ne '' then do;
                  nystr  = trim(tranwrd(trim(lspace) || trim(nystr),'~',' ') );
               end;
               output;
            end;
         end;
      %end;

      keep orig_rec_num nystr;
   run;
 
   proc transpose data=&outdsn.__x out=&outdsn.__x1 (drop=_name_) prefix=new_splitvar; 
      by orig_rec_num;
      var nystr;
   run;

   *** Verify if new_splitvar2 variable exists ***;
   %let e_splitvar2=no;
   %let e_splitvar1=no;
   data _null_;
      set sashelp.vcolumn;
      where upcase(libname)='WORK' and upcase(memname)=upcase("&outdsn.__x1");
      if lowcase(name) = 'new_splitvar2' then call symputx('e_splitvar2','yes');
      if lowcase(name) = 'new_splitvar1' then call symputx('e_splitvar1','yes');
   run;

   *** Remove legacy coded that insert four spaces ***;
   data &outdsn.__x2;
      length new_jm_aval_namec_txt $2000;
      %if "&e_splitvar2" = "yes" %then %do;
      length new_splitvar2 $2000;
      %end;
      %if "&e_splitvar1" = "yes" %then %do;
      length new_splitvar1 $2000;
      %end;

      set &outdsn.__x1;
      by orig_rec_num;
      *** Identify leading space ***;
      length lspace $40;
      lspace = "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~";
      %if "&e_splitvar1" = "yes" %then %do;
      do i = 1 to length(new_splitvar1);
         if substr(new_splitvar1,i,1) ne ' ' then do;
            if i = 1 then lspace = '';
            else lspace = substr(lspace,1,i);
            i = length(new_splitvar1);
         end;
      end;
      %end;

      *** Improved the handling of variable splitting to with leading spaces. ***;
      length new_jm_aval_namec_txt $2000;
      %if "&e_splitvar2" = "yes" %then %do;
      *** Add spacing used in handing indent applied in M_AVAL_REPORT ***;
      if index(new_splitvar1,'^{') or compress(new_splitvar2) ne '' then 
      new_jm_aval_namec_txt=trim(new_splitvar1) || '^{raw \~}' || trim(new_splitvar2);
      else new_jm_aval_namec_txt=catx('^n^{nbspace 4}', of new_splitvar:);
      %end;
      %if "&e_splitvar1" = "yes" and "&e_splitvar2" = "no" %then %do;
      if index(new_splitvar1,'^{') then new_jm_aval_namec_txt=trim(new_splitvar1) ;
      else new_jm_aval_namec_txt=catx('^n^{nbspace 4}', of new_splitvar:);
      %end;
      *** Insert back leading space ***;
      *** if lspace ne '' then new_jm_aval_namec_txt = tranwrd(trim(lspace) || new_jm_aval_namec_txt,'~',' ') ;

      *** Remove leading spaces to be defined in hanging indent within M_AVAL_REPORT ***;
      new_jm_aval_namec_txt=left(new_jm_aval_namec_txt);
      keep orig_rec_num new_jm_aval_namec_txt;
   run;

   data &outdsn.__;
      merge &outdsn.__ &outdsn.__x2;
      by orig_rec_num;
      %if "&namec_exist" = "yes" %then %do;
      drop aval_namec;
      rename new_jm_aval_namec_txt=aval_namec;
      %end;
   run;

   data &outdsn.__;
      set &outdsn.__;      
      %if %lowcase("&reptype") ne "table" %then %do;
      aval_namec = " ";
      %end;
      n_strings=ceil(length(strip(aval_namec))/pref_len);
      string_num=1;
      output;
      if n_strings gt 1 then do;
         do i=2 to n_strings;
            to_be_deleted='Y';
            string_num=i;
            output;
         end;
      end;
   run;

   proc sql;
      create table &outdsn. as
      select a.*,max(string_num) as max_str_num
      from &outdsn.__ as a
      group by aval_namec
      order by orig_rec_num,string_num;
   quit;

   %if ("&groupopt"="Y" or "&groupopt"="YES") and %lowcase("&reptype")="table" %then %do;
      *** Sort the data in preparations for the Group Option ***;
      PROC SORT DATA=&outdsn  out=allreport1;
         BY 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK orig_rec_num;
      RUN;

      data allreport1(keep=sblock &_DEFAULT_BYVARS2. BLOCK /*_subgroup _bigngroup*/
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         );
         set allreport1;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK orig_rec_num;

         if first.BLOCK then sblock=0;
         else sblock+1;

         if last.BLOCK then do;
            sblock=sblock+1;
            output;
         end;
      run;

      %if "&subgrp" ne "" %then %do;
         proc sort data = allreport1;
            by &subgrp &_DEFAULT_BYVARS. BLOCK;
         run;
      %end;

      data allreport2;
         retain endb 0;
         set allreport1;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK;
         endb=endb+sblock;

         if (endb gt %eval(&breakcnt+1) gt sblock) or (sblock gt &breakcnt) then do;
            pageno+1;
            if sblock le &breakcnt then endb=sblock;
            else if sblock gt &breakcnt then endb=(sblock-&breakcnt);
         end;

         *** drop _subgroup _bigngroup;
      run;

      proc sort data=&outdsn;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK;
      run;

      DATA &outdsn;
         merge &outdsn allreport2;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK;
      RUN;

      proc sort data=&outdsn;
         by 
         %if "&subgrp" ne "" %then %do;
         &subgrp
         %end;
         &_DEFAULT_BYVARS. BLOCK GROUPVARN;
      run;

      *** Define AVAL_NAMEN for summary ***;
      data &outdsn;
         set &outdsn;
         if _type_ = 'SUMM' then 
         AVAL_NAMEN = _n_;
      run;
   %end;

   %if "&contopt"="Y" or "&contopt"="YES" %then %do;
      %if %lowcase("&reptype")="table" %then %do;
         proc sort data=&outdsn;
            by 
            %if "&subgrp" ne "" %then %do;
            &subgrp
            %end;
            &_DEFAULT_BYVARS. BLOCK aval_namen;
         run;
         data &outdsn.x;
            set &outdsn;

            by 
            %if "&subgrp" ne "" %then %do;
            &subgrp
            %end;
            &_DEFAULT_BYVARS. BLOCK aval_namen;
            length AVAL_NAMEC $2000;
         %if "&subgrp" ne "" %then %do;
           if first.&subgrp. then obs=0;obs+1; retain obs;
         %end;
         %else %do;
           obs=_n_;
         %end;
            page1=ceil(obs/&breakcnt.);
            if string_num=max_str_num;
         run;

         data &outdsn.x;
            set &outdsn.x;
            aval_namec2=lag(aval_label);
            page2=lag(page1);
            if page2 ne page1 and aval_namec2=aval_label then flag=1;
         run;

         proc sort data=&outdsn.x;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; descending obs;
         run;

         data &outdsn.x;
            set &outdsn.x;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; descending obs;
            aval_namec3=lag(aval_label);
         run;

         proc sort data=&outdsn.x;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; page1 obs;
         run;

         data &outdsn.x;
            set &outdsn.x;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; page1 obs;
            if last.page1 and aval_namec=aval_label and aval_label=aval_namec3 then move_to_next_page='Y';
         run;

         data contpage;
            length AVAL_NAMEC $2000;
            set &outdsn.x;
            where flag=1;

            aval_namec=trim(aval_label) || " (Continued)";
            obs=obs-0.1;
            aval_namecn=0;
            keep %if "&subgrp" ne "" %then %do; &subgrp %end; &_DEFAULT_BYVARS. aval_label aval_namec aval_namecn obs 
            page1 BLOCK /*_subgroup _bigngroup*/;
         run;

         *** Append the continue page group label ***;
         data &outdsn;
            set &outdsn.x contpage;
            pageno=page1;

            *** Remove extra continue page label at the begining ***;
            if obs < 1 then delete;
         run;

         proc sort data=&outdsn.;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; pageno obs;
         run;
       
         data &outdsn.;
            set &outdsn.;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; pageno obs;
            lag_move_to_next_page=lag(move_to_next_page);
            if lag_move_to_next_page='Y' then delete;
            if move_to_next_page='Y' then pageno=pageno+1;
         run;

         proc sort data=&outdsn;
            by %if "&subgrp" ne "" %then %do; &subgrp %end; obs;
         run;
      %end;
   %end;
   %else %do;
     %if %lowcase("&reptype")="table" %then %do;
        data &outdsn;
           set &outdsn;
           where to_be_deleted ne 'Y';
        run;
     %end;
   %end;
      
   %if %lowcase("&reptype")="listing" %then %do;
      *** Handle _DEFAULT_BYVARS if defined ***;
      %if "&_DEFAULT_BYVARS" ne "" %then %do;         
         PROC SORT DATA=&outdsn;
            BY &_DEFAULT_BYVARS. orig_rec_num;
         RUN;
      %end;

      data &outdsn.x;
         set &outdsn;
         obs=_n_;
         page1=ceil(obs/&breakcnt.);
      run;

      data &outdsn;
         set &outdsn.x;
         pageno=page1;
         _page = pageno;
         _bottom_line_= _page;

         drop obs page1;
      run;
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
         prevdat = " "  || strip(upcase("&OUTDSN")) || " " || strip(symget('_work_datasets')) || " ";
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
%mend M_PGBRK;
