/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_waterfall_001d.sas
 * DESCRIPTION:      Template program to create Waterfall Plot of %Change from Baseline in Sum of Diameters.
 *                   (Group: BOR and Datalabel: IHCCNT, 15 subjects per page) 
 * DATA SETS USED:   ADSL, ADRS, ADTR   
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
|jm_fig_sod_waterfall.
*------------------------------------------------------------------;

%JM_FIG_SOD_WATERFALL(
         analysis_set=%str(adtr(where=(paramcd='SUMDIAM' and anl01fl='Y'))\adsl_(keep=usubjid subjid saffl ihccnt ihccnt1 ihccnt2 dxdiagf where=(saffl='Y')))
         ,group_var=avalc#adam.adrs#paramcd='CBOR'
         ,group_var_fmt=      
         ,group_legend_title=Best Overall Response    
         ,nbarsperpage=15
         ,datalabel_var=ihccnt 
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
