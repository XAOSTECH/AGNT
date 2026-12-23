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
Usage: containerise.sh [options]

Run AGNT in an existing local dev-tools container image.

Options:
  --runtime llama|ollama|openai
  --api-url URL
  --model NAME
  --workspace PATH
  --container-runtime podman|docker
  --container-image IMAGE
  --container-name NAME
  --pull-image
  --recreate
  --start-only
  --smoke
  --smoke-agent
  --check
  --dry-run
  -h, --help

The launcher creates a workspace or host-runner container from an existing
dev-tools image. It bind-mounts only AGNT scripts, the workspace and session
directory. The host runner can use llama.cpp source and models through the
dedicated run_inference_container.sh launcher.

The launcher does not pull an image unless --pull-image is explicitly supplied.
EOF
}

RUNTIME="${AGNT_RUNTIME:-llama}"
API_URL="${AGNT_API_URL:-}"
MODEL="${AGNT_MODEL_NAME:-${AGNT_MODEL:-${AGNT_OLLAMA_MODEL:-}}}"
WORKSPACE="${AGNT_WORKSPACE:-$(cd -- "$SCRIPT_DIR/.." 2>/dev/null && pwd -P || pwd -P)}"
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
CONTAINER_NAME="${AGNT_CONTAINER_NAME:-agnt-dev-tools}"
SESSIONS_DIR="${AGNT_SESSIONS_DIR:-$AGNT_DIR/sessions}"
PULL_IMAGE=0
RECREATE=0
START_ONLY=0
SMOKE=0
SMOKE_AGENT=0
CHECK_ONLY=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --runtime requires llama, ollama or openai" >&2
                exit 2
            }
            RUNTIME="$2"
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
        --model)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --model requires a model name" >&2
                exit 2
            }
            MODEL="$2"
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
        --container-name)
            [[ $# -ge 2 ]] || {
                echo "containerise.sh: --container-name requires a name" >&2
                exit 2
            }
            CONTAINER_NAME="$2"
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
        --start-only)
            START_ONLY=1
            shift
            ;;
        --smoke)
            SMOKE=1
            shift
            ;;
        --smoke-agent)
            SMOKE=1
            SMOKE_AGENT=1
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
    else
        echo "Neither Podman nor Docker was found." >&2
        exit 1
    fi
elif ! command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1; then
    if [[ "$DRY_RUN" == "1" ]]; then
        :
    else
        echo "Container runtime was not found: $CONTAINER_RUNTIME" >&2
        exit 1
    fi
fi

if [[ ! -d "$WORKSPACE" ]]; then
    echo "Workspace not found: $WORKSPACE" >&2
    exit 2
fi
WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

image_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman image exists "$CONTAINER_IMAGE" >/dev/null 2>&1
    else
        docker image inspect "$CONTAINER_IMAGE" >/dev/null 2>&1
    fi
}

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

if [[ "$RUNTIME" == "llama" ]]; then
    if [[ -z "$API_URL" ]]; then
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            API_URL="http://host.containers.internal:9931/v1/chat/completions"
        else
            API_URL="http://host.docker.internal:9931/v1/chat/completions"
        fi
    fi
elif [[ "$RUNTIME" == "ollama" ]]; then
    if [[ -z "$API_URL" ]]; then
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            API_URL="http://host.containers.internal:11434/v1/chat/completions"
        else
            API_URL="http://host.docker.internal:11434/v1/chat/completions"
        fi
    fi
fi

if [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" ]]; then
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        API_URL="${API_URL/127.0.0.1/host.containers.internal}"
        API_URL="${API_URL/localhost/host.containers.internal}"
    else
        API_URL="${API_URL/127.0.0.1/host.docker.internal}"
        API_URL="${API_URL/localhost/host.docker.internal}"
    fi
fi

if [[ "$RUNTIME" == "openai" && -z "$API_URL" ]]; then
    echo "OpenAI-compatible runtime requires --api-url." >&2
    exit 2
fi

echo "AGNT directory: $AGNT_DIR"
echo "Runtime: $RUNTIME"
echo "API URL: $API_URL"
echo "Workspace: $WORKSPACE"
echo "Container runtime: $CONTAINER_RUNTIME"
echo "Container image: $CONTAINER_IMAGE"
echo "Container name: $CONTAINER_NAME"

if [[ "$PULL_IMAGE" == "1" ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ $CONTAINER_RUNTIME pull $CONTAINER_IMAGE"
    else
        echo "Pulling explicitly requested container image: $CONTAINER_IMAGE"
        "$CONTAINER_RUNTIME" pull "$CONTAINER_IMAGE"
    fi
fi

if [[ "$PULL_IMAGE" != "1" && "$DRY_RUN" != "1" ]] && ! image_exists; then
    if [[ -t 0 ]]; then
        echo "The dev-tools category image is not available locally:"
        echo "  $CONTAINER_IMAGE"
        echo "  1) Reuse or create it with dev-control"
        echo "  2) Use host setup instead"
        echo "  3) Cancel"
        read -r -p "Fallback [1]: " fallback_choice
        case "${fallback_choice:-1}" in
            1)
                echo "Create the dev-tools image with dev-control:"
                echo "  dc-contain --base --dev-tools --defaults"
                echo "  dc-contain --img --dev-tools"
                exit 0
                ;;
            2)
                echo "Use the host fallback:"
                echo "  ./install.sh --interactive --mode host"
                echo "WARNING: host mode changes host packages or services."
                echo "Undo host build cleanup with: ./cleanup.sh --remove-host-deps --remove-mcp-config"
                exit 0
                ;;
            *)
                echo "Container setup cancelled."
                exit 0
                ;;
        esac
    fi
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    if image_exists; then
        echo "Image: locally available"
    else
        echo "Image: not found locally"
        exit 1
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
    exit 0
fi

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ image check: $CONTAINER_IMAGE"
    echo "+ bind: $AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro"
    echo "+ bind: $AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro"
    echo "+ bind: $WORKSPACE:/workspaces/AGNT:rw"
    echo "+ bind: $SESSIONS_DIR:/opt/agnt/sessions:rw"
    echo "+ environment: AGNT_RUNTIME=$RUNTIME AGNT_API_URL=$API_URL"
    exit 0
fi

mkdir -p -- "$SESSIONS_DIR" 2>/dev/null || {
    echo "Cannot prepare sessions directory: $SESSIONS_DIR" >&2
    exit 1
}

if ! image_exists; then
    echo "The requested image is not available locally: $CONTAINER_IMAGE" >&2
    echo "Reuse an existing dev-tools image or pass --pull-image explicitly." >&2
    echo "No image was pulled automatically." >&2
    exit 1
fi

if [[ "$RECREATE" == "1" ]] && container_exists; then
    echo "Recreating container $CONTAINER_NAME"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if container_exists; then
    if container_running; then
        echo "Container is already running: $CONTAINER_NAME"
    else
        echo "Starting existing container: $CONTAINER_NAME"
        "$CONTAINER_RUNTIME" start "$CONTAINER_NAME"
    fi
elif [[ "$START_ONLY" == "1" ]]; then
    echo "Container does not exist: $CONTAINER_NAME" >&2
    exit 1
else
    echo "Creating container: $CONTAINER_NAME"

    local_args=()
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        local_args+=(
            --pull=never
            --userns=keep-id
            --add-host=host.containers.internal:host-gateway
        )
    else
        local_args+=(
            --add-host=host.docker.internal:host-gateway
        )
    fi

    bind_args=()
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args+=(
            -v "$AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro,Z"
            -v "$AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro,Z"
            -v "$WORKSPACE:/workspaces/AGNT:rw,Z"
            -v "$SESSIONS_DIR:/opt/agnt/sessions:rw,Z"
            -v "dev-tools-agnt--vscode-server:/home/dev-tools/.vscode-server:rw,Z"
            -v "dev-tools-agnt--cache:/home/dev-tools/.cache:rw,Z"
        )
    else
        bind_args+=(
            -v "$AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro"
            -v "$AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro"
            -v "$WORKSPACE:/workspaces/AGNT:rw"
            -v "$SESSIONS_DIR:/opt/agnt/sessions:rw"
            -v "dev-tools-agnt--vscode-server:/home/dev-tools/.vscode-server:rw"
            -v "dev-tools-agnt--cache:/home/dev-tools/.cache:rw"
        )
    fi

    "$CONTAINER_RUNTIME" run -d \
        --name "$CONTAINER_NAME" \
        --init \
        --hostname "$CONTAINER_NAME" \
        "${local_args[@]}" \
        "${bind_args[@]}" \
        --env AGNT_DIR=/opt/agnt \
        --env AGNT_MCP_SERVER=/opt/agnt/mcp_server.sh \
        --env AGNT_WORKSPACE=/workspaces/AGNT \
        --env AGNT_SESSIONS_DIR=/opt/agnt/sessions \
        --env AGNT_APPROVAL_MODE=ask \
        --env AGNT_ALLOW_SUBAGENTS=1 \
        --env AGNT_RUNTIME="$RUNTIME" \
        --env AGNT_API_URL="$API_URL" \
        --env LLAMA_API_URL="$API_URL" \
        "$CONTAINER_IMAGE" \
        tail -f /dev/null
fi

if [[ "$SMOKE" == "1" ]]; then
    echo "Running container endpoint smoke test"
    if [[ "$RUNTIME" == "llama" ]]; then
        LLAMA_BASE="${API_URL%/v1/chat/completions}"
        "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" curl -fsS --max-time 15 "$LLAMA_BASE/health"
    elif [[ "$RUNTIME" == "ollama" ]]; then
        OLLAMA_BASE="${API_URL%/v1/chat/completions}"
        "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" curl -fsS --max-time 15 "$OLLAMA_BASE/api/tags"
    else
        echo "OpenAI-compatible smoke test requires an explicit endpoint check."
        "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" sh -c 'curl --version >/dev/null'
    fi

    if [[ "$SMOKE_AGENT" == "1" ]]; then
        echo "Running container AGNT smoke turn"
        agent_args=(--env AGNT_RESULT_ONLY=1)
        agent_args+=(--env AGNT_API_URL="$API_URL")
        agent_args+=(--env AGNT_APPROVAL_MODE=deny)
        agent_args+=(--env AGNT_ALLOW_SUBAGENTS=0)
        agent_args+=(--env AGNT_SESSIONS_DIR=/opt/agnt/sessions)
        if [[ -n "$MODEL" ]]; then
            agent_args+=(--env AGNT_MODEL_NAME="$MODEL")
        fi
        "$CONTAINER_RUNTIME" exec \
            "${agent_args[@]}" \
            "$CONTAINER_NAME" \
            /opt/agnt/agent.sh \
            --session container-smoke \
            --workspace /workspaces/AGNT \
            --result-only \
            "Reply exactly: CONTAINER_OK"
    fi
fi

echo "Container ready: $CONTAINER_NAME"
echo "Enter the container:"
echo "  $CONTAINER_RUNTIME exec -it $CONTAINER_NAME bash"
