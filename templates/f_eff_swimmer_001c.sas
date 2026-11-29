/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_swimmer_001c.sas
 * DESCRIPTION:      Template program to create Swimmer Plot of Time from First Dose to Treatment Duration End with Response Line.
 *                   (Group: BOR. Bar: Treatment Duration. Markers: Death, Disease Progression, D/C from study, Ongoing. Axis table: IHC and Region)  
 * DATA SETS USED:   ADSL, ADRS, ADINTDT   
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
|jm_fig_dur_swimmer.
*------------------------------------------------------------------;

%JM_FIG_DUR_SWIMMER(
         analysis_set=adsl_(keep=usubjid startdy subjid saffl acohort trtdurd dthdt trtsdt eosdt ongody where=(saffl='Y'))
         ,bar_start_var=%str(ady#adam.adintdt#paramcd='CRPR1DT'\startdy)
         ,bar_end_var=trtdurd\trtdurd
         ,bar_type=line\bar
         ,bar_legend=%str(Time from Tumor Response to Treatment Duration End\Time from First Dose to Treatment Duration End)
         ,marker_var=%str((dthdt-trtsdt)+1\(eosdt-trtsdt)+1\ady#adam.adintdt#paramcd='PRGRADDT'\ongody)
         ,marker_symbol=star\X\CIRCLE\TriangleRightFilled
         ,marker_legend=Death\Discontinued Study\Disease Progression\Treatment Ongoing
         ,marker_legend_title=
         ,yaxis_table_var=%str(ihccnt#adam.adsl\region1#adam.adsl)
         ,yaxis_table_label=%str(IHC\Region)
         ,group_var=avalc#adam.adrs#paramcd='CBOR'       
         ,group_legend_title=Best Overall Response
         ,subgrp_crit=%str(acohort='Cohort 1'#Cohort 1\acohort='Cohort 2'#Cohort 2\acohort in ('Cohort 1' 'Cohort 2')#Cohort 1 + Cohort 2)
         ,nsubjperpage=44
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
