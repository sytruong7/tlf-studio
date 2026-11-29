/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      25Sep2022
 * PROGRAM NAME:      t_death_001.sas
 * DESCRIPTION:       Template program to create "Summary of Deaths from Treatment-Emergent Adverse Events" Table
 * DATA SETS USED:    ADSL, ADAE
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            ADAE_SUBSET     - ADAE subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
 *                                  TRTEMFL='Y' and PLBFL ne 'Y'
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

%macro t_death_001(trtvar=BLMEDGR,
                   tab_page_size=15,
                   adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                   adae_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y' and TRTEMFL='Y' and PLBFL ne 'Y' and (aesdth='Y' or upcase(aeout)='FATAL' or aetoxgrn=5)), 
                   rep_suffix =, 
                   pop_flag = 
                   );
    
   **Call Pre-processing Macro **;
   %jm_tlf_pre(dtnames=adsl adae);

   %let _default_box=Total Number, n (%);
   %let _default_boxx=&_default_box.;

   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;                            
   data ADSL;                             
      set ADSL;                             
      where &adsl_subset.;                             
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
   data ADAE ;                             
      set ADAE ;                             
      where &adae_subset.;
      teaedth='Y';
      trtn=&TRTVAR.N;                             
      trt=&TRTVAR.;                             
      output;                             
      trtn=99;                             
      trt="Total";                            
      output;                             
   run;                             
    
   proc sort data=ADAE ;                             
      by studyid usubjid trtn trt;                             
      where trtn ne .;                             
   run;  

   data target;                             
      merge ADSL(in= a) ADAE (in= b);                             
      by studyid usubjid trtn trt;                             
      if a;                             
   run; 

   %jm_gen_trt_fmt(jm_indsn=target,jm_intrtvar=trt);

   %jm_bign (jm_indsn=target,JM_CNTVAR=usubjid,jm_suffix=1, jm_trtvarn=trtn, jm_trtfmt=trt, JM_BIGN_WHERE= &pop_flag.);

    **Number of participants with any TEAE resulting in death**;
    %jm_aval_count(jm_indsn=target,jm_var=teaedth,jm_secondary_where=, jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, 
       jm_block=100, jm_cntvar=usubjid,jm_aval_label=%bquote(Number of participants with any TEAE resulting in death)
       );

    proc sql noprint;
      select * from jm_aval_count100;
    quit;

    %if &sqlobs. gt 0 %then %do;
        %jm_aval_count(jm_indsn=target,jm_var=aedecod,jm_secondary_where=, jm_fmt=, jm_bign=jm_bign1, jm_trtvarn=trtn, 
           jm_block=101, jm_cntvar=usubjid,jm_aval_label=%bquote(Primary cause of death)
           );

        %jm_aval_count(jm_indsn=target,jm_var=areln,jm_secondary_where=, jm_fmt=arel., jm_bign=jm_bign1, jm_trtvarn=trtn, 
           jm_block=102, jm_cntvar=usubjid,jm_aval_label=%bquote(Relationship to study drug)
           );
    
    * Apply PROC TEMPLATE code for setting style elements ;                             
    %jm_templates(JM_POINTSIZE= );    

    *  SET THE DATASETS;
    %jm_aval_alldata(jm_outdsn=jm_aval_alldata1);

    *  TRANSPOSE THE DATASETS;
    %jm_aval_sum_trans(jm_aval_input=jm_aval_alldata1,jm_aval_output=jm_aval_trans2, 
       jm_trans_by=jm_block grpvar jm_aval_label jm_aval_namec, jm_trans_var=jm_aval_countc, jm_trans_id=jm_trtvarn
       );

    data jm_aval_trans2;
        set jm_aval_trans2;
        array myarr{*}$ trtn:;
        do i=1 to dim(myarr);
            if myarr(i)='' then myarr(i)='0';
        end;
        drop i;
    run;

    *  APPLY PAGEBREAK;
    %jm_pgbrk(jm_indsn1=,jm_indsn2=jm_aval_trans2, jm_breakcnt=12, jm_contopt=N, jm_groupopt=N, 
        jm_outdsn=jm_aval_allreport1,JM_FCOL_WIDTH=55);

    * Update final report *;
    data jm_aval_allreport1;
       set jm_aval_allreport1;
        jm_aval_namen=_n_;
       if input(jm_block,best.) in(100) then jm_aval_namec=strip(jm_aval_label);
        else if index(jm_aval_namec,':') gt 0 then jm_aval_namec="^{nbspace 2}"||strip(scan(jm_aval_namec,2,':'));
        else if index(jm_aval_namec,':') eq 0 then jm_aval_namec="^{nbspace 2}"||strip(jm_aval_namec);
    run;

    proc sort data=jm_aval_allreport1;
       by jm_block jm_aval_namen;
    run;

    data jm_aval_allreport1;
       set jm_aval_allreport1;
       by jm_block jm_aval_namen;
       output;
       if first.jm_block and input(jm_block,best.) in(101,102) then do;
          jm_aval_namec=strip(jm_Aval_label);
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

    data jm_aval_allreport1;
       set jm_aval_allreport1;
       by jm_block jm_aval_namen;
        if last.jm_block then jm_aval_namec=strip(jm_aval_namec)||'^n';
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

%mend;

%t_death_001;

