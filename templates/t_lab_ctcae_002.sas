/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      22Mar23
 * PROGRAM NAME:      t_lab_ctcae_002
 * DESCRIPTION:       Template program to create "Summary of Worst CTCAE Grade per Participant" Table
 * DATA SETS USED:    
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            TAB_EVENT_COUNT - Display AE Event Counts Y or N ex: Y - to display event counts
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            ADLB_BYVARS     - ADLB subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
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

*add data processing one;
%macro t_lab_ctcae_002(trtvar=TRT01A,
            tab_page_size=15,
            adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
            adlb_subset=%str(not missing (WTOXGRL)),
            adlb_byvars=%str(paramn paramcd param avisitn avisit),
            rep_suffix = , 
            pop_flag = 
            );

    **Call Pre-processing Macro **;
    %jm_tlf_pre(dtnames=adsl adlb);

    *-----------------------------------------------------------------;
    *PROC TEMPLATE CODE FOR STYLE ELEMENT;
    *-----------------------------------------------------------------;
    %jm_templates;

    *-----------------------------------------------------------------;
    *WORST CTCAE GRADE - ANALYSIS RECORDS;
    *-----------------------------------------------------------------;
    *** TLF Studio requires: wtoxgrl ***;
    * WTOXGRL comes from the study ADaM or from jm_tlf_pre;
    * Each post-baseline record is written once per category it belongs to;
    * RPTFN follows the CTCORD format where 5 is Grade 1-4 and 6 is Grade >=3;
    data adlb;
        set adlb;
        where ablfl ne 'Y';
        length rptfl $15;

        aperiod=1;
        aperiodc='Lab data tox worsened';
        rptfn=input(scan(wtoxgrl,-1,' '),??best.);

        if rptfn in (0,1,2,3,4) then
            do;
                rptfl=wtoxgrl;
                output;
            end;

        if wtoxgrl in ('Grade 1' 'Grade 2' 'Grade 3' 'Grade 4') then
            do;
                rptfl='Grade 1-4';
                rptfn=5;
                output;
            end;

        if wtoxgrl in ('Grade 3' 'Grade 4' 'Grade 5') then
            do;
                rptfl='Grade >=3';
                rptfn=6;
                output;
            end;
    run;

    * use the flag WTOXGRL for this table;
    data adlb_sub;
        set adlb;
        where &adlb_subset.;
    run;

    *******************************************************;
    *-----------------------------------------------------------------;
    *BIGN CALCULATION.;
    *-----------------------------------------------------------------;
    data adsl;
        set adsl;
        where &adsl_subset;
        trtn=&trtvar.n;
        trt=&trtvar.;
    run;

    %jm_gen_trt_fmt (jm_indsn=adsl,
        jm_intrtvar=trt);

    %jm_bign (jm_indsn=adsl,
        jm_suffix=1, 
        jm_trtvarn=trtn, 
        jm_trtfmt=trt , JM_BIGN_WHERE= &pop_flag.);

    *----------------------------------------------------------------------------------------------------------------------------------;
    * CALL SUMMARYSTAT FOR DESCRIPTIVE AND COUNTF FOR THE CATEGORICAL IN THE ORDER OF TABLE SHELL AND INCREMENT BLOCK NUMBERS;
    *----------------------------------------------------------------------------------------------------------------------------------;
    data adlb;
        set adlb_sub;
        if  Rptfl ne '' then
            dummy='Y';
        trtn=&trtvar.n;
        trt=&trtvar.;
    run;

    *** RPTFN codes are assigned above. JM_AVAL_COUNT needs the format in WORK ***;
    proc format library=work;
        value ctcord
            0='Grade 0'
            1='Grade 1'
            2='Grade 2'
            3='Grade 3'
            4='Grade 4'
            5='Grade 1-4'
            6='Grade >=3';
    run;

    **Visit level no counts **;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=dummy, 
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where=  ,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(Visit),  
        jm_block=201,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc  );

    **Visit level counts **;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=dummy, 
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where= ,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(n),  
        jm_block=202,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc  );

    **visit by Rptfn - numeric one along with a format gets 0 count display;
    %jm_aval_count (jm_indsn=adlb, 
        jm_var=Rptfn, 
        jm_fmt=ctcord.,
        jm_bign=jm_bign1, 
        jm_trtvarn=trtn, 
        jm_secondary_where= ,
        jm_cntvar=usubjid, 
        jm_aval_label=%bquote(By Visit),  
        jm_block=203,
        jm_sigd=1, 
        jm_byvar=paramn paramcd param aperiod aperiodc  );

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
                    a.paramn=b.paramn and a.aperiod=b.aperiod  and a.jm_trtvarn=b.jm_trtvarn;
    quit;

    data jm_aval_count203;
        set new203;

        if new_bign gt 0 then
            jm_aval_countc=strip(put(jm_aval_count,best.))||'/'|| strip(put(new_bign,best.))||' ('||strip(put(jm_aval_count/new_bign*100,8.1))||')';
        else jm_aval_countc=strip(put(jm_aval_count,best.));
    run;

    * from count202 drop the display of n as its use of denominator is done above for n/m;
    * no need to display;
    data jm_aval_count202;
        set jm_aval_count202;

        if jm_aval_label ne 'n';
    run;

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  SET THE DATASETS 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_aval_alldata (jm_outdsn=jm_aval_alldata1);

    data jm_aval_alldata1;
        set jm_aval_alldata1;
        where jm_Aval_label ne 'Visit';
    run;

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  TRANSPOSE THE DATASETS 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_aval_sum_trans (jm_aval_input=jm_aval_alldata1, 
        jm_aval_output=jm_aval_trans1, 
        jm_trans_by=paramn paramcd param aperiod aperiodc  jm_block grpvar jm_aval_label jm_aval_namec, 
        jm_trans_var=jm_aval_countc, 
        jm_trans_id=jm_trtvarn);

    *use the format to drive the display order;
    data jm_aval_trans1;
        set jm_aval_trans1;
        grpord = put(grpvar,  $CTCORD.);
    run;

    proc sort data=jm_aval_trans1;
        by paramn paramcd param grpord grpvar;
    run;

    data jm_Aval_trans1;
        set jm_aval_trans1;
        by paramn paramcd param grpord grpvar;

        if first.paramn then
            subord=0;
        subord+1;
        retain subord;
        jm_Aval_namec=strip(put(subord,best.));
    run;

    data jm_Aval_Trans1;
        set jm_Aval_trans1;
        by paramn paramcd param jm_aval_namec;
        output;

        if first.paramn then
            do;
                array myarr{*} $trtn:;
                do i=1 to dim(myarr);
                    myarr(i)='';
                end;

                jm_Aval_namec='0';
                output;
            end;
    run;

    proc sort data=jm_Aval_Trans1;
        by paramn jm_Aval_namec;
    run;

    data aa_jm_aval_trans1;
        set jm_aval_trans1;

        *to get parameters for display;
        jm_aval_label = strip(param);
    run;

    proc sort data=aa_jm_aval_trans1;
        by paramn paramcd param jm_Aval_namec;
    run;

    data aa_jm_aval_trans2;
        set aa_jm_aval_trans1;
        by paramn paramcd param jm_Aval_namec;

        if jm_aval_namec='0' then
            jm_aval_namec=strip(param);
        else jm_aval_namec='^{nbspace 2}'||strip(grpvar);

        if last.paramn then
            jm_aval_namec=strip(jm_Aval_namec)||'^n';
        jm_Aval_namen=_n_;
    run;

    *----------------------------------------------------------------------------------------------------------------------------------;

    *  APPLY PAGEBREAK 
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_pgbrk (jm_indsn2=aa_jm_aval_trans2, 
        jm_indsn1=, 
        jm_breakcnt=&tab_page_size., 
        jm_contopt=Y, 
        jm_groupopt=Y, 
        jm_outdsn=aa_jm_aval_allreport1,JM_FCOL_WIDTH=55);

    data jm_aval_allreport;
        set aa_jm_aval_allreport1;
        array __t{*} trtn:;
        do i=1 to dim(__t);
            if grpvar ne "visit" and index(__t{i},"(100.0)") then
                __t{i}=tranwrd(__t{i},"(100.0)","(100)");

            if grpvar ne "visit" and index(__t{i},"(0.0)") then
                __t{i}=tranwrd(__t{i},"(0.0)","(0)");

            if jm_aval_namec ne param and __t{i} in ("",".") then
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
    %let _default_box =Parameter^{newline}^{nbspace 2}Worst CTCAE Grade,^{nbspace 2}n/m (%);
    %let _default_boxx=Parameter^{newline}^{nbspace 2}Worst CTCAE Grade,^{nbspace 2}n/m (%);

    %jm_aval_report (jm_indsn=jm_aval_allreport, 
        jm_bigndsn=jm_bign1, 
        jm_spanheadopt=Y, 
        jm_indentopt=N, 
        jm_breakopt=N, 
        jm_breakvar=,
        jm_byvar=);

    *----------------------------------------------------------------------------------------------------------------------------------;
    *ODS CLOSE- CLOSES RTF DESTINATION;
    *----------------------------------------------------------------------------------------------------------------------------------;
    %jm_odsclose;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set jm_aval_allreport;
        keep jm_block jm_aval_label jm_aval_namec  trt: ;
    run;

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END; 

%mend;

%t_lab_ctcae_002;
