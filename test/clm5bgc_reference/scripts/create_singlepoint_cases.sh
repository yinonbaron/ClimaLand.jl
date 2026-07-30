#!/bin/bash
# One PTS_MODE case per reference site, over the same window and from the same
# spun-up state as the global timestep case, so the two can be compared.
#
# A global tape at timestep frequency costs 9.35 GiB per simulated day; the same
# tape for one point costs a few MB. The multi-year driven comparison is only
# affordable if a single-point column reproduces the corresponding column of the
# global run, and that is measured here rather than assumed (ADR 0001).
#
# PTS_MODE cases CANNOT be branch runs. A branch reads the global restart on the
# global column decomposition, and a single-point case has a different (much
# smaller) column list, so the read does not map.
#
# The obvious alternative, `finidat` + `use_init_interp`, DOES NOT WORK in this
# CLM version either. init_interp gets as far as matching every output subgrid
# element to exactly one input element and then aborts setting up the
# multi-level interpolators, reading COL_Z back from its own destination
# template:
#
#   NetCDF: Start+count exceeds dimension bound
#   pio_support::pio_die: pionfget_mod.F90:289
#     initInterp2dvar.F90:185 -> initInterpMultilevelContainer.F90:274
#
# It fails identically at all four sites and under both `init_interp_method`
# values ('general' and 'use_finidat_areas'). So a PTS_MODE case cannot be
# started from the global spun-up state at all here -- see README §5.
#
# A second, independent blocker: with the reference compset's ACTIVE river
# (MOSART) and glacier (CISM) components, a PTS_MODE run aborts in the coupler
# because those components stay on the full 13824-cell grid while the land is
# one cell:
#
#   MCT::m_SparseMatrixPlus:: FATAL -- length of vector y different from row
#   count of sMat. Length of y = 1  Number of rows in sMat = 13824
#
# The cases therefore use a STUB river and glacier (SROF, SGLC), which is a
# different compset from the one the spinup and the global reference ran.
#
# The cases are consequently run COLD and used for the FORCING comparison only,
# which is the part of the equivalence question that actually depends on
# single-point mode: DATM interpolates GSWP3 to a single target point rather
# than to the whole grid, and the atmospheric forcing does not depend on the
# land initial state, so a cold start measures it exactly.
#
# Usage: create_singlepoint_cases.sh [--days N] [--site NAME] [--no-submit]
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"
source "$CLM5BGC_SCRIPTS/hist_fields.sh"

DAYS=2
SUBMIT=1
ONLY_SITE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --days) DAYS="$2"; shift 2 ;;
    --site) ONLY_SITE="$2"; shift 2 ;;
    --no-submit) SUBMIT=0; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

SITES_JSON=$CLM5REF_ROOT/scripts/sites.json

site_names=$("$CLM5BGC_PYTHON" -c "
import json, sys
print(' '.join(json.load(open('$SITES_JSON'))['sites']))")

for site in $site_names; do
  [ -n "$ONLY_SITE" ] && [ "$site" != "$ONLY_SITE" ] && continue
  read -r LAT LON < <("$CLM5BGC_PYTHON" -c "
import json
s = json.load(open('$SITES_JSON'))['sites']['$site']
print(s['lat'], s['lon_east'])")
  CASENAME=CLM5BGCREF_ptsstub_$site
  CASE=$CLM5REF_ROOT/cases/$CASENAME
  if [ -e "$CASE" ]; then echo "case exists, skipping: $CASE"; continue; fi

  echo "=== $site  lat=$LAT lon=$LON"
  $CESMROOT/cime/scripts/create_newcase --case "$CASE" \
    --compset 1850_DATM%GSWP3v1_CLM50%BGC-CROP_SICE_SOCN_SROF_SGLC_SWAV \
    --res f19_g17 --mach "$MACH" --compiler "$COMPILER" --mpilib "$MPILIB" \
    --project none --run-unsupported
  cd "$CASE"
  ./xmlchange PTS_MODE=TRUE
  ./xmlchange PTS_LAT=$LAT
  ./xmlchange PTS_LON=$LON
  ./xmlchange NTASKS=1,NTHRDS=1
  ./xmlchange JOB_WALLCLOCK_TIME=01:00:00
  ./xmlchange DOUT_S=FALSE
  ./xmlchange DIN_LOC_ROOT_CLMFORC=$CESM_INPUTDATA/atm/datm7
  ./xmlchange RUN_TYPE=startup
  ./xmlchange RUN_STARTDATE=$BGC_REFDATE
  ./xmlchange STOP_OPTION=ndays,STOP_N=$DAYS
  ./xmlchange REST_OPTION=ndays,REST_N=1
  ./xmlchange CLM_FORCE_COLDSTART=on

  cat > user_nl_clm <<NL
!------------------------------------------------------------------------
! Single-point forcing-comparison case at $site (issue #69).
!
! Same compset, grid, forcing and window as CLM5BGCREF_f19_tstep, run cold:
! neither a branch nor use_init_interp can start a PTS_MODE case from the
! global spun-up state in this CLM version (see the header comment). The land
! state therefore differs from the global run by construction, and only the
! atmospheric forcing -- which does not depend on land state -- is compared.
!------------------------------------------------------------------------

hist_nhtfrq = 0, 1
hist_mfilt  = 1, 48
hist_dov2xy = .true., .false.
hist_ndens  = 2, 1

hist_fincl2 = $FIELDS_STOCK_TSTEP
NL

  ./case.setup
  ./preview_namelists >/dev/null
  m=$(./check_input_data 2>&1 | grep -ci "missing file" || true); echo "missing inputs: $m"
  [ "$m" -eq 0 ] || { echo "ERROR: missing inputs at $site"; exit 1; }
  ./case.build --skip-provenance-check
  echo "BUILD DONE $site"
  [ "$SUBMIT" -eq 1 ] && ./case.submit
done
