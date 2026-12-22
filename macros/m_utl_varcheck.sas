/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/*************************************************************************      
 * STUDY DRUG:        All
 * PROTOCOL NO:       All  
 * PROGRAMMER:        Sy Truong
 * DATE CREATED:      11/20/2026
 * PROGRAM NAME:      M_UTL_VARCHECK.SAS
 * DESCRIPTION:       Check whether a variable exists in the data. Returns 0 if the variable does not exist
 * DATA SETS USED:    None
 * Parameter: 	INDS: (Req) - Name of the dataset where we woudl like to check for presence/absence of a variable
				VARTOCHK: (Req) - Name of the variable that we would like to check
 **Sample Macro call:
		%m_utl_varcheck(inds=adae,vartochk=aesev);
 *************************************************************************
 PROGRAM MODIFICATION LOG
 *************************************************************************
 Programmer:  
 Date:        
 Description: 
*************************************************************************/

%macro m_utl_varcheck(inds=,vartochk=);
   data _null_;
      dsid=open("&inds.");
	  check=varnum(dsid,"&vartochk.");
	  call symputx("&vartochk._exist",strip(put(check,best.)),'g');
   run;
   %put &&&vartochk._exist.;
%mend m_utl_varcheck;
