 /*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      08/29/2022
 * PROGRAM NAME:      t_ae_overall_001_grp.sas
 * DESCRIPTION:       Template program to create "Overall Summary of Treatment-Emergent Adverse Events by [Subgroup]" Table
 * DATA SETS USED:    
 * Parameter: TRTVAR           - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE    - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            SUBGRPVAR        - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *            SUBGRPVAR_FMT    - Subgroup variable FORMAT. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *            ADSL_SUBSET      - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL = "Y"
 *            ADAE_SUBSET      - ADAE subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL = "Y" and 
 *                               TRTEMFL = "Y" and PLBFL ne "Y"
 *            REP_SUFFIX (OPT) - Value for JM_OUT_NUMBER parameter of JM_TF macro call(when JM_TOCVER  =  2 (version 2 TOC layout)
 *                               which specifies a distinct identification number corresponding to the Suffix column of TOC. Ex: 1 or 2 or 3 or 4
 *            POP_FLAG (OPT)   - Value for JM_WHERE parameter of JM_BIGN macro call that defines Sub-setting criteria 
 *                               (sub- setting criteria without IF /WHERE clause and start without "("). Ex: %bquote(saffl = "Y")
 *            HASHBYVAR1_LABEL (OPT) - Pretext value for first by variable (#BYVAR1) in group or byline tables. EX: Race or Ethnicity or Visit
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

data row_meta;
    infile datalines dlm = ',' dsd;
        length row_text $200 row_var row_fmt $20;
            input row_block row_text row_var row_fmt row_label_line$ row_indent row_pageno; 
datalines;
    1,Participants with at least one,,,Y,,1
    1,TEAE,TRTEMFL,,,2,1
    1,Serious TEAE,AESER,,,2,1
    1,Grade 3-5 serious TEAE,AESER,,,2,1
    1,Treatment-related TEAE,AREL,,,2,1
    1,Serious treatment-related TEAE,AESER,,,2,1
    1,Grade 3-5 Serious treatment-related TEAE,AESER,,,2,1
    2,Maximum severity of TEAE,maxgr_pt,aetoxgr,Y,,1
    2,Maximum severity of treatment-related TEAE,maxgr_rel,aetoxgr,Y,,2
    3,Participants with at least one TEAE leading to ,,,Y,,2
    3,Study treatment discontinuation,AEACN,,,2,2
    3,Study treatment interruption,AEACN,,,2,2
    3,Study treatment reduction,AEACN,,,2,2
    3,Study treatment increase,AEACN,,,2,2
    4,Participants with at least one TEAE outcome of,,,Y,,3
    4,Not recovered or recovering/resolving,AE_R1,,,2,3
    4,Not recovered,AE_R2,,,2,3
    4,Recovering/resolving,AE_R3,,,2,3
    5,Participants with a fatal TEAE,AESDTH,,,,3
;
run;

data row_meta;
    set row_meta;
        block_num = _n_;
run;

%macro t_ae_overall_001_grp(trtvar           = blmedgr,
                            tab_page_size    = 12,
                            subgrpvar        = sexn,
                            subgrpvar_fmt    = sex,
                            adsl_subset      = %str(&trtvar.n in (1 2 3 4) and saffl = "Y"),
                            adae_subset      = %str(&trtvar.n in (1 2 3 4) and saffl = "Y" and trtemfl = "Y" and plbfl ne "Y"),
                            rep_suffix       =, 
                            hashbyvar1_label = sex, 
                            pop_flag         = %bquote(saffl  =  "Y"));
 

    *** CALL PRE-PROCESSING MACRO ***;
 
    %JM_TLF_PRE(dtnames = adsl adae);

    data _null_;
        tab_box         = "Total Number, n (%)";
        tab_span_header = "Baseline Medication Group";

    *** CREATE GLOBAL MACRO PARAMETERS FOR _DEFAULT_BOX & _DEFAULT_SPAN_HEAD ***;

            call symputx("_DEFAULT_BOX",       strip(tranwrd(tab_box, '|','|  ')),'g');
            call symputx("_DEFAULT_BOXX",      strip(tranwrd(tab_box, '|','|  ')),'g');
            call symputx("_DEFAULT_SPAN_HEAD", strip(tab_span_header));
        run;

    *** CREATE TOTAL TREATMENT COLUMN AS WELL. TOTAL TREATMENT NUMBER IS SET TO 99 ***;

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

    *** CREATE A MACRO VARIABLE FOR STORING ADAE DATASET NAME FROM THE LIST OF DATASETS ***;

    data adae;
        set adae;
            where &adae_subset.;
                trtn = &trtvar.n;
                trt  = &trtvar.;
                    output;
                        trtn = 99;
                        trt  = "Total";
                            output;
    run;

    proc sort data = adae;
        by studyid usubjid trtn trt;
            where trtn ne .;
    run;

    *** CREATE TARGET DATASET BY COMBING THE WORKING DATASETS ***;

    data target;
        merge adsl(in = a)
              adae(in = b);
            by studyid usubjid trtn trt;
                if a;
    format &subgrpvar. &subgrpvar_fmt..;
    run;

    *** CREATE TREATMENT FORMATS FOR REPORTING ***;

    %JM_GEN_TRT_FMT(jm_indsn    = target,
                    jm_intrtvar = trt);

    *** CREATE JM_BIGN(N) BY CALLING JM_BIGN MACRO. ***;

    %JM_BIGN(jm_indsn      = target,
             jm_cntvar     = usubjid,
             jm_trtvarn    = trtn,
             jm_trtfmt     = trt,
             jm_bign_where = &pop_flag.,
             jm_suffix     = 1,
             jm_subgrp     = &subgrpvar.);

    proc sql noprint;
        select distinct "trtn"||strip(put(jm_trtvarn, best.)), 
               count(distinct jm_trtvarn) into: bign_trtlist separated by ' ', : bign_ntrt
            from jm_bign1;

        select distinct "trtn"||strip(put(jm_trtvarn,best.)) into: trtlist_nototal separated by ' '
            from jm_bign1
                where trtn ne 99;

        select distinct "trtn"||strip(put(jm_trtvarn,best.)) into: trtlist_total separated by ' '
            from jm_bign1
                where trtn eq 99;
    quit;

    %let _default_span_head = (("^R'\brdrb\brdrs\brdrw4 ' &_default_span_head." &trtlist_nototal. )  &trtlist_total.);


    %JM_AVAL_COUNT(jm_indsn           = target,
                   jm_cntvar          = usubjid,
                   jm_bign            = jm_bign1,
                   jm_secondary_where = trtemfl = "Y",
                   jm_var             = trtemfl,
                   jm_aval_label      = teae,
                   jm_block           = 102,
                   jm_trtvarn         = trtn,
                   jm_subgrp          = &subgrpvar.);

    proc sql noprint;
        select * from jm_aval_count102;
    quit;

    %if &sqlobs. gt 0 %then 
        %do;
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AESER  = "Y",
                           jm_var             = AESER,
                           jm_aval_label      = Serious TEAE,
                           jm_block           = 103,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AESER  = "Y" and aetoxgrn ge 3,
                           jm_var             = AESER,
                           jm_aval_label      = Grade 3-5 serious TEAE,
                           jm_block           = 104,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = upcase(AREL)  = "RELATED",
                           jm_var             = AREL,
                           jm_aval_label      = Treatment-related TEAE,
                           jm_block           = 105,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AESER  = "Y" and upcase(AREL)  = "RELATED",
                           jm_var             = AESER,
                           jm_aval_label      = Serious treatment-related TEAE,
                           jm_block           = 106,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AESER  = "Y" and upcase(AREL)  = "RELATED" and aetoxgrn ge 3,
                           jm_var             = AESER,
                           jm_aval_label      = Grade 3-5 Serious treatment-related TEAE,
                           jm_block           = 107,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = maxgr_pt ne .,
                           jm_var             = maxgr_pt,
                           jm_fmt = aetoxgr.,
                           jm_aval_label      = Maximum severity of TEAE,
                           jm_block           = 108,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = maxgr_rel ne . And upcase(AREL)  = "RELATED",
                           jm_var             = maxgr_rel,
                           jm_fmt = aetoxgr.,
                           jm_aval_label      = Maximum severity of treatment-related TEAE,
                           jm_block           = 109,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AEACN  = "DRUG WITHDRAWN",
                           jm_var             = AEACN,
                           jm_aval_label      = Study treatment discontinuation,
                           jm_block           = 111,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AEACN  = "DRUG INTERRUPTED",
                           jm_var             = AEACN,
                           jm_aval_label      = Study treatment interruption,
                           jm_block           = 112,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               

            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AEACN  = "DOSE REDUCED",
                           jm_var             = AEACN,
                           jm_aval_label      = Study treatment reduction,
                           jm_block           = 113,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AEACN  = "DOSE INCREASED",
                           jm_var             = AEACN,
                           jm_aval_label      = Study treatment increase,
                           jm_block           = 114,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AE_R1  = "Y",
                           jm_var             = AE_R1,
                           jm_aval_label      = Not recovered or recovering/resolving,
                           jm_block           = 116,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AE_R2  = "Y",
                           jm_var             = AE_R2,
                           jm_aval_label      = Not recovered,
                           jm_block           = 117,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = AE_R3  = "Y",
                           jm_var             = AE_R3,
                           jm_aval_label      = Recovering/resolving,
                           jm_block           = 118,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);
               
            %JM_AVAL_COUNT(jm_indsn           = target,
                           jm_cntvar          = usubjid,
                           jm_bign            = jm_bign1,
                           jm_secondary_where = aesdth = "Y",
                           jm_var             = AESDTH,
                           jm_aval_label      = Participants with a fatal TEAE,
                           jm_block           = 119,
                           jm_trtvarn         = trtn,
                           jm_subgrp          = &subgrpvar.);*/
               
            *** SET THE DATASETS ***;

            %JM_AVAL_ALLDATA(jm_outdsn = jm_aval_alldata1,
                             jm_bign   =,
                             jm_grpvar = grpvar);

            *** TRANSPOSE THE DATASETS ***;

            %JM_AVAL_SUM_TRANS(jm_aval_input  = jm_aval_alldata1(where = (jm_type = "COUNT")),
                               jm_aval_output = jm_aval_trans2,
                               jm_trans_by    = jm_block jm_aval_label jm_aval_namec,
                               jm_trans_var   = colval,
                               jm_trans_id    = jm_trtvarn);

            *** FORMAT THE DATASET FOR INDENTATION AND SORTING ***;

            proc sql noprint;
                create table row_meta1 as
                    select a.*,b.&subgrpvar.
                        from row_meta as a,(select distinct &subgrpvar. from target where &subgrpvar. is not missing) as b
                            order by b.&subgrpvar.,a.block_num;
            quit;

            data jm_aval_trans2;
                set jm_aval_trans2;
                    rec_num   = _n_;
                    block_num = input(jm_block, best.) - 100;
                        %do i = 1 %to &bign_ntrt.;
                            if %scan(&bign_trtlist., &i., " ") eq '' then %scan(&bign_trtlist., &i., " ") = "0";
                        %end;
            run;

            proc sort data = jm_aval_trans2;
                by &subgrpvar. block_num jm_block rec_num;
            run;

            data jm_aval_trans2;
                length jm_aval_namec jm_aval_label $2000;
                    merge jm_aval_trans2 row_meta1;
                        by &subgrpvar. block_num;
                            if lowcase(row_summary) eq "summ"                     then delete;
                            if row_label_line = "Y" and row_text ne jm_aval_label then jm_aval_label = row_text;
 
                            if row_var eq "" or (row_var ne "" and jm_aval_label eq "") then
                                do;
                                    jm_block      = strip(put(100 + block_num, best.));
                                    jm_aval_label = strip(row_text);
                                    jm_aval_namec = jm_aval_label;
                                end;
 
            if row_label_line ne "Y" and row_text ne "" then jm_aval_namec = jm_aval_label;
 
            array mytrtarr{*} $ trtn:;
                do i = 1 to dim(mytrtarr);
                    if row_var ne '' and mytrtarr(i) = ''                               then mytrtarr(i) = "0";
                    if row_pct        = "N"                                             then mytrtarr(i) = strip(scan(mytrtarr(i), 1, "("));
                    if row_total_only = "Y" and lowcase(vname(mytrtarr(i))) ne "trtn99" then
                        do;
                            mytrtarr(i) = '';
                            _name_      = " ";
                            _type_      = " ";
                        end;
                end;
 
            if row_fmt ne "" then
                do;
                    jm_aval_namen = input(strip(scan(compbl(jm_aval_namec), 1, ":")),best.);
                    jm_aval_namec = strip(scan(compbl(jm_aval_namec), 2, ":"));
                end;
            run;

            proc sort data = jm_aval_trans2;
                by &subgrpvar. block_num rec_num;
            run;

            data jm_aval_trans2;
                set jm_aval_trans2;
                    by &subgrpvar. block_num rec_num;
                        indent_vtype = vtype(row_indent);
                                 if row_indent not in(.,0) and row_label_line ne "Y"                   then jm_aval_namec="^{nbspace "  ||strip(put(row_indent    , best.))||"}"||strip(jm_aval_namec);
                            else if row_indent not in(.,0) and row_label_line eq "Y"                   then jm_aval_namec="^{nbspace "  ||strip(put(row_indent + 2, best.))||"}"||strip(jm_aval_namec);
                            else if row_indent     in(.,0) and row_label_line eq "Y" and row_var ne "" then jm_aval_namec="^{nbspace 2}"||strip(jm_aval_namec);
                                output;
 
                        array mytrtarr{*} $ trtn:;
 
                        if first.block_num and row_var ne '' and row_label_line = "Y" then
                            do;
                                jm_aval_namen = 0;
                                jm_aval_namec = jm_aval_label;
 
                                if row_indent not in ("" "0") and row_label_line eq "Y" then
                                    jm_aval_namec = "^{nbspace "||strip(row_indent)||"}"||strip(jm_aval_namec);
                                rec_num = 0;
 
                                do i = 1 to dim(mytrtarr);
                                    mytrtarr(i) = '';
                                    _name_      = " ";
                                    _type_      = " ";
                                end;
                                    output;
                            end;
            drop i;
            run;

            %global ae_rep_sort_var;

                proc sort data = jm_aval_trans2;
                    by &subgrpvar. row_block block_num jm_block rec_num jm_aval_namen;
                run;
 
            %let _default_byvars = &subgrpvar.;

            *** APPLY PAGEBREAK ***;
 
            %JM_PGBRK(jm_indsn1     =,
                      jm_indsn2     = jm_aval_trans2,
                      jm_breakcnt   = &tab_page_size.,
                      jm_contopt    =,
                      jm_groupopt   = Y,
                      jm_outdsn     = jm_aval_allreport1,
                      jm_reptype    = Table,
                      jm_fcol_width = 55);

            data jm_aval_allreport1;
                set jm_aval_allreport1;
                    pageno = ceil(_n_/&tab_page_size.);
            run;

            data jm_aval_allreport1;
                set jm_aval_allreport1;
                    if pageno = . then pageno = 0;
                        if row_pageno ne . then pageno = row_pageno;
            run;

            proc sort data = jm_aval_allreport1;
                by &subgrpvar. pageno row_block block_num jm_block rec_num jm_aval_namen;
            run;

            data jm_aval_allreport1;
                set jm_aval_allreport1;
                    by &subgrpvar. pageno row_block block_num jm_block rec_num jm_aval_namen;
                        if last.row_block and last.pageno ne 1 and row_var ne "" then jm_aval_namec=strip(jm_aval_namec)||"^n";
            run;
    %end;

    %else %do;

        data _null_;
            set jm_bign1 end = eos;
                length trttxt $100;
                    if _n_ = 1 then trttxt =                "trtn"||strip(put(jm_trtvarn,best.))||"='';";
                    else            trttxt = strip(trttxt)||"trtn"||strip(put(jm_trtvarn,best.))||"='';";
                        retain trttxt;
                            if eos then call symputx("trtimp", strip(trttxt));
        run;

        data dummy;
            _type_         = "FREQ";
            jm_aval_namec  = "No data to report";
            jm_aval_label  = "No data to report";
            jm_block       = "100";
            jm_aval_countc = "";
            pageno         = 1;
            &trtimp.;
        run;

        proc sql noprint;
            create table jm_aval_allreport1 as
                select a.*, b.*
                    from (select distinct &subgrpvar. from jm_bign1) as a, dummy as b;
        quit;

    %end;

    *** TITLE AND FOOTNOTES ***;

    %JM_TF (jm_infile             = &tocpath.,
            jm_prog_name          = %jm_get_pgmname,
            jm_produce_statements = Y,
            jm_tocver             = &tocver.,
            jm_out_number         = &rep_suffix.);

    *** DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION ***;

    %JM_DATAPREP;

    *** OPEN RTF DESTINATION ***;
 
    %JM_ODSOPEN(jm_outreport    =,
                jm_pointsize    =,
                jm_odstype      = rtf,
                jm_style        = TLFSTYLE,
                jm_bodytitleopt = 0);                   

    *** APPLY PROC TEMPLATE CODE FOR SETTING STYLE ELEMENTS ***;

    %JM_TEMPLATES;

    *** ADD TITLE FOR SUB GROUP VARIABLE REGION ***;

    options nobyline;

    title%eval(&lasttitlenum. + 1) j = l "&hashbyvar1_label.: #BYVAL(&subgrpvar.)";

    *** REPORT- PROC REPORT MODULE ***;
 
    %JM_AVAL_REPORT(jm_indsn       = jm_aval_allreport1,
                    jm_bigndsn     = jm_bign1,
                    jm_col2var     =,
                    jm_breakvar    = pageno,
                    jm_breakopt    = N,
                    jm_indentopt   = N,
                    jm_grouplabel  =,
                    jm_cellwidth   =,
                    jm_trtwidth    =,
                    jm_spanheadopt = Y,
                    jm_byvar       =,
                    jm_reptype     = Table);

    *** ODS CLOSE- CLOSES RTF DESTINATION ***;                             

    %JM_ODSCLOSE(jm_odstype = rtf);

    *** OUTPUT REPORTING DATASET ***;

    data tlfdata.&valoutnm.;
        set jm_aval_allreport1;
            keep jm_block jm_aval_label jm_aval_namec trt: ;
    run;

    *** DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES ***;

    %JM_DEL_DT_END;

%mend t_ae_overall_001_grp;

%t_ae_overall_001_grp;
