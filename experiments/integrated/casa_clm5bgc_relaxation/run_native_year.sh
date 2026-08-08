#!/bin/bash
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
JULIA=${JULIA:-julia}

exec "$JULIA" --project="$ROOT/.buildkite" --startup-file=no \
    "$HERE/native_year_runner.jl" "$@"
