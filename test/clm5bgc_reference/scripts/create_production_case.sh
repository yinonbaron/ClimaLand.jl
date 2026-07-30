#!/bin/bash
# The production reference window: the instrumented case run for the length the
# equivalence check (#69) allows.
#
# #69 found PTS_MODE unusable in this configuration, so the window is global and
# its length is set by storage rather than by wall time. Measured cost of the
# instrumented timestep tape is 42 GiB per simulated day globally, so the
# default 10-day window is ~420 GiB of raw tape, which is reduced to a few
# hundred MB once the reference columns are extracted. The raw tape is
# disposable; the bundle is the deliverable.
#
# Usage: create_production_case.sh [--days N] [--case NAME] [--no-submit]
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"

DAYS=10
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --days) DAYS="$2"; shift 2 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done

exec bash "$CLM5BGC_SCRIPTS/create_instrumented_case.sh" \
  --days "$DAYS" --case CLM5BGCREF_f19_prod "${ARGS[@]+"${ARGS[@]}"}"
