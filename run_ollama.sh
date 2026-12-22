#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
CACHE_DIR="${AGNT_CACHE_DIR:-$AGNT_DIR/cache}"

usage() {
    cat <<EOF
Usage: run_ollama.sh [--check] [--model MODEL] [--host HOST:PORT]

Start an Ollama host server as a redundant alternative to llama.cpp.

Environment:
  AGNT_OLLAMA_BIN                 Ollama executable or absolute path
  AGNT_OLLAMA_MODEL               Preferred local Ollama model name
  AGNT_OLLAMA_HOST                Ollama bind address (default: 0.0.0.0:11434)
  AGNT_OLLAMA_API_URL             OpenAI-compatible endpoint for containers
  AGNT_CACHE_DIR                  Persistent AGNT cache directory
  OLLAMA_CONTEXT_LENGTH           Context window (default: 32768)
  OLLAMA_KEEP_ALIVE               Model residency (default: -1)
  OLLAMA_MODELS                   Optional Ollama model storage directory
  OLLAMA_KV_CACHE_POLICY          Conversation cache policy (default: warm)
  OLLAMA_KV_CACHE_DISK_SIZE       On-disk KV cache limit (default: 8GiB)
  OLLAMA_KV_CACHE_DISK_TTL        On-disk KV cache lifetime (default: 24h)

This script does not pull or install models or Ollama. Local mode disables
Ollama cloud features.
EOF
}

CHECK_ONLY=0
OLLAMA_MODEL="${AGNT_OLLAMA_MODEL:-}"
OLLAMA_HOST="${AGNT_OLLAMA_HOST:-0.0.0.0:11434}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --model | -m)
            [[ $# -ge 2 ]] || {
                echo "run_ollama.sh: --model requires a model name" >&2
                exit 2
            }
            OLLAMA_MODEL="$2"
            shift 2
            ;;
        --host)
            [[ $# -ge 2 ]] || {
                echo "run_ollama.sh: --host requires HOST:PORT" >&2
                exit 2
            }
            OLLAMA_HOST="$2"
            shift 2
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "run_ollama.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

OLLAMA_BIN="${AGNT_OLLAMA_BIN:-}"
if [[ -z "$OLLAMA_BIN" ]] && command -v ollama >/dev/null 2>&1; then
    OLLAMA_BIN="$(command -v ollama)"
fi

if [[ -z "$OLLAMA_BIN" ]]; then
    echo "Ollama was not found." >&2
    echo "Install or configure the host Ollama binary, then set AGNT_OLLAMA_BIN." >&2
    exit 127
fi

if [[ "$OLLAMA_BIN" == */* ]]; then
    if [[ ! -x "$OLLAMA_BIN" ]]; then
        echo "Ollama executable is not available: $OLLAMA_BIN" >&2
        exit 127
    fi
    OLLAMA_BIN="$(realpath -e -- "$OLLAMA_BIN")"
fi

mkdir -p -- "$CACHE_DIR/ollama-kv"

export OLLAMA_HOST="$OLLAMA_HOST"
export OLLAMA_CONTEXT_LENGTH="${OLLAMA_CONTEXT_LENGTH:-32768}"
export OLLAMA_KEEP_ALIVE="${OLLAMA_KEEP_ALIVE:--1}"
export OLLAMA_NO_CLOUD="${OLLAMA_NO_CLOUD:-1}"
export OLLAMA_KV_CACHE_POLICY="${OLLAMA_KV_CACHE_POLICY:-warm}"
export OLLAMA_KV_CACHE_DIR="$CACHE_DIR/ollama-kv"
export OLLAMA_KV_CACHE_DISK_SIZE="${OLLAMA_KV_CACHE_DISK_SIZE:-8GiB}"
export OLLAMA_KV_CACHE_DISK_TTL="${OLLAMA_KV_CACHE_DISK_TTL:-24h}"

API_URL="${AGNT_OLLAMA_API_URL:-http://127.0.0.1:11434/v1/chat/completions}"

echo "Ollama executable: $OLLAMA_BIN"
echo "Ollama bind address: $OLLAMA_HOST"
echo "Ollama API URL: $API_URL"
if [[ -n "$OLLAMA_MODEL" ]]; then
    echo "Preferred Ollama model: $OLLAMA_MODEL"
else
    echo "Preferred Ollama model: not set"
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    exit 0
fi

exec "$OLLAMA_BIN" serve
