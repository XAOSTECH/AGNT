#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"

usage() {
    cat <<EOF
Usage: mcp-setup.sh [--check] [--print-env]

Recognise an existing host AGNT checkout and its llama.cpp runtime.

Environment:
  AGNT_DIR  Host checkout directory (default: script directory)

This script does not download AGNT, llama.cpp or model files.
EOF
}

PRINT_ENV=0
CHECK_ONLY=0

for argument in "$@"; do
    case "$argument" in
        --check)
            CHECK_ONLY=1
            ;;
        --print-env)
            PRINT_ENV=1
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "mcp-setup.sh: unknown argument: $argument" >&2
            usage >&2
            exit 2
            ;;
    esac
done

LLAMA_SERVER="${AGNT_LLAMA_SERVER:-}"
if [[ -z "$LLAMA_SERVER" ]]; then
    if [[ -x "$AGNT_DIR/llama.cpp/build/bin/llama-server" ]]; then
        LLAMA_SERVER="$AGNT_DIR/llama.cpp/build/bin/llama-server"
    elif command -v llama-server >/dev/null 2>&1; then
        LLAMA_SERVER="$(command -v llama-server)"
    fi
fi

MODEL_COUNT=0
if [[ -d "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" ]]; then
    mapfile -d '' MODEL_FILES < <(
        find "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" -maxdepth 1 -type f -name '*.gguf' -print0
    )
    MODEL_COUNT=${#MODEL_FILES[@]}
fi

if [[ "$PRINT_ENV" == "1" ]]; then
    printf 'export AGNT_DIR=%q\n' "$AGNT_DIR"
    printf 'export AGNT_MODELS_DIR=%q\n' "${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
    if [[ -n "$LLAMA_SERVER" ]]; then
        printf 'export AGNT_LLAMA_SERVER=%q\n' "$LLAMA_SERVER"
    fi
fi

if [[ "$CHECK_ONLY" == "1" || "$PRINT_ENV" == "1" ]]; then
    echo "AGNT_DIR=$AGNT_DIR"
    echo "llama-server=${LLAMA_SERVER:-not found}"
    echo "GGUF models=$MODEL_COUNT"
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    [[ -d "$AGNT_DIR" ]] || exit 1
    [[ -n "$LLAMA_SERVER" ]] || exit 1
fi
