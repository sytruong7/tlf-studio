/************************************************************************* 
 * STUDY DRUG:        Global Template Programs/Macros
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      03/01/2023
 * PROGRAM NAME:      f_dispo_line_001.sas
 * DESCRIPTION:       Template program to create "Line plot of Time to Study Discontinuation" 
 * DATA SETS USED:    
 * PARAMETER: TRTVAR          - Treatment (or grouping) Varibale Name (char). EX: if dataset has TRTAN, TRTA, pls specify TRTA
 *            ADSL_SUBSET     - ADSL subset condition to be used. EX: SAFFL='Y'
 *            ENDDT_VAR       - End of study date to calculate study duration. EX: EOSDT
 *            STARTDT_VAR     - Start date to calculate study duration. EX: TRTSDT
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

%macro f_dispo_line_001(trtvar=BLMEDGR,
            pop_flag=%str(MITTFL = "Y"),
            enddt_var = eosdt,
            startdt_var=trtsdt,
            xaxis_lab = Time from first dose (days),
            yaxis_lab =  Percentage of participants (%),
            xaxis_linearopts=%str(viewmin=0 viewmax=350 tickvaluesequence=(start=0 end=350 increment=50)),
            yaxis_linearopts=%str(viewmin=0 viewmax=100 tickvaluesequence=(start=0 end=100 increment=10)),
            graph_height=4.6in,
            graph_width=8.5in,
            legend_lab=,
            rep_suffix =  
            );

    *-----------------------------------------------------------------;
    *INCLUDE THE TLF DEFAULTS FOR THE POPULATION AND DATASETS.;
    *UPDATE ANY DEFAULTS AS REQUIRED FOR THE TABLE;
    *-----------------------------------------------------------------;
    %JM_TLF_PRE(dtnames=adsl );

    data ADSL;
        set ADSL;
        where &pop_flag.;
        eosdy=&enddt_var.-&startdt_var.+1;
        trtn=&TRTVAR.N;
        trt=&TRTVAR.;
    run;

    %let figobs=0;
    data _null_;
        if 0 then set adsl nobs=n;
        call symputx('figobs',n);
        stop;
    run;
 
    %if &figobs gt 0 %then %do;

    proc sort data=ADSL;
        by studyid usubjid trtn trt;
        where trtn ne .;
    run;

    *** Create Treatment formats for reporting ***;
    %JM_GEN_TRT_FMT(jm_indsn=adsl,jm_intrtvar=trt);
    %JM_BIGN(JM_INDSN=adsl,JM_CNTVAR=usubjid,JM_TRTVARN=trtn,JM_TRTFMT=trt,JM_BIGN_WHERE= &pop_flag.,JM_SUFFIX=1);

    proc freq data = adsl noprint;
        tables trtn*trt*eosdy/out =cnt;
    run;

    **calculate cumulative freq **;
    DATA cnt;
        set cnt;
        by trtn trt eosdy;

        if first.trtn then
            cumcnt=0;
        cumcnt+count;
    run;

    proc sql noprint;
        create table target1 as 
            select a.*,b.jm_aval_bign,a.cumcnt/b.jm_Aval_bign*100 as newpct
                from cnt as a left join jm_bign1 as b
                    on a.trtn=b.trtn 
                order by a.trtn,a.eosdy;
    quit;

    ** create dummy dataset to get zero counts for x axis**;
    proc sort data = adsl out = dumtrt(keep = trtn trt) nodupkey;
        by trtn trt;
    run;

    data dumval;
        set dumtrt;
        eosdy = 0;
        newpct = 0;
    run;

    data target2;
        set target1 dumval;
        by trtn eosdy;
    run;
    
    proc sql noprint;
        create table target as 
            select a.*,compress(b.jm_aval_bign_label,'|') as jm_grp
                from target2 as a left join jm_bign1 as b
                    on a.trtn=b.trtn 
                order by trtn, eosdy;
    quit;

    %let xaxis_var=eosdy;
    %let yaxis_var=newpct;

    proc sql noprint;
        select max(eosdy) into:refstdy from target;
    quit;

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
            begingraph / border = false datacolors=(blue red green brown yellow rose purple);
                layout lattice / rowdatarange=data columndatarange=data column2datarange=data rows=1 columns=1 rowgutter=10 columngutter=10 rowweights=(1.0 preferred) columnweights=(1.0);
                    cell;
                        layout overlay / 
                            xaxisopts=( label="&xaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                            linearopts =   (&xaxis_linearopts. thresholdmin=1 thresholdmax=1)  
                            ) 
                            yaxisopts=( label="&yaxis_lab." labelattrs=(size=9pt family="Courier New") tickvalueattrs=(size=9pt family="Courier New")
                            linearopts =   (&yaxis_linearopts. thresholdmin=1 thresholdmax=1) 
                            );
                            seriesplot x=&xaxis_var. y=&yaxis_var. /
                                name='seriesplot1' 
                                group = jm_grp 
                            ;
                            referenceline x=&refstdy / curvelabel=label lineattrs=(pattern=dash);
                            discretelegend 'seriesplot1' / opaque=false border=true halign=center valign=bottom displayclipped=true across=1 order=rowmajor 
                            location=outside valueattrs=(size=9pt family="Courier New") title="&legend_lab." titleattrs=(weight=bold color=black size=9 family="Courier New");
                        endlayout;
                    endcell;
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

    data tlfdata.&valoutnm.(keep=jm_: );
        set target;
        jm_plot_xvar=eosdy;
        jm_plot_yvar=newpct;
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

%mend f_dispo_line_001; 

    %F_DISPO_LINE_001;
