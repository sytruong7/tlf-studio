/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      8/17/2022
 * PROGRAM NAME:      m_tlf_pre.sas
 * DESCRIPTION:       Pre-processign macro to be copied to study level and update as needed
 * DATA SETS USED:    
 * Parameter Notes:  This program copies dataset from ADAM library to WORK library
 *                   Use this pre-processing macro to 
 *                      1) call M_FMT
 *                      2) Define reporting specific macro paramters that needed to be used by all reports
 *                      3) Create Any new variables in the working data
 *                   DO NOT Use this pre-processing macro to 
 *                      1) Sub-set ADAM data, Unless you need the same sub-setting to be applied across all reports
 *                      2) Remove variables using KEEP statement
  ************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/

%macro m_tlf_pre(dtnames=);

    ***USER DEFNIED FORMATS;
    %m_fmt;

    ***DEFAULTS FOR THE TLFS;
    %GLOBAL  _default_twips default_fontsize _DEFAULT_BOX _DEFAULT_BOXX _DEFAULT_SPAN_HEAD _DEFAULT_BYVARS;

    %LET _BIGN_DSN  =ADSL;
    %LET _BIGN_TRTVAR=TRTN;
    %LET _BIGN_TRT_FMT=TRT;
    %LET _DEFAULT_BYVARS=;
    %LET _COUNT_DSET=ADSL;
    %LET _SUMM_DSET=ADSL;
    %LET _default_twips=560;
    %LET default_fontsize=9;
    %LET _DEFAULT_SPAN_HEAD=;
    %LET _DEFAULT_WHERE=;
    %LET _BIGN_WHERE=;
    %let pointsize=8;

    ods escapechar="^";

    proc copy in=adam out=work memtype=data;
        %if &dtnames. ne %str() %then %do; select &dtnames.;%end;
    run;

    %if %sysfunc(exist(work.adsl)) %then %do;
    **This is DUMMY - Please update as per study requirements **;
    data adsl;
       set adsl;
       sexn=input(strip(put(SEX, $SEXC.)),??best.);
       racen=input(strip(put(race, $RACEC.)),??best.);
       dct01rsn = input(strip(put(dct01rs, $REASC.)),??best.);
       dct02rsn = input(strip(put(dct02rs, $REASC.)),??best.);
       dct03rsn = input(strip(put(dct03rs, $REASC.)),??best.);
       dct04rsn = input(strip(put(dct04rs, $REASC.)),??best.);
       if ^missing(dcsreas) then dcreasn_=input(strip(put(upcase(DCSREAS),$REASC.)),??best.);
       if . < aage < 65 then agegr1n=1;
       else if aage >= 65 then agegr1n=2;

       sexn=input(strip(put(SEX, $SEXC.)),??best.);
       racen=input(strip(put(race, $RACEC.)),??best.);
       ethnicn = input(strip(put(ethnic, $ETHNICC.)),??best.);
       countryn=input(strip(put(country, $countryc.)),??best.);
       cgissevn=input(strip(put(cgissev, $CGISC.)),??best.);
       hgtbl=hgtsc;

        /* 
        **Oncology specific extra variables - Uncommnet, if needed. Delete otherwise ***;
        acohortn=input(acohort,cohort.);
        asexn=input(asex,sex.);
        acntryn=input(acntry,country.);
        dxdiagn=input(dxdiag,dxdiag.);
        prtxoutn=input(PRTXOUT,PRTXOUT.);
        region1n=input(REGION1,_REGION1_.);
        agegr4n=input(AGEGR4,_AGEGR4_.);
        ihccntn = input(ihccnt,ihccnt.); 

        if IHCCNT = '' then IHCCNT1 = '*'; else IHCCNT1=IHCCNT;
        if IHCCNT = '2+' then IHCCNT2 = '*'; else IHCCNT2 = '';

        length DXDIAGF $200;
        if DXDIAG = 'Intrahepatic Cholangiocarcinoma' then DXDIAGF = 'ICC';
        else if DXDIAG = 'Extrahepatic Cholangiocarcinoma' then DXDIAGF = 'ECC';
        else if DXDIAG = 'Gallbladder Cancer' then DXDIAGF = 'GBC';

        if missing(eosdt) then ongody=trtdurd+7;
        startdy=0;

        if AGEGR3 = '< 65 years' then agegr3n=1; else if ^missing(agegr3) then agegr3n=2;

        if . < NUMMREG < 2 then  numregn=1;
        else if NUMMREG >=2 then numregn=2;

        if index(upcase(CDSTAGE), 'STAGE IV') then cdstagen = 1;  
        else if index(upcase(CDSTAGE), 'STAGE II') then cdstagen = 2; 

        if ARACE = 'Asian' then aracen = 1; 
        else if ARACE not in ('', 'Asian') then aracen = 2;
        */
    run;
    %end;

    %if %index(%upcase(&dtnames),ADAE) gt 0 %then %do;
    **This is DUMMY - Please update as per study requirements **;
    **Some of the variables derived here - AE_R1, AE_R2, AE_R3, Variables related to Max Grade may be needed for your study. 
    **    Keep these drivations as is, if needed **;
        data adae;
          set adae;
          if AEOUT in ("NOT RECOVERED/NOT RESOLVED","RECOVERING/RESOLVING" ) then AE_R1="Y";
          if AEOUT in ("NOT RECOVERED/NOT RESOLVED")                         then AE_R2="Y";
          if AEOUT in ("RECOVERING/RESOLVING" )                              then AE_R3="Y";
          IF MISSING(AEBODSYS) THEN AEBODSYS="NOT CODED AEBODYSYS";
          IF MISSING(AEDECOD) THEN AEDECOD="*NOT CODED AEDECOD";
          aesev=aetoxgr;
          aesevn=aetoxgrn;
        run;

        **--- TLF Studio study derivations: AESI timing and AESI name. ---**;
        **--- Replaces rk_ds_post.sas (demo helper). Study-specific owner to confirm D1-D3. ---**;
        data adae;
          set adae;
          length smq01nam $200;
          *** D2: duration and onset in DAYS, exactly as the demo helper computed them ***;
          if n(astdt,aendt) eq 2 then aedur=aendt-astdt+1;
          if n(astdt,trtsdt) eq 2 then aeonset=astdt-trtsdt+1;
          *** D1: this study has no SMQ/CQ name variable AESIFL is the only AESI marker ***;
          if aesifl='Y' then smq01nam='Adverse Events of Special Interest';
        run;

        proc sql;
          **Get max grade with in each subject **;
          create table maxgrpt as
          select distinct usubjid,max(aetoxgrn) as maxgr_pt
          from adae 
          group by usubjid;

          **Get max rel ae grade with in each subject **;
          create table maxgr_rel as
          select distinct usubjid,max(aetoxgrn) as maxgr_rel
          from adae where upcase(AREL) ='RELATED'
          group by usubjid;

          **Get max grade with in each subject and within each period **;
          create table maxgrpt_per as
          select distinct usubjid,aperiod,max(aetoxgrn) as maxgrpt_per
          from adae 
          group by usubjid,aperiod;

          **Get max rel ae grade with in each subject **;
          create table maxgr_rel_per as
          select distinct usubjid,aperiod,max(aetoxgrn) as maxgr_rel_per
          from adae where upcase(AREL) ='RELATED'
          group by usubjid,aperiod;
        quit;

        data adae;
          merge adae maxgrpt maxgr_rel;
          by usubjid;
        run;

        proc sort data=adae;
            by usubjid aperiod;
        run;

        data adae;
          merge adae maxgrpt_per maxgr_rel_per;
          by usubjid aperiod;
        run;

    %end;

    %if %index(%upcase(&dtnames),ADCM) gt 0 %then %do;
    **This is DUMMY - Please update as per study requirements **;
        data adcm;
          set adcm;
          length cmtext $2000;
          IF MISSING(cmatc4) THEN cmatc4="NOT CODED CM";
          IF MISSING(cmdecod) THEN cmdecod="*NOT CODED drugname";
          if cmdecod ne '' then cmdecod=tranwrd(cmdecod,';','; ');
          cmtext=catx("*",cmatc4,cmdecod);
        run;
    %end;

    %if %index(%upcase(&dtnames),ADMH) gt 0 %then %do;
    **This is DUMMY - Please update as per study requirements **;
        data admh;
          set admh;
          crit1='Allergy';
          crit2='Dry Eye';
          if upcase(mhdecod)=:'ALLERGY' then crit1fl=1;
          else crit1fl=2;
          if upcase(mhdecod)=:'DRY EYE' then crit2fl=1;
          else crit2fl=2;
        run;
    %end;

    %if %index(%upcase(&dtnames),ADTR) gt 0 %then %do;
        data adtr; 
            set adtr; 
        run;
    %end;

    %if %index(%upcase(&dtnames),ADRS) gt 0 %then %do;
        data adrs; 
           set adrs; 
           acohortn=input(acohort,cohort.);
           nereasn=input(derwhy,_nereas_.);
           if paramcd in ('BOR' 'CBOR') then do; 
                aval=input(avalc,_bor_.); 
                if avalc='PR' then uncfprfl='Y'; if avalc='SD' then do; 
                    sd12ivfl='Y'; 
                    sddur2fl='Y'; 
                end; 
            end;  
           if paramcd in ('OBJRESP' 'COBJRESP' 'CLINBEN' 'DISCTRL') then do; 
                if avalc='RESPONDER' then aval=1; 
                else aval=2; 
            end; 
        run;
    %end;

    %if %index(%upcase(&dtnames),ADTTE) gt 0 %then %do;
        data adtte;
           set adtte;
           acohortn=input(compress(acohort,,'KD'),best.); 
           where paramcd in ('PFSM' 'PFS2MM' 'PFSCLM' 'PFSACM' 'DEATHM' 'DORM');
           if paramcd in ('PFSM' 'DORM') then do; 
              if cnsr eq 1 then evntdesn=input(evntdesc,_pfsmc_.);
              if cnsr eq 0 then evntdesn=input(evntdesc,_pfsme_.);
           end;
           if paramcd in ('PFSCLM') then do; 
              if cnsr eq 1 then evntdesn=input(evntdesc,_pfsclmc_.);
              if cnsr eq 0 then evntdesn=input(evntdesc,_pfsclme_.);
           end;
           if paramcd in ('PFSACM') then do; 
              if cnsr eq 1 then evntdesn=input(evntdesc,_pfsacmc_.);
              if cnsr eq 0 then evntdesn=input(evntdesc,_pfsacme_.);
           end;
           if paramcd in ('PFS2MM') then do; 
              if cnsr eq 1 then evntdesn=input(evntdesc,_pfs2mmc_.);
              if cnsr eq 0 then evntdesn=input(evntdesc,_pfs2mme_.);
           end;
           if paramcd in ('DEATHM') then do; 
              if cnsr eq 1 then evntdesn=input(evntdesc,_deathmc_.);
           end;
        run;
    %end;
%mend; 
