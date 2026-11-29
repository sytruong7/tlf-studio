/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      24Sep2022
 * PROGRAM NAME:      t_death_002.sas
 * DESCRIPTION:       Template program to create "Summary of Deaths by [Study Period/Phase/Interval]" Table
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

%macro t_death_002(trtvar=BLMEDGR,
                   tab_page_size=15,
                   adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'), 
                   rep_suffix =, 
                   pop_flag = );


    **Call Pre-processing Macro **;
    %jm_tlf_pre(dtnames=adsl);

    %let _default_box=Study Period, n (%);
    %let _default_boxx=&_default_box.;

    *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;                             
    data adsl;                             
       set adsl;                             
       where &adsl_subset. ;                             
       trtn=&TRTVAR.N;                             
       trt=&TRTVAR.;                             
       output;
       trtn=99;                             
       trt="Total";                            
       output;                             
    run;
    data target;
        set adsl;
       length timeperiod $100;
       if upcase(dct01rs)=:'DEATH' then do;timeperiod="Period 1";output;end;
       if upcase(dct02rs)=:'DEATH' then do;timeperiod="Period 2";output;end;
       if upcase(dct03rs)=:'DEATH' then do;timeperiod="Period 3";output;end;
       if upcase(dct04rs)=:'DEATH' then do;timeperiod="Period 4";output;end;
    run;

    %jm_gen_trt_fmt(jm_indsn=adsl,jm_intrtvar=trt);

    %jm_bign (jm_indsn=adsl,jm_suffix=1, jm_trtvarn=trtn, jm_trtfmt=trt, JM_BIGN_WHERE= &pop_flag.);

    * Counts for each period*;
    %jm_aval_count(
       jm_indsn=target,jm_var=timeperiod,jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, JM_SECONDARY_WHERE= timeperiod ne '',
       jm_block=100, jm_cntvar=usubjid, jm_aval_label=%bquote(Time Period)
       );

    proc sql noprint;
        select * from jm_aval_count100;
    quit;

    %if &sqlobs. gt 0 %then %do;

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
    %end;
    %else %do;
      data _null_;
        set jm_bign1 end=eos;
         length trttxt $100;
         if _n_=1 then trttxt='trtn'||strip(put(jm_trtvarn,best.))||"='';";
         else trttxt=strip(trttxt)||'trtn'||strip(put(jm_trtvarn,best.))||"='';";
         retain trttxt;
         if eos then call symputx("trtimp",strip(trttxt));
        run;

        data jm_aval_allreport1;
            _TYPE_='FREQ';
            jm_aval_namec='No data to report';
            jm_aval_label='No data to report';
            jm_block='100';
            jm_aval_countc='';
            pageno=1;
            &trtimp.;
        run;
    %end;
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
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

%mend;

%t_death_002;
