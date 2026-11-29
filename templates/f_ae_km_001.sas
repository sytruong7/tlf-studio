/************************************************************************* 
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        
 * DATE CREATED:      02/26/2023
 * PROGRAM NAME:      f_ae_km_001.sas
 * DESCRIPTION:       Template program to create "K-M Plot of Time to Adverse Event Leading to 
 *                    Treatment Discontinuation" Figure
 * DATA SETS USED:    ADTTE
 * PARAMETER: TRTVAR          - Treatment (or grouping) Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADTTE_SUBSET    - ADTTE subset condition to select time to adverse events leading to d/c. EX: saffl='Y' and paramcd ="DOR365"
 *            ATRISK_RANGE      - X-axis range for number at risk. EX:0 to 550 by 50
 *            XAXIS_LAB          - X-axis label.
 *              YAXIS_LAB          - Y-axis label.
 *              XAXIS_LINEAROPTS- X-axis linear options.EX:viewmin=0 viewmax=550 tickvaluesequence=(start=0 end=550 increment=50)
 *              YAXIS_LINEAROPTS- Y-axis linear options.EX:viewmin=0 viewmax=1 tickvaluesequence=(start=0 end=1 increment=0.2)  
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

%macro f_ae_km_001 (
            adtte_subset=%str(saffl='Y' and paramcd ="DOR365"),
            trtvar=trta,
            atrisk_range=0 to 550 by 50,
            xaxis_lab=Time from start of treatment (days),
            yaxis_lab=Probability of being event free,
            xaxis_linearopts=%str(viewmin=0 viewmax=550 tickvaluesequence=(start=0 end=550 increment=50)),
            yaxis_linearopts=%str(viewmin=0 viewmax=1 tickvaluesequence=(start=0 end=1 increment=0.2)),    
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

    *** Sort the input dat before generating a figure ***;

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
    ods output survivalplot=surv;

    *** Compute the Kaplan-Meier estimates of survival probabilities ***;
    proc lifetest data=adtte  method=km plots=(survival(atrisk(atrisktick maxlen=6 outside)=&atrisk_range.));
        strata trt;
        time aval*cnsr(1);
        ods output  censoredsummary=censum;
        ods output quartiles=quart;
    run;

    ods graphics off;

    data ev_cnt;
        set censum;
        evt="(events: "||strip(put(failed,best.))||'/'||strip(put(total,best.))||'),';
        keep total trt failed evt stratum;
        where stratum ne .T;
        rename stratum=stratumnum;
    run;

    proc sort;
        by stratumnum;
    run;

    *** Create a dataset med from the quart data formating variables into standard values and type ***;
    data med;
        set quart;
        length llt est ult  $50. med $200.;
        where percent=50;

        if estimate=. then
            est='NE';
        else est=strip(put(estimate,10.2));

        if LowerLimit=. then
            llt='NE';
        else llt=strip(put(LowerLimit,7.2));

        if upperlimit=. then
            ult='NE';
        else ult=strip(put(upperlimit,7.2));
        med='median: '||trim(est)||' ('||trim(llt)||', '||trim(ult)||')';
        keep trt med stratum;
        rename stratum=stratumnum;
    run;

    proc sort data=surv out=surv;
        by stratumnum time;
    run;

    data surv;
        set surv;
        by stratumnum time;
        length _sur $20; retain _sur; 
        if first.stratumnum then call missing(_sur);
        if n(survival) then _sur=put(round(survival,0.1),8.1);
    run;

    data medev;
        merge  surv med ev_Cnt;
        by stratumnum;
    run;

    *** Define a variable VAR based upon STATUMNUM and concatenating variables EVT and MED ***;
    data cy(keep=stratumnum var);
        length var $300;
        set medev;
        var=catx(' ',trt,evt,med);
    run;

    proc sort data=cy nodupkey;
        by stratumnum var;
    run;

    data _null_;
        set cy end=eof;
        call symputx(compress('n'||strip(put(stratumnum,best.))),var);
        if eof then call symputx('nt',cats(_n_));
    run;

    *** Modifies the 'medev' data set by rounding 'survival' and 'censored' variables ***;
    data fin1;
        length jm_legend jm_atrisk_legend $300.;
        set medev;
        label jm_atrisk_value='Number of participants at risk';

        if n(tatrisk) then jm_atrisk_value=strip(put(atrisk,best.));
        if ^missing(jm_atrisk_value) then jm_atrisk_value=catx('/',jm_atrisk_value,_sur);
        jm_atrisk_time=tatrisk;
        jm_atrisk_legend=trt;

        jm_stratumnum=stratumnum;

        jm_legend=catx(' ',trt,evt,med);
        jm_plot_xvar=time;        

        if survival ne . then
            jm_plot_yvar=round(survival,.1);

        if censored ne . then
            jm_plot_censored=round(censored,.1);
        jm_event=event;

    run;

    %let xaxis_v=jm_plot_xvar;
    %let yaxis_v=jm_plot_yvar;

    proc sql noprint;
        select max(length(jm_atrisk_legend)) into :mlen from fin1;
    quit;

    data fin1;
        set fin1;
        len=&mlen-length(jm_atrisk_legend);
        if len >0 then jm_atrisk_legend=strip(jm_atrisk_legend)||' ';
    run;

    *-----------------------------------------------------------------;
    *INCLUDE THE TLF DEFAULTS FOR THE POPULATION AND DATASETS.;
    *UPDATE ANY DEFAULTS AS REQUIRED FOR THE TABLE;
    *-----------------------------------------------------------------;
    
    *TITLE AND FOOTNOTES;
    %JM_TF (jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);

    *-----------------------------------------------------------------;
    *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
    *-----------------------------------------------------------------;
    %JM_DATAPREP;

    *-----------------------------------------------------------------;
    *ODS OPEN- OPENS RTF DESTINATION;
    *-----------------------------------------------------------------;
    %JM_ODSOPEN (jm_outreport=, jm_bodytitleopt=0, jm_style=tlfstyle, jm_pointsize=);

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
                        labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                        linearopts=(&yaxis_linearopts.) display=(ticks tickvalues line));
                        ;
                        scatterplot x=&xaxis_v. y=&yaxis_v. / group=drug name='obs';
                        stepplot x=&xaxis_v. y=&yaxis_v. / group=drug name='curve';
                        drawtext textattrs=(size=9pt family="Courier New") "&yaxis_lab."/ x=-6 y=50 anchor=bottom
                            xspace=wallpercent yspace=wallpercent rotate=90 width=50;
                       
                        
                    endlayout;
                    layout overlay/walldisplay=none xaxisopts=(linearopts=(viewmin=0 viewmax=550) display=none) yaxisopts=(display=none)   
                        x2axisopts=(display=none );
                        axistable value=jm_atrisk_value x=jm_atrisk_time/class=jm_atrisk_legend valueattrs=(color=black size=7 family="Courier New") display=(values label) valuehalign= left valuejustify=auto
                            labelattrs=(color=black size=7 family="Courier New") headerlabel="Number of participants at risk/&yaxis_lab.:"   headerlabelattrs=(size=9pt weight=bold family="Courier New");
                    endlayout;
                endlayout;
                layout globalLegend / type=column;
                    mergedlegend 'obs' 'curve' /border=false valueattrs=(color=black size=9 family="Courier New") title="&legend_lab." titleattrs=(weight=bold color=black size=9 family="Courier New");
                    discretelegend "r" / location=outside border=true valign=top;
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

    * Apply PROC TEMPLATE code for setting style elements ;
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

%mend f_ae_km_001;

    %f_ae_km_001;
