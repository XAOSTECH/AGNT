#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"

if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
fi
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
REPO_CONFIG="$AGNT_DIR/config.env"
if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi

usage() {
    cat <<EOF
Usage: mcp-setup.sh [--check] [--print-env]

Recognise an existing host AGNT checkout and its local inference runtimes.

Environment:
  AGNT_DIR         Host checkout directory (default: script directory)
  AGNT_LLAMA_SERVER  llama.cpp server executable
  AGNT_OLLAMA_BIN  Ollama executable
  AGNT_RUNTIME     llama, ollama or openai
  AGNT_API_URL     OpenAI-compatible chat-completions endpoint

This script does not download AGNT, llama.cpp, Ollama or model files.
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

OLLAMA_BIN="${AGNT_OLLAMA_BIN:-}"
if [[ -z "$OLLAMA_BIN" ]] && command -v ollama >/dev/null 2>&1; then
    OLLAMA_BIN="$(command -v ollama)"
fi

MODEL_COUNT=0
if [[ -d "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" ]]; then
    mapfile -d '' MODEL_FILES < <(
        find "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" -maxdepth 1 -type f -name '*.gguf' -print0
    )
    MODEL_COUNT=${#MODEL_FILES[@]}
fi

RUNTIME="${AGNT_RUNTIME:-}"
if [[ -z "$RUNTIME" ]]; then
    if [[ -n "$LLAMA_SERVER" ]]; then
        RUNTIME="llama"
    elif [[ -n "$OLLAMA_BIN" ]]; then
        RUNTIME="ollama"
    elif [[ -n "${AGNT_API_URL:-}" ]]; then
        RUNTIME="openai"
    elif [[ -n "${LLAMA_API_URL:-}" ]]; then
        RUNTIME="llama"
    fi
fi

API_URL="${AGNT_API_URL:-${LLAMA_API_URL:-}}"
case "$RUNTIME" in
    llama)
        [[ -n "$API_URL" ]] || API_URL="${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}"
        ;;
    ollama)
        [[ -n "$API_URL" ]] || API_URL="${AGNT_OLLAMA_API_URL:-http://127.0.0.1:11434/v1/chat/completions}"
        ;;
esac

if [[ -f /.dockerenv || -f /run/.containerenv ]]; then
    API_URL="${API_URL/127.0.0.1/host.containers.internal}"
    API_URL="${API_URL/localhost/host.containers.internal}"
fi

if [[ "$PRINT_ENV" == "1" ]]; then
    shell_export_value() {
        local value="$1"
        value="${value//\\/\\\\}"
        value="${value//\"/\\\"}"
        value="${value//\$/\\\$}"
        value="${value//\`/\\\`}"
        printf '"%s"' "$value"
    }

    shell_export() {
        local name="$1"
        local value="$2"
        printf 'export %s=' "$name"
        shell_export_value "$value"
        printf '\n'
    }

    shell_export AGNT_DIR "$AGNT_DIR"
    shell_export AGNT_MODELS_DIR "${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
    if [[ -n "$RUNTIME" ]]; then
        shell_export AGNT_RUNTIME "$RUNTIME"
    fi
    if [[ -n "$API_URL" ]]; then
        shell_export AGNT_API_URL "$API_URL"
    fi
    if [[ -n "$LLAMA_SERVER" ]]; then
        shell_export AGNT_LLAMA_SERVER "$LLAMA_SERVER"
    fi
    if [[ -n "$OLLAMA_BIN" ]]; then
        shell_export AGNT_OLLAMA_BIN "$OLLAMA_BIN"
    fi
fi

if [[ "$CHECK_ONLY" == "1" || "$PRINT_ENV" == "1" ]]; then
    echo "AGNT_DIR=$AGNT_DIR"
    echo "runtime=${RUNTIME:-not set}"
    echo "API URL=${API_URL:-not set}"
    echo "llama-server=${LLAMA_SERVER:-not found}"
    echo "ollama=${OLLAMA_BIN:-not found}"
    echo "GGUF models=$MODEL_COUNT"
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    [[ -d "$AGNT_DIR" ]] || exit 1
    [[ -n "$RUNTIME" ]] || exit 1
    case "$RUNTIME" in
        llama)
            [[ -n "$API_URL" ]] || exit 1
            if command -v curl >/dev/null 2>&1; then
                HEALTH_URL="${API_URL%/v1/chat/completions}/health"
                if curl -fsS --max-time 3 "$HEALTH_URL" >/dev/null 2>&1; then
                    echo "Endpoint: reachable"
                else
                    echo "Endpoint: not reachable"
                    exit 1
                fi
            fi
            ;;
        ollama)
            [[ -n "$API_URL" ]] || exit 1
            if command -v curl >/dev/null 2>&1; then
                TAGS_URL="${API_URL%/v1/chat/completions}/api/tags"
                if curl -fsS --max-time 3 "$TAGS_URL" >/dev/null 2>&1; then
                    echo "Endpoint: reachable"
                else
                    echo "Endpoint: not reachable"
                    exit 1
                fi
            fi
            ;;
        openai)
            [[ -n "$API_URL" ]] || exit 1
            ;;
        *)
            exit 1
            ;;
    esac
fi
