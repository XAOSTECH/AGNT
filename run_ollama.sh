#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

MODE="${AGNT_MODE:-container}"

if [[ "$MODE" == "container" ]]; then
    exec "$SCRIPT_DIR/run_inference_container.sh" ollama "$@"
fi

echo "Host Ollama runtimes are disabled." >&2
echo "Use ./run_inference_container.sh ollama or ./install.sh --mode container." >&2
exit 2
