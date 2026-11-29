 /*************************************************************************      
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      08/29/2022
 * PROGRAM NAME:      t_conmed_class_pt_001.sas
 * DESCRIPTION:       Template program to create "Summary of [Concomitant/Prior] [Medications/Procedures]" Table
 * DATA SETS USED:    ADSL, ADCM
 * Parameter: TRTVAR          - Treatment Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            TAB_PAGE_SIZE   - PAGESIZE to be plugged into JM_PBGRK. ex: 12
 *            TAB_EVENT_COUNT - Display AE Event Counts Y or N ex: Y - to display event counts
 *            TAB_SORT        - Sorting order. can take FREQ or missing. FREQ - Descending order of PT
 *            ANALYSIS_VAR    - Analysis variable ex: ARELN
 *            ANALYSIS_VAR_FMT- Anaysis variable format. ex: arel
 *            adsl_SUBSET     - adsl subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y'
 *            adae_SUBSET     - adae subset condition to be used. ex: &TRTVAR.N in (1,2,3,4) and SAFFL='Y' and 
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

%macro t_conmed_class_pt_001(trtvar=BLMEDGR,
                             tab_page_size=13,
                             tab_sort=FREQ,
                             adsl_subset=%str(&TRTVAR.N in (1,2,3,4) and SAFFL='Y'),
                             adcm_subset=%str(&trtvar.N in (1,2,3,4) and SAFFL='Y' and CONMFL='Y'),
                             rep_suffix =, 
                             pop_flag = %bquote(saffl = "Y") 
                           );
 
   **Call Pre-processing Macro **; 
   %jm_tlf_pre(dtnames=adsl adcm);

   data _null_;
      tab_box='ATC Level 4 Term, n (%)|Preferred Term, n (%)';
      tab_span_header='Baseline Medication Group';
      *** Create Global macro parameters for _DEFAULT_BOX & _DEFAULT_SPAN_HEAD ***;
      call symputx("_DEFAULT_BOX",strip(tranwrd(tab_box,'|','|  ')),'g');
      call symputx("_DEFAULT_BOXX",strip(tranwrd(tab_box,'|','|  ')),'g');
      call symputx("_DEFAULT_SPAN_HEAD",strip(tab_span_header)||' ^{nbspace 33} ^n');
   run; 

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
   data ADCM ;                             
      set ADCM ;                             
      where &adcm_subset.;
      evnt=_n_; 
      trtn=&trtvar.N;                             
      trt=&trtvar.;                             
      output;                             
      trtn=99;                             
      trt="Total";                            
      output;                             
   run;                             
 
   proc sort data=ADCM ;                             
      by studyid usubjid trtn trt;                             
      where trtn ne .;                             
   run;                             
 
   *** Create TARGET dataset by combing the Working datasets ***;                             
   data target;                             
      merge ADSL(in= a) ADCM (in= b);                             
      by studyid usubjid trtn trt;                             
      if a;                             
   run;                             
 
   *** Create formats for Treatment variables ***;                             
   %jm_gen_trt_fmt;

   *** Create JM_BIGN(n) by calling JM_BIGN macro. The number of JM_BIGN datasets ***;                             
   %JM_BIGN(JM_INDSN=target,JM_CNTVAR=usubjid,JM_TRTVARN=trtn,JM_TRTFMT=trt,JM_BIGN_WHERE= &pop_flag.,
      JM_SUFFIX=1);                   

   %JM_AVAL_COUNT(
      JM_INDSN=target,JM_CNTVAR=usubjid,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=conmfl='Y',JM_VAR=conmfl,                    
      JM_AVAL_LABEL=Number of participants with at least one Concomitant Medication,JM_BLOCK=101,JM_TRTVARN=trtn
      );

   %JM_AVAL_COUNT(
      JM_INDSN=target,JM_CNTVAR=usubjid,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=conmfl='Y' and cmatc4 ne '',
      JM_VAR=cmatc4,                    
      JM_AVAL_LABEL=Anatomical Therapeutic Class Level 4,JM_BLOCK=102,JM_TRTVARN=trtn
      );
    
   %JM_AVAL_COUNT(
      JM_INDSN=target,JM_CNTVAR=usubjid,JM_BIGN=jm_bign1,JM_SECONDARY_WHERE=conmfl='Y' and cmdecod ne '',
      JM_VAR=cmdecod, JM_BYVAR=cmatc4,                   
      JM_AVAL_LABEL=Preferred Term,JM_BLOCK=103,JM_TRTVARN=trtn
      );                           

   data jm_aval_count102;                             
      set jm_aval_count102(in=a) jm_aval_count103(in=b);                             
      grp_ord=jm_block;                             
      jm_aval_label=strip(jm_aval_namec);                             
      if b then jm_aval_namec=strip(grpvar);                             
      jm_Aval_namec=strip(jm_Aval_namec);                             
      jm_block=strip(put(103,best.));                             
   run;                             
    
   proc datasets lib=work memtype=data noprint;                             
      delete jm_aval_count103;                             
   run;                             
   quit;                            
    
   * SET THE DATASETS ;                             
   %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1,JM_BIGN=,JM_GRPVAR=grpvar);                   

   * TRANSPOSE THE DATASETS ;                             
   %JM_AVAL_SUM_TRANS(
      JM_AVAL_INPUT=jm_aval_alldata1(where=(JM_TYPE='COUNT')),JM_AVAL_OUTPUT=JM_AVAL_TRANS2,                    
      JM_TRANS_BY=JM_BLOCK JM_AVAL_LABEL JM_AVAL_NAMEC grpvar grp_ord,JM_TRANS_VAR=COLVAL,
      JM_TRANS_ID=JM_TRTVARN
      );                   

   * Format the dataset for Indentation and sorting ;                             
   data JM_AVAL_TRANS2;                        
      set JM_AVAL_TRANS2;                        
      rec_num=_n_;                        
      block_num=input(jm_block,best.)-100;                        
      if jm_block=strip(put(103,best.)) and strip(jm_aval_namec)=strip(jm_Aval_label) and jm_block ne grp_ord then 
      block_num=input(jm_block,best.)-100-1;                        
   run;                        
    
   proc sort data=JM_AVAL_TRANS2;                        
      by block_num jm_block rec_num;                        
   run;                        
    
   data JM_AVAL_TRANS2;                        
      length jm_aval_namec jm_aval_label $2000;                        
      set JM_AVAL_TRANS2;                        
      by block_num;                        
      array mytrtarr{*} $ trtn:;                        
      do i=1 to dim(mytrtarr);                        
         if mytrtarr(i)='' then mytrtarr(i)='0';                        
      end;
      if jm_block='101' then grp_ord=jm_block;
      if grp_ord='101' then jm_aval_namec=strip(jm_aval_label); 
      if grp_ord='103' then jm_aval_namec='^{nbspace 2}'||strip(jm_aval_namec);                        
      if grp_ord='103' and trtn99 not in('','0') then aedecod_lin= input(scan(trtn99,1,'('),best.);                        
      else if grp_ord='103' and trtn99 in('0') then aedecod_lin=0;                        
      else aedecod_lin=999999;                        
   run;                        

   proc sort data=JM_AVAL_TRANS2;                        
      by jm_block jm_aval_label block_num grpvar descending aedecod_lin rec_num;                        
   run;
 
   %macro sort;
      *** Get Total subjects per AEDECOD to be used for sorting if needed ***;                             
      proc sql noprint;                             
         create table socptmax_pt_ord as select distinct jm_block,block_num,jm_aval_label,jm_aval_namec,sum(aedecod_lin)
         as sum_lin from jm_aval_trans2 
         where block_num=3 group by jm_block,jm_aval_label,jm_aval_namec order by                              
         jm_block,jm_aval_label,%if &tab_sort. eq FREQ %then %do; calculated sum_lin desc, %end; jm_aval_namec;
      quit;                             
       
      data socptmax_pt_ord;                             
         set socptmax_pt_ord;                             
         by jm_block jm_aval_label %if &tab_sort. eq FREQ %then %do; descending sum_lin %end; jm_aval_namec;                             
         if first.jm_aval_label then socptmax_pt_ord=0;                             
         socptmax_pt_ord+1;                             
         retain socptmax_pt_ord;                             
      run;                             
   %mend;
   %sort;

   proc sql noprint;                             
      create table jm_aval_trans2x as select a.*,b.socptmax_pt_ord,b.sum_lin from jm_aval_trans2 as a left join 
      socptmax_pt_ord as b on a.jm_block=b.jm_block and a.block_num=b.block_num and a.jm_Aval_label=b.jm_aval_label 
      and a.jm_Aval_namec=b.jm_aval_namec;
   quit;                             
    
   data jm_aval_trans2x;                             
      set jm_aval_trans2x;                             
      if _name_='' then delete;                             
      if aedecod_lin ne 999999 and sum_lin ne . and block_num=3 then aedecod_lin=sum_lin;
   run;                             
    
   proc sort data=jm_aval_trans2x;                             
      by jm_block jm_aval_label block_num socptmax_pt_ord jm_aval_namec grpvar;
   run; 
    
   * APPLY PAGEBREAK ;                             
   %JM_PGBRK(
      JM_INDSN1= ,JM_INDSN2=JM_AVAL_TRANS2x,JM_BREAKCNT=&tab_page_size.,JM_CONTOPT=Y,JM_GROUPOPT=Y,
      JM_OUTDSN=JM_AVAL_ALLREPORT1,JM_REPTYPE=Table,JM_FCOL_WIDTH=55
      );

   proc sql noprint;                             
      select max(pageno) into: max_page_allrep1 from jm_aval_allreport1;                             
   quit;                             
    
   proc sort data=jm_aval_allreport1;                             
      by pageno jm_block jm_aval_label block_num descending aedecod_lin rec_num jm_aval_namen;                             
   run;                             
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      by pageno jm_block jm_aval_label block_num descending aedecod_lin rec_num jm_aval_namen;                             
      if last.jm_aval_label and last.pageno ne 1 then jm_aval_namec=strip(jm_aval_namec)||'^n';                             
      if first.jm_aval_label then new_rec_cnt=0;                             
      else new_rec_cnt+1;                             
      retain new_rec_cnt;                            
      jm_aval_namen=new_rec_cnt;                             
   run;                             
    
   data jm_aval_allreport1;                             
      set jm_aval_allreport1;                             
      array mytrtarr{*} $ trtn:;                             
      do i=1 to dim(mytrtarr);                             
         if input(compress(mytrtarr(i),' ()[]'),best.) eq 0 then mytrtarr(i)='0';                             
         if index(mytrtarr(i),'100.0)') gt 0 then mytrtarr(i)=tranwrd(mytrtarr(i),'100.0)','100)');                             
         if length(strip(scan(mytrtarr(i),2,'(.'))) eq 2 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','( ');
         else if length(strip(scan(mytrtarr(i),2,'(.'))) eq 1 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','(  ');
      end;                             
   run;                             

   *TITLE AND FOOTNOTES;
   %JM_TF ( jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);
    
   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
   %JM_DATAPREP;

   *ODS OPEN- OPENS RTF DESTINATION ;                             
   %JM_ODSOPEN(JM_OUTREPORT= ,JM_POINTSIZE=,JM_ODSTYPE=rtf,JM_STYLE=TLFSTYLE,JM_BODYTITLEOPT=0);                   

   %JM_TEMPLATES;     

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

%t_conmed_class_pt_001;
