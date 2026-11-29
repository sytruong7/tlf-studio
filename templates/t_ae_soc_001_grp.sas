 /*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      08/29/2022
 * PROGRAM NAME:      t_ae_soc_001_grp.sas
 * DESCRIPTION:       Template program to create "Treatment-Emergent Adverse Events by System Organ Class by [Subgroup]" Table
 * DATA SETS USED:    ADSL, ADAE
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            TAB_EVENT_COUNT - Display AE Event Counts Y or N ex: Y - to display event counts
 *            TAB_SORT        - Sorting order. can take FREQ or missing. FREQ - Descending order of PT
 *            SUBGRPVAR       - Subgroup variable name. ex: sexn (Recommended to use Numeric variable and apply format)
 *            SUBGRPVAR_FMT   - Subgroup variable FORMAT. ex: sex (Sex format must be define in JM_FORMATS.xlsx)
 *            ADSL_SUBSET     - ADSL subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            ADAE_SUBSET     - ADAE subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
 *                                  TRTEMFL='Y' and PLBFL ne 'Y'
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
*************************************************************************/

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

%macro t_ae_soc_001_grp(trtvar=BLMEDGR,
                        tab_page_size=14,
                        Tab_Event_Count_YN=Y,
                        tab_sort=FREQ,
                        subgrpvar=sexn,
                        subgrpvar_fmt=sex,
                        adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                        adae_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y' and TRTEMFL='Y' and PLBFL ne 'Y'),
                        rep_suffix = , 
                        hashbyvar1_label = Sex, 
                        pop_flag = %bquote(saffl = "Y")
                        );
    
   **Call Pre-processing Macro **;
   %jm_tlf_pre(dtnames=adsl adae);

   data _null_;
      evntcnt="&tab_event_count_yn.";
      if upcase(evntcnt)='Y' then tab_box='System Organ Class, n (%) [E]';
      else tab_box='Preferred Term, n (%)';
      tab_span_header='Baseline Medication Group';
      *** Create Global macro parameters for _DEFAULT_BOX & _DEFAULT_SPAN_HEAD ***;
      call symputx("_DEFAULT_BOX",strip(tranwrd(tab_box,'|','|  ')),'g');
      call symputx("_DEFAULT_BOXX",strip(tranwrd(tab_box,'|','|  ')),'g');
      call symputx("_DEFAULT_SPAN_HEAD",strip(tab_span_header));
   run;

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
      evnt=_n_; 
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
    
   *** Create TARGET dataset by combing the Working datasets ***;                                                       
   data target;                             
      merge ADSL(in= a) ADAE (in= b);                             
      by studyid usubjid trtn trt;                             
      if a;                             
      format &subgrpvar. &subgrpvar_fmt..;
   run;                             
                             
   ** Create Treatment formats for reporting **;                             
   %jm_gen_trt_fmt;

   *** Create JM_BIGN(n) by calling JM_BIGN macro.;                            
   %JM_BIGN(JM_INDSN=target,JM_CNTVAR=usubjid,JM_TRTVARN=trtn,JM_TRTFMT=trt,JM_BIGN_WHERE= &pop_flag.,JM_SUFFIX=1,
      JM_SUBGRP=&subgrpvar.);                   

   proc sql noprint;
     select distinct "trtn"||strip(put(jm_trtvarn,best.)), count(distinct jm_trtvarn) into: bign_Trtlist separated by ' ', : bign_ntrt
     from jm_bign1;

     select distinct "trtn"||strip(put(jm_trtvarn,best.)) into: Trtlist_nototal separated by ' '
     from jm_bign1
      where trtn ne 99;

     select distinct "trtn"||strip(put(jm_trtvarn,best.)) into: Trtlist_total separated by ' '
     from jm_bign1
      where trtn eq 99;
   quit;

   %let _default_span_head=(("^R'\brdrb\brdrs\brdrw4 ' &_default_span_head." &Trtlist_nototal. )  &Trtlist_total);

   proc sql noprint;
   select * from adae;
   quit;

   %if &sqlobs. gt 0 %then %do;
       %JM_AVAL_COUNT(
          JM_INDSN=target,JM_CNTVAR=usubjid,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=trtemfl='Y',JM_VAR=TRTEMFL,                    
          JM_AVAL_LABEL=Number of participants with at least one TEAE,JM_BLOCK=101,JM_TRTVARN=trtn,
          JM_SUBGRP=&subgrpvar.
          );

       %JM_AVAL_COUNT(
          JM_INDSN=target,JM_CNTVAR=usubjid,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=trtemfl='Y' and aebodsys ne '',
          JM_VAR=aebodsys,                    
          JM_AVAL_LABEL=Preferred Term,JM_BLOCK=102,JM_TRTVARN=trtn,JM_SUBGRP=&subgrpvar.
          );

       **Get event counts **;
       %macro gen_evnt_cnt;
          %if &Tab_Event_Count_YN.=Y %then %do;
             %JM_AVAL_COUNT(
                JM_INDSN=target,JM_CNTVAR=evnt,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=trtemfl='Y',JM_VAR=TRTEMFL,                    
                JM_AVAL_LABEL=evnt_tot,JM_BLOCK=201,JM_TRTVARN=trtn,JM_SUBGRP=&subgrpvar.
                );

             %JM_AVAL_COUNT(
                JM_INDSN=target,JM_CNTVAR=evnt,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=trtemfl='Y' and aebodsys ne '',
                JM_VAR=aebodsys,                    
                JM_AVAL_LABEL=event_pt,JM_BLOCK=202,JM_TRTVARN=trtn,JM_SUBGRP=&subgrpvar.
                );
     
             proc sql noprint;
                create table jm_aval_count1 as
                select a.*,'['||strip(put(b.jm_aval_count,best.))||']' as evntcnt
                from jm_aval_count101 as a left join jm_Aval_count201 as b
                on %if &subgrpvar. ne %str() %then %do; a.&subgrpvar.=b.&subgrpvar. and %end; a.jm_aval_namen=b.jm_aval_namen;

                create table jm_aval_count2 as
                select a.*,'['||strip(put(b.jm_aval_count,best.))||']' as evntcnt
                from jm_aval_count102 as a left join jm_Aval_count202 as b
                on %if &subgrpvar. ne %str() %then %do; a.&subgrpvar.=b.&subgrpvar. and %end; a.jm_aval_namen=b.jm_aval_namen;
             quit;

             data jm_aval_count1;
                set jm_aval_count1;
                jm_aval_countc=strip(jm_Aval_countc)||' '||strip(evntcnt);
             run;

             data jm_aval_count2;
                set jm_aval_count2;
                jm_aval_countc=strip(jm_Aval_countc)||' '||strip(evntcnt);
             run;

             proc datasets lib=work memtype=data;
                delete jm_Aval_count101 jm_aval_count102 jm_Aval_count201 jm_aval_count202;
             run;
             quit;
          %end;
          %else %do;
             proc datasets lib=work;
                change jm_aval_count101=jm_aval_count1 jm_aval_count102=jm_aval_count2;
             run;quit;
          %end;
       %mend;
       %gen_evnt_cnt;
                              
       * Apply PROC TEMPLATE code for setting style elements ;                                                         
       %JM_TEMPLATES(JM_POINTSIZE= );    
                                  
       * SET THE DATASETS ;                                                         
       %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1,JM_BIGN=,JM_GRPVAR=grpvar);                   
                                  
       * TRANSPOSE THE DATASETS ;                                                        
       %JM_AVAL_SUM_TRANS(
          JM_AVAL_INPUT=jm_aval_alldata1(where=(JM_TYPE='COUNT')),JM_AVAL_OUTPUT=JM_AVAL_TRANS2,                    
          JM_TRANS_BY=JM_BLOCK JM_AVAL_LABEL JM_AVAL_NAMEC,JM_TRANS_VAR=COLVAL,
          JM_TRANS_ID=JM_TRTVARN
          );                   
                                                             
       * Format the dataset for Indentation and sorting ;                                                         
       data JM_AVAL_TRANS2;                        
          set JM_AVAL_TRANS2;                        
          rec_num=_n_;                        
          block_num=input(jm_block,best.)-100;                        
           %do i=1 %to &bign_ntrt.;
              if %scan(&bign_trtlist.,&i.," ") eq '' then %scan(&bign_trtlist.,&i.," ")='0';
           %end;
       run;                        
        
       proc sort data=JM_AVAL_TRANS2;                        
          by &subgrpvar. block_num jm_block rec_num;                        
       run;                        

       data JM_AVAL_TRANS2;                        
          length jm_aval_namec jm_aval_label $2000;                        
          set JM_AVAL_TRANS2;
          by &subgrpvar. block_num;                        
          if block_num=2 then jm_aval_label=strip(jm_aval_namec);                        
          array mytrtarr{*} $ trtn:;                        
          do i=1 to dim(mytrtarr);                        
             if mytrtarr(i)='' then mytrtarr(i)='0';                        
          end;                        
       run;                        
        
       proc sort data=JM_AVAL_TRANS2;                        
          by &subgrpvar. block_num rec_num;                        
       run;                        
           
       data JM_AVAL_TRANS2;                        
          set JM_AVAL_TRANS2;                        
          by &subgrpvar. block_num rec_num;                        
          if block_num=2 then jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);                        
       run;                        
        
       %global ae_rep_sort_var ;

       data JM_AVAL_TRANS2;                        
          set JM_AVAL_TRANS2;                        
          if block_num=2 and trtn99 not in('','0') then aebodsys_lin= input(scan(trtn99,1,'('),best.);                        
          else if block_num=2 and trtn99 in('0') then aebodsys_lin=0;                        
          else aebodsys_lin=999999;                        
          if block_num=1 then jm_aval_namec=strip(jm_aval_label)||'^n';                             
       run; 
     
       %macro sort; 
          proc sort data=JM_AVAL_TRANS2;                        
             by &subgrpvar. jm_block block_num %if &tab_sort. eq FREQ %then %do; descending aebodsys_lin %end; jm_aval_label rec_num;                        
          run;
       %mend;
       %sort; 
                               
       * APPLY PAGEBREAK ;                                                         
       %JM_PGBRK(
          JM_INDSN1= ,JM_INDSN2=JM_AVAL_TRANS2,JM_BREAKCNT=&tab_page_size.,JM_CONTOPT=Y,JM_GROUPOPT=Y,
          JM_OUTDSN=JM_AVAL_ALLREPORT1,JM_REPTYPE=Table,JM_FCOL_WIDTH=55
          );                           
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

        data dummy;
            _TYPE_='FREQ';
            jm_aval_namec='No data to report';
            jm_aval_label='No data to report';
            jm_block='100';
            jm_aval_countc='';
            pageno=1;
            &trtimp.;
        run;
        proc sql noprint;
            create table jm_aval_allreport1 as
            select a.*,b.*
            from (select distinct &subgrpvar. from jm_bign1) as a, dummy as b;
        quit;
    %end;

   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *ODS OPEN- OPENS RTF DESTINATION ;                             
   %JM_ODSOPEN(JM_OUTREPORT= ,JM_POINTSIZE=,JM_ODSTYPE=rtf,JM_STYLE=TLFSTYLE,JM_BODYTITLEOPT=0);                   
                            
   %JM_TEMPLATES;     
   options nobyline;
   title%eval(&lasttitlenum.+1) j=l "&hashbyvar1_label.: #BYVAL(&subgrpvar.)";
                           
   *REPORT- PROC REPORT MODULE ;                                                        
   %JM_AVAL_REPORT(
      JM_INDSN=Jm_aval_allreport1,JM_BIGNDSN=Jm_bign1,JM_COL2VAR=,JM_BREAKVAR=jm_aval_label,JM_BREAKOPT=N,
      JM_INDENTOPT=N,JM_GROUPLABEL=,JM_CELLWIDTH=,JM_TRTWIDTH=,JM_SPANHEADOPT=Y,JM_BYVAR=,JM_REPTYPE=Table);                   
                             
   *ODS CLOSE- CLOSES RTF DESTINATION ;                                                        
   %JM_ODSCLOSE(JM_ODSTYPE=rtf);

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set jm_aval_allreport1;
        keep jm_block jm_aval_label jm_aval_namec  trt: ;
    run;

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END;   
 
%mend;

%t_ae_soc_001_grp;
