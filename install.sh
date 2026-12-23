#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/agnt"
USER_CONFIG="$USER_CONFIG_DIR/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
fi
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
REPO_CONFIG="$AGNT_DIR/config.env"

usage() {
    cat <<EOF
Usage: install.sh [options]

Prepare AGNT on the host or in a reusable local container.

Options:
  --interactive
  --check
  --dry-run
  --runtime llama|ollama|openai
  --mode host|container|both|auto
  --agnt-dir PATH
  --workspace PATH
  --model PATH
  --ollama-model NAME
  --api-url URL
  --install-build-deps
  --clone-llama
  --update-llama
  --build-llama
  --rebuild-llama
  --install-ollama
  --pull-model
  --replace-runtime
  --container-runtime podman|docker
  --container-image IMAGE
  --container-profile dev-tools|ubuntu26.04|cuda|lightweight|host
  --standalone-image IMAGE
  --containerfile PATH
  --cuda-base-image IMAGE
  --pull-image
  --recreate-container
  --start-inference
  --container-smoke
  --no-save
  -h, --help

Examples:
  ./install.sh --runtime llama --mode host --install-build-deps --build-llama
  ./install.sh --runtime ollama --mode host --install-ollama
  ./install.sh --runtime llama --mode container --container-runtime podman
  ./install.sh --runtime ollama --mode container --container-runtime podman
  ./install.sh --runtime openai --api-url http://127.0.0.1:1234/v1/chat/completions

Model downloads require --pull-model for Ollama. llama.cpp GGUF files remain manual.
EOF
}

RUNTIME="${AGNT_RUNTIME:-}"
MODE="${AGNT_MODE:-}"
WORKSPACE="${AGNT_WORKSPACE:-}"
MODEL="${AGNT_MODEL:-}"
OLLAMA_MODEL="${AGNT_OLLAMA_MODEL:-}"
API_URL="${AGNT_API_URL:-}"
API_URL_EXPLICIT=0
JOBS="${AGNT_JOBS:-$(nproc 2>/dev/null || printf '4')}"
INSTALL_BUILD_DEPS=0
CLONE_LLAMA=0
UPDATE_LLAMA=0
BUILD_LLAMA=0
REBUILD_LLAMA=0
INSTALL_OLLAMA=0
PULL_MODEL="${AGNT_PULL_MODEL:-0}"
REPLACE_RUNTIME=0
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
CONTAINER_PROFILE="${AGNT_CONTAINER_PROFILE:-dev-tools}"
CONTAINER_PROFILE_EXPLICIT=0
STANDALONE_IMAGE="${AGNT_STANDALONE_IMAGE:-}"
CONTAINERFILE="${AGNT_CONTAINERFILE:-}"
CUDA_BASE_IMAGE="${AGNT_CUDA_BASE_IMAGE:-}"
CONTEXT_MESSAGES="${AGNT_CONTEXT_MESSAGES:-80}"
COMPACT_CONTEXT_MESSAGES="${AGNT_COMPACT_CONTEXT_MESSAGES:-40}"
COMPACT_KEEP_MESSAGES="${AGNT_COMPACT_KEEP_MESSAGES:-12}"
PULL_IMAGE=0
RECREATE_CONTAINER=0
CONTAINER_SMOKE=0
START_INFERENCE="${AGNT_START_INFERENCE:-0}"
CHECK_ONLY=0
DRY_RUN=0
SAVE_CONFIG=1
INTERACTIVE=0

if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi

AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"
START_INFERENCE="${AGNT_START_INFERENCE:-$START_INFERENCE}"
PULL_MODEL="${AGNT_PULL_MODEL:-$PULL_MODEL}"
CONTAINER_PROFILE="${AGNT_CONTAINER_PROFILE:-$CONTAINER_PROFILE}"
STANDALONE_IMAGE="${AGNT_STANDALONE_IMAGE:-$STANDALONE_IMAGE}"
CONTAINERFILE="${AGNT_CONTAINERFILE:-$CONTAINERFILE}"
CUDA_BASE_IMAGE="${AGNT_CUDA_BASE_IMAGE:-$CUDA_BASE_IMAGE}"

PREVIOUS_RUNTIME="${AGNT_RUNTIME:-}"
PREVIOUS_MODE="${AGNT_MODE:-}"
RUNTIME="${RUNTIME:-${AGNT_RUNTIME:-}}"
MODE="${MODE:-${AGNT_MODE:-}}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --interactive | -i)
            INTERACTIVE=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --runtime requires llama, ollama or openai" >&2
                exit 2
            }
            RUNTIME="$2"
            shift 2
            ;;
        --mode)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --mode requires host, container, both or auto" >&2
                exit 2
            }
            MODE="$2"
            shift 2
            ;;
        --agnt-dir)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --agnt-dir requires a path" >&2
                exit 2
            }
            AGNT_DIR="$2"
            shift 2
            ;;
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --model requires a GGUF path or name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --ollama-model)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --ollama-model requires a model name" >&2
                exit 2
            }
            OLLAMA_MODEL="$2"
            shift 2
            ;;
        --api-url)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --api-url requires a URL" >&2
                exit 2
            }
            API_URL="$2"
            API_URL_EXPLICIT=1
            shift 2
            ;;
        --install-build-deps)
            INSTALL_BUILD_DEPS=1
            shift
            ;;
        --clone-llama)
            CLONE_LLAMA=1
            shift
            ;;
        --update-llama)
            UPDATE_LLAMA=1
            shift
            ;;
        --build-llama)
            BUILD_LLAMA=1
            shift
            ;;
        --rebuild-llama)
            BUILD_LLAMA=1
            REBUILD_LLAMA=1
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
        --replace-runtime)
            REPLACE_RUNTIME=1
            shift
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --container-profile)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-profile requires dev-tools, ubuntu26.04, cuda, lightweight or host" >&2
                exit 2
            }
            CONTAINER_PROFILE="$2"
            CONTAINER_PROFILE_EXPLICIT=1
            shift 2
            ;;
        --standalone-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --standalone-image requires an image name" >&2
                exit 2
            }
            STANDALONE_IMAGE="$2"
            shift 2
            ;;
        --containerfile)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --containerfile requires a path" >&2
                exit 2
            }
            CONTAINERFILE="$2"
            shift 2
            ;;
        --cuda-base-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --cuda-base-image requires an image name" >&2
                exit 2
            }
            CUDA_BASE_IMAGE="$2"
            shift 2
            ;;
        --container-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-image requires an image name" >&2
                exit 2
            }
            CONTAINER_IMAGE="$2"
            shift 2
            ;;
        --pull-image)
            PULL_IMAGE=1
            shift
            ;;
        --recreate-container)
            RECREATE_CONTAINER=1
            shift
            ;;
        --start-inference)
            START_INFERENCE=1
            shift
            ;;
        --container-smoke)
            CONTAINER_SMOKE=1
            shift
            ;;
        --no-save)
            SAVE_CONFIG=0
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "install.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

AGNT_DIR="$(cd -- "$AGNT_DIR" 2>/dev/null && pwd -P || printf '%s' "$AGNT_DIR")"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -z "$WORKSPACE" ]]; then
    WORKSPACE="$(cd -- "$SCRIPT_DIR/.." 2>/dev/null && pwd -P || pwd -P)"
fi

in_container() {
    [[ -f /.dockerenv || -f /run/.containerenv ]]
}

detect_container_runtime() {
    if [[ -n "$CONTAINER_RUNTIME" ]]; then
        command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1 || {
            echo "Container runtime was not found: $CONTAINER_RUNTIME" >&2
            return 1
        }
        printf '%s' "$CONTAINER_RUNTIME"
    elif command -v podman >/dev/null 2>&1; then
        printf 'podman'
    elif command -v docker >/dev/null 2>&1; then
        printf 'docker'
    fi
}

local_image_exists() {
    local engine="$1"
    local image="$2"
    if [[ "$engine" == "podman" ]]; then
        podman image exists "$image" >/dev/null 2>&1
    else
        docker image inspect "$image" >/dev/null 2>&1
    fi
}

if [[ -z "$RUNTIME" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    echo "Select an inference runtime:"
    echo "  1) llama.cpp"
    echo "  2) Ollama"
    echo "  3) Other OpenAI-compatible local endpoint"
    read -r -p "Runtime [1]: " runtime_choice
    case "${runtime_choice:-1}" in
        1)
            RUNTIME="llama"
            ;;
        2)
            RUNTIME="ollama"
            ;;
        3)
            RUNTIME="openai"
            ;;
        *)
            RUNTIME="llama"
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "cuda"
        && -z "$CUDA_BASE_IMAGE"
        && "$INTERACTIVE" == "1"
        && -t 0 ]]; then
    read -r -p "CUDA base image (example: nvidia/cuda:TAG-ubuntu26.04): " cuda_base_choice
    CUDA_BASE_IMAGE="${cuda_base_choice:-}"
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
    case "$CONTAINER_PROFILE" in
        ubuntu26.04)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/ubuntu26.04:latest}"
            ;;
        cuda)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/cuda:latest}"
            ;;
        lightweight)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/lightweight:latest}"
            ;;
    esac
fi

RUNTIME="${RUNTIME:-llama}"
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

if [[ "$RUNTIME" == "ollama" && -z "$OLLAMA_MODEL" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "Ollama model name [leave blank to use the host model store]: " ollama_model_choice
    OLLAMA_MODEL="${ollama_model_choice:-}"
fi

if [[ "$RUNTIME" == "llama" && -z "$MODEL" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    mapfile -d '' llama_model_files < <(
        find "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" -maxdepth 1 -type f -name '*.gguf' -print0 2>/dev/null | sort -z
    )
    if [[ ${#llama_model_files[@]} -gt 0 ]]; then
        echo "Available llama.cpp models:"
        for model_index in "${!llama_model_files[@]}"; do
            printf '  %d) %s\n' "$((model_index + 1))" "$(basename -- "${llama_model_files[$model_index]}")"
        done
        read -r -p "Model [1]: " llama_model_choice
        llama_model_index=$((${llama_model_choice:-1} - 1))
        if [[ $llama_model_index -ge 0 && $llama_model_index -lt ${#llama_model_files[@]} ]]; then
            MODEL="${llama_model_files[$llama_model_index]}"
        fi
    fi
fi

DETECTED_CONTAINER_RUNTIME=""
if [[ -z "$CONTAINER_RUNTIME" ]]; then
    DETECTED_CONTAINER_RUNTIME="$(detect_container_runtime 2>/dev/null || true)"
    CONTAINER_RUNTIME="$DETECTED_CONTAINER_RUNTIME"
fi

if [[ -z "$MODE" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    if [[ -n "$CONTAINER_RUNTIME" ]] && local_image_exists "$CONTAINER_RUNTIME" "$CONTAINER_IMAGE"; then
        echo "Select an installation mode:"
        echo "  1) Container runner, preferred"
        echo "  2) Host runtime"
        read -r -p "Mode [1]: " mode_choice
        case "${mode_choice:-1}" in
            1)
                MODE="container"
                ;;
            2)
                MODE="host"
                ;;
            *)
                MODE="container"
                ;;
        esac
    else
        echo "Select an installation mode:"
        echo "  1) Host runtime"
        echo "  2) Container runner"
        read -r -p "Mode [1]: " mode_choice
        case "${mode_choice:-1}" in
            1)
                MODE="host"
                ;;
            2)
                MODE="container"
                ;;
            *)
                MODE="host"
                ;;
        esac
    fi
fi

if [[ -z "$MODE" ]]; then
    if [[ -n "$CONTAINER_RUNTIME" ]] && local_image_exists "$CONTAINER_RUNTIME" "$CONTAINER_IMAGE"; then
        MODE="container"
    else
        MODE="host"
    fi
fi

case "$MODE" in
    host | container | both | auto)
        ;;
    *)
        echo "Unknown installation mode: $MODE" >&2
        exit 2
        ;;
esac

if [[ "$MODE" == "auto" ]]; then
    if [[ -n "$CONTAINER_RUNTIME" ]] && local_image_exists "$CONTAINER_RUNTIME" "$CONTAINER_IMAGE"; then
        MODE="container"
    else
        MODE="host"
    fi
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$INTERACTIVE" == "1" && -t 0 && "$CONTAINER_PROFILE_EXPLICIT" == "0" ]]; then
    echo "Select a container profile:"
    echo "  1) dev-tools, reuse the existing category image"
    echo "  2) Ubuntu 26.04 standalone"
    echo "  3) CUDA standalone"
    echo "  4) Lightweight Ubuntu 26.04 standalone"
    echo "  5) Host runtime"
    read -r -p "Container profile [1]: " container_profile_choice
    case "${container_profile_choice:-1}" in
        1)
            CONTAINER_PROFILE="dev-tools"
            ;;
        2)
            CONTAINER_PROFILE="ubuntu26.04"
            ;;
        3)
            CONTAINER_PROFILE="cuda"
            ;;
        4)
            CONTAINER_PROFILE="lightweight"
            ;;
        5)
            MODE="host"
            ;;
        *)
            CONTAINER_PROFILE="dev-tools"
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "dev-tools" ]] \
    && [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" || "$RUNTIME" == "openai" ]]; then
    START_INFERENCE=1
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$RUNTIME" == "llama" ]]; then
    BUILD_LLAMA=1
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$RUNTIME" == "ollama" ]]; then
    INSTALL_OLLAMA=1
fi

if [[ "$RUNTIME" == "ollama" && "$MODE" == "container" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "Install Ollama inside agnt-host? [Y/n]: " ollama_container_choice
    case "${ollama_container_choice:-Y}" in
        [Yy]*)
            INSTALL_OLLAMA=1
            ;;
        *)
            INSTALL_OLLAMA=0
            ;;
    esac
    if [[ -n "$OLLAMA_MODEL" && "$PULL_MODEL" == "0" ]]; then
        read -r -p "Pull Ollama model now? [y/N]: " ollama_pull_choice
        case "${ollama_pull_choice:-N}" in
            [Yy]*)
                PULL_MODEL=1
                ;;
        esac
    fi
elif [[ "$RUNTIME" == "llama" && "$MODE" == "container" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "Build llama.cpp inside agnt-host? [Y/n]: " llama_build_choice
    case "${llama_build_choice:-Y}" in
        [Yy]*)
            BUILD_LLAMA=1
            CLONE_LLAMA=1
            ;;
        *)
            BUILD_LLAMA=0
            ;;
    esac
fi

if [[ "$INTERACTIVE" == "1" && -t 0
    && (-n "$PREVIOUS_RUNTIME" || -n "$PREVIOUS_MODE")
    && ("$PREVIOUS_RUNTIME" != "$RUNTIME" || "$PREVIOUS_MODE" != "$MODE") ]]; then
    read -r -p "Replace the previous AGNT runtime setup? [Y/n]: " replace_choice
    case "${replace_choice:-Y}" in
        [Yy]*)
            REPLACE_RUNTIME=1
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "dev-tools" ]] \
    && [[ -n "$CONTAINER_RUNTIME" ]] \
    && ! local_image_exists "$CONTAINER_RUNTIME" "$CONTAINER_IMAGE"; then
    if [[ "$INTERACTIVE" == "1" && -t 0 && "$DRY_RUN" != "1" ]]; then
        echo "The dev-tools category image is not available locally:"
        echo "  $CONTAINER_IMAGE"
        echo "Select the fallback:"
        echo "  1) Install dependencies and run AGNT on the host"
        echo "  2) Create the dev-tools image with dev-control"
        echo "  3) Cancel"
        read -r -p "Fallback [1]: " fallback_choice
        case "${fallback_choice:-1}" in
            1)
                MODE="host"
                echo "WARNING: host mode changes host packages or services."
                echo "Undo host build cleanup with: ./cleanup.sh --remove-host-deps --remove-mcp-config"
                echo "Undo host llama.cpp files with: ./cleanup.sh --remove-host-build --remove-host-source"
                echo "Undo host Ollama installation with: ./cleanup.sh --remove-host-ollama"
                if [[ "$RUNTIME" == "llama" ]]; then
                    read -r -p "Install host build dependencies and build llama.cpp? [Y/n]: " host_build_choice
                    case "${host_build_choice:-Y}" in
                        [Yy]*)
                            INSTALL_BUILD_DEPS=1
                            CLONE_LLAMA=1
                            BUILD_LLAMA=1
                            ;;
                    esac
                elif [[ "$RUNTIME" == "ollama" ]]; then
                    read -r -p "Install Ollama on the host? [Y/n]: " host_ollama_choice
                    case "${host_ollama_choice:-Y}" in
                        [Yy]*)
                            INSTALL_OLLAMA=1
                            ;;
                    esac
                fi
                ;;
            2)
                echo "Create the dev-tools image with dev-control:"
                echo "  dc-contain --base --dev-tools --defaults"
                echo "  dc-contain --img --dev-tools"
                echo "Then rerun:"
                echo "  ./install.sh --runtime $RUNTIME --mode container"
                exit 0
                ;;
            *)
                echo "Container setup cancelled."
                exit 0
                ;;
        esac
    elif [[ "$DRY_RUN" != "1" ]]; then
        echo "The dev-tools category image is not available locally: $CONTAINER_IMAGE" >&2
        echo "Reuse or create it with dev-control, or use host fallback:" >&2
        echo "  ./install.sh --interactive --mode host" >&2
        exit 1
    fi
fi

if [[ "$RUNTIME" == "openai" && -z "$API_URL" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "OpenAI-compatible chat-completions URL: " openai_api_choice
    API_URL="${openai_api_choice:-}"
fi

if [[ "$RUNTIME" == "openai" && -z "$API_URL" ]]; then
    echo "install.sh: openai runtime requires --api-url" >&2
    exit 2
fi

if [[ "$RUNTIME" == "llama" ]]; then
    if [[ -z "$API_URL" ]]; then
        API_URL="${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}"
    fi
elif [[ "$RUNTIME" == "ollama" ]]; then
    if [[ -z "$API_URL" ]]; then
        API_URL="${AGNT_OLLAMA_API_URL:-http://127.0.0.1:11434/v1/chat/completions}"
    fi
fi

print_status() {
    echo "AGNT directory: $AGNT_DIR"
    echo "Runtime: $RUNTIME"
    echo "Mode: $MODE"
    echo "Workspace: $WORKSPACE"
    echo "API URL: $API_URL"
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "llama.cpp source: $AGNT_DIR/llama.cpp"
        echo "llama-server: $AGNT_DIR/llama.cpp/build/bin/llama-server"
        if [[ -n "$MODEL" ]]; then
            echo "Model: $MODEL"
        fi
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "Ollama model: ${OLLAMA_MODEL:-not set}"
    fi
    if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
        echo "Container runtime: ${CONTAINER_RUNTIME:-not found}"
        echo "Container profile: $CONTAINER_PROFILE"
        if [[ "$CONTAINER_PROFILE" == "dev-tools" ]]; then
            echo "Workspace image: $CONTAINER_IMAGE"
        else
            echo "Standalone image: ${STANDALONE_IMAGE:-$CONTAINER_IMAGE}"
        fi
        if [[ "$START_INFERENCE" == "1" ]]; then
            echo "Host runner image: $CONTAINER_IMAGE"
        fi
    fi
}

print_status

run_privileged() {
    if [[ $(id -u) -eq 0 ]]; then
        "$@"
        local status=$?
        return "$status"
    elif ! command -v sudo >/dev/null 2>&1; then
        echo "Root or sudo is required for host package installation." >&2
        return 1
    fi

    local askpass="${SUDO_ASKPASS:-}"
    if [[ -z "$askpass" ]]; then
        local candidate
        for candidate in \
            /usr/bin/ssh-askpass \
            /usr/bin/ssh-askpass-gnome \
            /usr/bin/ksshaskpass \
            /usr/bin/lxqt-openssh-askpass \
            /usr/libexec/openssh/ssh-askpass; do
            if [[ -x "$candidate" ]]; then
                askpass="$candidate"
                break
            fi
        done
    fi

    if [[ -n "$askpass" && -x "$askpass" ]]; then
        SUDO_ASKPASS="$askpass" sudo -A "$@"
    elif [[ -t 0 ]]; then
        sudo "$@"
    else
        echo "Host package installation requires an interactive terminal or an askpass program." >&2
        echo "Run this command in a host terminal, or set SUDO_ASKPASS to an executable askpass program." >&2
        return 1
    fi
}

replace_previous_runtime() {
    if [[ "$REPLACE_RUNTIME" != "1" ]]; then
        return 0
    fi

    echo "Replacing the previous AGNT runtime setup."
    local -a cleanup_args=()

    if [[ "$PREVIOUS_MODE" == "container" || "$PREVIOUS_MODE" == "both" || "$MODE" == "container" || "$MODE" == "both" ]]; then
        cleanup_args+=(--remove-agent-container --remove-inference-containers)
    fi

    if [[ "$PREVIOUS_RUNTIME" == "llama" && "$PREVIOUS_MODE" == "host" ]]; then
        cleanup_args+=(--remove-host-build --remove-host-source --remove-host-deps)
    elif [[ "$PREVIOUS_RUNTIME" == "ollama" && "$PREVIOUS_MODE" == "host" ]]; then
        cleanup_args+=(--remove-host-ollama)
    fi

    if [[ "$DRY_RUN" == "1" ]]; then
        cleanup_args+=(--dry-run)
    fi

    "$SCRIPT_DIR/cleanup.sh" "${cleanup_args[@]}"

    if [[ "$PREVIOUS_RUNTIME" == "llama" && "$PREVIOUS_MODE" == "host" ]] \
        && command -v ss >/dev/null 2>&1; then
        local pid
        mapfile -t listener_pids < <(
            ss -ltnp 'sport = :9931' 2>/dev/null \
                | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' \
                | sort -u
        )
        for pid in "${listener_pids[@]}"; do
            if [[ "$DRY_RUN" == "1" ]]; then
                "$SCRIPT_DIR/cleanup.sh" --remove-host-listener "$pid" --dry-run
            else
                "$SCRIPT_DIR/cleanup.sh" --remove-host-listener "$pid"
            fi
        done
    fi
}

install_build_dependencies() {
    if in_container; then
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ dry-run: host build dependencies would be installed"
            return 0
        fi
        echo "Refusing host package installation from inside a container." >&2
        echo "Install build tools in a host shell or select container mode." >&2
        return 1
    fi

    local packages=()
    if command -v apt-get >/dev/null 2>&1; then
        packages=(build-essential cmake ninja-build pkg-config curl git jq)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ apt-get update"
            echo "+ apt-get install -y ${packages[*]}"
            return 0
        fi
        run_privileged apt-get update
        run_privileged apt-get install -y "${packages[@]}"
    elif command -v dnf >/dev/null 2>&1; then
        packages=(gcc gcc-c++ cmake ninja-build curl git jq pkgconf-pkg-config)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ dnf install -y ${packages[*]}"
            return 0
        fi
        run_privileged dnf install -y "${packages[@]}"
    elif command -v pacman >/dev/null 2>&1; then
        packages=(base-devel cmake ninja curl git jq pkgconf)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ pacman -S --needed ${packages[*]}"
            return 0
        fi
        run_privileged pacman -S --needed --noconfirm "${packages[@]}"
    elif command -v zypper >/dev/null 2>&1; then
        packages=(gcc gcc-c++ cmake ninja curl git jq pkg-config)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ zypper install -y ${packages[*]}"
            return 0
        fi
        run_privileged zypper install -y "${packages[@]}"
    else
        echo "No supported host package manager was detected." >&2
        echo "Install GCC, CMake, Ninja, curl, git and jq manually." >&2
        return 1
    fi
}

prepare_llama_source() {
    local llama_dir="$AGNT_DIR/llama.cpp"
    local llserver="$llama_dir/build/bin/llama-server"

    if [[ "$DRY_RUN" == "1" ]]; then
        if [[ ! -d "$llama_dir/.git" ]]; then
            echo "+ git clone https://github.com/ggml-org/llama.cpp $llama_dir"
        fi
        echo "+ cmake -S $llama_dir -B $llama_dir/build"
        echo "+ cmake --build $llama_dir/build --config Release --target llama-server -j $(nproc 2>/dev/null || printf '4')"
        return 0
    fi

    if [[ ! -d "$llama_dir" ]]; then
        if [[ "$CLONE_LLAMA" == "1" || "$BUILD_LLAMA" == "1" ]]; then
            git clone https://github.com/ggml-org/llama.cpp "$llama_dir"
        else
            echo "llama.cpp source is not present at $llama_dir." >&2
            echo "Use --clone-llama or --build-llama." >&2
            return 1
        fi
    elif [[ ! -d "$llama_dir/.git" ]]; then
        echo "Path exists but is not a llama.cpp Git checkout: $llama_dir" >&2
        return 1
    fi

    if [[ "$UPDATE_LLAMA" == "1" ]]; then
        git -C "$llama_dir" pull --ff-only
    fi

    if [[ "$BUILD_LLAMA" == "1" || "$REBUILD_LLAMA" == "1" || ! -x "$llserver" ]]; then
        if ! command -v cmake >/dev/null 2>&1; then
            echo "CMake was not found. Use --install-build-deps or install CMake in the host shell." >&2
            return 1
        fi
        if ! command -v gcc >/dev/null 2>&1 && ! command -v cc >/dev/null 2>&1; then
            echo "A C compiler was not found. Use --install-build-deps or install build-essential." >&2
            return 1
        fi

        cmake -S "$llama_dir" -B "$llama_dir/build" -DCMAKE_BUILD_TYPE=Release
        cmake --build "$llama_dir/build" \
            --config Release \
            --target llama-server \
            -j "${JOBS:-4}"
    fi

    if [[ ! -x "$llserver" ]]; then
        echo "llama-server was not produced at $llserver" >&2
        return 1
    fi
}

install_ollama() {
    if in_container; then
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ dry-run: Ollama host installer would run"
            return 0
        fi
        echo "Refusing Ollama host installation from inside a container." >&2
        return 1
    fi
    if command -v ollama >/dev/null 2>&1; then
        echo "Ollama is already available: $(command -v ollama)"
        return 0
    fi
    if [[ "$DRY_RUN" == "1" ]]; then
        if ! command -v curl >/dev/null 2>&1 || ! command -v zstd >/dev/null 2>&1; then
            if command -v apt-get >/dev/null 2>&1; then
                echo "+ apt-get update"
                echo "+ apt-get install -y curl zstd tar ca-certificates"
            elif command -v dnf >/dev/null 2>&1; then
                echo "+ dnf install -y curl zstd tar ca-certificates"
            elif command -v pacman >/dev/null 2>&1; then
                echo "+ pacman -S --needed --noconfirm curl zstd tar ca-certificates"
            elif command -v zypper >/dev/null 2>&1; then
                echo "+ zypper install -y curl zstd tar ca-certificates"
            elif command -v apk >/dev/null 2>&1; then
                echo "+ apk add curl zstd tar ca-certificates"
            fi
        fi
        echo "+ curl -fsSL https://ollama.com/install.sh | sh"
        return 0
    fi

    if ! command -v curl >/dev/null 2>&1 || ! command -v zstd >/dev/null 2>&1; then
        echo "Installing Ollama host prerequisites: curl and zstd."
        if command -v apt-get >/dev/null 2>&1; then
            run_privileged apt-get update
            run_privileged apt-get install -y curl zstd tar ca-certificates
        elif command -v dnf >/dev/null 2>&1; then
            run_privileged dnf install -y curl zstd tar ca-certificates
        elif command -v pacman >/dev/null 2>&1; then
            run_privileged pacman -S --needed --noconfirm curl zstd tar ca-certificates
        elif command -v zypper >/dev/null 2>&1; then
            run_privileged zypper install -y curl zstd tar ca-certificates
        elif command -v apk >/dev/null 2>&1; then
            run_privileged apk add curl zstd tar ca-certificates
        else
            echo "No supported package manager was detected." >&2
            echo "Install curl and zstd, then rerun the Ollama installer." >&2
            return 1
        fi
    fi

    if ! command -v curl >/dev/null 2>&1 || ! command -v zstd >/dev/null 2>&1; then
        echo "Ollama host prerequisites are still missing." >&2
        return 1
    fi

    curl -fsSL https://ollama.com/install.sh | sh
}

save_configuration() {
    if [[ "$SAVE_CONFIG" != "1" || "$DRY_RUN" == "1" ]]; then
        return 0
    fi

    mkdir -p -- "$AGNT_DIR" "$USER_CONFIG_DIR"
    {
        printf 'export AGNT_DIR=%q\n' "$AGNT_DIR"
        printf 'export AGNT_RUNTIME=%q\n' "$RUNTIME"
        printf 'export AGNT_MODE=%q\n' "$MODE"
        printf 'export AGNT_WORKSPACE=%q\n' "$WORKSPACE"
        printf 'export AGNT_API_URL=%q\n' "$API_URL"
        printf 'export AGNT_MODELS_DIR=%q\n' "${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
        printf 'export AGNT_MODEL=%q\n' "$MODEL"
        printf 'export AGNT_OLLAMA_MODEL=%q\n' "$OLLAMA_MODEL"
        printf 'export AGNT_CONTAINER_RUNTIME=%q\n' "$CONTAINER_RUNTIME"
        printf 'export AGNT_CONTAINER_IMAGE=%q\n' "$CONTAINER_IMAGE"
        printf 'export AGNT_CONTAINER_PROFILE=%q\n' "$CONTAINER_PROFILE"
        printf 'export AGNT_STANDALONE_IMAGE=%q\n' "$STANDALONE_IMAGE"
        printf 'export AGNT_CONTAINERFILE=%q\n' "$CONTAINERFILE"
        printf 'export AGNT_CUDA_BASE_IMAGE=%q\n' "$CUDA_BASE_IMAGE"
        printf 'export AGNT_START_INFERENCE=%q\n' "$START_INFERENCE"
        printf 'export AGNT_PULL_MODEL=%q\n' "$PULL_MODEL"
        printf 'export AGNT_INSTALL_OLLAMA=%q\n' "$INSTALL_OLLAMA"
        printf 'export AGNT_OLLAMA_DOWNLOAD_DIR=%q\n' "${AGNT_OLLAMA_DOWNLOAD_DIR:-$AGNT_DIR/cache/downloads/ollama}"
        printf 'export AGNT_OLLAMA_VERSION=%q\n' "${AGNT_OLLAMA_VERSION:-}"
        printf 'export AGNT_OLLAMA_CHANNEL=%q\n' "${AGNT_OLLAMA_CHANNEL:-stable}"
        printf 'export AGNT_CONTEXT_MESSAGES=%q\n' "${CONTEXT_MESSAGES:-80}"
        printf 'export AGNT_COMPACT_CONTEXT_MESSAGES=%q\n' "${COMPACT_CONTEXT_MESSAGES:-40}"
        printf 'export AGNT_COMPACT_KEEP_MESSAGES=%q\n' "${COMPACT_KEEP_MESSAGES:-12}"
    } >"$REPO_CONFIG"

    cp -- "$REPO_CONFIG" "$USER_CONFIG"
}

if [[ "$CHECK_ONLY" == "1" ]]; then
    case "$RUNTIME" in
        llama)
            if [[ -x "$AGNT_DIR/llama.cpp/build/bin/llama-server" ]]; then
                echo "llama-server is ready."
            else
                echo "llama-server is not built."
            fi
            ;;
        ollama)
            if command -v ollama >/dev/null 2>&1; then
                echo "Ollama is ready: $(command -v ollama)"
            else
                echo "Ollama is not installed."
            fi
            ;;
        openai)
            echo "OpenAI-compatible endpoint: $API_URL"
            ;;
    esac
else
    replace_previous_runtime
    if [[ "$MODE" == "host" || "$MODE" == "both" ]]; then
        if [[ "$RUNTIME" == "llama" ]]; then
            if [[ "$INSTALL_BUILD_DEPS" == "1" || "$BUILD_LLAMA" == "1" || "$REBUILD_LLAMA" == "1" || "$CLONE_LLAMA" == "1" ]]; then
                if [[ "$INSTALL_BUILD_DEPS" == "1" ]]; then
                    install_build_dependencies
                fi
                prepare_llama_source
            fi
        elif [[ "$RUNTIME" == "ollama" && "$INSTALL_OLLAMA" == "1" ]]; then
            install_ollama
            if [[ "$PULL_MODEL" == "1" && -n "$OLLAMA_MODEL" ]] && command -v ollama >/dev/null 2>&1; then
                if ollama show "$OLLAMA_MODEL" >/dev/null 2>&1; then
                    echo "Ollama model already present: $OLLAMA_MODEL"
                else
                    echo "Pulling Ollama model: $OLLAMA_MODEL"
                    ollama pull "$OLLAMA_MODEL"
                    if ! ollama show "$OLLAMA_MODEL" >/dev/null 2>&1; then
                        echo "Ollama model verification failed after pull: $OLLAMA_MODEL" >&2
                        exit 1
                    fi
                    echo "Ollama model verified: $OLLAMA_MODEL"
                fi
            fi
        fi
    fi

    if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
        if [[ -z "$CONTAINER_RUNTIME" ]]; then
            echo "No Podman or Docker executable was detected." >&2
            exit 1
        fi

        if [[ "$RUNTIME" == "llama" ]]; then
            if [[ "$DRY_RUN" == "1" ]]; then
                if [[ ! -d "$AGNT_DIR/llama.cpp/.git" ]]; then
                    echo "+ git clone https://github.com/ggml-org/llama.cpp $AGNT_DIR/llama.cpp"
                fi
            elif [[ ! -d "$AGNT_DIR/llama.cpp/.git" ]]; then
                git clone https://github.com/ggml-org/llama.cpp "$AGNT_DIR/llama.cpp"
            elif [[ "$UPDATE_LLAMA" == "1" ]]; then
                git -C "$AGNT_DIR/llama.cpp" pull --ff-only
            fi
        fi

        if [[ "$START_INFERENCE" == "1" ]] \
            && [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" || "$RUNTIME" == "openai" ]]; then
            CONTAINERISE_ARGS=(
                "$RUNTIME"
                --profile "$CONTAINER_PROFILE"
                --container-runtime "$CONTAINER_RUNTIME"
                --container-image "$CONTAINER_IMAGE"
            )
            if [[ -n "$STANDALONE_IMAGE" ]]; then
                CONTAINERISE_ARGS+=(--standalone-image "$STANDALONE_IMAGE")
            fi
            if [[ -n "$CONTAINERFILE" ]]; then
                CONTAINERISE_ARGS+=(--containerfile "$CONTAINERFILE")
            fi
            if [[ -n "$CUDA_BASE_IMAGE" ]]; then
                CONTAINERISE_ARGS+=(--cuda-base-image "$CUDA_BASE_IMAGE")
            fi
            if [[ "$RUNTIME" == "openai" ]]; then
                CONTAINERISE_ARGS+=(--api-url "$API_URL")
            fi
            if [[ "$RUNTIME" == "llama" ]]; then
                if [[ -n "$MODEL" ]]; then
                    CONTAINERISE_ARGS+=(--model "$MODEL")
                fi
                if [[ "$BUILD_LLAMA" == "1" || "$REBUILD_LLAMA" == "1" || "$CLONE_LLAMA" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--build-llama)
                fi
            elif [[ "$RUNTIME" == "ollama" ]]; then
                if [[ -n "$OLLAMA_MODEL" ]]; then
                    CONTAINERISE_ARGS+=(--ollama-model "$OLLAMA_MODEL")
                fi
                if [[ "$INSTALL_OLLAMA" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--install-ollama)
                fi
                if [[ "$PULL_MODEL" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--pull-model)
                fi
            fi
            if [[ "$PULL_IMAGE" == "1" ]]; then
                CONTAINERISE_ARGS+=(--pull-image)
            fi
            if [[ "$RECREATE_CONTAINER" == "1" ]]; then
                CONTAINERISE_ARGS+=(--recreate)
                CONTAINERISE_ARGS+=(--rebuild-image)
            fi
            if [[ "$CONTAINER_SMOKE" == "1" ]]; then
                CONTAINERISE_ARGS+=(--smoke)
            fi
            if [[ "$DRY_RUN" == "1" ]]; then
                CONTAINERISE_ARGS+=(--dry-run)
            fi
            "$SCRIPT_DIR/containerise.sh" "${CONTAINERISE_ARGS[@]}"
        fi

    fi
fi

save_configuration

echo
echo "Next:"
if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
    echo "  Container runner: agnt-host"
    echo "  Container profile: $CONTAINER_PROFILE"
    echo "  Host CLI chat: ./agent.sh --workspace $WORKSPACE"
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "  Endpoint: http://127.0.0.1:9931/v1/chat/completions"
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "  Endpoint: http://127.0.0.1:11434/v1/chat/completions"
    else
        echo "  Endpoint: $API_URL"
    fi
else
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "  Start llama.cpp: ./run.sh"
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "  Start Ollama on the host: ollama serve"
    else
        echo "  Use endpoint: $API_URL"
    fi
fi
echo "  Run the agent: ./agent.sh --workspace $WORKSPACE"
