/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_spider_001c.sas     
 * DESCRIPTION:      Template program to create Spider Plot of %Change from Baseline in Sum of Diameters by Cohort.
 *                   (Group: BOR and Markers: Clinical Progression, New Lesion, Event Ongoing) 
 * DATA SETS USED:   ADSL, ADTR, ADRS, ADINTDT  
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
|jm_fig_pchgsod_spider.
*------------------------------------------------------------------;

%JM_FIG_PCHGSOD_SPIDER(
         analysis_set=%str(adam.adtr(where=(paramcd='SUMDIAM' and RSEVINFL = 'Y' and PCHG ne . and ady > 0))\adam.adsl(keep=usubjid saffl trtdurd dthdt trtsdt eosdt where=(saffl='Y')))
         ,nsubjperpage=25
         ,group_var=avalc#adam.adrs#paramcd='CBOR'
         ,group_legend_title=Confirmed Best Response
         ,marker_var=%str(ady#adam.adintdt#paramcd='PRGCLNDT'\ady#adam.adrs#paramcd='NEWLIND' and avalc='Y'\(trtedt-trtsdt)+1#adam.adsl#EOTDT eq . and SAFFL = 'Y')
         ,marker_legend_label=Clinical Progression\New Lesion\Treatment Ongoing
         ,marker_legend_title=Event Description
         ,subgrp_crit=%str(acohort='Cohort 1'#Cohort 1\acohort='Cohort 2'#Cohort 2\acohort in ('Cohort 1' 'Cohort 2')#Cohort 1 + Cohort 2)   
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
