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
              'SUPPLEMENT_TO_SMINN', 'NDEP_TO_SMINN', 'FFIX_TO_SMINN'"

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
