/************************************************************************* 
 * STUDY DRUG:       Global Template Programs/Macros
 * PROTOCOL NO:      Global  
 * PROGRAMMER:       Contributor
 * DATE CREATED:     1/18/2024
 * PROGRAM NAME:     t_eff_dor_pfs_os_001b.sas 
 * DESCRIPTION:      Template program to create Efficacy DOR, PFS, and OS Table by Subgroup.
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

%JM_TLF_PRE;

%*-----------------------------------------------------------------*
|jm_sum_bor
*------------------------------------------------------------------;

%JM_SUM_DOR_PFS_OS(
            pop_set=adsl_(where=(SAFFL='Y'))
            ,adtte_set=adtte(where=(paramcd in ('DORM' 'PFSM' 'DEATHM')))
            ,out_ds=jm_aval_trans2
            ,trtvar=acohort
            ,trt_total_label=
            ,paramcd=DORM\PFSM\DEATHM
            ,paramcd_label=DOR\PFS\OS
            ,pop_label=%str(No. of Participants Enrolled)
            ,timelist=3 6 12\3 6 12\6 12 18
            ,subgrpvar=asexn
            ,subgrpvar_fmt=sex
        );

%*-----------------------------------------------------------------*
|Pagebreak.
*------------------------------------------------------------------;

%JM_PGBRK(jm_indsn1=
         ,jm_indsn2=jm_aval_trans2
         ,jm_breakcnt=17
         ,jm_contopt=Y
         ,jm_groupopt=Y
         ,jm_outdsn=jm_aval_allreport1
         ,jm_reptype=Table
         ,jm_fcol_width=55
         ); 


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

%let _DEFAULT_BOX=Statistic;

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
