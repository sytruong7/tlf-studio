/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_FMT.SAS
 * DESCRIPTION:       Macro used to create user defined formats across the study
 *                    to display the SAS data values as required by the user.
 * DATA SETS USED:    - None
 * GLOBAL MACRO VARS: - None
 * INPUT FILES:       Excel spreadsheet (.xlsx) which creates a control dataset to create a format.
 * Parameter: DIR (REQUIRED) - Directory path where the formats excel spreadsheet is located.
 *               For example:  (C:\path\to\study\statdoc )is the directory location where
 *               the formats excel spreadsheet is located then the parameter  ( dir= C:\path\to\study\statdoc).
 *               Note: The directory path should not contain the name of the excel file.
 *            INFILE (REQUIRED) - Default is Formats.xlsx. If the user wants to use a different
 *               file name, the macro will handle it but, it expects the required columns in the input file
 *               i.e, FMTNAME, START,END,LABEL,TYPE,SEXCL,EEXCL.
 *               Example:  (infile= XXXXX)
 *               Note 1:  The macro imports the information from 'Sheet1' tab of the excel document.
 *               Note 2: The user is required to enter the file name without the extension of the file.
 *               Example : (infile= Formats)
 *               Incorrect: (infile= Formats.xlsx).
 *            LIB (REQUIRED) - Format catalog library reference for writing the generated format. Defaults to work.
 *            DEBUG (OPTIONAL) - Default value is 'N'. If the user wants, he/she can invoke the debug options.
 *            VERSION (OPTIONAL) - Default value is 1.0: version of the macro that is being used.
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/


%macro M_FMT (DIR=, INFILE=, LIB=, DEBUG=, VERSION=);

   *** Document in log what parameter value specified ***;
   data _null_;
      put " ";
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: DIR PROCESSED - &DIR.";
      PUT "ALERT:I: INFILE PROCESSED - &INFILE.";
      PUT "ALERT:I: LIB PROCESSED - &LIB.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_FMT] is currently running macro %m_fmt version 1.0.';
      put " ";
   run;

   *** Verify if the SYMBOLGEN options is set ***;
   data _null_;
      set sashelp.voption;
      where optname = 'SYMBOLGEN';
      call symputx('c_symbolgen',setting);
   run;

   *** Verify default parameters ***;
   %let _err=no;
   data _null_;
      *** Set default values ***;
      if compress("&infile") = "" then
         call symputx('infile','Formats.xlsx','L');
      else if lowcase(scan(strip("&infile"),-1,'.')) ne 'xlsx' then
         call symputx('infile',cats(strip("&infile"),'.xlsx'),'L');
   
      if compress("&lib") = "" then
         call symputx('lib','WORK','L');

      if compress("&Version") = "" then
         call symputx('Version','1','L');

      debug=upcase(strip("&debug"));
      if compress(debug) = '' then do;
         debug='N';
         call symputx('debug','N');
      end;
      if debug not in("N","Y") then do;
         put " ";
         put "ER" "ROR:[M_FMT] An invalid character has specified to the parameter DEBUG=&DEBUG.. "
             'Only "Y" or "N" is permitted. Please specify proper DEBUG.';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;
   
   %if %upcase("&debug") = "Y" or %upcase("&debug") = "YES" %then %do;
      %let _err=no;

      *** 2) Check whether the input path directory  DIR exists ***;
      data _null_;
         if fileexist("&dir.") = 0 and compress("&DIR") ne '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Directory specified in macro parameter DIR "
            "(&DIR) does not exist. Please check DIR. Macro M_FMT will "
            "exit now.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** 1) Check whether the input file INFILE exists in the directory ***;
      data _null_;
         if fileexist("&dir./&infile") = 0 and compress("&dir") ne '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] File specified in macro parameter INFILE "
            "(&INFILE Tab=Sheet1) does not exist in directory DIR "
            "(&DIR). Please check INFILE. Macro M_FMT will exit now.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** 9) Check whether all required macro parameters were specified (DIR, INFILE, LIB, DEBUG, VERSION ***;
      data _null_;
         if compress("&DIR") = '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Macro parameter DIR is required. Please specify it."
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         end;
         if compress("&INFILE") = '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Macro parameter INFILE is required. Please specify it."
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         end;
         if compress("&LIB") = '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Macro parameter LIB is required. Please specify it."
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         end;
         if compress("&DEBUG") = '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Macro parameter DEBUG is required. Please specify it."
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         end;
         if compress("&VERSION") = '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] Macro parameter VERSION is required. Please specify it."
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
      
      /* Copy the Excel to temporary WORK location. Linux batch resolves the source path when DIR is blank. Windows/DOS retains prior copy logic. */
      data _null_;
         length dir infile curpath in_file tmpfile copycmd $1024;
         length sigma_sas_program_path sas_program program_dir base_name lastchar candidate resolved_from $1024;

         dir = strip(symget('dir'));
         infile = strip(symget('infile'));

         /* Initialize path-resolution helper variables for all operating systems.
            This keeps the Linux batch logic unchanged, while preventing Windows
            from writing uninitialized-variable NOTE messages for these variables. */
         sigma_sas_program_path = '';
         sas_program            = '';
         program_dir            = '';
         base_name              = '';
         lastchar               = '';
         candidate              = '';
         resolved_from          = '';

         *** Allow caller to pass either Formats or Formats.xlsx ***;
         if infile = '' then infile = 'Formats.xlsx';
         else if lowcase(scan(infile,-1,'.')) ne 'xlsx' then infile = cats(infile,'.xlsx');
         call symputx('infile', infile, 'L');

         curpath = pathname('work');

         %if %upcase(%substr(&sysscp,1,3)) = LIN %then %do;
            *** Linux batch logic: resolve the Excel source as an absolute path when DIR is blank. ***;
            tmpfile = cats(curpath, '/', scan(infile,-1,'/\\'));
            sigma_sas_program_path = '';
            sas_program            = '';
            program_dir            = '';
            candidate              = '';
            resolved_from          = '';

            if indexc(infile,'/\\') > 0 then do;
               in_file = infile;
               resolved_from = 'INFILE includes a path';
            end;
            else if dir ne '' then do;
               lastchar = substrn(dir,length(dir),1);
               if lastchar in ('/','\\') then in_file = cats(dir, infile);
               else in_file = cats(dir, '/', infile);
               resolved_from = 'DIR';
            end;
            else do;
               /* Linux path priority:
                  1) SIGMA_SAS_PROGRAM_PATH for the batch platform.
                  2) _SASPROGRAMFILE for SAS Studio.
                  Windows/DOS logic is intentionally unchanged in the non-Linux branch. */
               /* First priority on the batch platform: SIGMA_SAS_PROGRAM_PATH.
                  This macro variable contains the full path and SAS program file name. */
               if symexist("SIGMA_SAS_PROGRAM_PATH") then
                  sigma_sas_program_path = strip(symget("SIGMA_SAS_PROGRAM_PATH"));

               if sigma_sas_program_path ne '' and indexc(sigma_sas_program_path,'/\\') > 0 then do;
                  base_name   = scan(sigma_sas_program_path,-1,'/\\');
                  program_dir = substr(sigma_sas_program_path,1,length(sigma_sas_program_path)-length(base_name)-1);

                  if program_dir ne '' then do;
                     lastchar = substrn(program_dir,length(program_dir),1);
                     if lastchar in ('/','\\') then candidate = cats(program_dir, infile);
                     else candidate = cats(program_dir, '/', infile);
                     in_file = candidate;
                     resolved_from = 'SIGMA_SAS_PROGRAM_PATH';
                  end;
               end;

               /* Second priority on Linux: _SASPROGRAMFILE from SAS Studio. */
               if in_file = '' then do;
                  if symexist('_SASPROGRAMFILE') then sas_program = strip(symget('_SASPROGRAMFILE'));

                  if sas_program ne '' and indexc(sas_program,'/\\') > 0 then do;
                     base_name   = scan(sas_program,-1,'/\\');
                     program_dir = substr(sas_program,1,length(sas_program)-length(base_name)-1);

                     if program_dir ne '' then do;
                        lastchar = substrn(program_dir,length(program_dir),1);
                        if lastchar in ('/','\\') then candidate = cats(program_dir, infile);
                        else candidate = cats(program_dir, '/', infile);
                        in_file = candidate;
                        resolved_from = '_SASPROGRAMFILE (SAS Studio)';
                     end;
                  end;
               end;

               if in_file = '' then do;
                  in_file = infile;
                  resolved_from = 'relative file name fallback';
               end;
            end;
            copycmd = "systask command 'cp " || quote(strip(in_file)) || " " || quote(strip(tmpfile)) || "' WAIT";

            put "NOTE: [M_FMT] Linux OS detected. Windows copy logic is unchanged.";
            put "NOTE: [M_FMT] Resolved Excel source using: " resolved_from;
            put "NOTE: [M_FMT] SIGMA_SAS_PROGRAM_PATH value: " sigma_sas_program_path;
            put "NOTE: [M_FMT] _SASPROGRAMFILE value: " sas_program;
         %end;
         %else %do;
            *** Windows/DOS logic retained from prior macro behavior. ***;
            tmpfile = cats(curpath, '\', scan(infile,-1,'/\'));

            if indexc(infile,'/\') > 0 then in_file = infile;
            else if dir = '' then in_file = infile;
            else do;
               lastchar = substrn(dir,length(dir),1);
               if lastchar in ('/','\') then in_file = cats(dir, infile);
               else in_file = cats(dir, '\', infile);
            end;

            copycmd = "systask command 'copy " || quote(strip(in_file)) || " " || quote(strip(tmpfile)) || "' WAIT";
         %end;

         call symputx('copycmd', copycmd, 'L');
         call symputx('tmpfile', tmpfile, 'L');
         call symputx('fmt_source_file', in_file, 'L');

         put "NOTE: [M_FMT] Source Excel file: " in_file;
         put "NOTE: [M_FMT] Temporary Excel file: " tmpfile;

         if not fileexist(in_file) then do;
            put " ";
            put "ER" "ROR:[M_FMT] Cannot find the Excel format file: " in_file;
            %if %upcase(%substr(&sysscp,1,3)) = LIN %then %do;
               put "ER" "ROR:[M_FMT] On Linux batch, specify DIR= or place " infile " in the running program folder.";
               put "ER" "ROR:[M_FMT] Checked SIGMA_SAS_PROGRAM_PATH first, then _SASPROGRAMFILE, then the relative file name.";
            %end;
            %else %do;
               put "ER" "ROR:[M_FMT] Specify DIR= or place the Excel file in the current Windows/DOS working folder.";
            %end;
            call symputx('_err','yes','L');
         end;
      run;

      %if "&_err" = "yes" %then %goto endcheck;

      %if %upcase(%substr(&sysscp,1,3)) = WIN %then %do;
         option noxwait xsync;
      %end;
      &copycmd;

      data _null_;
         length tmpfile source_file $1024;
         tmpfile = strip(symget('tmpfile'));
         source_file = strip(symget('fmt_source_file'));

         if not fileexist(tmpfile) then do;
            put " ";
            put "ER" "ROR:[M_FMT] Copy command did not create the temporary Excel file.";
            put "ER" "ROR:[M_FMT] Source file: " source_file;
            put "ER" "ROR:[M_FMT] Target file: " tmpfile;
            call symputx('_err','yes','L');
         end;
         else do;
            put "NOTE: [M_FMT] Excel format file copied to temporary WORK location.";
            put "NOTE: [M_FMT] Source file: " source_file;
            put "NOTE: [M_FMT] Temporary file: " tmpfile;
         end;
      run;

      %if "&_err" = "yes" %then %goto endcheck;

      *** Set Symbolgen to no for PROC IMPORT ***;
      %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
      options nosymbolgen;
      %end;

      proc import dbms=xlsx datafile="&tmpfile" replace out=FMT_FILE;
         getnames=yes;
         datarow=2;
         sheet="Sheet1";
      run;

      *** Set Symbolgen back for PROC IMPORT ***;
      %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
      options symbolgen;
      %end;

      *** Note 4b: If values in SEEXCL or EEXCL contain values other than Y or blanks, macro will not create the format ***;
      data _null_;
         length curval sexcl eexcl $40;
         set FMT_FILE;
         if upcase(sexcl) not in("Y",'') then do;
            curval = "'" || trim(sexcl) || "'";
            put " ";
            put "ER" "ROR:[M_FMT] The value for SEXCL column " curval +(-1) " is not blank or 'Y'.  "
            "This format: " fmtname "is not created. ";
            call symput('_err','yes');
         end;
         if upcase(eexcl) not in("Y",'') then do;
            curval = "'" || trim(eexcl) || "'";
            put " ";
            put "ER" "ROR:[M_FMT] The value for EEXCL column " curval +(-1) " is not blank or 'Y'. "
            "This format: " fmtname "is not created. ";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;


      *** 4) Check the metadata of the input file for the required columns or variables. ***;
      proc contents data = FMT_FILE
         out=v_fmt_vars noprint;
      run;

      *** Initialize variables ***;
      %let e_FMTNAME=no;
      %let e_START=no;
      %let e_LABEL=no;
      %let e_TYPE=no;
      %let e_SEXCL=no;
      %let e_EEXCL=no;

      data _null_;
        set v_fmt_vars;
         if upcase(strip(name)) = "FMTNAME" then call symputx('e_FMTNAME','yes');
         if upcase(strip(name)) = "START" then call symputx('e_START','yes');
         if upcase(strip(name)) = "LABEL" then call symputx('e_LABEL','yes');
         if upcase(strip(name)) = "TYPE" then call symputx('e_TYPE','yes');
         if upcase(strip(name)) = "SEXCL" then call symputx('e_SEXCL','yes');
         if upcase(strip(name)) = "EEXCL" then call symputx('e_EEXCL','yes');
      run;

      data _null_;
         if "&e_FMTNAME"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (FMTNAME) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
         if "&e_START"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (START) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
         if "&e_LABEL"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (LABEL) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
         if "&e_TYPE"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (TYPE) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
         if "&e_SEXCL"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (SEXCL) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
         if "&e_EEXCL"="no" then do;
            put " ";
            put "ER" "ROR:[M_FMT] Expected column (EEXCL) not present. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** 5) Check for repeats in Column A (i.e, FMTNAME) and Column B  (i.e, START) of the input file. ***;
      proc sort data = fmt_file;
         by fmtname start end;
      run;

      data _null_;
         set fmt_file;
         by fmtname start end;

         l_fmtname=lag(fmtname);
         l_start=lag(start);

         if _n_ > 1 then do;
            if fmtname=l_fmtname and start=l_start then do;
               put " ";
               put "ER" "ROR:[M_FMT] Repeats found for FMTNAME+START columns.  "
               "Format will not be created. " 
               "This pertains to format: FMTNAME=" fmtname "START=" start "LABEL=" label +(-1) ".";
               call symput('_err','yes');
            end;
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** 6) Check for the FMTNAME compliance. It includes Format name must not end in a number and ***;
      *** Length of the format name should not exceed 8 characters including $ sign. ***;
      data _null_;
         set fmt_file;

         fmtname=tranwrd(fmtname,'$','');
         lastchar = substr(fmtname,length(fmtname));
         length fmtname2 $100;
         fmtname2 = "'" || strip(fmtname) || "'.";
         if index("0123456789",compress(lastchar)) > 0 then do;
            put " ";
            put "ER" "ROR:[M_FMT] Please specify SAS Compliant format name. "
            "Format is not created. FMTNAME=" fmtname2;
            call symput('_err','yes');            
         end;
         if length(trim(fmtname)) > 8 then do;
            put " ";
            put "WAR" "NING:[M_FMT] Please specify SAS Compliant format name. "
            "Standard format name is 8 characters or less. FMTNAME=" fmtname2;
         end;
         
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** 7) Verify if the user creates a format with the same name after running M_FMT macro ***;
      %let fmtexist=no;
      data _null_;
         if cexist('work.formats') then 
         call symputx('fmtexist','yes');
      run;

      %if "&fmtexist" = "yes" %then %do;
         proc catalog c = work.formats;
            contents stat out=fmtlist;
         run;

         data userfmt (keep=fmtname);
            set fmtlist;
            length fmtname $32;
            fmtname = strip(upcase(name));
         run;

         proc sort data = userfmt;
            by fmtname;
         run;
 
         data fmt_file;
            set fmt_file;
            fmtname = upcase(fmtname);
         run;

         proc sort data = fmt_file;
            by fmtname;
         run;

         data _null_;
            merge userfmt (in=A)
                  fmt_file (in=B);
            by fmtname;
            if (A) and (B) then do;
               put " ";
               put "ER" "ROR:[M_FMT] Format named: " fmtname "has already been created "
               "prior to running this macro. Thus, the format " fmtname "will not be created by this macro M_FMT.";
               call symput('_err','yes');            
            end; 
         run; 
         %if "&_err" = "yes" %then %goto endcheck;
      %end;

      *** 8) Check whether libname specified in LIB exists ***;
      %if (%sysfunc(libref(&LIB)) ne 0) %then %do;
         data _null_;
            put " ";
            put "ER" "ROR:[M_FMT] Libname specified in LIB (&lib) does not exist. "
            "Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
         run;
         %if "&_err" = "yes" %then %goto endcheck;
      %end;

      *** 11) if variable TYPE in INFILE has any other values except blank, C, N, J or I ***;
      data _null_;
        set fmt_file;

        if upcase(type) not in("C","N","J","I","") then do;
            put " ";
            put "ER" "ROR:[M_FMT] Please enter a valid value in column TYPE instead of " type +(-1) ". "
            "Only C, N, J, I or blank are allowed. Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');            
        end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

      *** *** 12) check whether columns A-C have appropriate values, based on TYPE (i.e. column D). ***;
      *** For example, if TYPE=C, can FMTNAME start with $? Another example: If TYPE=C, can column B be a number ***;
      data _null_;
         set fmt_file;
         /***
         if upcase(strip(type)) = 'C' then do;
            firstc = substr(fmtname,1,1);
            if firstc ne '$' then do;
               put " ";
               put "ER" "ROR:[M_FMT] The character format '" fmtname +(-1) "' does not start with $."
               " Please update format name.";
               call symput('_err','yes');            
            end;
         end;
         **/
         if upcase(strip(type)) = 'N' then do;
            *** Check for numeric ***;
            start = tranwrd(start,"1",'');
            start = tranwrd(start,"2",'');
            start = tranwrd(start,"3",'');
            start = tranwrd(start,"4",'');
            start = tranwrd(start,"5",'');
            start = tranwrd(start,"6",'');
            start = tranwrd(start,"7",'');
            start = tranwrd(start,"8",'');
            start = tranwrd(start,"9",'');
            start = compress(tranwrd(start,"0",''));
            if start ne ' ' then do;
               put " ";
               put "ER" "ROR:[M_FMT] The numeric format '" fmtname +(-1) "' contain character values '" start +(-1) "'."
               " Please update format values.";
               call symput('_err','yes');            
            end;
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;


      *** 13) Check whether FMTNAME contains only letters, numbers and $ And if there are other characters ***;
      data _null_;
         set fmt_file;
         check = compress(upcase(fmtname));
         check = compress(tranwrd(check,'A',''));
         check = compress(tranwrd(check,'B',''));
         check = compress(tranwrd(check,'C',''));
         check = compress(tranwrd(check,'D',''));
         check = compress(tranwrd(check,'E',''));
         check = compress(tranwrd(check,'F',''));
         check = compress(tranwrd(check,'G',''));
         check = compress(tranwrd(check,'H',''));
         check = compress(tranwrd(check,'I',''));
         check = compress(tranwrd(check,'J',''));
         check = compress(tranwrd(check,'K',''));
         check = compress(tranwrd(check,'L',''));
         check = compress(tranwrd(check,'M',''));
         check = compress(tranwrd(check,'N',''));
         check = compress(tranwrd(check,'O',''));
         check = compress(tranwrd(check,'P',''));
         check = compress(tranwrd(check,'Q',''));
         check = compress(tranwrd(check,'R',''));
         check = compress(tranwrd(check,'S',''));
         check = compress(tranwrd(check,'T',''));
         check = compress(tranwrd(check,'U',''));
         check = compress(tranwrd(check,'V',''));
         check = compress(tranwrd(check,'W',''));
         check = compress(tranwrd(check,'X',''));
         check = compress(tranwrd(check,'Y',''));
         check = compress(tranwrd(check,'Z',''));
         check = compress(tranwrd(check,'1',''));
         check = compress(tranwrd(check,'2',''));
         check = compress(tranwrd(check,'3',''));
         check = compress(tranwrd(check,'4',''));
         check = compress(tranwrd(check,'5',''));
         check = compress(tranwrd(check,'6',''));
         check = compress(tranwrd(check,'7',''));
         check = compress(tranwrd(check,'8',''));
         check = compress(tranwrd(check,'9',''));
         check = compress(tranwrd(check,'0',''));
         check = compress(tranwrd(check,'$',''));
         check = compress(tranwrd(check,'.',''));
         if check ne '' then do;
            put " ";
            put "ER" "ROR:[M_FMT] The format name '" fmtname +(-1) "' is invalid containing special character(s) '" check +(-1) "'."
            " Please update format name.";
            call symput('_err','yes');            
         end;
      run;

      %let obscnt=0;
      data _null_;
         set FMT_FILE;
         obscnt = _n_;
         call symputx('obscnt',obscnt);
      run;

      data _null_;
         if &obscnt=0 then do;
            put " ";
            put "ER" "ROR:[M_FMT] No records found in the input file "
            "INFILE='&INFILE'. Macro &SYSMACRONAME will exit now.";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;

   %end;

   /* Copy the Excel to temporary WORK location. Linux batch resolves the source path when DIR is blank. Windows/DOS retains prior copy logic. */
   data _null_;
      length dir infile curpath in_file tmpfile copycmd $1024;
      length sigma_sas_program_path sas_program program_dir base_name lastchar candidate resolved_from $1024;

      dir = strip(symget('dir'));
      infile = strip(symget('infile'));

      /* Initialize path-resolution helper variables for all operating systems.
         This keeps the Linux batch logic unchanged, while preventing Windows
         from writing uninitialized-variable NOTE messages for these variables. */
      sigma_sas_program_path = '';
      sas_program            = '';
      program_dir            = '';
      base_name              = '';
      lastchar               = '';
      candidate              = '';
      resolved_from          = '';

      *** Allow caller to pass either Formats or Formats.xlsx ***;
      if infile = '' then infile = 'Formats.xlsx';
      else if lowcase(scan(infile,-1,'.')) ne 'xlsx' then infile = cats(infile,'.xlsx');
      call symputx('infile', infile, 'L');

      curpath = pathname('work');

      %if %upcase(%substr(&sysscp,1,3)) = LIN %then %do;
         *** Linux batch logic: resolve the Excel source as an absolute path when DIR is blank. ***;
         tmpfile = cats(curpath, '/', scan(infile,-1,'/\\'));
         sigma_sas_program_path = '';
         sas_program            = '';
         program_dir            = '';
         candidate              = '';
         resolved_from          = '';

         if indexc(infile,'/\\') > 0 then do;
            in_file = infile;
            resolved_from = 'INFILE includes a path';
         end;
         else if dir ne '' then do;
            lastchar = substrn(dir,length(dir),1);
            if lastchar in ('/','\\') then in_file = cats(dir, infile);
            else in_file = cats(dir, '/', infile);
            resolved_from = 'DIR';
         end;
         else do;
            /* Linux path priority:
               1) SIGMA_SAS_PROGRAM_PATH for the batch platform.
               2) _SASPROGRAMFILE for SAS Studio.
               Windows/DOS logic is intentionally unchanged in the non-Linux branch. */
            /* First priority on the batch platform: SIGMA_SAS_PROGRAM_PATH.
               This macro variable contains the full path and SAS program file name. */
            if symexist("SIGMA_SAS_PROGRAM_PATH") then
               sigma_sas_program_path = strip(symget("SIGMA_SAS_PROGRAM_PATH"));

            if sigma_sas_program_path ne '' and indexc(sigma_sas_program_path,'/\\') > 0 then do;
               base_name   = scan(sigma_sas_program_path,-1,'/\\');
               program_dir = substr(sigma_sas_program_path,1,length(sigma_sas_program_path)-length(base_name)-1);

               if program_dir ne '' then do;
                  lastchar = substrn(program_dir,length(program_dir),1);
                  if lastchar in ('/','\\') then candidate = cats(program_dir, infile);
                  else candidate = cats(program_dir, '/', infile);
                  in_file = candidate;
                  resolved_from = 'SIGMA_SAS_PROGRAM_PATH';
               end;
            end;

            /* Second priority on Linux: _SASPROGRAMFILE from SAS Studio. */
            if in_file = '' then do;
               if symexist('_SASPROGRAMFILE') then sas_program = strip(symget('_SASPROGRAMFILE'));

               if sas_program ne '' and indexc(sas_program,'/\\') > 0 then do;
                  base_name   = scan(sas_program,-1,'/\\');
                  program_dir = substr(sas_program,1,length(sas_program)-length(base_name)-1);

                  if program_dir ne '' then do;
                     lastchar = substrn(program_dir,length(program_dir),1);
                     if lastchar in ('/','\\') then candidate = cats(program_dir, infile);
                     else candidate = cats(program_dir, '/', infile);
                     in_file = candidate;
                     resolved_from = '_SASPROGRAMFILE (SAS Studio)';
                  end;
               end;
            end;

            if in_file = '' then do;
               in_file = infile;
               resolved_from = 'relative file name fallback';
            end;
         end;
         copycmd = "systask command 'cp " || quote(strip(in_file)) || " " || quote(strip(tmpfile)) || "' WAIT";

         put "NOTE: [M_FMT] Linux OS detected. Windows copy logic is unchanged.";
         put "NOTE: [M_FMT] Resolved Excel source using: " resolved_from;
         put "NOTE: [M_FMT] SIGMA_SAS_PROGRAM_PATH value: " sigma_sas_program_path;
         put "NOTE: [M_FMT] _SASPROGRAMFILE value: " sas_program;
      %end;
      %else %do;
         *** Windows/DOS logic retained from prior macro behavior. ***;
         tmpfile = cats(curpath, '\', scan(infile,-1,'/\'));

         if indexc(infile,'/\') > 0 then in_file = infile;
         else if dir = '' then in_file = infile;
         else do;
            lastchar = substrn(dir,length(dir),1);
            if lastchar in ('/','\') then in_file = cats(dir, infile);
            else in_file = cats(dir, '\', infile);
         end;

         copycmd = "systask command 'copy " || quote(strip(in_file)) || " " || quote(strip(tmpfile)) || "' WAIT";
      %end;

      call symputx('copycmd', copycmd, 'L');
      call symputx('tmpfile', tmpfile, 'L');
      call symputx('fmt_source_file', in_file, 'L');

      put "NOTE: [M_FMT] Source Excel file: " in_file;
      put "NOTE: [M_FMT] Temporary Excel file: " tmpfile;

      if not fileexist(in_file) then do;
         put " ";
         put "ER" "ROR:[M_FMT] Cannot find the Excel format file: " in_file;
         %if %upcase(%substr(&sysscp,1,3)) = LIN %then %do;
            put "ER" "ROR:[M_FMT] On Linux batch, specify DIR= or place " infile " in the running program folder.";
            put "ER" "ROR:[M_FMT] Checked SIGMA_SAS_PROGRAM_PATH first, then _SASPROGRAMFILE, then the relative file name.";
         %end;
         %else %do;
            put "ER" "ROR:[M_FMT] Specify DIR= or place the Excel file in the current Windows/DOS working folder.";
         %end;
         call symputx('_err','yes','L');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   %if %upcase(%substr(&sysscp,1,3)) = WIN %then %do;
      option noxwait xsync;
   %end;
   &copycmd;

   data _null_;
      length tmpfile source_file $1024;
      tmpfile = strip(symget('tmpfile'));
      source_file = strip(symget('fmt_source_file'));

      if not fileexist(tmpfile) then do;
         put " ";
         put "ER" "ROR:[M_FMT] Copy command did not create the temporary Excel file.";
         put "ER" "ROR:[M_FMT] Source file: " source_file;
         put "ER" "ROR:[M_FMT] Target file: " tmpfile;
         call symputx('_err','yes','L');
      end;
      else do;
         put "NOTE: [M_FMT] Excel format file copied to temporary WORK location.";
         put "NOTE: [M_FMT] Source file: " source_file;
         put "NOTE: [M_FMT] Temporary file: " tmpfile;
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Set Symbolgen to no for PROC IMPORT ***;
   %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
   options nosymbolgen;
   %end;

   *** Update SAS DBMS engine from EXCEL to XLSX for TS1M8 compatibility ***;
   *** Create the format (2) ***;
   PROC IMPORT OUT= &LIB..FORMATS DATAFILE= "&TMPFILE" DBMS=xlsx REPLACE; 
        SHEET="SHEET1"; 
        GETNAMES=YES;
   RUN;

   *** Set Symbolgen back for PROC IMPORT ***;
   %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
   options symbolgen;
   %end;

   *** Verify if formats is missing required END column ***;
   proc contents data = &LIB..FORMATS noprint
      out = v_formats;
   run;

   %let endvar=no;
   data _null_;
      set v_formats;
      if upcase(name) = 'END' then 
      call symput('endvar','yes');
   run;

   *** Inform users of the missing END variable ***;
   data _null_;
      if "&endvar" = "no" then do;
         put "WAR" "NING:[M_FMT] The Excel file specfied by INFILE=&INFILE "
         "is missing a key column named 'END'. "
         "This will be imputed to be the same value as the 'START' column.";
      end;
   run;

   *** 3) If the FMTNAME, or START, or LABEL have missing values, the  macro will delete records associated with that format ***;
   data &LIB..FORMATS;
      set &LIB..FORMATS;

      *** Impute the END variable if not specified ***;
      %if "&endvar" = "no" %then %do;
      end = start;
      %end;

      if compress(fmtname) = '' and (start ne '' or end ne '' or label ne '') then do;         
         put " ";
         put "WAR" "NING:[M_FMT] Format from row " _n_ "in INFILE=&INFILE "
         "will not be created because values in column (A) FMTNAME is missing.";
         delete;
      end;
      if compress(start) = '' then do;
         put " ";
         put "WAR" "NING:[M_FMT] Format from row " _n_ "in INFILE=&INFILE "
         "will not be created because values in column (B) START is missing.";
         delete;
      end;
      if compress(label) = '' then do;
         put " ";
         put "WAR" "NING:[M_FMT] Format from row " _n_ "in INFILE=&INFILE "
         "will not be created because values in column (D) LABEL is missing.";
         delete;
      end;
   run;


   *** Remove periods from format name ***;
   data &LIB..FORMATS;
      set &LIB..FORMATS ;
      fmtname = compress(tranwrd(fmtname,'.',''));
   run;

   PROC FORMAT CNTLIN=&LIB..FORMATS;
   RUN;

   *** Coy catalog if not in WORK area ***;
   %if %upcase("&LIB") ne "WORK" %then %do;
      proc catalog cat=work.formats;
        copy out=&LIB..FORMATS;
      run;
   %end;


   %if %upcase("&debug") = "Y" or %upcase("&debug") = "YES" %then %do;
      *** 14)  After macro created formats catalog, macro will check whether all formats were created. ***;
      *** It will compare list of formats in exported excel template  - vs formats catalog ***;
      proc catalog c = work.formats;
         contents stat out=fmtlist;
      run;

      data fmtlist;
         set fmtlist;
         fmtname = name;
      run;

      proc import dbms=xlsx datafile="&tmpfile" replace out=FMT_FILE;
         getnames=yes;
         datarow=2;
         sheet="Sheet1";
      run;

      data fmt_file;
         set fmt_file;
         fmtname = compress(tranwrd(fmtname,'$',''));
         fmtname = upcase(fmtname);
         fmtname = compress(tranwrd(fmtname,'.',''));
      run;

      proc sort data = fmtlist;
         by fmtname;
      run;

      proc sort data = fmt_file;
         by fmtname;
      run;

      data _null_;
         merge fmtlist (in=A)
               fmt_file (in=B);
         by fmtname;

         if (B) and not (A) then do;
            put " ";
            put "WAR" "NING:[M_FMT] The format name '" fmtname +(-1) "' was specified in Excel but was not created. "
            " Please review and re-run for the format to be created.";
         end;
      run;

   %end;


   *** Mark the end of parameter checking ***;
   %endcheck:

%MEND M_FMT;
