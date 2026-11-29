/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      07SEP2022
 * PROGRAM NAME:      t_cssrs_001_grp.sas
 * DESCRIPTION:       Template program to create "Summary of C-SSRS ideation and behavior by timing variables - subgroup" Table
 * DATA SETS USED:    ADSL, ADQSCSSR
 ************************************************************************
  PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
 ************************************************************************/
  

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;
 

%macro t_cssrs_001_grp (trtvar=BLMEDGR,
                         tab_page_size=12,
                         adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                         adqs_subset=SAFFL='Y', 
                         rep_suffix =, 
                         pop_flag = 
                         );
   *TITLE AND FOOTNOTES;*
   %JM_TF (jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,
   JM_PRODUCE_STATEMENTS=Y);
    
   %jm_tlf_pre;

   ***************************************************************************************************;                             
   *** Specification 1: Define report row layout metadata  ***;
   ***************************************************************************************************;                             
   data row_meta;
      infile datalines dlm="|";
      length block_num 8 row_text $200 row_var $40 row_label_line $1  row_indent 8 row_summary $20;
      input block_num row_text $ row_var $ row_label_line $ row_indent  row_summary $;
   datalines;
   1 |Suicidal Behavior     |PARAM |Y |2 |count
   2 |Suicidal Ideation     |PARAM |Y |2 |count
   3 |Intensity of Ideation |PARAM |Y |2 |count
   ;
   run;
            
   *** Create WORK datasets from TAB_DATESET macro variables and apply TAB_POP subset conditions ***;                             
   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;                             
   data ADSL;                             
      set ADSL;                             
      where &adsl_subset ;                             
      trtn=&TRTVAR.N;                             
      trt=&TRTVAR.;                             
      output;                             
      trtn=99;                             
      trt="Total";                            
      output;                             
   run;                             
    
   proc sort data=ADSL;                             
      by studyid usubjid trtn trt;                             
      where trtn ne .;                             
   run;                             
    
   *** Create a macro variable for storing ADAE dataset name from the list of datasets ***;                             
   data ADQSCSSR;                             
      set ADQSCSSR;                             
      where &adqs_subset. ;                             
      trtn=&TRTVAR.N;                             
      trt=&TRTVAR.;                             
      output;                             
      trtn=99;                             
      trt="Total SAF";                            
      output;                             
   run;                             
    
   proc sort data=ADQSCSSR;                             
      by studyid usubjid trtn trt;                             
      where trtn ne .;                             
   run;                             
    
   *** Create a macro variable for storing ADAE dataset name from the list of datasets ***;                             
   *** For ADAE reports by worst/max sevrity/toxicity/relationship/outcome create flag variables for ***;                             
   *** maximum with in subject, maximum within USUBJID/AEBODSYS, maximuym within USUBJHID/AEBODSYS/AEDECOD ***;                             
   *** ROW_VAR in ROW_META needs to be Numeric variable when we create these types of reports. ***;                             
   *** The Numeric variable mentioned as ROW_VAR of ROW_META must be avaialble in ADAE dataset coming from JM_PRE MACRO ***;                             
   *** Flag variable for max wiht in Subject ends with _SUBJ ***;                             
   *** Flag variable for max wiht in Subject/AEBODSYS ends with _SOC ***;                             
   *** Flag variable for max wiht in Subject/AEBODSYS/AEDECOD ends with _PT ***;                             
   ***************************************************************************************************;                             
   *** Specification 3: Create TARGET dataset by combing the Working datasets ***;                             
   ***************************************************************************************************;                             
   **Combine all datasets mentioned in TAB_DATASETS column of TAB_PARAMETERS sheet. This is the dataset that will be used for further processing**;                             
   data target;                             
      merge ADSL(in= a) ADQSCSSR(in= b);                             
      by studyid usubjid trtn trt;                             
      if a;                             
   run;                             
      
   ***************************************************************************************************;                             
   *** Specification 4: Create TRT and $TRTC Formats for Treatment variables: TRTN, TRT ***;                             
   ***************************************************************************************************;                             
   *** Create Treatment formats for reporting ***;
   %jm_gen_trt_fmt(jm_indsn=target,jm_intrtvar=trt);

   ***************************************************************************************************;                             
   *** Specification 5: Create JM_BIGN(n) by calling JM_BIGN macro: Number of JM_BIGN datasets is ***;                             
   *** equal to number of ROW_BIGN_WHERE conditions ***;                             
   *** Update the format from here ***;                             
   ***************************************************************************************************;                             
   *** Create SAS programming statements from ROW_META ***;                             
   %JM_BIGN(JM_INDSN=target,           
      JM_CNTVAR=usubjid,                    
      JM_TRTVARN=trtn,                    
      JM_TRTVAR=,                    
      JM_TRTFMT=trt,                    
      JM_BIGN_WHERE= %bquote(saffl = "Y"), /*&pop_flag.,           */          
      JM_SUFFIX=1,                    
      JM_SUBGRP=region1,                    
      JM_DEBUG=N,                    
      JM_VERSION=1.0);                   

   *** Call JM_AVAL_COUNT macro once for each summary variable ***;                             
   %JM_AVAL_COUNT(JM_INDSN=target,     
      JM_CNTVAR=usubjid,                    
      JM_BIGN=jm_bign1,                    
      JM_SMALLN=,                    
      JM_SECONDARY_WHERE=parcat2 = 'SUICIDAL BEHAVIOR',                    
      JM_VAR=PARAM,                    
      JM_FMT=,                    
      JM_SHOW_PERCENT=Y,                    
      JM_ONLY_TOTALS=N,                    
      JM_SHOW_OVERALL_PERCENT=N,                    
      JM_SIGD=1,                    
      JM_AVAL_LABEL=Suicidal Behavior,                    
      JM_BYVAR=param,                    
      JM_BYVARFMT=,                    
      JM_BLOCK=101,                    
      JM_TRTVARN=trtn,                    
      JM_TRTVAR=,                    
      JM_SUBGRP=region1,                    
      JM_DEBUG=N,                    
      JM_VERSION=1.0);                   

   *** Call JM_AVAL_COUNT macro once for each summary variable ***;                             
   %JM_AVAL_COUNT(JM_INDSN=target,     
      JM_CNTVAR=usubjid,                    
      JM_BIGN=jm_bign1,                    
      JM_SMALLN=,                    
      JM_SECONDARY_WHERE=parcat2 = 'SUICIDAL IDEATION',                    
      JM_VAR=PARAM,                    
      JM_FMT=,                    
      JM_SHOW_PERCENT=Y,                    
      JM_ONLY_TOTALS=N,                    
      JM_SHOW_OVERALL_PERCENT=N,                    
      JM_SIGD=1,                    
      JM_AVAL_LABEL=Suicidal Ideation,                    
      JM_BYVAR=param,                    
      JM_BYVARFMT=,                    
      JM_BLOCK=102,                    
      JM_TRTVARN=trtn,                    
      JM_TRTVAR=,                    
      JM_SUBGRP=region1,                    
      JM_DEBUG=N,                    
      JM_VERSION=1.0);                   

   *** Call JM_AVAL_COUNT macro once for each summary variable ***;                             
   %JM_AVAL_COUNT(JM_INDSN=target,     
      JM_CNTVAR=usubjid,                    
      JM_BIGN=jm_bign1,                    
      JM_SMALLN=,                    
      JM_SECONDARY_WHERE=parcat2 = 'INTENSITY OF IDEATION',                    
      JM_VAR=PARAM,                    
      JM_FMT=,                    
      JM_SHOW_PERCENT=Y,                    
      JM_ONLY_TOTALS=N,                    
      JM_SHOW_OVERALL_PERCENT=N,                    
      JM_SIGD=1,                    
      JM_AVAL_LABEL=Intensity of Ideation,                    
      JM_BYVAR=param,                    
      JM_BYVARFMT=,                    
      JM_BLOCK=103,                    
      JM_TRTVARN=trtn,                    
      JM_TRTVAR=,                    
      JM_SUBGRP=region1,                    
      JM_DEBUG=N,                    
      JM_VERSION=1.0);                   

   *-----------------------------------------------------------------;                             
   * SET THE DATASETS ;                             
   *-----------------------------------------------------------------;                             
   %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1,   
   JM_BIGN=,                    
   JM_GRPVAR=grpvar,                    
   JM_DEBUG=N,                    
   JM_VERSION=1);                   

   *-----------------------------------------------------------------;                             
   * TRANSPOSE THE DATASETS ;                             
   *-----------------------------------------------------------------;                             
   %JM_AVAL_SUM_TRANS(JM_AVAL_INPUT=jm_aval_alldata1(where=(JM_TYPE='COUNT')), 
   JM_AVAL_OUTPUT=JM_AVAL_TRANS2,                    
   JM_TRANS_BY=JM_BLOCK JM_AVAL_LABEL JM_AVAL_NAMEC grpvar region1,                    
   JM_TRANS_VAR=COLVAL,                    
   JM_TRANS_ID=JM_TRTVARN);                   

   *-----------------------------------------------------------------;                             
   * Format the dataset for Indentation and sorting ;                             
   *-----------------------------------------------------------------;                             
   data JM_AVAL_TRANS2;                        
      set JM_AVAL_TRANS2;                        
      rec_num=_n_;                        
      if _name_=:'JM_N' and jm_aval_namec='N' then jm_aval_namec='n';                        
      else if _name_=:'JM_MEANSTD' and jm_aval_namec='Mean SD' then jm_aval_namec='Mean (SD)';                        
      block_num=input(jm_block,best.)-100;                        
   run;                        
    
   proc sort data=JM_AVAL_TRANS2;                        
      by block_num jm_block rec_num;                        
   run;                        
    
   proc sort data=row_meta;                        
      by block_num;                        
   run;                        
    
   data JM_AVAL_TRANS2;                        
      length jm_aval_namec jm_aval_label $2000;                        
      merge JM_AVAL_TRANS2 row_meta;                        
      by block_num;                        
      if lowcase(row_summary) eq 'summ' then delete;                        
      if row_label_line='Y' and row_text ne jm_aval_label and row_byvar eq '' then jm_aval_label=row_text;                        
      if row_label_line ne 'Y' and row_text eq '' and row_byfmt ne '' then do;                        
         block_num=input(scan(jm_aval_namec,1,':'),best.);                        
      end;                        
      if row_label_line ne 'Y' and row_text eq '' and row_byfmt ne '' then do;                        
         block_num=input(scan(jm_aval_namec,1,':'),best.);                        
         jm_block=strip(put(input(jm_block,best.)+block_num,best.));                        
      end;                        
      if row_var eq '' or (row_var ne '' and jm_aval_label eq '') then do;                        
         jm_block=strip(put(100+block_num,best.));                        
         jm_aval_label=strip(row_text);                        
         jm_aval_namec=jm_aval_label;                        
      end;                        
      if row_label_line ne 'Y' and row_text ne '' then jm_aval_namec=jm_aval_label;                        
      else if row_label_line ne 'Y' and row_text eq '' and row_byvar ne '' then do;                        
         if row_byfmt ne '' then jm_aval_label=strip(scan(jm_aval_namec,2,':'));                        
         jm_aval_namec=grpvar;                        
         row_block=block_num;                        
      end;                        
      array mytrtarr{*} $ trtn:;                        
      do i=1 to dim(mytrtarr);                        
         if row_var ne '' and mytrtarr(i)='' then mytrtarr(i)='0';                        
         if row_PCT='N' then mytrtarr(i)=strip(scan(mytrtarr(i),1,'('));                        
         if Row_Total_only='Y' and lowcase(vname(mytrtarr(i))) ne 'trtn99' then do;                        
            mytrtarr(i)='';                        
            _name_=" ";                        
            _TYPE_=" ";                        
         end;                        
      end;                        
      if row_fmt ne '' then do;                        
         jm_aval_namen=input(strip(scan(compbl(jm_aval_namec),1,':')),best.);                        
         jm_aval_namec=strip(scan(compbl(jm_aval_namec),2,':'));                        
      end;                        
   run;                        
    
   proc sort data=JM_AVAL_TRANS2;                        
      by region1 block_num rec_num;                        
   run;                        
    
   data _null_;                        
      set JM_AVAL_TRANS2;                        
      call symput("indent_vtype",strip(vtype(row_indent)));                        
   run;                        
    
   data JM_AVAL_TRANS2;                        
      set JM_AVAL_TRANS2;                        
      by region1 block_num rec_num;                        
      jm_aval_namen = rec_num;                        
      indent_vtype=vtype(row_indent);                        
      if row_indent not in(.,0) and row_label_line ne 'Y' then jm_aval_namec='^{nbspace '||strip(put(row_indent,best.))||'}'||strip(jm_aval_namec);                        
      else if row_indent not in(.,0) and row_label_line eq 'Y' then jm_aval_namec='^{nbspace '||strip(put(row_indent+2,best.))||'}'||strip(jm_aval_namec);                        
      else if row_indent in(.,0) and row_label_line eq 'Y' and lowcase(row_summary) eq 'summ' and row_var ne '' then jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);                        
      output;                        
      array mytrtarr{*} $ trtn:;                        
      if first.block_num and row_var ne '' and row_label_line='Y' then do;                        
         jm_aval_namen=0;                        
         jm_aval_namec=jm_Aval_label;                        
         if row_indent not in('','0') and row_label_line eq 'Y' then jm_aval_namec='^{nbspace '||strip(row_indent)||'}'||strip(jm_aval_namec);                        
         rec_num=0;                        
         do i=1 to dim(mytrtarr);                        
            mytrtarr(i)='';                        
            _name_=" ";                        
            _TYPE_=" ";                        
         end;                        
         output;                        
      end;                        
      else if first.block_num and row_var ne '' and row_label_line ne 'Y' and row_byvar ne '' and row_var ne row_byvar and row_text eq '' then do;                        
         jm_aval_namen=0;                        
         jm_aval_namec=jm_Aval_label;                        
         if row_indent not in('','0') and row_label_line eq 'Y' then jm_aval_namec='^{nbspace '||strip(row_indent)||'}'||strip(jm_aval_namec);                        
         rec_num=0;                        
         do i=1 to dim(mytrtarr);                        
            mytrtarr(i)='';                        
            _name_=" ";                        
            _TYPE_=" ";                        
         end;                        
         output;                        
      end;                        
      drop i;                        
   run;                        
    
   proc sort data=JM_AVAL_TRANS2;                        
      by region1 row_block block_num jm_block rec_num jm_aval_namen;                       
   run;                       
    
   *---------------------------------------------------;                             
   * APPLY PAGEBREAK ;                             
   *---------------------------------------------------;                             
   %JM_PGBRK(JM_INDSN1= ,         
      JM_INDSN2=JM_AVAL_TRANS2,                    
      JM_BREAKCNT=&tab_page_size,                    
      JM_CONTOPT=N,                    
      JM_GROUPOPT=Y,                    
      JM_OUTDSN=JM_AVAL_ALLREPORT1,JM_FCOL_WIDTH=55);                   

   proc sql noprint;                             
      select max(pageno) into: max_page_allrep1 from jm_aval_allreport1;                             
   quit;                             
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      if 4 eq 1 and _n_ > &tab_page_size then pageno=ceil(_n_/&tab_page_size);                             
      else if 4 gt 1 then pageno=pageno;                             
      else pageno=1;                             
   run;                             
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      if pageno=. then pageno=0;                             
      if row_pageno ne . then pageno=row_pageno;                             
   run;                             

   proc sort data=jm_aval_allreport1;                             
      by region1 pageno row_block block_num jm_block rec_num jm_aval_namen;                            
   run;                            
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      by region1 pageno row_block block_num jm_block rec_num jm_aval_namen;                             
      if last.row_block and last.pageno ne 1 and row_var ne '' then jm_aval_namec=strip(jm_aval_namec)||'^n';                             
   run;                             
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      array mytrtarr{*} $ trtn:;                             
      do i=1 to dim(mytrtarr);                             
         if input(compress(mytrtarr(i),' ()[].,'),best.) eq 0 then mytrtarr(i)='0';                             
         if index(mytrtarr(i),'100.0)') gt 0 then mytrtarr(i)=tranwrd(mytrtarr(i),'100.0)','100)');                             
         if length(strip(scan(mytrtarr(i),2,'(.'))) eq 2 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','( ');                             
         else if length(strip(scan(mytrtarr(i),2,'(.'))) eq 1 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','(  ');                             
      end;                             
      if lowcase(row_var)='cmdecod' then jm_aval_namec=tranwrd(jm_aval_namec,'; ',';');                             
   run;                             
    
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.);*,JM_OUT_NUMBER=&rep_suffix.);

   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *-------------------------------------------------------;                             
   *ODS OPEN- OPENS RTF DESTINATION ;                             
   *-------------------------------------------------------;                             
   %JM_ODSOPEN(JM_OUTREPORT= ,       
      JM_POINTSIZE=,                    
      JM_ODSTYPE=rtf,                    
      JM_STYLE=TLFSTYLE,                    
      JM_BODYTITLEOPT=0);                   
                                
   *-------------------------------------------------------;
   *REPORT- PROC REPORT MODULE ;                                                          
   *-------------------------------------------------------;
   title%eval(&lasttitlenum.+1) j=l "Example Title [Subgroup Name]: #BYVAL(REGION1)";
   %JM_AVAL_REPORT(JM_INDSN=Jm_aval_allreport1,    
      JM_BIGNDSN=Jm_bign1,                    
      JM_COL2VAR=,                    
      JM_BREAKVAR=jm_aval_label,                    
      JM_BREAKOPT=Y,                    
      JM_INDENTOPT=N,                    
      JM_GROUPLABEL=,                    
      JM_CELLWIDTH=,                    
      JM_TRTWIDTH=,                    
      JM_SPANHEADOPT=Y,                    
      JM_BYVAR=,                    
      JM_REPTYPE=Table);                   
                                
   *-------------------------------------------------------;
   *ODS CLOSE- CLOSES RTF DESTINATION                              
   *-------------------------------------------------------;
   %JM_ODSCLOSE(JM_ODSTYPE=rtf);

   *OUTPUT REPORTING DATASET;

   data tlfdata.&valoutnm.;
       set jm_aval_allreport1;
       keep jm_block jm_aval_label jm_aval_namec  trt: ;
   run; 


   *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

   %JM_DEL_DT_END;

%mend t_cssrs_001_grp;

%t_cssrs_001_grp;
