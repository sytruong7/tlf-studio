/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_AVAL_ALLDATA.SAS
 * DESCRIPTION:       Macro Will set all AVAL_SUMXX, AVAL_COUNTXX
 * DATA SETS USED:    
 * Parameter: OUTDSN (req) -  (Default value: M_AVAL_ALLDATA)
 *            BIGN (req) - BIGN dataset with sequence number. Default value BIGN1
 *            GRPVAR (opt) - Grouping variable used in summary statistics 
 *            OUTDAT (opt) - option to create output dataset (Y or N). Default value: N. 
 *            DEBUG (req) - Debug options invoked (Y or N). Default value: N. 
 *            VERSION (req) - Version of the macro. Default value: 1.0
 ************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
************************************************************************/

%MACRO M_AVAL_ALLDATA(OUTDSN=, 
   BIGN=,
   GRPVAR=grpvar, 
   OUTDAT=N, 
   DEBUG=N,
   VERSION=1);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: OUTDSN PROCESSED - &OUTDSN.";
      PUT "ALERT:I: BIGN PROCESSED - &BIGN.";
      PUT "ALERT:I: GRPVAR PROCESSED - &GRPVAR.";
      PUT "ALERT:I: OUTDAT PROCESSED - &OUTDAT.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_AVAL_ALLDATA] is currently running macro %m_aval_alldata version 1.0.';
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

   *** Keep Count of er ror messages ***;
   %let _err=no;
   %let _errcnt=0;   

   data _null_;
      length debug $20;

      *** 3)If Debug is neither 'Y' or 'N' then issue information log message ***;
      debug=compress(upcase(strip("&debug")));


      if debug not in("Y","N") then do;
         put ' ';
         put "WAR" "NING:[m_aval_alldata] Parameter DEBUG value can be either 'N' or 'Y'. "
         "Since entered value is neither 'Y' or 'N' default value has been assigned to the "
         "parameter DEBUG=N.";        
         put " ";

         call symputx('debug','N');
      end;

      *** Default BIGN if not specified ***;
      if strip("&bign") = "" then do; 
         call symputx('bign','BIGN1');        
         if exist('bign') then call symputx('bign','BIGN');        
         else if exist('bign0') then call symputx('bign','BIGN0');        
         else if exist('bign1') then call symputx('bign','BIGN1');        
         else if exist('bign2') then call symputx('bign','BIGN2');        
      end;
   run; 

   %if "&_err" = "yes" %then %goto endcheck;

 
   *** 1) If parameter OUTDSN is not provided issue Information log message ***;
   data _null_;
      OUTDSN=strip("&OUTDSN");
      if OUTDSN = '' then do;
         put ' ';
         put "NOTE:[AVALALL] Parameter OUTDSN is missing and default value has "
         "been assigned to the parameter OUTDSN=AVAL_ALLDATA.";
         put " ";
         call symputx('OUTDSN',"AVAL_ALLDATA");         
      end;

      *** 6) If parameter OUTDSN is user provided and it does not follow given convention ***;
      if index(upcase(outdsn),'AVAL_ALLDATA') = 0 and compress(outdsn) ne '' then do;
         put ' ';
         put "ER" "ROR:[m_aval_alldata] Output Data set '&OUTDSN' does not follow the AVAL_ALLDATA "
         "Macro conventions, the output dataset name should use prefix "
         "'AVAL_ALLDATA'.";
         put " ";          

         call symput('_err','yes');
         _errcnt=&_errcnt;
         _errcnt = _errcnt + 1;
         call symputx('_errcnt',_errcnt);
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if M_TF has been called ***;
   %let tf_call=no;
   data _null_;
      if exist('tf') and exist('tf_titft') then 
      call symputx('tf_call','yes');
   run;

   *** Identify and invoke F it not called ***;
   %if "&tf_call" = "no" %then %do;
      *** Copy current program to work folder ***;
      %if %substr(&sysscp,1,3) = LIN %then %do;
         /*
            Linux source program resolution:
            - SAS Studio: use _SASPROGRAMFILE.
            - Batch platform batch: use FILE_PATH from setup.sas because
              SYSIN/SYSPROCESSNAME can point to sas_driver.sas.
            - Fallbacks are retained for other Linux batch/include modes.
         */
         data _null_;
            length fullpath source sysprocessmode sysprocessname $2048 program_name $512;

            sysprocessmode = strip(symget('SYSPROCESSMODE'));
            sysprocessname = lowcase(strip(symget('SYSPROCESSNAME')));

            /* Batch platform batch mode: prefer FILE_PATH. */
            if (index(upcase(sysprocessmode),'BATCH') > 0 or
                index(sysprocessname,'/sigma_association/driver/') > 0 or
                index(sysprocessname,'sas_driver.sas') > 0) and
               symexist('FILE_PATH') and strip(symget('FILE_PATH')) ne '' then do;
               fullpath = strip(symget('FILE_PATH'));
               source   = 'FILE_PATH';
            end;
            /* SAS Studio interactive mode: use _SASPROGRAMFILE. */
            else if symexist('_SASPROGRAMFILE') and strip(symget('_SASPROGRAMFILE')) ne '' then do;
               fullpath = strip(symget('_SASPROGRAMFILE'));
               source   = '_SASPROGRAMFILE';
            end;
            /* Additional Linux fallbacks. */
            else if symexist('FILE_PATH') and strip(symget('FILE_PATH')) ne '' then do;
               fullpath = strip(symget('FILE_PATH'));
               source   = 'FILE_PATH';
            end;
            else if symexist('SIGMA_SAS_PROGRAM_PATH') and strip(symget('SIGMA_SAS_PROGRAM_PATH')) ne '' then do;
               fullpath = strip(symget('SIGMA_SAS_PROGRAM_PATH'));
               source   = 'SIGMA_SAS_PROGRAM_PATH';
            end;
            else if symexist('SYSPARM') and strip(scan(symget('SYSPARM'),1,' ')) ne '' then do;
               fullpath = strip(scan(symget('SYSPARM'),1,' '));
               source   = 'SYSPARM token 1';
            end;
            else if symexist('SYSINCLUDEFILEDIR') and symexist('SYSINCLUDEFILENAME') and
                    strip(symget('SYSINCLUDEFILEDIR')) ne '' and
                    strip(symget('SYSINCLUDEFILENAME')) ne '' then do;
               fullpath = cats(strip(symget('SYSINCLUDEFILEDIR')), '/', strip(symget('SYSINCLUDEFILENAME')));
               source   = 'SYSINCLUDEFILEDIR + SYSINCLUDEFILENAME';
            end;
            else do;
               fullpath = '';
               source   = 'UNRESOLVED';
            end;

            program_name = scan(fullpath, -1, '/\');

            call symputx('fullpath', fullpath, 'L');
            call symputx('program_name', program_name, 'L');
            call symputx('aval_program_source', source, 'L');

            put 'NOTE: [m_aval_alldata] Linux program source: ' source;
            put 'NOTE: [m_aval_alldata] Linux program path: ' fullpath;
            put 'NOTE: [m_aval_alldata] Linux program name: ' program_name;
         run;
      %end;
      %else %do;
         libname _curlib '.';
      %end;
      data _null_;
         length copycmd curpath curprog workpgm fullpath $2048;

         *** Update copy command for Linux ***;
         %if %substr(&sysscp,1,3) = LIN %then %do;
            fullpath = symget('fullpath');
            curprog = symget('program_name');

            if fullpath ne '' and curprog ne '' then
               curpath = substr(fullpath, 1, length(fullpath) - length(curprog) - 1);
            else curpath = '';

            workpgm = strip(pathname('work')) || '/curprog.sas';
            copycmd = "'cp " || '"' || strip(fullpath) || '" "' || strip(workpgm) || '"' || "';";
         %end;
         %else %do;
            /* Windows branch: fullpath is used only by the Linux path logic above.
               Initialize it here to avoid an uninitialized-variable NOTE in Windows logs. */
            fullpath = '';
            curpath = pathname('_curlib');
            curprog = trim(curpath) || trim('\') || strip("%m_get_pgmname") || ".sas";
            workpgm = strip(pathname('work')) || '\curprog.sas';
            copycmd = "'copy " || '"' || strip(curprog) || '" "' || strip(workpgm) || '"' || "';"; 
         %end;
         call symputx('copycmd',copycmd);
         call symputx('workpgm',workpgm);
      run;

      %if &SYSSCP = WIN %then %do;
         options noxwait xsync xmin;
      %end;
      x &copycmd ;

      *** Obtain the M_TF macro call ***;
      %let call_jm_tf=;
      filename workpgm "&workpgm";
      data _null_;
         infile workpgm truncover lrecl=400;
         input curline $char400.;
         curline = left(lowcase(curline));
         length mac_call $400;
         retain mac_on 0 mac_call;

         if index(curline,'%m_tf') and index(curline,'*') ne 1 and index(curline,'/*') ne 1 and
            index(curline,'%*') ne 1 then do;
            mac_on = mac_on + 1;
         end;
         if mac_on then do;
            mac_call = trim(mac_call) || " " || strip(curline);
            call symputx('call_jm_tf',mac_call);
            if index(curline,';') then mac_on = 0;
            *** set limit of five lines ***;
            if mac_on = 5 then mac_on = 0;
         end;
      run;

      *** Call M_TF macro ***;
      &call_jm_tf;
   %end;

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
         length subgrp $80;
         set &v_bign;
         if subgrp ne '' then call symputx('subgrp',subgrp);
      run;
      %put NOTE: The SUBGRP dataset is: &SUBGRP;
   %end;
  
   *** Get the list of datasets with prefix , either M_AVAL_SUM or M_AVAL_COUNT (i.e. AVAL_COUNTxx, AVAL_SUMxx) ***;
   %let datcnt=0;
   data datalist;
      set sashelp.vstable;
      where libname = "WORK" and (
      index(upcase(memname),"AVAL_SUM") or
      index(upcase(memname),"AVAL_COUNT") and
      memname ne 'AVAL+_SUM_PRE'
      );

      retain datcnt 0;
      datcnt = datcnt +1;
      length datvar $40;

      *** Create macro variable list of the datasets ***;
      datvar = compress("dat" || put(datcnt,best.));
      call symputx(datvar,memname);
      call symputx('datcnt',put(datcnt,best.));   

      *** Create macro variable list for block numbers ***;
      length block $20;
      blkvar = compress("blk" || put(datcnt,best.));
      block = tranwrd(lowcase(memname),'aval_count','');
      block = compress(tranwrd(block,'aval_sum',''));
      call symputx(blkvar,block);
      drop block blkvar;
   run;

   *** Capture length of the TRTVAR variable ***;
   %let trtvarlen=20;
   data _null_;
      set sashelp.vcolumn;
      where libname = "WORK" and (
      index(upcase(memname),"AVAL_SUM") or
      index(upcase(memname),"AVAL_COUNT")) and
      upcase(name) = 'TRTVAR';
      call symputx('trtvarlen',length);
   run;

   *** Identify the Prefix based on dataset name for data list ***;
   data datalist;
      set datalist;
      length prefix $40;
      prefix = memname;
      prefix = compress(tranwrd(prefix,'1',''));
      prefix = compress(tranwrd(prefix,'2',''));
      prefix = compress(tranwrd(prefix,'3',''));
      prefix = compress(tranwrd(prefix,'4',''));
      prefix = compress(tranwrd(prefix,'5',''));
      prefix = compress(tranwrd(prefix,'6',''));
      prefix = compress(tranwrd(prefix,'7',''));
      prefix = compress(tranwrd(prefix,'8',''));
      prefix = compress(tranwrd(prefix,'9',''));
      prefix = compress(tranwrd(prefix,'0',''));
      drop datvar;
   run;

   *** Verify any empty datasets and remove them ***;
   %let any_empty=no;
   %do i = 1 %to &datcnt;
      %let dsid = %sysfunc( open(&&dat&i) );
      %let nobs = %sysfunc( attrn(&dsid,nobs) );
      %let rc = %sysfunc( close(&dsid) );

      data _null_;
        if index(lowcase("&&dat&i"),'aval_count') then call symputx('aval_type','COUNT');
        if index(lowcase("&&dat&i"),'aval_sum') then call symputx('aval_type','SUMMARY');
      run;

      *** Obtain the dataset label ***;
      proc contents data = &&dat&i out=dlabel noprint;
      run;
    
      data _null_;
         set dlabel;
         length curvar $20;
         curvar = "dlab&i";
         call symputx(curvar,memlabel);
      run;
         
      %if &nobs = 0 %then %do;      
         %let any_empty=yes;
         %put NOTE: [aval_alldata] has encountered an input dataset "&&dat&i" that has 0 observations. Please verify and re-run with data values.;
         *** Create an empty row ***;
         data &&dat&i;
            *** Handle M_AVAL_COUNT data variables ***;
            %if "&aval_type" = "COUNT" %then %do;
               attrib type length = $20 ;
               attrib aval_label length = $2000 ;
               attrib aval_countc length = $2000 ;
               attrib aval_namec length = $2000 ;
               attrib block length = $10 ;
               attrib bign_where length = $200 ;
               attrib trtvar length = $&trtvarlen. ;
               attrib aval_count length = 8 ;
               attrib aval_bign length = 8 ;
               attrib trtvarn length = 8 ;
               attrib aval_namen length = 8 ;
               attrib secondary_where length = $200 ;
               
               type='COUNT';
               aval_label="";
               aval_countc= '';
               aval_count= .;
               block="&&blk&i";

               aval_namec = '';
               bign_where = '';
               trtvar = '';
               aval_bign = .;
               trtvarn = .;
               aval_namen = .;
               secondary_where = '';
            %end;

            *** Handle M_AVAL_SUM data variables ***;
            %if "&aval_type" = "SUMMARY" %then %do;
               attrib aval_label length = $200;
               attrib block length = $10;
               attrib trtvarn length = 8;
               attrib type length = $20;
               attrib n length = 8;
               attrib mean length = 8;
               attrib median length = 8;
               attrib std length = 8;
               attrib stderr length = 8;
               attrib min length = 8;
               attrib max length = 8;
               attrib lclm length = 8;
               attrib uclm length = 8;
               attrib q1 length = 8;
               attrib q3 length = 8;
               attrib prec_decm length = $20;
               attrib min_round length = 8;
               attrib mean_round length = 8;
               attrib std_round length = 8;
               attrib minc length = $10;
               attrib maxc length = $10;
               attrib meanc length = $10;
               attrib medianc length = $10;
               attrib lclmc length = $10;
               attrib uclmc length = $10;
               attrib q1c length = $10;
               attrib q3c length = $10;
               attrib stdc length = $10;
               attrib stderrc length = $10;
               attrib nc length = $12;
               attrib meanstdc length = $40;
               attrib meanstderrc length = $40;
               attrib rangec length = $40;
               attrib q1c_q3c length = $40;
               attrib cic length = $40;
               attrib aval_namec length = $2000;

               type= 'SUMMARY';
               aval_label= '';
               aval_namec= '';
               nc= ''; 
               n= .; 
               block= "&&blk&i";

               trtvarn = .;
               mean = .;
               median = .;
               std = .;
               stderr = .;
               min = .;
               max = .;
               lclm = .;
               uclm = .;
               q1 = .;
               q3 = .;
               prec_decm = '';
               min_round = .;
               mean_round = .;
               std_round = .;
               minc = '';
               maxc = '';
               meanc = '';
               medianc = '';
               lclmc = '';
               uclmc = '';
               q1c = '';
               q3c = '';
               stdc = '';
               stderrc = '';
               meanstdc = '';
               meanstderrc = '';
               rangec = '';
               q1c_q3c = '';
               cic = '';
            %end;

            *** AVAL_VAR as passed thru dataset label ***;
            length AVAL_VAR $40;
            AVAL_VAR = upcase("&&dlab&i");

         run;
      %end;
   %end;

   *** Renumber data count for sorting ***;
   data datalist2;
      set datalist;
      curblock = tranwrd(lowcase(memname),"aval_count","");
      curblock = compress(tranwrd(curblock,"aval_sum",""));
      block = input(compress(curblock),best.);
      drop curblock;
   run;

   proc sort data = datalist2;
      by block;
   run;

   data datalist;
      set datalist2;
      datcnt = block;
      drop block;
   run;

   *** Re-create data list macro variables ***;
   %if "&any_empty" = "yes" %then %do;
      %let datcnt=0;
      data _null_;
         set datalist (drop=datcnt);
         retain datcnt 0;
         datcnt = datcnt +1;
         *** Create macro variable list of the datasets ***;
         datvar = compress("dat" || put(datcnt,best.));
         call symputx(datvar,memname);
         call symputx('datcnt',datcnt);   
      run;
   %end;

   *** 2) If list of datasets to be set is empty then issue ER ROR message ***;
   data _null_;
      if &datcnt = 0 then do;
         put ' ';
         put "ER" "ROR:[m_aval_alldata] Input Data sets with prefix AVAL_SUM or AVAL_COUNT "
         "does not exist.";
         put " ";
         call symput('_err','yes');
         _errcnt=&_errcnt;
         _errcnt = _errcnt + 1;
         call symputx('_errcnt',_errcnt);
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Set all datasets from the List ***;
   %if &datcnt > 0 %then %do;
      data &outdsn;
         *** Set GRPVAR length to 2000 characters to prevent truncation. ***;
         length grpvar $2000 ;
         grpvar = " ";

         set 
         %do i = 1 %to &datcnt;
             &&dat&i (in=A&i)
         %end;
         ;

         *** AVAL_VAR as passed thru dataset label ***;
         length AVAL_VAR $40;
         %do i = 1 %to &datcnt;
            if (A&i) then AVAL_VAR = upcase("&&dlab&i");
         %end;        
      run;   
   %end;

   *** Verify if input dataset has GRPVAR ***;
   proc contents data = &outdsn
      out=v_grpvar noprint;
   run;

   %let any_grpvar=no;
   %let v_namec=char;

   data _null_;
      set v_grpvar;
      if upcase(name) = upcase("&grpvar") 
      then call symputx('any_grpvar','yes');

      *** Handle case of numeric AVAL_NAMEC **;
      if upcase(strip(name)) = 'AVAL_NAMEC' and type = 1 then 
      call symputx('v_namec','num');
   run;

   *** Update AVAL_NAMEC to be character if numeric ***;
   %if "&v_namec" = "num" %then %do;
      data &outdsn;
         set &outdsn (rename=(AVAL_NAMEC=n_JM_AVAL_NAMEC));
         length AVAL_NAMEC $2000;
         AVAL_NAMEC = strip(put(n_JM_AVAL_NAMEC,best.));
         drop n_JM_AVAL_NAMEC;
      run;
   %end;

   *** Remove GRPVAR if it does not exist ***;
   data _null_;
     if "&any_grpvar" ="no" then 
     call symputx('GRPVAR', '');
   run;
  
   *** 4) If variable AVAL_LABEL and Block from AVAL_SUMXX or AVAL_COUNTXX are not unique ***;
   proc sort data = &outdsn
      out=v_label_block1;
      by &grpvar aval_label block;
   run;

   data v_label_block3;
      length AVAL_NAMEC $2000;
      set v_label_block1;
      by &grpvar aval_label block;

      length lagblock laglabel lagnamec $400;

      laglabel=lag(aval_label);
      lagblock=lag(block);
      lagnamec = strip(lag(aval_namec));
      %if &grpvar. ne %str() %then %do;laggrpvar = lag(&grpvar);%end;

      if _n_ > 1 then do;
         *** Skip checking for issue when no data is to be reported ***;
         if (strip(laglabel) = strip(aval_label)) and 
            (lagblock ne block) and
            (aval_label ne lagnamec) and (aval_label ne '') %if &grpvar. ne %str() %then %do; and &grpvar=laggrpvar %end;
            then do;
            blocks = "'" || trim(block) || "' and '" || trim(lagblock) || "'";
            if aval_label ne 'No Data to Report' then do;
               put ' ';
               put "ER" "ROR:[m_aval_alldata] Following list of BLOCK are associated "
               "with more than one AVAL_LABEL values:                                              "
               "   AVAL_LABEL='" aval_label +(-1) "' BLOCK=" blocks +(-1) "." ;
               put " " ;          
               call symput('_err','yes');
               _errcnt=&_errcnt;
               _errcnt = _errcnt + 1;
               call symputx('_errcnt',_errcnt);
            end;
         end;
      end;
   run;         
    
   proc sort data = &outdsn
      out=v_label_block2;
      by &grpvar aval_label aval_namec block ;
   run;

   data v_label_block3;
      set v_label_block2;
      by &grpvar aval_label aval_namec block ;

      length lagblock laglabel lagnamec $200;

      laglabel=lag(aval_label);
      lagnamec=lag(aval_namec);
      lagblock=lag(block);
      if _n_ > 1 then do;
         if (laglabel = aval_label) and 
            (lagnamec = aval_namec) and 
            (lagblock ne block) and 
            (aval_label ne '')  
            then do;
            blocks = "'" || trim(lagblock) || "' and '" || trim(block) || "'";
            if aval_label ne 'No Data to Report' then do;
               put ' ';
               put "ER" "ROR:[m_aval_alldata] Following AVAL_LABEL are associated "
               "with more than one BLOCK values: "
               "BLOCK=" blocks +(-1) ", AVAL_LABEL=" aval_label;

               call symput('_err','yes');
               _errcnt=&_errcnt;
               _errcnt = _errcnt + 1;
               call symputx('_errcnt',_errcnt);
            end;
         end;
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;            

   *** 5) Local macro variable _err is used to count the number ***;

   *** Get the list of datasets with prefix , either "M_AVAL_SUM" or "M_AVAL_COUNT" ***;
   PROC SQL;
      CREATE TABLE SETDSET AS 
      SELECT DISTINCT MEMNAME FROM DICTIONARY.TABLES 
      WHERE UPCASE(LIBNAME)="WORK" and 
      (
       (index(memname,'AVAL_SUM') > 0 or index(memname,'AVAL_COUNT') > 0 )
       and index(memname,'AVAL_SUM_PRE') = 0
      );
   QUIT;

   *** Remove output dataset form input dataset list ***;
   DATA SETDSET;
      SET SETDSET;
      IF UPCASE(MEMNAME)="&OUTDSN" THEN DELETE;
   RUN;

   *** Create macro variables based upon the list of input datasets ***;
   %let TSDSET=0;
   DATA _NULL_;
      SET SETDSET END=EOF;
      CALL SYMPUTX(CATT("SDSET",_N_),MEMNAME);
      IF EOF THEN CALL SYMPUTX("TSDSET",put(_N_,best.));
   RUN;
   
   %LOCAL I;

   *** Set all datasets from the List and Output the dataset with provided parameter value or default value of &OUTDSN ***;
   DATA &OUTDSN.;
      *** LENGTH GRPVAR GRPLABEL $200.;
      *** Set GRPVAR length to 2000 characters to prevent truncation. ***;
      length grpvar $2000 ;
      grpvar = " ";
      SET %DO I=1 %TO &TSDSET;
            &&SDSET&I..  (in=A&i)
          %END;
      ;

      *** AVAL_VAR as passed thru dataset label ***;
      length AVAL_VAR $40;
      %do i = 1 %to &datcnt;
         if (A&i) then AVAL_VAR = upcase("&&dlab&i");
      %end;        
   RUN;

   *** Continue with logic of output dataset after AVAL_SUMxx and AVAL_COUNTxx ***;
   %if "&outdsn" ne "" %then %do;
      PROC SORT DATA=&outdsn.;
         BY %if "&subgrp" ne "" %then %do; &subgrp %end;  
            TRTVARN;
      RUN;

      PROC SORT DATA=&bign.;
         BY %if "&subgrp" ne "" %then %do; &subgrp %end;  
            TRTVARN;
      RUN;

      *** Verify if Summary Type of COUNT exists ***;
      %let docount=no;
      data _null_;
         set &outdsn. ;
         if type = 'COUNT' then
         call symputx('docount','yes');
      run;

      *** Standardize BIGN_WHERE length before the MERGE only when the
          variable exists in at least one input dataset.  This prevents
          BIGN_WHERE from being created as an not assigned variable when
          neither input dataset contains it. ***;
      %local _bign_where_len;
      %let _bign_where_len=0;

      data _null_;
         length dsname $128;
         maxlen=0;

         do _i=1 to 2;
            if _i=1 then dsname="&outdsn.";
            else dsname="&bign.";

            _dsid=open(strip(dsname),'I');
            if _dsid > 0 then do;
               _vnum=varnum(_dsid,'BIGN_WHERE');
               if _vnum > 0 and vartype(_dsid,_vnum)='C' then
                  maxlen=max(maxlen,varlen(_dsid,_vnum));
               _rc=close(_dsid);
            end;
         end;

         call symputx('_bign_where_len',maxlen,'L');
      run;

      %if %sysevalf(&_bign_where_len > 0) %then %do;
         %put NOTE: [aval_alldata] BIGN_WHERE length standardized to $&_bign_where_len before merge.;
      %end;
      %else %do;
         %put NOTE: [aval_alldata] BIGN_WHERE is not present in either merge input, no variable is created.;
      %end;

      DATA &outdsn.;
         %if %sysevalf(&_bign_where_len > 0) %then %do;
            length BIGN_WHERE $&_bign_where_len;
         %end;
         MERGE &outdsn. &bign.;
         BY %if "&subgrp" ne "" %then %do; &subgrp %end;  
            TRTVARN;

         %if "&docount" = "yes" %then %do;
         length colval $40;
         IF TYPE="COUNT" THEN DO;
            *** Old logic ***;
            *** IF M_AVAL_COUNT ^ IN (.,0) THEN DO;
            ***    COLVAL=strip(put(M_AVAL_COUNT,8.0))||" ("||strip(put((M_AVAL_COUNT/AVAL_BIGN)*100,5.1))||')';
            *** END;
            *** ELSE IF M_AVAL_COUNT IN (.,0) THEN DO;
            ***    COLVAL="0";
            *** END;
            colval=aval_countc;
         END;
         %end;
      run;


   %end;

   *** Delete temporary datasets only when debug is not set to Yes ***;
   %if "&debug" = "N" or %upcase("&debug") = "NO" %then %do;
      PROC DATASETS LIBRARY=WORK NOLIST;
         DELETE
            %DO I=1 %TO &TSDSET;
               &&SDSET&I..
            %END;
         ;
      QUIT;
   %end;

   *** Remove empty rows in the event of empty datasets **;
   %if "&any_empty" = "yes" %then %do;
      data &outdsn;
         set &outdsn;
         if aval_bign = . and trtvarn = . then delete;
      run;
   %end;

   *** Sort if more than nine blocks ***;
   %if &datcnt > 9 %then %do;
      data alldata1;
         set &OUTDSN;
         curblock=input(block,best.);
      run;

      proc sort data = alldata1;
         by curblock trtvarn;
      run;

      data &OUTDSN;
         set alldata1;
         drop curblock;
      run;
   %end;
 
   *** Mark the end of parameter checking ***;
   %endcheck:

   data _null_;
      _errcnt=&_errcnt;
      if _errcnt > 0 then do;
         put ' ';
         put "ER" "ROR:[m_aval_alldata] Review Macro User Err messages and trace value "
         "increments for local macro variable _errcnt=&_errcnt.. "
         "M_AVAL_ALLDATA Macro will exit now.";
         put " ";          
      end;
   run;

   %if %sysfunc(exist(TF)) %then %do;
      *** Capture the dataset name and label ***;
      data _null_;
         set tf;
         datlab = strip(strip(title1) || " " || strip(title2) || " " || strip(title3));
         call symputx('datlab',datlab);
         datnam = strip("&valoutnm") || "_ALLDATA";
         call symputx('datnam',datnam);

         *** Hold off on producing _ALLDATA until ARD model is defined ***;
         call symputx('hold_alldata',datnam);
      run;
   %end;

   *** Verify if any AVAL_COUNT ***;
   %let anycount=no;
   data _null_;
      set &outdsn;
      if type = "COUNT" then 
      call symputx('anycount','yes');
   run;

   *** Verify the case of 'No Data to Report' ***;
   proc sql;
      create table v_nodata as 
      select distinct aval_namec from &outdsn
      where aval_namec ne '';
   quit;

   %let nodata=no;
   data _null_;
      set v_nodata end=eof;
      if aval_namec = 'No Data to Report' and _n_=1 and eof then 
      call symputx('nodata',"yes");
   run;
   
   %if "&nodata" = "yes" %then %do;
      data alldata1;
         set &outdsn;
         where compress(block) ne '';
      run;
     
      *** Verify whether the variable TRTN exists before referencing it, and only use it if it is present. ***;
      %let v_trtn=0;
      data _null_;
         set sashelp.vcolumn;
         where upcase(libname)='WORK' and upcase(memname) = upcase("&outdsn");
         if upcase(name) = 'TRTN' then call symputx('v_trtn',1);
      run;

      data alldata2;
         set &outdsn;
         where compress(block) = '';
         *** Update to keep AVAL_FMTNAME ***;
         keep block aval_bign trtvarn aval_bign_label aval_fmtname 
         %if &v_trtn %then %do;
         trtn
         %end;
         ;
      run;

      data _null_;
         set alldata1;
         length curvar $20;
         curvar = compress('block' || put(_n_,best.));
         call symputx(curvar,block);
         call symputx('blockcnt',_n_);
      run;

      data alldata3;
         set alldata2;
         %do i = 1 %to &blockcnt;
         block=strip("&&block&i");
         output;
         %end;
      run;

      proc sort data = alldata1;
         by block;
      run;

      proc sort data = alldata3;
         by block;
      run;

      *** Create a NO DATA entry for each block to be used in the transpose process. ***;
      data &outdsn;
         merge alldata1 
               alldata3;
         by block;
         aval_label = 'NO DATA TO REPORT';
      run;
   %end;

   *** Identify the COUNT and percentage digits for spacing ***;
   %let anycount=no;
   %let maxdigit=0;
   %let maxpctdigit=0;
   %if %sysfunc(exist(&outdsn)) %then %do;
   data _null_;
      set &outdsn;
      if upcase(type) = 'COUNT' then do;
         call symputx('anycount','yes');
      end;
   run;
   %end;

   %if "&anycount"="yes" %then %do;
   data _null_;
      set &outdsn end=eof;
      retain maxcnt 0 maxdigit 0 maxpctdigit 0;
      length pcttext pctclean pctinteger $200;

      if upcase(type) = 'COUNT' then do;
         if index(aval_countc,'(') then do;
            *** Determine maximum COUNT digit width ***;
            *** Handle case where N count has slash ***;
            ncount = substr(aval_countc,1,index(aval_countc ,'(')-1);
            if index(ncount,'/') then curcnt = input(substr(aval_countc,1,index(aval_countc ,'/')-1),best.);
            else curcnt = input(substr(aval_countc,1,index(aval_countc ,'(')-1),best.);
            if curcnt > maxcnt then maxcnt = curcnt;
            maxdigit = length(strip(put(maxcnt,best.)));

            *** Determine maximum percentage integer digit width ***;
            pctopen = index(aval_countc,'(');
            pctclose = index(aval_countc,')');
            if pctclose > pctopen then do;
               pcttext = strip(substr(aval_countc,pctopen+1,pctclose-pctopen-1));
               pctclean = compress(pcttext,'% ');
               pctnum = input(pctclean,??best32.);

               if not missing(pctnum) then do;
                  if index(pctclean,'.') then pctinteger = scan(pctclean,1,'.');
                  else pctinteger = pctclean;
                  pctinteger = compress(pctinteger,'+-');
                  pctdigit = lengthn(strip(pctinteger));
                  if pctdigit > maxpctdigit then maxpctdigit = pctdigit;
               end;
            end;
         end;
      end;

      if eof then do;
         call symputx('maxdigit',put(maxdigit,best.));
         call symputx('maxpctdigit',put(maxpctdigit,best.));
      end;
   run;
   %end;

   *** Enhance decimal alignment for COUNT and percentage for different blocks ***;
   %if "&anycount" = "yes" %then %do;
      data &outdsn;
         set &outdsn;
         length pcttext pctclean pctinteger $200;

         if upcase(type) = 'COUNT' and index(aval_countc ,'(') then do;
            spaces = "          ";

            *** Align COUNT values to the maximum COUNT digit width ***;
            *** Handle case where N count has slash ***;
            ncount = substr(aval_countc,1,index(aval_countc ,'(')-1);
            if index(ncount,'/') then curcnt = input(substr(aval_countc,1,index(aval_countc ,'/')-1),best.);
            else curcnt = input(substr(aval_countc,1,index(aval_countc ,'(')-1),best.);
            if length(strip(put(curcnt,best.))) < &maxdigit then do;
               curdigit = length(strip(put(curcnt,best.)));
               aval_countc = substr(spaces,1,&maxdigit-curdigit) || left(aval_countc);
            end;

            *** Normalize percentage text and align decimals without padding inside parentheses ***;
            *** Percentage padding is placed BEFORE the opening parenthesis. ***;
            *** Example with max two integer digits: 71 (46.1),  4  (2.6) ***;
            *** Example with max three integer digits: 200 (100), 100  (50.0),  50  (25.0),  10   (5.0),   5   (2.5) ***;
            pctopen = index(aval_countc,'(');
            pctclose = index(aval_countc,')');
            if pctclose > pctopen and &maxpctdigit > 0 then do;
               pcttext = strip(substr(aval_countc,pctopen+1,pctclose-pctopen-1));
               pctclean = compress(pcttext,'% ');
               pctnum = input(pctclean,??best32.);

               if not missing(pctnum) then do;
                  if index(pctclean,'.') then pctinteger = scan(pctclean,1,'.');
                  else pctinteger = pctclean;
                  pctinteger = compress(pctinteger,'+-');
                  pctdigit = lengthn(strip(pctinteger));
                  pctpad = max(0,&maxpctdigit-pctdigit);

                  *** Move the alignment padding before '(' so percentage starts immediately after '(' ***;
                  if pctpad > 0 then
                     aval_countc = substr(aval_countc,1,pctopen-1)
                                      || substr(spaces,1,pctpad)
                                      || '('
                                      || strip(pcttext)
                                      || substr(aval_countc,pctclose);
                  else
                     aval_countc = substr(aval_countc,1,pctopen-1)
                                      || '('
                                      || strip(pcttext)
                                      || substr(aval_countc,pctclose);
               end;
            end;
         end;

         if upcase(type) = 'COUNT' and compress(aval_countc) = '0' then do;
            spaces = "          ";
            if &maxdigit=1 then aval_countc = substr(spaces,1,1) || left(aval_countc);
            else aval_countc = substr(spaces,1,&maxdigit-1) || left(aval_countc);
         end;

         *** Keep COLVAL synchronized with the final aligned COUNT text. ***;
         *** M_AVAL_SUM_TRANS transposes COLVAL into TRTN columns used by M_AVAL_REPORT. ***;
         if upcase(type) = 'COUNT' then colval = aval_countc;

         drop curcnt spaces curdigit ncount
              pctopen pctclose pctnum pctdigit pctpad
              pcttext pctclean pctinteger;
      run;
   %end;

   *** Hold off on producing _ALLDATA dataset until ARD model is defined ***;
   %if %upcase("&hold_alldata") ne %upcase("&datnam") %then %do;
      *** Create dataset based upon AVAL_ALLDATA in TLFDATA library **;
      data tlfdata.&datnam (label="&datlab");
         set &outdsn;

         %if "&anycount" = "yes" %then %do;
            *** Impute AVAL_PERCENT ***;
            if aval_countc ne '' then do;
               if compress(aval_countc) = '0' then AVAL_PERCENT = 0;
               else do;
                  if index(aval_countc,'(') then do;
                     *** Handle footnote reference with square brackets [] ***;
                     if index(aval_countc,'[') and index(aval_countc,']') then do;
                        if index(aval_countc,']') = length(aval_countc) then temp_count = substr(aval_countc,1,index(aval_countc,'[')-1);
                        else temp_count = substr(aval_countc,1,index(aval_countc,'[')-1) || substr(aval_countc,index(aval_countc,']')+1);
                        AVAL_PERCENT = input(tranwrd(substr(temp_count,index(temp_count,'(')+1),')',''),best.);
                        drop temp_count;
                     end;
                     else AVAL_PERCENT = input(tranwrd(substr(aval_countc,index(aval_countc,'(')+1),')',''),best.);
                  end;
               end;         
            end;
         %end;
      run;
   %end;

   *** Capture all variables data to be added ***;
   data _null_;
      set sashelp.vstable;
      where upcase(libname) = 'WORK' and index(lowcase(memname),'add_alldata_') = 1;
      length curvar $20;
      curvar = compress('add' || put(_n_,best.));
      call symputx(curvar,memname);
      call symputx('addcnt', put(_n_,best.));
   run;
  
   data add_alldata;
      set
      %do i=1 %to &addcnt;
          &&add&i
      %end;
      ;
   run;

/**
   *** Delete temporary datasets ***;
   proc datasets library=work;
      delete
      %do i=1 %to &addcnt;
          &&add&i
      %end;
      ;
   run;
   quit;
***/
   *** Add parameter OUTDAT for option to hold off on producing _ALLDATA dataset used in ARD model is defined ***;
   %if %upcase("&OUTDAT") = "Y" or %upcase("&OUTDAT") = "YES" %then %do;
      proc sort data = add_alldata;
         by block;
      run;

      data pre_alldata;
         set tlfdata.&datnam ;
         order = _n_;
         title_by=1;
      run;

      *** Obtain titles and foonotes ***;
      data pre_title;
         set tf;
         title_by = 1;
         keep title_by Type Name Number Program Title1 Title2 Title3 Title4 Title5 Title6 Title7 Title8 Footnote1 Footnote2 
              Footnote3 Footnote4 Footnote5 Footnote6 Footnote7 Footnote8 ;
      run;

      proc sort data = pre_title;
         by title_by;
      run;

      proc sort data = pre_alldata;
         by title_by;
      run;

      data pre_alldata2;
         merge pre_alldata
               pre_title;
         by title_by;
         drop title_by;
      run;

      proc sort data = pre_alldata2;
         by block order;
      run;

      *** Update the final TLFDATA with the additional variables ***;
      data tlfdata.&datnam (label="&datlab");
         *** Position the parameter variables first ***;
         retain BLOCK VAR SECONDARY_WHERE SIGD BYVAR SUBGRP;
         merge pre_alldata2
               add_alldata;
         by block;
         drop order ;
      run;
   %end;

   *** Clean up WORK library datasets unless the debug option is specified ***;
   %if "&debug" = "N" or %upcase("&debug") = "NO" %then %do;
      %let datcnt=0;
      data _null_;
         *** Updated this WORK area datasets to 9000 rather than 3000 in length ***;
         length curvar $20 prevdat $9000;
         retain datcnt 0;
         set sashelp.vstable;
         where upcase(libname) = 'WORK';
         prevdat = " " || strip(upcase("&OUTDSN")) || " " || strip(symget('_work_datasets')) || " ";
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
%MEND M_AVAL_ALLDATA;

