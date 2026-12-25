#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
MODE="${AGNT_MODE:-container}"

if [[ "$MODE" == "container" ]]; then
    exec "$SCRIPT_DIR/run_inference_container.sh" llama "$@"
fi

echo "Host llama.cpp runtimes are disabled." >&2
echo "Use ./run_inference_container.sh llama or ./install.sh --mode container." >&2
exit 2
