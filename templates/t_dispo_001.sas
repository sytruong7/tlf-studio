/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      24Sep2022
 * PROGRAM NAME:      t_dispo_001.sas
 * DESCRIPTION:       Template program to create "Summary of Screen Failures" Table
 *                      Denominators for each screen fail reason is Number of Screen Failures
 * DATA SETS USED:    ADSL
 * Parameter: 
************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

%macro t_dispo_001(
                   adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                   rep_suffix =, 
                   pop_flag = 
                   );

   *** Call Pre-processing Macro ***;
   %jm_tlf_pre(dtnames=adsl);
   %let _default_box=Total Number, n (%);
   %let _default_boxx=&_default_box.;

   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;
   data target;
      set adsl;
      where &adsl_subset.;                             
      trtn=99;
      trt="Overall";
      if rficdt ne . then informedc="Y";
      if trtn=99 then rec_drug="Y";
      if dct01rs ne "" then scrnfail="Y";
   run;

   %jm_gen_trt_fmt(jm_indsn=target,jm_intrtvar=trt);

   %jm_bign (jm_indsn=target,jm_suffix=1, jm_trtvarn=trtn, jm_trtfmt=trt);

   * CALL SUMMARYSTAT FOR DESCRIPTIVE AND COUNTF FOR THE CATEGORICAL IN THE ORDER OF TABLE SHELL AND INCREMENT BLOCK NUMBERS;
   %jm_aval_count(jm_indsn=target,jm_var=informedc,jm_secondary_where=, jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, 
      jm_block=100, jm_cntvar=usubjid,jm_aval_label=%bquote(Number of participants signed informed consent)
      );

   %jm_aval_count(jm_indsn=target,jm_var=rec_drug,jm_secondary_where=,jm_fmt=, jm_bign=jm_bign1,jm_trtvarn=trtn, 
      jm_block=101, jm_cntvar=usubjid, jm_aval_label=%bquote(Randomized/Treatment received)
      );

   %jm_aval_count(jm_indsn=target,jm_var=scrnfail,jm_secondary_where=, jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, 
      jm_block=102, jm_cntvar=usubjid, jm_aval_label=%bquote(Screen failure)
      );

   %jm_bign (jm_indsn=target,jm_suffix=2, jm_trtvarn=trtn, jm_trtfmt=trt,JM_BIGN_WHERE=%str(scrnfail='Y'));

   %jm_aval_count(jm_indsn=target,jm_var=dct01rs,jm_secondary_where=, jm_fmt=, jm_bign=jm_bign2, jm_trtvarn=trtn, 
      jm_block=103, jm_cntvar=usubjid,jm_aval_label=%bquote(Reason for screen failure)
      );

   * Apply PROC TEMPLATE code for setting style elements ;                             
   %jm_templates(JM_POINTSIZE= );    

   *  SET THE DATASETS;
   %jm_aval_alldata(jm_outdsn=jm_aval_alldata1);

   *  TRANSPOSE THE DATASETS;
   %jm_aval_sum_trans(jm_aval_input=jm_aval_alldata1,jm_aval_output=jm_aval_trans1, 
      jm_trans_by=jm_block grpvar jm_aval_label jm_aval_namec, jm_trans_var=jm_aval_countc, jm_trans_id=jm_trtvarn
      );

   *  APPLY PAGEBREAK;
   %jm_pgbrk(jm_indsn1=,jm_indsn2=jm_aval_trans1, jm_breakcnt=12, jm_contopt=N, jm_groupopt=N, jm_outdsn=jm_aval_allreport1,JM_FCOL_WIDTH=55);

   * Update final report *;
   data jm_aval_allreport1;
      set jm_aval_allreport1;

      if input(jm_block,best.) in(100,101,102) then do;
         jm_aval_namen=input(jm_block,best.)-99;
         if jm_aval_namen ne 1 then jm_aval_namec="^{nbspace 2}"||strip(jm_aval_label);
         else if jm_aval_namen eq 1 then jm_aval_namec=strip(jm_aval_label);
         if jm_block='102' then jm_aval_namec=strip(jm_aval_namec)||'^n';
      end;
      if input(jm_block,best.) in(103) then do;
         jm_aval_namen=_n_;
         jm_aval_namec="^{nbspace 6}"||strip(jm_aval_namec);
      end;
      drop i;
   run;

   proc sort data=jm_aval_allreport1;
      by jm_block jm_aval_namen;
   run;

   data jm_aval_allreport1;
      set jm_aval_allreport1;
      by jm_block jm_aval_namen;
      output;
      if first.jm_block and input(jm_block,best.)=103 then do;
         jm_aval_namec="^{nbspace 4}"||strip(jm_Aval_label);
         jm_aval_namen=0;
         array myarr{*}$ trtn:;
         do i=1 to dim(myarr);
            myarr(i)='';
         end;
         output;
      end;
      drop i;
   run;

   proc sort data=jm_aval_allreport1;
      by jm_block jm_aval_namen;
   run;
    
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.);*,JM_OUT_NUMBER=&rep_suffix.);

   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *ODS OPEN- OPENS RTF DESTINATION;
   %jm_odsopen (jm_outreport=,jm_bodytitleopt=0, jm_style=tlfstyle);

   *REPORT- PROC REPORT MODULE;
   options formchar='|_---|+|---+=|-/\<>*';

   %jm_aval_report (jm_indsn=jm_aval_allreport1, jm_bigndsn=jm_bign1, jm_spanheadopt=Y , jm_indentopt=N, 
      jm_breakopt=, jm_breakvar=,jm_byvar=);

   *ODS CLOSE- CLOSES RTF DESTINATION;
   %jm_odsclose;

   *OUTPUT REPORTING DATASET;

   data tlfdata.&valoutnm.;
       set jm_aval_allreport1;
       keep jm_block jm_aval_label jm_aval_namec  trt: ;
   run; 

   *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

   %JM_DEL_DT_END;

%mend t_dispo_001;

%t_dispo_001;
