/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     f_eff_swimmer_001a.sas     
 * DESCRIPTION:      Template program to create Swimmer Plot of Timepoint Response.
 *                   (Group: BOR. Bar: Treatment Duration. Markers: Death, Ongoing. Axis table: IHC and Region) 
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

%JM_TEMPLATES(jm_pointsize=9);

%*-----------------------------------------------------------------*
|jm_fig_dur_swimmer.
*------------------------------------------------------------------;

%JM_FIG_DUR_SWIMMER(
         analysis_set=%str(adam.adrs(where = (PARAMCD = 'OVRLRESP' and SAFFL = 'Y' and DERWHY eq ''))\adsl_(keep=usubjid acohortn asexn acntryn startdy subjid saffl acohort trtdurd dthdt trtsdt eosdt ongody where=(saffl='Y')))
         ,bar_start_var=startdy
         ,bar_end_var=%str(trtdurd)
         ,bar_legend=%str(Time from First Dose to Treatment Duration End)
         ,marker_var=(dthdt-trtsdt)+1\ongody
         ,marker_legend=Death\Treatment Ongoing
         ,yaxis_table_var=%str(ihccnt#adam.adsl\region1#adam.adsl)
         ,yaxis_table_label=%str(IHC\Region)
         ,datalabel_id=avalc
         ,datalabel_var=ady
         ,group_var=avalc#adam.adrs#paramcd='CBOR'       
         ,group_legend_title=Best Overall Response
         ,subgrpvar=acohortn\acntryn
         ,subgrpvar_fmt=cohort\country
         ,subgrpvar_label=Cohort\Country
         ,nsubjperpage=44
         );

%*-----------------------------------------------------------------*
|Delete Work Library Data and Check for Log Issues.
*------------------------------------------------------------------;

%JM_DEL_DT_END; 
