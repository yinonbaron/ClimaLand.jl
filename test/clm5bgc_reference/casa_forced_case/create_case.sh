#!/bin/bash
# Build a two-day branch case whose four natural soil columns receive the CASA
# litter tape at CLM's transported carbon-input boundary.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REFERENCE=$(dirname "$HERE")
source "$REFERENCE/scripts/clm5bgc_env.sh"
source "$REFERENCE/scripts/hist_fields.sh"

CASE_NAME=CLM5BGCREF_f19_casa_forced
SUBMIT=1
TAPE_MANIFEST=
EXPECTED_RESTART_SHA=${EXPECTED_RESTART_SHA:-fbf703ef38b251211c82d0f553c49781d30e0432c116270fb348a5558350ec72}
while [ $# -gt 0 ]; do
  case "$1" in
    --manifest) TAPE_MANIFEST=$2; shift 2 ;;
    --case) CASE_NAME=$2; shift 2 ;;
    --no-submit) SUBMIT=0; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$TAPE_MANIFEST" ] || { echo "--manifest is required" >&2; exit 2; }
[ -f "$TAPE_MANIFEST" ] || { echo "tape manifest not found: $TAPE_MANIFEST" >&2; exit 1; }

CASE=$CLM5REF_ROOT/cases/$CASE_NAME
SPINRUN=$CESM_SCRATCH/$BGC_SPINUP_CASE/run
RESTART=$SPINRUN/$BGC_SPINUP_CASE.clm2.r.$BGC_REFDATE-00000.nc
[ ! -e "$CASE" ] || { echo "case exists: $CASE" >&2; exit 1; }
[ -f "$RESTART" ] || { echo "accepted year-21 restart not found: $RESTART" >&2; exit 1; }
ACTUAL_RESTART_SHA=$(sha256sum "$RESTART" | awk '{print $1}')
[ "$ACTUAL_RESTART_SHA" = "$EXPECTED_RESTART_SHA" ] || {
  echo "year-21 restart checksum mismatch" >&2
  exit 1
}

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
./xmlchange STOP_OPTION=ndays,STOP_N=2
./xmlchange REST_OPTION=ndays,REST_N=1

bash "$REFERENCE/scripts/apply_patch.sh" "$CASE"
cp "$HERE/CASALitterForcingMod.F90" SourceMods/src.clm/
"$CLM5BGC_PYTHON" "$HERE/patch_cesm_sources.py" SourceMods/src.clm
"$CLM5BGC_PYTHON" "$HERE/stage_forcing.py" \
  --manifest "$TAPE_MANIFEST" \
  --sites "$HERE/sites.json" \
  --output "$CASE/casa_litter_forcing.dat" \
  --provenance "$CASE/casa_litter_forcing_provenance.json" \
  --restart "$RESTART" \
  --restart-sha256 "$EXPECTED_RESTART_SHA"

cat > user_nl_clm <<NL
! CASA-forced CLM5BGC two-day branch case (issue #86).
! The accepted year-21 state comes from the branch restart. SourceMods replace
! only the four natural soil columns' transported carbon input.
hist_empty_htapes = .true.
hist_nhtfrq = 1
hist_mfilt = 96
hist_dov2xy = .false.
hist_ndens = 1
hist_avgflag_pertape = 'A'
hist_fincl1 = $FIELDS_INSTRUMENTED_TSTEP, 'PCT_SAND_vr', 'PCT_CLAY_vr'
NL

./case.setup
RUNDIR=$(./xmlquery RUNDIR --value)
mkdir -p "$RUNDIR"
cp "$SPINRUN"/$BGC_SPINUP_CASE.*.$BGC_REFDATE-00000.* "$RUNDIR"/
cp "$SPINRUN"/rpointer.* "$RUNDIR"/
cp "$CASE/casa_litter_forcing.dat" "$RUNDIR"/
cp "$CASE/casa_litter_forcing_provenance.json" "$RUNDIR"/
printf '%s  %s\n' "$ACTUAL_RESTART_SHA" "$(basename "$RESTART")" \
  > "$RUNDIR/casa_forced_restart.sha256"

./preview_namelists >/dev/null
missing=$(./check_input_data 2>&1 | grep -ci "missing file" || true)
[ "$missing" -eq 0 ] || { echo "missing CESM inputs: $missing" >&2; exit 1; }
./case.build --skip-provenance-check
[ "$SUBMIT" -eq 0 ] || ./case.submit
echo "case: $CASE"
echo "rundir: $RUNDIR"
