/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     t_eff_resp_001c.sas     
 * DESCRIPTION:      Template program to create Best Overall Response Table by Subgroup with All Available Endpoints.
 * DATA SETS USED:   ADSL, ADRS, ADTTE  
 * PARAMETER:          
 *              
 ************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/

options mprint=1 symbolgen=1 mlogic=1;

%*-----------------------------------------------------------------*
|jm_init.
*------------------------------------------------------------------;

%JM_INIT;

%*-----------------------------------------------------------------*
|Clean Work Library and Log.
*------------------------------------------------------------------;

%JM_DEL_DT_START;

%*-----------------------------------------------------------------*
|Set TLF Defaults. Perform data pre-process.
*------------------------------------------------------------------;

%jm_tlf_pre;

%*-----------------------------------------------------------------*
|jm_sum_bor
*------------------------------------------------------------------;

%jm_sum_bor(pop_set=adsl_(where=(saffl='Y'))
           ,adrs_set=adrs(where=(rseval='INVESTIGATOR'))
           ,ttr_set=adtte(where=(paramcd='TTRW'))
           ,trtvar=acohort
           ,trt_total_label=Total
           ,subgrpvar=asexn
           ,subgrpvar_fmt=sex
           ,analysis_var=aval
           ,eval_set=%nrbquote(rsevinfl='Y'\Evaluable Subjects, n (%))
           ,endpoint=BOR\ORR\BORC\ORRC\TTR\CBR\DCR
           ,endpoint_paramcd=BOR\OBJRESP\CBOR\COBJRESP\TTRW\CLINBEN\DISCTRL
           ,endpoint_label=%bquote(Best Overall Response (BOR), n (%)\Objective Response Rate (ORR)\Confirmed Best Overall Response (BOR), n (%)\Confirmed Objective Response Rate (ORR)\Time To Response (TTR)\Clinical Benefit Rate (CBR)\Disease Control Rate (DCR))
           ,bor_fmt=_bor_
           ,bor_ne_val=%str(aval=6)
           ,bor_ne_reas_var=nereasn
           ,bor_ne_reas_fmt=_nereas_
           ,pvalue_label=%bquote(p-value[2])
           ,comp_trtn_value=2
           ,strata_var=ihccnt
           ,ci_statlabel=%nrbquote(95% Confidence Interval [1])
           ,orr_npctlabel=%nrbquote(Proportion, n (%))
           ,unconfpr=uncfprfl='Y'\Unconfirmed PR
           ,sd_dur1=sd12ivfl='Y'\SD Duration > 12 Weeks
           ,sd_dur2=sd24ivfl='Y'\SD Duration > 24 Weeks
           );

%*-----------------------------------------------------------------*
|Pagebreak.
*------------------------------------------------------------------;

%jm_pgbrk(jm_indsn1=
         ,jm_indsn2=jm_aval_trans
         ,jm_breakcnt=20
         ,jm_contopt=Y
         ,jm_groupopt=Y
         ,jm_outdsn=jm_aval_allreport1
         ,jm_reptype=Table
         ,jm_fcol_width=55
         ); 

data jm_aval_allreport1;
   set jm_aval_allreport1;
   by pageno jm_block notsorted;
   if last.jm_block and not last.pageno then jm_aval_namec=strip(jm_aval_namec)||'^n';
run;


%*-----------------------------------------------------------------*
|Obtain Titles and Footnotes.
*------------------------------------------------------------------;

%JM_TF(jm_infile=&tocpath.
      ,jm_prog_name=%jm_get_pgmname
      ,jm_produce_statements=Y
      ,JM_TOCVER=&TOCVER.
      ,JM_OUT_NUMBER= /*&rep_suffix.*/
      );

%*-----------------------------------------------------------------*
|Delete tables from TLFDATA in the previous iterations. 
*------------------------------------------------------------------;

%JM_DATAPREP;

%*-----------------------------------------------------------------*
|Templates.
*------------------------------------------------------------------;

%JM_TEMPLATES;

%*-----------------------------------------------------------------*
|ODS open
*------------------------------------------------------------------;

%JM_ODSOPEN(jm_odstype=rtf
            ,jm_style=tlfstyle
            ,jm_bodytitleopt=0
            );

%*-----------------------------------------------------------------*
|Report.
*------------------------------------------------------------------;

options byline=0;

title%eval(&lasttitlenum.+1) j=l "Sex : #BYVAL(asexn)";

%JM_AVAL_REPORT(jm_indsn=jm_aval_allreport1
                ,jm_bigndsn=jm_bign1
                ,jm_cellwidth=
                ,jm_trtwidth=
                ,jm_spanheadopt=Y
                ,jm_indentopt=N
                ,jm_breakopt=N
                ,jm_breakvar=jm_aval_label
                ,jm_byvar=
                ,jm_page_split_trt_col=
                );

%*-----------------------------------------------------------------*
|ODS Close.
*------------------------------------------------------------------;

%JM_ODSCLOSE;

*-----------------------------------------------------------------*
|OUTPUT REPORTING DATASET.
*------------------------------------------------------------------;

data tlfdata.&valoutnm.;
    set jm_aval_allreport1;
    keep jm_block jm_aval_label jm_aval_namec  trt: ;
run;

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
