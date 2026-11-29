/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      
 * PROGRAM NAME:      t_lab_catsum_001_grp.sas
 * DESCRIPTION:       Template program to create "Summary of Clinical Laboratory Data: [Panel Name] (Categorical) by [Subgroup]" Table
 * DATA SETS USED:    
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            ADLB_SUBSET     - ADLB subset condition to be used. ex: parcat1n in (3) and avisitn in (99 ,203,407) and anl01fl = 'Y' and aval = . and avalc ^= ' ' 
                                and paramn ne . and aperiod ne . and avisitn ne .
 *            ADLB_BYVARS     - All by variables to be used for JM_AVAL_SUM including param 
 *                                              ex: ADLB_BYVARS=paramn paramcd param aperiod aperiodc avisitn avisit. 
 *                                                  Remove APERIOD if the summary is by visit only.
 *            NUM_AVISIT_PER_PAGE- Number of AVISITs to be displayed per page
 *            SUBGRPVAR       - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *            SUBGRPVAR_FMT   - Subgroup variable FORMAT. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *            REP_SUFFIX (OPT) - Value for JM_OUT_NUMBER parameter of JM_TF macro call(when JM_TOCVER = 2 (version 2 TOC layout)
 *                               which specifies a distinct identification number corresponding to the Suffix column of the TOC. 
 *                               Ex: 1 or 2 or 3 or 4
 *            POP_FLAG (OPT)   - Value for JM_WHERE parameter of JM_BIGN macro call that defines Sub-setting criteria 
 *                               (sub- setting criteria without IF /WHERE clause and start without "("). 
 *                               Ex: %bquote(saffl = "Y") 
 *            HASHBYVAR1_LABEL (OPT) - Pretext value for first by variable (#BYVAR1) in group or byline tables. EX: Race or Ethnicity or Visit
 *            HASHBYVAR2_LABEL (OPT) - Pretext value for first by variable (#BYVAR2) in group or byline tables. EX: Parameter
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

%macro t_lab_catsum_001_grp(trtvar=BLMEDGR,
            adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y' and region1n ne .),
            adlb_subset=%str( parcat1n in (3) and avisitn in (99 ,203,407) and anl01fl = 'Y' and aval = . and avalc ^= ' ' and paramn ne . and aperiod ne . and avisitn ne .  ),
            adlb_byvars=%str(paramn paramcd param aperiod aperiodc avisitn avisit region1n),
            subgrpvar=region1,
            subgrpvar_fmt= , 
            num_avisit_per_page=3,
            rep_suffix = , 
            hashbyvar1_label = %str(Sample Sub-group Title), 
            hashbyvar2_label =Parameter, 
            pop_flag = 
            );
    %if %index(%lowcase(&adlb_byvars.),aperiod) gt 0 and %index(%lowcase(&adlb_byvars.),avisit) gt 0 %then
        %let summstat_indent=4;
    %else %if %index(%lowcase(&adlb_byvars.),aperiod) eq 0 and %index(%lowcase(&adlb_byvars.),avisit) gt 0 %then
        %let summstat_indent=2;

    **Call Pre-processing Macro **;
    %jm_tlf_pre(dtnames=adsl adlb);

    *-----------------------------------------------------------------;
    *PROC TEMPLATE CODE FOR STYLE ELEMENT;
    *-----------------------------------------------------------------;
    %jm_templates;

    *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;
    data ADSL;
        set ADSL;
        where &adsl_subset.;
        trtn=&TRTVAR.N;
        trt=&TRTVAR.;
        format &subgrpvar. &subgrpvar_fmt.;
        output;
    run;

    proc sort data=ADSL;
        by studyid usubjid trtn trt;
        where trtn ne .;
    run;

    %jm_gen_trt_fmt (jm_indsn=adsl,
        jm_intrtvar=trt);
    %jm_bign (jm_indsn=adsl,
        jm_suffix=1, 
        jm_trtvarn=trtn, 
        jm_trtfmt=trt,
        jm_subgrp=&subgrpvar., JM_BIGN_WHERE= &pop_flag.);

    *----------------------------------------------------------------------------------------------------------------------------------;
    * CALL SUMMARYSTAT FOR DESCRIPTIVE AND COUNTF FOR THE CATEGORICAL IN THE ORDER OF TABLE SHELL AND INCREMENT BLOCK NUMBERS;
    *----------------------------------------------------------------------------------------------------------------------------------;
    data adlb;
        set adlb;
        where &adlb_subset.;
        if aval ne . or avalc ne '' then
            dummy='Y';
        trtn=&trtvar.n;
        trt=&trtvar.;
    run;

    data adlb1;
        set adlb;
        where dummy='Y';
    run;

    **Visit level no counts **;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=dummy, 
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where=avisitn in(99,203,407) and trtn ne . and aperiod ne .,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(Visit),
        jm_subgrp=&subgrpvar., 
        jm_block=201,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc avisitn avisit);

    **Visit level counts **;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=dummy, 
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where=avisitn in(99,203,407) and trtn ne . and aperiod ne .,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(n),
        jm_subgrp=&subgrpvar., 
        jm_block=202,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc avisitn avisit);

    **visit by AVALC counts**;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=avalc, 
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where=avisitn in(99,203,407) and trtn ne . and aperiod ne .,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(By Visit), 
        jm_subgrp=&subgrpvar., 
        jm_block=203,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc avisitn avisit);

    **remove counts from VISIT **;
    data jm_aval_count201;
        length grpvar $200;
        set jm_aval_count201;
        jm_aval_countc="";
        jm_aval_count=.;
        grpvar='visit';
    run;

    **remove percentages at VISIT level**;
    data jm_aval_count202;
        length grpvar $200;
        set jm_aval_count202;
        jm_aval_countc=strip(put(jm_aval_count,best.));
        grpvar='n';
    run;

    **use Visit level n as denominator for visit/AVAL**;
    proc sql noprint;
        create table new203 as 
            select a.*,b.jm_aval_count as new_bign
                from jm_aval_count203 as a left join jm_aval_count202 as b on
                    a.&subgrpvar.=b.&subgrpvar. and a.paramn=b.paramn and a.aperiod=b.aperiod and a.avisitn=b.avisitn and a.jm_trtvarn=b.jm_trtvarn;
    quit;

    data jm_aval_count203;
        set new203;

        if new_bign gt 0 then
            jm_aval_countc=strip(put(jm_aval_count,best.))||' ('||strip(put(jm_aval_count/new_bign*100,8.1))||')';
        else jm_aval_countc=strip(put(jm_aval_count,best.));
    run;

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  SET THE DATASETS 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_aval_alldata (jm_outdsn=jm_aval_alldata1);

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  TRANSPOSE THE DATASETS 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_aval_sum_trans (jm_aval_input=jm_aval_alldata1, 
        jm_aval_output=jm_aval_trans1, 
        jm_trans_by=paramn paramcd param aperiod aperiodc avisitn avisit jm_block grpvar jm_aval_label jm_aval_namec, 
        jm_trans_var=jm_aval_countc, 
        jm_trans_id=jm_trtvarn);

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  APPLY PAGEBREAK 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_pgbrk (jm_indsn1=jm_aval_trans1, 
        jm_indsn2=, 
        jm_breakcnt=12, 
        jm_contopt=N, 
        jm_groupopt=N, 
        jm_outdsn=jm_aval_allreport1,JM_FCOL_WIDTH=55);

    proc sort data=jm_aval_allreport1 (drop=first_len pref_len n_strings string_num i to_be_deleted max_str_num);
        by &subgrpvar. paramn paramcd param aperiod aperiodc avisitn avisit jm_block grpvar;
    run;

    data jm_aval_allreport1;
        set jm_aval_allreport1;
        by &subgrpvar. paramn paramcd param aperiod aperiodc avisitn avisit jm_block grpvar;
        org_block=jm_block;
        jm_aval_label=strip(aperiodc);
        jm_block=catx(".",put(aperiod,z3.),put(avisitn,z3.));

        if org_block='201' then
            do;
                jm_aval_namec='^{nbspace 2}'||strip(avisit);
                jm_aval_namen=0;
            end;
        else if org_block='202' then
            do;
                jm_aval_namec='^{nbspace 4}n';
                jm_aval_namen=1;
            end;
        else
            do;
                jm_aval_namec='^{nbspace 4}'||strip(grpvar);
                jm_aval_namen=2;
            end;

        select(strip(grpvar));
            when ('0-3/HPF') avalord=1;
            when ('0-5/HPF') avalord=2;
            when ('1+') avalord=1;
            when ('13-30/HPF') avalord=13;
            when ('2+') avalord=2;
            when ('3+') avalord=3;
            when ('4+') avalord=4;
            when ('4-12/HPF') avalord=4;
            when ('6-8/HPF') avalord=6;
            when ('CLEAR') avalord=1;
            when ('CLOUDY') avalord=2;
            when ('Negative') avalord=-1;
            when ('PRESENT') avalord=1;
            when ('Positive') avalord=1;
            when ('TRACE') avalord=0;
            when ('TURBID') avalord=3;
            when ('YELLOW') avalord=1;
            otherwise;
        end;
    run;

    proc sort data=jm_aval_allreport1;
        by &subgrpvar. paramn paramcd param aperiod aperiodc avisitn avisit jm_aval_namen avalord grpvar;
    run;

    data jm_aval_allreport2;
        set jm_aval_allreport1;
        array __t{*} trtvar:;
        do i=1 to dim(__t);
            if grpvar ne "visit" and index(__t{i},"(100.0)") then
                __t{i}=tranwrd(__t{i},"(100.0)","(100)");

            if grpvar ne "visit" and index(__t{i},"(0.0)") then
                __t{i}=tranwrd(__t{i},"(0.0)","(0)");

            if grpvar ne "visit" and __t{i} in ("",".") then
                __t{i}="0";
        end;
    run;
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

    *----------------------------------------------------------------------------------------------------------------------------------;
    *ODS OPEN- OPENS RTF DESTINATION;
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_odsopen (jm_outreport=, 
        jm_bodytitleopt=0, 
        jm_style=tlfstyle);

    *----------------------------------------------------------------------------------------------------------------------------------;
    *REPORT- PROC REPORT MODULE;
    *----------------------------------------------------------------------------------------------------------------------------------;
    options nonumber nobyline;
    options formchar='|_---|+|---+=|-/\<>*';
    %let _default_box=Study Period^{newline}^{nbspace 2}Visit/Timepoint], n (%);
    %let _default_boxx=Study Period^{newline}^{nbspace 2}Visit/Timepoint], n (%);
    %let _default_span_head=Baseline Medication Group;
    title%eval(&lasttitlenum.+1) j=l "&hashbyvar1_label.: #byval(&subgrpvar.)";
    title%eval(&lasttitlenum.+2) j=l "&hashbyvar2_label.: #byval(param)";

    %jm_aval_report (jm_indsn=jm_aval_allreport2, 
        jm_bigndsn=jm_bign1, 
        jm_spanheadopt=Y, 
        jm_indentopt=N, 
        jm_breakopt=Y, 
        jm_breakvar=jm_aval_label,
        jm_byvar=paramn param);

    *----------------------------------------------------------------------------------------------------------------------------------;
    *ODS CLOSE- CLOSES RTF DESTINATION;
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_odsclose;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set jm_aval_allreport1;
        keep jm_block jm_aval_label jm_aval_namec  trt: ;
    run;

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END; 

%mend;

%t_lab_catsum_001_grp;
