/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_pfs_001a.sas     
 * DESCRIPTION:      Template program to create K-M Plot of Progression Free Survival Time to Event Endpoint.
 *                   (by Subgroup using SUBGRP_CRIT) 
 * DATA SETS USED:   ADSL, ADTTE  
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
|jm_fig_tte_km.
*------------------------------------------------------------------;

%JM_FIG_TTE_KM(
         analysis_set=%str(adtte(where=(paramcd='PFSM'))\adam.adsl(keep=usubjid subjid saffl where=(saffl='Y')))
         ,group_var=acohortn
         ,group_var_fmt=cohort   
         ,group_total_label=Total   
         ,group_legend_title=Cohort
         ,subgrp_crit=%str(asex='Male'#Sex: Male\asex='Female'#Sex: Female\asex in ('Male' 'Female')#Sex: Male + Female)
         ,yaxis_label=Progression-Free Survival Probability
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
