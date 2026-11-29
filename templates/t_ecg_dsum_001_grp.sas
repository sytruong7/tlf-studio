/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      9/25/2022
 * PROGRAM NAME:      t_ecg_dsum_001_grp.sas
 * DESCRIPTION:       Template program to create "Summary of 12-Lead Electrocardiogram Parameters by [Subgroup]" Table
 * DATA SETS USED:    ADSL, ADEG
 * Parameter: TRTVAR              - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADSL_SUBSET         - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL = "Y"
 *            ADEG_SUBSET         - ADEG subset condition to be used. ex: EGCAT = "INTERVAL" AND anl01fl = "Y"
 *            ADEG_BYVARS         - All by variables to be used for JM_AVAL_SUM including param 
 *                                  ex: ADEG_BYVARS = paramn paramcd param aperiod aperiodc avisitn avisit. 
 *                                  Remove APERIOD if the summary is by visit only.
 *            NUM_AVISIT_PER_PAGE - Number of AVISITs to be displayed per page
 *            SUBGRPVAR           - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *            SUBGRPVAR_FMT       - Subgroup variable FORMAT. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *            _DEFAULT_BYVARS     - Keep it fixed PARAMN PARAMCD PARAM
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

%macro t_ecg_dsum_001_grp(
          trtvar              = blmedgr,
          adsl_subset         = %str(&trtvar.n in (1,2,3,4) and saffl = "Y" and sexn ne .),
          adeg_subset         = %str(&trtvar.n in (1,2,3,4) and saffl = "Y" and aperiod ne . and avisitn ne . and anl01fl = "Y" and aval ne .), 
          adeg_byvars         = %str(paramn paramcd param aperiod aperiodc avisitn avisit sexn),
          num_avisit_per_page = 3,
          subgrpvar           = sexn,
          subgrpvar_fmt       = sex,
          rep_suffix          = , 
          hashbyvar1_label = Sex, 
          hashbyvar2_label = Parameter, 
          pop_flag = 
          );

    %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 and %index(%lowcase(&adeg_byvars.), avisit) gt 0 %then
        %let summstat_indent = 4;

    %else %if %index(%lowcase(&adeg_byvars.), aperiod) eq 0 and %index(%lowcase(&adeg_byvars.), avisit) gt 0 %then
        %let summstat_indent = 2;

    *** Call pre-processing macro;

    %jm_tlf_pre(dtnames = adsl adeg);

    *** Create total treatment column as well. total treatment number is set to 99;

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

    data adeg;
       set adeg;
       where &adeg_subset.;
       if aval ne . or avalc ne "" then dummy = "Y";
       trtn = &trtvar.n;
       trt  = &trtvar.;
       output;
       trtn = 99;
       trt  = "Total";
       output;
    run;

    proc sort data = adeg;
       by studyid usubjid trtn trt;
       where trtn ne .;
    run;

    data target;
       merge adsl(in =  a) 
             adeg (in =  b);
       by studyid usubjid trtn trt;

       if a and b;
    format &subgrpvar. &subgrpvar_fmt..;
    run;

    %jm_gen_trt_fmt(jm_indsn = adsl, jm_intrtvar = trt);

    %jm_bign(
       jm_indsn   = adsl,
       jm_cntvar  = usubjid,
       jm_trtvarn = trtn,
       jm_trtfmt  = trt,
       jm_suffix  = 1, 
       jm_subgrp  = &subgrpvar., JM_BIGN_WHERE= &pop_flag.);

    *** Visit by AVALC counts;

    %jm_aval_sum (
       jm_indsn      = target, 
       jm_var        = aval, 
       jm_bign       = jm_bign1, 
       jm_trtvarn    = trtn,
       jm_aval_label = %bquote(Observed Value), 
       jm_block      = 101, 
       jm_sigd       = 1, 
       jm_byvar      = &adeg_byvars.);

    *** Apply PROC TEMPLATE code for setting style elements;

    %jm_templates(jm_pointsize =);

    *** Set the datasets;
 
   %jm_aval_alldata(jm_outdsn = jm_aval_alldata1);

    *** Transpose the datasets;

    %jm_aval_sum_trans(
       jm_aval_input  = jm_aval_alldata1(where = (jm_type = "SUMMARY")),
       jm_aval_output = jm_aval_trans1, 
       jm_trans_by    = &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namec, 
       jm_trans_var   = JM_NC JM_MEANSTDC JM_MEDIANC JM_Q1C_Q3C JM_RANGEC,
       jm_trans_id    = jm_trtvarn);

    data jm_aval_trans1;
       set jm_aval_trans1;
       jm_aval_namen = _n_;
    run;

    proc sort data = jm_aval_trans1;
       by &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
    run;

    data jm_aval_trans2;
       set jm_aval_trans1;
       by &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
       jm_aval_namec = "^{nbspace &summstat_indent.}"||strip(jm_aval_namec);

       if last.avisitn then jm_aval_namec = strip(jm_aval_namec)||"^n";
       output;

       %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
          if first.aperiod then do;
             jm_aval_namen = 0;
             jm_aval_namec = strip(aperiodc);
             addrec        = "Y";
             output;
          end;
      %end;

       if first.avisitn then do;
          jm_aval_namen = 0.5;
          jm_aval_namec = "^{nbspace %eval(&summstat_indent. -2)}"||strip(avisit);
          addrec        = "Y";
          output;
       end;
    run;

    proc sort data = jm_aval_trans2;
       by &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
    run;

    data jm_aval_trans3;
       set jm_aval_trans2;
       by &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
       array myarr{*} $ trtn:;
       do i = 1 to dim(myarr);
           if addrec = "Y" then myarr(i) = "";
       end;
       drop i;

       %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
          jm_block      = strip(put(aperiod, z3.));
          jm_aval_label = strip(aperiodc);
       %end;
       %else %do;
          jm_block      = strip(put(avisitn, z4.));
          jm_aval_label = strip(avisit);
       %end;
    run;

    proc sql noprint;
       create table avisit_ord as
           select distinct &subgrpvar., paramn,
 
           %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
              aperiod,
           %end;
       avisitn

       from jm_aval_trans3
           order by &subgrpvar., paramn, 

           %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
               aperiod,
           %end;
       avisitn;
    quit;

    data avisit_ord;
       set avisit_ord;
       by &subgrpvar. paramn
 
       %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
          aperiod
       %end;
       avisitn;

       retain param_ord 0 avisit_ord 0;

       if first.paramn then param_ord + 1;
       retain param_ord;

       if first.paramn then avisit_ord = 0;
                            avisit_ord = avisit_ord + 1;
       retain avisit_ord;
    run;

    data avisit_ord;
       set avisit_ord;
       avisit_ord1 = param_ord + ceil(avisit_ord/&num_avisit_per_page.)/10;
       drop avisit_ord;
       rename avisit_ord1 = avisit_ord;
    run;

    proc sql noprint;
        create table jm_aval_trans4 as
            select a.*,b.avisit_ord
                from jm_aval_trans3 as a 
                left join 
                     avisit_ord as b
                on 
                a.&subgrpvar. = b.&subgrpvar. and 
                a.paramn      = b.paramn 
                %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
                and a.aperiod = b.aperiod
                %end;
                and a.avisitn = b.avisitn;
    quit;

    proc sort data = jm_aval_trans4;
       by &subgrpvar. &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
    run;

    *** Apply pagebreak;

    %jm_pgbrk(
       jm_indsn1   = jm_aval_trans4,
       jm_breakcnt = 13, 
       jm_contopt  = N, 
       jm_groupopt = N, 
       jm_outdsn   = jm_aval_allreport1,JM_FCOL_WIDTH=55);

    data jm_aval_allreport1;
       set jm_aval_allreport1;
       pageno = avisit_ord;
       array myarr{*} $ trtn:;
          do i = 1 to dim(myarr);
              if _name_   = "JM_NC" and addrec ne "Y" and myarr(i) = "" then
                 myarr(i) = "0";
          end;
       drop i;
    run;

    proc sort data = jm_aval_allreport1;
       by &subgrpvar. pageno &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
    run;

    data jm_aval_allreport1;
       set jm_aval_allreport1;
       by &subgrpvar. pageno &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
       _type_ = "";
       output;

       %if %index(%lowcase(&adeg_byvars.), aperiod) gt 0 %then %do;
          if first.pageno and jm_aval_namec ne aperiodc then do;
             jm_aval_namen = -1;
             jm_aval_namec = strip(aperiodc)||" (Continued)";
             output;
          end;
       %end;
    run;

    proc sort data = jm_aval_allreport1;
       by &subgrpvar. pageno &adeg_byvars. jm_block jm_aval_label jm_aval_namen jm_aval_namec;
    run;

    data jm_aval_allreport1;
       set jm_aval_allreport1;
       jm_aval_namen = _n_;
    run;
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

    *** ODS open- opens rtf destination;

    %jm_odsopen (jm_outreport =, jm_bodytitleopt = 0, jm_style = tlfstyle);

    *** Report- proc report module;

    %let _default_box  = Study Period^{newline}^{nbspace 2}Visit;
    %let _default_boxx = Study Period^{newline}^{nbspace 2}Visit;
    options nobyline;
    title%eval(&lasttitlenum.+2) j = l "&hashbyvar1_label.: #BYVAL(&subgrpvar.)";
    title%eval(&lasttitlenum.+3) j = l "&hashbyvar2_label.: #BYVAL(param)";

    %jm_aval_report(
       jm_indsn       = jm_aval_allreport1, 
       jm_bigndsn     = jm_bign1, 
       jm_spanheadopt = N , 
       jm_indentopt   = N, 
       jm_breakopt    = N,
       jm_byvar       = paramn paramcd param,
       jm_cellwidth   = 2.0in);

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

%t_ecg_dsum_001_grp;
