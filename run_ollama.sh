#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

echo "run_ollama.sh now starts the containerised Ollama inference runner."
exec "$SCRIPT_DIR/run_inference_container.sh" ollama "$@"
