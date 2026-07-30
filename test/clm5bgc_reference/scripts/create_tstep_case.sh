#!/bin/bash
# Branch the spun-up biogeochemistry case into a run that writes soil
# biogeochemistry history at the model's own timestep. Stock fields only.
#
# BRANCH, NOT CONTINUATION. CLM stores the history-tape configuration inside
# its restart file and refuses to let it change on a continuation:
#
#   ERROR: number of ntapes differs from restart file.
#          You can NOT change history options on restart.   histFileMod.F90:4065
#
# That guard sits inside `if (is_restart())`, and is_restart() is true only for
# nsrContinue (clm_time_manager.F90:1893). A branch run starts from the same
# restart yet is free to define new tapes. It also preserves the full prognostic
# state and the forcing sequence, unlike a hybrid start, which resets
# accumulators and puts a transient at the front of the window. This is the same
# reasoning, and the same mechanism, as the soil-physics reference case
# CLM5REF_Sp_f19_ref.
#
# Four tapes are defined:
#   h0  monthly means, gridcell, single precision, CLM's default BGC field set.
#       Context, and the published column totals that #70's aggregates close
#       against.
#   h1  EVERY TIMESTEP, time-average flag, CLM column, double precision. This is
#       the driver tape.
#   h2  every timestep, instantaneous flag, narrow field set. Verification only.
#   h3  daily mean, narrow field set. Verification only.
# h2 and h3 exist to establish the tape's time semantics empirically rather than
# by assumption; the production run (#71) drops them.
#
# hist_dov2xy = .false. on the timestep tapes, unlike the soil-physics reference
# which used gridcell means. With use_crop = .true. a gridcell holds a natural
# vegetation soil column AND separate crop columns, each with its own carbon and
# nitrogen state: at the temperate reference site the crop landunit is 29.4% of
# the gridcell across three columns, so the gridcell mean is not any soil column
# and cannot be a single-column reference. Writing on the CLM column dimension
# also puts the tape on the same subgrid axis as the restart, which is where the
# translation's initial condition comes from.
#
# hist_ndens = 1 on the timestep tapes writes double precision. The parity
# criterion for a driven comparison is eps-level, so a single-precision tape
# would set the floor rather than the model.
#
# Usage: create_tstep_case.sh [--days N] [--case NAME] [--no-submit]
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"
source "$CLM5BGC_SCRIPTS/hist_fields.sh"

DAYS=2
SUBMIT=1
CASENAME="$BGC_TSTEP_CASE"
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
[ -f "$SPINRUN/$BGC_SPINUP_CASE.clm2.r.$BGC_REFDATE-00000.nc" ] || {
  echo "no spinup restart at $BGC_REFDATE in $SPINRUN"; exit 1; }

# --run-unsupported: this compset is science-validated at f09. f19 is used to
# match the existing reference grid; the configuration is otherwise standard.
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

# hist_nhtfrq: 0 = monthly, positive = every N timesteps, negative = every N
# hours. hist_mfilt is samples per file; 48 = one day at dtime=1800.
cat > user_nl_clm <<NL
!------------------------------------------------------------------------
! CLM5BGC reference, stock fields at timestep frequency (issue #68).
!
! Branch from the 20-year CLM5REF_BgcCrop_f19 spinup at $BGC_REFDATE. No
! finidat / use_init_interp: on a branch the state comes from the restart.
!
! The default h0 field set is deliberately KEPT (hist_empty_htapes is not set),
! because for BGC it already carries the published column totals that the
! instrumented aggregates in #70 are closed against.
!------------------------------------------------------------------------

hist_nhtfrq = 0, 1, 1, -24
hist_mfilt  = 1, 48, 48, 1
hist_dov2xy = .true., .false., .false., .false.
hist_ndens  = 2, 1, 1, 1
hist_avgflag_pertape = ' ', 'A', 'I', 'A'

hist_fincl2 = $FIELDS_STOCK_TSTEP

hist_fincl3 = $FIELDS_TAPE_SEMANTICS

hist_fincl4 = $FIELDS_TAPE_SEMANTICS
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
echo "TSTEP BUILD DONE"
[ "$SUBMIT" -eq 1 ] && ./case.submit
echo "case: $CASE"
echo "rundir: $RUNDIR"
