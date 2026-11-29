/*************************************************************************      
 * STUDY DRUG:        Global
 * PROTOCOL NO:       Global  
 * PROGRAMMER:        Contributor
 * DATE CREATED:      02/27/2023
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
%macro rk_ds_post(dtnames=);
   %if &dtnames. ne %str() %then
      %do;

         data adae1;
            set adam.adae_007 (drop=SMQ01NAM) ; *(obs=1000);
            where not missing(trt01an);

            if AEOUT in ("NOT RECOVERED/NOT RESOLVED","RECOVERING/RESOLVING" ) then
               AE_R1="Y";

            if AEOUT in ("NOT RECOVERED/NOT RESOLVED") then
               AE_R2="Y";

            if AEOUT in ("RECOVERING/RESOLVING" ) then
               AE_R3="Y";

            IF MISSING(AEBODSYS) THEN
               AEBODSYS="NOT CODED AEBODYSYS";

            IF MISSING(AEDECOD) THEN
               AEDECOD="*NOT CODED AEDECOD";
            aesev=aetoxgr;
            aesevn=atoxgrn;
            aetoxgrn = atoxgrn;

            LENGTH SMQ01NAM SMQ02NAM SMQ03NAM $200;

            if aebodsys in ('Gastrointestinal disorders' 'Cardiac arrest' 'Candida sepsis') then
               SMQ01NAM='Gastrointestinal disorders';

            if aebodsys in ('Blood and lymphatic system disorders' 'Abdominal pain') then
               SMQ03NAM='Blood and lymphatic system disorders';

            if aebodsys in ('Skin and subcutaneous tissue disorders') then
               SMQ02NAM='Rashes';
         run;

         * get trtsdt from adsl_007 study;
         proc sql noprint;
            create table adae2 as 
               select a.*, 
                  b.trtsdt
               from adae1 a,
                  adam.Adsl_007 b
               where a.usubjid = b.usubjid;
         quit;

         * final dataset per the original adam name;
         data adae;
            set adae2;

            if n(astdt,aendt) eq 2 then
               aedur=aendt-astdt+1;

            if n(astdt,trtsdt) eq 2 then
               aeonset=astdt-trtsdt+1;
         run;


         data adsl;
            set adam.adsl_007;
       
            if . < aage < 65 then
               agegr1n=1;
            else if aage >= 65 then
               agegr1n=2;

            sexn=input(strip(put(SEX, $SEXC.)),??best.);
            racen=input(strip(put(race, $RACEC.)),??best.);
            ethnicn = input(strip(put(ethnic, $ETHNICC.)),??best.);
            hgtbl=blheight;
         run;

          /**********************************************************************/
         *** delete all temporary datasets created   ****;
         /**********************************************************************/
         proc datasets lib=work nolist;
            delete adae1 adae2;
         quit;


      %end;
%mend;
