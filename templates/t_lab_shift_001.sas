/*************************************************************************
 * STUDY DRUG:        Global 
 * PROTOCOL NO:       GWEP191861
 * PROGRAMMER:        Contributor
 * DATE CREATED:      30Nov2023
 * PROGRAM NAME:      t_lab_shift_nr.sas
 * DESCRIPTION:       
 * DATA SETS USED:    ADLB and ADSL

 ** MACRO VARIABLE USAGE NOTES:
 * TRTVAR= BLMEDGR, --> Characer Treatment Variable (without n) from ADSL/ADLB to be used for Summary. 
 * eg: if you have TRT01A, TRT01AN then use TRTVAR=TRT01A. 
 * Program will automatically pick both character and numeric treatment variables **;
 * ADLB_SUBSET=%STR(parcat1n=3 and ANL01FL='Y' AND PARAMN LE 302),  --> Subset condition to select records from data.
 * BASECATVAR=BNRIND --> This is Baseline Cateogry variable name ex: BNRIND, BTOXGR etc.
 * POSTCATVAR=ANRIND  --> This is Post-Baseline Cateogory variable name. ex: ANRIND, ATOXGR etc.
 * tab_page_size=16,  --> Number of records per page for proper page break. Default is 16.
 * drop_missing_row=N,  --> Y/N: if the value is Y then MISSING ROW will be deleted.Default is N.
 * drop_missing_column=N,  --> Y/N: if the value is Y then MISSING COLUMN will be deleted.Default is N.
 * drop_zero_rows=N,  --> Y/N: if the value is Y then the records with ZERO count across all treatments will be deleted.
 * Default is N.
 * BIGN_DATA=ADLB  --> ADSL or any other ADAM dataset name: 
 * --> if ADSL then the program will use BIGN from ADSL for denominator. 
 * The BIGN from ADSL will be displayed next to treatment label.
 * --> Otherwise: #of subjects with non-missing baselin and post-baseline ANRIND with in each visit will be
 * used as denominator. 
 * The N= number of subjects with both baseline and postbaseline data for the parameter/visit
 * will be displayed next to treatment label.
 * ***************************************************************************
 * PROGRAM MODIFICATION LOG
 * ***************************************************************************
 * Programmer:    
 * Date:          
 * Description:   
 * *************************************************************************/;

*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;

%JM_INIT;

*CLEAN WORK LIBRARY AND LOG;

%JM_DEL_DT_START;

proc format;
    value $lbshftnrc
        1="Low"
        2="Normal"
        3="High"
        4="Total"
        99="Missing"
    ;
   value $lbshftnr
        "Low"=1
        "Normal"=2
        "High"=3
        "Total"=4
        "Missing"=99
    ;
    value $lbshfttxc
        "Toxically Low"=1
        "Toxically Normal"=2
        "Toxically High"=3
        "Total"=4
        "Missing"=99
    ;
   value $lbshftgrc
      "Normal"=1
      "Grade 1"=2
      "Grade 2"=3
      "Grade 3"=4
      "Grade 4"=5
      "Total"=6
      "Missing"=99
   ;
run;

%macro t_lab_shift_001(
                TRTVAR              = blmedgr, 
                ADSL_SUBSET         = %str(blmedgrn ne . and SAFFL = "Y"), 
                ADLB_SUBSET         = %str(strip(upcase(parcat1)) in ('HEMATOLOGY') and ((anl01fl = 'Y' and anl05fl = "Y" and avisitn in(203 407)) or ablfl = 'Y') and paramcd  not in('ALT' 'AST' 'GGT')),
                BASECATVAR          = bnrind,
                POSTCATVAR          = anrind,
                tab_page_size       = 13,
                numtrt_per_page     = 2,
                drop_missing_row    = N,
                drop_missing_column = N,
                drop_zero_rows      = N,
                BIGN_DATA           = ADLB,
                pop_flag            = saffl,
                rep_suffix          = ,
                shift_fmt           = $lbshftnrc,
                shift_infmt         = lbshftnr
    );

    **Call Pre-processing Macro **;
    %JM_TLF_PRE(dtnames=adsl adlb);

    data _null_;
        tab_span_header='Baseline';
        call symputx("_DEFAULT_SPAN_HEAD",strip(tab_span_header));
    run;

    proc format lib=work cntlout=shift_list;
        select &shift_fmt.;
    run;

    %global shift_list miss_shift_cat tot_shift_cat;

    proc sql noprint;
      select distinct "trtn"||strip(start) into: shift_trt_list separated by ' ' from shift_list;
        select distinct strip(start) into: shift_list separated by ',' from shift_list;
        select distinct strip(start) into: miss_shift_cat from shift_list where index(label,'Missing') gt 0;
        select count(distinct strip(start)) into: tot_shift_cat from shift_list;
    quit;

    %put &miss_shift_cat. &shift_list. &tot_shift_cat.;

    **Read ADSL dataset and subset as needed**;
    proc sort data=ADSL out=adsl(keep=studyid usubjid subjid &trtvar.N &trtvar. rename=(&trtvar.N=trtn &trtvar.=trt));
        by studyid usubjid &trtvar.N &trtvar.;
        where &adsl_subset. and not missing(&trtvar.N);
    run;

    *** Create a macro variable for storing ADAE dataset name from the list of datasets ***;
    data     ADLB 
            adlbpost(keep=usubjid trtn trt paramcd param avisitn avisit base_post paramn &postcatvar.) 
            adlbbase(keep=usubjid trtn trt paramcd param paramn &postcatvar. rename=(&postcatvar.=&basecatvar.));
        set ADLB;
        where &adlb_subset.;
        trtn=&trtvar.N;
        trt=&trtvar.;
        if not missing(&postcatvar.) and not missing(&basecatvar.) and ablfl ne 'Y' then base_post='Y';
        output adlb;
        if ablfl ne 'Y' then output adlbpost;
        else if ablfl eq 'Y' then output adlbbase;
    run;

    **Create format for AVISIT **;
    proc sql noprint;
        create table avisfmt as
        select distinct avisitn as start,strip(avisit) as label,'avisit' as fmtname
        from adlbpost
        where trtn ne . and avisitn ne .
        order by avisitn;

        select distinct start into: postbase_avisitn separated by ','
        from avisfmt;
        select distinct avisitn into: base_avisitn 
        from adlb where ablfl='Y';
    quit;
    %put &postbase_avisitn &base_avisitn;

    proc format cntlin=avisfmt;
    run;

    **Populate &basecatvar. for all postbaseline visits **;
    data adlbbase;
        set adlbbase;
        do avisitn=&postbase_avisitn.;
            output;
        end;
    run;

    proc sort data=adlbbase;
        by usubjid paramcd avisitn;
    run;
    proc sort data=adlbpost;
        by usubjid paramcd avisitn;
    run;

    **Merge &basecatvar. & &postcatvar. **;
    data adlbboth;
        length avisit $200;
        merge adlbbase adlbpost;
        by usubjid trtn trt paramcd paramn param avisitn;
        if avisitn ne . then avisit=strip(put(avisitn,avisit.));
    run;

    **Create Dummy - all subjects from ADSL, with all parameters and all visits in ADLB**;
    proc sql;
        create table dummyparm as 
        select a.*,b.*
        from (select distinct paramcd, param,paramn from adlbboth where paramcd ne '') as a, 
        (select distinct avisitn,avisit from adlbboth where avisit ne '') as b
           order by a.paramn,b.avisitn;
        create table dummyadsl as

        select a.*,b.*
        from adsl as a, dummyparm as b
        order by a.usubjid,b.paramcd,b.avisitn;
    quit;

    **Populate &postcatvar., &basecatvar. and BASE_POST flag from ADLB dataset after merging with DUMMY dataset created above**;
    proc sql;
        create table adlb_ as
        select a.*,b.&postcatvar.,b.&basecatvar.,b.base_post
        from dummyadsl as a left join adlbboth as b
        on a.usubjid=b.usubjid and a.paramcd=b.paramcd and a.avisitn=b.avisitn
        order by a.usubjid,a.paramcd,a.avisitn;
    quit;

    **Get Total row and column for each &postcatvar. & &basecatvar. **;
    **Get Total &postcatvar. - Sum of Non-missing &postcatvar. only**;
    data adlb1;
        set adlb_;
        output;
        if &postcatvar. ne ' ' then do;
            &postcatvar.='Total';
            output;
        end;
    run;

    **Get Total &basecatvar.  - Sum of Non-missing &basecatvar. only**;
    data adlb1_;
        set adlb1;
        output;
        if &basecatvar. ne ' ' then do;
            &basecatvar.='Total';
            output;
        end;
    run;

    **Create numeric variables for &postcatvar./&basecatvar.**;
    data adlb1_;
        set adlb1_;

        if &postcatvar. eq '' then &postcatvar.='Missing';
        if &basecatvar. eq '' then &basecatvar.='Missing';

        if &postcatvar. ne '' then &postcatvar.n=input(put(propcase(&postcatvar.),&shift_infmt..),best.); 
        if &basecatvar. ne '' then &basecatvar.n=input(put(propcase(&basecatvar.),&shift_infmt..),best.); 

        length shiftcat $100;
        shiftcat=strip(propcase(&basecatvar.))||' to '||strip(propcase(&postcatvar.));
        shiftcatn=input(strip(put(&basecatvar.n,best.))||'.'||strip(put(&postcatvar.n,best.)),best.);
    run;

    **Create Total Treatment Group**;
    data adlb2;
        set adlb1_;
        output;
        trtn=99;
        trt='Overall';
        output;
    run;

    data adsl;
        set adsl;
        output;
        trtn=99;
        trt='Overall';
        output;
    run;

    ** Create Treatment formats for reporting **;
    %JM_GEN_TRT_FMT(jm_indsn=adsl,jm_intrtvar=trt);

    **Get Unique list of PARAM & AVISITs **;
    proc sql;
        create table parmvislist as
        select distinct paramn,paramcd,param,avisitn,avisit
        from adlb2
        order by paramn,avisitn;
    quit;

    **Create BLOCK_NUM variable. This will be used extensively from now on**;
    data parmvislist;
        set parmvislist;
        block_num=_n_;
    run;

    **Merge PARMVISTLIST with ADLB2 to populate BLOCK_NUM into final ADLB that goes into n (%) calculation **;
    proc sql;
        create table target as 
        select a.*,b.block_num
        from adlb2 as a left join parmvislist as b
        on a.paramn=b.paramn and a.avisitn=b.avisitn
        order by a.usubjid,a.paramn,a.avisitn;
    quit;

    *** Calculate the Big N denominator from ADSL by treatment ***;
    %JM_BIGN(JM_INDSN=adsl,jm_suffix=1, jm_trtvarn=trtn, jm_trtfmt=trt );

    %if %upcase(&BIGN_DATA) eq ADSL %then %do;
        %JM_AVAL_COUNT(JM_INDSN=target, jm_var=shiftcatn,jm_bign=jm_bign1, jm_trtvarn=trtn, 
                            JM_SECONDARY_WHERE=,
                            JM_BYVAR=paramn paramcd param avisitn avisit,
                            jm_block=101, JM_CNTVAR=USUBJID,JM_AVAL_LABEL= Shift Category summary ADSL DENOM);
    %end;
    %else %do;
        %JM_AVAL_COUNT(JM_INDSN=target, jm_var=studyid,jm_bign=jm_bign1, jm_trtvarn=trtn, 
                            JM_SECONDARY_WHERE= index(lowcase(shiftcat),'missing') eq 0,
                            JM_BYVAR=paramn paramcd param avisitn avisit,
                            jm_block=101, JM_CNTVAR=USUBJID,JM_AVAL_LABEL= Denominator from &BIGN_DATA);

    data jm_adlb_denom;
        set jm_Aval_count101;
        keep paramn paramcd param avisitn avisit jm_aval_count jm_trtvarn;
        rename jm_aval_count=jm_aval_smalln;
    run;

    proc datasets lib=work memtype=data nodetails noprint;
        delete jm_aval_count101;
    run;quit;

        %JM_AVAL_COUNT(JM_INDSN=target, jm_var=shiftcatn,jm_bign=jm_bign1, jm_trtvarn=trtn, 
                            JM_SECONDARY_WHERE=,
                            JM_BYVAR=paramn paramcd param avisitn avisit,jm_smalln=jm_adlb_denom,
                            jm_block=101, JM_CNTVAR=USUBJID,JM_AVAL_LABEL= Shift Category summary ADLB DENOM);

        data jm_aval_count101;
            set jm_aval_count101;
            where jm_aval_namec ne 'n';
        run;
    %end;

    data jm_aval_count101;
        set jm_aval_count101;
        shiftcatn=input(strip(grpvar),best.);
    run;

    *** Combine Summary data into one ALLDATA ***;
    %JM_AVAL_ALLDATA (JM_OUTDSN=JM_AVAL_ALLDATA1);

    **if BIGN_DATA not equal to ADSL then merge JM_AVAL_ALLDATA1 with combined BIGN dataset to get correct JM_AVAL_BIGN_LABEL**;
    %if %upcase(&BIGN_DATA) ne ADSL %then %do;
        data jm_aval_alldata1_;
            set jm_aval_alldata1;
            drop trtvar jm_aval_bign jm_aval_bign_label jm_aval_fmtname;
        run;

        proc sql;
            create table jm_aval_alldata1 as
            select a.*, b.trtvar,b.jm_aval_bign,b.jm_aval_bign_label,b.jm_aval_fmtname
            from jm_aval_alldata1_ as a left join jm_bign1 as b
            on a.JM_TRTVARN=b.JM_TRTVARN;
        quit;
    %end;

    **Get &postcatvar. &basecatvar. FROM SHIFTCAT (JM_AVAL_NAMEC)**;
    DATA JM_AVAL_ALLDATA2;
        set JM_AVAL_ALLDATA1;
        &postcatvar.N=INPUT(SCAN(strip(grpvar),2,'.'),best.);
        &basecatvar.N=INPUT(SCAN(strip(grpvar),1,'.'),best.);
        JM_AVAL_NAMEC=strip(put(STRIP(PUT(&postcatvar.N,best.)),&shift_fmt..));
    run;

    *** Transpose the data in preprations for reporting ***;;
    %JM_AVAL_SUM_TRANS(JM_AVAL_INPUT=Jm_aval_alldata2, 
                                JM_AVAL_OUTPUT=JM_AVAL_TRANS1, 
                                JM_TRANS_BY=paramn paramcd param avisitn avisit TRTN JM_AVAL_BIGN_LABEL JM_BLOCK JM_AVAL_LABEL JM_AVAL_NAMEC &postcatvar.N, 
                                JM_TRANS_VAR=JM_AVAL_COUNTC , JM_TRANS_ID=&basecatvar.N);

    **replace missing values with 0 **;
    DATA JM_AVAL_TRANS2;
        SET JM_AVAL_TRANS1(rename=(trtn=JM_TRTVARN));
        JM_BLOCK=STRIP(PUT(PARAMN,BEST.))||'.'||STRIP(PUT(AVISITN,BEST.));
        JM_AVAL_LABEL=STRIP(AVISIT);
        array myarr{*} trtn:;
        do i=1 to dim(myarr);
            if myarr(i)='' then
            myarr(i)='0';
        end;
        drop i;
    run;

    PROC SORT DATA=JM_AVAL_TRANS2;
        BY PARAMN AVISITN JM_TRTVARN &postcatvar.N;
    RUN;

    **Dummy all &postcatvar. categories **;
    data alldummycat;
        length jm_aval_namec $200;
        do i=&shift_list.;
            &postcatvar.n=i;
         jm_aval_namec=put(strip(put(&postcatvar.n,best.)),&shift_fmt..);
            output;
        end;
        drop i;
    run;

    data dummyparm;
        set dummyparm;
        JM_BLOCK=STRIP(PUT(PARAMN,BEST.))||'.'||STRIP(PUT(AVISITN,BEST.));
        JM_AVAL_LABEL=STRIP(AVISIT);
    run;

    proc sql;
        create table dummycat as 
        select a.*,b.*,c.*
        from (select distinct jm_trtvarn,jm_Aval_bign_label from jm_aval_trans2) as a,
        (select distinct jm_block,jm_aval_label,paramcd,paramn,param,avisitn,
        avisit from dummyparm) as b,
        (select * from alldummycat) as c
        order by b.paramn,b.avisitn,a.jm_trtvarn,c.&postcatvar.n;
    quit;

    **get a dataset wiht all &postcatvar. cats**;
    data JM_AVAL_TRANS4;
        length %do i= 1 %to &tot_shift_cat.; trtn%sysfunc(scan("&shift_list.",&i.,",")) %end; $2000;
        MERGE DUMMYCAT (IN=A) JM_AVAL_TRANS2(IN=B keep=PARAMN AVISITN JM_TRTVARN &postcatvar.N TRTN:);
        by PARAMN AVISITN JM_TRTVARN &postcatvar.N;

        if a  %if %upcase(&drop_zero_rows)=Y %then %do; and b %end;;
        array myarr{*} trtn:;
        do i=1 to dim(myarr);
            if myarr(i)='' then
            myarr(i)='0';
        end;
        drop i;
    run;

    **Indent the JM_AVAL_NAMEC correctly for reporting**;
    DATA JM_AVAL_TRANS4;
        SET JM_AVAL_TRANS4;
        by PARAMN AVISITN JM_TRTVARN &postcatvar.N;
      JM_AVAL_NAMEC_1=put(strip(JM_AVAL_NAMEC),&shift_fmt..);
        JM_AVAL_NAMEC='^{nbspace 4}'||put(strip(JM_AVAL_NAMEC),&shift_fmt..);
        output;
        if first.JM_TRTVARN then do;
            JM_AVAL_NAMEC='^{nbspace 2}'||compbl(strip(tranwrd(JM_AVAL_BIGN_LABEL,'|','')));
            &postcatvar.N=0;
            output;
        end;
        if first.avisitn then do;
            JM_AVAL_NAMEC=compbl(strip(tranwrd(avisit,'|','')));
            &postcatvar.N=-1;
            output;
        end;
    RUN;

    PROC SORT DATA=JM_AVAL_TRANS4;
        BY PARAMN AVISITN JM_TRTVARN &postcatvar.N;
    RUN;

    **Set TRT n% info missing for the header rows of each treatment**;
    data jm_aval_trans4;
        set jm_aval_trans4;
        BY PARAMN AVISITN JM_TRTVARN &postcatvar.N;
        if first.avisitn then jm_ord=0;
        jm_ord+1;
        retain jm_ord;
        array myarr{*} trtn:;
        do i=1 to dim(myarr);
            if &postcatvar.n le 0 then
            myarr(i)='';
        end;
        drop i;
    run;

    **Delete missing row/missing column/or both**;
    data jm_aval_trans4;
        set jm_aval_trans4;
      _name_='';
        %if %upcase(&drop_missing_row)=Y %then %do;
            if &postcatvar.n=&miss_shift_cat. then    delete;
        %end;
        %if %upcase(&drop_missing_column)=Y %then %do;
            drop trtn&miss_shift_cat.;
        %end;
    run;
   
    %*let _defaults_byvars=paramn paramcd param  avisitn avisit;
    *** Count the page breaks for the report ***;
    %*JM_PGBRK (JM_INDSN2=JM_AVAL_TRANS4, JM_BREAKCNT=14, JM_CONTOPT=N, JM_GROUPOPT=Y, JM_OUTDSN=JM_AVAL_ALLREPORT1);
   %JM_PGBRK (JM_INDSN1=JM_AVAL_TRANS4, JM_BREAKCNT=14, JM_CONTOPT=N, JM_GROUPOPT=Y, JM_OUTDSN=JM_AVAL_ALLREPORT1,JM_FCOL_WIDTH=55);


   
    **Creat PAGENO & also PARAMN, AVISITN from JM_BLOCK**;
    proc sql;
        create table jm_Aval_allreport1a as
        select a.*,b.visord 
        from jm_aval_allreport1 as a left join
        (select distinct avisitn,jm_trtvarn,monotonic() as visord from 
            (select distinct avisitn,jm_trtvarn from jm_aval_allreport1)
        ) as b
        on a.jm_trtvarn=b.jm_trtvarn and a.avisitn=b.avisitn;
    quit;

    proc sort data=jm_aval_allreport1a;
        by paramn avisitn jm_trtvarn &postcatvar.n;
    run;

    data jm_aval_allreport1a;
        set jm_aval_allreport1a;
        by paramn avisitn jm_trtvarn &postcatvar.n;
        jm_aval_namen=jm_ord;
        newpage=input(strip(put(paramn,best.))||'.'||strip(put(ceil(visord/&numtrt_per_page.),best.)),best.);
        drop pageno;
        rename newpage=pageno;
    run;

    proc sort data=jm_aval_allreport1a;
        by paramn pageno avisitn jm_trtvarn &postcatvar.n;
    run;

    data jm_aval_allreport1a;
        set jm_aval_allreport1a;
        by paramn pageno avisitn jm_trtvarn &postcatvar.n;
        output;
        if first.pageno and &postcatvar.n ne -1 then do;
            jm_Aval_namec=strip(avisit)||' (Continued)';
            &postcatvar.n=-1;jm_ord=jm_ord-0.1;jm_aval_namen=jm_aval_namen-0.1;
            array myarr{*} trtn:;
            do i=1 to dim(myarr);
                myarr(i)='';
            end;
            output;
        end;
    run;

    proc sort data=jm_aval_allreport1a;
        by paramn pageno avisitn jm_trtvarn &postcatvar.n;
    run;

    **Reset JM_BIGN1 and reset macro variables for treatment labels - These will be based on &basecatvar.**;
    data jm_bign1;
        set jm_bign1(obs=1);
        do i=&shift_list.;
            JM_TRTVARN=I;
            JM_AVAL_START=I;
            TRTN=I;
            JM_AVAL_BIGN=0;
         JM_AVAL_BIGN_LABEL=strip(put(strip(PUT(i,best.)),&shift_fmt..));
            TRTVAR=JM_AVAL_BIGN_LABEL;
            JM_AVAL_FMTNAME='BIGNTRTF';
            OUTPUT;
        end;
        DROP I;
    run;

    **RE-Create macro variables for treatment labels**;
    %do i=1 %to &tot_shift_cat.;
        %global trtlab&i.;
        %let trtlab&i.=;
    %end;

    DATA _NULL_;
        SET JM_BIGN1;
        call symput("TRTLAB"||strip(put(_n_,best.)),strip(jm_aval_bign_label));
    run;

    proc sort data=jm_aval_allreport1a;
        by paramn pageno avisitn jm_trtvarn jm_Aval_namen;
    run;

    data jm_aval_allreport2;
        set jm_aval_allreport1a;
        by paramn pageno avisitn jm_trtvarn jm_Aval_namen;
        if last.jm_trtvarn then jm_aval_namec=strip(jm_Aval_namec)||'^n';
        array myarr{*} $ trtn:;
        do i=1 to dim(myarr);
            if index(lowcase(strip(jm_aval_namec)),'missing') then myarr(i)=strip(scan(myarr(i),1,'('));
        end;
        drop i;
        if index(trtn99,'(') gt 0 then trtn99=strip(scan(trtn99,1,'('));
        rename JM_TRTVARN=treatvar;
    run;

    ods escapechar="^";
    options nonumber;

    *TITLE AND FOOTNOTES;
    %JM_TF (jm_infile=&tocpath., JM_PROG_NAME= %jm_get_pgmname,JM_PRODUCE_STATEMENTS=Y,
            JM_TOCVER=&TOCVER.,JM_OUT_NUMBER=&rep_suffix.);

    *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;
    %JM_DATAPREP;

    *PROC TEMPLATE CODE FOR STYLE ELEMENT;
    %JM_TEMPLATES;

    *ODS OPEN- OPENS RTF DESTINATION;
    %JM_ODSOPEN (JM_OUTREPORT=, JM_BODYTITLEOPT=0, JM_STYLE=TLFSTYLE);

    *TITLES AND FOOTNOTES ARE READ FROM EXCEL SPREADSHEET.;
    %LET _DEFAULT_BOX=Post Baseline Visit|  Indication|    Category, n (%);
    %let _default_span_head=(("^R'\brdrb\brdrs\brdrw4 ' &_default_span_head." &shift_trt_list.));

    options nobyline;
    title%eval(&lasttitlenum.+2) j=l "Parameter: #BYVAL(param)";

    %JM_AVAL_REPORT (JM_INDSN=Jm_aval_allreport2,JM_BYVAR= paramn paramcd param, JM_BIGNDSN=Jm_bign1, jm_spanheadopt=Y , 
    JM_INDENTOPT=N, jm_breakopt=N, jm_breakvar=JM_AVAL_LABEL,JM_TRTWIDTH=0.6in);

    %JM_ODSCLOSE;

    **Update Output reporting dataset**;
    data tlfdata.&valoutnm.;
        set jm_aval_allreport2;
        keep paramcd param paramn trtn: treatvar avisit: jm_block jm_aval_label jm_aval_namec &postcatvar.n;
        jm_aval_namec=strip(tranwrd(
        tranwrd(tranwrd(tranwrd(jm_Aval_namec,'^{nbspace 2}',''),'^n',''),'^{nbspace 4}',''),'^{nbspace 0}',''));
        rename treatvar=&trtvar.n;
    run;
%mend t_lab_shift_001;

%t_lab_shift_001;

