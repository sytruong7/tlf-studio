/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_TEMPLATES.SAS
 * DESCRIPTION:       Define ODS template styles for RTF reports.
 * DATA SETS USED:    None
 * Parameter: POINTSIZE (req) - The point size for font in report.  (i.e. 8)  
 *            If missing, it will get the value &default_fontsize
 *            COLSPACING - Horizontal column pad spacing adjustment option (i.e. 3.5) 
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro M_TEMPLATES (POINTSIZE=9, COLSPACING=);

   *** Document in log what parameter value specified ***;
   data _null_;
      put ' ';
      put "******************* Parameter Values *******************";
      PUT "ALERT:I: POINTSIZE PROCESSED - &POINTSIZE.";
      PUT "ALERT:I: COLSPACING PROCESSED - &colspacing.";
      put "********************************************************";
      put " ";
      put 'NOTE: [M_TEMPLATES] is currently running macro %m_templates version 1.0.';
      put " ";
   run;

   *** Initialize er ror checking condition ***;
   %let _err=no;

   data _null_;
      if "&POINTSIZE" = "" then do;
         *** Apply the default fontsize if that is specified ***;
         %if %symexist(default_fontsize)=0 %then %do;
            put " ";
            put "ER" "ROR: [M_TEMPLATES] is missing required parameter POINTSIZE. "
                "This specifies the point size for font in report (i.e. 8).";
            put " ";
            call symput('_err','yes');
         %end;
         %else %do;
            call symputx('POINTSIZE',"&default_fontsize");
            put "NOTE: [M_TEMPLATES] is missing required parameter POINTSIZE. "
                "However, the default was set to: &default_fontsize..";
            put " ";
         %end;         
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   *** Hold onto Column Spacing for use in M_ODSOPEN ***;
   %global _colspacing;
   %if %length(&colspacing) %then %let _colspacing=&colspacing;
   %else %let _colspacing=;

   *** Verify if the pointsize is a valid numeric value ***;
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
         put "ER" "ROR: [M_TEMPLATES] contain invalid characters (" pointsize +(-1) ") for POINTSIZE parameter. "
             "This specifies the point size for font in report (i.e. 8).";
         put " ";
         call symput('_err','yes');
      end;
   run;

   %if "&_err" = "yes" %then %goto endcheck;

   ods path(prepend) work.templat(update);

   *** Define the ODS style for serif reports with Time Roman fonts ***;
   proc template;
      define style TLFSerif;
         parent=styles.rtf;
         replace fonts /
            'titlefont2'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'titlefont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'Strongfont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'EmphasisFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'FixedEmphasisFont'=("Times New Roman, Times New Roman",2)
            'FixedStrongFont'=("Times New Roman, Times New Roman",2)
            'FixedHeadingFont'=("Times New Roman, Times New Roman",2)
            'BatchFixedFont'=("SAS Monospace,Times New Roman, Times New Roman",2)
            'FixedFont'=("Times New Roman, Times New Roman",2)
            'headingEmphasisFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'headingFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'docFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'footFont'=("Times New Roman, Times New Roman",8pt);
         style pageno from pageno /
            font=fonts("strongfont")
            pretext="Page "
            posttext=" of ^{lastpage} ";
         style header from table /rules=groups  
            frame=above
            frameborder=on 
            frameborderwidth=0.5
            font_weight=light
            cellspacing=.25
            cellpadding=1.0
            borderwidth=1.5pt;
         style table from table /rules=groups  
         %if %length(&colspacing) > 0 %then %do;
            frame = hsides
            cellpadding = &colspacing.pt
            /*cellspacing = &colspacing.pt*/
            /*borderwidth = &colspacing.pt*/
         %end;
         %else %do;
            frame=above 
            cellspacing=0.25
            cellpadding=1.0
         %end;
         ;
         style systemtitle from systemtitle / asis=on;
         style systemfooter from systemfooter / asis=on;
         replace headersAndFooters from cell/
            font=fonts('TitleFont')
            foreground=black
            background=white;
         replace SystemFooter from TitlesAndFooters /
            font = Fonts('footFont');
         replace SystemTitles from TitlesAndFooters /
            font = Fonts('TitleFont');
         replace Body from Document
            "Controls the Body file. " /
            bottommargin = 1.01in   /* 1.01 from footnote to edge */
         topmargin    = 1.18in   /* 1.18 from 1st header title to edge */
         rightmargin  = 0.79in
         leftmargin   = 0.81in;
      end;
   run;

   *** Define the ODS style for Tables or Listing Reports with Courier fonts ***;
   proc template;
      define style TLFSTYLE;
         parent=styles.rtf;
         replace fonts /
            'titlefont2'=("Courier New, Courier New",&POINTSIZE.pt,bold)
            'titlefont'=("Courier New, Courier New",&POINTSIZE.pt,bold)
            'Strongfont'=("Courier New, Courier New",&POINTSIZE.pt)
            'EmphasisFont'=("Courier New, Courier New",&POINTSIZE.pt)
            'FixedEmphasisFont'=("Courier New, Courier New",2)
            'FixedStrongFont'=("Courier New, Courier New",2)
            'FixedHeadingFont'=("Courier New, Courier New",2)
            'BatchFixedFont'=("SAS Monospace,Courier New, Courier New",2)
            'FixedFont'=("Courier New, Courier New",2)
            'headingEmphasisFont'=("Courier New, Courier New",&POINTSIZE.pt,bold)
            'headingFont'=("Courier New, Courier New",&POINTSIZE.pt,bold)
            'docFont'=("Courier New, Courier New",&POINTSIZE.pt)
            'footFont'=("Courier New, Courier New",8pt);
         style pageno from pageno /
            font=fonts("strongfont")
            pretext="Page "
            posttext=" of ^{lastpage} ";
         style header from table /rules=groups  
            frame=above
            frameborder=on 
            frameborderwidth=0.5
            font_weight=light
            cellspacing=.25
            cellpadding=1.0
            borderwidth=1.5pt;
         style table from table /rules=groups  
         %if %length(&colspacing) > 0 %then %do;
            frame = hsides
            cellpadding = &colspacing.pt
            /*cellspacing = &colspacing.pt*/
            /*borderwidth = &colspacing.pt*/
         %end;
         %else %do;
            frame=above 
            cellspacing=0.25
            cellpadding=1.0
         %end;
         ;
         style systemtitle from systemtitle / asis=on;
         style systemfooter from systemfooter / asis=on;
         replace headersAndFooters from cell/
            font=fonts('TitleFont')
            foreground=black
            background=white;
         replace SystemFooter from TitlesAndFooters /
            font = Fonts('footFont');
         replace SystemTitles from TitlesAndFooters /
            font = Fonts('TitleFont');
         replace Body from Document
            "Controls the Body file. " /
            bottommargin = 1.01in   /* 1.01 from footnote to edge */
         topmargin    = 1.18in   /* 1.18 from 1st header title to edge */
         rightmargin  = 0.79in
         leftmargin   = 0.81in;
      end;
   run;
   
   *** Define the ODS style for Intext Tables with Time Roman fonts ***;
   proc template;
      define style InTXTStyle;
         parent=styles.rtf;
         replace fonts /
            'titlefont2'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'titlefont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'Strongfont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'EmphasisFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'FixedEmphasisFont'=("Times New Roman, Times New Roman",2)
            'FixedStrongFont'=("Times New Roman, Times New Roman",2)
            'FixedHeadingFont'=("Times New Roman, Times New Roman",2)
            'BatchFixedFont'=("SAS Monospace,Times New Roman, Times New Roman",2)
            'FixedFont'=("Times New Roman, Times New Roman",2)
            'headingEmphasisFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'headingFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt,bold)
            'docFont'=("Times New Roman, Times New Roman",&POINTSIZE.pt)
            'footFont'=("Times New Roman, Times New Roman",8pt);
         style pageno from pageno /
            font=fonts("strongfont")
            pretext="Page "
            posttext=" of ^{lastpage} ";
         style header from table /rules=groups  
            frame=above
            frameborder=on 
            frameborderwidth=0.5
            font_weight=light
            cellspacing=.25
            cellpadding=1.0
            borderwidth=1.5pt;
         style table from table /rules=groups  
         %if %length(&colspacing) > 0 %then %do;
            frame = hsides
            cellpadding = &colspacing.pt
            /*cellspacing = &colspacing.pt
            borderwidth = &colspacing.pt*/
         %end;
         %else %do;
            frame=above 
            cellspacing=0.25
            cellpadding=1.0
         %end;
         ;
         style systemtitle from systemtitle / asis=on;
         style systemfooter from systemfooter / asis=on;
         replace headersAndFooters from cell/
            font=fonts('TitleFont')
            foreground=black
            background=white;
         replace SystemFooter from TitlesAndFooters /
            font = Fonts('footFont');
         replace SystemTitles from TitlesAndFooters /
            font = Fonts('TitleFont');
         replace Body from Document
            "Controls the Body file. " /
            bottommargin = 1.01in   /* 1.01 from footnote to edge */
         topmargin    = 1.18in   /* 1.18 from 1st header title to edge */
         rightmargin  = 1.00in
         leftmargin   = 1.00in;
      end;
   run;
   
   *** Mark the end of parameter checking ***;
   %endcheck:

%mend M_TEMPLATES;
