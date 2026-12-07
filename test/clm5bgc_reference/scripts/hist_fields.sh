#!/bin/bash
# The CLM5BGC history field lists, in one place because three cases share them:
# the stock-field timestep case (#68), the single-point/global equivalence cases
# (#69) and the production reference run (#71).
#
# Every name here was checked against the CLM source before use. Requesting a
# field that `hist_addfld` never registered in this configuration is fatal in
# `htapes_fieldlist`, and the guards are compile-time and namelist-dependent, so
# a name that exists in CLM is not necessarily a name that exists in *this* run.
# The stock lists below were additionally confirmed present in the h0 output of
# CLM5REF_BgcCrop_f19, which is the same configuration.
#
# Vertical axes are NOT uniform and must not be assumed:
#   levsoi  (20) - carbon pools, HR_vr, T_SCALAR, W_SCALAR, O_SCALAR, SOILC_vr
#   levdcmp (25) - nitrogen pools, SOILN_vr, and everything hist_addfld_decomp
#                  registers with type2d='levdcmp'; only 1:20 carry decomposition
#   levgrnd (25) - TSOI, SMP
# See CONTEXT.md, "levsoi / levgrnd / levdcmp".

# --- Prognostic pool state -------------------------------------------------
# Seven pools; the names are built at runtime from the decomposition cascade,
# so they are literals here only because the cascade for this configuration
# (use_vertsoilc, use_nitrif_denitrif, CENTURY-style BGC) was verified in output.
FIELDS_POOLS_C="'LITR1C_vr', 'LITR2C_vr', 'LITR3C_vr', 'CWDC_vr',
              'SOIL1C_vr', 'SOIL2C_vr', 'SOIL3C_vr'"
FIELDS_POOLS_N="'LITR1N_vr', 'LITR2N_vr', 'LITR3N_vr', 'CWDN_vr',
              'SOIL1N_vr', 'SOIL2N_vr', 'SOIL3N_vr'"
FIELDS_MINERAL_N="'SMINN_vr', 'SMIN_NO3_vr', 'SMIN_NH4_vr'"

# --- Decomposition rate modifiers ------------------------------------------
# Three of CLM's four. depth_scalar is pure geometry and is not a history field.
# O_SCALAR is prescribed rather than translated (ADR 0002).
FIELDS_RATE_MODIFIERS="'T_SCALAR', 'W_SCALAR', 'O_SCALAR'"

# --- Respiration and nitrogen turnover -------------------------------------
FIELDS_HR="'HR_vr', 'HR', 'SOILC_vr', 'SOILN_vr'"
FIELDS_NFLUX="'POTENTIAL_IMMOB', 'ACTUAL_IMMOB', 'GROSS_NMIN', 'NET_NMIN',
              'F_NIT', 'F_DENIT', 'PLANT_NDEMAND', 'SMINN_TO_PLANT',
              'SUPPLEMENT_TO_SMINN', 'NDEP_TO_SMINN', 'FFIX_TO_SMINN',
              'FERT_TO_SMINN'"
# SOYFIXN_TO_SMINN is registered only when use_crop .and. .not. use_fun. This
# configuration has use_fun = .true., under which soybean fixation goes to the
# plant rather than to the mineral N pool, so the flux is identically zero and
# the field does not exist. Requesting it aborts the run in htapes_fieldlist.

# --- Column totals, for closing the aggregates against published sums -------
FIELDS_TOTALS="'TOTSOMC', 'TOTSOMN', 'TOTLITC', 'TOTLITN', 'CWDC', 'CWDN',
              'LITFALL', 'LITTERC_LOSS', 'SOMC_FIRE', 'COL_FIRE_CLOSS',
              'SOM_C_LEACHED', 'FPI', 'NFIX'"

# --- Soil physical state ----------------------------------------------------
# TSOI and SMP are on levgrnd; H2OSOI/SOILLIQ/SOILICE on levsoi. SMP is *not*
# the quantity that drives W_SCALAR -- that is soilpsi, in MPa (CONTEXT.md).
FIELDS_SOIL_STATE="'TSOI', 'H2OSOI', 'SOILLIQ', 'SOILICE', 'SMP'"

# --- Hydrology terms the leaching flux needs --------------------------------
FIELDS_HYDRO="'QDRAI', 'QDRAI_PERCH', 'QOVER', 'QINFL', 'QCHARGE'"

# --- Atmospheric forcing, echoed back --------------------------------------
# Present so a forcing difference is separable from a physics difference (#69),
# and so a driven translation sees exactly the boundary condition CLM saw.
FIELDS_FORCING="'RAIN', 'SNOW', 'TBOT', 'QBOT', 'WIND', 'FSDS', 'FLDS', 'PBOT'"

# The stock-field tape: everything above, no instrumentation.
FIELDS_STOCK_TSTEP="$FIELDS_POOLS_C,
              $FIELDS_POOLS_N,
              $FIELDS_MINERAL_N,
              $FIELDS_RATE_MODIFIERS,
              $FIELDS_HR,
              $FIELDS_NFLUX,
              $FIELDS_TOTALS,
              $FIELDS_SOIL_STATE,
              $FIELDS_HYDRO,
              $FIELDS_FORCING"

# A small subset, used by the verification tapes in #68. Two states and two
# fluxes is enough to establish the tape's time semantics, and keeping the
# verification tapes narrow keeps the short run cheap.
FIELDS_TAPE_SEMANTICS="'SOIL1C_vr', 'LITR1C_vr', 'TSOI', 'HR_vr', 'HR', 'T_SCALAR'"

# ---------------------------------------------------------------------------
# Fields below require the instrumented executable (clm5bgc_external_inputs.patch)
# or are registered by stock CLM with default='inactive' and must be requested.
# ---------------------------------------------------------------------------

# The two aggregate external-input arrays, split by code path (ADR 0003).
# Never sum these together: the transported path enters the implicit vertical
# transport solve in the same timestep, the direct path never does.
FIELDS_EXT_TRANSP="'LITR1C_EXT_TRANSP_vr', 'LITR2C_EXT_TRANSP_vr', 'LITR3C_EXT_TRANSP_vr',
              'CWDC_EXT_TRANSP_vr', 'SOIL1C_EXT_TRANSP_vr', 'SOIL2C_EXT_TRANSP_vr',
              'SOIL3C_EXT_TRANSP_vr',
              'LITR1N_EXT_TRANSP_vr', 'LITR2N_EXT_TRANSP_vr', 'LITR3N_EXT_TRANSP_vr',
              'CWDN_EXT_TRANSP_vr', 'SOIL1N_EXT_TRANSP_vr', 'SOIL2N_EXT_TRANSP_vr',
              'SOIL3N_EXT_TRANSP_vr'"
FIELDS_EXT_DIRECT="'LITR1C_EXT_DIRECT_vr', 'LITR2C_EXT_DIRECT_vr', 'LITR3C_EXT_DIRECT_vr',
              'CWDC_EXT_DIRECT_vr', 'SOIL1C_EXT_DIRECT_vr', 'SOIL2C_EXT_DIRECT_vr',
              'SOIL3C_EXT_DIRECT_vr',
              'LITR1N_EXT_DIRECT_vr', 'LITR2N_EXT_DIRECT_vr', 'LITR3N_EXT_DIRECT_vr',
              'CWDN_EXT_DIRECT_vr', 'SOIL1N_EXT_DIRECT_vr', 'SOIL2N_EXT_DIRECT_vr',
              'SOIL3N_EXT_DIRECT_vr'"
FIELDS_EXT_SMINN="'SMINN_EXT_INPUT_vr'"

# Registered by stock CLM but default='inactive'. SOILPSI is the quantity that
# drives W_SCALAR: MPa, liquid water only, clamped to [-15, 0], on levgrnd. It
# is NOT the same variable as SMP (mm, ice-blind). See CONTEXT.md.
FIELDS_INACTIVE_STATE="'SOILPSI', 'FPI_vr', 'NDEP_PROF', 'NFIXATION_PROF',
              'SOM_ADV_COEF', 'SOM_DIFFUS_COEF'"

# Per-transition cascade fluxes for the CENTURY cascade in this configuration:
# LITR1->SOIL1, LITR2->SOIL1, LITR3->SOIL2, SOIL1->SOIL2, SOIL1->SOIL3,
# SOIL2->SOIL1, SOIL2->SOIL3, SOIL3->SOIL1, CWD->LITR2, CWD->LITR3. A donor with
# two pathways gets the receiver's short name appended to its HR field, which is
# why SOIL1 and SOIL2 have two each and CWD, being coarse woody debris, has none.
FIELDS_CASCADE_HR="'LITR1_HR_vr', 'LITR2_HR_vr', 'LITR3_HR_vr',
              'SOIL1_HR_S2_vr', 'SOIL1_HR_S3_vr',
              'SOIL2_HR_S1_vr', 'SOIL2_HR_S3_vr', 'SOIL3_HR_vr'"
FIELDS_CASCADE_C="'LITR1C_TO_SOIL1C_vr', 'LITR2C_TO_SOIL1C_vr', 'LITR3C_TO_SOIL2C_vr',
              'SOIL1C_TO_SOIL2C_vr', 'SOIL1C_TO_SOIL3C_vr', 'SOIL2C_TO_SOIL1C_vr',
              'SOIL2C_TO_SOIL3C_vr', 'SOIL3C_TO_SOIL1C_vr',
              'CWDC_TO_LITR2C_vr', 'CWDC_TO_LITR3C_vr'"
FIELDS_CASCADE_N="'LITR1N_TO_SOIL1N_vr', 'LITR2N_TO_SOIL1N_vr', 'LITR3N_TO_SOIL2N_vr',
              'SOIL1N_TO_SOIL2N_vr', 'SOIL1N_TO_SOIL3N_vr', 'SOIL2N_TO_SOIL1N_vr',
              'SOIL2N_TO_SOIL3N_vr', 'SOIL3N_TO_SOIL1N_vr',
              'CWDN_TO_LITR2N_vr', 'CWDN_TO_LITR3N_vr'"

# Per-transition mineralization/immobilization. The name carries the receiver
# pool and the donor's short name, and CWD transitions have none.
FIELDS_CASCADE_SMINN="'SMINN_TO_SOIL1N_L1_vr', 'SMINN_TO_SOIL1N_L2_vr',
              'SMINN_TO_SOIL2N_L3_vr', 'SMINN_TO_SOIL2N_S1_vr',
              'SMINN_TO_SOIL3N_S1_vr', 'SMINN_TO_SOIL1N_S2_vr',
              'SMINN_TO_SOIL3N_S2_vr', 'SMINN_TO_SOIL1N_S3_vr'"

# Transport tendency. CLM builds these names into a character(24), so
# '<POOL>C_TNDNCY_VERT_TRANSPORT' is truncated to 24 characters before it
# reaches the master field list; the truncated form is what must be requested.
# CWD is excluded from transport diagnostics in stock CLM.
FIELDS_TRANSPORT_TENDENCY="'LITR1C_TNDNCY_VERT_TRANS', 'LITR2C_TNDNCY_VERT_TRANS',
              'LITR3C_TNDNCY_VERT_TRANS', 'SOIL1C_TNDNCY_VERT_TRANS',
              'SOIL2C_TNDNCY_VERT_TRANS', 'SOIL3C_TNDNCY_VERT_TRANS',
              'LITR1N_TNDNCY_VERT_TRANS', 'LITR2N_TNDNCY_VERT_TRANS',
              'LITR3N_TNDNCY_VERT_TRANS', 'SOIL1N_TNDNCY_VERT_TRANS',
              'SOIL2N_TNDNCY_VERT_TRANS', 'SOIL3N_TNDNCY_VERT_TRANS'"

# Leaching and fire loss. Fire loss is vertically resolved only for the litter
# and CWD pools, which is where CLM applies it.
FIELDS_LEACH_FIRE="'M_LITR1C_TO_LEACHING', 'M_LITR2C_TO_LEACHING', 'M_LITR3C_TO_LEACHING',
              'M_SOIL1C_TO_LEACHING', 'M_SOIL2C_TO_LEACHING', 'M_SOIL3C_TO_LEACHING',
              'M_LITR1C_TO_FIRE_vr', 'M_LITR2C_TO_FIRE_vr', 'M_LITR3C_TO_FIRE_vr',
              'M_CWDC_TO_FIRE_vr',
              'M_LITR1N_TO_FIRE_vr', 'M_LITR2N_TO_FIRE_vr', 'M_LITR3N_TO_FIRE_vr',
              'M_CWDN_TO_FIRE_vr'"

# Minimal case-local tape for the CASA-forced carbon reference.
# Keep this aligned with casa_forced_case/package_forced_reference.py.
FIELDS_CASA_FORCED="$FIELDS_POOLS_C,
              'LITR1C_EXT_TRANSP_vr', 'LITR2C_EXT_TRANSP_vr', 'LITR3C_EXT_TRANSP_vr',
              'CWDC_EXT_TRANSP_vr', 'SOIL1C_EXT_TRANSP_vr', 'SOIL2C_EXT_TRANSP_vr',
              'SOIL3C_EXT_TRANSP_vr',
              'LITR1C_EXT_DIRECT_vr', 'LITR2C_EXT_DIRECT_vr', 'LITR3C_EXT_DIRECT_vr',
              'CWDC_EXT_DIRECT_vr', 'SOIL1C_EXT_DIRECT_vr', 'SOIL2C_EXT_DIRECT_vr',
              'SOIL3C_EXT_DIRECT_vr',
              'HR_vr', 'TSOI', 'SOILPSI', 'O_SCALAR', 'FPI_vr', 'SOM_DIFFUS_COEF',
              $FIELDS_FORCING"

FIELDS_INSTRUMENTED_TSTEP="$FIELDS_STOCK_TSTEP,
              $FIELDS_EXT_TRANSP,
              $FIELDS_EXT_DIRECT,
              $FIELDS_EXT_SMINN,
              $FIELDS_INACTIVE_STATE,
              $FIELDS_CASCADE_HR,
              $FIELDS_CASCADE_C,
              $FIELDS_CASCADE_N,
              $FIELDS_CASCADE_SMINN,
              $FIELDS_TRANSPORT_TENDENCY,
              $FIELDS_LEACH_FIRE"
