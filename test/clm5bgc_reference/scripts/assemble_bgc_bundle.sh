#!/bin/bash
# Assemble the portable CLM5BGC reference bundle.
#
# The production run is global and ~420 GB; the deliverable is four columns plus
# everything needed to drive, parameterise, initialise and verify a ClimaLand
# translation. The raw tape is disposable, the bundle is not.
#
# The bundle serves two roles that must not be conflated. As a DRIVER TAPE it
# supplies the prescribed drivers and both external input paths that force the
# translation. As a REFERENCE it supplies the pool trajectories the translation
# is compared against. Both come from the same run; they are different uses of
# it. The INITIAL CONDITION is neither: it comes from the restart, which carries
# every pool at double precision on the CLM column, rather than from the tape.
#
#   assemble_bgc_bundle.sh              assemble from already-extracted columns
#   assemble_bgc_bundle.sh --extract    re-extract from the raw run first
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"

: "${PROD_CASE:=CLM5BGCREF_f19_prod}"
: "${PROD_RUNDIR:=$CESM_SCRATCH/$PROD_CASE/run}"
: "${BUNDLE:=$CLM5REF_ROOT/bundle_clm5bgc}"
SITES=$CLM5REF_ROOT/scripts/sites.json
PY=$CLM5BGC_PYTHON

mkdir -p "$BUNDLE/columns" "$BUNDLE/namelists/$PROD_CASE" "$BUNDLE/scripts"

if [ "${1:-}" = "--extract" ]; then
  RESTART=$PROD_RUNDIR/$BGC_SPINUP_CASE.clm2.r.$BGC_REFDATE-00000.nc
  [ -f "$RESTART" ] || RESTART=$CESM_SCRATCH/$BGC_SPINUP_CASE/run/$BGC_SPINUP_CASE.clm2.r.$BGC_REFDATE-00000.nc
  echo "=== extracting reference columns and the initial-condition restart ==="
  "$PY" "$CLM5BGC_SCRIPTS/extract_bgc_columns.py" \
    --rundir "$PROD_RUNDIR" --case "$PROD_CASE" --sites "$SITES" \
    --out "$BUNDLE/columns" --tape h1 --restart "$RESTART"
fi

echo "=== time-invariant per-layer soil parameters and layer geometry ==="
cp "$CLM5REF_ROOT/bundle/clm5_soil_parameters.nc" "$BUNDLE/"

echo "=== provenance ==="
cp "$SITES" "$BUNDLE/"
cp "$CLM5BGC_REF/README.md" "$BUNDLE/"
cp "$CLM5BGC_REF/clm5bgc_external_inputs.patch" "$BUNDLE/"
cp "$CLM5BGC_SCRIPTS"/*.sh "$CLM5BGC_SCRIPTS"/*.py "$BUNDLE/scripts/"
for f in user_nl_clm; do
  cp "$CLM5REF_ROOT/cases/$PROD_CASE/$f" "$BUNDLE/namelists/$PROD_CASE/" 2>/dev/null || true
done
for f in lnd_in datm_in drv_in; do
  cp "$PROD_RUNDIR/$f" "$BUNDLE/namelists/$PROD_CASE/" 2>/dev/null || true
done

echo "=== validating ==="
"$PY" "$CLM5BGC_SCRIPTS/validate_bgc_bundle.py" --bundle "$BUNDLE" || {
  echo "bundle validation FAILED; not writing a manifest" >&2; exit 1; }

echo "=== manifest ==="
{
  echo "CLM5BGC reference bundle"
  echo "generated  : $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "CESM tag   : $(git -C "$CESMROOT" describe --tags 2>/dev/null || echo unknown)"
  echo "CLM tag    : $(git -C "$CESMROOT/components/clm" describe --tags 2>/dev/null || echo unknown)"
  echo "patch      : clm5bgc_external_inputs.patch (included)"
  echo "compset    : I1850Clm50BgcCrop"
  echo "grid       : f19_g17 (1.9x2.5)"
  echo "timestep   : 1800 s, history written every timestep"
  echo "subgrid    : CLM column, double precision (hist_dov2xy=.false., hist_ndens=1)"
  echo "window     : branch from $BGC_SPINUP_CASE at $BGC_REFDATE"
  echo
  echo "Verify after copying with:  sha256sum -c <(awk 'NF==3 && \$1 ~ /^[0-9a-f]{64}\$/ {print \$1\"  \"\$3}' MANIFEST.txt)"
  echo
  printf "%-64s %10s  %s\n" "sha256" "size(MB)" "file"
  cd "$BUNDLE"
  find . -type f ! -name MANIFEST.txt | sort | while read -r f; do
    printf "%s %10.2f  %s\n" "$(sha256sum "$f" | cut -d' ' -f1)" \
           "$(awk -v b="$(stat -c%s "$f")" 'BEGIN{printf "%.2f", b/1000000}')" "${f#./}"
  done
} > "$BUNDLE/MANIFEST.txt"

echo
echo "Bundle ready: $BUNDLE"
du -sh "$BUNDLE"
