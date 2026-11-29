/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_orr_forest_001.sas    
 * DESCRIPTION:      Template program to create Forest Plot of Objective Response Rate.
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
|Set TLF Defaults. Perform data pre-process.
*------------------------------------------------------------------;

%JM_TLF_PRE;

%*-----------------------------------------------------------------*
|Templates.
*------------------------------------------------------------------;

%JM_TEMPLATES;

%*-----------------------------------------------------------------*
|jm_sum_orr_subgrp
*------------------------------------------------------------------;

%JM_SUM_ORR_SUBGRP(
            pop_set=adsl_(where=(saffl='Y'))
            ,adrs_set=adrs(where=(rseval='INVESTIGATOR'))
            ,trtvar=acohort
            ,trtvar_label=Cohort
            ,subgrpvar=saffl='Y'\dxdiagn\prtxoutn\numregn\ihccntn\region1n\asexn\agegr3n\agegr4n\ecogbl\cdstagen\aracen
            ,subgrpvar_fmt=\dxdiag\prtxout\numreg\ihccnt\_region1_\sex\_agegr3_\_agegr4_\ecogbl\cdstage\arace
            ,subgrpvar_label=All Subjects\Disease subtype\Intolerance to most recent prior therapy\Prior regimens(*ESC*){super b}\IHC expression\Geographic region\Sex\Age\Age\Baseline ECOG PS\Disease stage at baseline\Race
            ,paramcd=COBJRESP
            ,analysis_var=aval
            ,trt_total_label=Total
            ,col_label=N\n (%)\95% CI
            );

%*-----------------------------------------------------------------*
|jm_fig_orr_forest.
*------------------------------------------------------------------;

%JM_FIG_ORR_FOREST;
