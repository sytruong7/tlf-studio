/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        All
 * PROTOCOL NO:       All  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      m_read_tlf_meta.SAS
 * DESCRIPTION:       Generate Tables from Excel Metadata
 * DATA SETS USED:    None
 * Parameter: meta_file (req) - TLF Meta excel file name along wiht Path and extension
 *            run_report (Optional) - Y/N: Default Y. This is to create RTF using M_AVAL_REPORT macro.
 *                    if user needs to update AVAL_ALLREPORT2 for making some adjustments to the report then set          
 *                    run_report=N and include ODS OPEN, ODS CLOSE adn M_AVAL_REPORT macro calls in the individual
 *            gencode  (Optional) -Y/N: Default Y. THis will generate run time program code 
 * 
 * Sample Macro call:
 *     %m_read_tlf_meta(meta_file=<path>\tlf_meta.xlsx);
 *     %m_read_tlf_meta(meta_file=<path>\tlf_meta.xlsx,run_report=Y);
 *     %m_read_tlf_meta(meta_file=<path>\tlf_meta.xlsx,run_report=N);
 *     %m_read_tlf_meta(meta_file=<path>\tlf_meta.xlsx,gencode=N);
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_read_tlf_meta(meta_file=,run_report=Y, gencode=Y);

   *** Initialize er ror condition ***;
   %let _err=no;

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: meta_file PROCESSED - &meta_file.";
      PUT "ALERT:I: run_report PROCESSED - &run_report.";
      PUT "ALERT:I: gencode PROCESSED - &gencode.";
      put "********************************************************";
      put " ";
      put "NOTE: [m_read_tlf_meta] currently running macro m_read_tlf_meta Version 1.0.";
      put " ";
   run;

   *** 1. Verify parameter and generate messages in the logs.  If there is an er ror, it will skip processing the rest of the macro. ***;
   data _null_ ;
      if compress("&meta_file") = "" or fileexist("&meta_file") = 0 then do;
         put " ";
         put "ER" "ROR: [m_read_tlf_meta] is missing or contains an invalid value for required " 
             "parameter META_FILE.  This specifies the path and name of Excel file containing " 
             "attributes of report to be generated.  ";
         put " ";
         call symput('_err','yes');
      end;

      if compress("&run_report") ne '' and (upcase("&run_report") not in("Y","N")) then do;
         put " ";
         put "ER" "ROR: [m_read_tlf_meta] contains an invalid value for parameter RUN_REPORT."
             " Valid values include 'Y' or 'N'. ";
         put " ";
         call symput('_err','yes');
      end;

      if compress("&gencode") ne '' and (upcase("&gencode") not in("Y","N")) then do;
         put " ";
         put "ER" "ROR: [m_read_tlf_meta] contains an invalid value for parameter GENCODE."
             " Valid values include 'Y' or 'N'. ";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   %global _DEFAULT_BYVARS;

   ***************************************************************************************************;
   *** Specification 1: Read Meta Data excel file and Process                                       **;
   ***************************************************************************************************;
   data _null_;
      copycmd = "systask command '" || 'copy "' || strip("&meta_file") || '" "' || './temp__spec.xlsx"' || "' WAIT";
      call symputx('copycmd',copycmd);
      delcmd = "systask command '" || 'del "./temp__spec.xlsx"' || "' WAIT";
      call symputx('delcmd',delcmd);
   run;
   &copycmd;

   filename fileref './temp__spec.xlsx';                                                                                                          
   data met_fmod;
      infile fileref truncover obs=1;                                                                                                       
      fid=fopen('fileref'); 
      fcrdate=input(finfo(fid,'Create Time'),datetime21.); 
      fmodate=input(finfo(fid,'Last Modified'),datetime21.);
      rc=fclose(fid);
      keep fcrdate fmodate;
      format fcrdate fmodate datetime18.;
   run; 

   proc sql; 
      create table utl_dmod as
      select min(crdate) as crdate format=datetime21., min(modate) as modate format=datetime21.
      from dictionary.tables
      where upcase(libname)='UTILITY' and upcase(memname) in('ROW_META','TAB_META');
      create table utl_dmod1 as
      select a.*,b.*
      from utl_dmod as a, met_fmod as b
      where (a.modate < b.fmodate);
   quit;
   
   %put NOTE: Macro variable SQLOBS=&sqlobs ;

   %if &sqlobs. gt 0 %then %do;
      %put NOTE: [gen_tab_meta_dtsets] Re-run metadata dataset creation program.;
      *** Read TLF META Excel File ***;
      *** Read Table_parameters sheet ***;
      proc import out=tab_meta(where=(tab_number ne ''))
         datafile="./temp__spec.xlsx"
         dbms=excel replace;
         range=%upcase("Tab_Parameters$");
         getnames=YES;
         mixed=no;
         scantext=yes;
         usedate=yes;
         scantime=yes;
      run;

      *** Read Row_parameters sheet ***;
      proc import out=row_meta0(where=(tab_number ne ''))
         datafile="./temp__spec.xlsx"
         dbms=excel replace;
         range=%upcase("Row_Parameters$");
         getnames=YES;
         mixed=no;
         scantext=yes;
         usedate=yes;
         scantime=yes;
      run;

      &delcmd;
      *** Create Block_number wiht in each report based on order of variables in row_parameters sheet ***;
      data row_meta0;
         set row_meta0;
         obs=_n_;
      run;
      
      *** Select metadata that belongs to the program that is being run ***;
      data tab_meta;
         set tab_meta;
         if Tab_firstcol_nchar eq '' then tab_fcwidth='55';
         else if Tab_firstcol_nchar ne '' then tab_fcwidth=Tab_firstcol_nchar;
         drop Tab_firstcol_nchar;
         rename tab_fcwidth=Tab_firstcol_nchar;
      run;

      *** Select only those ROW_META items that belong to the program that is being run ***;
      proc sql;
         create table row_meta1 as 
         select a.*
         from row_meta0 as a, tab_meta as b
         where a.tab_number=b.tab_number
         order by a.tab_number,a.obs;
      quit;

      *** Create BLOCK_NUM variable to keep order of variables/rows as they appear in excel metadata file for the report that is being run ***;
      data row_meta1;
         set row_meta1;
         by tab_number obs;
         if first.tab_number then block_num=0;
         block_num+1;
         retain block_num;
      run;

      *** PROCESS ROW_META ***; 
      *** 1) RETAIN non-missing ROW_BIGN_WHERE and assign to the next rows - repeat this until ROW_BIGN_WHERE is populated for another row in excel ***;
      *** 2) If Row_indent is missing then set default to 0. if row_label_line=Y then set default row_indent to 2 ***;
      *** 3) if row_count_var is missing then set default to 'usubjid' ***;
      data row_meta1;
         length row_count_var $20;
         set row_meta1;
         by tab_number block_num;

         if row_bign_where ne '' then lag_bign_where=row_bign_where;
         retain lag_bign_where;
         if row_bign_where eq '' then row_bign_where=lag_bign_where;
         drop lag_bign_where;

         if row_var ne '' then do;
            if row_label_line='Y' and row_indent='' and row_fmt ne '' then row_indent='2';
            else if row_label_line='Y' and row_indent='' and row_fmt eq '' then row_indent='0';
            else if row_label_line ne 'Y' and row_indent='' then row_indent='0';
            if row_count_var='' then row_count_var='usubjid';
         end;

         format _all_;informat _all_;
      run;

      *** Identify number of unique ROW_BIGN_WHERE values from Excel metadata and assign NBIGN_ORD starting 1 ***;
      proc sql;
         create table nbign_where as
         select distinct tab_number,row_bign_where
         from row_meta1 where row_bign_where ne ''
         order by tab_number,row_bign_where;
      quit;

      %global nbign_dt;
      %let nbign_dt=&sqlobs.;
      data nbign_where;
         set nbign_where;
         by tab_number row_bign_where;
         if first.tab_number then nbign_ord=0;
         nbign_ord+1;
         retain nbign_ord;
      run;

      *** Populate NBIGN_ORD into ROW_META dataset. This will be used for creating a macro variable related to M_BIGN dataset number ***;
      proc sql;
         create table row_meta as
         select a.*,b.nbign_ord
         from row_meta1 as a left join nbign_where as b 
         on a.tab_number=b.tab_number and a.row_bign_where=b.row_bign_where
         order by a.tab_number,a.block_num;
      quit;

      *** Merge Row_meta with Tab_meta to create a combined TLF_META dataset ***;
      proc sort data=tab_meta;
         by tab_number;
      run;

      data tlf_meta;
         merge row_meta(in=a) tab_meta(in=b);
         by tab_number;
         if a and b;
      run;

      proc sort data=tlf_meta;
         by tab_number block_num;
      run;

      data utility.tab_meta; 
         set tab_meta;
      run;

      data utility.row_meta; 
         set row_meta;
      run;

      data utility.tlf_meta; 
         set tlf_meta;
      run;
   %end;
   %else %do;
      %put NOTE: [gen_tab_meta_dtsets] Read utility datasets.;
      data tab_meta;
         set utility.tab_meta;
      run;
      data row_meta;
         set utility.row_meta;
      run;
      data tlf_meta;
         set utility.tlf_meta;
      run;
   %end;
   &delcmd;

   *** Select metadata that belongs to the program that is being run ***;
   %if "%m_get_pgmname" ne "" %then %do;
      %let this_tabnum=_none_;
      data tab_meta;
         set tab_meta;
         where strip(lowcase(scan(tab_program_name,1,'.')))="%lowcase(%m_get_pgmname)";
         call symputx("this_tabnum",strip(tab_number));
         if Tab_firstcol_nchar eq '' then tab_fcwidth='55';
         else if Tab_firstcol_nchar ne '' then tab_fcwidth=Tab_firstcol_nchar;
         drop Tab_firstcol_nchar;
         rename tab_fcwidth=Tab_firstcol_nchar;
      run;

      data row_meta;
         set row_meta;
         where strip(lowcase(tab_number))="%lowcase(&this_tabnum.)";
      run;

      data _null_;
         if compress("&this_tabnum") = "_none_" then do;
            put " ";
            put "ER" "ROR: [m_read_tlf_meta] was not able to identify program " 
                "'%m_get_pgmname' in the Excel file '&meta_file'."
                ;
            put " ";
            call symput('_err','yes');
         end;
      run;
      %if "&_err" = "yes" %then %goto endcheck;
   %end;

   *** Identify number of unique ROW_BIGN_WHERE values from Excel metadata and assign NBIGN_ORD starting 1 ***;
   proc sql;
      create table nbign_where as
      select distinct row_bign_where
      from row_meta where row_bign_where ne ''
      order by row_bign_where;
   quit;

   %global nbign_dt;
   %let nbign_dt=&sqlobs.;
   data nbign_where;
      set nbign_where;
      by row_bign_where;
      nbign_ord=_n_;
   run;

   *** Create Global macro variables for each variable in TAB_META (tab_parameter worksheet of excel file) ***;
   proc sql noprint;
      select distinct name into: tab_var_list separated by ' '
      from dictionary.columns where upcase(memname)='TAB_META' and libname='WORK' and name ne '';
   quit;

   %global &tab_var_list.;
   %global _DEFAULT_BOX _DEFAULT_BOXX _DEFAULT_SPAN_HEAD;

   data _null_;
      set tab_meta;

      call symputx("trtvarn",strip(tab_trtn));
      call symputx("trtvar",strip(tab_trt));

      array tab_char_arr{*} $ _character_;
      do i =1 to dim(tab_char_arr);
          if tab_char_arr(i) ne '' then call symputx(strip(vname(tab_char_arr[i])),tab_char_arr[i]);
      end;
      array tab_num_arr{*} _numeric_;
      do i =1 to dim(tab_num_arr);
          if tab_num_arr(i) ne '' then call symputx(strip(vname(tab_num_arr[i])),strip(put(tab_num_arr[i],best.)));
      end;

      *** Create Global macro parameters for _DEFAULT_BOX & _DEFAULT_SPAN_HEAD ***;
      if tab_box ne '' then call symputx("_DEFAULT_BOX",strip(tranwrd(tab_box,'|','|  ')),'g');
      if tab_box ne '' then call symputx("_DEFAULT_BOXX",strip(tranwrd(tab_box,'|','|  ')),'g');
      if tab_span_header ne '' then call symputx("_DEFAULT_SPAN_HEAD",strip(tab_span_header)||' ^{nbspace 33} ^n');
   run;

   ***************************************************************************************************;
   *** Specification 2: Create Working datasets by processing TAB_DATASETS column of excel file    ***;
   ***************************************************************************************************;

   *** From TAB_DATASETS column of TAB_META, identify #of datasets and #of TAB_POP based on delimiter. Demiliter is | ***;
   *** Create seperate macro parameters for each TAB_DATASET name & each TAB_POP condition. macro variable numbers starts with 1 ***;
   %global ntab_dt ntab_pop;
   data _null_;
      set tab_meta;
      format _all_; informat _all_;
      ntab_dt=countw(tab_datasets,'|');
      ntab_pop=countw(tab_pop,'|');

      *** If number of sub-setting condition for datasets are different then populate same adsl subset for other datsaets ***;
      *** If ntab_pop lt ntab_dt then tab_pop=strip(tab_pop)||repeat('|'||strip(tab_pop),ntab_dt-ntab_pop-1) ***;
      call symputx("ntab_dt",strip(put(ntab_dt,best.)));
      call symputx("ntab_pop",strip(put(ntab_pop,best.)));

      do i=1 to ntab_dt;
         call symput("tab_dataset"||strip(put(i,best.)),scan(tab_datasets,i,'|'));
      end;

      do i=1 to ntab_pop;
         call symput("tab_pop"||strip(put(i,best.)),scan(tab_pop,i,'|'));
      end;
   run;

   *** Create WORK datasets from TAB_DATESET macro variables and apply TAB_POP subset conditions ***;
   *** Create TOTAL Treatment column as well. Total Treatment number is set to 99 ***;
   %do i=1 %to &ntab_dt.;
      data &&tab_dataset&i.;
         set &&tab_dataset&i.;
         where %if &ntab_pop. gt 1 %then %do; &&tab_pop&i. %end; %else %do; &tab_pop1. %end; ;

         trtn=&tab_trtn.;
         trt=&tab_trt.;

         %if &tab_total_trt. eq Y %then %do;
            output;
            trtn=99;
            %if &tab_total_trtlab. ne %str() %then %do;trt="&tab_total_trtlab."; %end; 
            %else %do;trt='Total';%end;
            output;
         %end;
      run;
      proc sort data=&&tab_dataset&i.;
         by studyid usubjid trtn trt;
         where trtn ne .;
      run;

      *** Create a macro variable for storing ADAE dataset name from the list of datasets ***;
      %if %index(%upcase(&&tab_dataset&i.),ADAE) gt 0 %then %let adae_dtset_name=&&tab_dataset&i.;
      %if %index(%upcase(&&tab_dataset&i.),ADCM) gt 0 %then %let adcm_dtset_name=&&tab_dataset&i.;
   %end;
 
   *** For ADAE reports by worst/max sevrity/toxicity/relationship/outcome create flag variables for                      ***;
   ***   maximum with in subject, maximum within USUBJID/AEBODSYS, maximuym within USUBJHID/AEBODSYS/AEDECOD              ***;
   ***   ROW_VAR in ROW_META needs to be Numeric variable when we create these types of reports.                          ***;
   ***   The Numeric variable mentioned as ROW_VAR of ROW_META must be avaialble in ADAE dataset coming from PRE MACRO ***;
   ***   Flag variable for max wiht in Subject ends with _SUBJ                                                            ***;
   ***   Flag variable for max wiht in Subject/AEBODSYS ends with _SOC                                                    ***;
   ***   Flag variable for max wiht in Subject/AEBODSYS/AEDECOD ends with _PT                                             ***;
  
   %if %index(&Tab_Shell_Template,AE_SOC_PT_MAX) %then %do;
      %if %index(%upcase(&adae_dtset_name.),ADAE) gt 0 %then %do;
      proc sql;
        create table &adae_dtset_name.__1 as 
        select a.*,case when a.&tab_ae_maxvar. = b.&tab_ae_maxvar._subj then 'Y' else ' ' end as &tab_ae_maxvar._subj
        from adae as a left join 
         (select distinct usubjid,trtn, max(&tab_ae_maxvar.) as &tab_ae_maxvar._subj
            from &adae_dtset_name.
            where &tab_ae_maxvar. ne .
            group by usubjid,trtn) as b
        on a.usubjid=b.usubjid and a.trtn=b.trtn;

        create table &adae_dtset_name.__2 as 
        select a.*,case when a.&tab_ae_maxvar. = b.&tab_ae_maxvar._soc then 'Y' else ' ' end as &tab_ae_maxvar._soc
        from &adae_dtset_name.__1 as a left join 
         (select distinct usubjid,trtn,aebodsys, max(&tab_ae_maxvar.) as &tab_ae_maxvar._soc
            from &adae_dtset_name.__1
            where &tab_ae_maxvar. ne .
            group by usubjid,trtn,aebodsys) as b
        on a.usubjid=b.usubjid and a.trtn=b.trtn and a.aebodsys=b.aebodsys;

        create table &adae_dtset_name.__3 as 
        select a.*,case when a.&tab_ae_maxvar. = b.&tab_ae_maxvar._pt then 'Y' else ' ' end as &tab_ae_maxvar._pt
        from &adae_dtset_name.__2 as a left join 
         (select distinct usubjid,trtn, aebodsys,aedecod, max(&tab_ae_maxvar.) as &tab_ae_maxvar._pt
            from &adae_dtset_name.__2
            where &tab_ae_maxvar. ne .
            group by usubjid,trtn,aebodsys,aedecod) as b
        on a.usubjid=b.usubjid and a.trtn=b.trtn and a.aebodsys=b.aebodsys and a.aedecod=b.aedecod;
      quit;
      data &adae_dtset_name.;
        set &adae_dtset_name.__3;
      run;
      %end;
   %end;

   ***************************************************************************************************;
   *** Specification 3: Create TARGET dataset by combing the Working datasets                      ***;
   ***************************************************************************************************;

   **Combine all datasets mentioned in TAB_DATASETS column of TAB_PARAMETERS sheet. This is the dataset that will be used for further processing**;
   data target;
      merge %do i=1 %to &ntab_dt.; &&tab_dataset&i.(in=%if &i.=1 %then %do; a %end; %else %do; b %end;) %end;;
      by studyid usubjid trtn trt;
      if a;
   run;

   ***************************************************************************************************;
   *** Specification 4: Create TRT and $TRTC Formats for Treatment variables: TRTN, TRT            ***;
   ***************************************************************************************************;

   *** Create formats for Treatment variables ***;
   *** Check if the TRT, TRTC formats exist in format catalog. if Yes, delete them ***;

   *** Obtain the last WORK area dataset as input ***;
   proc sort data = sashelp.vtable
      out = lasttable;
      where libname = 'WORK' and memname ne 'LASTTABLE';
      by crdate;
   run;

   data _null_;
      set lasttable;
      call symputx('indsn',memname);
   run;
   %let intrtvar=trt;
   %put NOTE: Macro variables INDSN=&indsn , INTRTVAR=&intrtvar ; 

   ****************************************************************************************;                             
   *** Specification 4: Create TRT and $TRTC Formats for Treatment variables: TRTN, TRT ***;                             
   ****************************************************************************************;                             
   *** Create formats for Treatment variables ***;                             
   *** Check if the TRT, TRTC formats exist in format catalog. if Yes, delete them ***;                             
   proc format lib=work cntlout=fmtcatlog;                             
   run;                            
    
   proc sql;                             
      create table trtfmtexist as select * from fmtcatlog where index(upcase(fmtname),'TRT') gt 0;                             
   quit;
 
   *** Only delete if there are formsts identified ***;
   data _null_;
      if symget('sqlobs') > 0 then call symputx('skip',' ');
      else call symputx('skip','*** ');
   run;
   
   &skip proc catalog c=work.formats;
   &skip    delete trt/et=format;
   &skip    delete trtc/et=formatc;
   &skip quit;
    
   *** Create TRT, $TRTC formats for treatment variables trtn, trt ***;                             
   proc sql;                             
      create table trtlist as select distinct &intrtvar.n,&intrtvar. from &indsn.
      where &intrtvar.n ne . order by &intrtvar.n; 
   quit;                             
    
   data trtfmt;                             
      set trtlist(in=a) trtlist(in=b);                             
      length fmtname $30 start end label $200;                             
      if a then do;                             
         start=strip(put(&intrtvar.n,best.));                             
         end=start;                             
         fmtname='trt';                             
         label=&intrtvar.;                             
         type='N';                             
         HLO='M';                             
         output;                             
      end;                             
      if b then do;                             
         start=&intrtvar.;                             
         end=&intrtvar.;                             
         fmtname='$trtc';                             
         label=strip(put(&intrtvar.n,best.));                             
         type='C';                             
         hlo='';                             
         output;                             
      end;                             
      keep start end fmtname label type hlo;                             
   run;                             
    
   proc format cntlin=trtfmt;                             
   run;                            
    
   proc format lib=work cntlout=x;                             
      select trt $trtc;                             
   run;                             
  
   ***************************************************************************************************;
   *** Specification 5: Create BIGN(n) by calling M_BIGN macro: Number of M_BIGN datasets is  ***;
   *** equal to number of ROW_BIGN_WHERE conditions                                                ***;
   *** Sy Truong to update the format from here                                                    ***;
   ***************************************************************************************************;

   *** Create SAS programming statements from ROW_META ***;
   *** Check for type of summary stats to be created ***;
   %global summary_type;
   proc sql noprint;
     select distinct row_summary into: summary_type separated by ' '
     from row_meta;
   quit;
   %let n_summ_type=&sqlobs.;

   %do nbig=1 %to &nbign_dt.;
      data _null_;
         set nbign_where;
         where nbign_ord=&nbig.;
         call symput("bign_where&nbig.",strip(row_bign_where));
      run;      
      %M_BIGN(INDSN=target,BIGN_WHERE=%bquote(&&bign_where&nbig.),suffix=&nbig., trtvarn=trtn, trtfmt=trt ); 
   %end;

   %if %sysfunc(index(&summary_type.,count)) gt 0 %then %do;
   *** Read Row_Meta FOR count Variables ***;
   data row_metax;
     set row_meta(where=(lowcase(row_summary)='count' and row_var ne ''));
     if row_pct='' then row_pct='Y';
     if row_text ne '' then lab_text=row_text;
     else lab_text='Dummy row';
   run;

   data _null_;
     set row_metax end=eos;
     call symputx("count_var"||strip(put(_n_,best.)),strip(row_var));
     call symputx("count_pct"||strip(put(_n_,best.)),strip(row_pct));
     call symputx("count_where"||strip(put(_n_,best.)),strip(row_where));
     call symputx("count_fmt"||strip(put(_n_,best.)),upcase(strip(row_fmt)));
     call symputx("count_bign"||strip(put(_n_,best.)),strip(put(nbign_ord,best.)));
     call symputx("count_label"||strip(put(_n_,best.)),strip(lab_text));
     call symputx("count_byvar"||strip(put(_n_,best.)),strip(row_byvar));
     call symputx("count_byfmt"||strip(put(_n_,best.)),strip(row_byfmt));
     call symputx("count_block"||strip(put(_n_,best.)),strip(put(100+block_num,best.)));
     if eos then call symputx("n_cat_var",strip(put(_n_,best.)));
   run;

   %global max_aval_cnt_block;
      %do n_cat=1 %to &n_cat_var.;
         *** Call M_AVAL_COUNT macro once for each summmary variable ***;        
         %if &&count_fmt&n_cat... ne . %then %let param1=&&count_fmt&n_cat... ;
         %else %let param1= ;
         %if &&count_byfmt&n_cat. ne %str() %then %let param2= &&count_byfmt&n_cat... ;
         %else %let param2 = ;

         %M_AVAL_COUNT(AVAL_LABEL=%bquote(&&count_label&n_cat.), 
         INDSN= target, var=&&count_var&n_cat.,SECONDARY_WHERE= &&count_where&n_cat., 
         FMT= &param1. , bign=bign&&count_bign&n_cat., 
         trtvarn=trtn, byvar=&&count_byvar&n_cat.,
         BYVARFMT=&param2. ,
         block= &&count_block&n_cat., cntvar=usubjid, 
         SHOW_PERCENT=&&count_pct&n_cat.);

         %if &Tab_Event_Count_YN.=Y %then %do;
            data target;
               set target;
               evntcnt=_n_;
            run;

            %M_AVAL_COUNT(AVAL_LABEL=Event_count&n_cat., 
            INDSN= target, var=&&count_var&n_cat.,SECONDARY_WHERE= &&count_where&n_cat., 
            FMT= &param1. , bign=bign&&count_bign&n_cat., 
            trtvarn=trtn, byvar=&&count_byvar&n_cat.,
            BYVARFMT=&param2. ,
            block= %eval(&&count_block&n_cat.+900), cntvar=evntcnt, 
            SHOW_PERCENT=&&count_pct&n_cat.);

            proc sql;
               create table __aval_count&&count_block&n_cat. as
               select a.*,'['||strip(put(b.aval_count,best.))||']' as evntcntC
               from aval_count&&count_block&n_cat. as a left join Aval_count%eval(&&count_block&n_cat.+900) as b
               on a.aval_namen=b.aval_namen;
            quit;

            data x&&count_block&n_cat.;set aval_count&&count_block&n_cat.;run;
            data y&&count_block&n_cat.;set Aval_count%eval(&&count_block&n_cat.+900);run;
            data z&&count_block&n_cat.;set __aval_count&&count_block&n_cat.;run;

            data __aval_count&&count_block&n_cat.;
               set __aval_count&&count_block&n_cat.;
               aval_countc=strip(Aval_countc)||' '||strip(evntcntC);
            run;

            proc datasets lib=work memtype=data;
               delete Aval_count%eval(&&count_block&n_cat.+900) aval_count&&count_block&n_cat.;
               change __aval_count&&count_block&n_cat.=aval_count&&count_block&n_cat.;
            run;
            quit;
         %end;

         %if &n_cat. = &n_cat_var. %then %let max_aval_cnt_block=&&count_block&n_cat.;         
      %end;
   %end;

   %if %sysfunc(index(&summary_type.,summ)) gt 0 %then %do;
      *** Read Row_Meta FOR summ Variables ***;
      data _null_;
         set row_meta(where=(lowcase(row_summary)='summ' and row_var ne '')) end=eos;
         call symputx("sum_var"||strip(put(_n_,best.)),strip(row_var));
         call symputx("sum_where"||strip(put(_n_,best.)),strip(row_where));
         if row_text ne '' then lab_text=row_text;
         else lab_text='Dummy row';
         call symputx("sum_label"||strip(put(_n_,best.)),strip(lab_text));
         call symputx("sum_byvar"||strip(put(_n_,best.)),strip(row_byvar));
         call symputx("sum_byfmt"||strip(put(_n_,best.)),strip(row_byfmt));
         call symputx("sum_block"||strip(put(_n_,best.)),strip(put(100+block_num,best.)));
         if row_decimal='' then row_decimal='0';
         call symputx("sum_digits"||strip(put(_n_,best.)),strip(row_decimal));
         if eos then call symputx("n_summ_var",strip(put(_n_,best.)));
      run;

      %do n_summ=1 %to &n_summ_var.;
         *** Call M_AVAL_SUM macro once for each summmary variable ***;
         %if &&sum_byfmt&n_summ. ne %str() %then %let param1= &&sum_byfmt&n_summ... ;
         %else %let param1= ;

         %M_AVAL_SUM(INDSN=target, var=&&sum_var&n_summ., 
         SECONDARY_WHERE=&&sum_where&n_summ.,  
         bign=bign1, trtvarn=trtn,
         BLOCK=&&sum_block&n_summ., 
         SIGD=&&sum_digits&n_summ. ,
         byvar=&&sum_byvar&n_summ.,
         BYVARFMT=&param1. ,
         AVAL_LABEL=%bquote(&&sum_label&n_summ.) );

      %end;
   %end;

   %if &tab_shell_template.=SOC_PT %then %do;
      data aval_count%eval(&max_aval_cnt_block.-1);
         set aval_count%eval(&max_aval_cnt_block.-1)(in=a) aval_count&max_aval_cnt_block.(in=b);
         grp_ord=block;
         aval_label=strip(aval_namec);
         if b then aval_namec=strip(grpvar);
         Aval_namec=strip(Aval_namec);
         block=strip(put(&max_aval_cnt_block.,best.));
      run;
      
      proc datasets lib=work memtype=data noprint;
        delete aval_count&max_aval_cnt_block.;
      run;quit;
   %end;
     
   *-----------------------------------------------------------------;
   *  SET THE DATASETS                                               ;
   *-----------------------------------------------------------------;
   %M_AVAL_ALLDATA (OUTDSN=AVAL_ALLDATA1);

   %m_utl_varcheck(inds=aval_alldata1,vartochk=grpvar); 
   %m_utl_varcheck(inds=aval_alldata1,vartochk=grp_ord); 

   %if %index(&Tab_Shell_Template,AE_SOC_PT_MAX) %then %do;
      data aval_alldata1;
         set aval_alldata1;
         grp_ord=block;
         Aval_namec=strip(aval_namec);
         if aval_label=:'Number of Subjects' and strip(Aval_namec) ne strip(aval_label) then aval_namec=Aval_label;
         if aedecod ne '' and strip(Aval_namec) ne strip(aedecod) then Aval_namec=aedecod;
         if aebodsys ne '' then aval_label=strip(aebodsys);
      run;
   %end;

   %if &grpvar_exist. gt 0 and &grp_ord_exist. eq 0 %then %do; 
      data aval_alldata1;
         set aval_alldata1;
         grp_ord=block;
      run; 
   %end;

   %if %sysfunc(index(&summary_type.,summ)) gt 0 %then %do;
   *-----------------------------------------------------------------;
   *  TRANSPOSE THE DATASETS                                         ;
   *-----------------------------------------------------------------;
      %M_AVAL_SUM_TRANS(AVAL_INPUT=aval_alldata1(where=(TYPE='SUMMARY')),  
      AVAL_OUTPUT=AVAL_TRANS1, TRANS_BY=BLOCK AVAL_LABEL AVAL_NAMEC 
      %if &grpvar_exist. gt 0 %then %do; grpvar %if &tab_shell_template.=SOC_PT %then %do; grp_ord %end; %end;, 
      TRANS_VAR=NC MEANSTDC MEDIANC RANGEC Q1C_Q3C, 
      TRANS_ID=TRTVARN);
   %end;
   %if %sysfunc(index(&summary_type.,count)) gt 0 %then %do;
   *-----------------------------------------------------------------;
   *  TRANSPOSE THE DATASETS                                         ;
   *-----------------------------------------------------------------;
      %M_AVAL_SUM_TRANS(AVAL_INPUT=aval_alldata1(where=(TYPE='COUNT')), 
      AVAL_OUTPUT=AVAL_TRANS2, TRANS_BY=BLOCK AVAL_LABEL AVAL_NAMEC 
      %if &grpvar_exist. gt 0 %then %do; grpvar %if &tab_shell_template.=SOC_PT %then %do; grp_ord %end; %end;, 
      TRANS_VAR=COLVAL , TRANS_ID=TRTVARN);
   %end;

   *-----------------------------------------------------------------;
   * Format the dataset for Indentation and sorting                  ;
   *-----------------------------------------------------------------;
   %macro update_trans(trans_dsin=);
      data &trans_dsin.;
       set &trans_dsin.;
       rec_num=_n_;
       if _name_=:'N' and aval_namec='N' then aval_namec='n';
       else if _name_=:'MEANSTD' and aval_namec='Mean SD' then aval_namec='Mean (SD)';

       %if %sysfunc(index(&summary_type.,summ)) gt 0 %then %do;
         if _name_='RANGEC' then rec_num=rec_num+1;
         else if _name_='Q1C_Q3C' then rec_num=rec_num-1;
       %end;
       block_num=input(block,best.)-100;
       %if &tab_shell_template=SOC_PT %then %do;
         if block=strip(put(&max_aval_cnt_block.,best.)) and strip(aval_namec)=strip(Aval_label) 
         %if &grpvar_exist. gt 0 %then %do; and block ne grp_ord %end;
         then 
            block_num=input(block,best.)-100-1;
       %end;
      run;

      proc sort data=&trans_dsin.;
        by block_num block rec_num;
      run;
      proc sort data=row_meta;
        by block_num;
      run;
      data &trans_dsin.;
      length aval_namec aval_label $2000;
        merge &trans_dsin. row_meta;
        by block_num;
        %if &trans_dsin.=AVAL_TRANS1 %then %do;
         if lowcase(row_summary) eq 'count' then delete;
        %end;
        %if &trans_dsin.=AVAL_TRANS2 %then %do;
         if lowcase(row_summary) eq 'summ' then delete;
        %end;
        if row_label_line='Y' and row_text ne aval_label and row_byvar eq '' then aval_label=row_text;
        if row_label_line ne 'Y' and row_text eq '' and row_byfmt ne '' then do;
          block_num=input(scan(aval_namec,1,':'),best.);
        end;

        if row_label_line ne 'Y' and row_text eq '' and row_byfmt ne '' then do;
          block_num=input(scan(aval_namec,1,':'),best.);
         block=strip(put(input(block,best.)+block_num,best.));
        end;

        if row_var eq '' or (row_var ne '' and aval_label eq '') then do;
          block=strip(put(100+block_num,best.));
         aval_label=strip(row_text);
         aval_namec=aval_label;
        end;

        %if &&tab_shell_template.=SOC_PT %then %do;
         if row_label_line ne 'Y' and lowcase(row_var) not in('aebodsys','aedecod','cmatc4','cmdecod','mhbodsys','mhdecod')
            then aval_namec=aval_label;
        %end;
        %else %if &&tab_shell_template.=PT_ONLY %then %do;
         if row_label_line ne 'Y' and index(lowcase(row_var), 'decod') gt 0 then aval_label=strip(aval_namec);
        %end;
        %else %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) gt 0 %then %do;
         if row_label_line ne 'Y' and index(lowcase(row_byvar),'decod') gt 0 then aval_label=strip(aval_label);
        %end;
        %else %do;
         if row_label_line ne 'Y' and row_text ne '' then aval_namec=aval_label;
         %if &grpvar_exist. gt 0 %then %do;
         else if row_label_line ne 'Y' and row_text eq '' and row_byvar ne '' then do;
            if row_byfmt ne '' then aval_label=strip(scan(aval_namec,2,':'));
            aval_namec=grpvar;
            row_block=block_num; 
         end;
         %end;
       %end;

        array mytrtarr{*} $ trtn:;
        do i=1 to dim(mytrtarr);
           if row_var ne '' and mytrtarr(i)='' then mytrtarr(i)='0';
          if row_PCT='N' then mytrtarr(i)=strip(scan(mytrtarr(i),1,'('));
          if Row_Total_only='Y' and lowcase(vname(mytrtarr(i))) ne 'trtn99' then do;
            mytrtarr(i)='';
            _name_=" ";
            _TYPE_=" ";
          end;
        end;
        if row_fmt ne '' then do;
         %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) eq 0 %then %do;
            aval_namen=input(strip(scan(compbl(aval_namec),1,':')),best.);
            if index(aval_namec,':') then aval_namec=strip(scan(compbl(aval_namec),2,':'));
         %end;
        end;
      run;

      proc sort data=&trans_dsin.;
        by block_num rec_num;
      run;

      data _null_;
        set &trans_dsin.;
        call symput("indent_vtype",strip(vtype(row_indent)));
      run;

      data &trans_dsin.;
         set &trans_dsin.;
         by block_num rec_num;
         aval_namen = rec_num;
         indent_vtype=vtype(row_indent);

         %if &indent_vtype.= C %then %do;
          if input(row_indent,best.) gt 0 and row_label_line ne 'Y'
             then aval_namec='^{nbspace '||strip(row_indent)||'}'||strip(aval_namec);
          else if input(row_indent,best.) gt 0  and row_label_line eq 'Y'
             then aval_namec='^{nbspace '||strip(put(input(row_indent,best.)+2,best.))||'}'||strip(aval_namec);
          else if input(row_indent,best.) le 0 and row_label_line eq 'Y' and lowcase(row_summary) eq 'summ'
             then aval_namec='^{nbspace 2}'||strip(aval_namec);
         %end;
         %else %do;
          if row_indent not in(.,0) and row_label_line ne 'Y'
             then aval_namec='^{nbspace '||strip(put(row_indent,best.))||'}'||strip(aval_namec);
          else if row_indent not in(.,0) and row_label_line eq 'Y' then 
          aval_namec='^{nbspace '||strip(put(row_indent+2,best.))||'}'||strip(aval_namec);
          else if row_indent in(.,0) and row_label_line eq 'Y' and lowcase(row_summary) eq 'summ' and row_var ne ''
             then aval_namec='^{nbspace 2}'||strip(aval_namec);
         %end;
         output;

         array mytrtarr{*} $ trtn:;
         if first.block_num and row_var ne '' and row_label_line='Y' then do;
            aval_namen=0;
            aval_namec=Aval_label;
            if row_indent not in('','0') and row_label_line eq 'Y'
            then aval_namec='^{nbspace '||strip(row_indent)||'}'||strip(aval_namec);
            rec_num=0;

            do i=1 to dim(mytrtarr);
               mytrtarr(i)='';
               _name_=" ";
               _TYPE_=" ";
            end;
            output;
         end;

         else if first.block_num and row_var ne '' and row_label_line ne 'Y' and row_byvar ne '' and row_var ne row_byvar and row_text eq '' then do;
            aval_namen=0;
            aval_namec=Aval_label;
            if row_indent not in('','0') and row_label_line eq 'Y' then aval_namec='^{nbspace '||strip(row_indent)||'}'||strip(aval_namec);
            rec_num=0;
            do i=1 to dim(mytrtarr);
                mytrtarr(i)='';
               _name_=" ";
               _TYPE_=" ";
            end;
            output;
         end;

         drop i;
      run;

      %global ae_rep_sort_var;
      %if &tab_shell_template ne SOC_PT  and &tab_shell_template ne PT_ONLY and
         %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) eq 0 %then %do;
         proc sort data=&trans_dsin.;by row_block block_num block rec_num aval_namen;run;
      %end;
      %else %if &tab_shell_template=SOC_PT OR &tab_shell_template=PT_ONLY or 
            %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) gt 0 %then 
      %do;
         %if &Tab_Sort_Ord. =ALPHA or &Tab_Sort_Ord.= %str() %then %do;
            proc sort data=&trans_dsin.;by block aval_label row_block block_num 
               %if &grpvar_exist. gt 0 %then %do; grpvar %end; rec_num aval_namen;run;
         %end;
         %else %if &tab_sort_ord.=FREQ %then %do;
           %if &Tab_Sort_Trt. eq %str() and &Tab_Total_Trt. eq Y %then %do; %let tab_sort_trt=99; %end;
           %else %if &Tab_Sort_Trt. eq %str() and &Tab_Total_Trt. ne Y %then %do; %let tab_sort_trt=1; %end;
            data &trans_dsin.;
              set &trans_dsin.;
              %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) eq 0 %then %do;
                  if index(lowcase(row_var),'decod') gt 0 and trtn&tab_sort_trt. not in('','0') then 
                  aedecod_lin= input(scan(trtn&tab_sort_trt.,1,'('),best.);
                  else if index(lowcase(row_var),'decod') gt 0 and trtn&tab_sort_trt. in('0') then aedecod_lin=0;
                  else if index(lowcase(row_var),'decod') eq 0 then aedecod_lin=999999;
              %end;
              %else %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) gt 0 %then %do;
               if index(lowcase(row_byvar),'aedecod') gt 0 and trtn&tab_sort_trt. not in('','0') then 
               aedecod_lin= input(scan(trtn&tab_sort_trt.,1,'('),best.);
               else if index(lowcase(row_byvar),'aedecod') gt 0 and trtn&tab_sort_trt. in('0') then aedecod_lin=0;
               else if index(lowcase(row_byvar),'aedecod') eq 0 then aedecod_lin=999999;
              %end;
            run;
            proc sort data=&trans_dsin.;
               by block aval_label row_block block_num %if &grpvar_exist. gt 0 %then %do; grpvar %end; 
                  descending aedecod_lin rec_num aval_namen;
            run;
            %let ae_rep_sort_var=aedecod_lin;
         %end;
      %end;
   %mend update_trans;

   %if %sysfunc(index(&summary_type.,summ)) gt 0 %then %do;
      %update_trans(trans_dsin=AVAL_TRANS1);
   %end;
   %if %sysfunc(index(&summary_type.,count)) gt 0 %then %do;
      %update_trans(trans_dsin=AVAL_TRANS2);
   %end;

   %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) gt 0 %then %do;
      *** Get Total subjects per AEDECOD to be used for sorting if needed ***;
      proc sql;
        create table socptmax_pt_ord as
        select distinct block,block_num,aval_label,aval_namec,sum(aedecod_lin) as sum_lin
        from aval_trans2
        where block_num=3
        group by block,aval_label,aval_namec
        order by block,aval_label,calculated sum_lin desc, aval_namec;
      quit;
      data socptmax_pt_ord;
        set socptmax_pt_ord;
        by block aval_label descending sum_lin aval_namec;
        if first.aval_label then socptmax_pt_ord=0;
        socptmax_pt_ord+1;
        retain socptmax_pt_ord;
      run;

      proc sql;
        create table aval_trans2x as
        select a.*,b.socptmax_pt_ord,b.sum_lin
        from aval_trans2 as a left join socptmax_pt_ord as b
        on a.block=b.block and a.block_num=b.block_num and a.Aval_label=b.aval_label and
         a.Aval_namec=b.aval_namec;
      quit;

      data aval_trans2x;
        set aval_trans2x;
        if block='103' then block='102';
        if _name_='' then delete;
        aval_namen=input(scan(grpvar,1,':'),best.);
        if aedecod_lin ne 999999 and sum_lin ne . and block_num=3 then aedecod_lin=sum_lin;
      run;
      proc sql noprint;
        select max(aval_namen) into: max_row_byvar_val
        from aval_trans2x;
      quit;

      %put NOTE: Variable max_row_byvar_val=&max_row_byvar_val.;

      proc sort data=aval_trans2x;
        by block aval_label block_num socptmax_pt_ord aval_namec grpvar;
      run;

      data aval_trans2y;
         set aval_trans2x(in=a where=(aval_namen=1)) aval_trans2x(in=b) ;
         by block aval_label block_num socptmax_pt_ord aval_namec grpvar;
         if a then do;
            aval_namen=0;rec_num=0;
            if block_num eq 3 then aval_namec=tranwrd(aval_namec,'^{nbspace 2}','^{nbspace 4}');
            array mytrtarr{*} $ trtn:;
            do i=1 to dim(mytrtarr);
               mytrtarr(i)='';
               _name_=" ";
               _TYPE_=" ";
            end;
            output;
         end;
         if b then do;
            if row_block ne 3 then do; 
               if block_num ne 3 then aval_namec='^{nbspace 2}'||strip(scan(grpvar,2,':'));                             
               else if block_num eq 3 then aval_namec='^{nbspace 4}'||strip(scan(grpvar,2,':'));                             
            end;
            if row_block eq 3 then do; 
               if block_num ne 3 then aval_namec='^{nbspace 6}'||strip(scan(grpvar,2,':'));                             
               else if block_num eq 3 then aval_namec='^{nbspace 6}'||strip(scan(grpvar,2,':'));                             
            end;
            output;
         end;
      run;
      proc sort data=aval_trans2y;
        by block aval_label block_num socptmax_pt_ord aval_namen aval_namec grpvar;
      run;

      data aval_trans2z;
         set aval_trans2y;
         by block aval_label block_num socptmax_pt_ord aval_namen aval_namec grpvar;
         retain x 0;
         if aval_label ne lag(aval_label) then x+1;
         retain x;
      run;
      data aval_trans2zz;
         set aval_trans2z;
         block=strip(put(100+x,best.));
      run;
      proc sort data=aval_trans2zz;
        by block aval_label block_num socptmax_pt_ord aval_namen aval_namec grpvar;
      run;
      data aval_trans2zz;
         set aval_trans2zz;
         by block aval_label block_num socptmax_pt_ord aval_namen aval_namec grpvar;
         if first.block then xx=0;xx+1;
         retain xx;
         aval_namen=xx;drop xx;
      run;
      data aval_trans2;
        set aval_trans2zz;
      run;
   %end;

   *---------------------------------------------------;
   *  APPLY PAGEBREAK                                  ;
   *---------------------------------------------------;
   %LET _DEFAULT_BYVARS=;

   %M_PGBRK (%if %sysfunc(index(&summary_type.,summ)) gt 0 %then %do; INDSN1=AVAL_TRANS1, %end; 
   %if %sysfunc(index(&summary_type.,count)) gt 0 %then %do; INDSN2=AVAL_TRANS2, %end;
   BREAKCNT=%if &tab_page_size. ne %str() %then %do; &tab_page_size. %end; %else %do;14 %end;, 
   CONTOPT=&Tab_Continued_text., GROUPOPT=Y, 
   OUTDSN=AVAL_ALLREPORT1, FCOL_WIDTH=&Tab_firstcol_nchar.);

   %let max_page_allrep1=1;
   proc sql noprint;
      select max(pageno) into: max_page_allrep1 
      from aval_allreport1;
   quit;
   %put NOTE: Variable max_page_allrep1=&max_page_allrep1;

   %if &tab_shell_template.=SOC_PT %then %do;
      proc sort data=aval_allreport1;
         by pageno block aval_label row_block block_num 
            %if &Tab_Sort_Ord. eq FREQ %then %do; descending aedecod_lin %end; rec_num aval_namen;
      run;
      data aval_allreport1;
         set aval_allreport1;
         by pageno block aval_label row_block block_num %if &Tab_Sort_Ord. eq FREQ %then %do; descending aedecod_lin %end;
          rec_num aval_namen;
             if last.aval_label and last.pageno ne 1 then aval_namec=strip(aval_namec)||'^n';
         if first.aval_label then new_rec_cnt=0;
         else new_rec_cnt+1;retain new_rec_cnt;
         aval_namen=new_rec_cnt;
      run;
   %end;
   %else %if &tab_shell_template=PT_ONLY %then %do;
      proc sort data=aval_allreport1;
         by block %if &Tab_Sort_Ord. eq FREQ %then %do; descending aedecod_lin %end; 
            aval_label row_block block_num rec_num aval_namen;
      run;
      data aval_allreport1;
        set aval_allreport1;
        by block %if &Tab_Sort_Ord. eq FREQ %then %do; descending aedecod_lin %end;
         aval_label row_block block_num rec_num aval_namen;
        if index(lowcase(row_var),'decod') eq 0 then aval_namec=strip(aval_label)||'^n';
        if first.block then new_rec_cnt=0;
        else new_rec_cnt+1;retain new_rec_cnt;
        aval_namen=new_rec_cnt;
      run;
      data aval_allreport1;
        set aval_allreport1;
        if &max_page_allrep1. eq 1 and _n_ > &tab_page_size. then pageno=ceil(_n_/&tab_page_size.);
        else if &max_page_allrep1. gt 1 then pageno=pageno;
        else pageno=1;
      run;
   %end;
   %else %if %index(%upcase(&&tab_shell_template.),AE_SOC_PT_MAX) gt 0 %then %do;
      proc sort data=aval_allreport1;
         by pageno block aval_namen;
      run;
      data aval_allreport1;
         set aval_allreport1;
         by pageno block aval_namen;
    
         if input(scan(grpvar,1,':'),best.)= &max_row_byvar_val. and last.pageno ne 1 then aval_namec=strip(aval_namec)||'^n';
      run;
      %end;
   %else %do;
      data aval_allreport1;
         set aval_allreport1;
         if &max_page_allrep1. eq 1 and _n_ > &tab_page_size. then pageno=ceil(_n_/&tab_page_size.);
         else if &max_page_allrep1. gt 1 then pageno=pageno;
         else pageno=1;
      run;

      data aval_allreport1;
         set aval_allreport1;
         if pageno=. then pageno=0;
         if row_pageno ne . then pageno=row_pageno;
      run;
      proc sort data=aval_allreport1;by pageno row_block block_num block rec_num aval_namen;run;

      data aval_allreport1;
         set aval_allreport1;
         by pageno row_block block_num block rec_num aval_namen;
         if last.row_block and last.pageno ne 1 and row_var ne '' then aval_namec=strip(aval_namec)||'^n';
      run;
   %end;

   data aval_allreport1;
      set aval_allreport1;
      array mytrtarr{*} $ trtn:;
      do i=1 to dim(mytrtarr);
         if input(compress(mytrtarr(i),' ()[].,'),best.) eq 0 then mytrtarr(i)='0';                             
         if index(mytrtarr(i),'100.0)') gt 0  then mytrtarr(i)=tranwrd(mytrtarr(i),'100.0)','100)');
         if length(strip(scan(mytrtarr(i),2,'(.'))) eq 2 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','( ');
         else if length(strip(scan(mytrtarr(i),2,'(.'))) eq 1 then mytrtarr(i)=tranwrd(mytrtarr(i),'(','(  ');
      end;
      if lowcase(row_var)='cmdecod' then aval_namec=tranwrd(aval_namec,'; ',';');
   run;

   %let _default_box=&_default_boxx.;
   %put NOTE: Variable _default_box=&_default_box.;
   %IF &run_report. ne N %then %do;
      *-------------------------------------------------------;
      *ODS OPEN- OPENS RTF DESTINATION                        ;
      *-------------------------------------------------------;
      %M_ODSOPEN (OUTREPORT=, BODYTITLEOPT=0, STYLE=TLFSTYLE); 

      *-------------------------------------------------------;
      *REPORT- PROC REPORT MODULE                             ;
      *-------------------------------------------------------;      
      %if &tab_breakvar. eq %str() %then %let tab_breakvar=pageno;
      
      %M_AVAL_REPORT (INDSN=aval_allreport1, BIGNDSN=bign1, spanheadopt=Y , INDENTOPT=N, 
         breakopt=N, breakvar=&tab_breakvar.);

      *-------------------------------------------------------;
      *ODS CLOSE- CLOSES RTF DESTINATION                      ;
      *-------------------------------------------------------;
      %M_ODSCLOSE;
   %end;

   ******************************************************************************;
   *** Start Handle GENCODE Option                                         ***;
   ******************************************************************************;
   %if "&gencode" = "Y" %then %do;
      *** 1. Intialize source macro location and options ***;
      options noxwait xsync;
      options linesize=max;
      %let srcmac=m_read_tlf_meta2.sas;

      *** 2. Create a copy of the m_read_tlf_meta2 macro in a temporary location. ***;
      data _null_;
         length copycmd curpath $300;
         curpath = pathname('work');
         copycmd = "systask command '" || 'copy "' || strip("&srcmac") || '" "' || strip(curpath) || '\srcmac.sas"' || "' WAIT";
         call symputx('copycmd',copycmd);

         *** Define location of updated macro ***;
         srcmac = strip(curpath) || '\srcmac.sas';
         call symputx('srcmac',srcmac);
         srcmac2 = strip(curpath) || '\srcmac2.sas';
         call symputx('srcmac2',srcmac2);
         srcmac3 = strip(curpath) || '\srcmac3.sas';
         call symputx('srcmac3',srcmac3);
         maclog = strip(curpath) || '\srcmac.log';
         call symputx('maclog',maclog);
      run;
         
      *** Perform the copy ***;
      &copycmd;

      *** 3. Update the copied version of this program to comment out TLF macros. ***;
      filename inmacro "&srcmac";
      filename outmacro "&srcmac2";

      data out;
         infile inmacro length=len truncover lrecl=300 end=eof;
         input var  $varying300. len;

         *** Comment out some macros ***;
         olen=length(trim(var));
    
         nlen=length(trim(var));
         if nlen > olen then len = len + (nlen-olen) + 1;

         file outmacro lrecl=300;

         *** Add test run options ***;
         if _n_ = 1 then do;
            put '*** Add Run-Time options ***;';
            put 'options mprint nosymbolgen nonotes nomlogic nonumber;';
            put 'options linesize = max;';
            put " ";
            put '*** Carry over the macro variables from predecessor ***;';
            meta_file=symget('meta_file');
            run_report=symget('run_report');
            put '%let meta_file=' meta_file +(-1) ';';
            put '%let run_report=' run_report +(-1) ';';
            put " ";
         end;

         *** Handle global macro variable definition ***;
         if index(lowcase(var),'%global ') then do;
            length curvar $200;
            curvar = substr(var,index(lowcase(var),'%global')+8);
            curvar = strip(tranwrd(curvar,';',''));
            var = trim(var) || ' %put *global ' || trim(curvar) || ' %str(;)  ;';
            len = length(trim(var));
         end;

         *** Handle skip comment macro variables ***;
         if index(var,'&skip') then do;
            var = tranwrd(var,'&skip ','&skip %put *skip ');
            var = trim(var) || ';';
            len = length(trim(var));
         end;

         put var $varying300. len ;

         *** Close out log file ***;
         if eof then do;
            meta_file=symget('meta_file');
            run_report=symget('run_report');
            put '*** Invoke a test run of the macro with specified meta data Excel ***;';
            put "proc printto log='&maclog'; run;";
            put '%m_read_tlf_meta2(meta_file=' meta_file ', run_report=' run_report ');';
            put "proc printto; run;";
         end;
      run;

      *** 4. Submit this modified program with MPRINT option on while saving the log file in a temporary location. ***; 
      %include "&srcmac2";

      *** Capture the curren program name and assign the new output with suffix '_gen' ***;
      data _null_;
         set sashelp.vextfl;
         if (substr(fileref,1,3)='_LN' or substr
            (fileref,1,3)='#LN' or substr(fileref,1,3)='SYS') and
            index(upcase(xpath),'.SAS')>0 then do;
            outpgm = tranwrd(lowcase(xpath),'.sas','_gencode.sas');
            call symput("outpgm",trim(outpgm));
            stop;
         end;
      run;

      *** 5. Parse thru the log file and remove extraneous SAS message in order to retain resolve program. ***;
      filename inlog "&maclog";
      filename outpgm "&srcmac3";

      data _null_;
         infile inlog length=len truncover lrecl=800 end=eof;
         input var  $varying800. len;
         file outpgm lrecl=800;

         skip = 0;
         *** Filter out code generated not used in run time version ***;
         retain filter 0;
         if index(var,'*** Specification 1: Read the meta data Excel file and start to process the report information. ***;') then filter=1;
         if index(var,'*** Create WORK datasets from TAB_DATESET macro variables and apply TAB_POP subset conditions ***;') then filter=0;

         if index(var,'*** Only delete if there are formsts identified ***;') then filter=1;
         if index(var,'*** Create TRT, $TRTC formats for treatment variables trtn, trt ***;') then filter=0;

         if index(var,'*** Check for type of summary stats to be created ***;') then filter=1;
         if index(var,'(M_BIGN):') then filter=0;

         if index(var,'*** Read Row_Meta FOR count Variables ***;') then filter=1;
         if index(var,'global max_aval_cnt_block ;') then filter=0;

         if index(var,'data _null_;') and index(var,'(M_UTL_VARCHECK):') then filter=1;

         if index(var,'(M_AVAL_COUNT):') then filter=0;
         if index(var,'(M_TEMPLATES):') then filter=0;
         if index(var,'(M_AVAL_ALLDATA):') then filter=0;
         if index(var,'(M_AVAL_SUM_TRANS):') then filter=0;
         if index(var,'(M_AVAL_ALLDATA):') then filter=0;
         if index(var,'* TRANSPOSE THE DATASETS ;') then filter=0;

         if index(var,'*global max_aval_cnt_block ;') then skip=1; 
         if index(var,'*global ae_rep_sort_var ;') then skip=1; 

         *** Handle global macro variable ***;
         if index(lowcase(var),'*global ') then var=tranwrd(var,'*','%');
         if index(lowcase(var),'*skip') then var=tranwrd(var,'*','&');

         *** Hold onto the current macro name ***;
         length curmac $80;
         retain curmac ;
         if index(var,'MPRINT(')=1 then curmac = substr(var,8,index(var,'): ')-8);
         if index(var,'MAUTOLOCDISPLAY(M_AVAL_REPORT)') then curmac = 'M_AVAL_REPORT';
         if index(var,'MAUTOLOCDISPLAY(M_ODSCLOSE)') then curmac = 'M_ODSCLOSE';
         if index(var,'MAUTOLOCDISPLAY(REM_BLKPG)') then curmac = 'M_ODSCLOSE';          
         
         *** Skip macros that are already called within another macro ***;
         if curmac = 'M_PREC_DECM' and index(var,'ALERT:I: ') then skip =1;
         if curmac = 'M_TEMPLATES' and index(var,'ALERT:I: ') then skip =1;

         if curmac = 'M_ODSOPEN' and index(var,'ALERT:I: ')=0 then skip =1;
         if curmac = 'M_AVAL_REPORT' and index(var,'ALERT:I: ')=0 then skip =1;
         if curmac = 'M_AVAL_ALLDATA' and index(var,'ALERT:I: ')=0 then skip =1;
         if curmac = 'M_ODSCLOSE' and index(var,'ALERT:I: ')=0 then skip =1;
         if curmac = 'M_PGBRK' and anyalpha(tranwrd(var,'byvars',''))=0 then skip =1;
         if curmac = 'M_PGBRK' and anyalpha(tranwrd(var,'byvars1',''))=0 then skip =1;
         if curmac = 'REM_BLKPG' then skip =1;
         if index(var,'The SAS System') then skip=1;
      
         if index(var,'ALERT:I: ') = 1 then do;
            *** Handle M_BIGN ***;
            if curmac = 'M_BIGN' then do;
              if prxmatch('/(^|ALERT:I: |\()INDSN( PROCESSED|=)/',var) then var = '%M_BIGN(INDSN=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else do;
                 var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';

                 *** Handle quotation ***;
                 if prxmatch('/(^|ALERT:I: |\()BIGN_WHERE( PROCESSED|=)/',var) and (index(var,"'") or index(var,'"')) then do;
                    var = tranwrd(var,'BIGN_WHERE=','BIGN_WHERE=%bquote(');
                    var = tranwrd(var,',','),');
                 end;
              end;
              if prxmatch('/(^|ALERT:I: |\()VERSION( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_AVAL_COUNT ***;     
            if curmac = 'M_AVAL_COUNT' then do;
              if prxmatch('/(^|ALERT:I: |\()INDSN( PROCESSED|=)/',var) then var = '%M_AVAL_COUNT(INDSN=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()VERSION( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_AVAL_SUM ***;     
            if curmac = 'M_AVAL_SUM' then do;
              if prxmatch('/(^|ALERT:I: |\()INDSN( PROCESSED|=)/',var) then var = '%M_AVAL_SUM(INDSN=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else do;
                 var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';

                 *** Handle coma or special characters ***;
                 if prxmatch('/(^|ALERT:I: |\()AVAL_LABEL( PROCESSED|=)/',var) and index(var,",") then do;
                    var = tranwrd(var,'AVAL_LABEL=','AVAL_LABEL=%str(');
                    var = substr(var,1,length(trim(var))-1) || '),';
                 end;
              end;
              if prxmatch('/(^|ALERT:I: |\()FMT( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            /*** Skip M_PREC_DECM since it is called within %M_AVAL_SUM ***
            *** Handle M_PREC_DECM ***;     
            if curmac = 'M_PREC_DECM' then do;
              if prxmatch('/(^|ALERT:I: |\()AVAL_SUM_PRE( PROCESSED|=)/',var) then var = '%M_PREC_DECM(AVAL_SUM_PRE=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()BLOCK( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;
            ***/

            /*** Skip TEMPLATE since it is called within %M_ODSOPEN ***
            *** Handle M_TEMPLATES ***;
            if curmac = 'M_TEMPLATES' then do;
              if prxmatch('/(^|ALERT:I: |\()POINTSIZE( PROCESSED|=)/',var) then var = '%M_TEMPLATES(POINTSIZE=' || trim(substr(var,index(var,'- ')+2)) || ');';
            end;
            ***/

            *** Handle M_AVAL_ALLDATA ***;
            if curmac = 'M_AVAL_ALLDATA' then do;
              if prxmatch('/(^|ALERT:I: |\()OUTDSN( PROCESSED|=)/',var) then var = '%M_AVAL_ALLDATA(OUTDSN=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()VERSION( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_AVAL_SUM_TRANS ***;
            if curmac = 'M_AVAL_SUM_TRANS' then do;
              if prxmatch('/(^|ALERT:I: |\()AVAL_INPUT( PROCESSED|=)/',var) then var = '%M_AVAL_SUM_TRANS(AVAL_INPUT=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else do;
                 var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';

                 *** Handle quotation ***;
                 if prxmatch('/(^|ALERT:I: |\()AVAL_INPUT( PROCESSED|=)/',var) and (index(var,"'") or index(var,'"')) then do;
                    var = tranwrd(var,'AVAL_INPUT=','AVAL_INPUT=%bquote(');
                    var = tranwrd(var,',','),');
                 end;
              end;
              if prxmatch('/(^|ALERT:I: |\()TRANS_ID( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_PGBRK ***;
            if curmac = 'M_PGBRK' then do;
              if prxmatch('/(^|ALERT:I: |\()INDSN1( PROCESSED|=)/',var) then var = '%M_PGBRK(INDSN1=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()FCOL_WIDTH( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_ODSOPEN ***;
            if curmac = 'M_ODSOPEN' then do;
              if prxmatch('/(^|ALERT:I: |\()OUTREPORT( PROCESSED|=)/',var) then var = '%M_ODSOPEN(OUTREPORT=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()BODYTITLEOPT( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_AVAL_REPORT ***;
            if curmac = 'M_AVAL_REPORT' then do;
              if prxmatch('/(^|ALERT:I: |\()INDSN( PROCESSED|=)/',var) then var = '%M_AVAL_REPORT(INDSN=' || trim(substr(var,index(var,'- ')+2)) || ',';
              else var = trim(tranwrd(substr(var,10),' PROCESSED - ','=')) || ',';
              if prxmatch('/(^|ALERT:I: |\()REPTYPE( PROCESSED|=)/',var) then var = tranwrd(var,',',');'); 
            end;

            *** Handle M_ODSCLOSE ***;
            if curmac = 'M_ODSCLOSE' then do;
              if prxmatch('/(^|ALERT:I: |\()ODSTYPE( PROCESSED|=)/',var) then var = '%M_ODSCLOSE(ODSTYPE=' || trim(substr(var,index(var,'- ')+2)) || ');';
            end;
            if curmac = 'M_READ_TLF_META2' then skip=1;
         end;

         *** Skip over SAS System statements ***;
         _var = lag(var);
         if index(var,'ERROR:') or 
            index(var,'************')=1 or 
            index(var,'WARNING:') or 
            index(var,'%m_read_tlf_meta2') or
            index(var,'MAUTOLOCDISPLAY(M_PREC_DECM):') or
            index(var,'MAUTOLOCDISPLAY(M_AVAL_SUM):') or
            index(var,'MAUTOLOCDISPLAY(LOWCASE):') or
            index(var,'MAUTOLOCDISPLAY(M_BIGN):') or        
            index(var,'MAUTOLOCDISPLAY(M_GET_PGMNAME):') or
            index(var,'MAUTOLOCDISPLAY(M_AVAL_COUNT):') or
            index(var,'MAUTOLOCDISPLAY(M_TEMPLATES):') or
            index(var,'MAUTOLOCDISPLAY(M_AVAL_ALLDATA):') or
            index(var,'proc printto; run;') or         
            index(var,'MAUTOLOCDISPLAY(M_UTL_VARCHECK):') or         
            index(var,'MAUTOLOCDISPLAY(M_AVAL_SUM_TRANS):') or         
            index(var,'MAUTOLOCDISPLAY(M_PGBRK):') or         
            index(var,'MAUTOLOCDISPLAY(M_ODSOPEN):') or         
            index(var,'*** Mark the end of parameter') or         
            index(var,'checking and there were ER RORs found ***;') or         
            index(var,'_ERROR_') or         
            index(var,'      1:90 ') or         
            index(var,'INFO: ') = 1 or
            index(compress(var),'MPRINT(M_BIGN):;') or
            index(compress(var),'MPRINT(M_AVAL_SUM):;') or
            index(compress(var),'MPRINT(M_PREC_DECM):') or
            index(compress(var),'MPRINT(M_TEMPLATES):;') or
            index(compress(var),'MPRINT(M_AVAL_ALLDATA):;') or
            index(compress(var),'MPRINT(M_AVAL_COUNT):;') or
            index(compress(var),'MPRINT(M_AVAL_SUM_TRANS):;') or
            index(compress(var),'MPRINT(M_PGBRK):;') or
            index(compress(var),'MPRINT(M_ODSOPEN):;') or
            index(compress(var),'MPRINT(M_AVAL_REPORT):;') or
            index(compress(var),'MPRINT(V_JM_TRTVAR):;') or 
            index(var,'MPRINT(M_READ_TLF_META2):  ;') or 
            index(var,'MPRINT(M_READ_TLF_META):  ;') or
            index(var,'MPRINT(M_READ_TLF_META):   run;') or
            index(var,'MPRINT(M_BIGN): ') or
            index(var,'MPRINT(M_AVAL_SUM): ') or
            index(var,'MPRINT(M_PREC_DECM):') or
            index(var,'MPRINT(M_TEMPLATES): ') or
            index(var,'MPRINT(M_AVAL_ALLDATA): ') or
            index(var,'MPRINT(M_AVAL_COUNT): ') or
            index(var,'MPRINT(M_AVAL_SUM_TRANS): ') or
            index(var,'MPRINT(M_PGBRK): ') or
            index(var,'MPRINT(M_ODSOPEN): ') or
            index(var,'MPRINT(M_AVAL_REPORT):') or
            index(var,'MPRINT(V_JM_TRTVAR') or 
            index(var,'label in AVAL_LABEL.";') or 
            index(var,'block number in BLOCK.";') or 
            index(var,'"ALERT:I: GROUP FMT IS NOT PASSED') or 
            (index(_var,'INFO: Character variables ') and index(var,' block')) or 
            (index(_var,'INFO: Character variables ') and index(var,' box')) or 
            (index(_var,'INFO: Character variables ') and index(var,' curblock')) or 
            (index(_var,'INFO: Character variables ') and index(var,' aval_input')) or 
            (index(_var,'INFO: Character variables ') and index(var,' aval_input')) or 
            (index(_var,'INFO: Character variables ') and index(var,' curin')) or 
            (index(_var,'INFO: Character variables ') and index(var,' SECONDARY_WHERE')) or 
            (index(var,'aval_input') and anyalpha(tranwrd(var,'aval_input',''))=0) or 
            (index(var,'curvar') and anyalpha(tranwrd(var,'curvar',''))=0) or 
            (index(var,'m_jm_byvar') and anyalpha(tranwrd(var,'m_jm_byvar',''))=0) or 
            (index(var,'aval_input') and anyalpha(tranwrd(var,'aval_input',''))=0) or 
            (index(var,'block') and anyalpha(tranwrd(var,'block',''))=0) or 
            (index(var,'curin') and anyalpha(tranwrd(var,'curin',''))=0) or 
            (index(_var,' run;') and anyalpha(var) =0 )or 
            index(var,'is reserved for totals counts, not sub-category counts -99.') or
            index(var,'VAR_type=CHAR')=1 or 
            index(var,'+(-1) "." ;')=1 or 
            index(var,'have no effect.') or 
            compress(var) = ';' or 
            compress(var) = '***;' or 
            strip(var) = '*** Mark the end of parameter checking' or 
            index(var,'MPRINT(M_ODSCLOSE): ')   
         then skip = 1;
         if _n_ = 1 then skip=1;

         *** Skip some extraneous long lines ***;
         if curmac = 'M_TEMPLATES' then do;
            if index(var,"'FixedEmphasisFont'=") then skip = 1;
            if index(var,'"Times New Roman,') then skip = 1;
            if index(var,"8pt);") then skip = 1;
            if index(var,"'FixedEmphasisFont'=") then skip = 1; 
            if index(var,"'headingEmphasisFont'=") then skip = 1;
         end;
         if compress(var) = '9' then skip=1;
         if compress(var) = '14' then skip=1;
         if curmac = 'M_AVAL_SUM_TRANS' then do;
            if trim(substr(var,16))='suffix' then skip=1;
            if trim(substr(var,16))='v_suffix' then skip=1;
            if (index(var,'m_jm_byvar') and anyalpha(tranwrd(var,'m_jm_byvar',''))=0) then skip=1;
         end;
         if curmac = 'M_AVAL_COUNT' then do;
            if trim(substr(var,16))='box' then skip=1;
            if trim(substr(var,16))='SECONDARY_WHERE' then skip=1;
            if var = 'VAR_type=NUM' then skip=1;
            if index(var,'reserved for totals counts, not sub-category counts -99.') then skip=1;
         end;
         if curmac = 'M_AVAL_SUM' then do;
            if (index(var,' name ') and anyalpha(tranwrd(var,'name',''))=0) then skip=1;
            if var = 'VAR_type=NUM' then skip=1;
         end;
         if curmac = 'M_PREC_DECM' then do;
            if (index(var,'variables concatenated).')) then skip=1;
         end;

         if compress(var) = '' then skip=1;
         if index(var,'proc printto;') then skip=1;

         *** Remove prefix MPRINT ***;
         var = tranwrd(var,'MPRINT(M_READ_TLF_META2): ','');
         var = tranwrd(var,'MPRINT(M_READ_TLF_META): ','');
         var = tranwrd(var,'MPRINT(M_AVAL_COUNT):  ','');
         var = tranwrd(var,'MPRINT(M_UTL_VARCHECK):   ','');
         var = tranwrd(var,'MPRINT(UPDATE_TRANS):  ','');
         var=left(var);
         if skip=0 and filter=0 then put var $varying800. len ;
      run;

      filename inlog;
      filename outpgm;

      *** Create temporary programs for processing ***;
      data _null_;
         length outpgm1 outpgm2 $200;
         curpath = pathname('work');
         outpgm1 = trim(curpath) || '\tlf_pgm1.sas';
         call symput('outpgm1',outpgm1);
      run;
    
      *** Capture the original program ***;
      filename inorig "%m_get_pgmname.sas";
      data oriprog (keep=curline);
         length curline $255 ;
         infile inorig length=len truncover lrecl=255 end=eof;
         input curline  $varying255. len; 
         retain dropline 0;
         if index(curline,'read_tlf_meta(') then dropline = 1;

         *** Identify first comment block to remove it ***;
         retain comcnt 0;
         if index(curline,'/*') then comcnt = comcnt + 1;
         if index(curline,'*/') then comcnt = comcnt + 1;
         _curline = lag(curline);
         if index(_curline,'*/') then comcnt = comcnt + 1;         

         if dropline = 0 and comcnt >= 3 then output;
      run;
     
      *** Add indentation for legibility ***;
      filename inpgm;
      filename inpgm "&srcmac3";
      filename outpgm1 "&outpgm";

      data gen_tlf;      
         length message curuser outpgm $800;
         infile inpgm length=len truncover lrecl=800 end=eof;
         input var  $varying800. len;
         file outpgm1 lrecl=800;

         curdate = put(date(),date9.);
         curuser=symget('sysuserid');
         outpgm = symget('outpgm');
         do i=1 to length(outpgm);
            if substr(outpgm,i,1) = '\' then curpgm=substr(outpgm,i+1);
         end;
         curpgm = tranwrd(curpgm,'_gencode.sas','.sas');
               
         *** Generate program header ***;
         if _n_ = 1 then do;
            put "/*************************************************************************      ";
            put " * STUDY DRUG:        Global Template Programs/Macros";
            put " * PROTOCOL NO:       Global  ";
            put " * PROGRAMMER:        " curuser;
            put " * DATE CREATED:      " curdate;
            put " * PROGRAM NAME:      " curpgm; 
            put " * DESCRIPTION:       Template program to create " curpgm "Table ";
            put " * DATA SETS USED:    ADSL";
            put " ************************************************************************";
            put " PROGRAM MODIFICATION LOG";
            put " *************************************************************************";
            put " Programmer:  ";
            put " Date:        ";
            put " Description: ";
            put " ************************************************************************/";

            *** Generate the original program except for call to the read_tlf_meta macro ***;
            length curline $255;
            dsid=open('oriprog', 'i');      
            if not dsid then do;                                                                                                                     
                message=sysmsg();                                                                                                                         
                put message;                                                                                                                              
                abort;                                                                                                                              
            end;
            else do;
               cnt =1;
               do while (fetchobs(dsid,cnt) = 0);
                  curline = getvarc(dsid,varnum(dsid,'curline'));
                  len2 = length(trim(curline));
                  put curline $varying255. len2 ;
                  cnt = cnt + 1;
               end;
               dsid = close(dsid);
            end;
         end;

         *** Skip over SAS System statements ***;
         var=left(var);
         length inchar space $100 l_var $800;
         retain incnt 0;
         space = "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~";
         if index(var,'run;') = 1 then incnt = incnt -3;
         if index(var,'quit;') = 1 then incnt = incnt -3;
         if index(var,'end;') = 1 and incnt > 0 then incnt = incnt -3;

         if incnt > 0 then do;
            inchar = substr(space,1,incnt);
            var = trim(inchar) || var;
            var = tranwrd(var,'~',' ');
            len = len + incnt;
            put var $varying800. len ;
         end;
         else put var $varying800. len ;
         if index(var,'proc ') = 1 then incnt = incnt +3;
         if index(var,'data ') = 1 then incnt = incnt +3;
         if index(var,'then do;') then incnt = incnt +3;
         if index(var,'else do;') then incnt = incnt +3;
         if index(var,'do i') then incnt = incnt +3;

         if index(var,'run;')=1 then put " ";
         if index(var,'quit;')=1 then put " ";
         if incnt < 0 then incnt=0;
      run;

      *** Verify if the file was successfully created ***; 
      data _null_;
         if fileexist("&outpgm") then do;
            put " ";
            meta_file = "'" || strip("&outpgm") || "'.";
            put "NOTE: [gen_tlf_pgm] successfully generated the TLF program "
                meta_file;
            put " ";
         end;
         else do;
            put " ";
            put "ER" "ROR: [gen_tlf_pgm] had difficulties generating the TLF program "
                meta_file;
            put " ";
         end;
      run;

      *** Make a backup of the original program and then copy the generated code in its place. ***;
      data _null_;
         curpath = pathname('sasuser');
         dobak = trim(curpath) || "\dobak.bat";
         call symputx('dobak',dobak);

         bakcmd = "systask command '" || ' "' || strip(dobak) || '" ' || " ' NOWAIT";
         call symputx('bakcmd',bakcmd);

      run;
      filename dobak "&dobak";

      data _null_; 
         file dobak lrecl=300 ;
         genpgm = symget('outpgm');
         outpgm = tranwrd(genpgm,'_gencode.sas','.sas');
         arcpgm = tranwrd(outpgm,'pgm\tlf\','pgm\tlf\archive\');

         length cmd $300;
         put "timeout /t 1";
         cmd = 'copy "' || trim(outpgm) || '" "' || trim(arcpgm) || '"';
         put cmd;
         cmd = 'copy "' || trim(genpgm) || '" "' || trim(outpgm) || '"';
         put cmd;
         cmd = 'del "' || trim(genpgm) || '"';
         put cmd;
      run;

      *** Perform back of original program ***;
      &bakcmd;

   %end;
   ******************************************************************************;
   *** End Handle GENCODE Option                                           ***;
   ******************************************************************************;

   *** Mark the end of parameter checking and there were ER RORs found ***;
   %endcheck: 

%mend m_read_tlf_meta;

