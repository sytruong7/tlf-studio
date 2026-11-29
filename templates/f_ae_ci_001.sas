/************************************************************************* 
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      02/26/2023
 * PROGRAM NAME:      f_ae_ci_001.sas
 * DESCRIPTION:       Template program to create "Cumulative Incidence of Adverse Events
 *                    Leading to Treatment Discontinuation " Figure
 * DATA SETS USED:    ADTTE
 * PARAMETER: TRTVAR          - Treatment (or grouping) Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADTTE_SUBSET    - ADTTE subset condition to select time to adverse events leading to d/c. EX: saffl='Y' and paramcd ="DOR365"
 *            ATRISK_RANGE      - X-axis range for number at risk. EX:0 to 550 by 50
 *            XAXIS_LAB          - X-axis label.
 *              YAXIS_LAB          - Y-axis label.
 *              XAXIS_LINEAROPTS- X-axis linear options.EX:viewmin=0 viewmax=550 tickvaluesequence=(start=0 end=550 increment=50)
 *              YAXIS_LINEAROPTS- Y-axis linear options.EX:viewmin=0 viewmax=100 tickvaluesequence=(start=0 end=100 increment=20)  
 *            GRAPH_HEIGHT    - Graph height. EX: 4.5in or 12cm
 *              GRAPH_WIDTH     - Graph width. EX: 8.5in or 20cm
 *              LEGEND_LAB      - Legend label for group variable. EX: Dose Level 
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

options mprint mlogic merror;

%macro f_ae_ci_001 (
            adtte_subset=%str(saffl='Y' and paramcd ="DOR365"),
            trtvar=trta,
            atrisk_range=0 to 550 by 50,
            xaxis_lab=Time from start of treatment (days),
            yaxis_lab=Cumulative incidence (%),
            xaxis_linearopts=%str(viewmin=0 viewmax=550 tickvaluesequence=(start=0 end=550 increment=50)),
            yaxis_linearopts=%str(viewmin=0 viewmax=100 tickvaluesequence=(start=0 end=100 increment=20)),
            graph_height=4.6in,
            graph_width=8.5in,
            legend_lab=,
            rep_suffix =     
            );

    *-----------------------------------------------------------------;
    *INCLUDE THE TLF DEFAULTS FOR THE POPULATION AND DATASETS.;
    *UPDATE ANY DEFAULTS AS REQUIRED FOR THE TABLE;
    *-----------------------------------------------------------------;
    %JM_TLF_PRE(dtnames=adtte);

    data adtte;
        set adtte;
        where &adtte_subset;
        trtn=&trtvar.n;
        trt=&trtvar;
    run;
    
    %let figobs=0;
    data _null_;
        if 0 then set adtte nobs=n;
        call symputx('figobs',n);
        stop;
    run;
     
    %if &figobs gt 0 %then %do;

    proc sort data=adtte;
        by usubjid trtn;
    run;

    ods listing close;
    ods graphics on;

    ods output failureplot=surv;

    proc lifetest data=adtte  method=km plots=survival(failure atrisk(atrisktick maxlen=6 outside)=&atrisk_range.) alpha=0.05;
        strata trt;
        time aval*cnsr(1);
        ods output censoredsummary=censum;
    run;

    ods graphics off;

    data ev_cnt;
        set censum;
        evt="(events: "||strip(put(failed,best.))||'/'||strip(put(total,best.))||')';
        keep total trt failed evt stratum;

        where stratum ne .T;
        rename stratum=stratumnum;
    run;

    proc sort;
        by stratumnum;
    run;

    data surv;
        set surv;
        trt = stratum;        
    run;

    data medev;
        merge  surv  ev_Cnt(drop=trt);
        by stratumnum;
    run;

    *** Define a variable VAR based upon STATUMNUM and concatenating variables EVT and MED ***;
    data cy(keep=stratumnum var);
        set medev;
        var=catx(' ',trt,evt);
    run;

    proc sort data=cy nodupkey;
        by stratumnum var;
    run;

    data _null_;
        set cy end=eof;
        call symputx(compress('n'||strip(put(stratumnum,best.))),var);
        if eof then call symputx('nt',cats(_n_));
    run;

    data fin2;
        merge surv ev_Cnt(keep = stratumnum evt);
        by stratumnum;
    run;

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

    data fin1
         tlfdata.&valoutnm.(keep=jm_: );
        length jm_legend jm_atrisk_legend $300.;
        set fin2(drop = stratum survival censored);
        label jm_atrisk_value='Number of participants at risk';

        if n(tatrisk) then jm_atrisk_value=strip(put(atrisk,best.));
        jm_atrisk_time=tatrisk;
        jm_atrisk_legend=trt;

        jm_stratumnum=stratumnum;

        jm_legend=catx(' ',trt,evt);
        jm_plot_xvar=time;        

        if _1_survival_ ne . then
            jm_plot_yvar=round(_1_survival_,.01)*100;

        if _1_censored_ ne . then
            jm_plot_censored=round(_1_censored_,.01)*100;
        jm_event=event;

    run;

    %let xaxis_v=jm_plot_xvar;
    %let yaxis_v=jm_plot_yvar;

    options nonumber nobyline;
    options formchar='|_---|+|---+=|-/\<>*';
    ods escapechar "^" noproctitle;
    ods rtf nogtitle nogfootnote;
    ods graphics on/height=&graph_height width=&graph_width;

    *-----------------------------------------------------------------;
    *TEMPLATE- PROC TEMPLATE TO MODIFY FIGURE APPEARANCE;
    *-----------------------------------------------------------------;
    %let color=red\blue\green\brown\yellow\rose\purple;
    %let line=1\4\8\2\14\34\42;
    %let symbol=circle\plus\X\triangle\square\diamond\star;
    
    *** Generate the graph template ***;
    proc template;
        define statgraph figure_gen;
            dynamic &xaxis_v. &yaxis_v.;
            begingraph / border = false;
                discreteattrmap name='drug'/ignorecase=true;
                %do i=1 %to &nt;
                    %let c&i=%sysfunc(scan(&color,&i,\));
                    %let l&i=%sysfunc(scan(&line,&i,\));
                    %let s&i=%sysfunc(scan(&symbol,&i,\));
                    value "&&n&i."/lineattrs=(color=&&c&i pattern=&&l&i) markerattrs=(symbol=&&s&i color=&&c&i);
                %end;

                enddiscreteattrmap;
                discreteattrvar attrvar=drug var=jm_legend attrmap='drug';
                layout lattice/ rows=2 columns=1 columngutter=10  rowweights=(1.0 preferred);
                    layout overlay/
                        xaxisopts=(  OffSetMin = .03 OffsetMax = .03 
                        labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                        linearopts=(&xaxis_linearopts. thresholdmax=1) label="&xaxis_lab.")

                        yaxisopts=(GridDisplay = On GridAttrs = (Pattern = 3 Color = CXC0C0C0) 
                        tickvalueattrs=(size=9pt family="Courier New")
                        linearopts=(&yaxis_linearopts.) display=(ticks tickvalues line));
                        ;
                        scatterplot x=&xaxis_v. y=&yaxis_v. / group=drug name='obs';
                        stepplot x=&xaxis_v. y=&yaxis_v. / group=drug name='curve';
                        drawtext textattrs=(size=9pt family="Courier New") "&yaxis_lab."/ x=-6 y=50 anchor=bottom
                            xspace=wallpercent yspace=wallpercent rotate=90 width=50;
                    endlayout;
                    layout overlay/walldisplay=none xaxisopts=(linearopts=(&xaxis_linearopts.) display=none) yaxisopts=(display=none)   
                        x2axisopts=(display=none);
                        axistable value=jm_atrisk_value x=jm_atrisk_time/class=jm_atrisk_legend valueattrs=(color=black size=9 family="Courier New") display=(values label) valuehalign= left valuejustify=auto
                            labelattrs=(color=black size=9 family="Courier New") labelposition=min labeljustify=left headerlabel="Number of participants at risk:"   headerlabelattrs=(size=10pt weight=bold family="Courier New");
                    endlayout;
                endlayout;
                layout globalLegend / type=column;
                    mergedlegend 'obs' 'curve'/border=false valueattrs=(color=black size=9 family="Courier New") 
                    title="&legend_lab." titleattrs=(weight=bold color=black size=9 family="Courier New");
                endlayout;
            endgraph;
        end;
    run;

    *-----------------------------------------------------------------;
    *SGRENDER- PROC SGRENDER TO GENERATE FIGURE;
    *-----------------------------------------------------------------;
    *** Render figure based upon template defined as FIGURE_GEN above. Update dataset name TEST ***;
    proc sgrender data=fin1 template=figure_gen;
        dynamic &xaxis_v.="&xaxis_v." &yaxis_v.="&yaxis_v.";
    run;

    ods graphics off;

    *-----------------------------------------------------------------;
    *ODS CLOSE- CLOSES RTF DESTINATION;
    *-----------------------------------------------------------------;
    %JM_ODSCLOSE;

    *OUTPUT REPORTING DATASET;

    data tlfdata.&valoutnm.;
        set fin1;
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

%mend f_ae_ci_001; 

    %f_ae_ci_001;
