#!/bin/bash
# Run and revalidate the conditional native repeated-year experiment.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
source "$ROOT/test/clm5bgc_reference/scripts/clm5bgc_env.sh"

CONFIG=${CLIMALAND_CASA_CLM5BGC_RELAXATION_CONFIG:-}
OUTPUT=${CLIMALAND_CASA_CLM5BGC_RELAXATION_OUTPUT:-}
RUNNER=${CLIMALAND_CASA_CLM5BGC_NATIVE_YEAR_RUNNER:-}

[ -n "$CONFIG" ] || { echo "CLIMALAND_CASA_CLM5BGC_RELAXATION_CONFIG is required" >&2; exit 2; }
[ -n "$OUTPUT" ] || { echo "CLIMALAND_CASA_CLM5BGC_RELAXATION_OUTPUT is required" >&2; exit 2; }
[ -n "$RUNNER" ] || { echo "CLIMALAND_CASA_CLM5BGC_NATIVE_YEAR_RUNNER is required" >&2; exit 2; }
[ -x "$RUNNER" ] || { echo "native year runner is not executable: $RUNNER" >&2; exit 2; }

"$CLM5BGC_PYTHON" "$HERE/workflow.py" run "$CONFIG" "$OUTPUT" --runner "$RUNNER"
"$CLM5BGC_PYTHON" "$HERE/workflow.py" validate "$CONFIG" "$OUTPUT"
