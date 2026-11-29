/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     t_eff_orr_subgrp_001.sas     
 * DESCRIPTION:      Template program to create Objective Response Subgroup Analysis Table.
 * DATA SETS USED:   ADSL, ADRS  
 * PARAMETER:          
 *              
 ************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/

options mprint=0 symbolgen=0 mlogic=0;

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
|jm_sum_orr_subgrp
*------------------------------------------------------------------;

%jm_sum_orr_subgrp(
            pop_set=adsl_(where=(saffl='Y'))
            ,adrs_set=adrs(where=(rseval='INVESTIGATOR'))
            ,trtvar=acohort
            ,subgrpvar=saffl='Y'\dxdiagn\prtxoutn\numregn\ihccntn\region1n\asexn\agegr3n\agegr4n\ecogbl\cdstagen\aracen
            ,subgrpvar_fmt=\dxdiag\prtxout\numreg\ihccnt\_region1_\sex\_agegr3_\_agegr4_\ecogbl\cdstage\arace
            ,subgrpvar_label=All Subjects\Disease subtype\Intolerance to most recent prior therapy\Prior regimens(*ESC*){super b}\IHC expression\Geographic region\Sex\Age\Age\Baseline ECOG PS\Disease stage at baseline\Race
            ,paramcd=COBJRESP
            ,analysis_var=aval
            ,trt_total_label=Total
            ,col_label=N\n (%)\95% CI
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

title%eval(&lasttitlenum.+1) j=l "Cohort: #BYVAL(jm_pagegrp)";

%JM_AVAL_REPORT(jm_indsn=jm_aval_allreport1
                ,jm_bigndsn=jm_bign1
                ,jm_cellwidth=
                ,jm_trtwidth=
                ,jm_spanheadopt=Y
                ,jm_indentopt=N
                ,jm_breakopt=
                ,jm_breakvar=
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
