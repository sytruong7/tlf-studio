/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        All
 * PROTOCOL NO:       All  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_GEN_TRT_FMT.SAS
 * DESCRIPTION:       Create Treatment formats to be used in reporting
 * DATA SETS USED:    None
 * Parameter:         INDSN (Opt) - Name of the dataset to containing treatment information
 *                    INTRTVAR (Opt) - Name of the treatment variable that is used for formats
 * Sample Macro call:
 *    %m_gen_trt_fmt;
 *    %m_gen_trt_fmt(indsn=adsl,intrtvar=trt);
 *    %m_gen_trt_fmt(indsn=target,intrtvar=trt);
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_gen_trt_fmt(indsn=,intrtvar=);
   %local trt_fmt_exists trtc_fmt_exists _match_count _match_min _match_max;
   *** 1. Document in log what parameter values were specified. ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: INDSN PROCESSED - &INDSN.";
      PUT "ALERT:I: INTRTVAR PROCESSED - &INTRTVAR.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_GEN_TRT_FMT] is currently running macro %m_gen_trt_fmt version 1.0.';
      put " ";
   run;

   *** 2. If missing, default the parameters to: indsn=target and intrtvar=trt. ***;
   %if &indsn. eq %str() %then %let indsn=target;
   %if &intrtvar. eq %str() %then %let intrtvar=trt;

   ****************************************************************************************;                             
   *** Specification 4: Create TRT and $TRTC Formats for Treatment variables: TRTN, TRT ***;                             
   ****************************************************************************************;                             
   *** Create formats for Treatment variables ***;                             
   *** Check if the TRT, TRTC formats exist in format catalog. if Yes, delete them ***;                             
   proc format lib=work cntlout=fmtcatlog;                             
   run;                            

   *** Identify TRT numeric and TRTC character formats independently. ***;
   proc sql noprint;
      select count(*) into :trt_fmt_exists trimmed
      from fmtcatlog
      where upcase(fmtname) = 'TRT' and upcase(type) = 'N';

      select count(*) into :trtc_fmt_exists trimmed
      from fmtcatlog
      where upcase(fmtname) = 'TRTC' and upcase(type) = 'C';
   quit;

   *** Preserve the existing $TRTC definitions before deleting/rebuilding formats. ***;
   *** These definitions may contain valid treatment levels with zero subjects in the input. ***;
   data _existing_trt_levels;
      length &intrtvar. $200;
      set fmtcatlog;
      where upcase(fmtname) = 'TRTC' and upcase(type) = 'C'
            and index(upcase(hlo),'O') = 0;
      &intrtvar.n = input(strip(label), ?? best.);
      &intrtvar.  = strip(start);
      if not missing(&intrtvar.n) and not missing(&intrtvar.);
      keep &intrtvar.n &intrtvar.;
   run;

   proc sort data=_existing_trt_levels nodupkey;
      by &intrtvar.n;
   run;

   *** 3. Delete only the WORK formats that actually exist. ***;
   %if &trt_fmt_exists. > 0 or &trtc_fmt_exists. > 0 %then %do;
      proc catalog c=work.formats;
         %if &trt_fmt_exists. > 0 %then %do;
            delete trt / et=format;
         %end;
         %if &trtc_fmt_exists. > 0 %then %do;
            delete trtc / et=formatc;
         %end;
      quit;
   %end;

   *** 4. Create the TRT and $TRTC formats for treatment variables. ***;
   *** First capture treatment levels observed in the current input dataset. ***;
   proc sql;
      create table _observed_trt_levels as
      select distinct &intrtvar.n, &intrtvar.
      from &indsn.
      where &intrtvar.n ne .
      order by &intrtvar.n;
   quit;

   proc sort data=_observed_trt_levels nodupkey;
      by &intrtvar.n;
   run;

   *** Identify the observed treatment range that overlaps the existing $TRTC map. ***;
   *** Only gaps inside this matched range are eligible to be restored as zero-count levels. ***;
   proc sql noprint;
      select count(*),
             min(e.&intrtvar.n),
             max(e.&intrtvar.n)
        into :_match_count trimmed,
             :_match_min trimmed,
             :_match_max trimmed
      from _existing_trt_levels as e
      inner join _observed_trt_levels as o
         on e.&intrtvar.n = o.&intrtvar.n;
   quit;

   *** Keep only existing levels within the matched observed range. ***;
   *** This retains true zero-count gaps while excluding unrelated legacy treatment levels. ***;
   data _existing_relevant;
      set _existing_trt_levels;
      %if &_match_count. > 0 %then %do;
         if &intrtvar.n < &_match_min. or
            &intrtvar.n > &_match_max. then delete;
      %end;
      %else %do;
         delete;
      %end;
   run;

   proc sort data=_existing_relevant nodupkey;
      by &intrtvar.n;
   run;

   *** Merge relevant pre-existing levels with observed levels. ***;
   *** Observed labels take precedence, and missing in-range levels are retained for COUNT=0. ***;
   data trtlist;
      length &intrtvar. $200 _old_trt_label $200;
      merge _existing_relevant
               (in=_existing rename=(&intrtvar.=_old_trt_label))
            _observed_trt_levels(in=_observed);
      by &intrtvar.n;
      if _existing or _observed;
      if not _observed then &intrtvar. = _old_trt_label;
      drop _old_trt_label;
   run;

   proc sort data=trtlist nodupkey;
      by &intrtvar.n;
   run;
    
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

   *** Remove internal work datasets created by this macro. ***;
   proc datasets library=work nolist;
      delete _existing_trt_levels _existing_relevant _observed_trt_levels;
   quit;

%mend m_gen_trt_fmt;
