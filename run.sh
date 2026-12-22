#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

echo "run.sh now starts the containerised llama.cpp inference runner."
exec "$SCRIPT_DIR/run_inference_container.sh" llama "$@"
