/*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      08SEP2022
 * PROGRAM NAME:      t_demog_basechar_001_grp.sas
 * DESCRIPTION:       Template program to create "Summary of Demographic Data  and Baseline Characteristics by Subgroup" Table
 * DATA SETS USED:    ADSL
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            SUBGRPVAR       - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *            SUBGRPVAR_FMT   - Subgroup variable FORMAT. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *            REP_SUFFIX (OPT) - Value for JM_OUT_NUMBER parameter of JM_TF macro call(when JM_TOCVER = 2 (version 2 TOC layout)
 *                               which specifies a distinct identification number corresponding to the Suffix column of the TOC. 
 *                               Ex: 1 or 2 or 3 or 4
 *            POP_FLAG (OPT)   - Value for JM_WHERE parameter of JM_BIGN macro call that defines Sub-setting criteria 
 *                               (sub- setting criteria without IF /WHERE clause and start without "("). 
 *                               Ex: %bquote(saffl = "Y") 
 *            HASHBYVAR1_LABEL (OPT) - Pretext value for first by variable (#BYVAR1) in group or byline tables. EX: Race or Ethnicity or Visit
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

%macro t_demog_basechar_001_grp(trtvar=BLMEDGR,
                                tab_page_size=16,
                                adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and saffl='Y'),
                                subgrpvar=sexn,
                                subgrpvar_fmt=sex,
                                rep_suffix = , 
                                hashbyvar1_label = Sex,
                                pop_flag = 
                                );  

   **Call Pre-processing Macro **;
   %jm_tlf_pre(dtnames=adsl);
   
   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;                             
   data target;                             
      set ADSL;                             
      where &adsl_subset.;
      trtn=&trtvar.n;
      trt=&trtvar.;
      output;                             
      trtn=99;                             
      trt="Total";                            
      output;  
      format &subgrpvar. &subgrpvar_fmt..;
   run;                             

   proc sort data=target;                             
      by studyid usubjid trtn trt;                             
      where trtn ne .;                             
   run;

   *** Create Treatment formats for reporting ***;
   %jm_gen_trt_fmt(jm_indsn=target,jm_intrtvar=trt);

   %JM_BIGN(JM_INDSN=target,JM_CNTVAR=usubjid,JM_TRTVARN=trtn,JM_TRTFMT=trt, JM_BIGN_WHERE= &pop_flag.,JM_SUFFIX=1,
      JM_SUBGRP=&subgrpvar.
      );                   

   *** Call JM_AVAL_COUNT macro once for each summary variable ***;                             
   %jm_aval_sum(JM_INDSN=target, jm_var=Aage, jm_bign=, jm_trtvarn=trtn,    JM_BLOCK=101,JM_SIGD=0 ,
   JM_AVAL_LABEL=%bquote(Age (years)) );

   %jm_aval_count(
      jm_indsn=target,jm_var=agegr1n,jm_secondary_where=, jm_fmt=agegr1n., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=102, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Age group, n (%)),JM_SUBGRP=&subgrpvar.
      );

   %jm_aval_count(
      jm_indsn=target,jm_var=sexn,jm_secondary_where=, jm_fmt=sexn., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=103, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Sex at Birth, n (%)),JM_SUBGRP=&subgrpvar.
      );
                               
   %jm_aval_count(
      jm_indsn=target,jm_var=racen,jm_secondary_where=, jm_fmt=racen., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=104, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Race, n (%)),JM_SUBGRP=&subgrpvar.
      );

   %jm_aval_count(
      jm_indsn=target,jm_var=ethnicn,jm_secondary_where=, jm_fmt=ethnicn., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=105, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Ethnicity, n (%)),JM_SUBGRP=&subgrpvar.
      );

   %jm_aval_count(
      jm_indsn=target,jm_var=region1n,jm_secondary_where=, jm_fmt=regionn., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=106, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Region, n (%)),JM_SUBGRP=&subgrpvar.
      );

   %jm_aval_count(
      jm_indsn=target,jm_var=countryn,jm_secondary_where=, jm_fmt=countryn., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=107, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Country, n (%)),JM_SUBGRP=&subgrpvar.
      );

   %jm_aval_sum(JM_INDSN=target, jm_var=hgtsc, jm_bign=, jm_trtvarn=trtn,    JM_BLOCK=108,JM_SIGD=1 ,
   JM_AVAL_LABEL=%bquote(Height (cm) at baseline) );

   %jm_aval_sum(JM_INDSN=target, jm_var=wgtbl, jm_bign=, jm_trtvarn=trtn,    JM_BLOCK=109,JM_SIGD=1 ,
   JM_AVAL_LABEL=%bquote(Weight (kg) at baseline) );

   %jm_aval_sum(JM_INDSN=target, jm_var=bmibl, jm_bign=, jm_trtvarn=trtn,    JM_BLOCK=110,JM_SIGD=1 ,
   JM_AVAL_LABEL=%bquote(Body Mass Index (kg/m^{super 2}) at baseline) );

   %jm_aval_sum(JM_INDSN=target, jm_var=PULSOXSC, jm_bign=, jm_trtvarn=trtn,    JM_BLOCK=111,JM_SIGD=0 ,
   JM_AVAL_LABEL=%bquote(Pulse Oximetry (%) at Screening) );

   %jm_aval_count(
      jm_indsn=target,jm_var=CGISSEVN,jm_secondary_where=, jm_fmt=cgisn., 
      jm_bign=jm_bign1, jm_trtvarn=trtn,jm_block=112, jm_cntvar=usubjid,
      jm_aval_label=%bquote(Baseline CGI – severity),JM_SUBGRP=&subgrpvar.
      );

   *PROC TEMPLATE CODE FOR STYLE ELEMENT ;                             
   %JM_TEMPLATES(JM_POINTSIZE= );    
                               
   * SET THE DATASETS ;                             
   %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1,JM_GRPVAR=grpvar);
                               
   *  TRANSPOSE THE DATASETS;
   %jm_aval_sum_trans(
      jm_aval_input=jm_aval_alldata1(where=(JM_TYPE='SUMMARY')),jm_aval_output=jm_aval_trans1, 
      jm_trans_by=jm_block grpvar jm_aval_label jm_aval_namec, 
      JM_TRANS_VAR=JM_NC JM_MEANSTDC JM_MEDIANC JM_Q1C_Q3C JM_RANGEC,jm_trans_id=jm_trtvarn
      );

   %jm_aval_sum_trans(
      jm_aval_input=jm_aval_alldata1(where=(JM_TYPE='COUNT')),jm_aval_output=jm_aval_trans2, 
      jm_trans_by=jm_block grpvar jm_aval_label jm_aval_namec, JM_TRANS_VAR=COLVAL,jm_trans_id=jm_trtvarn
      );

   %macro update_trans;
      %do i=1 %to 2;
         data jm_aval_trans&i.;
            set jm_aval_trans&i.;
            %if &i.=1 %then %do;
               jm_aval_namen=_n_;
               jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);
            %end;
            %else %do;
               if index(jm_aval_namec,':') gt 0 then do;
                  jm_aval_namen=input(scan(trim(left(jm_aval_namec)),1,':'),best.);
                  jm_aval_namec='^{nbspace 2}'||strip(scan(strip(jm_aval_namec),2,':'));
               end;
               else do;
                  jm_aval_namen=_n_;
                  jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);
               end;
            %end;
         run;

         proc sort data=jm_aval_trans&i.;
            by &subgrpvar. jm_block jm_aval_namen;
         run;

         data jm_aval_Trans&i.;
            set jm_aval_trans&i. end=eos;
            by &subgrpvar. jm_block jm_aval_namen;
            if last.jm_block then jm_aval_namec=strip(jm_aval_namec)||'^n';
            output;
            if first.jm_block then do;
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
            by &subgrpvar. jm_block jm_aval_namen;
         run;
      %end;
   %mend;
   %update_trans;

   *  APPLY PAGEBREAK;
   %jm_pgbrk(
      jm_indsn1=jm_aval_trans1,jm_indsn2=jm_aval_trans2, jm_breakcnt=&tab_page_size., jm_contopt=Y, jm_groupopt=Y, 
      jm_outdsn=jm_aval_allreport1,JM_REPTYPE=Table,JM_FCOL_WIDTH=55
      );

   data jm_aval_allreport1;
      set jm_aval_allreport1 end=eos;
      if _name_='JM_NC' and trtn1='' then jm_aval_namen=0;
      _TYPE_='';
      if eos then jm_aval_namec=strip(tranwrd(jm_aval_namec,'^n',''));
   run;
 
   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *ODS OPEN- OPENS RTF DESTINATION;
   %jm_odsopen (jm_outreport=,jm_bodytitleopt=0, jm_style=tlfstyle);
   options nobyline;
   title%eval(&lasttitlenum.+1) j=l "&hashbyvar1_label.: #BYVAL(&subgrpvar.)";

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

%t_demog_basechar_001_grp;
