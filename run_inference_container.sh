#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
MODELS_DIR="${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
CACHE_DIR="${AGNT_CACHE_DIR:-$AGNT_DIR/cache}"
SESSIONS_DIR="${AGNT_SESSIONS_DIR:-$AGNT_DIR/sessions}"

usage() {
    cat <<EOF
Usage: run_inference_container.sh [llama|ollama] [options]

Run a dedicated inference server container on the host.

Options:
  --runtime llama|ollama
  --model NAME
  --container-runtime podman|docker
  --image IMAGE
  --pull-image
  --recreate
  --stop
  --logs
  --check
  --smoke
  --dry-run
  -h, --help

Environment:
  AGNT_RUNTIME             llama or ollama
  AGNT_LLAMA_IMAGE         llama.cpp CUDA server image
  AGNT_OLLAMA_IMAGE        Ollama server image
  AGNT_MODELS_DIR          Host GGUF directory
  AGNT_OLLAMA_MODELS_DIR   Host Ollama model directory
  AGNT_CACHE_DIR           Host persistent cache directory
  AGNT_CONTAINER_RUNTIME   podman or docker
  AGNT_MODEL               GGUF filename or Ollama model name
  AGNT_PORT                llama.cpp host port (default: 9931)
  AGNT_OLLAMA_PORT         Ollama host port (default: 11434)

The script does not download or pull models. The container image is pulled
only when --pull-image is explicitly supplied.
EOF
}

RUNTIME="${AGNT_RUNTIME:-llama}"
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
MODEL="${AGNT_MODEL:-${AGNT_OLLAMA_MODEL:-}}"
PULL_IMAGE=0
RECREATE=0
STOP_ONLY=0
LOGS_ONLY=0
CHECK_ONLY=0
SMOKE=0
DRY_RUN=0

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
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --runtime requires llama or ollama" >&2
                exit 2
            }
            RUNTIME="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --model requires a model name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --image)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --image requires an image name" >&2
                exit 2
            }
            IMAGE_OVERRIDE="$2"
            shift 2
            ;;
        --pull-image)
            PULL_IMAGE=1
            shift
            ;;
        --recreate)
            RECREATE=1
            shift
            ;;
        --stop)
            STOP_ONLY=1
            shift
            ;;
        --logs)
            LOGS_ONLY=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --smoke)
            SMOKE=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "run_inference_container.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$RUNTIME" in
    llama | llama.cpp)
        RUNTIME="llama"
        CONTAINER_NAME="${AGNT_LLAMA_CONTAINER_NAME:-agnt-llama}"
        HOST_PORT="${AGNT_PORT:-9931}"
        IMAGE="${IMAGE_OVERRIDE:-${AGNT_LLAMA_IMAGE:-ghcr.io/ggml-org/llama.cpp:server-cuda}}"
        HEALTH_URL="http://127.0.0.1:$HOST_PORT/health"
        ;;
    ollama)
        CONTAINER_NAME="${AGNT_OLLAMA_CONTAINER_NAME:-agnt-ollama}"
        HOST_PORT="${AGNT_OLLAMA_PORT:-11434}"
        IMAGE="${IMAGE_OVERRIDE:-${AGNT_OLLAMA_IMAGE:-docker.io/ollama/ollama:latest}}"
        HEALTH_URL="http://127.0.0.1:$HOST_PORT/api/tags"
        ;;
    *)
        echo "Unknown runtime: $RUNTIME" >&2
        exit 2
        ;;
esac

if [[ -z "$CONTAINER_RUNTIME" ]]; then
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_RUNTIME="podman"
    elif command -v docker >/dev/null 2>&1; then
        CONTAINER_RUNTIME="docker"
    elif [[ "$DRY_RUN" == "1" ]]; then
        CONTAINER_RUNTIME="podman"
    else
        echo "Neither Podman nor Docker was found." >&2
        exit 1
    fi
elif ! command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1 && [[ "$DRY_RUN" != "1" ]]; then
    echo "Container runtime was not found: $CONTAINER_RUNTIME" >&2
    exit 1
fi

container_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman container exists "$CONTAINER_NAME" >/dev/null 2>&1
    else
        docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1
    fi
}

container_running() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        [[ "$(podman inspect --format '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null)" == "running" ]]
    else
        [[ "$(docker inspect --format '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null)" == "running" ]]
    fi
}

image_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman image exists "$IMAGE" >/dev/null 2>&1
    else
        docker image inspect "$IMAGE" >/dev/null 2>&1
    fi
}

gpu_is_available() {
    command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1
}

podman_gpu_args() {
    if ! gpu_is_available; then
        echo "NVIDIA GPU access was not detected by nvidia-smi on the host." >&2
        return 1
    fi

    if command -v nvidia-ctk >/dev/null 2>&1 && nvidia-ctk cdi list >/dev/null 2>&1; then
        local cdi_output
        cdi_output="$(nvidia-ctk cdi list 2>/dev/null || true)"
        if [[ "$cdi_output" == *"nvidia.com/gpu"* ]]; then
            printf '%s\n' 'nvidia.com/gpu=all'
            return 0
        fi
    fi

    echo "Podman GPU support is not ready: generate a NVIDIA CDI specification first." >&2
    echo "Verify: nvidia-ctk cdi list" >&2
    return 1
}

docker_gpu_args() {
    if ! gpu_is_available; then
        echo "NVIDIA GPU access was not detected by nvidia-smi on the host." >&2
        return 1
    fi

    if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia; then
        printf '%s\n' '--gpus=all'
        return 0
    fi

    echo "Docker GPU support is not ready: NVIDIA Container Runtime was not detected." >&2
    echo "Verify: docker info --format '{{json .Runtimes}}'" >&2
    return 1
}

wait_for_health() {
    local attempt
    for attempt in $(seq 1 30); do
        if curl -fsS --max-time 2 "$HEALTH_URL" >/dev/null 2>&1; then
            echo "Inference endpoint is ready: $HEALTH_URL"
            return 0
        fi
        sleep 1
    done
    echo "Inference endpoint did not become ready: $HEALTH_URL" >&2
    return 1
}

echo "Runtime: $RUNTIME"
echo "Image: $IMAGE"
echo "Container: $CONTAINER_NAME"
echo "Container runtime: $CONTAINER_RUNTIME"
echo "Host port: $HOST_PORT"

if [[ "$STOP_ONLY" == "1" ]]; then
    if container_exists; then
        if container_running; then
            "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
        fi
        "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
        echo "Stopped and removed $CONTAINER_NAME"
    else
        echo "Container does not exist: $CONTAINER_NAME"
    fi
    exit 0
fi

if [[ "$LOGS_ONLY" == "1" ]]; then
    if container_exists; then
        "$CONTAINER_RUNTIME" logs --tail 200 "$CONTAINER_NAME"
    else
        echo "Container does not exist: $CONTAINER_NAME" >&2
        exit 1
    fi
    exit 0
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    if image_exists; then
        echo "Image: locally available"
    else
        echo "Image: not found locally"
    fi
    if container_exists; then
        if container_running; then
            echo "Container: running"
        else
            echo "Container: exists but is not running"
        fi
    else
        echo "Container: not created"
    fi
    if curl -fsS --max-time 3 "$HEALTH_URL" >/dev/null 2>&1; then
        echo "Endpoint: ready"
    else
        echo "Endpoint: not ready"
    fi
    exit 0
fi

if [[ "$PULL_IMAGE" == "1" ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ $CONTAINER_RUNTIME pull $IMAGE"
    else
        "$CONTAINER_RUNTIME" pull "$IMAGE"
    fi
fi

if [[ "$RECREATE" == "1" && ! "$DRY_RUN" == "1" ]] && container_exists; then
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ image check: $IMAGE"
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "+ bind: $MODELS_DIR:/models:ro"
        echo "+ bind: $CACHE_DIR/llama:/cache:rw"
        echo "+ publish: 127.0.0.1:$HOST_PORT:9931"
    else
        echo "+ bind: ${AGNT_OLLAMA_MODELS_DIR:-$AGNT_DIR/models/ollama}:/root/.ollama:rw"
        echo "+ publish: 127.0.0.1:$HOST_PORT:11434"
    fi
    exit 0
fi

if ! image_exists; then
    echo "Image is not locally available: $IMAGE" >&2
    echo "Run with --pull-image explicitly." >&2
    exit 1
fi

mkdir -p -- "$CACHE_DIR/llama/slots" "$CACHE_DIR/llama/prompt" "$SESSIONS_DIR"

gpu_args=()
if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
    gpu_arg="$(podman_gpu_args)"
    gpu_args+=(--device="$gpu_arg")
elif [[ "$CONTAINER_RUNTIME" == "docker" ]]; then
    gpu_arg="$(docker_gpu_args)"
    gpu_args+=("$gpu_arg")
fi

if container_exists; then
    if container_running; then
        echo "Inference container is already running: $CONTAINER_NAME"
        wait_for_health
        exit 0
    fi
    echo "Starting existing inference container: $CONTAINER_NAME"
    "$CONTAINER_RUNTIME" start "$CONTAINER_NAME"
    wait_for_health
    exit 0
fi

if [[ "$RUNTIME" == "llama" ]]; then
    mkdir -p -- "$MODELS_DIR"
    if [[ -z "$MODEL" ]]; then
        mapfile -d '' model_files < <(find "$MODELS_DIR" -maxdepth 1 -type f -name '*.gguf' -print0 | sort -z)
        if [[ ${#model_files[@]} -gt 0 ]]; then
            MODEL="$(basename -- "${model_files[0]}")"
            echo "AGNT_MODEL was not set; using $MODEL"
        fi
    fi
    if [[ -z "$MODEL" ]]; then
        echo "No GGUF model was found in $MODELS_DIR." >&2
        echo "Set AGNT_MODEL or place a manually downloaded GGUF file in the directory." >&2
        exit 2
    fi
    if [[ "$MODEL" == /* ]]; then
        MODEL_NAME="$(basename -- "$MODEL")"
        MODEL_DIR="$(dirname -- "$(realpath -e -- "$MODEL")")"
    elif [[ -f "$MODEL" ]]; then
        MODEL_NAME="$(basename -- "$MODEL")"
        MODEL_DIR="$(dirname -- "$(realpath -e -- "$MODEL")")"
    elif [[ -f "$MODELS_DIR/$MODEL" ]]; then
        MODEL_NAME="$(basename -- "$MODEL")"
        MODEL_DIR="$MODELS_DIR"
    else
        MODEL_NAME="$MODEL"
        MODEL_DIR="$MODELS_DIR"
    fi
    if [[ ! -f "$MODEL_DIR/$MODEL_NAME" ]]; then
        echo "GGUF model was not found: $MODEL_DIR/$MODEL_NAME" >&2
        exit 2
    fi

    bind_args=()
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args+=(
            -v "$MODEL_DIR:/models:ro,Z"
            -v "$CACHE_DIR/llama:/cache:rw,Z"
        )
        engine_args=(
            --pull=never
            --replace
            --security-opt=no-new-privileges
        )
    else
        bind_args+=(
            -v "$MODEL_DIR:/models:ro"
            -v "$CACHE_DIR/llama:/cache:rw"
        )
        engine_args=(
            --pull=never
            --security-opt=no-new-privileges
        )
    fi

    echo "Starting llama.cpp inference container"
    "$CONTAINER_RUNTIME" run -d \
        --name "$CONTAINER_NAME" \
        --init \
        --restart=unless-stopped \
        "${engine_args[@]}" \
        "${gpu_args[@]}" \
        "${bind_args[@]}" \
        -p "127.0.0.1:$HOST_PORT:9931" \
        "$IMAGE" \
        -m "/models/$MODEL_NAME" \
        --host 0.0.0.0 \
        --port 9931 \
        --ctx-size "${AGNT_CTX_SIZE:-32768}" \
        --parallel "${AGNT_PARALLEL:-1}" \
        --batch-size "${AGNT_BATCH_SIZE:-1024}" \
        --ubatch-size "${AGNT_UBATCH_SIZE:-512}" \
        --n-gpu-layers "${AGNT_N_GPU_LAYERS:-99}" \
        --cache-type-k "${AGNT_CACHE_TYPE_K:-q8_0}" \
        --cache-type-v "${AGNT_CACHE_TYPE_V:-q8_0}" \
        --flash-attn "${AGNT_FLASH_ATTN:-on}" \
        --cache-prompt \
        --cache-reuse "${AGNT_CACHE_REUSE:-256}" \
        --cont-batching \
        --metrics \
        --slots \
        --slot-save-path /cache/slots \
        --cache-disk /cache/prompt \
        --cache-disk-max-size "${AGNT_CACHE_DISK_MAX_MIB:-8192}" \
        --cache-disk-min-tokens "${AGNT_CACHE_DISK_MIN_TOKENS:-1024}" \
        --cors-origins "localhost,host.containers.internal" \
        --jinja
else
    OLLAMA_MODELS_DIR="${AGNT_OLLAMA_MODELS_DIR:-$AGNT_DIR/models/ollama}"
    mkdir -p -- "$OLLAMA_MODELS_DIR" "$CACHE_DIR/ollama"

    bind_args=()
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args+=(
            -v "$OLLAMA_MODELS_DIR:/root/.ollama:rw,Z"
            -v "$CACHE_DIR/ollama:/cache:rw,Z"
        )
        engine_args=(--pull=never --replace --security-opt=no-new-privileges)
    else
        bind_args+=(
            -v "$OLLAMA_MODELS_DIR:/root/.ollama:rw"
            -v "$CACHE_DIR/ollama:/cache:rw"
        )
        engine_args=(--pull=never --security-opt=no-new-privileges)
    fi

    echo "Starting Ollama inference container"
    "$CONTAINER_RUNTIME" run -d \
        --name "$CONTAINER_NAME" \
        --init \
        --restart=unless-stopped \
        "${engine_args[@]}" \
        "${gpu_args[@]}" \
        "${bind_args[@]}" \
        -p "127.0.0.1:$HOST_PORT:11434" \
        --env OLLAMA_HOST=0.0.0.0:11434 \
        --env OLLAMA_CONTEXT_LENGTH="${OLLAMA_CONTEXT_LENGTH:-32768}" \
        --env OLLAMA_KEEP_ALIVE="${OLLAMA_KEEP_ALIVE:--1}" \
        --env OLLAMA_NO_CLOUD="${OLLAMA_NO_CLOUD:-1}" \
        --env OLLAMA_KV_CACHE_POLICY="${OLLAMA_KV_CACHE_POLICY:-warm}" \
        --env OLLAMA_KV_CACHE_DIR=/cache \
        --env OLLAMA_KV_CACHE_DISK_SIZE="${OLLAMA_KV_CACHE_DISK_SIZE:-8GiB}" \
        --env OLLAMA_KV_CACHE_DISK_TTL="${OLLAMA_KV_CACHE_DISK_TTL:-24h}" \
        "$IMAGE"
fi

wait_for_health
