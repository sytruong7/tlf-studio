/*** dm "log; clear; lst; clear;"; ***/
/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      27Feb2023
 * PROGRAM NAME:      t_aesi_tte_001.sas
 * DESCRIPTION:       Template program to create AE Table "Summary of Onset of Treatment-Emergent [Name or Category of Adverse Event of Special Interest]"
 * DATA SETS USED:    ADSL
 * Parameter: TRTVAR          - Treatment Variable Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            ADAE_SUBSET     - ADAE subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
 *                                  TRTEMFL='Y' 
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

*Note: This program uses datasets ADAE, ADSL from the following location of the source study
<path to source ADaM datasets>;

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

proc format;
    value param
        1 = "Time to onset of first Gastrointestinal disorders (Weeks)"
        2 = "Time to onset of first grade 3 or 4 among those with at least one event (Weeks)"
;
run;


options orientation=landscape missing=' ' nodate nonumber;

%macro t_aesi_tte_001(trtvar=TRT01A,
            tab_page_size=16,
            adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and saffl='Y'),
            adae_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y' and TRTEMFL='Y' ),
            aesi_variable=SMQ01NAM, 
            aesi_subset=%str(&aesi_variable. ne ''),
            rep_suffix = , 
            pop_flag = 
            );

    **Call Pre-processing Macro **;
    %jm_tlf_pre(dtnames=adsl adae adaesum);

    *****************************************************************;
    *Note - This section can be deleted by study team;
    * it is to use the datasets from study 007;
    *****************************************************************;
    * macro call to include processing of datasets from 007;
    %include  "rk_ds_post.sas";

    *post process datasets from study 007 for template program development; 
    %rk_ds_post(dtnames=adae_007);

    * End processing of datasets from 007;
    *****************************************************************;
    *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;
    data ADSL;
        set ADSL;
        where &adsl_subset.;
        trtn=&trtvar.N;
        trt=&trtvar.;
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
    data ADAE;
    length durcat $50;
    set ADAE;
        where &adae_subset. and &aesi_subset.;
        trtn=&trtvar.N;
        trt=&trtvar.;      
             if  1 le aedur le 14 then durcat = "Weeks 1-2 (Day 1-14)";
        else if 15 le aedur le 42 then durcat = "Weeks 3-6 (Day 15-42)";
        else if 43 le aedur le 70 then durcat = "Weeks 7-10 (Day 43-70)";
        else if 71 le aedur le 98 then durcat = "Weeks 11-14 (Day 71-98)";
        else if       aedur  > 98 then durcat = "> 14 Weeks (> Day 98)"; 
        output;
        trtn=99;
        trt="Total";
        output;
    run;

    proc sort data=ADAE;
        by studyid usubjid trtn trt aeonset;
        where trtn ne .;
    run;

    **Create Time to first onset of each SMQ - Any grade **;
    data adae1;
        set adae;
        by studyid usubjid trtn trt aeonset;
        length param $200;
        paramn=1;
        param='Time to onset of first '||strip(&aesi_variable.)||' (Weeks)';

        if first.trtn;
    run;

    **Create Time to first onset of each SMQ - Grade 3,4**;
    data adae2;
        set adae;
        where aetoxgrn in(3,4);
        by studyid usubjid trtn trt aeonset;
        length param $200;
        paramn=2;
        param='Time to onset of first grade 3 or 4 '||strip(&aesi_variable.)||' among those with at least one event (Weeks)';

        if first.trtn;
    run;

    data adae3;
        set adae1 adae2;
    run;

    proc sort data=adae3;
        by studyid usubjid trtn trt paramn;
        where trtn ne .;
    run;

    *** Create TARGET dataset by combing the Working datasets ***;
    data target;
    merge ADSL(in= a) ADAE3 (in= b);
        by studyid usubjid trtn trt;
        if a;
    run;

    *** Create Treatment formats for reporting ***;
    %jm_gen_trt_fmt(jm_indsn=adsl,jm_intrtvar=trt);
    %JM_BIGN(JM_INDSN=target,JM_CNTVAR=usubjid,JM_TRTVARN=trtn,JM_TRTFMT=trt, JM_BIGN_WHERE= &pop_flag.,JM_SUFFIX=1);

*** call JM_AVAL_COUNT macro once for each summary variable ***; 
 
%jm_aval_count(jm_indsn           = target,
               jm_var             = durcat,
               jm_secondary_where = paramn in (1), 
               jm_bign            = jm_bign1,
               jm_trtvarn         = trtn,
               jm_byvarfmt        = , 
               jm_fmt             = ,  
               jm_block           = 102, 
               jm_cntvar          = usubjid,
               jm_byvar           = paramn,
               jm_aval_label      = %bquote(Time to onset of first Gastrointestinal disorders (Weeks)));
 
%jm_aval_count(jm_indsn           = target,
               jm_var             = durcat,
               jm_secondary_where = paramn in (2), 
               jm_bign            = jm_bign1,
               jm_trtvarn         = trtn,
               jm_byvarfmt        = param., 
               jm_fmt             = ,  
               jm_block           = 103, 
               jm_cntvar          = usubjid,
               jm_byvar           = paramn,
               jm_aval_label      = %bquote(Time to Onset) );

    *** Call JM_AVAL_SUM macro once for each summary variable ***;
    %jm_aval_sum (
        jm_indsn=target, jm_var=aeonset, jm_bign=jm_bign1, jm_trtvarn=trtn, jm_secondary_where=%str(aeonset ne .), 
        jm_aval_label=%bquote(Time to Onset), 
        jm_block=101, jm_sigd=1, jm_byvar=paramn param
        );

    data jm_aval_sum101;
        set jm_aval_sum101;
        jm_aval_label=param;
        jm_block=strip(put(paramn,best.));
        drop paramn param;
    run;

    *PROC TEMPLATE CODE FOR STYLE ELEMENT;
    %JM_TEMPLATES(JM_POINTSIZE= );

    * SET THE DATASETS;
    %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1);

    *  TRANSPOSE THE DATASETS;
    %jm_aval_sum_trans(
        jm_aval_input=jm_aval_alldata1(where=(JM_TYPE='SUMMARY')),
        jm_aval_output=jm_aval_trans1, 
        jm_trans_by=jm_block grpvar jm_aval_label jm_aval_namec, 
        jm_trans_var=JM_NC JM_MEANSTDC JM_MEDIANC JM_Q1C_Q3C JM_RANGEC,
        jm_trans_id=jm_trtvarn
        );

   %jm_aval_sum_trans(
      jm_aval_input=jm_aval_alldata1(where=(JM_TYPE='COUNT')),
      jm_aval_output=jm_aval_trans2, 
      jm_trans_by=paramn jm_block grpvar jm_aval_label jm_aval_namec,
      JM_TRANS_VAR=COLVAL, jm_trans_id=jm_trtvarn
      );


%macro update_trans;
    %do i=1 %to 2;

        data jm_aval_trans&i.;
            set jm_aval_trans&i.;

            %if &i.=1 %then
                %do;
                    jm_aval_namen=_n_;
                    jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);
                %end;
            %else
                %do;
                    if index(jm_aval_namec,':') gt 0 then
                        do;
                            jm_aval_namen=input(scan(trim(left(jm_aval_namec)),1,':'),best.);
                            jm_aval_namec='^{nbspace 2}'||strip(scan(strip(jm_aval_namec),2,':'));
                        end;
                    else
                        do;
                            jm_aval_namen=_n_;
                            jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);
                        end;
                %end;
        run;

        proc sort data=jm_aval_trans&i.;
            by jm_block jm_aval_namen;
        run;

        data jm_aval_Trans&i.;
            set jm_aval_trans&i. end=eos;
            by jm_block jm_aval_namen;

            if last.jm_block then
                jm_aval_namec=strip(jm_aval_namec)||'^n';
            output;

            if first.jm_block then
                do;
                    jm_aval_namec=strip(jm_aval_label);
                    jm_aval_namen=0;
                    array myarr{*} $ trtn:;
                    do i=1 to dim(myarr);
                        myarr(i)='';
                    end;

                    output;
                end;

            drop i;
        run;

        proc sort data=jm_aval_trans&i.;
            by jm_block jm_aval_namen;
        run;

    %end;
%mend;

%update_trans;

*  APPLY PAGEBREAK;
%jm_pgbrk(
    jm_indsn1=jm_aval_trans1,
    jm_indsn2=jm_aval_trans2,
    jm_breakcnt=&tab_page_size.,
    jm_contopt=Y, 
    jm_groupopt=N, 
    jm_outdsn=jm_aval_allreport1,
    JM_REPTYPE=Table,
    JM_FCOL_WIDTH=55
    );

data jm_aval_allreport1;
    set jm_aval_allreport1 end=eos;

    if _name_='JM_NC' and trtn1='' then
        jm_aval_namen=0;
    array myarr{*} $ trtn:;

    do i=1 to dim(myarr);
        *28Feb23 added tranwrd to not get 0s since having ^n^{nbspace 4} causing it to be unequal;
        if _name_='JM_NC' and myarr(i)='' and jm_aval_label ne tranwrd(jm_aval_namec, "^n^{nbspace 4}", " ") then
            myarr(i)='0';
    end;

    _TYPE_='';

    if eos then
        jm_aval_namec=strip(tranwrd(jm_aval_namec,'^n',''));
run;

*** Clear the header on the left column ***;
%let _default_box=; 

*TITLE AND FOOTNOTES;
%JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);

*DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
%JM_DATAPREP;

*ODS OPEN- OPENS RTF DESTINATION;
%jm_odsopen (jm_outreport=,jm_bodytitleopt=0, jm_style=tlfstyle);

*REPORT- PROC REPORT MODULE;
%jm_aval_report (jm_indsn=jm_aval_allreport1, jm_bigndsn=jm_bign1, jm_spanheadopt=N, jm_indentopt=N, 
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

%t_aesi_tte_001;
