#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"

usage() {
    cat <<EOF
Usage: cleanup.sh [options]

Remove only known AGNT containers and optional host build artefacts.

Options:
  --container-runtime podman|docker
  --remove-agent-container
  --remove-inference-containers
  --remove-host-build
  --remove-host-source
  --dry-run
  -h, --help

This script does not remove model files or session files.
It does not stop arbitrary host processes.

Run --dry-run first.
EOF
}

CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
REMOVE_AGENT_CONTAINER=0
REMOVE_INFERENCE_CONTAINERS=0
REMOVE_HOST_BUILD=0
REMOVE_HOST_SOURCE=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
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

if [[ "$REMOVE_AGENT_CONTAINER" == "0" &&
    "$REMOVE_INFERENCE_CONTAINERS" == "0" &&
    "$REMOVE_HOST_BUILD" == "0" &&
    "$REMOVE_HOST_SOURCE" == "0" ]]; then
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

if [[ "$REMOVE_AGENT_CONTAINER" == "1" && -n "$CONTAINER_RUNTIME" ]]; then
    remove_container "agnt-dev-tools"
fi

if [[ "$REMOVE_INFERENCE_CONTAINERS" == "1" && -n "$CONTAINER_RUNTIME" ]]; then
    remove_container "agnt-llama"
    remove_container "agnt-ollama"
fi

if [[ "$REMOVE_HOST_BUILD" == "1" ]]; then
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
    echo "Model files and session files were not removed."
fi
