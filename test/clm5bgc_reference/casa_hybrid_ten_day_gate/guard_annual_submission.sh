#!/bin/bash
# Execute an annual submission command only after revalidating the ten-day gate.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$(dirname "$HERE")/scripts/clm5bgc_env.sh"

GATE=${CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE:-}
if [ $# -gt 0 ] && [ "$1" = "--gate" ]; then
  GATE=$2
  shift 2
fi
[ -n "$GATE" ] || {
  echo "CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE or --gate is required" >&2
  exit 2
}
[ "$#" -gt 0 ] || {
  echo "an annual submission command is required after --" >&2
  exit 2
}
[ "$1" != "--" ] || shift
[ "$#" -gt 0 ] || { echo "annual submission command is empty" >&2; exit 2; }

"$CLM5BGC_PYTHON" "$HERE/ten_day_gate.py" validate "$GATE"
exec "$@"
