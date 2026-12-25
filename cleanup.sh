#!/usr/bin/env bash
# HOST-ORCHESTRATION-ONLY: removes AGNT containers and optional host artefacts.
# All agent work runs inside containers; this script only manages container
# and host-level resources (images, volumes, Ollama binaries, session files).

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"

usage() {
    cat <<EOF
Usage: cleanup.sh [options]

Remove only known AGNT containers and optional host build artefacts.

Options:
  --container-runtime podman|docker
  --all
  --purge
  --remove-agent-container
  --remove-inference-containers
  --remove-host-build
  --remove-host-source
  --remove-host-deps
  --remove-mcp-config
  --remove-host-ollama
  --remove-ollama-state
  --remove-model-files
  --remove-session-files
  --prune-stale
  --remove-host-listener PID
  --dry-run
  -h, --help

This script does not remove model files or session files.
It does not stop arbitrary host processes. A listener PID must be supplied
explicitly and is accepted only when the process arguments identify llama.cpp
or Ollama.

--all removes AGNT containers, host AGNT build/source/dependencies, saved
AGNT configuration and host Ollama while retaining model/session state.
--purge additionally removes model, session and Ollama state.

Run --dry-run first.
EOF
}

CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
REMOVE_AGENT_CONTAINER=0
REMOVE_INFERENCE_CONTAINERS=0
REMOVE_HOST_BUILD=0
REMOVE_HOST_SOURCE=0
REMOVE_HOST_DEPS=0
REMOVE_MCP_CONFIG=0
REMOVE_HOST_OLLAMA=0
REMOVE_OLLAMA_STATE=0
REMOVE_MODEL_FILES=0
REMOVE_SESSION_FILES=0
PRUNE_STALE=0
HOST_LISTENER_PID=""
REMOVE_ALL=0
PURGE_ALL=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --all)
            REMOVE_ALL=1
            shift
            ;;
        --purge)
            PURGE_ALL=1
            shift
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "cleanup.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --remove-agent-container)
            REMOVE_AGENT_CONTAINER=1
            shift
            ;;
        --remove-inference-containers)
            REMOVE_INFERENCE_CONTAINERS=1
            shift
            ;;
        --remove-host-build)
            REMOVE_HOST_BUILD=1
            shift
            ;;
        --remove-host-source)
            REMOVE_HOST_SOURCE=1
            shift
            ;;
        --remove-host-deps)
            REMOVE_HOST_DEPS=1
            shift
            ;;
        --remove-mcp-config)
            REMOVE_MCP_CONFIG=1
            shift
            ;;
        --remove-host-ollama)
            REMOVE_HOST_OLLAMA=1
            shift
            ;;
        --remove-ollama-state)
            REMOVE_OLLAMA_STATE=1
            shift
            ;;
        --remove-model-files)
            REMOVE_MODEL_FILES=1
            shift
            ;;
        --remove-session-files)
            REMOVE_SESSION_FILES=1
            shift
            ;;
        --prune-stale)
            PRUNE_STALE=1
            shift
            ;;
        --remove-host-listener)
            [[ $# -ge 2 ]] || {
                echo "cleanup.sh: --remove-host-listener requires an exact PID" >&2
                exit 2
            }
            HOST_LISTENER_PID="$2"
            shift 2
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
            echo "cleanup.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$REMOVE_ALL" == "1" || "$PURGE_ALL" == "1" ]]; then
    REMOVE_AGENT_CONTAINER=1
    REMOVE_INFERENCE_CONTAINERS=1
    REMOVE_HOST_BUILD=1
    REMOVE_HOST_SOURCE=1
    REMOVE_HOST_DEPS=1
    REMOVE_MCP_CONFIG=1
    REMOVE_HOST_OLLAMA=1
fi

if [[ "$PURGE_ALL" == "1" ]]; then
    REMOVE_OLLAMA_STATE=1
    REMOVE_MODEL_FILES=1
    REMOVE_SESSION_FILES=1
    PRUNE_STALE=1
fi

if [[ "$REMOVE_AGENT_CONTAINER" == "0"
    && "$REMOVE_INFERENCE_CONTAINERS" == "0"
    && "$REMOVE_HOST_BUILD" == "0"
    && "$REMOVE_HOST_SOURCE" == "0"
    && "$REMOVE_HOST_DEPS" == "0"
    && "$REMOVE_MCP_CONFIG" == "0"
    && "$REMOVE_HOST_OLLAMA" == "0"
    && "$REMOVE_OLLAMA_STATE" == "0"
    && "$REMOVE_MODEL_FILES" == "0"
    && "$REMOVE_SESSION_FILES" == "0"
    && "$PRUNE_STALE" == "0"
    && -z "$HOST_LISTENER_PID" ]]; then
    REMOVE_AGENT_CONTAINER=1
    REMOVE_INFERENCE_CONTAINERS=1
fi

if [[ -z "$CONTAINER_RUNTIME" ]]; then
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_RUNTIME="podman"
    elif command -v docker >/dev/null 2>&1; then
        CONTAINER_RUNTIME="docker"
    fi
fi

container_exists() {
    local name="$1"
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman container exists "$name" >/dev/null 2>&1
    elif [[ "$CONTAINER_RUNTIME" == "docker" ]]; then
        docker container inspect "$name" >/dev/null 2>&1
    else
        return 1
    fi
}

container_running() {
    local name="$1"
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        [[ "$(podman inspect --format '{{.State.Status}}' "$name" 2>/dev/null)" == "running" ]]
    else
        [[ "$(docker inspect --format '{{.State.Status}}' "$name" 2>/dev/null)" == "running" ]]
    fi
}

remove_container() {
    local name="$1"
    if [[ "$DRY_RUN" == "1" ]]; then
        if container_exists "$name"; then
            echo "+ $CONTAINER_RUNTIME stop $name"
            echo "+ $CONTAINER_RUNTIME rm $name"
        else
            echo "+ container absent: $name"
        fi
        return 0
    fi

    if container_exists "$name"; then
        if container_running "$name"; then
            "$CONTAINER_RUNTIME" stop "$name"
        fi
        "$CONTAINER_RUNTIME" rm "$name"
        echo "Removed container: $name"
    else
        echo "Container absent: $name"
    fi
}

in_container() {
    [[ -f /.dockerenv || -f /run/.containerenv ]]
}

run_privileged() {
    if [[ $(id -u) -eq 0 ]]; then
        "$@"
        return
    elif ! command -v sudo >/dev/null 2>&1; then
        echo "Root or sudo is required for this host cleanup." >&2
        return 1
    fi

    local askpass="${SUDO_ASKPASS:-}"
    if [[ -z "$askpass" ]]; then
        local candidate
        for candidate in \
            /usr/bin/ssh-askpass \
            /usr/bin/ssh-askpass-gnome \
            /usr/bin/ksshaskpass \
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
        echo "Host cleanup requires an interactive terminal or an askpass program." >&2
        return 1
    fi
}

remove_host_build_dependencies() {
    if in_container && [[ "$DRY_RUN" != "1" ]]; then
        echo "Refusing host package removal from inside a container." >&2
        return 1
    fi

    local packages=()
    if command -v apt-get >/dev/null 2>&1; then
        packages=(cmake ninja-build pkg-config)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ apt-get remove -y ${packages[*]}"
            echo "+ build-essential is preserved"
            return 0
        fi
        run_privileged apt-get remove -y "${packages[@]}"
        echo "Removed host AGNT build packages: ${packages[*]}"
        echo "Preserved build-essential."
    elif command -v dnf >/dev/null 2>&1; then
        packages=(cmake ninja-build pkgconf-pkg-config)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ dnf remove -y ${packages[*]}"
            echo "+ gcc and gcc-c++ build toolchains are preserved"
            return 0
        fi
        run_privileged dnf remove -y "${packages[@]}"
        echo "Removed host AGNT build packages: ${packages[*]}"
    elif command -v pacman >/dev/null 2>&1; then
        packages=(cmake ninja pkgconf)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ pacman -R --noconfirm ${packages[*]}"
            echo "+ base-devel is preserved"
            return 0
        fi
        run_privileged pacman -R --noconfirm "${packages[@]}"
        echo "Removed host AGNT build packages: ${packages[*]}"
    elif command -v zypper >/dev/null 2>&1; then
        packages=(cmake ninja pkg-config)
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ zypper remove -y ${packages[*]}"
            echo "+ gcc and gcc-c++ build toolchains are preserved"
            return 0
        fi
        run_privileged zypper remove -y "${packages[@]}"
        echo "Removed host AGNT build packages: ${packages[*]}"
    else
        echo "No supported host package manager was detected." >&2
        return 1
    fi
}

remove_mcp_configuration() {
    local repo_config="$AGNT_DIR/config.env"
    local user_config="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"

    for config_file in "$repo_config" "$user_config"; do
        if [[ "$DRY_RUN" == "1" ]]; then
            if [[ -f "$config_file" ]]; then
                echo "+ rm -f -- $config_file"
            else
                echo "+ config absent: $config_file"
            fi
        elif [[ -f "$config_file" ]]; then
            rm -f -- "$config_file"
            echo "Removed AGNT configuration: $config_file"
        else
            echo "AGNT configuration absent: $config_file"
        fi
    done
}

remove_host_listener() {
    local pid="$1"

    if [[ ! "$pid" =~ ^[0-9]+$ ]]; then
        echo "Invalid listener PID: $pid" >&2
        return 1
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "Listener PID is not running: $pid"
        return 0
    fi

    local process_args
    process_args="$(ps -p "$pid" -o args= 2>/dev/null || true)"
    case "$process_args" in
        *llama-server* | *llama.cpp* | *ollama*)
            ;;
        *)
            echo "Refusing to stop PID $pid because its process arguments do not identify llama.cpp or Ollama:" >&2
            echo "  $process_args" >&2
            return 1
            ;;
    esac

    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ kill -TERM $pid"
        echo "+ process: $process_args"
        return 0
    fi

    if kill -TERM "$pid" 2>/dev/null; then
        echo "Sent SIGTERM to AGNT listener PID $pid"
    else
        run_privileged kill -TERM "$pid"
        echo "Sent SIGTERM to AGNT listener PID $pid"
    fi
}

remove_host_ollama() {
    if in_container && [[ "$DRY_RUN" != "1" ]]; then
        echo "Refusing host Ollama removal from inside a container." >&2
        return 1
    fi

    local -a ollama_binaries=(
        /usr/local/bin/ollama
        /usr/bin/ollama
        /opt/ollama/bin/ollama
    )
    local system_unit="/etc/systemd/system/ollama.service"
    local packaged_unit="/lib/systemd/system/ollama.service"
    local user_unit="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ollama.service"

    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ stop ollama systemd or user service when present"
        for path in "$system_unit" "$packaged_unit" "$user_unit" "${ollama_binaries[@]}"; do
            if [[ -e "$path" ]]; then
                echo "+ rm -f -- $path"
            else
                echo "+ absent: $path"
            fi
        done
        echo "+ ~/.ollama model state is preserved"
        return 0
    fi

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet ollama.service 2>/dev/null; then
            run_privileged systemctl disable --now ollama.service
        elif systemctl is-enabled --quiet ollama.service 2>/dev/null; then
            run_privileged systemctl disable ollama.service
        fi
    fi

    for path in "$system_unit" "$packaged_unit" "${ollama_binaries[@]}"; do
        if [[ -e "$path" ]]; then
            run_privileged rm -f -- "$path"
            echo "Removed host Ollama path: $path"
        else
            echo "Host Ollama path absent: $path"
        fi
    done

    if [[ -e "$user_unit" ]]; then
        rm -f -- "$user_unit"
        echo "Removed host Ollama user unit: $user_unit"
    else
        echo "Host Ollama user unit absent: $user_unit"
    fi

    if command -v systemctl >/dev/null 2>&1; then
        run_privileged systemctl daemon-reload
    fi
    echo "Host Ollama model state was preserved."
}

remove_ollama_state() {
    local ollama_state="${HOME}/.ollama"
    local agnt_ollama_models="${AGNT_DIR}/models/ollama"
    local agnt_ollama_cache="${AGNT_DIR}/cache/ollama"
    local agnt_ollama_downloads="${AGNT_DIR}/cache/downloads/ollama"
    local agnt_apt_cache="${AGNT_DIR}/cache/apt"
    local agnt_stale_runtime="${AGNT_DIR}/runtime/ollama"

    for path in "$ollama_state" "$agnt_ollama_models" "$agnt_ollama_cache" "$agnt_ollama_downloads" "$agnt_apt_cache" "$agnt_stale_runtime"; do
        if [[ "$DRY_RUN" == "1" ]]; then
            if [[ -e "$path" ]]; then
                echo "+ rm -rf -- $path"
            else
                echo "+ absent: $path"
            fi
        elif [[ -e "$path" ]]; then
            rm -rf -- "$path"
            echo "Removed Ollama state: $path"
        else
            echo "Ollama state absent: $path"
        fi
    done
}

remove_model_files() {
    local models_dir="${AGNT_DIR}/models"
    if [[ "$DRY_RUN" == "1" ]]; then
        if [[ -e "$models_dir" ]]; then
            echo "+ rm -rf -- $models_dir"
        else
            echo "+ absent: $models_dir"
        fi
    elif [[ -e "$models_dir" ]]; then
        rm -rf -- "$models_dir"
        echo "Removed AGNT model files: $models_dir"
    else
        echo "AGNT model files absent: $models_dir"
    fi
}

remove_session_files() {
    local sessions_dir="${AGNT_DIR}/sessions"
    if [[ "$DRY_RUN" == "1" ]]; then
        if [[ -e "$sessions_dir" ]]; then
            echo "+ rm -rf -- $sessions_dir"
        else
            echo "+ absent: $sessions_dir"
        fi
    elif [[ -e "$sessions_dir" ]]; then
        rm -rf -- "$sessions_dir"
        echo "Removed AGNT session files: $sessions_dir"
    else
        echo "AGNT session files absent: $sessions_dir"
    fi
}

prune_stale_runner_storage() {
    if [[ -z "$CONTAINER_RUNTIME" ]]; then
        echo "No container runtime was detected." >&2
        return 1
    fi

    echo "[cleanup] pruning stale AGNT containers"
    local stale
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        mapfile -t stale < <(
            podman ps -a --format '{{.Names}}' 2>/dev/null \
                | grep -E '^agnt-(dev-tools|llama|ollama|host|vllm)(-|$)' \
                | sort -u
        )
        for stale in "${stale[@]}"; do
            if [[ "$DRY_RUN" == "1" ]]; then
                echo "+ podman rm -f $stale"
            else
                podman rm -f "$stale" >/dev/null 2>&1 || true
                echo "Removed stale AGNT container: $stale"
            fi
        done
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ podman image prune --force"
        else
            podman image prune --force >/dev/null 2>&1 || true
            echo "[cleanup] unused Podman images pruned"
        fi
    else
        mapfile -t stale < <(
            docker ps -a --format '{{.Names}}' 2>/dev/null \
                | grep -E '^agnt-(dev-tools|llama|ollama|host|vllm)(-|$)' \
                | sort -u
        )
        for stale in "${stale[@]}"; do
            if [[ "$DRY_RUN" == "1" ]]; then
                echo "+ docker rm -f $stale"
            else
                docker rm -f "$stale" >/dev/null 2>&1 || true
                echo "Removed stale AGNT container: $stale"
            fi
        done
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "+ docker image prune --force"
        else
            docker image prune --force >/dev/null 2>&1 || true
            echo "[cleanup] unused Docker images pruned"
        fi
    fi
}

if [[ "$REMOVE_AGENT_CONTAINER" == "1" && -n "$CONTAINER_RUNTIME" ]]; then
    echo "[cleanup] containers"
    remove_container "agnt-dev-tools"
    remove_container "agnt-host"
    remove_container "agnt-llama"
    remove_container "agnt-ollama"
    remove_container "agnt-vllm"
fi

if [[ "$REMOVE_INFERENCE_CONTAINERS" == "1"
    && "$REMOVE_AGENT_CONTAINER" != "1"
    && -n "$CONTAINER_RUNTIME" ]]; then
    remove_container "agnt-host"
    remove_container "agnt-llama"
    remove_container "agnt-ollama"
    remove_container "agnt-vllm"
fi

if [[ "$REMOVE_HOST_DEPS" == "1" ]]; then
    echo "[cleanup] host build dependencies"
    remove_host_build_dependencies
fi

if [[ "$REMOVE_MCP_CONFIG" == "1" ]]; then
    echo "[cleanup] AGNT configuration"
    remove_mcp_configuration
fi

if [[ "$REMOVE_HOST_OLLAMA" == "1" ]]; then
    echo "[cleanup] host Ollama"
    remove_host_ollama
fi

if [[ "$REMOVE_OLLAMA_STATE" == "1" ]]; then
    echo "[cleanup] Ollama state"
    remove_ollama_state
fi

if [[ "$REMOVE_MODEL_FILES" == "1" ]]; then
    echo "[cleanup] model files"
    remove_model_files
fi

if [[ "$REMOVE_SESSION_FILES" == "1" ]]; then
    echo "[cleanup] session files"
    remove_session_files
fi

if [[ "$PRUNE_STALE" == "1" ]]; then
    prune_stale_runner_storage
fi

if [[ -n "$HOST_LISTENER_PID" ]]; then
    remove_host_listener "$HOST_LISTENER_PID"
fi

if [[ "$REMOVE_HOST_BUILD" == "1" ]]; then
    echo "[cleanup] llama.cpp build"
    local_build="$AGNT_DIR/llama.cpp/build"
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ rm -rf -- $local_build"
    elif [[ -d "$local_build" ]]; then
        rm -rf -- "$local_build"
        echo "Removed host llama.cpp build directory: $local_build"
    else
        echo "Host llama.cpp build directory absent: $local_build"
    fi
fi

if [[ "$REMOVE_HOST_SOURCE" == "1" ]]; then
    echo "[cleanup] llama.cpp source"
    local_source="$AGNT_DIR/llama.cpp"
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ rm -rf -- $local_source"
    elif [[ -d "$local_source/.git" ]]; then
        rm -rf -- "$local_source"
        echo "Removed host llama.cpp source checkout: $local_source"
    else
        echo "Host llama.cpp source checkout absent or unverified: $local_source"
    fi
fi

if [[ "$REMOVE_HOST_BUILD" == "1" || "$REMOVE_HOST_SOURCE" == "1" ]]; then
    if [[ "$REMOVE_MODEL_FILES" != "1" && "$REMOVE_SESSION_FILES" != "1" ]]; then
        echo "Model files and session files were not removed."
    fi
fi

if [[ "$REMOVE_MODEL_FILES" == "1" || "$REMOVE_SESSION_FILES" == "1" || "$REMOVE_OLLAMA_STATE" == "1" ]]; then
    if [[ "$DRY_RUN" != "1" ]]; then
        echo "[cleanup] Explicit state removal complete."
    fi
elif [[ "$REMOVE_ALL" == "1" || "$PURGE_ALL" == "1" ]]; then
    echo "[cleanup] Model, session and Ollama state retained unless explicit state options were supplied."
fi
