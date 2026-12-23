#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

MODE="${AGNT_MODE:-host}"

if [[ "$MODE" == "container" ]]; then
    exec "$SCRIPT_DIR/run_inference_container.sh" ollama "$@"
fi

if ! command -v ollama >/dev/null 2>&1; then
    echo "Ollama is not installed on the host." >&2
    echo "Run ./install.sh --runtime ollama --mode host --install-ollama." >&2
    exit 1
fi

exec ollama serve
