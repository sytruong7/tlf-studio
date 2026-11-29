/************************************************************************* 
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      02/25/2023
 * PROGRAM NAME:      f_lab_scatter_002.sas
 * DESCRIPTION:       Template program to create "Scatterplot of worst case post baseline of two parameters of Clinical Laboratory Data(EX:"ALT" vs AST")
 * DATA SETS USED:    ADSL,ADLB
 * PARAMETER: TRTVAR          - Treatment (or grouping) Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADLB_SUBSET     - ADLB subset condition to select worst case post baseline records of two parameters. EX: SAFFL='Y' and WCPBLFL='Y' and paramcd in ('ALT' 'AST') and aval ne .
 *                            - if ADLB does not contain worst case post baseline flag and the requirement is to select the maximum value record, select all post-baseline records for both 
 *                            - parameters. EX: SAFFL='Y' and APBLFL='Y' and paramcd in ('ALT' 'AST') and aval ne .
 *            XAXIS_PARAMCD   - PARAMCD value for X-axis. EX: ALT
 *            YAXIS_PARAMCD   - PARAMCD value for Y-axis. EX: AST
 *            XAXIS_LAB          - X-axis label.
 *              YAXIS_LAB          - Y-axis label.
 *              XAXIS_LINEAROPTS- X-axis linear options.EX:viewmin=0 viewmax=550 tickvaluesequence=(start=0 end=550 increment=50)
 *              YAXIS_LINEAROPTS- Y-axis linear options.EX:viewmin=0 viewmax=100 tickvaluesequence=(start=0 end=100 increment=20)
 *            GRAPH_HEIGHT    - Graph height. EX: 4.5in or 12cm
 *              GRAPH_WIDTH     - Graph width. EX: 8.5in or 20cm
 *              LEGEND_LAB      - Legend label for group variable. EX: Baseline Medication Group
 *            
 ************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

%macro f_lab_scatter_002(trtvar=BLMEDGR,
            adlb_subset=%str(SAFFL='Y' and avisitn gt 99 and paramcd in ('ALT' 'AST') and anl01fl = 'Y' and aval ^= .),
            xaxis_paramcd = ALT ,
            xaxis_lab = ALT worst-case post-baseline (U/L),
            yaxis_paramcd = AST,
            yaxis_lab= AST worst-case post-baseline (U/L),
            xaxis_linearopts=%str(viewmin=0),
            yaxis_linearopts=%str(viewmin=0),
            graph_height=4.6in,
            graph_width=8.5in,
            legend_lab=,
            rep_suffix = 
            );

    *-----------------------------------------------------------------;
    *INCLUDE THE TLF DEFAULTS FOR THE POPULATION AND DATASETS.;
    *UPDATE ANY DEFAULTS AS REQUIRED FOR THE TABLE;
    *-----------------------------------------------------------------;
    %jm_tlf_pre(dtnames=adlb);

    ***Preprocessing Data***;
    data ADLB;
        set ADLB;
        where &adlb_subset.;
        trtn=&TRTVAR.N;
        trt=&TRTVAR.;
    run;

    %let figobs=0;
    data _null_;
        if 0 then set adlb nobs=n;
        call symputx('figobs',n);
        stop;
    run;
 
    %if &figobs gt 0 %then %do;

    proc sort data=ADLB;
        by studyid usubjid trtn;
        where trtn ne .;
    run;

    ***X-axis param***;
    data target1;
        set adlb;
        by studyid usubjid trtn;
        if paramcd = "&xaxis_paramcd";
          px= ABS(AVAL);
    run;

    proc sort data = target1;
        by usubjid trtn aval;
    run;

    Data target1;
        set target1;
        by usubjid trtn;
        if last.trtn;
    run;

    ***Y-axis param***;
    data target2;
        set adlb;
        by studyid usubjid trtn;
        if paramcd = "&yaxis_paramcd";
         py= ABS(AVAL);
    run;

    proc sort data = target2;
        by usubjid trtn aval;
    run;

    Data target2;
        set target2;
        by usubjid trtn;
        if last.trtn;
    run;

    Data target;
        merge target1(keep=usubjid trtn trt px) target2(keep=usubjid trtn trt py);
        by usubjid trtn;
    run;
    
    %let xaxis_var=px;
    %let yaxis_var = py;

    *-----------------------------------------------------------------;
    *TITLE AND FOOTNOTES;
    *-----------------------------------------------------------------;
    %JM_TF (jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);

    *-----------------------------------------------------------------;
    *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
    *-----------------------------------------------------------------;
    %JM_DATAPREP;

    *-----------------------------------------------------------------;
    *ODS OPEN- OPENS RTF DESTINATION;
    *-----------------------------------------------------------------;
    %JM_ODSOPEN(jm_outreport= , jm_bodytitleopt=0, jm_style=tlfstyle, jm_pointsize=);
    
    *-----------------------------------------------------------------;
    *PROC TEMPLATE CODE FOR STYLE ELEMENT;
    *-----------------------------------------------------------------;
    %JM_TEMPLATES;

    options nonumber nobyline;
    options formchar='|_---|+|---+=|-/\<>*';
    ods escapechar "^" noproctitle;
    ods rtf nogtitle nogfootnote;
    ods graphics on/height=&graph_height width=&graph_width;

    *-----------------------------------------------------------------;
    *TEMPLATE- PROC TEMPLATE TO MODIFY FIGURE APPEARANCE;
    *-----------------------------------------------------------------;
    *** Generate the graph template ***;
    proc template;
        define statgraph figure_gen;
            dynamic _XAXIS _AVAL_SAA;
            begingraph / border = false datacolors=(blue red green brown yellow rose purple);
                layout overlay / 
                    xaxisopts=( label= "&xaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                        linearopts = (&xaxis_linearopts thresholdmin=1 thresholdmax=1 ) ) 
                    yaxisopts=( label= "&yaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                        linearopts = ( &yaxis_linearopts thresholdmin=1 thresholdmax=1) 
                    ) 
                ;
                    scatterplot x=&xaxis_var. y=&yaxis_var. /
                        name='scatterplot1' 
                        group = trt
                    ;
                    discretelegend 'scatterplot1' 'scatterplot2' / opaque=false border=true halign=center valign=bottom displayclipped=true across=1 order=rowmajor 
                    location=outside valueattrs=(size=9pt family="Courier New") title="&legend_lab." titleattrs=(weight=bold color=black size=9 family="Courier New");
                endlayout;
            endgraph;
        end;
    run;

    *-----------------------------------------------------------------;
    *SGRENDER- PROC SGRENDER TO GENERATE FIGURE;
    *-----------------------------------------------------------------;
    *** Render figure based upon template defined as FIGURE_GEN above. Update dataset name TEST ***;
    proc sgrender data=target template=figure_gen;
    run;

    ods graphics off;

    *-----------------------------------------------------------------;
    *ODS CLOSE- CLOSES RTF DESTINATION;
    *-----------------------------------------------------------------;
    %JM_ODSCLOSE;

    *OUTPUT REPORTING DATASET;
    
    data tlfdata.&valoutnm(keep=usubjid jm_: );
        set target;
        jm_plot_xvar=px;
        jm_plot_yvar=py;
        jm_legend=trt;
    run;

    %end;

    %else %do;

    *-----------------------------------------------------------------;
    *Null Table;
    *-----------------------------------------------------------------;
    
    data jm_aval_nulldata;
        length pageno 8 jm_aval_namec jm_aval_label $2000;
        label jm_aval_label="(*ESC*){nbspace 2}";
        call missing(pageno, jm_aval_namec, jm_aval_label);
    run;

    %JM_TEMPLATES;

    %JM_ODSOPEN(jm_outreport= , jm_bodytitleopt=0, jm_style=tlfstyle, jm_pointsize=);

    %JM_AVAL_REPORT(jm_indsn=jm_aval_nulldata
                    ,jm_col2var=jm_aval_label
                    ,jm_cellwidth=0.6        
                    ,jm_reptype=Listing
                    );

    %JM_ODSCLOSE;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set jm_aval_nulldata;
    run;

    %end;

    *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;

    %JM_DEL_DT_END;

%mend f_lab_scatter_002;

    %f_lab_scatter_002;
