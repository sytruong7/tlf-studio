/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      24Sep2022
 * PROGRAM NAME:      t_dispo_004.sas
 * DESCRIPTION:       Template program to create "Study Disposition Over Time" Table
 * DATA SETS USED:    ADSL
 * Parameter: TRTVAR          - Treatment Varibale Name (char). ex: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            REP_SUFFIX (OPT) - Value for JM_OUT_NUMBER parameter of JM_TF macro call(when JM_TOCVER = 2 (version 2 TOC layout)
 *                               which specifies a distinct identification number corresponding to the Suffix column of the TOC. 
 *                               Ex: 1 or 2 or 3 or 4
 *            POP_FLAG (OPT)   - Value for JM_WHERE parameter of JM_BIGN macro call that defines Sub-setting criteria 
 *                               (sub- setting criteria without IF /WHERE clause and start without "("). 
 *                               Ex: %bquote(saffl = "Y") 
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

**Call Pre-processing Macro **;
%jm_tlf_pre(dtnames=adsl);

%macro t_dispo_004(trtvar=BLMEDGR,
                   adsl_subset=%str(&TRTVAR.N in (1,2,3,4) ),
                   _default_box=Total Number, n (%),
                   rep_suffix =, 
                   pop_flag = 
                   );

   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;                             
   data target;                             
      set adsl;                             
      where &adsl_subset. ;                             

      trtn=&TRTVAR.N;                             
      trt=&TRTVAR.;                             
      length timeperiod $100;
      if upcase(eot01stt)=:'DISCONTINUE' then timeperiod="Period 1";output;
      if upcase(eot02stt)=:'DISCONTINUE' then timeperiod="Period 2";output;
      if upcase(eot03stt)=:'DISCONTINUE' then timeperiod="Period 3";output;
      if upcase(eot04stt)=:'DISCONTINUE' then timeperiod="Period 4";output;
   run;

   data target;
      set target;
      output;
      trtn=99;                             
      trt="Total";                            
      output;                             
   run; 

   %jm_gen_trt_fmt(jm_indsn=target,jm_intrtvar=trt);

   %jm_bign (jm_indsn=target,jm_suffix=1, jm_trtvarn=trtn, jm_trtfmt=trt,JM_BIGN_WHERE=);

   * Counts for each period*;
   %jm_aval_count(
      jm_indsn=target,jm_var=timeperiod,jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, JM_SECONDARY_WHERE= timeperiod ne '',
      jm_block=100, jm_cntvar=usubjid, jm_aval_label=%bquote(Time Period)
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
   %jm_pgbrk(jm_indsn1=,jm_indsn2=jm_aval_trans1, jm_breakcnt=16, jm_contopt=N, jm_groupopt=N, jm_outdsn=jm_aval_allreport1,JM_FCOL_WIDTH=55);

   data jm_Aval_allreport1;
      set jm_aval_allreport1;
      jm_aval_namec=strip(jm_aval_namec);
      jm_aval_namen=_n_;
   run;
    
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.);*,JM_OUT_NUMBER=&rep_suffix.);

   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *ODS OPEN- OPENS RTF DESTINATION;
   %jm_odsopen (jm_outreport=,jm_bodytitleopt=0, jm_style=tlfstyle);

   *REPORT- PROC REPORT MODULE;
   options formchar='|_---|+|---+=|-/\<>*';

   %jm_aval_report (jm_indsn=jm_aval_allreport1, jm_bigndsn=jm_bign1, jm_spanheadopt=N , jm_indentopt=N, 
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

%mend t_dispo_004;

%t_dispo_004;
