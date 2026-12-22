/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_DATAPREP.SAS
 * DESCRIPTION:       Macro will clean up TFLDATA dataset for specified output 
 * DATA SETS USED:    
 * Parameter: TLFLIB (req) -  Library for TFL data. Default value: TLFDATA
 *            OUTNAME (req) -  SAS dataset for output TLF to be deleted.  Default value: &valoutnm
 *            DEBUG (req) - Debug options invoked (Y or N). Default value: N. 
 *            VERSION (req) - Version of the macro. Default value: 1.0
 ************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%MACRO M_DATAPREP(TLFLIB=TLFDATA, 
   OUTNAME=,
   DEBUG=N,
   VERSION=1);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: TLFLIB PROCESSED - &TLFLIB.";
      PUT "ALERT:I: OUTNAME PROCESSED - &OUTNAME.";
      PUT "ALERT:I: DEBUG PROCESSED - &DEBUG.";
      PUT "ALERT:I: VERSION PROCESSED - &VERSION.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_DATAPREP] is currently running macro %m_dataprep version 1.0.';
      put " ";
   run;

   *** Keep Count of er ror messages ***;
   %let _err=no;
   %let _errcnt=0;   

   *** Verify invalid values for paramters ***;
   data _null_;
      %if (%sysfunc(libref(&TLFLIB))) %then %do;
         put ' ';
         put "ER" "ROR:[M_DATAPREP] contains an invalid SAS library '&TLFLIB' assigned to TLFLIB. "
         "This specifies the SAS library for TLF data.";
         put " ";          
         call symput('_err','yes');
      %end;
   run ;

   *** Set default if not specified ***;
   data _null_;
      if compress("&OUTNAME") = "" then do;
         
         %if %symexist(valoutnm) %then %do; 
         call symputx('outname',"&valoutnm");
         %end;

         put ' ';
         put "NOTE:[M_DATAPREP] is missing required parameter OUTNAME. "
         %if %symexist(valoutnm) %then %do; 
         "The default value for VALOUTNM (&VALOUTNM) was assign to this."
         %end;
         ;
         put " ";          
      end;
   run;

   *** Verify missing parameters ***;
   data _null_;
      if compress("&OUTNAME") = "" then do;
         put ' ';
         put "ER" "ROR:[M_DATAPREP] is missing required parameter OUTNAME. "
         "This specifies the SAS dataset for output TLF to be deleted.";
         put " ";          
         call symput('_err','yes');
      end;
   run;
   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify DEBUG paramters ***;
   data _null_;
      length debug $20;

      *** 3)If Debug is neither 'Y' or 'N' then issue information log message ***;
      debug=compress(upcase(strip("&debug")));


      if debug not in("Y","N") then do;
         put ' ';
         put "WARN" "ING:[M_DATAPREP] Parameter DEBUG value can be either 'N' or 'Y'. "
         "Since entered value is neither 'Y' or 'N' default value has been assigned to the "
         "parameter DEBUG=N.";        
         put " ";

         call symputx('debug','N');
      end;
   run; 

   %if "&_err" = "yes" %then %goto endcheck;

   *** Identiy all datasets for libname TLFLIB ***;
   proc sql;
      create table columns as
         select distinct 
            memname as table_name
         from dictionary.columns
            where upcase(libname) = upcase("&tlflib") and upcase(memname)= UPCASE("&OUTNAME")
      ;
   quit;

	%if &sqlobs. gt 0 %then %do;
	   *** Delete specified dataset in libname ***;
	   proc datasets lib=&TLFLIB memtype= data  nolist noprint;
	      delete &OUTNAME;
	   quit;
	%end;

   *** Verify if the dataset that is cleanned up still exists ***;
   data _null_;
      if exist("&tlflib..&outname") then do;
         put ' ';
         put "ER" "ROR:[M_DATAPREP] had difficulties deleting the dataset: &TLFLIB..&OUTNAME.. ";
         put " ";          
      end;
      else do;
         put ' ';
         put "NOTE:[M_DATAPREP] successfully deleted the dataset: &TLFLIB..&OUTNAME..";
         put " ";          
      end;
   run;


   *** Mark the end of parameter checking ***;
   %endcheck:

%MEND M_DATAPREP;

