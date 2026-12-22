/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/**************************************************************************
 * STUDY DRUG:        all
 * PROTOCOL NO:       all  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_DEL_DT_START.SAS
 * DESCRIPTION:       Delete all work area datasets at the start of TLF programs.
 * DATA SETS USED:    None
 * Parameter:         None
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_del_dt_start;
   *** Verify current session is running: SAS Display Manager, Enterprise Guide ***;
   %if %index(&sysprocessname,DMS) or %index(&sysprocessname,Object) %then %do;
      *** Delete all datasets in WORK library ***;
      proc datasets lib=work memtype=data kill nodetails nolist;
      quit;
   %end;
%mend m_del_dt_start;

