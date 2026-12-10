#!/usr/bin/env bash
AGNT_DIR="$(dirname "$(realpath "$0")")"
BIN_DIR="$AGNT_DIR/llama.cpp/build/bin"

export LD_LIBRARY_PATH="$BIN_DIR:${LD_LIBRARY_PATH:-}"

exec "$BIN_DIR/llama-server" \
    --model $AGNT_DIR/models/Ministral-8B-Instruct-2410-Q5_K_M.gguf \
    --ctx-size 32768 \
    --parallel 1 \
    --batch-size 1024 \
    --ubatch-size 512 \
    --cache-type-k q8_0 \
    --cache-type-v q8_0 \
    --flash-attn on \
    --cors-origins localhost \
    --host 0.0.0.0 \
    --port 9931
