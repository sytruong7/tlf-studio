/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
 /*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_TF.SAS
 * DESCRIPTION:       Macro used to produce titles/footnotes for a specific output 
 *                    imports the study TOC workbook containing program names, numbers, titles and footnotes.
 * DATA SETS USED:    - None
 * GLOBAL MACRO VARS: &datextr / &protocol (Coming from SETUP.SAS)
 * INPUT FILES:       TOC workbook TLF_TOC.xlsx (TOCVER=2). TOCVER=1 reads the legacy TOC layout.
 * Parameter: INFILE - Folder of the TOC workbook which has titles/footnotes.
 *               (Default=&docpath, without the workbook name)     
 *            PROG_NAME (REQUIRED) - Program name (program column of the TOC)
 *            OUT_NUMBER (OPTIONAL) - Applied to the TOC (version 2) which specifies a distinct identification number corresponding to the Suffix column. 
 *            VERSION -Version of the macro (default value 1.0).
 *            DEBUG - Default value: N. Debug options invoked.
 *            PRODUCE_STATEMENTS (REQUIRED) -  Y means: produce title/footnote statements.
 *                                                N means: do not produce title/footnote statements.
 *                                                Default value: Y:
 *            TITLE_OPT (REQUIRED) - options for titles. &TITLE_OPT will be used in title statement produced by this macro.
 *                                      Default value: TITLE_OPT=%str(J=C);
 *            TITLE_FONT (REQUIRED) -  options for font of titles. Will be used in title statement produced by this macro.
 *               Default value:TITLE_FONT=%str(fontstyle=ROMAN fontsize=10pt font_weight=bold).
 *               Example of what Title4 will look like:
 *               Title4 &TITLE_OPT "^S={&TITLE_FONT}  title1 "
 *               &TITLE_OPT  "^S={&TITLE_FONT }     title2 "
 *               &TITLE_OPT  "^S={&TITLE_FONT }     title3 ";
 *            FOOT_OPT (REQUIRED) - Options for titles. &FOOT_OPT will be used in footnote statement produced by this macro.
 *               Default value: FOOT_OPT=%str(j=l h=0.7);
 *            FOOT_FONT (REQUIRED) - Options for font of titles. Will be used in footnote statement produced by this macro.
 *               Default value: FOOT_FONT =%str(fontstyle=ROMAN fontweight=light);
 *               Example of what footnote2 will look like:
 *               footnote2    j=&FOOT_OPT "^S={ &FOOT_FONT}  footnote1"
 *                            j=&FOOT_OPT "^S={&FOOT_FONT}   footnote2"
 *                            j=&FOOT_OPT "^S={&FOOT_FONT}   footnote3"
 *            HEADER (OPTIONAL) - Center Header Text.  If left blank, default value is: Draft
 *            CUTOFF (OPTIONAL) - Right Header Date for data cutoff date. The example display is: DATA CUT-OFF: 17SEP2024
 *            TOCVER (OPTIONAL) - The TOC version or type.  Valid values are 2 (TLF_TOC.xlsx, the default) and 1 (legacy TOC layout).  
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*/
%macro M_TF (INFILE=, PROG_NAME=, OUT_NUMBER=, VERSION=1.0, PRODUCE_STATEMENTS=, 
              TITLE_OPT=, TITLE_FONT=, FOOT_OPT=, FOOT_FONT=, 
              HEADER=&DEFAULT_HEADER, CUTOFF=, TOCVER=2, DEBUG=N);

   *** Workbook name of the legacy TOC layout (TOCVER=1), read only as a fallback ***;
   %local _legacytoc;
   %let _legacytoc=candid_TOC.xlsx;

   *** Initialize DEFAULT_HEADER if not defined ***;
   %if %symexist(DEFAULT_HEADER)=0 %then %do;
      %let DEFAULT_HEADER=Draft;
   %end;

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INFILE PROCESSED - &INFILE.";
      PUT "ALERT:I: PROG_NAME PROCESSED - &PROG_NAME.";
      PUT "ALERT:I: OUT_NUMBER PROCESSED - &OUT_NUMBER.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: PRODUCE_STATEMENTS PROCESSED - &PRODUCE_STATEMENTS.";
      PUT "ALERT:I: TITLE_OPT PROCESSED - &TITLE_OPT.";
      PUT "ALERT:I: TITLE_FONT PROCESSED - &TITLE_FONT.";
      PUT "ALERT:I: FOOT_OPT PROCESSED - &FOOT_OPT.";
      PUT "ALERT:I: FOOT_FONT PROCESSED - &FOOT_FONT.";
      PUT "ALERT:I: HEADER PROCESSED - &HEADER.";
      PUT "ALERT:I: CUTOFF PROCESSED - &CUTOFF.";
      PUT "ALERT:I: TOCVER PROCESSED - &TOCVER.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_TF] is currently running macro %m_tf version 1.0.';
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

   *** Verify if the SYMBOLGEN options is set ***;
   data _null_;
      set sashelp.voption;
      where optname = 'SYMBOLGEN';
      call symputx('c_symbolgen',setting);
   run;

   %global G_PROGNAME;
   %let G_PROGNAME=&PROG_NAME;
   %let _err=no;

   /**********************************************************************
   Resolve the current SAS program name.

   Windows/DOS retains the prior logic using the M_GET_PGMNAME macro.

   Linux batch requires environment-aware logic because SYSIN and
   SYSPROCESSNAME can point to the batch platform driver program
   sas_driver.sas rather than the actual submitted program.  In SAS Studio,
   _SASPROGRAMFILE is usually the most reliable source.  On the batch platform
   batch, FILE_PATH, SIGMA_SAS_PROGRAM_PATH, or the first SYSPARM token are
   usually the most reliable sources.
   **********************************************************************/
   %if %index(%upcase(&sysscp),LIN) = 1 %then %do;
      data _null_;
         length source path clean_path program_name program_dir base_name $2048;
         length chosen_source chosen_path chosen_name chosen_dir $2048;

         call missing(source, path, clean_path, program_name, program_dir,
                      base_name, chosen_source, chosen_path, chosen_name, chosen_dir);

         do priority = 1 to 9;
            call missing(source, path, clean_path, program_name, program_dir, base_name);

            select (priority);
               when (1) do;
                  source = '_SASPROGRAMFILE';
                  if symexist('_SASPROGRAMFILE') then path = strip(symget('_SASPROGRAMFILE'));
               end;
               when (2) do;
                  source = 'FILE_PATH';
                  if symexist('FILE_PATH') then path = strip(symget('FILE_PATH'));
               end;
               when (3) do;
                  source = 'SIGMA_SAS_PROGRAM_PATH';
                  if symexist('SIGMA_SAS_PROGRAM_PATH') then path = strip(symget('SIGMA_SAS_PROGRAM_PATH'));
               end;
               when (4) do;
                  source = 'SYSPARM token 1';
                  if symexist('SYSPARM') then path = strip(scan(symget('SYSPARM'),1,' '));
               end;
               when (5) do;
                  source = 'SYSINCLUDEFILEDIR + SYSINCLUDEFILENAME';
                  if symexist('SYSINCLUDEFILEDIR') and symexist('SYSINCLUDEFILENAME') then do;
                     if strip(symget('SYSINCLUDEFILEDIR')) ne '' and strip(symget('SYSINCLUDEFILENAME')) ne '' then
                        path = cats(strip(symget('SYSINCLUDEFILEDIR')), '/', strip(symget('SYSINCLUDEFILENAME')));
                  end;
               end;
               when (6) do;
                  source = 'SYSINCLUDEFILENAME';
                  if symexist('SYSINCLUDEFILENAME') then path = strip(symget('SYSINCLUDEFILENAME'));
               end;
               when (7) do;
                  source = 'FILE_NAME';
                  if symexist('FILE_NAME') then path = strip(symget('FILE_NAME'));
               end;
               when (8) do;
                  source = 'GETOPTION(SYSIN)';
                  path = strip(getoption('SYSIN'));
               end;
               when (9) do;
                  source = 'SYSPROCESSNAME';
                  if symexist('SYSPROCESSNAME') then path = strip(symget('SYSPROCESSNAME'));
                  if upcase(substr(path,1,8)) = 'PROGRAM ' then path = strip(substr(path,9));
               end;
               otherwise;
            end;

            clean_path = strip(path);

            if clean_path ne '' then do;
               program_name = scan(clean_path,-1,'/\');
               if program_name ne clean_path then
                  program_dir = substr(clean_path,1,length(clean_path)-length(program_name)-1);
               else program_dir = '';

               if lowcase(scan(program_name,-1,'.')) = 'sas'
                  and lowcase(program_name) ne 'sas_driver.sas'
                  and index(lowcase(clean_path),'/sigma_association/driver/') = 0
                  and lowcase(clean_path) ne 'object server' then do;

                  if chosen_path = '' then do;
                     chosen_source = source;
                     chosen_path   = clean_path;
                     chosen_name   = program_name;
                     chosen_dir    = program_dir;
                  end;
               end;
            end;
         end;

         if chosen_name ne '' then do;
            if index(lowcase(chosen_name),'.sas') > 0 then
               chosen_name = substr(chosen_name,1,index(lowcase(chosen_name),'.sas')-1);
            call symputx('prog_name',lowcase(chosen_name),'L');
            call symputx('G_PROGNAME',lowcase(chosen_name),'G');
            call symputx('current_prog_path',chosen_path,'L');
            call symputx('current_prog_source',chosen_source,'L');
            if chosen_dir ne '' then call symputx('pgmpath',chosen_dir,'L');

            put 'NOTE: [m_tf] Linux current program source: ' chosen_source;
            put 'NOTE: [m_tf] Linux current program path: ' chosen_path;
            put 'NOTE: [m_tf] Linux current program name: ' chosen_name;
         end;
         else do;
            put 'WAR' 'NING:[m_tf] Could not resolve current Linux program name; using PROG_NAME parameter.';
         end;
      run;
   %end;
   %else %do;
      *** Retain prior Windows/DOS behavior. ***;
      %let prog_name=%lowcase(%m_get_pgmname);
      %let G_PROGNAME=&prog_name;
   %end;

   *** Default INFILE to DOCPATH if it is specified ***;
   %if %symexist(docpath) %then %do;
   data _null_;
      infile = strip("&infile");
      docpath = strip("&docpath");
      if infile = '' and docpath ne '' then do;
         call symputx('infile',docpath);
      end;
   run;
   %end;

   %local tocname _dbgtoc;
   %if &tocver  = 2 %then %do;
      *** Find the current TOC workbook. ***;
      data _null_;
         length tocname $32;
         %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
         separator = '/';
         %end;
         %else %do;
         separator = '\';
         %end;
         tocname = 'TLF_TOC.xlsx';
         if fileexist(cats("&infile",separator,tocname)) then call symputx('tocname',tocname,'L');
         else do;
            put ' ';
            put "ER" "ROR:[m_tf] The external file TLF_TOC.xlsx is required and does not exist. "
                "This Excel file should be at: &infile..";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;
   %else %do;
      *** 1) Macro will check whether &INFILE exists. If not, macro will issue er ror message ***;
      data _null_;
         %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
         if fileexist("&infile/&_legacytoc.") = 0 then do;
         %end;
         %else %do;
         if fileexist("&infile\&_legacytoc.") = 0 then do;
         %end;
            put ' ';
            put "ER" "ROR:[m_tf] The external file &_legacytoc. is required and does not exist. "
                "This Excel file should be at: &infile..";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;

   *** Copy the Excel to temporary location incase it is locked ***;
   data _null_;
      length file copycmd curpath $300;
      curpath = pathname('work');
      file = strip("&infile");

      %if &tocver  = 2 %then %do;
         *** Enhanced to use SYSTASK to prevent current window to display in background ***;
         %if %index(%upcase(&sysscp),LIN) = 1 %then %do;
            *** Update the copy command to work in Linux ***;
            copycmd = "systask command '" || 'cp "' || strip(file) || "/&tocname." || '" "' || strip(curpath) || '/TLF_TOC.xlsx"' || "' WAIT";
            file2 = strip(curpath) || '/TLF_TOC.xlsx';
         %end;
         %else %do;
            copycmd = "systask command '" || 'copy "' || strip(file) || "\&tocname." || '" "' || strip(curpath) || '\TLF_TOC.xlsx"' || "' WAIT";
            file2 = strip(curpath) || '\TLF_TOC.xlsx';
         %end;
         call symputx('copycmd',copycmd);
         call symputx('file2',file2);  
      %end;
      %else %do;
         *** Enhanced to use SYSTASK to prevent current window to display in background ***;
         %if %index(%upcase(&sysscp),LIN) = 1 %then %do;
            copycmd = "systask command '" || 'cp "' || strip(file) || "/&_legacytoc." || '" "' || strip(curpath) || "/&_legacytoc." || '"' || "' WAIT"; 
            file2 = strip(curpath) || "/&_legacytoc.";
         %end;
         %else %do;
            copycmd = "systask command '" || 'copy "' || strip(file) || "\&_legacytoc." || '" "' || strip(curpath) || "\&_legacytoc." || '"' || "' WAIT";
            file2 = strip(curpath) || "\&_legacytoc.";
         %end;
         call symputx('copycmd',copycmd);
         call symputx('file2',file2);  
      %end; 
   run;

   %if %index(%upcase(&sysscp),WIN) = 1 %then %do;
   option xsync;
   %end;
   &copycmd;

   *** Set Symbolgen to no for PROC IMPORT ***;
   %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
   options nosymbolgen;
   %end;

   *** Supress extra NOTE messages ***;
   options nonotes;
   options validvarname=v7;

   %if &tocver  = 2 %then %do;
      proc import dbms=xlsx datafile="&file2" replace out=tf_titft;
         getnames=yes;
         range="Outputs$A2:0";
      run; 

      *** Hold onto Tables (or TFL) only and standardize variables ***;
      data tf_titft;
         set tf_titft;
         program_name=strip(tranwrd(lowcase(program_name),'.sas',''));
         rename program_name = program;
         rename output_name = name; 
         rename output_number = number; 
      run;
   %end;
   %else %do;
      proc import dbms=xlsx datafile="&file2" replace out=tf_titft;
         getnames=yes;
         datarow=2;
         sheet="TFLs"; 
      run; 
   %end;

   options notes;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify if an excessive number of footnotes have been specified. ***;
   data _null_;
      set tf_titft;
      where (lowcase(program)=lowcase("&prog_name"));
      if compress(footnote9) ne '' or compress(footnote10) ne '' then do;
         put "WAR" "NING: [m_tf] includes extra definitions for footnotes 9 and 10 in the TOC, but these will not be included in the final output.";
      end;
   run;


   *** Set Symbolgen back for PROC IMPORT ***;
   %if "&c_symbolgen" = "SYMBOLGEN" %then %do;
   options symbolgen;
   %end;

   *** Verify if optional OUT_NUMBER is specified and exist ***;
   %if "&out_number" ne "" %then %do;
      %let numexist=no;
      data _null_;
         set tf_titft;

         %if &TOCVER=1 %then %do;
         if number="&out_number" then 
         call symputx('numexist','yes');
         %end;
         %if &TOCVER=2 %then %do;
         if suffix=&out_number then 
         call symputx('numexist','yes');
         %end;
      run;

      data _null_;
         if "&numexist" = "no" then do;
            put "ER" "ROR:[m_tf] The OUT_NUMBER specified: &out_number does not exist. ";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
      
   %end;
      

   *** 2) check for duplicates in column E (name), G (Program name) and F (number), for *all* rows, not just for specific output ***;
   data tf_titft;
      set tf_titft;
      *** Remove emptry rows ***;
      if /*name = '' or */ program = '' then delete;
   run;

   proc sort data = tf_titft;
      by name program number title1;
   run;

   %let isdup=no;
   data _null_;
      set tf_titft;
      by name program number title1;

      lagname = lag(name);
      lagprog = lag(program);
      lagnum = lag(number);

      %if &TOCVER=2 %then %do;
      lagsuffix=lag(suffix);
      %end; 

      if _n_ > 1 then do;
        if (lagname = name) and (lowcase(program)=lowcase("&prog_name")) 
        %if &TOCVER=1 %then %do;
           and (lagnum=number)
        %end;
        %if &TOCVER=2 %then %do;
           and (lagsuffix=suffix)
        %end;
        then do;
           put ' ';
           put "WAR" "NING:[m_tf] There are duplicate values for the name: '" name +(-1) "'. "
               "This value is specified in column 'E' within the TOC workbook.";
        end;
        if (lagprog = program) and (lowcase(program)=lowcase("&prog_name")) 
        %if &TOCVER=2 %then %do;
           and (lagsuffix=suffix)
        %end;
        then do;
           put ' ';
           put "WAR" "NING:[m_tf] There are duplicate values for the program: '" program +(-1) "'. "
               "This value is specified in column 'G' within the TOC workbook.";
        end;
        if (lagnum = number) and (lowcase(program)=lowcase("&prog_name")) 
        %if &TOCVER=2 %then %do;
           and (lagsuffix=suffix)
        %end;
        then do;
           put ' ';
           put "WAR" "NING:[m_tf] There are duplicate values for the number: '" number +(-1) "'. "
               "This value is specified in column 'F' within the TOC workbook.";
        end;

        *** Identify if both the 'name' and 'number' are duplicate ***;
        if (lagname = name) and (lagnum = number) 
        %if &TOCVER=2 %then %do;
           and (lagsuffix=suffix)
        %end;
        then call symputx('isdup','yes');
      end;
   run;

   *** In the event of duplicate, get the first instance ***;
   %if "&isdup" = "yes" %then %do;
      *** retain original order number ***;
      data tf_titft;
         set tf_titft;
         order = _n_;
      run;

      proc sort data =tf_titft;
         by program order number ;
      run;

      *** Remove duplicates and hold onto the first instance ***;
      data tf_titft;
         set tf_titft;
         by program order number ;
         lagprog = lag(program);
         lagnum = lag(number);

         %if &TOCVER=2 %then %do;
         lagsuffix=lag(suffix);
         %end; 

         if (lagprog = program) and (lagnum = number) and (lowcase(program)=lowcase("&prog_name")) 
         %if &TOCVER=2 %then %do;
          and (lagsuffix=suffix)
         %end;
         then do;
            put ' ';
            put "WAR" "NING:[m_tf] The duplicate program: '" program +(-1) "' with number: '" number +(-1) 
                "' and name: '" name +(-1) "' will be deleted.  The first instance defined in the TOC workbook will be used.";
            put ' ';
            delete;
         end;
         drop lagnum lagprog;
         %if &TOCVER=2 %then %do;
         drop lagsuffix;
         %end; 

      run;
      
   %end;

   %if "&_err" = "yes" %then %goto endcheck;


   *** Verify invalid parameters ***;
   data _null_;
      *** Set default value ***;
      if compress("&TITLE_FONT") = "" then 
      call symputx('TITLE_FONT','fontstyle=ROMAN fontsize=10pt font_weight=bold');

      debug=upcase(strip("&debug"));
      if compress(debug) = '' then do;
         debug='N';
         call symputx('debug','N');
      end;
      if debug not in("N","Y") then do;
         put ' ';
         put "ER" "ROR:[m_tf] An invalid character has specified to the parameter DEBUG=&DEBUG.. "
             'Only "Y" or "N" are permitted. Please specify proper DEBUG.';
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Apply debugging er ror checking if specified ***;
   %if %upcase("&debug") = "Y" or %upcase("&debug") = "YES" %then %do;
      *** Verify invalid parameters ***;
      %let _err=no;
      data _null_;
         infile=strip("&infile");
         %if &tocver = 2 %then %let _dbgtoc=TLF_TOC.xlsx;
         %else %let _dbgtoc=&_legacytoc.;
         %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
         if infile = '' then file=strip("&docpath./&_dbgtoc.");
         %end;
         %else %do;
         if infile = '' then file=strip("&docpath.\&_dbgtoc.");
         %end;

         *** 1) Macro will check whether &INFILE exists ***;
         %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
         if fileexist("&infile./&_dbgtoc.") = 0 then do;
         %end;
         %else %do;
         if fileexist("&infile.\&_dbgtoc.") = 0 then do;
         %end;
            put ' ';
            put "ER" "ROR:[m_tf] The external file "
            "'&infile./&_dbgtoc.' "
            "is required and does not exist.";
            call symput('_err','yes');
         end;

         debug=upcase(strip("&debug"));
         if compress(debug) = '' then do;
            debug='N';
            call symputx('debug','N');
         end;
         if debug not in("N","Y") then do;
            put ' ';
            put "ER" "ROR:[m_tf] An invalid character has specified to the parameter DEBUG=&DEBUG.. "
                'Only "Y" or "N" are permitted. Please specify proper DEBUG.';
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;

   /* Current program name was resolved earlier. Linux uses SAS Studio and batch platform sources. Windows retains M_GET_PGMNAME logic. */

   *** 3) Verify match current SAS program name or user specified program name "G_PROGNAME=& G_PROGNAME=" with the program column of the TOC workbook ***;
   %let progexist=no;
   data test;
      length program prog_name $80;
      set tf_titft;

      *** Add extension if missing ***;
      if index(lowcase(program),'.sas') = 0 then do;
         program = trim(program) || ".sas";
         format program;
      end;

      *** Use the resolved current program name. ***;
      prog_name=strip(lowcase("&prog_name"));
      if index(prog_name,'.sas') = 0 then prog_name = trim(prog_name) || ".sas";
      if upcase(program) = upcase(prog_name) then do;
         call symput('progexist','yes');
      end;
   run;

   data _null_;
     if "&progexist" = "no" then do;
        put ' ';
        put "ER" "ROR:[m_tf] Program name '&prog_name' does not match "
        "with the program column of the TOC workbook. Please provide a correct program name.";
        call symput('_err','yes');
     end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;


   *** 4) Verify If &PRODUCE_STATEMENTS is not Y/Yes or  N/No ***;
   data _null_;
     produce = upcase(strip("&PRODUCE_STATEMENTS"));
     if produce = '' then do;
        produce='Y';
        call symputx('PRODUCE_STATEMENTS','Y');
     end;
     if produce not in("Y","YES","N","NO") then do;
        put ' ';
        put "ER" "ROR:[m_tf] invalid character has specified to the parameter "
        "PRODUCE_STATEMENTS='&PRODUCE_STATEMENTS'. Only 'Y' or 'N' is permitted. "
        "Please specify proper PRODUCE_STATEMENTS.";
        call symput('_err','yes');
     end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;
 
   *** 5) Verify instances where ampersand (&) is directly followed by other chars ***;
   data v_amper;
      length Footnote1Ref Footnote2Ref Footnote3Ref Footnote4Ref Footnote5Ref Footnote6Ref Footnote7Ref Footnote8Ref SourceDataRef
      Title1Ref Title2Ref Title3Ref Title4Ref Title5Ref Title6Ref Title7Ref Title8Ref templateoutputitemid $255;
      
      *** Initialize variables ***;
      Footnote1Ref=" ";
      Footnote2Ref=" ";
      Footnote3Ref=" ";
      Footnote4Ref=" ";
      Footnote5Ref=" ";
      Footnote6Ref=" ";
      Footnote7Ref=" ";
      Footnote8Ref=" ";
      SourceDataRef=" ";
      Title1Ref=" ";
      Title2Ref=" ";
      Title3Ref=" ";
      Title4Ref=" ";
      Title5Ref=" ";
      Title6Ref=" ";
      Title7Ref=" ";
      Title8Ref=" ";
      templateoutputitemid=" ";

      set tf_titft;

      *** Update footnote checking to detect long footnotes to handle potential truncation. ***;
      length badvalue $260;

      if index(Class,'&') > 0 and index(Class,'& ') = 0 then do; badvalue=strip(Class); output; end;
      if index(Footnote1,'&') > 0 and index(Footnote1,'& ') = 0 then do; badvalue=strip(Footnote1); output; end;
      if index(Footnote2,'&') > 0 and index(Footnote2,'& ') = 0 then do; badvalue=strip(Footnote2); output; end;
      if index(Footnote3,'&') > 0 and index(Footnote3,'& ') = 0 then do; badvalue=strip(Footnote3); output; end;
      if index(Footnote4,'&') > 0 and index(Footnote4,'& ') = 0 then do; badvalue=strip(Footnote4); output; end;
      if index(Footnote5,'&') > 0 and index(Footnote5,'& ') = 0 then do; badvalue=strip(Footnote5); output; end;
      if index(Footnote6,'&') > 0 and index(Footnote6,'& ') = 0 then do; badvalue=strip(Footnote6); output; end;
      if index(Footnote7,'&') > 0 and index(Footnote7,'& ') = 0 then do; badvalue=strip(Footnote7); output; end;
      if index(Footnote8,'&') > 0 and index(Footnote8,'& ') = 0 then do; badvalue=strip(Footnote8); output; end;

      if index(Name,'&') > 0 and index(Name,'& ') = 0 then do; badvalue=strip(Name); output; end;
      if index(Number,'&') > 0 and index(Number,'& ') = 0 then do; badvalue=strip(Number); output; end;
      if index(Program,'&') > 0 and index(Program,'& ') = 0 then do; badvalue=strip(Program); output; end;
      if index(TemplateOutputItemId,'&') > 0 and index(TemplateOutputItemId,'& ') = 0 then do; badvalue=strip(TemplateOutputItemId); output; end;
      if index(Title1,'&') > 0 and index(Title1,'& ') = 0 then do; badvalue=strip(Title1); output; end;
      if index(Title2,'&') > 0 and index(Title2,'& ') = 0 then do; badvalue=strip(Title2); output; end;
      if index(Title3,'&') > 0 and index(Title3,'& ') = 0 then do; badvalue=strip(Title3); output; end;
      if index(Title4,'&') > 0 and index(Title4,'& ') = 0 then do; badvalue=strip(Title4); output; end;
      if index(Title5,'&') > 0 and index(Title5,'& ') = 0 then do; badvalue=strip(Title5); output; end;
      if index(Title6,'&') > 0 and index(Title6,'& ') = 0 then do; badvalue=strip(Title6); output; end;
      if index(Title7,'&') > 0 and index(Title7,'& ') = 0 then do; badvalue=strip(Title7); output; end;
      if index(Title8,'&') > 0 and index(Title8,'& ') = 0 then do; badvalue=strip(Title8); output; end;
      if index(Type,'&') > 0 and index(Type,'& ') = 0 then do; badvalue=strip(Type); output; end;

      %if &tocver  ne 2 %then %do;
         *** Skip checking for extra variables such as ending in 'Created', Initial_Instructions , SourceData , Hash and Status ***;
         if index(Footnote1Ref,'&') > 0 and index(Footnote1Ref,'& ') = 0 then do; badvalue=strip(Footnote1Ref); output; end;
         if index(Footnote2Ref,'&') > 0 and index(Footnote2Ref,'& ') = 0 then do; badvalue=strip(Footnote2Ref); output; end;
         if index(Footnote3Ref,'&') > 0 and index(Footnote3Ref,'& ') = 0 then do; badvalue=strip(Footnote3Ref); output; end;
         if index(Footnote4Ref,'&') > 0 and index(Footnote4Ref,'& ') = 0 then do; badvalue=strip(Footnote4Ref); output; end;
         if index(Footnote5Ref,'&') > 0 and index(Footnote5Ref,'& ') = 0 then do; badvalue=strip(Footnote5Ref); output; end;
         if index(Footnote6Ref,'&') > 0 and index(Footnote6Ref,'& ') = 0 then do; badvalue=strip(Footnote6Ref); output; end;
         if index(Footnote7Ref,'&') > 0 and index(Footnote7Ref,'& ') = 0 then do; badvalue=strip(Footnote7Ref); output; end;
         if index(Footnote8Ref,'&') > 0 and index(Footnote8Ref,'& ') = 0 then do; badvalue=strip(Footnote8Ref); output; end;
         if index(SourceDataRef,'&') > 0 and index(SourceDataRef,'& ') = 0 then do; badvalue=strip(SourceDataRef); output; end;
         if index(Title1Ref,'&') > 0 and index(Title1Ref,'& ') = 0 then do; badvalue=strip(Title1Ref); output; end;
         if index(Title2Ref,'&') > 0 and index(Title2Ref,'& ') = 0 then do; badvalue=strip(Title2Ref); output; end;
         if index(Title3Ref,'&') > 0 and index(Title3Ref,'& ') = 0 then do; badvalue=strip(Title3Ref); output; end;
         if index(Title4Ref,'&') > 0 and index(Title4Ref,'& ') = 0 then do; badvalue=strip(Title4Ref); output; end;
         if index(Title5Ref,'&') > 0 and index(Title5Ref,'& ') = 0 then do; badvalue=strip(Title5Ref); output; end;
         if index(Title6Ref,'&') > 0 and index(Title6Ref,'& ') = 0 then do; badvalue=strip(Title6Ref); output; end;
         if index(Title7Ref,'&') > 0 and index(Title7Ref,'& ') = 0 then do; badvalue=strip(Title7Ref); output; end;
         if index(Title8Ref,'&') > 0 and index(Title8Ref,'& ') = 0 then do; badvalue=strip(Title8Ref); output; end;
      %end;
   run;

   *** Distinguish between TOC versions ***;
   %if &tocver  = 2 %then %let toctype=&tocname.;
   %else %let toctype=&_legacytoc.; 

   data _null_;
      set v_amper;

      *** Capture macro variable inside value and check if it exists ***;
      length macvar $50;
      if prxmatch('/&[A-Za-z_][A-Za-z0-9_]*/', badvalue) then
      macvar = prxchange('s/.*?(&[A-Za-z_][A-Za-z0-9_]*).*/$1/', 1, badvalue);

      if symexist(substr(macvar,2))=0 then do;
         put ' '; 
         put "WAR" "NING:[m_tf] In the excel file: "
         "(&infile.\&toctype.), an ampersand "
         "is placed in front of the following character string(s): "
         badvalue +(-1) ". " 
         "Please declare it as a global macro variable before calling the macro, or replace & in the Excel text with ^{unicode 0026}.";
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Create macro variables for TITLE1, NUMBER and TYPE based on TOC ***;
   data tf;
      set tf_titft;

      *** Remove file extension if specified ***;
      if index(lowcase(program),'.sas') > 0 then do;
         program = substr(program,1,index(lowcase(program),'.sas')-1);
         format program;
      end;

      *** Enhance subsetting by separating OR conditions within parentheses from AND conditions ***;
      if (lowcase(program)=lowcase("&prog_name") or lowcase(program)=lowcase("&prog_name..sas") or 
         (trim(lowcase(program)) || ".sas"=lowcase("&prog_name")) )

         %if "&out_number" ne "" and &TOCVER=1 %then %do;
         and number = "&out_number" 
         %end;
          
         %if "&out_number" ne "" and &TOCVER=2 %then %do;
         and suffix = &out_number 
         %end;

      then do;
         call symputx("title1",title1);
         call symputx("title2",title2);
         call symputx("title3",title3);
         call symputx("title4",title4);
         call symputx("title5",title5);
         call symputx("title6",title6);
         call symputx("title7",title7);
         call symputx("title8",title8);
         call symputx("number",number);
         call symputx("type",type);

         output;

         *** Verify if all titles are defined ***;
         if compress(title1) ne '' and 
            compress(title2) ne '' and 
            compress(title3) ne '' and 
            compress(title4) ne '' and 
            compress(title5) ne '' and 
            compress(title6) ne '' and 
            compress(title7) ne '' and 
            compress(title8) ne '' then do;
            put ' ';
            put 'WAR' 'NING: [jf_tf] has defined all title1-title8 in TOC Excel.  The title8 will be excluded due to maximum title counts.';
            put ' ';
         end;

      end;
   run;

   *** Transpose all the footnotes into one variable for data step processing ***;
   proc transpose data=tf out=tf_foot;
      var footnote1-footnote8;
   run;

   *** Only process those with footnote text defined ***;
   data tf_foot;
      set tf_foot;
      if ^missing(col1);
   run;

   *** Define separate macro variable FOOTNOTEn for each one defined in TOC ***;
   %let tfoot=0;
   %let lfoot=1;
   data _null_;
      set tf_foot end=eof;
      call symputx(catt("footnote",_n_),col1);
      if eof then do;
         call symputx("tfoot",_n_);
         lastfoot = _n_ + 1;
         call symputx("lfoot",lastfoot);
      end;
   run;


   %global outputnm;

   *** Define the TLF number based upon 'Number' column and 'Type' in TOC ***;
   data _null_;
      length number digit number2 type1 $50;
      type1=symget('type');      
      number = compress(tranwrd(symget('number'),'.','-'));
      *** Enhance to add leading ZEROs only when single digit when converting decimal to underscore ***;
      if index(number,'-') = 0 then number2 = '-' ||  strip(number);
      else do;
         do while(index(number,'-'));           
            digit = substr(number,1,index(number,'-')-1);
            if compress(number2) = "" then do;
               number2 = digit;
            end;
            else do;
               if length(digit)=1 then digit = "0" || strip(digit);
               number2 = compress(number2 || "-" || digit);
            end;
            number = substr(number,index(number,'-')+1);
         end;
      end;
      if length(number)=1 then number = "0" || strip(number);

      *** Handle single digit number from TOC for output ***;
      if countw(number2,'-') = 1 then do;
         if index(number,'-') = 0 and index(number2,'-') = 0 then number=strip(number2) || '-' || strip(number);
         if index(lowcase(type1),"table") then number2 = compress("t-" || number);
         if index(lowcase(type1),"figure") then number2 = compress("f-" || number);
         if index(lowcase(type1),"listing") then number2 = compress("l-" || number);
      end;
      else do;
         if index(lowcase(type1),"table") then number2 = compress("t-" || number2 || "-" || number);
         if index(lowcase(type1),"figure") then number2 = compress("f-" || number2 || "-" || number);
         if index(lowcase(type1),"listing") then number2 = compress("l-" || number2 || "-" || number);
      end;
      call symputx("outputnm",number2);
   run;

   *** Only define Output Number if the TLF number contains a value ***;
   %if &number eq %then %do;
      %let outputnm=&prog_name.;
   %end;

   %global valoutnm;

   *** Define standard validation program name based upon 'Number' column and 'Type' in TOC ***;
   data _null_;
      length number digit number2 type1 $50;
      type1=symget('type');      
      number = compress(tranwrd(symget('number'),'.','_'));
      *** Enhance to add leading ZEROs only when single digit when converting decimal to underscore ***;
      if index(number,'_') = 0 then number2 = '_' ||  strip(number);
      else do;
         do while(index(number,'_'));           
            digit = substr(number,1,index(number,'_')-1);
            if compress(number2) = "" then do;
               number2 = digit;
            end;
            else do;
               if length(digit)=1 then digit = "0" || strip(digit);
               number2 = compress(number2 || "_" || digit);
            end;
            number = substr(number,index(number,'_')+1);
         end;
      end;
      if length(number)=1 then number = "0" || strip(number);

      *** Handle single digit number from TOC for output ***;
      if countw(number2,'_') = 1 then do;
         if index(number,'_') = 0 and index(number2,'_') = 0 then number=strip(number2) || '_' || strip(number);
         if index(lowcase(type1),"table") then number2 = compress("t_" || number);
         if index(lowcase(type1),"figure") then number2 = compress("f_" || number);
         if index(lowcase(type1),"listing") then number2 = compress("l_" || number);
      end;
      else do;
         if index(lowcase(type1),"table") then number2 = compress("t_" || number2 || "_" || number);
         if index(lowcase(type1),"figure") then number2 = compress("f_" || number2 || "_" || number);
         if index(lowcase(type1),"listing") then number2 = compress("l_" || number2 || "_" || number);
        end;
      call symputx("valoutnm",number2);
   run;

   %put NOTE: The number has been update from decimal to underscore: &valoutnm..;

   %if &number eq %then %do;
      %let valoutnm=&prog_name.;
   %end;
   libname curlib '.';

   *** Identify the deliverable ***;
   data _null_;
      curpath = pathname('curlib');

      *** Enhance the current path to serve as the program path. ***;
      %if %symexist(pgmpath)=0 %then %do;
      call symputx('pgmpath',curpath);
      %end;

      slashpos = length(curpath);
      slashcnt = 0;
      do i = length(curpath) to 1 by -1;
         curchar = substr(curpath,i,1);
         if curchar in('\','/') then do;
            slashcnt = slashcnt + 1;
            slashpos = i;
            if slashcnt = 2 then i = 1;
         end;
      end;

      *** Identify the deliverable as the folder above the program folder ***;
      task = substr(curpath,slashpos+1);
      %if %substr(%upcase(&sysscp),1,3) = LIN %then %do;
      task2 = substr(task,1,index(task,'/')-1);
      %end;
      %else %do;
      task2 = substr(task,1,index(task,'\')-1);
      %end;
      call symputx('deliverable',task2);
   run;

   *** Identify the data base cut off date ***;
   data rawdata;
      set sashelp.vtable;
      where libname = "RAW";
   run;

   proc sort data = rawdata;
      by modate;
   run;

   data _null_;
      set rawdata;
      by modate;
      datadate = datepart(modate);
      format datadate date9.;
      call symputx('datadate',put(datadate,date9.));
   run;
  
   *** Set default date cutoff if set as global variable ***;
   %if %SYMEXIST(datecutoff) %then %do;
      data _null_;
         cutoff=symget('datecutoff');
         call symputx('cutoff',cutoff);
      run;
   %end; 
 
   *** Hold onto headers for in-text table uses ***;
   data inheaders;
      length header1 header2 $200;
    
      *** Enhanced spacing for justification for header1 ***;
      header1 = 'j=l "^S={' || "&TITLE_FONT" || '}Study Report"'  
      %if "&HEADER" ne "" %then %do;
                || ' j=c "' || "&HEADER." || '"' 
      %end;
                || ' j=r "Page ^{pageof}"' ;

      *** Apply the new standard macro variable PROTDISP if it is defined in SETUP.SAS. ***;
      %if %symexist(PROTDISP) %then %do;
         %if %length(&cutoff.) %then %do; 
         header2='j=l "^S={' || "&TITLE_FONT" || '}Protocol ' || strip("&protdisp.") || '"' || ' j=r "DATA CUT-OFF: ' || strip("&cutoff") || '"' ;
         %end;
         %else %do;
         header2="^S={&TITLE_FONT}Protocol &protdisp.";
         %end;
      %end;
      %else %do;
         %if %length(&cutoff.) %then %do; 
         header2='j=l "^S={' || "&TITLE_FONT" || '}Protocol ' || strip("&protocol.") || '"' || ' j=r "DATA CUT-OFF: ' || strip("&cutoff") || '"' ;
         %end;
         %else %do;
         header2="^S={&TITLE_FONT}Protocol &protocol.";
         %end;
      %end;
   run;

   *** Hold onto titles for in-text table uses ***;
   data intitles;
      *** Increase In-Text title length to accommodate font attributes ***;
      length title $250;

      title = "^S={&TITLE_FONT}&type. &number.  &title1";
      output;

      %if "&title2" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title2";
      output;
      %end;
      %if "&title3" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title3";
      output;
      %end;
      %if "&title4" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title4";
      output;
      %end;
      %if "&title5" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title5";
      output;
      %end;
      %if "&title6" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title6";
      output;
      %end;
      %if "&title7" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title8";
      output;
      %end;
      %if "&title8" ne "" %then %do;
      title ="^S={&TITLE_FONT}&title9";
      output;
      %end;
   run;         

   *** Only produce the titles and footnote if option is specified as yes ***;
   %if %upcase("&produce_statements") = "Y" or %upcase("&produce_statements") = "YES" %then %do;
      *** Allow for long quoted titles and footnotes ***;
      option noquotelenmax; 

      *** Define actual SAS titles based on derived TOC information ***;
      title1 &TITLE_OPT j=l "^S={&TITLE_FONT}Study Report" 

      %if "&HEADER" ne "" %then %do;
                           j=c "&HEADER."
      %end;
                           j=r "Page ^{pageof}";

      *** Apply the new standard macro variable PROTDISP if it is defined in SETUP.SAS. ***;
      %if %symexist(PROTDISP) %then %do;
         %if %length(&cutoff.) %then %do;
         title2 &TITLE_OPT j=l "^S={&TITLE_FONT}Protocol &protdisp." j=r "DATA CUT-OFF: &cutoff.";
         %end;
         %else %do;
         title2 &TITLE_OPT j=l "^S={&TITLE_FONT}Protocol &protdisp.";
         %end;
      %end;
      %else %do;
         %if %length(&cutoff.) %then %do;
         title2 &TITLE_OPT j=l "^S={&TITLE_FONT}Protocol &protocol." j=r "DATA CUT-OFF: &cutoff.";
         %end;
         %else %do;
         title2 &TITLE_OPT j=l "^S={&TITLE_FONT}Protocol &protocol.";
         %end;
      %end;

      *Update to print table number as a seperate title in title3;
      %if %length(&title1.) %then %do; title3 &TITLE_OPT "^S={&TITLE_FONT}&type. &number.^n  &title1";%end;
      %else %do; title3 &TITLE_OPT "^S={&TITLE_FONT}&type. &number.";%end;


      %if "&title2" ne "" %then %do;
      title4 &TITLE_OPT j=c "^S={&TITLE_FONT}&title2";
      %end;

      %if "&title3" ne "" %then %do;
      title5 &TITLE_OPT j=c "^S={&TITLE_FONT}&title3";
      %end;

      %if "&title4" ne "" %then %do;
      title6 &TITLE_OPT j=c "^S={&TITLE_FONT}&title4";
      %end;

      %if "&title5" ne "" %then %do;
      title7 &TITLE_OPT j=c "^S={&TITLE_FONT}&title5";
      %end;

      %if "&title6" ne "" %then %do;
      title8 &TITLE_OPT j=c "^S={&TITLE_FONT}&title6";
      %end;

      %if "&title7" ne "" %then %do;
      title9 &TITLE_OPT j=c "^S={&TITLE_FONT}&title7";
      %end;

      %if "&title8" ne "" %then %do;
      title10 &TITLE_OPT j=c "^S={&TITLE_FONT}&title8";
      %end;

      *** Define actual SAS footnotes based upon macro variable derived from TOC ***;
      %do i= 1 %to &tfoot.;         
         footnote&i.   &FOOT_OPT j=l "^S={&FOOT_FONT}&&footnote&i.";
      %end;

      %let sysin  = %sysfunc(getoption(sysin));

      *** Add extension if it does not exist ***;
      data _null_;
         curprog = strip("&prog_name");
         if index(lowcase(curprog),'.sas') = 0 then call symputx('tf_prog_name',strip(curprog) || ".sas");
         else call symputx('tf_prog_name',curprog);
      run;

      *** Create data extract if specified ***;
      %if %symexist(datextr) and %symexist(datatyp) %then %do;
            %let data_extract=%str(&datatyp.: &datextr); 
      %end;
      %else %if %symexist(datextr) %then %do;
         %let data_extract=DATA EXTRACT: &datextr ;
      %end;
      %else %do;
         %let data_extract=;
      %end;

      *** Build program path for the final footer using the operating-system path separator. ***;
      data _null_;
         length pgmpath prog_name footer_progname $800;

         pgmpath = strip(symget('pgmpath'));
         prog_name  = strip(symget('tf_prog_name'));

         if pgmpath = '' then footer_progname = strip(prog_name);
         else do;
            %if %index(%upcase(&sysscp),LIN) = 1 %then %do;
               *** Retain Linux behavior using forward slash. ***;
               pgmpath = tranwrd(pgmpath, '\', '/');
               if substr(pgmpath,length(pgmpath),1) = '/' then
                  footer_progname = cats(pgmpath, prog_name);
               else footer_progname = cats(pgmpath, '/', prog_name);
            %end;
            %else %do;
               *** Use Windows back slash for Windows/DOS output. ***;
               pgmpath = tranwrd(pgmpath, '/', '\');
               if substr(pgmpath,length(pgmpath),1) = '\' then
                  footer_progname = cats(pgmpath, prog_name);
               else footer_progname = cats(pgmpath, '\', prog_name);
            %end;
         end;

         call symputx('footer_progname', footer_progname);
      run;

      *** Define the final footnote according to Step 7 in specification ***;
      footnote&lfoot. j=l &FOOT_OPT "^S={&FOOT_FONT}PROGRAM NAME: &footer_progname.   " 
      "&data_extract  DATE: &sysdate9:&systime";
      *** footnote10 j=l &FOOT_OPT "^S={&FOOT_FONT} &sysin " ;

      *** Hold onto footers for in-text table uses ***;
      data infoots;
         length foot progfoot $800;
         progfoot = "^S={&FOOT_FONT}PROGRAM NAME: &footer_progname.   " ||
                    "&data_extract  DATE: &sysdate9:&systime";
         foot = " ";
         %do i= 1 %to &tfoot.;         
            foot= "&&footnote&i.";
            output;
         %end;
      run;

      *** Verify if the standard macro variable is defined ***;
      data _null_;
         %if %symexist(datextr)=0 %then %do;
         put ' '; 
         put "WAR" "NING:[m_tf] was not able to resolve the macro variable DATEXTR. "
             "This is a standard variable that defines the date of data extract for the input data. ";
         put ' ';
         %end;
      run;

   %end;

   *** Purpose Step 3: Macro finds row containing  SAS program name from Step 1 - and produces global macro variable & G_OUTPUT. ***;
   %global G_OUTPUT ;
   data _null_;
      length g_output $300;
      G_OUTPUT=tranwrd(strip(lowcase("&PROG_NAME")),".sas",'.rtf');
      if index(g_output,'.') = 0 then g_output=trim(g_output) || ".rtf";      
      call symputx('g_output',g_output);
   run;
  
   *** Define the last title number for users to create additional optional titles ***;
   %global lasttitlenum;
   data _null_;
     set tf(keep=title2-title8);
     call symput("lasttitlenum",strip(put(8-cmiss(of title2-title8)+2,best.)));
   run;
   %put NOTE: LastTitleNum=&lasttitlenum.;   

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
         prevdat = " " || " TF TF_TITFT TF_FOOT INHEADERS INTITLES INFOOTS " || strip(symget('_work_datasets')) || " " ;
         if index(upcase(prevdat)," " || strip(upcase(memname)) || " ")=0 then do;
            if index(upcase(memname),'AVAL_COUNT') ne 1 then do;
               datcnt = datcnt +1;
               curvar = compress('dat' || put(datcnt,best.));
               call symputx(curvar,memname);
               call symputx('datcnt',datcnt);
            end;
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

%MEND M_TF;
