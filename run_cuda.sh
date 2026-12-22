#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

export CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES:-0}"
export AGNT_N_GPU_LAYERS="${AGNT_N_GPU_LAYERS:-99}"

exec "$SCRIPT_DIR/run.sh" "$@"
