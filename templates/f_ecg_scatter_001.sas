/*************************************************************************
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global
 * PROGRAMMER:
 * DATE CREATED:      02/26/2023
 * PROGRAM NAME:      f_ecg_scatter_001.sas
 * DESCRIPTION:       Template program to create "Scatterplot of 12-Lead Electrocardiogram
 *                    Baseline QTc vs Worst-Case Post-Baseline QTc" Figure
 * DATA SETS USED:
 * PARAMETER: TRTVAR          - Treatment (or grouping) Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADEG_SUBSET     - ADEG subset condition to select worst case post baseline records of QTCf parameter. EX: SAFFL='Y' and WCPBLFL='Y' and paramcd in ('QTCFAG') 
 *                            - if ADEG does not contain worst case post baseline flag and the requirement is to select the maximum value record, select all post-baseline records for QTCf 
 *                            - parameter. EX: SAFFL='Y' and APBLFL='Y' and paramcd in ('QTCFAG') 
 *            XAXIS_LAB          - X-axis label.
 *              YAXIS_LAB          - Y-axis label.
 *              XAXIS_LINEAROPTS- X-axis linear options.EX:viewmin=300 viewmax=500 tickvaluesequence=(start=300 end=500 increment=50)
 *              YAXIS_LINEAROPTS- Y-axis linear options.EX:viewmin=300 viewmax=500 tickvaluesequence=(start=300 end=500 increment=50)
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

%macro f_ecg_scatter_001 (
            adeg_subset=%str(saffl="Y" and paramcd="QTCFAG" and avisitn gt 99 and anl01fl='Y'),
            trtvar=BLMEDGR,
            xaxis_lab=QTcF (msec): Baseline,
            yaxis_lab=QTcF (msec): Post-dose worst-case,
            xaxis_linearopts=%str(viewmin=300 viewmax=500 tickvaluesequence=(start=300 end=500 increment=50)),
            yaxis_linearopts=%str(viewmin=300 viewmax=500 tickvaluesequence=(start=300 end=500 increment=50)),
            graph_height=4.6in,
            graph_width=8.5in,
            legend_lab=Baseline Medication Group,
            rep_suffix = 
            );

    *-----------------------------------------------------------------;
    *INCLUDE THE TLF DEFAULTS FOR THE POPULATION AND DATASETS.;
    *UPDATE ANY DEFAULTS AS REQUIRED FOR THE TABLE;
    *-----------------------------------------------------------------;
    %JM_TLF_PRE(dtnames=adeg);

    data adeg;
        set adeg;
        where &adeg_subset.;
        trtn=&TRTVAR.N;
        trt=&TRTVAR.;
    run;

    %let figobs=0;
    data _null_;
        if 0 then set adeg nobs=n;
        call symputx('figobs',n);
        stop;
    run;
 
    %if &figobs gt 0 %then %do;

    proc sort data = adeg out = wcpb;
        by usubjid trtn paramcd;
        where ^missing(trtn);
    run;

    data wcpb;
        set wcpb;
        by usubjid trtn paramcd;
        retain wcpb_var;
        if first.trtn then
            wcpb_var =.;
        if aval>wcpb_var then
            wcpb_var =aval;
    run;

    data wcpb;
        set wcpb;
        by usubjid trtn paramcd;
        if last.paramcd;
    run;

    %let xaxis_var=base;
    %let yaxis_var=wcpb_var;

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
    %JM_ODSOPEN (jm_outreport= , jm_bodytitleopt=0, jm_style=tlfstyle, jm_pointsize=);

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
            dynamic &xaxis_var &yaxis_var;
            begingraph / border = false  datacolors=(blue red);
                layout overlay /
                    xaxisopts=( label="&xaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New") 
                                    linearopts = (&xaxis_linearopts minorticks=true thresholdmin=1 thresholdmax=1) offsetmin = 0)
                    yaxisopts=( label="&yaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New") 
                                    linearopts = (&yaxis_linearopts minorticks=true thresholdmin=1 thresholdmax=1) offsetmin = 0);
                    scatterplot x=&xaxis_var. y=&yaxis_var. / name='scatterplot1'
                        group = &trtvar. ;
                    discretelegend 'scatterplot1' / opaque=false border=true halign=center valign=bottom displayclipped=true across=1 order=rowmajor
                        location=outside valueattrs=(size=9pt family="Courier New") title="&legend_lab." titleattrs=(weight=bold color=black size=9 family="Courier New");

                    referenceline y=500 / curvelabel=label lineattrs=(color=magenta pattern=dash);
                    referenceline y=450 / curvelabel=label lineattrs=(color=gold pattern=dash);
                    referenceline x=500 / curvelabel=label lineattrs=(color=magenta pattern=dash);
                    referenceline x=450 / curvelabel=label lineattrs=(color=gold pattern=dash);

                    lineparm x=0 y=0 slope=1 /  name="e" legendlabel="&yaxis_lab.=Baseline" lineattrs=(color=green );
                    lineparm x=0 y=30 slope=1 /  name="e1" legendlabel="&yaxis_lab.=Baseline+30" lineattrs=(color=cyan );
                    lineparm x=0 y=60 slope=1 /  name="e2" legendlabel="&yaxis_lab.=Baseline+60" lineattrs=(color=brown );

                    discretelegend 'e2' 'e1' 'e' / opaque=false border=false halign=left valign=top displayclipped=true across=1 order=rowmajor
                        location=inside valueattrs=(size=6pt family="Courier New");

                    *drawline x1=0 y1=0 x2=100 y2=100 / x1space=wallpercent y1space=wallpercent x2space=wallpercent y2space=wallpercent lineattrs=GraphReference;
                    *drawline x1=0 y1=330 x2=470 y2=100 / x1space=wallpercent y1space=datavalue x2space=datavalue y2space=wallpercent lineattrs=GraphReference;
                    *drawline x1=0 y1=360 x2=440 y2=100 / x1space=wallpercent y1space=datavalue x2space=datavalue y2space=wallpercent lineattrs=GraphReference;
                endlayout;
            endgraph;
        end;
    run;

    *-----------------------------------------------------------------;
    *SGRENDER- PROC SGRENDER TO GENERATE FIGURE;
    *-----------------------------------------------------------------;
    *** Render figure based upon template defined as FIGURE_GEN above. ***;
    proc sgrender data=wcpb template=figure_gen;
        dynamic &xaxis_var.="&xaxis_var." &yaxis_var.="&yaxis_var.";
    run;

    ods graphics off;

    *-----------------------------------------------------------------;
    *ODS CLOSE- CLOSES RTF DESTINATION;
    *-----------------------------------------------------------------;
    %JM_ODSCLOSE;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm(keep=usubjid paramcd jm_: );
        set wcpb;
        jm_plot_xvar=base;
        jm_plot_yvar=wcpb_var;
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

    %JM_ODSOPEN (jm_outreport= , jm_bodytitleopt=0, jm_style=tlfstyle, jm_pointsize=);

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

%mend f_ecg_scatter_001;

    %f_ecg_scatter_001;