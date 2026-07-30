#!/bin/bash
# Shared paths for every CLM5BGC reference script. Source, do not execute.
#
# Every path is overridable from the environment so the scripts are portable to
# another machine; the defaults are the locations on chemfarm2020 where the
# existing CLM5 soil reference (CLM5REF_*) was produced.

: "${CLM5REF_ROOT:=/gpfs01/home/yinonmb/clm5_soil_reference}"
: "${CESMROOT:=/gpfs01/home/yinonmb/my_cesm_sandbox}"
: "${CESM_SCRATCH:=/gpfs01/work/yinonmb/CESM2/scratch}"
: "${CESM_INPUTDATA:=/gpfs01/work/yinonmb/CESM2/inputdata}"

# The 20-year spun-up biogeochemistry case and the restart date the CLM5BGC
# reference branches from. Nothing here re-runs that spinup.
: "${BGC_SPINUP_CASE:=CLM5REF_BgcCrop_f19}"
: "${BGC_REFDATE:=0021-01-01}"

# The instrumented (#70) executable is built in its own case; the stock-field
# case (#68) shares every other setting with it.
: "${BGC_TSTEP_CASE:=CLM5BGCREF_f19_tstep}"

: "${MACH:=chemfarm2020}"
: "${COMPILER:=intel}"
: "${MPILIB:=impi}"
: "${NTASKS:=256}"

CLM5BGC_SCRIPTS="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
CLM5BGC_REF="$( dirname "$CLM5BGC_SCRIPTS" )"
export CLM5REF_ROOT CESMROOT CESM_SCRATCH CESM_INPUTDATA CLM5BGC_SCRIPTS CLM5BGC_REF

# Python with xarray/netCDF4. The system python3 has neither.
: "${CLM5BGC_PYTHON:=/home/yinonmb/.conda/envs/esmvaltool/bin/python}"
export CLM5BGC_PYTHON

# CIME on this machine needs python 3.9, perl bignum shims and a standalone
# cmake; all three fixes live with the existing reference.
source "$CLM5REF_ROOT/env/setup_env.sh"
