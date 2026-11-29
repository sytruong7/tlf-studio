/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      24Sep2022
 * PROGRAM NAME:      t_protdev_001.sas
 * DESCRIPTION:       Template program to create "Counts of protocol deviations " Table
 * DATA SETS USED:    ADSL, ADDV
 * Parameter:         TRTVAR        - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *                    TAB_PAGE_SIZE - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *                    ADSL_SUBSET   - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *                    ADDV_SUBSET   - ADDV subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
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
 ************************************************************************/

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

%macro t_protdev_001(trtvar        = BLMEDGR,
                     tab_page_size = 16,
                     adsl_subset   = %str(&trtvar.n in (1,2,3,4) and saffl = "Y"),
                     addv_subset   = %str(&trtvar.n in (1,2,3,4) and saffl = "Y"),
                     rep_suffix    =,
                     pop_flag      = %bquote(randfl = "Y"));    

    *** Call Pre-processing Macro **;

    %jm_tlf_pre(dtnames = adsl addv);

    *** Create TOTAL Treatment column as well. Total Treatment number is set to 99; 
 
    data adsl;                             
       set adsl;                             
       where &adsl_subset.;
       trtn = &trtvar.n;
       trt  = &trtvar.;                             
       output;                             
       trtn = 99;                             
       trt  = "Total";                            
       output;                             
    run;                             
     
    proc sort data = adsl;                             
       by studyid usubjid trtn trt;                             
       where trtn ne .;                             
    run;                             
     
    *** Create a macro variable for storing ADAE dataset name from the list of datasets;
 
    data addv;                             
       set addv;                             
       where &addv_subset.;
       trtn = &trtvar.n;
       trt  = &trtvar.;                             
       output;                             
       trtn = 99;                             
       trt  = "Total";                            
       output;                             
    run;                             
     
    proc sort data = addv;                             
       by studyid usubjid trtn trt;                             
       where trtn ne .;                             
    run;                             
     
    *** Create TARGET dataset by combing the Working datasets;
 
    data target;                             
       merge adsl(in = a) 
             addv(in = b);                             
       by studyid usubjid trtn trt;                             
       if a;                             
    run;                             
     
    *** Create Treatment formats for reporting;

    %jm_gen_trt_fmt(
       jm_indsn    = target, 
       jm_intrtvar = trt);

    %jm_bign(
       jm_indsn      = target,
       jm_cntvar     = usubjid,
       jm_trtvarn    = trtn,
       jm_trtfmt     = trt,
       jm_bign_where = &pop_flag.,
       jm_suffix     = 1);                   

    *** Call JM_AVAL_COUNT macro once for each summary variable;
 
    %jm_aval_count(
       jm_indsn           = target,
       jm_var             = ADVCAT,
       jm_secondary_where = %str(upcase(dvscat) = 'ALL' and advcat ne ''),
       jm_bign            = jm_bign1, 
       jm_trtvarn         = trtn,
       jm_block           = 101, 
       jm_cntvar          = usubjid,
       jm_aval_label      = %bquote(Number of participants with any protocol deviations));
                                
    %jm_aval_count(
       jm_indsn           = target,
       jm_var             = ADVCAT,
       jm_secondary_where = %str(upcase(dvscat) = 'MAJOR' and advcat ne ''), 
       jm_bign            = jm_bign1,
       jm_trtvarn         = trtn,
       jm_block           = 102, 
       jm_cntvar          = usubjid,
       jm_aval_label      = %bquote(Number of participants with major protocol deviations));

    %jm_aval_count(
       jm_indsn           = target,
       jm_var             = ADVCAT,
       jm_secondary_where = %str(upcase(dvscat) = 'MINOR' and advcat ne ''), 
       jm_bign            = jm_bign1,
       jm_trtvarn         = trtn,
       jm_block           = 103, 
       jm_cntvar          = usubjid,
       jm_aval_label      = %bquote(Number of participants with minor protocol deviations));

    *Proc template code for style element; 
 
    %jm_templates(jm_pointsize = );    
                                
    *** set the datasets; 
 
    %jm_aval_alldata(jm_outdsn = jm_aval_alldata1);
                                
    *** Transpose the datasets;

    %jm_aval_sum_trans(
       jm_aval_input  = jm_aval_alldata1(where=(jm_type = 'COUNT')),
       jm_aval_output = jm_aval_trans2, 
       jm_trans_by    = jm_block grpvar jm_aval_label jm_aval_namec, 
       jm_trans_var   = COLVAL,
       jm_trans_id    = jm_trtvarn);

    data jm_aval_trans2;
       set jm_aval_trans2;
       jm_aval_namen=_n_;
    run;

    proc sort data = jm_aval_trans2;
       by jm_block jm_aval_namen;
    run;

    data jm_aval_trans2;
       set jm_aval_trans2;
       by jm_block jm_aval_namen;
       jm_aval_namec = "^{nbspace 2}"||strip(jm_aval_namec);
       output;
       if first.jm_block then do;
          jm_aval_namec = '^n'||strip(jm_Aval_label);
          jm_aval_namen = 0;
          array myarr{*}$ trtn:;
          do i = 1 to dim(myarr);
             myarr(i) = '';
          end;
          output;
       end;
       drop i;
    run;

    proc sort data = jm_aval_trans2;
       by jm_block jm_aval_namen;
    run;

    *** Apply pagebreak;

    %jm_pgbrk(
       jm_indsn1     =,
       jm_indsn2     = jm_aval_trans2, 
       jm_breakcnt   = &tab_page_size., 
       jm_contopt    = Y, 
       jm_groupopt   = N, 
       jm_outdsn     = jm_aval_allreport1,
       jm_reptype    = table,
       jm_fcol_width = 55);
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

    *** ODS open - opens rtf destination;
    %jm_odsopen (jm_outreport=, jm_bodytitleopt = 0, jm_style = tlfstyle);

    *** Report- proc report module;

    options nonumber nobyline;
    options formchar = '|_---|+|---+=|-/\<>*';

    %let _default_box       = Total Number, n (%);
    %let _default_boxx      = Total Number, n (%);
    %let _default_span_head =;

    %jm_aval_report(
       jm_indsn       = jm_aval_allreport1, 
       jm_bigndsn     = jm_bign1, 
       jm_spanheadopt = Y, 
       jm_indentopt   = N);

    *** ODS close- closes rtf destination;

    %jm_odsclose;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set jm_aval_allreport1;
        keep jm_block jm_aval_label jm_aval_namec  trt: ;
    run;

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END; 

%mend;

%t_protdev_001;