#!/bin/bash
# Apply clm5bgc_external_inputs.patch into a case's SourceMods/src.clm.
#
# The CESM sandbox is never modified. The affected files are copied out of
# $CESMROOT flat, the patch is applied to the copies, and the results are
# installed in SourceMods/src.clm, which CLM's build prefers over the component
# source and which also picks up the new module that has no counterpart there.
# This is the same shape as test/testbed_validation/fortran_compat.patch, which
# also patches only a copy.
#
# Run with no case directory to check the patch applies to the recorded source
# version without installing anything.
#
# Usage: apply_patch.sh [CASE_DIR]
set -euo pipefail
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/clm5bgc_env.sh"

PATCH=$CLM5BGC_REF/clm5bgc_external_inputs.patch
CASE=${1:-}
SRC=$CESMROOT/components/clm/src
EXPECTED_TAG=release-clm5.0.37

# A patch that silently applies to the wrong source version is worse than one
# that fails, so the version is checked rather than assumed.
tag=$(git -C "$CESMROOT/components/clm" describe --tags 2>/dev/null || echo unknown)
if [ "$tag" != "$EXPECTED_TAG" ]; then
  echo "WARNING: CLM source is at '$tag', patch was made against '$EXPECTED_TAG'" >&2
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/a"

for b in $(grep '^--- a/' "$PATCH" | sed 's|^--- a/||'); do
  f=$(find "$SRC" -name "$b" -print -quit)
  [ -n "$f" ] || { echo "not found in CLM source: $b" >&2; exit 1; }
  cp "$f" "$WORK/a/$b"
done
cp -r "$WORK/a" "$WORK/b"

( cd "$WORK/b" && patch -p1 --batch --forward < "$PATCH" )
echo "patch applies cleanly to $tag"

if [ -n "$CASE" ]; then
  mkdir -p "$CASE/SourceMods/src.clm"
  cp "$WORK"/b/*.F90 "$CASE/SourceMods/src.clm/"
  echo "installed $(ls "$WORK"/b/*.F90 | wc -l) files into $CASE/SourceMods/src.clm"
fi
