#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
MODELS_DIR="${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
CACHE_DIR="${AGNT_CACHE_DIR:-$AGNT_DIR/cache}"

usage() {
    cat <<EOF
Usage: run.sh [--router] [--model MODEL.gguf] [llama-server arguments]

Start the llama.cpp host server for AGNT.

Environment:
  AGNT_DIR             Host checkout directory (default: script directory)
  AGNT_LLAMA_SERVER    llama-server executable or absolute path
  AGNT_MODELS_DIR      GGUF model directory (default: AGNT_DIR/models)
  AGNT_MODEL           Model name or path; the first GGUF is used otherwise
  AGNT_CACHE_DIR       Persistent AGNT cache directory
  AGNT_HOST            Server listen address (default: 0.0.0.0)
  AGNT_PORT            Server port (default: 9931)
  AGNT_CTX_SIZE        Context size (default: 32768)
  AGNT_PARALLEL        Server slots (default: 1)
  AGNT_BATCH_SIZE      Logical batch size (default: 1024)
  AGNT_UBATCH_SIZE     Physical batch size (default: 512)
  AGNT_N_GPU_LAYERS    GPU offload depth (default: 99)
  AGNT_CACHE_DISK      Enable disk prompt cache (default: 1)

No Hugging Face token or other API key is required.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

ROUTER_MODE=0
HF_MODEL_REQUEST=0
MODEL_ARG="${AGNT_MODEL:-}"
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --router)
            ROUTER_MODE=1
            shift
            ;;
        --model | -m)
            [[ $# -ge 2 ]] || {
                echo "run.sh: --model requires a model path" >&2
                exit 2
            }
            MODEL_ARG="$2"
            shift 2
            ;;
        -hf | -hfr | --hf-repo | -dr | --docker-repo | --model-url)
            HF_MODEL_REQUEST=1
            EXTRA_ARGS+=("$1")
            shift
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

LLAMA_SERVER="${AGNT_LLAMA_SERVER:-}"
if [[ -z "$LLAMA_SERVER" ]]; then
    if [[ -x "$AGNT_DIR/llama.cpp/build/bin/llama-server" ]]; then
        LLAMA_SERVER="$AGNT_DIR/llama.cpp/build/bin/llama-server"
    elif command -v llama-server >/dev/null 2>&1; then
        LLAMA_SERVER="$(command -v llama-server)"
    else
        echo "llama-server was not found." >&2
        echo "Set AGNT_LLAMA_SERVER or reclone llama.cpp in $AGNT_DIR/llama.cpp." >&2
        exit 127
    fi
fi

if [[ "$LLAMA_SERVER" == */* && ! -x "$LLAMA_SERVER" ]]; then
    echo "llama-server executable is not available: $LLAMA_SERVER" >&2
    exit 127
fi

if [[ "$LLAMA_SERVER" == */* ]]; then
    LLAMA_SERVER="$(realpath -e -- "$LLAMA_SERVER")"
    export LD_LIBRARY_PATH="$(dirname -- "$LLAMA_SERVER"):${LD_LIBRARY_PATH:-}"
fi

mkdir -p -- "$MODELS_DIR" "$CACHE_DIR"

SERVER_ARGS=(
    "--host" "${AGNT_HOST:-0.0.0.0}"
    "--port" "${AGNT_PORT:-9931}"
    "--ctx-size" "${AGNT_CTX_SIZE:-32768}"
    "--parallel" "${AGNT_PARALLEL:-1}"
    "--batch-size" "${AGNT_BATCH_SIZE:-1024}"
    "--ubatch-size" "${AGNT_UBATCH_SIZE:-512}"
    "--n-gpu-layers" "${AGNT_N_GPU_LAYERS:-99}"
    "--cache-type-k" "${AGNT_CACHE_TYPE_K:-q8_0}"
    "--cache-type-v" "${AGNT_CACHE_TYPE_V:-q8_0}"
    "--flash-attn" "${AGNT_FLASH_ATTN:-on}"
    "--cache-prompt"
    "--cache-reuse" "${AGNT_CACHE_REUSE:-256}"
    "--cont-batching"
    "--metrics"
    "--slots"
    "--slot-save-path" "$CACHE_DIR/slots"
    "--cors-origins" "${AGNT_CORS_ORIGINS:-localhost,host.containers.internal}"
)

mkdir -p -- "$CACHE_DIR/slots"

if [[ "${AGNT_CACHE_DISK:-1}" == "1" ]]; then
    mkdir -p -- "$CACHE_DIR/prompt"
    SERVER_ARGS+=(
        "--cache-disk" "$CACHE_DIR/prompt"
        "--cache-disk-max-size" "${AGNT_CACHE_DISK_MAX_MIB:-8192}"
        "--cache-disk-min-tokens" "${AGNT_CACHE_DISK_MIN_TOKENS:-1024}"
    )
fi

if [[ "${AGNT_JINJA:-1}" == "1" ]]; then
    SERVER_ARGS+=("--jinja")
fi

if [[ -n "${AGNT_MCP_SERVERS_CONFIG:-}" ]]; then
    SERVER_ARGS+=("--mcp-servers-config" "$AGNT_MCP_SERVERS_CONFIG")
fi

if [[ "$ROUTER_MODE" == "1" ]]; then
    SERVER_ARGS+=(
        "--models-dir" "$MODELS_DIR"
        "--models-max" "${AGNT_MODELS_MAX:-1}"
    )
    echo "Starting AGNT llama.cpp router on ${AGNT_HOST:-0.0.0.0}:${AGNT_PORT:-9931}"
    echo "Models directory: $MODELS_DIR"
else
    if [[ "$HF_MODEL_REQUEST" == "1" ]]; then
        echo "Starting AGNT llama.cpp server on ${AGNT_HOST:-0.0.0.0}:${AGNT_PORT:-9931}"
        echo "llama.cpp will resolve the requested model source"
    else
        MODEL_PATH=""

        if [[ -n "$MODEL_ARG" ]]; then
            if [[ "$MODEL_ARG" == /* && -f "$MODEL_ARG" ]]; then
                MODEL_PATH="$MODEL_ARG"
            elif [[ -f "$MODEL_ARG" ]]; then
                MODEL_PATH="$(realpath -e -- "$MODEL_ARG")"
            elif [[ -f "$MODELS_DIR/$MODEL_ARG" ]]; then
                MODEL_PATH="$(realpath -e -- "$MODELS_DIR/$MODEL_ARG")"
            fi
        fi

        if [[ -z "$MODEL_PATH" ]]; then
            mapfile -d '' MODEL_FILES < <(find "$MODELS_DIR" -maxdepth 1 -type f -name '*.gguf' -print0 | sort -z)
            if [[ ${#MODEL_FILES[@]} -gt 0 ]]; then
                MODEL_PATH="$(realpath -e -- "${MODEL_FILES[0]}")"
                echo "AGNT_MODEL was not set; using $MODEL_PATH"
            fi
        fi

        if [[ -z "$MODEL_PATH" ]]; then
            echo "No GGUF model was found in $MODELS_DIR." >&2
            echo "Set AGNT_MODEL or place a model in the directory manually." >&2
            exit 2
        fi

        SERVER_ARGS+=("--model" "$MODEL_PATH")
        echo "Starting AGNT llama.cpp server on ${AGNT_HOST:-0.0.0.0}:${AGNT_PORT:-9931}"
        echo "Model: $MODEL_PATH"
    fi
fi

echo "llama-server: $LLAMA_SERVER"

exec "$LLAMA_SERVER" "${SERVER_ARGS[@]}" "${EXTRA_ARGS[@]}"
