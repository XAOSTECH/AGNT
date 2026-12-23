#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
MODE="${AGNT_MODE:-host}"

if [[ "$MODE" == "container" ]]; then
    exec "$SCRIPT_DIR/run_inference_container.sh" llama "$@"
fi

LLAMA_SERVER="${AGNT_LLAMA_SERVER:-$AGNT_DIR/llama.cpp/build/bin/llama-server}"
if [[ ! -x "$LLAMA_SERVER" ]]; then
    echo "llama-server is not available at $LLAMA_SERVER." >&2
    echo "Run ./install.sh --runtime llama --mode host --clone-llama --build-llama." >&2
    exit 1
fi

MODEL="${AGNT_MODEL:-}"
MODELS_DIR="${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
if [[ -z "$MODEL" ]]; then
    mapfile -d '' model_files < <(find "$MODELS_DIR" -maxdepth 1 -type f -name '*.gguf' -print0 2>/dev/null | sort -z)
    if [[ ${#model_files[@]} -gt 0 ]]; then
        MODEL="$(basename -- "${model_files[0]}")"
    fi
fi
if [[ -z "$MODEL" ]]; then
    echo "No GGUF model was found in $MODELS_DIR." >&2
    exit 2
fi
if [[ "$MODEL" == /* ]]; then
    MODEL_PATH="$(realpath -e -- "$MODEL" 2>/dev/null || true)"
else
    MODEL_PATH="$(realpath -e -- "$MODELS_DIR/$MODEL" 2>/dev/null || true)"
fi
if [[ -z "$MODEL_PATH" || ! -f "$MODEL_PATH" ]]; then
    echo "GGUF model was not found: $MODEL" >&2
    exit 2
fi

exec "$LLAMA_SERVER" \
    -m "$MODEL_PATH" \
    --host "${AGNT_HOST:-127.0.0.1}" \
    --port "${AGNT_PORT:-9931}" \
    --ctx-size "${AGNT_CTX_SIZE:-32768}" \
    --parallel "${AGNT_PARALLEL:-1}" \
    --n-gpu-layers "${AGNT_N_GPU_LAYERS:-99}" \
    --flash-attn "${AGNT_FLASH_ATTN:-on}" \
    --cache-prompt \
    --cache-reuse "${AGNT_CACHE_REUSE:-256}" \
    --cont-batching \
    --jinja \
    "$@"
