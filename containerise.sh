#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
TEMPLATE_DIR="$AGNT_DIR/templates"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"

LEGACY_OLLAMA_DOWNLOAD_DIR=""
if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
    LEGACY_OLLAMA_DOWNLOAD_DIR="${AGNT_OLLAMA_DOWNLOAD_DIR:-}"
fi
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
REPO_CONFIG="$AGNT_DIR/config.env"
TEMPLATE_DIR="$AGNT_DIR/templates"
if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi

AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"
TEMPLATE_DIR="$AGNT_DIR/templates"
CANONICAL_OLLAMA_DOWNLOAD_DIR="$AGNT_DIR/cache/downloads/ollama"
export AGNT_OLLAMA_DOWNLOAD_DIR="$CANONICAL_OLLAMA_DOWNLOAD_DIR"
export AGNT_LEGACY_OLLAMA_DOWNLOAD_DIR="$LEGACY_OLLAMA_DOWNLOAD_DIR"

usage() {
    cat <<EOF
Usage: containerise.sh [options]

Prepare and start the reusable agnt-host runner container.
This command does not create or manage VS Code workspace containers.

Profiles:
  dev-tools      Reuse devcontrol/dev-tools:latest
  ubuntu26.04    Build a standalone Ubuntu 26.04 runner image
  cuda           Build a CUDA runner from an operator-selected base image
  lightweight    Build a small Ubuntu 26.04 runner image

Options:
  --profile dev-tools|ubuntu26.04|cuda|lightweight
  --runtime llama|ollama|openai
  --model NAME
  --ollama-model NAME
  --api-url URL
  --workspace PATH
  --gpu none|auto|nvidia|amd
  --network NAME
  --container-runtime podman|docker
  --container-image IMAGE
  --standalone-image IMAGE
  --containerfile PATH
  --cuda-base-image IMAGE
  --pull-image
  --rebuild-image
  --recreate
  --build-llama
  --install-ollama
  --pull-model
  --split-inference
  --split-ctx COUNT
  --split-gpu-layers COUNT
  --check
  --print-template
  --dry-run
  -h, --help

Examples:
  ./containerise.sh --profile dev-tools --runtime ollama --install-ollama --pull-model
  ./containerise.sh --profile ubuntu26.04 --runtime llama
  ./containerise.sh --profile cuda --cuda-base-image nvidia/cuda:TAG-ubuntu26.04
  ./containerise.sh --profile lightweight --runtime ollama --install-ollama
  ./containerise.sh --profile dev-tools --print-template

The default priority is the existing dev-tools category image. Standalone
Containerfiles are operator-readable templates under AGNT/templates/.
EOF
}

PROFILE="${AGNT_CONTAINER_PROFILE:-dev-tools}"
RUNTIME="${AGNT_RUNTIME:-llama}"
MODEL="${AGNT_MODEL:-}"
OLLAMA_MODEL="${AGNT_OLLAMA_MODEL:-}"
SPLIT_INFERENCE="${AGNT_SPLIT_INFERENCE:-0}"
SPLIT_CTX_SIZE="${AGNT_SPLIT_CTX_SIZE:-8192}"
SPLIT_GPU_LAYERS="${AGNT_SPLIT_GPU_LAYERS:-}"
API_URL="${AGNT_API_URL:-}"
WORKSPACE="${AGNT_WORKSPACE:-}"
GPU="${AGNT_GPU:-auto}"
CONTAINER_NETWORK="${AGNT_NETWORK:-agnt}"
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
STANDALONE_IMAGE="${AGNT_STANDALONE_IMAGE:-}"
CONTAINERFILE="${AGNT_CONTAINERFILE:-}"
CUDA_BASE_IMAGE="${AGNT_CUDA_BASE_IMAGE:-}"
PROFILE_EXPLICIT=0
PULL_IMAGE=0
REBUILD_IMAGE=0
RECREATE=0
BUILD_LLAMA=0
INSTALL_OLLAMA=0
PULL_MODEL=0
CHECK_ONLY=0
PRINT_TEMPLATE=0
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
        openai | openai-compatible)
            RUNTIME="openai"
            shift
            ;;
        --profile)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --profile requires dev-tools, ubuntu26.04, cuda or lightweight" >&2
                exit 2
            }
            PROFILE="$2"
            PROFILE_EXPLICIT=1
            shift 2
            ;;
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --runtime requires llama, ollama or openai" >&2
                exit 2
            }
            RUNTIME="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --model requires a model name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --ollama-model)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --ollama-model requires a model name" >&2
                exit 2
            }
            OLLAMA_MODEL="$2"
            shift 2
            ;;
        --api-url)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --api-url requires a URL" >&2
                exit 2
            }
            API_URL="$2"
            shift 2
            ;;
        --gpu)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --gpu requires none, auto, nvidia or amd" >&2
                exit 2
            }
            GPU="$2"
            shift 2
            ;;
        --network)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --network requires a network name" >&2
                exit 2
            }
            CONTAINER_NETWORK="$2"
            shift 2
            ;;
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --container-image)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --container-image requires an image name" >&2
                exit 2
            }
            CONTAINER_IMAGE="$2"
            shift 2
            ;;
        --standalone-image)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --standalone-image requires an image name" >&2
                exit 2
            }
            STANDALONE_IMAGE="$2"
            shift 2
            ;;
        --containerfile)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --containerfile requires a path" >&2
                exit 2
            }
            CONTAINERFILE="$2"
            shift 2
            ;;
        --cuda-base-image)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --cuda-base-image requires an image name" >&2
                exit 2
            }
            CUDA_BASE_IMAGE="$2"
            shift 2
            ;;
        --pull-image)
            PULL_IMAGE=1
            shift
            ;;
        --rebuild-image)
            REBUILD_IMAGE=1
            shift
            ;;
        --recreate)
            RECREATE=1
            shift
            ;;
        --build-llama)
            BUILD_LLAMA=1
            shift
            ;;
        --install-ollama)
            INSTALL_OLLAMA=1
            shift
            ;;
        --pull-model)
            PULL_MODEL=1
            shift
            ;;
        --split-inference)
            SPLIT_INFERENCE=1
            shift
            ;;
        --split-ctx)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --split-ctx requires a token count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]] || [[ "$2" -lt 1024 ]]; then
                echo "containerise.sh: --split-ctx requires an integer of at least 1024" >&2
                exit 2
            fi
            SPLIT_CTX_SIZE="$2"
            shift 2
            ;;
        --split-gpu-layers)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --split-gpu-layers requires a non-negative layer count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]]; then
                echo "containerise.sh: --split-gpu-layers requires a non-negative integer" >&2
                exit 2
            fi
            SPLIT_GPU_LAYERS="$2"
            shift 2
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --print-template)
            PRINT_TEMPLATE=1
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
            echo "containerise.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$PROFILE_EXPLICIT" == "0" && "$DRY_RUN" != "1" && -t 0 ]]; then
    echo "Select a container profile:"
    echo "  1) dev-tools, reuse devcontrol/dev-tools:latest"
    echo "  2) Ubuntu 26.04 standalone"
    echo "  3) CUDA standalone"
    echo "  4) Lightweight Ubuntu 26.04 standalone"
    read -r -p "Container profile [1]: " profile_choice
    case "${profile_choice:-1}" in
        1)
            PROFILE="dev-tools"
            ;;
        2)
            PROFILE="ubuntu26.04"
            ;;
        3)
            PROFILE="cuda"
            ;;
        4)
            PROFILE="lightweight"
            ;;
        *)
            PROFILE="dev-tools"
            ;;
    esac
fi

case "$PROFILE" in
    dev-tools)
        STANDALONE_IMAGE=""
        CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
        ;;
    ubuntu26.04 | ubuntu)
        PROFILE="ubuntu26.04"
        STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/ubuntu26.04:latest}"
        CONTAINER_IMAGE="$STANDALONE_IMAGE"
        CONTAINERFILE="${CONTAINERFILE:-$TEMPLATE_DIR/ubuntu26.04.Containerfile}"
        ;;
    cuda | ubuntu-cuda | ubuntu26.04-cuda)
        PROFILE="cuda"
        STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/cuda:latest}"
        CONTAINER_IMAGE="$STANDALONE_IMAGE"
        CONTAINERFILE="${CONTAINERFILE:-$TEMPLATE_DIR/cuda.Containerfile}"
        ;;
    lightweight)
        STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/lightweight:latest}"
        CONTAINER_IMAGE="$STANDALONE_IMAGE"
        CONTAINERFILE="${CONTAINERFILE:-$TEMPLATE_DIR/lightweight.Containerfile}"
        ;;
    host)
        echo "Host runner mode is disabled." >&2
        echo "Use a container profile: dev-tools, ubuntu26.04, cuda or lightweight." >&2
        exit 2
        ;;
    *)
        echo "Unknown container profile: $PROFILE" >&2
        exit 2
        ;;
esac

if [[ "$PROFILE" == "cuda" && -z "$CUDA_BASE_IMAGE" && -t 0 && "$DRY_RUN" != "1" ]]; then
    read -r -p "CUDA base image (operator-selected): " cuda_base_choice
    CUDA_BASE_IMAGE="${cuda_base_choice:-}"
fi

if [[ "$PRINT_TEMPLATE" == "1" ]]; then
    case "$PROFILE" in
        dev-tools)
            cat "$TEMPLATE_DIR/dev-tools.devcontainer.json.example"
            ;;
        *)
            if [[ -f "$CONTAINERFILE" ]]; then
                cat "$CONTAINERFILE"
            else
                echo "Containerfile not found: $CONTAINERFILE" >&2
                exit 1
            fi
            ;;
    esac
    exit 0
fi

case "$RUNTIME" in
    llama | llama.cpp)
        RUNTIME="llama"
        ;;
    ollama)
        ;;
    openai | openai-compatible)
        RUNTIME="openai"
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

image_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman image exists "$CONTAINER_IMAGE" >/dev/null 2>&1
    else
        docker image inspect "$CONTAINER_IMAGE" >/dev/null 2>&1
    fi
}

print_template() {
    case "$PROFILE" in
        dev-tools)
            cat "$TEMPLATE_DIR/dev-tools.devcontainer.json.example"
            ;;
        *)
            if [[ -f "$CONTAINERFILE" ]]; then
                cat "$CONTAINERFILE"
            else
                echo "Containerfile not found: $CONTAINERFILE" >&2
                return 1
            fi
            ;;
    esac
}

if [[ "$PRINT_TEMPLATE" == "1" ]]; then
    print_template
    exit 0
fi

echo "Container profile: $PROFILE"
echo "Container image: $CONTAINER_IMAGE"
echo "Container runtime: $CONTAINER_RUNTIME"
echo "Inference runtime: $RUNTIME"

if [[ "$PROFILE" == "dev-tools" ]]; then
    if [[ "$DRY_RUN" != "1" && "$PULL_IMAGE" != "1" ]] && ! image_exists; then
        if [[ -t 0 ]]; then
            echo "The existing dev-tools category image is not available: $CONTAINER_IMAGE"
            echo "  1) Create or reuse it with dev-control"
            echo "  2) Cancel"
            read -r -p "Fallback [1]: " devtools_choice
            case "${devtools_choice:-1}" in
                1)
                    echo "Create it with dev-control:"
                    echo "  dc contain --base --dev-tools --defaults"
                    echo "  dc contain --img --dev-tools"
                    exit 0
                    ;;
                *)
                    echo "Container setup cancelled."
                    exit 0
                    ;;
            esac
        else
            echo "The existing dev-tools category image is not available: $CONTAINER_IMAGE" >&2
            echo "Create or reuse it with dev-control:" >&2
            echo "  dc contain --base --dev-tools --defaults" >&2
            echo "  dc contain --img --dev-tools" >&2
            exit 1
        fi
    fi
else
    if [[ "$PROFILE" == "cuda" ]] && [[ -z "$CUDA_BASE_IMAGE" ]]; then
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ CUDA base image required: use --cuda-base-image IMAGE"
        else
            echo "The CUDA profile requires an operator-selected base image." >&2
            echo "Re-run with --cuda-base-image IMAGE." >&2
            exit 2
        fi
    fi

    if [[ ! -f "$CONTAINERFILE" ]]; then
        echo "Standalone Containerfile not found: $CONTAINERFILE" >&2
        exit 1
    fi

    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ build image: $CONTAINER_IMAGE"
        echo "+ containerfile: $CONTAINERFILE"
        if [[ "$PROFILE" == "cuda" ]]; then
            echo "+ build argument: CUDA_BASE_IMAGE=$CUDA_BASE_IMAGE"
        fi
    elif [[ "$REBUILD_IMAGE" == "1" || ! image_exists ]]; then
        echo "[agnt] building standalone image: $CONTAINER_IMAGE"
        echo "[agnt] containerfile: $CONTAINERFILE"
        if [[ "$PROFILE" == "cuda" ]]; then
            echo "[agnt] CUDA base image: $CUDA_BASE_IMAGE"
            "$CONTAINER_RUNTIME" build \
                --file "$CONTAINERFILE" \
                --build-arg "CUDA_BASE_IMAGE=$CUDA_BASE_IMAGE" \
                --tag "$CONTAINER_IMAGE" \
                "$AGNT_DIR"
        else
            "$CONTAINER_RUNTIME" build \
                --file "$CONTAINERFILE" \
                --tag "$CONTAINER_IMAGE" \
                "$AGNT_DIR"
        fi
    else
        echo "[agnt] reusing standalone image: $CONTAINER_IMAGE"
    fi
fi

RUNNER_ARGS=(
    "$RUNTIME"
    --container-runtime "$CONTAINER_RUNTIME"
    --image "$CONTAINER_IMAGE"
)
if [[ -n "$WORKSPACE" ]]; then
    RUNNER_ARGS+=(--workspace "$WORKSPACE")
fi
RUNNER_ARGS+=(--gpu "$GPU")
RUNNER_ARGS+=(--network "$CONTAINER_NETWORK")
if [[ -n "$MODEL" ]]; then
    RUNNER_ARGS+=(--model "$MODEL")
fi
if [[ -n "$OLLAMA_MODEL" ]]; then
    RUNNER_ARGS+=(--model "$OLLAMA_MODEL")
fi
if [[ -n "$API_URL" ]]; then
    RUNNER_ARGS+=(--api-url "$API_URL")
fi
if [[ "$PULL_IMAGE" == "1" && "$PROFILE" == "dev-tools" ]]; then
    RUNNER_ARGS+=(--pull-image)
fi
if [[ "$RECREATE" == "1" ]]; then
    RUNNER_ARGS+=(--recreate)
fi
if [[ "$BUILD_LLAMA" == "1" ]]; then
    RUNNER_ARGS+=(--build-llama)
fi
if [[ "$INSTALL_OLLAMA" == "1" ]]; then
    RUNNER_ARGS+=(--install-ollama)
fi
if [[ "$PULL_MODEL" == "1" ]]; then
    RUNNER_ARGS+=(--pull-model)
fi
if [[ "$SPLIT_INFERENCE" == "1" ]]; then
    RUNNER_ARGS+=(--split-inference --split-ctx "$SPLIT_CTX_SIZE")
fi
if [[ -n "$SPLIT_GPU_LAYERS" ]]; then
    RUNNER_ARGS+=(--split-gpu-layers "$SPLIT_GPU_LAYERS")
fi
if [[ "$DRY_RUN" == "1" ]]; then
    RUNNER_ARGS+=(--dry-run)
fi
if [[ "$CHECK_ONLY" == "1" ]]; then
    RUNNER_ARGS+=(--check)
fi

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ start/reuse runner: agnt-host"
    exit 0
fi

"$SCRIPT_DIR/run_inference_container.sh" "${RUNNER_ARGS[@]}"
