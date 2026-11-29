/***************************************************************************
 * STUDY DRUG:       Global
 * PROTOCOL NO:      Global
 *
 * PROGRAMMER:       Contributor
 * DATE CREATED:     31AUG2020
 * PROGRAM NAME:     setup
 * DESCRIPTION:      
 * DATA SETS USED:   
 *
 ***************************************************************************
 PROGRAM MODIFICATION LOG
 ***************************************************************************
 Programmer:    
 Date:          
 Description:   
 *************************************************************************/
dm "continue";
dm "out;clear;log;clear;";
 
data _x_;
   set sashelp.vmacro;
   where scope = "GLOBAL" and name not in  : ( "SYS"  "DUPS" "DUPLS");
run;
 
data _null_;
   set _x_;
  call execute('%symdel '  || name || ';');
run;
 
proc datasets library=work memtype = data nolist kill;
quit;
 
proc datasets library=work memtype = cat nolist;
   delete formats;
quit;
 
libname _all_;
filename _all_;
title;
footnote;
ods output close;
ods listing;
%global default_header RUNUSR RUNDTM COMPANY VOLUME PROTOCOL SUBMISSION PATH PGMPATH MACPATH RSLTPATH DOCPATH RAWPATH ANAPATH VALPATH AUTHOR HEADER1 HEADER2 TLFM
TLFOUT PROJECT DCODT sdtm_spec_file adam_spec_file DATEXTR STUDY DATATYP DATA_EXTRACT TOCPATH;
 
************************************;
*** STANDARD MACRO VARIABLES     ***;
************************************;
%let DCODT=2020-07-02; 

data _null_;
   call symput("RUNDTM",trim(left(put(datetime(),datetime.))));
   call symput('date', put(today(), date9.));
   call symput('time', put(time(), hhmm.));
   datextr=input("&dcodt.",yymmdd10.);
   call symputx('datextr',put(datextr,date9.));
run;
options MAUTOLOCDISPLAY;
%let default_header= %str(Draft);
%let PROJECT=Demo;
%LET PROTOCOL=Template_pgms;
%let STUDY=Demo_Study;
%let SUBMISSION=Template_pgms;
%let DATA_EXTRACT=DATA CUT-OFF: &datextr; 
%let DATATYP=DATA CUT-OFF;
 
%let RUNUSR=%UPCASE(%SYSGET(USERNAME));
%put Run by: &RUNUSR &RUNDTM;
%let company = %str(Sponsor Name);
/* Study root. Set TLF_SAS_VOLUME, or edit the default. */
%macro tlf_set_volume(default=C:\path\to\studies);
  %global VOLUME;
  %let VOLUME = %sysfunc(sysget(TLF_SAS_VOLUME));
  %if %superq(VOLUME) = %then %let VOLUME = &default;
%mend tlf_set_volume;
%tlf_set_volume()
 
%LET PATH=&VOLUME.\&STUDY.\stat\&submission.;
%let pgmpath = &path.\pgm;
%let macpath = &path.\utilities;
%let rsltpath = &path.\results;
%let docpath = &path.\statdoc;
%let rawpath = &path.\rawdata;
%let anapath = &path.\analysis;
%let valpath = &path.\validate;
%let valutpath = &path.\validate\utilities;
%let tocpath=&macpath.;
libname here ".\";
*%let hocpath = &path.\adhoc;
%let author = %scan(&syshostname, 1, "-");
%let header1 = %str(&company);
%let header2 = %str(&protocol);

************************************;
*** Include Utility Macro ***;
************************************;

***********************************;
*** LIBRARY REFERENCES         ***;
***********************************;
libname raw  "&rawpath.\" access=readonly;
libname raww "&rawpath.\" ;
 
libname sdtm  "&anapath\SDTM";
libname sdtmout "&valpath.\SDTM\QCdata";
libname sdtma  "&anapath\SDTM\archive";
 
libname adam "&anapath\ADaM\";
libname adamout "&valpath.\ADaM\QCdata";
 
*libname adhoc "&hocpath";
*TLF output folder;
%let tlfout=&valpath\tlf\results;
libname tlfout "&tlfout";
libname tlfdata "&rsltpath.\tlfdata";
libname tlfvdata "&valpath.\tlf\QCdata";
libname utility "&macpath.";

******************************;
*** DEFINE GLOBAL SETTINGS ***;
******************************;
options nodate center pageno=1 ls=152 ps=47 nofmterr
   mrecall msglevel=I ;
 
%macro TitleAndFooter;
   title1   j=l h=1.5 "&company" j=r h=1.5 " Page ^{pageof}";
   title2   j=l h=1.5 "Protocol &protocol";
   footnote1 "^{style [outputwidth=100% bordertopcolor=black bordertopwidth=1pt]}";
%mend TitleAndFooter;

%macro sysin;
	%global sysin;
	%let sysin  = %sysfunc(getoption(sysin));
	%if %length(&sysin)<=0 %then
	        %let sysin=%sysget(SAS_EXECFILEPATH);
	%put sysin=&sysin;
%mend sysin;
%sysin;
   options Mautosource sasautos=("&macpath" "&pgmpath.\sdtm" "&pgmpath.\adam" "&pgmpath.\tlf" sasautos );

	
%macro m_del_dt_start;
   %if %index(&sysprocessname,DMS) or %index(&sysprocessname,Object) or %index(&sysprocessname,Program) %then %do;
      PROC DATASETS LIB=WORK MEMTYPE=DATA KILL nodetails nolist;QUIT;
   %end;
%mend;

%macro m_del_dt_end;
   %if %index(&sysprocessname,DMS) or %index(&sysprocessname,Object) or %index(&sysprocessname,Program) %then %do;
      PROC DATASETS LIB=WORK MEMTYPE=DATA KILL nodetails nolist;QUIT;
   %end;
%mend;
