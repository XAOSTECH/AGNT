#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"

CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_NAME="${AGNT_VLLM_CONTAINER_NAME:-agnt-vllm}"
CONTAINER_IMAGE="${AGNT_VLLM_IMAGE:-}"
CONTAINER_NETWORK="${AGNT_NETWORK:-agnt}"
HOST_PORT="${AGNT_VLLM_PORT:-8000}"
MODEL="${AGNT_VLLM_MODEL:-}"
MODEL_PATH="${AGNT_VLLM_MODEL_PATH:-}"
TOOL_CALL_PARSER="${AGNT_VLLM_TOOL_PARSER:-}"
CHAT_TEMPLATE="${AGNT_VLLM_CHAT_TEMPLATE:-}"
CHAT_TEMPLATE_PATH="${AGNT_VLLM_CHAT_TEMPLATE_PATH:-}"
TENSOR_PARALLEL_SIZE="${AGNT_VLLM_TENSOR_PARALLEL_SIZE:-1}"
GPU="${AGNT_VLLM_GPU:-${AGNT_GPU:-auto}}"
MODEL_CACHE="${AGNT_VLLM_MODEL_CACHE:-$AGNT_DIR/cache/models/huggingface}"
VLLM_CACHE="${AGNT_VLLM_CACHE_DIR:-$AGNT_DIR/cache/vllm}"

PULL_IMAGE=0
RECREATE=0
CHECK_ONLY=0
STOP_ONLY=0
DRY_RUN=0

usage() {
    cat <<EOF
Usage: run_vllm_container.sh [options]

Start an optional vLLM OpenAI-compatible serving container.
AGNT remains responsible for the agent loop, MCP tools, sessions and approvals.

Options:
  --container-runtime podman|docker
  --name NAME
  --image IMAGE
  --network NAME
  --port PORT
  --model MODEL_ID
  --model-path LOCAL_MODEL_DIRECTORY
  --tool-call-parser PARSER
  --chat-template TEMPLATE
  --chat-template-path LOCAL_TEMPLATE_FILE
  --tensor-parallel-size COUNT
  --gpu none|nvidia|amd|auto
  --model-cache PATH
  --vllm-cache PATH
  --pull-image
  --recreate
  --check
  --stop
  --dry-run
  -h, --help

Environment:
  AGNT_CONTAINER_RUNTIME
  AGNT_VLLM_CONTAINER_NAME
  AGNT_VLLM_IMAGE
  AGNT_NETWORK
  AGNT_VLLM_PORT
  AGNT_VLLM_MODEL
  AGNT_VLLM_MODEL_PATH
  AGNT_VLLM_TOOL_PARSER
  AGNT_VLLM_CHAT_TEMPLATE
  AGNT_VLLM_CHAT_TEMPLATE_PATH
  AGNT_VLLM_TENSOR_PARALLEL_SIZE
  AGNT_VLLM_GPU
  AGNT_VLLM_MODEL_CACHE
  AGNT_VLLM_CACHE_DIR

The script does not install vLLM on the host, install packages or add credentials.
Public Hugging Face model IDs and local model directories are supported.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --name)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --name requires a name" >&2
                exit 2
            }
            CONTAINER_NAME="$2"
            shift 2
            ;;
        --image)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --image requires an image name" >&2
                exit 2
            }
            CONTAINER_IMAGE="$2"
            shift 2
            ;;
        --network)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --network requires a name" >&2
                exit 2
            }
            CONTAINER_NETWORK="$2"
            shift 2
            ;;
        --port)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --port requires a number" >&2
                exit 2
            }
            HOST_PORT="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --model requires a model ID" >&2
                exit 2
            }
            MODEL="$2"
            MODEL_PATH=""
            shift 2
            ;;
        --model-path)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --model-path requires a directory" >&2
                exit 2
            }
            MODEL_PATH="$2"
            MODEL=""
            shift 2
            ;;
        --tool-call-parser)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --tool-call-parser requires a parser name" >&2
                exit 2
            }
            TOOL_CALL_PARSER="$2"
            shift 2
            ;;
        --chat-template)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --chat-template requires a template value" >&2
                exit 2
            }
            CHAT_TEMPLATE="$2"
            CHAT_TEMPLATE_PATH=""
            shift 2
            ;;
        --chat-template-path)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --chat-template-path requires a file" >&2
                exit 2
            }
            CHAT_TEMPLATE_PATH="$2"
            CHAT_TEMPLATE=""
            shift 2
            ;;
        --tensor-parallel-size)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --tensor-parallel-size requires a number" >&2
                exit 2
            }
            TENSOR_PARALLEL_SIZE="$2"
            shift 2
            ;;
        --gpu)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --gpu requires none, nvidia, amd or auto" >&2
                exit 2
            }
            GPU="$2"
            shift 2
            ;;
        --model-cache)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --model-cache requires a path" >&2
                exit 2
            }
            MODEL_CACHE="$2"
            shift 2
            ;;
        --vllm-cache)
            [[ $# -ge 2 ]] || {
                echo "run_vllm_container.sh: --vllm-cache requires a path" >&2
                exit 2
            }
            VLLM_CACHE="$2"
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
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --stop)
            STOP_ONLY=1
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
            echo "run_vllm_container.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -z "$CONTAINER_RUNTIME" ]]; then
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_RUNTIME="podman"
    elif command -v docker >/dev/null 2>&1; then
        CONTAINER_RUNTIME="docker"
    else
        echo "run_vllm_container.sh: Podman or Docker is required." >&2
        exit 1
    fi
fi

case "$CONTAINER_RUNTIME" in
    podman | docker)
        ;;
    *)
        echo "run_vllm_container.sh: unsupported container runtime: $CONTAINER_RUNTIME" >&2
        exit 2
        ;;
esac

if [[ ! "$HOST_PORT" =~ ^[0-9]+$ ]] || ((HOST_PORT < 1 || HOST_PORT > 65535)); then
    echo "run_vllm_container.sh: --port must be between 1 and 65535." >&2
    exit 2
fi
if [[ ! "$TENSOR_PARALLEL_SIZE" =~ ^[0-9]+$ ]] || ((TENSOR_PARALLEL_SIZE < 1)); then
    echo "run_vllm_container.sh: --tensor-parallel-size must be a positive integer." >&2
    exit 2
fi

case "$GPU" in
    nvidia | amd | none)
        ;;
    auto)
        if [[ -c /dev/nvidiactl || -e /dev/nvidia0 ]] || command -v nvidia-smi >/dev/null 2>&1; then
            GPU="nvidia"
        elif [[ -e /dev/kfd && -d /dev/dri ]]; then
            GPU="amd"
        else
            GPU="none"
        fi
        ;;
    *)
        echo "run_vllm_container.sh: --gpu requires none, nvidia, amd or auto." >&2
        exit 2
        ;;
esac

if [[ -z "$CONTAINER_IMAGE" ]]; then
    case "$GPU" in
        nvidia)
            CONTAINER_IMAGE="vllm/vllm-openai:latest"
            ;;
        amd)
            CONTAINER_IMAGE="vllm/vllm-openai-rocm:latest"
            ;;
        none)
            CONTAINER_IMAGE="vllm/vllm-openai-cpu:latest"
            ;;
    esac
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
        [[ "$(podman inspect --format '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null)" == "true" ]]
    else
        [[ "$(docker inspect --format '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null)" == "true" ]]
    fi
}

container_is_on_network() {
    local networks
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        networks="$(podman inspect --format '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{"\n"}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    else
        networks="$(docker inspect --format '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{"\n"}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    fi
    grep -Fxq "$CONTAINER_NETWORK" <<<"$networks"
}

ensure_container_network() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman network exists "$CONTAINER_NETWORK" >/dev/null 2>&1 \
            || podman network create "$CONTAINER_NETWORK" >/dev/null
    else
        docker network inspect "$CONTAINER_NETWORK" >/dev/null 2>&1 \
            || docker network create "$CONTAINER_NETWORK" >/dev/null
    fi
}

if [[ "$STOP_ONLY" == "1" ]]; then
    if container_exists; then
        if container_running; then
            "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME" >/dev/null
        fi
        "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME" >/dev/null
        echo "Stopped and removed vLLM container: $CONTAINER_NAME"
    else
        echo "vLLM container is not present: $CONTAINER_NAME"
    fi
    exit 0
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    if ! container_exists; then
        echo "vLLM container is not created: $CONTAINER_NAME" >&2
        exit 1
    fi
    if ! container_running; then
        echo "vLLM container is not running: $CONTAINER_NAME" >&2
        exit 1
    fi
    if curl -fsS --max-time 10 "http://127.0.0.1:$HOST_PORT/health" >/dev/null 2>&1; then
        echo "vLLM container ready: $CONTAINER_NAME"
        echo "Chat endpoint: http://127.0.0.1:$HOST_PORT/v1/chat/completions"
        exit 0
    fi
    echo "vLLM container health check failed: $CONTAINER_NAME" >&2
    exit 1
fi

MODEL_ARG=""
if [[ -n "$MODEL_PATH" ]]; then
    [[ -d "$MODEL_PATH" ]] || {
        echo "run_vllm_container.sh: model path not found: $MODEL_PATH" >&2
        exit 1
    }
    MODEL_PATH="$(cd -- "$MODEL_PATH" && pwd -P)"
    MODEL_ARG="/model"
elif [[ -n "$MODEL" ]]; then
    MODEL_ARG="$MODEL"
else
    echo "run_vllm_container.sh: --model or --model-path is required." >&2
    exit 2
fi

CHAT_TEMPLATE_ARG=""
if [[ -n "$CHAT_TEMPLATE_PATH" ]]; then
    [[ -f "$CHAT_TEMPLATE_PATH" ]] || {
        echo "run_vllm_container.sh: chat template not found: $CHAT_TEMPLATE_PATH" >&2
        exit 1
    }
    CHAT_TEMPLATE_PATH="$(cd -- "$(dirname -- "$CHAT_TEMPLATE_PATH")" && pwd -P)/$(basename -- "$CHAT_TEMPLATE_PATH")"
    CHAT_TEMPLATE_ARG="/chat-template.jinja"
elif [[ -n "$CHAT_TEMPLATE" ]]; then
    CHAT_TEMPLATE_ARG="$CHAT_TEMPLATE"
fi

bind_args=(
    -v "$MODEL_CACHE:/root/.cache/huggingface"
    -v "$VLLM_CACHE:/root/.cache/vllm"
)
if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
    bind_args=(
        -v "$MODEL_CACHE:/root/.cache/huggingface:rw,Z"
        -v "$VLLM_CACHE:/root/.cache/vllm:rw,Z"
    )
fi
if [[ -n "$MODEL_PATH" ]]; then
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args+=(-v "$MODEL_PATH:/model:ro,Z")
    else
        bind_args+=(-v "$MODEL_PATH:/model:ro")
    fi
fi
if [[ -n "$CHAT_TEMPLATE_PATH" ]]; then
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args+=(-v "$CHAT_TEMPLATE_PATH:/chat-template.jinja:ro,Z")
    else
        bind_args+=(-v "$CHAT_TEMPLATE_PATH:/chat-template.jinja:ro")
    fi
fi

gpu_args=()
case "$GPU" in
    nvidia)
        if [[ "$CONTAINER_RUNTIME" == "docker" ]]; then
            gpu_args+=(--gpus all)
        else
            gpu_args+=(--device nvidia.com/gpu=all)
        fi
        ;;
    amd)
        gpu_args+=(
            --group-add=video
            --cap-add=SYS_PTRACE
            --security-opt seccomp=unconfined
            --device /dev/kfd
            --device /dev/dri
        )
        ;;
    none)
        ;;
esac

server_args=(
    --model "$MODEL_ARG"
    --host 0.0.0.0
    --port 8000
    --tensor-parallel-size "$TENSOR_PARALLEL_SIZE"
)
if [[ -n "$TOOL_CALL_PARSER" ]]; then
    server_args+=(
        --enable-auto-tool-choice
        --tool-call-parser "$TOOL_CALL_PARSER"
    )
fi
if [[ -n "$CHAT_TEMPLATE_ARG" ]]; then
    server_args+=(--chat-template "$CHAT_TEMPLATE_ARG")
fi

echo "Container runtime: $CONTAINER_RUNTIME"
echo "vLLM container: $CONTAINER_NAME"
echo "vLLM image: $CONTAINER_IMAGE"
echo "GPU profile: $GPU"
echo "Network: $CONTAINER_NETWORK"
echo "Model: $MODEL_ARG"
echo "Chat endpoint: http://127.0.0.1:$HOST_PORT/v1/chat/completions"
echo "Container endpoint: http://$CONTAINER_NAME:8000/v1/chat/completions"

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ ensure container network: $CONTAINER_NETWORK"
    if [[ "$PULL_IMAGE" == "1" ]]; then
        echo "+ $CONTAINER_RUNTIME pull $CONTAINER_IMAGE"
    fi
    if [[ "$RECREATE" == "1" ]] && container_exists; then
        echo "+ stop and remove: $CONTAINER_NAME"
    fi
    printf '+ %q %q' "$CONTAINER_RUNTIME" "run"
    printf ' %q' "-d" "--name" "$CONTAINER_NAME" "--network" "$CONTAINER_NETWORK"
    printf ' %q' "--init" "--ipc=host" "--restart=unless-stopped"
    printf ' %q' "--publish" "127.0.0.1:$HOST_PORT:8000"
    for argument in "${gpu_args[@]}"; do
        printf ' %q' "$argument"
    done
    for argument in "${bind_args[@]}"; do
        printf ' %q' "$argument"
    done
    printf ' %q' "$CONTAINER_IMAGE"
    for argument in "${server_args[@]}"; do
        printf ' %q' "$argument"
    done
    printf '\n'
    exit 0
fi

mkdir -p -- "$MODEL_CACHE" "$VLLM_CACHE"
ensure_container_network

if [[ "$PULL_IMAGE" == "1" ]]; then
    "$CONTAINER_RUNTIME" pull "$CONTAINER_IMAGE"
elif [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
    podman image exists "$CONTAINER_IMAGE" >/dev/null 2>&1 || {
        echo "run_vllm_container.sh: image is not present locally: $CONTAINER_IMAGE" >&2
        echo "Use --pull-image to pull it explicitly." >&2
        exit 1
    }
else
    docker image inspect "$CONTAINER_IMAGE" >/dev/null 2>&1 || {
        echo "run_vllm_container.sh: image is not present locally: $CONTAINER_IMAGE" >&2
        echo "Use --pull-image to pull it explicitly." >&2
        exit 1
    }
fi

recreate_container=0
if container_exists && [[ "$RECREATE" == "1" ]]; then
    recreate_container=1
elif container_exists && ! container_is_on_network; then
    recreate_container=1
fi

if [[ "$recreate_container" == "1" ]]; then
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME" >/dev/null
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME" >/dev/null
fi

if container_exists && container_running && container_is_on_network; then
    echo "vLLM container already running: $CONTAINER_NAME"
    exit 0
fi

if container_exists && ! container_running; then
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME" >/dev/null
fi

"$CONTAINER_RUNTIME" run -d \
    --name "$CONTAINER_NAME" \
    --network "$CONTAINER_NETWORK" \
    --init \
    --ipc=host \
    --restart=unless-stopped \
    --publish "127.0.0.1:$HOST_PORT:8000" \
    "${gpu_args[@]}" \
    "${bind_args[@]}" \
    "$CONTAINER_IMAGE" \
    "${server_args[@]}"

echo "Started vLLM container: $CONTAINER_NAME"
