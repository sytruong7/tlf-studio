/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        All
 * PROTOCOL NO:       All  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_GET_PGMNAME.SAS
 * DESCRIPTION:       Get Program Name while running a report program
 * DATA SETS USED:    None
 * Parameter: _NONE_
 **Sample Macro call:
      %m_get_pgmname;
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_get_pgmname;
%local pgmname;
%put  **test=&sysprocessname**;
   %if %index(&sysprocessname,DMS) %then %do;
   
       %let pgmname=%sysfunc(strip(%scan(%sysget(SAS_EXECFILENAME),1,.)));
   %end;
   
   %else %if %index(&sysprocessname,Program) %then %do;
      %if %substr(%upcase(&sysscp),1,3) = LIN %then %do;
      %let pgmname = %scan(%scan(%sysfunc(getoption(sysin)), -1, /), 1, %str(.));
      %end;
      %else %do;
      %let pgmname = %scan(%scan(%sysfunc(getoption(sysin)), -1, %(\/)), 1, %str(.));
      %end;
   %end;
   %else %if %index(&sysprocessname,Object) %then %do;
   %put **test2=&sysscp &_SASPROGRAMFILE**;
      %if %substr(%upcase(&sysscp),1,3) = LIN %then %do;
      %let pgmname = %scan(%scan(&_SASPROGRAMFILE., -1, /), 1, %str(.));
      %end;
      %else %do;
      %let pgmname = %scan(%scan(&_SASPROGRAMFILE., -1, '%(\/)'), 1, %str(.));
      %end;
   %end;

   /* Linux batch may resolve SYSIN/SYSPROCESSNAME to sas_driver.
      When that happens, derive the actual submitted program name from
      SIGMA_SAS_PROGRAM_PATH, which contains the full user program path. */
   %if %substr(%upcase(&sysscp),1,3) = LIN %then %do;
      %if %length(%superq(pgmname)) > 0 %then %do;
         %if "%qupcase(%superq(pgmname))" = "SAS_DRIVER" %then %do;
            %if %symexist(sigma_sas_program_path) %then %do;
               %if %length(%superq(sigma_sas_program_path)) > 0 %then %do;
                  %let pgmname = %scan(%scan(%superq(sigma_sas_program_path), -1, /), 1, %str(.));
               %end;
            %end;
         %end;
      %end;
   %end;

   &pgmname.
%mend;
