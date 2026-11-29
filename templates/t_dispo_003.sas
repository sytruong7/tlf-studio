/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      24Sep2022
 * PROGRAM NAME:      t_dispo_003.sas
 * DESCRIPTION:       Template program to create "Study Disposition" Table
 * DATA SETS USED:    ADSL
 * Parameter:         TRTVAR      - Treatment Varibale Name (char). 
 *                    EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *                    ADSL_SUBSET - ADSL subset condition to be used. 
 *                    EX: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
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

%macro t_dispo_003(trtvar=BLMEDGR,
                   adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                   rep_suffix =, 
                   pop_flag = 
                   );

   *** Call Pre-processing Macro;
   %jm_tlf_pre(dtnames = adsl);

   %let _default_box  = Total Number, n (%);
   %let _default_boxx = &_default_box.;

   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99;

   data target;
      set adsl;
      where &adsl_subset.;
      length trt_reas $2000 trt_complete $200;

      if dct01rs = "" and dct02rs = "" and dct03rs = "" and dct04rs = "" then trt_complete = "Completed";
      else                                                                    trt_complete = "Discontinued";
      trt_reas = catx(",", dct01rs, dct02rs, dct03rs, dct04rs);

      trtn = &trtvar.n;
      trt  = &trtvar.;
      output;
      trtn = 99;
      trt  = "Total";
      output;
   run; 

   *** Create formats for treatment variables;

   %jm_gen_trt_fmt(
      jm_indsn    = target, 
      jm_intrtvar = trt);

   *** Create JM_BIGN(n) by calling JM_BIGN macro;

   %jm_bign(
      jm_indsn   = target, 
      jm_suffix  = 1, 
      jm_trtvarn = trtn, 
      jm_trtfmt  = trt);

   *** Participant Treatment Status;

   %jm_aval_count(
      jm_indsn      = target,
      jm_var        = trt_complete, 
      jm_bign       = jm_bign1, 
      jm_trtvarn    = trtn, 
      jm_block      = 100, 
      jm_cntvar     = usubjid, 
      jm_aval_label = %bquote(Participant Treatment Status));

   *** Participant Treatment Status Reason *;
   %jm_bign (jm_indsn=target,
      jm_suffix=2, 
      jm_trtvarn=trtn, 
      jm_trtfmt=trt,
      JM_BIGN_WHERE=%str(trt_complete="Discontinued"));
      
   %jm_aval_count(
      jm_indsn      = target,
      jm_var        = trt_reas, 
      jm_bign       = jm_bign2, 
      jm_trtvarn    = trtn, 
      jm_block      = 101, 
      jm_cntvar     = usubjid, 
      jm_aval_label = %bquote(Participant Treatment Status Reason));

   *** Participant Study Status;

   %jm_aval_count(
      jm_indsn      = target,
      jm_var        = eosstt,
      jm_bign       = jm_bign1, 
      jm_trtvarn    = trtn, 
      jm_block      = 102, 
      jm_cntvar     = usubjid, 
      jm_aval_label = %bquote(Participant Study Status));

   * Participant Study Status Reason;

   %jm_bign (
      jm_indsn = target,
      jm_suffix       = 3, 
      jm_trtvarn      = trtn, 
      jm_trtfmt       = trt,
      jm_bign_where   = %str(eosstt = "Discontinued"));

   %jm_aval_count(
      jm_indsn      = target,
      jm_var        = dcsreas,
      jm_bign       = jm_bign3, 
      jm_trtvarn    = trtn, 
      jm_block      = 103, 
      jm_cntvar     = usubjid, 
      jm_aval_label = %bquote(Participant Study Status Reason));

   *** Apply proc template code for setting style elements;

   %jm_templates(jm_pointsize =);    

   *** Set the datasets;

   %jm_aval_alldata(jm_outdsn = jm_aval_alldata1);

   *** Transpose the datasets;

   %jm_aval_sum_trans(
      jm_aval_input  = jm_aval_alldata1,
      jm_aval_output = jm_aval_trans1, 
      jm_trans_by    = jm_block grpvar jm_aval_label jm_aval_namec, 
      jm_trans_var   = jm_aval_countc, 
      jm_trans_id    = jm_trtvarn);

   *** Apply pagebreak;

   %jm_pgbrk(
      jm_indsn1   =,
      jm_indsn2   = jm_aval_trans1, 
      jm_breakcnt = 16, 
      jm_contopt  = N, 
      jm_groupopt = N, 
      jm_outdsn   = jm_aval_allreport1,JM_FCOL_WIDTH=55);

   data jm_aval_allreport1;
      set jm_aval_allreport1;

           if strip(jm_aval_namec) =: 'Complete'  then jm_aval_namen = 1;
      else if strip(jm_aval_namec) =: 'Ongoing'   then jm_aval_namen = 2;
      else if strip(jm_aval_namec) =: 'Discontin' then jm_aval_namen = 3;
      else                                             jm_aval_namen = _n_;

           if jm_block in ('100' '102') then jm_aval_namec = "^{nbspace 2}"||strip(jm_aval_namec);
      else if jm_block in ('101' '103') then jm_aval_namec = "^{nbspace 4}"||strip(jm_aval_namec);
   run;

   proc sort data = jm_aval_allreport1;
      by jm_block jm_aval_namen;
   run;

   data jm_aval_allreport1;
      set jm_aval_allreport1;
      by jm_block jm_aval_namen;
      if jm_block = '101' and last.jm_block then jm_aval_namec = strip(jm_aval_namec)||'^n';
         output;

      if first.jm_block and input(jm_block, best.) in (100 102) then do;
         jm_aval_namen = 0;
         jm_aval_namec = strip(jm_aval_label);
         array myarr{*}$ trtn:;
         do i = 1 to dim(myarr);
         myarr(i) = '';
         end;
         output;
      end;
   drop i;
   run;

   proc sort data = jm_aval_allreport1;
      by jm_block jm_aval_namen;
   run;
    
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.);*,JM_OUT_NUMBER=&rep_suffix.);

   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *** ODS open- opens rtf destination;

   %jm_odsopen(jm_bodytitleopt = 0, jm_style = tlfstyle);

   *** Report - proc report module;

   options formchar = '|_---|+|---+=|-/\<>*';

   %jm_aval_report(
      jm_indsn       = jm_aval_allreport1, 
      jm_bigndsn     = jm_bign1, 
      jm_spanheadopt = Y , 
      jm_indentopt   = N);

   *** ODS close - closes rtf destination;

   %jm_odsclose;

   *OUTPUT REPORTING DATASET;
   data tlfdata.&valoutnm.;
       set jm_aval_allreport1;
       keep jm_block jm_aval_label jm_aval_namec  trt: ;
   run; 

   *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

   %JM_DEL_DT_END;

%mend t_dispo_003;

%t_dispo_003;
