#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat <<EOF
Usage: run_runtime.sh [llama|ollama|openai] [options]

Start a local inference runtime host process.

Environment:
  AGNT_RUNTIME  llama, ollama or openai

For llama.cpp and Ollama, this script execs the matching host runner.
The host runner reuses the dev-tools category image.
For an openai runtime, AGNT_API_URL is used and no process is started.
EOF
}

RUNTIME="${AGNT_RUNTIME:-llama}"
POSITIONAL=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        llama | llama.cpp)
            RUNTIME="llama"
            shift
            ;;
        ollama)
            RUNTIME="ollama"
            shift
            ;;
        openai | openai-compatible)
            RUNTIME="openai"
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

case "$RUNTIME" in
    llama | llama.cpp)
        exec "$SCRIPT_DIR/run.sh" "${POSITIONAL[@]}"
        ;;
    ollama)
        exec "$SCRIPT_DIR/run_ollama.sh" "${POSITIONAL[@]}"
        ;;
    openai | openai-compatible)
        API_URL="${AGNT_API_URL:-${LLAMA_API_URL:-}}"
        if [[ -z "$API_URL" ]]; then
            echo "AGNT_API_URL or LLAMA_API_URL must identify an existing OpenAI-compatible endpoint." >&2
            exit 2
        fi
        echo "OpenAI-compatible runtime endpoint: $API_URL"
        echo "No host process is started for openai-compatible runtime."
        exit 0
        ;;
    *)
        echo "Unknown AGNT_RUNTIME: $RUNTIME" >&2
        echo "Expected llama, ollama or openai." >&2
        exit 2
        ;;
esac
