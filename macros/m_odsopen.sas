/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_ODSOPEN.SAS
 * DESCRIPTION:       Prepare ODS options and output file for report generation            
 * DATA SETS USED:    None
 * Parameter: OUTREPORT - Output report path and file name (i.e. &rsltpath.\&outputnm..rtf)        
 *            POINTSIZE (req) - The point size for font in report.  (i.e. 8)  
 *                         If missing, it will get the value &default_fontsize
 *            ODSTYPE - ODS Report output file type  (i.e. RTF)
 *            STYLE - ODS template style as defined in %M_TEMPLATES (i.e. TLFSTYLE, TLFSERIF)
 *            BODYTITLEOPT - Report body title option (i.e. 1)     
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_ODSOPEN (OUTREPORT=, POINTSIZE=, ODSTYPE=rtf, STYLE=TLFSTYLE, BODYTITLEOPT=);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: OUTREPORT PROCESSED - &OUTREPORT.";
      PUT "ALERT:I: POINTSIZE PROCESSED - &POINTSIZE.";
      PUT "ALERT:I: ODSTYPE PROCESSED - &ODSTYPE.";
      PUT "ALERT:I: STYLE PROCESSED - &STYLE.";
      PUT "ALERT:I: BODYTITLEOPT PROCESSED - &BODYTITLEOPT.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_ODSOPEN] is currently running macro %m_odsopen version 1.0.';
      put " ";
   run;

   *** Default if OUTPUTNM is not defined ***;
   %if %symexist(outputnm)=0 %then %do;
   data _null_;
      set sashelp.vextfl;
      if (substr(fileref,1,3)='_LN' or substr
         (fileref,1,3)='#LN' or substr(fileref,1,3)='SYS') and
         index(upcase(xpath),'.SAS')>0 then do;
            do i = 1 to length(xpath);
               curchar = substr(xpath,i,1);
               %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
               if curchar = '/' then slashpos = i;
               %end;
               %else %do;
               if curchar = '\' then slashpos = i;
               %end;
            end;
            outputnm = lowcase(substr(xpath,slashpos+1));
            outputnm = compress(tranwrd(outputnm,'.sas',''));

            call symput("outputnm",trim(outputnm));
         stop;
      end;
   run;
   %end;


   *** Initialize er ror checking condition ***;      
   %let _err=no;
   
   data _null_;
      *** Apply default if not specified ***;
      if "&OUTREPORT" = "" then do;
         %if %symexist(rsltpath)=0 and %symexist(outputnm)=0  %then %do;
            put " ";
            put "ER" "ROR: [M_ODSOPEN] is missing required parameter OUTREPORT. "
                'This specifies the output report path and file name (i.e. &rsltpath./&outputnm..rtf).';
            put " ";
            call symput('_err','yes');
         %end;
         %else %do;
            %if %index(%upcase(&sysscp), LIN) = 1 %then %do;
            outreport = strip("&rsltpath./&outputnm..rtf");
            call symputx('OUTREPORT',"&rsltpath./&outputnm..rtf");
            %end;
            %else %do;
            outreport = strip("&rsltpath.\&outputnm..rtf");
            call symputx('OUTREPORT',"&rsltpath.\&outputnm..rtf");
            %end;
            put "NOTE: [M_ODSOPEN] is missing required parameter OUTREPORT. "
                "However, the output report path and file name is default to: &rsltpath./&outputnm..rtf.";
            put " ";

            *** Verify if result path exists ***;
            if fileexist("&rsltpath") = 0 then do;
               put " ";
               put "ER" "ROR: [M_ODSOPEN] contains in invalid path (&rsltpath) value used for parameter OUTREPORT. "
                   'This specifies the output report path and file name (i.e. &rsltpath./&outputnm..rtf).';
               put " ";
               call symput('_err','yes');
            end;
         %end;
      end;

      if "&POINTSIZE" = "" then do;
         *** Apply the default fontsize if that is specified ***;
         %if %symexist(default_fontsize)=0 %then %do;
            put " ";
            put "ER" "ROR: [M_ODSOPEN] is missing required parameter POINTSIZE. "
                "This specifies the point size for font in report (i.e. 8).";
            put " ";
            call symput('_err','yes');
         %end;
         %else %do;
            if "&default_fontsize" ne "" then do;
               call symputx('POINTSIZE',"&default_fontsize");            
               put "NOTE: [M_ODSOPEN] is missing required parameter POINTSIZE. "
                   "However, the default was set to: &default_fontsize..";
               put " ";
            end;
            else do;
               put " ";
               put "ER" "ROR: [M_ODSOPEN] is missing required parameter POINTSIZE. "
                   "This specifies the point size for font in report (i.e. 8).";
               put " ";
               call symput('_err','yes');
            end;
         %end;         
      end;
      else do;
         pointsize=input("&pointsize",best.);
         if pointsize < 1 or pointsize > 7200 then do;
            put " ";
            put "ER" "ROR: [M_ODSOPEN] contains an invalid value '&pointsize' for parameter POINTSIZE. "
                "This specifies the point size for font in report (i.e. 8).";
            put " ";
            call symput('_err','yes');
         end;
      end;

      if "&ODSTYPE" = "" then do;
         call symputx('ODSTYPE',"rtf");
         put "NOTE: [M_ODSOPEN] is missing parameter ODSTYPE. "
             "However, the default was set to: RTF.";
         put " ";
      end;

      if "&STYLE" = "" then do;
         call symputx('STYLE',"TLFStyle");
         put "NOTE: [M_ODSOPEN] is missing parameter STYLE. "
             "However, the default was set to: TLFStyle.";
         put " ";
      end;

   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Verify invalid values ***;
   data _null_;
      pointsize = strip("&POINTSIZE");
      pointsize = tranwrd(pointsize,'0','');
      pointsize = tranwrd(pointsize,'1','');
      pointsize = tranwrd(pointsize,'2','');
      pointsize = tranwrd(pointsize,'3','');
      pointsize = tranwrd(pointsize,'4','');
      pointsize = tranwrd(pointsize,'5','');
      pointsize = tranwrd(pointsize,'6','');
      pointsize = tranwrd(pointsize,'7','');
      pointsize = tranwrd(pointsize,'8','');
      pointsize = tranwrd(pointsize,'9','');
      pointsize = tranwrd(pointsize,'.','');
      if pointsize ne '' then do;
         put " ";
         put "ER" "ROR: [M_ODSOPEN] contain invalid characters (" pointsize +(-1) ") for POINTSIZE parameter. "
             "This specifies the point size for font in report (i.e. 8).";
         put " ";
         call symput('_err','yes');
      end;

      odstype=upcase(strip("&ODSTYPE"));
      if odstype ne '' and odstype not in("RTF","PDF") then do;
         put " ";
         put "ER" "ROR: [M_ODSOPEN] contain invalid value '&ODSTYPE' for ODSTYPE parameter. "
             "This specifies the ODS Report output file type (i.e. RTF).";
         put " ";
         call symput('_err','yes');
      end;

      STYLE=upcase(strip("&STYLE"));
      if STYLE ne '' and STYLE not in("TLFSTYLE","TLFSERIF") then do;
         put " ";
         put "ER" "ROR: [M_ODSOPEN] contain invalid value '&STYLE' for STYLE parameter. "
             'This specifies the ODS template style as defined in %M_TEMPLATES (i.e. TLFSTYLE, TLFSERIF).';
         put " ";
         call symput('_err','yes');
      end;

      titleopt = upcase(strip("&BODYTITLEOPT"));
      if titleopt not in("1","YES","Y","0") then do;
         put " ";
         put "ER" "ROR: [M_ODSOPEN] contain invalid value '&BODYTITLEOPT' for BODYTITLEOPT parameter. "
             "This specifies the report body title option (i.e. 1).";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;
  
   *** Apply Column Spacing if aplied earlier thru global macro variablew _COLSPACING ***;
   %if %symexist(_colspacing) ne 0 %then %do;
      *** Only apply option for COLSPACING if specified. ***;
      %M_TEMPLATES(POINTSIZE=&POINTSIZE., COLSPACING=&_colspacing. );
   %end;
   %else %do;
      %M_TEMPLATES(POINTSIZE=&POINTSIZE.);
   %end;

   options orientation=landscape nodate 
   %if "&bodytitleopt" = "1" or "&bodytitleopt" = "Y" or "&bodytitleopt" = "YES" %then %do;
           number;
   %end;
   %else %do;
           nonumber;
   %end;

ods escapechar="^";
ods listing close;
ods &odstype. file="&outreport." style=&STYLE
   %if "&bodytitleopt" = "1" or "&bodytitleopt" = "Y" or "&bodytitleopt" = "YES" %then %do;
bodytitle
   %end;
;

   *** Create the filename to be used later to remove page break in M_ODSCLOSE ***;
   filename _fixrtf "&outreport.";

   *** Mark the end of parameter checking ***;
   %endcheck:

%mend M_ODSOPEN;
