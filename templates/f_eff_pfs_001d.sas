/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_pfs_001d.sas     
 * DESCRIPTION:      Template program to create K-M Plot of Progression Free Survival Time to Event Endpoint.
 *                   (by Subgroup using SUBGRPVAR/SUBGRPVAR_FMT/SUBGRPVAR_LABEL) 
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
         analysis_set=%str(adtte(where=(paramcd='PFSM'))\adsl_(keep=usubjid subjid asexn saffl where=(saffl='Y')))
         ,group_var=acohortn
         ,group_var_fmt=cohort   
         ,group_legend_title=Cohort
         ,yaxis_label=Progression-Free Survival Probability
         ,subgrpvar=asexn 
         ,subgrpvar_fmt=sex 
         ,subgrpvar_label=Sex    
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 

      
