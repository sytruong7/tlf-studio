/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      03/13/2023
 * PROGRAM NAME:      rk_ds_post
 * DESCRIPTION:       Process datasets after copying to work library 
 * DATA SETS USED:    
 * Parameter:   DTNAMES - list of datasets to be processed per study needs
 *                        keeping it as missing - no datasets are updated
 *            
 ************************************************************************
PROGRAM MODIFICATION LOG
*************************************************************************
Programmer:  
Date:        
Description: 
*************************************************************************/
%macro rk_ds_post_lab(dtnames=);

%if &dtnames. ne %str() %then
      %do;
         libname libtemp "&anapath.\adam";
         
         data adlb_sel;
            set libtemp.adlb;
            length Rptfl $15;
            where ablfl ne 'Y';

            *get absolute difference between toxicity grades;
            if n(atoxgrn,btoxgrn) eq 2 then
               shiftdiff=abs(atoxgrn-btoxgrn);

            if not missing(atoxgrn) then
               do;
                  aperiod  = 1;
                  aperiodc = "Lab data tox worsened";
               end;

            if not missing(WTOXGRL) then
               do;
                  Rptfl = WTOXGRL;
                  Rptfn = input(scan(wtoxgrl, -1), best.);
               end;

            output;

            if WTOXGRL in ( "Grade 1" "Grade 2" "Grade 3" "Grade 4") then
               do;
                  Rptfl = "Grade 1-4";
                  Rptfn = 5;
               end;

            output;

            if WTOXGRL in ( "Grade 3" "Grade 4" "Grade 5") then
               do;
                  Rptfl = "Grade >=3";
                  Rptfn = 6;
               end;

            output;

            ** for table 1 ctcae 1;
      if not missing(shiftdiff) then
         do;
            Abworsefl = "All Grades";
            Abworsefn = 1;
         end;

      output;

      * for testing purpose using  to get the grades;
      if shiftdiff in (3,4) then
         do;
            Abworsefl = "Grade 3-4";
            Abworsefn = 2;
         end;

      output;
         run;

         proc sort data=adlb_sel;
            by usubjid  paramcd shiftdiff;
         run;

         * lab data with worsened from baseline - only one per each paramcd create a flag;
         data adlb;
            set adlb_sel;
            by usubjid paramcd shiftdiff;

            if last.paramcd then
               WorstshiftFL = 'Y';
         run;


       ****************************************************;
        *** adsl processing if needed *******;
        ***************************************************;
         data adsl;
            set libtemp.adsl;
         run;

         /**********************************************************************/
         *** delete all temporary datasets created   ****;
         /**********************************************************************/
         proc datasets lib=work nolist;
            delete adlb_sel;
         quit;

      %end;
%mend;
