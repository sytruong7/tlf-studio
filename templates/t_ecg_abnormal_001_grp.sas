/****************************************************************************************************************************
 * STUDY DRUG     : Global Template Programs/Macros  
 * PROTOCOL NO    : Global    
 * PROGRAMMER     : Contributor  
 * DATE CREATED   : 9/25/2022
 * PROGRAM NAME   : t_ecg_abnormal_001_grp.sas
 * DESCRIPTION    : Template program to create "Summary of Subjects with Markedly Abnormal 
 *                   12-Lead Electrocardiogram Values by [Subgroup]" Table
 * DATA SETS USED : ADSL, ADEG
 * Parameter      : TRTVAR          - Treatment Variable Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *                  ADSL_SUBSET     - ADSL subset condition to be used. ex: &trtvar.N in (1,2,3,4) and saffl = "Y"
 *                  ADEG_SUBSET     - ADEG subset condition to be used. ex: saffl = "Y" and 
 *                                    paramcd in ("EGHRMN" "PRAG" "QRSAG" "QTCFAG") and trtpn>. and chg>.)
 *                  SUBGRPVAR       - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *                  SUBGRPVAR_FMT   - Subgroup variable format. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *                  RPTFLG          - To generate abnormal categories in jm_tlf_pre macro ex: HR Criteria < 60 bpm
 *                  TAB_PAGE_SIZE   - The position count used to break page ex: 17 
 *                  REP_SUFFIX (OPT) - Value for JM_OUT_NUMBER parameter of JM_TF macro call(when JM_TOCVER = 2 (version 2 TOC layout)
 *                                     which specifies a distinct identification number corresponding to the Suffix column of the TOC. 
 *                                     Ex: 1 or 2 or 3 or 4
 *                  POP_FLAG (OPT)   - Value for JM_WHERE parameter of JM_BIGN macro call that defines Sub-setting criteria 
 *                                     (sub- setting criteria without IF /WHERE clause and start without "("). 
 *                                      Ex: %bquote(saffl = "Y") 
 *                  HASHBYVAR1_LABEL (OPT) - Pretext value for first by variable (#BYVAR1) in group or byline tables. EX: Race or Ethnicity or Visit
****************************************************************************************************************************
PROGRAM MODIFICATION LOG
*****************************************************************************************************************************
Programmer  : Contributor
Date        : 04/08/2023 
Description : 1. Macrotized the program and moved processing of data to jm_tlf_pre macro
              2. Added a macro variable rptflg using which the table layout is generated
*****************************************************************************************************************************/

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

%macro t_ecg_abnormal_001_grp(
          trtvar          = blmedgr,
          adsl_subset     = %str(blmedgrn not in(. 999) and saffl = "Y"),
          adeg_subset     = %str(saffl = "Y" and paramcd in ("EGHRMN" "PRAG" "QRSAG" "QTCFAG") and chg > .),
          subgrpvar       = region1,
          rptflg          = inter_avalc,
          tab_page_size   = 17,
          rep_suffix      =, 
          hashbyvar1_label = Region, 
          pop_flag = 
          );

    *** Include the tlf defaults for the population and datasets
    *** Update any defaults as required for the table;

    %jm_tlf_pre(dtnames = adsl adeg);
    *** TLF Studio requires: aperiod aperiodc avisitn avisit inter_avalc ***;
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

    *** Inter_avalc is created in adeg and used for this reporting;

    data adeg;
       set adeg;
       where &adeg_subset.;
       trtn  = &trtvar.n;
       trt   = &trtvar.;
       dummy = "Y";                            
       output;                             
       trtn  = 99;                             
       trt   = "Total";                            
       output;
    run;

    proc sort data = adeg;                             
       by studyid usubjid trtn trt;                             
       where trtn ne .;                             
    run;  

  *** Create TARGET dataset by combing the Working datasets;
 
   data target;                             
      merge adsl(in= a) 
            adeg (in= b);                             
      by studyid usubjid trtn trt;                             
      if a;                             
   run;                             

   *** Create formats for Treatment variables;                             

    %jm_gen_trt_fmt(
       jm_indsn    = adsl,
       jm_intrtvar = trt);

   *** Create JM_BIGN(n) by calling JM_BIGN macro;                      

    %jm_bign(
       jm_indsn   = adsl,
       jm_suffix  = 1, 
       jm_trtvarn = trtn, 
       jm_trtfmt  = trt,
       jm_subgrp  = &subgrpvar., JM_BIGN_WHERE= &pop_flag.);                  

    *** Call summarystat for descriptive and countf for the categorical in the order of table shell and increment block numbers
    *** Visit level no counts;

    %jm_aval_count (
       jm_indsn      = target, 
       jm_var        = dummy, 
       jm_bign       = jm_bign1, 
       jm_trtvarn    = trtn,
       jm_cntvar     = usubjid, 
       jm_aval_label = %bquote(Visit),
       jm_subgrp     = &subgrpvar.,   
       jm_block      = 201,
       jm_sigd       = 1, 
       jm_byvar      = aperiod aperiodc avisitn avisit &rptflg.);

    *** Visit level counts;

    %jm_aval_count(
       jm_indsn      = target, 
       jm_var        = dummy, 
       jm_bign       = jm_bign1, 
       jm_trtvarn    = trtn, 
       jm_cntvar     = usubjid, 
       jm_aval_label = %bquote(Any criteria met),
       jm_subgrp     = &subgrpvar.,   
       jm_block      = 202,
       jm_sigd       = 1, 
       jm_byvar      = aperiod aperiodc avisitn avisit &rptflg.);

    *** Visit by AVALC counts;

    %jm_aval_count(
       jm_indsn      = target, 
       jm_var        = &rptflg., 
       jm_bign       = jm_bign1, 
       jm_trtvarn    = trtn,
       jm_cntvar     = usubjid, 
       jm_aval_label = %bquote(By Visit),
       jm_subgrp     = &subgrpvar.,   
       jm_block      = 203,
       jm_sigd       = 1, 
       jm_byvar      = aperiod aperiodc avisitn avisit &rptflg.);

    *** Remove counts from VISIT;

    data jm_aval_count201;
       length grpvar $200;
       set jm_aval_count201;
       jm_aval_count  = .;
       jm_aval_countc = "";
       grpvar         = "visit";
    run;

    *** Remove percentages at VISIT level;

    data jm_aval_count202;
       length grpvar $200;
       set jm_aval_count202;
       jm_aval_countc = strip(put(jm_aval_count, best.));
       grpvar         = "Any criteria met";
    run;

    *** Use Visit level n as denominator for visit/AVAL;

    proc sql noprint;
        create table new203 as 
            select a.*,
                   b.jm_aval_count as new_bign
                from jm_aval_count203 as a 
                    left join jm_aval_count202 as b on
                    a.&subgrpvar. = b.&subgrpvar. and 
                    a.aperiod     = b.aperiod     and 
                    a.avisitn     = b.avisitn     and 
                    a.&rptflg.    = b.&rptflg.    and 
                    a.jm_trtvarn  = b.jm_trtvarn;
    quit;

    data jm_aval_count203;
        set new203;
        if new_bign gt 0 then
             jm_aval_countc=strip(put(jm_aval_count, best.))||"/"||strip(put(new_bign, best.))||" ("||strip(put(jm_aval_count/new_bign*100, 8.1))||")";
        else jm_aval_countc=strip(put(jm_aval_count, best.));
    run;

    *** Proc template code for style element;

    %jm_templates;

    *** Set the datasets;

    %jm_aval_alldata(
       jm_outdsn = jm_aval_alldata, 
       jm_bign   = jm_bign1);

    *** Transpose the datasets;

    %jm_aval_sum_trans(
       jm_aval_input  = jm_aval_alldata, 
       jm_aval_output = jm_aval_trans1, 
       jm_trans_by    = aperiod aperiodc avisitn avisit &rptflg. jm_block grpvar jm_aval_label jm_aval_namec, 
       jm_trans_var   = jm_aval_countc,
       jm_trans_id    = jm_trtvarn);

    * Apply pagebreak;

    %jm_pgbrk(
       jm_indsn1   = jm_aval_trans1, 
       jm_breakcnt = &tab_page_size., 
       jm_contopt  = N, 
       jm_groupopt = Y, 
       jm_outdsn   = jm_aval_allreport1,JM_FCOL_WIDTH=55);

    proc sort data = jm_aval_allreport1(drop = first_len pref_len n_strings string_num i to_be_deleted max_str_num);
       by &subgrpvar. aperiod aperiodc avisitn avisit &rptflg. jm_block grpvar;
       where groupvar ne "";
    run;

    data jm_aval_allreport2;
       set jm_aval_allreport1;
       by &subgrpvar. aperiod aperiodc avisitn avisit &rptflg. jm_block grpvar;
       org_block     = jm_block;
       jm_aval_label = strip(aperiodc);
       jm_block      = catx(".",put(aperiod,z3.),put(avisitn,z3.));

       if org_block="201" then do;
          jm_aval_namec = "^{nbspace 2}"||strip(avisit);
          jm_aval_namen = 0;
          end;

       else if org_block = "202" then do;
          jm_aval_namec  = "^{nbspace 4}Any criteria met";
          jm_aval_namen  = 1;
          end;

       else do;
          jm_aval_namec = "^{nbspace 4}"||strip(grpvar);
          jm_aval_namen = 2;
          end;
    run;

    data target;
       set jm_aval_allreport2;
       array __t{*} trtn:;
        do i=1 to dim(__t);
            if index(__t{i}, "(100.0)") then
                __t{i} = tranwrd(__t{i}, "(100.0)", "(100)");

            if grpvar ne "visit" and __t{i} = "" then
                __t{i} = "0";
        end;
    run;
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

    *** ODS open- opens rtf destination;

    %jm_odsopen(
       jm_outreport    = , 
       jm_bodytitleopt = 0, 
       jm_style        = tlfstyle, 
       jm_pointsize    = );

    ods escapechar = "^";
    title%eval(&lasttitlenum. + 1) j = l "&hashbyvar1_label.: #byval(&subgrpvar.)";

    *** Report- proc report module;

    %let _default_box       = Study Period^{newline}^{nbspace 2}Visit^{newline}^{nbspace 4}MAV Criteria, n/m (%);
    %let _default_boxx      = Study Period^{newline}^{nbspace 2}Visit^{newline}^{nbspace 4}MAV Criteria, n/m (%);
    %let _default_span_head = ;

    %jm_aval_report(
       jm_indsn       = target, 
       jm_bigndsn     = jm_bign1, 
       jm_spanheadopt = Y, 
       jm_indentopt   = N, 
       jm_breakopt    = Y, 
       jm_breakvar    = jm_aval_label,
       jm_cellwidth   = 1.5in);

    *** ODS close- closes rtf destination;

    %jm_odsclose;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set target;
        keep jm_block jm_aval_label jm_aval_namec  trt: ;
    run; 

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END;

%mend t_ecg_abnormal_001_grp;

%t_ecg_abnormal_001_grp;