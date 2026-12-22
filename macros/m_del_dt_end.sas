/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/**************************************************************************
 * STUDY DRUG:        all
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_DEL_DT_END.SAS
 * DESCRIPTION:       Delete all work area datasets at the end of TLF programs.
 * DATA SETS USED:    None
 * Parameter:         None
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_del_dt_end;
   *** Verify current session is running: SAS Display Manager, Enterprise Guide, or Batch. ***;
   %if %index(&sysprocessname,DMS) or %index(&sysprocessname,Object) or %index(&sysprocessname,Program) %then %do;
      *** Delete all datasets in WORK library ***;
      proc datasets lib=work memtype=data kill nodetails nolist;
      quit;
   %end;
%mend m_del_dt_end;

