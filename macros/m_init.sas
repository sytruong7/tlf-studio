/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
 *************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_INIT.SAS
 * DESCRIPTION:       A SAS Macro that initiates a SAS session for a designated study folder 
 *                    and submitting autoexec.sas on Windows Linux skips autoexec.sas
 * DATA SETS USED:    - None
 * GLOBAL MACRO VARS: - SHOW_LOG_LINE_NUM - Display Line numbers in the LOG Check Summary (Y/N).Default is N. 
 *                    - SASCMD (optional) - full path of the SAS executable used to run the
 *                      log check. Set it in the setup program, for example to C:\SAS\sas.exe.
 *                      Default: SASROOT\sas.exe on Windows, $SASROOT/sas on Linux.
 * INPUT FILES:       NA
 * Parameter:         show_log_line_num = option to show log line numbers (i.e. Y or N, default=N)
 *                    delwork = option to delete work area datasets (i.e. Y or N, default=Y) 
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************;
%macro m_init (show_log_line_num=N, delwork=Y);
   %global pgmpath fullpath fulllog ;
   *** Document in log what parameter value specified ***;
   data _null_;
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: SHOW_LOG_LINE_NUM PROCESSED - &SHOW_LOG_LINE_NUM.";
      PUT "ALERT:I: DELWORK PROCESSED - &DELWORK.";
      put "********************************************************";
      put " ";
      put 'NOTE: [m_init] is currently running macro %m_init version 1.0.';
      put " ";
   run;

   %let _err=no;
   %let _batchmode=no;
   %let _autoexec_found=no;

   *** 1. Verifies what environment is currently running.  ***;
   %if %symexist(_clientapp) %then %do;
      %if &_clientapp = 'SAS Studio' %then %do;
         *** 2. Generate a message in the log clarifying users about the current SAS client. ***;
         %put NOTE: [init] is currently running SAS Studio.;
         
         %if %substr(&sysscp,1,3) = LIN %then %do;
            /* SAS Studio on Linux provides the active editor program in _SASPROGRAMFILE. */
            data _null_;
                length fullpath program_name folder curlog fulllog $1024;

                if symexist('_SASPROGRAMFILE') and strip(symget('_SASPROGRAMFILE')) ne '' then do;
                   fullpath = strip(symget('_SASPROGRAMFILE'));
                   program_name = scan(fullpath, -1, '/');
                   folder = substr(fullpath, 1, length(fullpath) - length(program_name) - 1);
                   curlog = tranwrd(program_name,'.sas','.log');
                   fulllog = strip(folder) || '/' || strip(curlog);

                   call symputx('fullpath', fullpath);
                   call symputx('pgmpath', folder);
                   call symputx('fulllog', fulllog);

                   put 'NOTE: [m_init] SAS Studio program path source: _SASPROGRAMFILE';
                   put 'NOTE: [m_init] SAS Studio program path: ' fullpath;
                   put 'NOTE: [m_init] SAS Studio program folder: ' folder;
                end;
                else do;
                   put 'ER' 'ROR: [m_init] _SASPROGRAMFILE is blank in SAS Studio Linux session.';
                   call symputx('_err','yes');
                end;
            run;
         %end;                 
      %end;
      %else %if &_clientapp= 'SAS Enterprise Guide' %then %do;
         %put NOTE: [init] is currently running SAS Enterprise Guide (EG).;

         *** 3. If it is running SAS EG, it will set the following options for VALIDVARNAME and VALIDMEMNAME. ***;
         options VALIDVARNAME=V7 VALIDMEMNAME=COMPAT;
         DATA _null_;
            length sasprogram prog_dir program_name $2048;

            sasprogram = strip(dequote(symget('_SASPROGRAMFILE')));
            program_name = scan(sasprogram,-1,'/\');

            if sasprogram = '' then do;
               put 'ER' 'ROR: [m_init] _SASPROGRAMFILE is blank in SAS Enterprise Guide session.';
               call symputx('_err','yes');
            end;
            else if program_name = '' or length(sasprogram) <= length(program_name) then do;
               put 'ER' 'ROR: [m_init] Unable to derive SAS EG program folder from _SASPROGRAMFILE=' sasprogram;
               call symputx('_err','yes');
            end;
            else do;
               prog_dir = substr(sasprogram,1,length(sasprogram)-length(program_name)-1);
               call symputx("pgmpath",prog_dir);
               call symputx('fullpath', sasprogram);
            end;
         run;
         %put NOTE: [init] created a macro variable PGMPATH=&pgmpath.;
         %put NOTE: [init] created a macro variable FULLPATH=&fullpath.;
      %end;
   %end;
   %else %do;
      %if %length(%sysfunc(getoption(sysin))) > 0 %then %do;
         %let _batchmode=yes;
         %put NOTE: [init] is currently running SAS Batch Submit.;
         %if %substr(&sysscp,1,3) = LIN %then %do;
            /*
               Linux batch runs use a batch platform driver.
               In that environment GETOPTION(SYSIN) points to sas_driver.sas,
               not the submitted study program.  Use the study path variables
               first and reserve SYSIN as a final fallback only.
            */
            data _null_;
               length fullpath pgmpath fulllog program_name source $1024;

               source = '';
               fullpath = '';

               if symexist('FILE_PATH') and strip(symget('FILE_PATH')) ne '' then do;
                  fullpath = strip(symget('FILE_PATH'));
                  source = 'FILE_PATH';
               end;
               else if symexist('SIGMA_SAS_PROGRAM_PATH') and strip(symget('SIGMA_SAS_PROGRAM_PATH')) ne '' then do;
                  fullpath = strip(symget('SIGMA_SAS_PROGRAM_PATH'));
                  source = 'SIGMA_SAS_PROGRAM_PATH';
               end;
               else if symexist('SYSPARM') and strip(scan(symget('SYSPARM'),1,' ')) ne '' then do;
                  fullpath = strip(scan(symget('SYSPARM'),1,' '));
                  source = 'SYSPARM token 1';
               end;
               else if symexist('SYSINCLUDEFILEDIR') and symexist('SYSINCLUDEFILENAME') and
                       strip(symget('SYSINCLUDEFILEDIR')) ne '' and strip(symget('SYSINCLUDEFILENAME')) ne '' then do;
                  fullpath = cats(strip(symget('SYSINCLUDEFILEDIR')),'/',strip(symget('SYSINCLUDEFILENAME')));
                  source = 'SYSINCLUDEFILEDIR/SYSINCLUDEFILENAME';
               end;
               else do;
                  fullpath = strip(getoption('SYSIN'));
                  source = 'GETOPTION(SYSIN) fallback';
               end;

               /* Reject the batch platform driver path if any fallback selected it. */
               if lowcase(scan(fullpath,-1,'/\')) = 'sas_driver.sas' or
                  index(lowcase(fullpath),'/sigma_association/driver/') > 0 then do;
                  put 'WAR' 'NING: [m_init] Ignoring batch platform driver path: ' fullpath;
                  fullpath = '';
                  source = '';
               end;

               if fullpath = '' then do;
                  put 'ER' 'ROR: [m_init] Unable to identify current Linux program path.';
                  call symputx('_err','yes');
               end;
               else do;
                  program_name = scan(fullpath, -1, '/\');
                  pgmpath = substr(fullpath,1,length(fullpath)-length(program_name)-1);
                  %if %substr(%upcase(%superq(sysscp)), 1, 3) = WIN %then %do;
                  fulllog = tranwrd(lowcase(strip(fullpath)),'.sas','.log');
                  %end;
                  %else %do;                  
				  fulllog = strip(fullpath);
				  if substr(fulllog, max(1,lengthn(fulllog)-3)) = '.sas' then
				     substr(fulllog,lengthn(fulllog)-3) = '.log';
				  else if substr(fulllog, max(1,lengthn(fulllog)-3)) = '.SAS' then
				     substr(fulllog,lengthn(fulllog)-3) = '.LOG';                  
                  %end;

                  call symputx('fullpath',fullpath);
                  call symputx('pgmpath',pgmpath);
                  call symputx('fulllog',fulllog);

                  put 'NOTE: [m_init] Linux batch program path source: ' source;
                  put 'NOTE: [m_init] Linux batch program path: ' fullpath;
                  put 'NOTE: [m_init] Linux batch program folder: ' pgmpath;
               end;
            run;
         %end;
         %else %do;
            data _null_;
               fullpath="%sysfunc(getoption(sysin))";
               call symputx('fullpath', fullpath);
               %if %substr(%upcase(%superq(sysscp)), 1, 3) = WIN %then %do;
               slash = length(fullpath) - length(scan(fullpath, -1, '\') );
               %end;
               %else %do;
               slash = length(fullpath) - length(scan(fullpath, -1, '/') );               
               %end;
               pgmpath=substr(fullpath,1,slash-1);
               call symputx('pgmpath',pgmpath);
               fulllog=tranwrd(lowcase(strip(fullpath)),".sas",".log");
               call symputx('fulllog',fulllog);
            run;
         %end;

      %end;
      %else %do;
         %put NOTE: [init] is currently running SAS Display Manager.;

         data _null_;
            fullpath="%sysget(SAS_EXECFILEPATH)";
            call symputx('fullpath', fullpath);
            %if %substr(&sysscp,1,3) = LIN %then %do;
            slash = length(fullpath) - length(scan(fullpath, -1, '/') );
            %end;
            %else %do;
            slash = length(fullpath) - length(scan(fullpath, -1, '\') );
            %end;
            pgmpath=substr(fullpath,1,slash-1);
            call symputx('pgmpath',pgmpath);
         run;

         %put NOTE: [init] created a macro variable PGMPATH=&pgmpath.;
         %put NOTE: [init] created a macro variable FULLPATH=&fullpath.;
      %end;
   %end;

   data _null_;
      length pgmpath setpath $2048;
      pgmpath = strip(symget('pgmpath'));

      if pgmpath = '' then do;
         put 'ER' 'ROR: [m_init] PGMPATH is blank. Unable to set the current working directory.';
         call symputx('_err','yes');
      end;
      else do;
         setpath = catx(' ','cd /d',quote(strip(pgmpath)));
         call symputx('setpath',setpath);

         /* DLGCDIR changes the SAS session current folder.  X CD runs in a child shell
            and does not reliably change the current folder used by LIBNAME "." in EG. */
         rc = dlgcdir(pgmpath);
         call symputx('_cwd_rc',rc);
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Clean up datasets and format catalog in the WORK library ***;
   %if &delwork=Y %then %do;
      proc datasets library=work memtype = data nolist kill;
      quit;
       
      %if %sysfunc(cexist(work.formats, u)) %then %do;
      proc datasets library=work memtype = cat nolist;
         delete formats;
      quit;
      %end;
   %end;

   %if %substr(&sysscp,1,3) = WIN %then %do;
      *** The current folder was set with DLGCDIR above.
          Do not use X CD here because it runs in a child command shell and
          does not reliably change the SAS session folder used by LIBNAME "." in EG. ***;
   %end;

   libname _curlib '.';
   data _null_;
      length curpath curpath2 pgmpath $2048;

      curpath = strip(lowcase(pathname('_curlib')));
      pgmpath = strip(lowcase(symget('pgmpath')));

      %if %substr(&sysscp,1,3) = LIN %then %do;
         curpath = translate(curpath,'/','\');
         pgmpath = translate(pgmpath,'/','\');
      %end;
      %else %do;
         curpath = translate(curpath,'\','/');
         pgmpath = translate(pgmpath,'\','/');
      %end;

      do while (length(curpath) > 1 and substr(curpath,length(curpath),1) in ('/','\'));
         curpath = substr(curpath,1,length(curpath)-1);
      end;

      do while (length(pgmpath) > 1 and substr(pgmpath,length(pgmpath),1) in ('/','\'));
         pgmpath = substr(pgmpath,1,length(pgmpath)-1);
      end;

      curpath2= "'" || strip(curpath) || "'.";
      if curpath = pgmpath then do;
         put "NOTE:[m_init] has successfully updated the current working directory to " curpath2;
      end;
      else do;
         put ' ';
         put "ER" "ROR:[m_init] had difficulties updating the current working directory to " pgmpath +(-1) ". Current folder is " curpath2 " DLGCDIR rc=&_cwd_rc..";
         call symputx('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Include and submit autoexec.sas on Windows only.  Skip it entirely on Linux. ***;
   %if %substr(&sysscp,1,3) = LIN %then %do;
      data _null_;
         length curpath autoexec_path curpath2 $2048;
         curpath = symget('pgmpath');
         autoexec_path = cats(strip(curpath), '/autoexec.sas');
         curpath2 = cats("'", strip(autoexec_path), "'");

         put ' ';
         put "NOTE:[m_init] Linux environment detected. autoexec.sas will be skipped and not included at " curpath2 +(-1) ".";
         call symputx('_autoexec_found','no');
      run;
   %end;
   %else %do;
      data _null_;
         length curpath autoexec_path curpath2 $2048;
         curpath = symget('pgmpath');
         autoexec_path = cats(strip(curpath), '\autoexec.sas');
         curpath2 = cats("'", strip(autoexec_path), "'");

         if fileexist(autoexec_path) then do;
            put ' ';
            put "NOTE:[m_init] has successfully submitted the autoexec.sas program at " curpath2 +(-1) ".";
            call symputx('_autoexec_found','yes');
         end;
         else do;
            put ' ';
            put "ER" "ROR:[m_init] had difficulties finding and running the autoexec.sas program at " curpath2 +(-1) ".";
            call symputx('_err','yes');
            call symputx('_autoexec_found','no');
         end;
      run;

      %if "&_err" = "yes" %then %goto endcheck;

      *** Only include autoexec.sas when not batch submit and the file exists. ***;
      %if "&_batchmode" ne "yes" and "&_autoexec_found" = "yes" %then %do;
      %include "&pgmpath.\autoexec.sas";
      %end;
   %end;

   *** If running as a SAS Batch process, evaluate the log file to identify er rors or warn ings and consolidate results by summarizing them to the LST file. ***;
   %if "&_batchmode" = "yes" %then %do;
      data _null_;  
         length logeval $300;

         *** Define program to perform log evaluation ***;
         userpath = pathname('sasuser');        
         %if %substr(%upcase(%superq(sysscp)), 1, 3) = LIN %then %do;
         logeval = strip(userpath) || '/logeval.sas';
         %end;
         %else %do;
         logeval = strip(userpath) || '\logeval.sas';
         %end;

         *** Enhanced logic to create a unique name based on the process ID and timestamp ***;
         uid = put(datetime(),best.) || put(&sysjobid, best.);
         logeval=tranwrd(logeval,'.sas','_' || compress(uid) || '.sas');

         *** Enhance program name without trailing spaces ***;
         call symputx('logeval',logeval);

         *** Delete the previous lst if it exist ***;
         lstfile = tranwrd(lowcase(symget('fullpath')),'.sas','.lst');
         if fileexist(lstfile) then do;
            dellst = "'" || 'del "' || strip(lstfile) || '"' || "'";
            call symputx('dellst',dellst); 
         end;
         else do;
            call symputx('dellst','REM * Do not delete');         
         end;
         call symputx('lstfile',lstfile);
      run;

      filename myfile "&lstfile";
      data _null_;
         *** Only delete the LST file if it exists ***;
         if fileexist("&lstfile") then do;
            rc = fdelete('myfile');
            if rc = 0 then put "NOTE: [m_init] Output LST file deleted successfully.";
            else put "ER" "ROR: [m_init] Failed to delete Ouput LST file.";
         end;
      run;

      filename myfile clear;

      filename logpgm "&logeval";
      *** Write program to evaluate log ***;
      data _null_;
         fulllog=symget('fulllog');
         file logpgm;
         *** Continue logic to check lock file and run upon release... ***;
         put '*** Verify if the log file is locked ***;';
         put 'filename checklog "' fulllog +(-1) '";';
         put 'data _null_;';
         put '   *** Loop for five minutes ***;';
         put '   do i = 1 to 300;';
         put '      curtime = time();';
         put '      format curtime time8.;';
         put '      fid=fopen("checklog", "i");';
         put '      if not fid then do;';
         put '         put "NOTE: Log file is locked so wait a second. " curtime=;';
         put '      end;';
         put '      else do;';
         put '         put "NOTE: Log file is compplete and unlocked so start to process. " curtime=;';
         put '         rc = close(fid);';
         put '         i = 300;';
         put '      end;';
         put '      call sleep(1000);    ';
         put '   end;';
         put 'run;';
         put ' ';
         put '*** Define Macro variables ***;';
         put '%let fullpath=' "&fullpath" ';';
         put '%let fulllog=' "&fulllog" ';';
         put ' ';
         put 'filename logfile "' fulllog +(-1) '";';
         put ' ';
         put '*** Evaluate the log for Messages with issues ***;';
         put 'data logeval;';
         put '   infile logfile truncover lrecl=400;';
         put '   attrib linenum length=8 label="Line Number";';
         put '   attrib logtype length=$10 label="Log Message Type";';
         put '   attrib logline length=$800 label="Log Line Text";';
         put '   ';
         put '   input logline $char400.;';
         put ' ';
         put '   retain linenum 0;';
         put '   linenum = linenum + 1;';
         put '  ';
         put '   *** Identify cautionary text line ***;';
         put '   if index(lowcase(logline),"abnormally terminated") > 0 or                                                                                                              ';
         put '      index(lowcase(logline),"are only valid") > 0 or                                                                                                                     ';
         put '      index(lowcase(logline),"associated will expire") > 0 or                                                                                                             ';
         put '      index(lowcase(logline),"both numeric") > 0 or                                                                                                                       ';
         put '      index(lowcase(logline),"could not be") > 0 or                                                                                                                       ';
         put '      index(lowcase(logline),"division by zero") > 0 or                                                                                                                   ';
         put '      index(lowcase(logline),"does not exist") > 0 or                                                                                                                     ';
         put '      index(lowcase(logline),"due to attention") > 0 or                                                                                                                   ';
         put '      index(lowcase(logline),"er' 'ror") > 0 or';
         put '      index(lowcase(logline),"execution terminated") > 0 or                                                                                                               ';
         put '      index(lowcase(logline),"extraneous information") > 0 or                                                                                                             ';
         put '      index(lowcase(logline),"fatal") > 0 or                                                                                                                              ';
         put '      index(lowcase(logline),"hardcode") > 0 or                                                                                                                           ';
         put '      index(lowcase(logline),"hard-code") > 0 or                                                                                                                          ';
         *** put '      index(lowcase(logline),"has 0 obs") > 0 or ';
         put '      index(lowcase(logline),"has been augmented") > 0 or                                                                                                                 ';
         put '      index(lowcase(logline),"has been replaced") > 0 or                                                                                                                  ';
         put '      index(lowcase(logline),"note: invalid") > 0 or                                                                                                                      ';
         put '      index(lowcase(logline),"is already sorted") > 0 or                                                                                                                  ';
         put '      index(lowcase(logline),"is empty") > 0 or                                                                                                                           ';
         put '      index(lowcase(logline),"line generated by") > 0 or                                                                                                                  ';
         put '      index(lowcase(logline),"lost card") > 0 or                                                                                                                          ';
         put '      index(lowcase(logline),"merge statement") > 0 or                                                                                                                    ';
         put '      index(lowcase(logline),"missing values") > 0 or                                                                                                                     ';
         put '      index(lowcase(logline),"more than 200") > 0 or                                                                                                                      ';
         put '      index(lowcase(logline),"more than one data set with repeats") > 0 or                                                                                                ';
         put '      index(lowcase(logline),"no convergence") > 0 or                                                                                                                     ';
         put '      index(lowcase(logline),"no observ") > 0 or                                                                                                                          ';
         put '      index(lowcase(logline),"no output data set") > 0 or                                                                                                                 ';
         put '      index(lowcase(logline),"not found") > 0 or                                                                                                                          ';
         put '      index(lowcase(logline),"not in crit") > 0 or                                                                                                                        ';
         put '      index(lowcase(logline),"not on the data") > 0 or                                                                                                                    ';
         put '      index(lowcase(logline),"not processed") > 0 or                                                                                                                      ';
         put '      index(lowcase(logline),"not that many") > 0 or                                                                                                                      ';
         put '      index(lowcase(logline),"outside the ' 'axis range") > 0 or';
         put '      index(lowcase(logline),"past the end ' 'of the line") > 0 or';
         put '      index(lowcase(logline),"repeats") > 0 or                                                                                                                            ';
         *** put '      index(lowcase(logline),"same physical library") > 0 or                                                                                                              ';
         put '      index(lowcase(logline),"sas stopped") > 0 or                                                                                                                        ';
         put '      index(lowcase(logline),"stopped due to looping") > 0 or                                                                                                             ';
         put '      index(lowcase(logline),"truncated") > 0 or                                                                                                                          ';
         put '      index(lowcase(logline),"unable to open") > 0 or                                                                                                                     ';
         put '      index(lowcase(logline),"uninit") > 0 or                                                                                                                             ';
         put '      index(lowcase(logline),"unknown") > 0 or                                                                                                                            ';
         put '      index(lowcase(logline),"w.d") > 0 or                                                                                                                                ';
         put '      index(lowcase(logline),"w\.d") > 0 or                                                                                                                               ';
         put '      index(lowcase(logline),"warn") > 0 or                                                                                                                               ';
         put '      index(lowcase(logline),"was too small") > 0 or                                                                                                                      ';
         put '      index(lowcase(logline),"will be lost") > 0 or  ';
         put '      index(lowcase(logline)," values have been converted to ") > 0 or  ';
         put '      index(lowcase(logline),"word does not start") > 0   or';
         put '      index(lowcase(logline),"ordering by an item that doesn' "'t appear in" '") > 0  or';
         put '      index(lowcase(logline),"outside the ' 'axis range") > 0  or';
         put '      index(lowcase(logline),"returning prematurely") > 0  or';
         put '      index(lowcase(logline),"unknown month for") > 0 or';
         put '      index(lowcase(logline),"query data") > 0 or';
         put '      index(lowcase(logline),"??") > 0  or';
         put '      index(lowcase(logline),"questionable") > 0   or';
         put '      index(lowcase(logline),"not resolved") > 0   or';
         put '      index(lowcase(logline),"at least") > 0   or';
         put '      index(lowcase(logline),"data set does not exist") > 0  or';
         put '      index(lowcase(logline),"insufficient") > 0  or';
         *** put '      index(lowcase(logline),"observations with duplicate key values were deleted") > 0  or';
         put '      index(lowcase(logline),"mathematical operations could not") > 0  or';
         put '      index(lowcase(logline),"' "'interactivity disabled with"  '") > 0  then do;';
         *** Update messages so does not show up in check logs ***;
         put '      if index(logline,"WARN' 'ING: Unable to copy SASUSER") = 0 and ';
         put '         index(logline,"Unable to open SASUSER.REGSTRY") = 0 and ';
         put '         index(logline,"All registry changes will be lost") = 0 and ';
         put '         index(logline,"Unable to open SASUSER.PROFILE") = 0 and ';
         put '         index(logline,"NOTE: Autocall member, SETUP, has not been compiled") = 0 and ';
         put '         index(logline,"All profile changes will be lost") = 0 then do;';
         put "         if index(logline,'MPRINT(') ne 1 and ";
         put "            index(logline,'SYMBOLGEN:') ne 1 and ";
         put "            index(logline,'MLOGIC(') ne 1 then do;";
         put "            if index(logline,'NOTE:') then do; ";
         put '               ord = 3;';
         put '               logtype="NOTE";';
         put '            end;';
         put '            else if index(logline,"WARN' 'ING:") then do;';
         put '               ord = 2;';
         put '               logtype="WARN' 'ING";';
         put '            end;';
         put '            else if index(logline,"ER' 'ROR:") then do;';
         put '               ord = 1;';
         put '               logtype="ER' 'ROR";';
         put '            end;';
         put "            if logtype ne '' then output;";
         put '         end;';
         put '      end;';
         put '   end;';
         put 'run;';
         put ' ';
         put '*** Identify repeats ***;';
         put 'proc sort data = logeval;';
         put '   by logline linenum;';
         put 'run;';
         put ' ';
         put 'data logeval2;';
         put '   length lineno $200;';
         put '   label lineno = "Line Number";';
         put '   set logeval;';
         put '   by logline linenum;';
         put ' ';
         put '   retain lineno;';
         put '   if first.logline then lineno = strip(put(linenum,best.));';
         put '   else lineno = strip(lineno) || ", " || strip(put(linenum,best.));';
         put '   if last.logline then output;';
         put 'run;';
         put 'proc sort data = logeval2;';
         put '   by ord linenum;';
         put 'run;';
         put ' ';
         put 'data logeval3;';
         put '   set logeval2;';
         put '   drop ord linenum;';
         put 'run;';
         put ' ';
         put 'data _null_;';
         put "  username= sysget('USERNAME');";
         put "  call symputx('username',username);";
         put '  curdate = put(datepart(datetime()),mmddyy10.) || ", " || lowcase(put(timepart(datetime()),timeampm11.));';
         put "  call symputx('curdate',curdate);";
         put 'run;';
         put ' ' ;

         lstfile = tranwrd(lowcase(symget('fullpath')),'.sas','.lst');
         put '*** Handle LST file ***;';
         put 'data _null_;';
         put '   file "' lstfile +(-1) '" mod;';
         put '   set logeval3;';
         put ' ';
         put '   if _n_ = 1 then do;';
         put '   put " ";';
         put '   put "*---------------------------------------------------------------------*";';
         put '   put "* M_INIT: Log Summary                                                *";';
         put '   put "*---------------------------------------------------------------------*";';
         put '   end;';
         %if &show_log_line_num=Y %then %do;
            put '   put "LOG_CHECK Line Number(s): (" lineno +(-1) ") " logline;';
         %end;
         %else %do;
            put '   put "LOG_CHECK: " logline;';
         %end;
         put 'run;';
      run;

      *** Create the command to run the program ***;
      data _null_;
         logfile = tranwrd(strip("&logeval"),'.sas','.log');
         *** SAS executable: macro variable SASCMD if the setup program set it, else SASROOT ***;
         length sascmd $1024;
         sascmd = '';
         if symexist('sascmd') then sascmd = strip(symget('sascmd'));
         %if %substr(&sysscp,1,3) = LIN %then %do;
            if sascmd = '' then sascmd = strip(sysget('SASROOT')) || '/sas';
            runcmd = "'" || strip(sascmd) || ' "' || trim("&logeval") || '" -log "' || strip(logfile) || '" ' || "'";
         %end;
         %else %do;
            if sascmd = '' then sascmd = strip(sysget('SASROOT')) || '\sas.exe';
            if index(strip(sascmd), ' ') and char(strip(sascmd), 1) ne '"' then sascmd = '"' || strip(sascmd) || '"';
            runcmd = "'" || strip(sascmd) || ' "' || trim("&logeval") || '" -log "' || strip(logfile) || '" -nosplash -nologo -icon' || "'";
         %end;
         call symputx('runcmd',runcmd);
      run;

      %if %substr(%upcase(%superq(sysscp)), 1, 3) = WIN %then %do;
         options noxsync noxwait xmin; 
         x &runcmd ;
      %end;

   %end;

   *** Mark the end of parameter checking ***;
   %endcheck:

%MEND m_init;

/*Sample Call ***
%include "C:\path\to\study\m_init.sas";
%m_init;
**/
