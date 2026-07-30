#!/bin/bash
# The instrumented case: the timestep-frequency branch case of #68, built with
# clm5bgc_external_inputs.patch, requesting the external-input aggregates and
# the vertically resolved diagnostics that stock CLM registers as inactive.
#
# Identical to create_tstep_case.sh in every other respect, so a run of this
# case can be differenced against a run of that one to confirm the
# instrumentation is diagnostic-only.
#
# Usage: create_instrumented_case.sh [--days N] [--case NAME] [--no-submit]
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"
source "$CLM5BGC_SCRIPTS/hist_fields.sh"

DAYS=1
SUBMIT=1
CASENAME=CLM5BGCREF_f19_instr
while [ $# -gt 0 ]; do
  case "$1" in
    --days) DAYS="$2"; shift 2 ;;
    --case) CASENAME="$2"; shift 2 ;;
    --no-submit) SUBMIT=0; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

CASE=$CLM5REF_ROOT/cases/$CASENAME
SPINRUN=$CESM_SCRATCH/$BGC_SPINUP_CASE/run
[ -e "$CASE" ] && { echo "case exists: $CASE"; exit 1; }

$CESMROOT/cime/scripts/create_newcase --case "$CASE" --compset I1850Clm50BgcCrop \
  --res f19_g17 --mach "$MACH" --compiler "$COMPILER" --mpilib "$MPILIB" \
  --project none --run-unsupported
cd "$CASE"
./xmlchange NTASKS=$NTASKS,NTHRDS=1
./xmlchange JOB_WALLCLOCK_TIME=04:00:00
./xmlchange DOUT_S=FALSE
./xmlchange DIN_LOC_ROOT_CLMFORC=$CESM_INPUTDATA/atm/datm7
./xmlchange RUN_TYPE=branch
./xmlchange RUN_REFCASE=$BGC_SPINUP_CASE
./xmlchange RUN_REFDATE=$BGC_REFDATE
./xmlchange RUN_REFTOD=00000
./xmlchange GET_REFCASE=FALSE
./xmlchange CONTINUE_RUN=FALSE
./xmlchange STOP_OPTION=ndays,STOP_N=$DAYS
./xmlchange REST_OPTION=ndays,REST_N=1

bash "$CLM5BGC_SCRIPTS/apply_patch.sh" "$CASE"

cat > user_nl_clm <<NL
!------------------------------------------------------------------------
! CLM5BGC instrumented reference (issues #70, #71).
!
! Branch from the 20-year CLM5REF_BgcCrop_f19 spinup at $BGC_REFDATE, with the
! external-input instrumentation in SourceMods/src.clm.
!
! SOILPSI is requested explicitly. It is the quantity that drives W_SCALAR:
! MPa, computed from liquid water only, clamped to [-15, 0], on levgrnd. The
! SMP field that stock CLM writes by default is a different variable in
! different units and must not be substituted for it.
!------------------------------------------------------------------------

hist_nhtfrq = 0, 1
hist_mfilt  = 1, 48
hist_dov2xy = .true., .false.
hist_ndens  = 2, 1
hist_avgflag_pertape = ' ', 'A'

hist_fincl2 = $FIELDS_INSTRUMENTED_TSTEP
NL

./case.setup
RUNDIR=$(./xmlquery RUNDIR --value)
echo "staging branch restarts into $RUNDIR"
mkdir -p "$RUNDIR"
cp $SPINRUN/$BGC_SPINUP_CASE.*.$BGC_REFDATE-00000.* "$RUNDIR"/
cp $SPINRUN/rpointer.* "$RUNDIR"/

./preview_namelists >/dev/null
m=$(./check_input_data 2>&1 | grep -ci "missing file" || true); echo "missing inputs: $m"
[ "$m" -eq 0 ] || { echo "ERROR: missing inputs"; exit 1; }
./case.build --skip-provenance-check
echo "INSTRUMENTED BUILD DONE"
[ "$SUBMIT" -eq 1 ] && ./case.submit
echo "case: $CASE"
echo "rundir: $RUNDIR"
