#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
WORKSPACE="${AGNT_WORKSPACE:-$PWD}"
CHAT_URL="${AGNT_CHAT_URL:-}"
MODEL="${AGNT_OLLAMA_MODEL:-mistral}"
MODELS="${AGNT_OLLAMA_MODELS:-}"
CONTEXT_WINDOW="${AGNT_CHAT_CONTEXT_WINDOW:-32768}"
EXTRA_ARGS=()

usage() {
    cat <<EOF
Usage: vscode-host-setup.sh [options]

Run AGNT VS Code setup from the host and forward it into the project devcontainer.
This is a host wrapper only; it never starts Ollama or installs a host runtime.

Options:
  --workspace PATH
  --chat-url URL
  --model NAME
  --models NAME[,NAME...]
  --context-window COUNT
  --chat-models-file PATH
  --ollama-extension-only
  --customendpoint-fallback
  --check
  --dry-run
  -h, --help

Environment:
  AGNT_CONTAINER_RUNTIME  podman or docker
  AGNT_CHAT_URL           Ollama Chat Completions URL
EOF
}

CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"

detect_container_runtime() {
    if [[ -n "$CONTAINER_RUNTIME" ]] \
        && command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1; then
        printf '%s\n' "$CONTAINER_RUNTIME"
    elif command -v podman >/dev/null 2>&1; then
        printf 'podman\n'
    elif command -v docker >/dev/null 2>&1; then
        printf 'docker\n'
    fi
}

find_project_container() {
    local runtime="$1"
    local workspace="$2"
    local name
    local label

    local -a names=()
    mapfile -t names < <("$runtime" ps --format '{{.Names}}' 2>/dev/null)
    for name in "${names[@]}"; do
        label="$("$runtime" inspect "$name" 2>/dev/null \
            | jq -r '
                (.[0].Config.Labels // {}) as $labels
                | $labels["devcontainer.local_folder"]
                  // $labels["com.visualstudio.code.devcontainers.workspaceMountSource"]
                  // ""
            ' 2>/dev/null)" || true
        if [[ "$label" == "$workspace" || "$label" == *"$workspace"* ]]; then
            printf '%s\n' "$name"
            return 0
        fi

        local destination
        destination="$("$runtime" inspect "$name" 2>/dev/null \
            | jq -r --arg workspace "$workspace" '
                (.[0].Mounts // [])
                | map(select(
                    ((.Source // "") == $workspace)
                    or ((.Source // "") | startswith($workspace + "/"))
                  ))
                | .[0].Destination // ""
            ' 2>/dev/null)" || true
        if [[ -n "$destination" ]]; then
            printf '%s\t%s\n' "$name" "$destination"
            return 0
        fi
    done
    return 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --chat-url)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --chat-url requires a URL" >&2
                exit 2
            }
            CHAT_URL="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --model requires a name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --models)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --models requires a comma-separated list" >&2
                exit 2
            }
            MODELS="${2//,/ }"
            shift 2
            ;;
        --context-window)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --context-window requires a count" >&2
                exit 2
            }
            CONTEXT_WINDOW="$2"
            shift 2
            ;;
        --chat-models-file)
            [[ $# -ge 2 ]] || {
                echo "vscode-host-setup.sh: --chat-models-file requires a path" >&2
                exit 2
            }
            EXTRA_ARGS+=(--chat-models-file "$2")
            shift 2
            ;;
        --ollama-extension-only)
            EXTRA_ARGS+=(--ollama-extension-only)
            shift
            ;;
        --customendpoint-fallback)
            EXTRA_ARGS+=(--customendpoint-fallback)
            shift
            ;;
        --check)
            EXTRA_ARGS+=(--check)
            shift
            ;;
        --dry-run)
            EXTRA_ARGS+=(--dry-run)
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "vscode-host-setup.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

WORKSPACE="$(cd -- "$WORKSPACE" 2>/dev/null && pwd -P)" || {
    echo "vscode-host-setup.sh: workspace not found: $WORKSPACE" >&2
    exit 2
}

CONTAINER_RUNTIME="$(detect_container_runtime)"
if [[ -z "$CONTAINER_RUNTIME" ]]; then
    echo "vscode-host-setup.sh: Podman or Docker is required to find the project devcontainer." >&2
    exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
    echo "vscode-host-setup.sh: jq is required to inspect containers." >&2
    exit 1
fi

FOUND="$(find_project_container "$CONTAINER_RUNTIME" "$WORKSPACE" || true)"
CONTAINER_NAME="${FOUND%%$'\t'*}"
CONTAINER_WORKSPACE="${FOUND#*$'\t'}"
if [[ "$CONTAINER_WORKSPACE" == "$FOUND" ]]; then
    CONTAINER_WORKSPACE="$WORKSPACE"
fi

if [[ -z "$CONTAINER_NAME" ]]; then
    echo "vscode-host-setup.sh: no running devcontainer found for $WORKSPACE." >&2
    echo "Open the workspace in a VS Code devcontainer, or run setup inside that container." >&2
    exit 1
fi

if [[ -z "$CHAT_URL" ]]; then
    CHAT_URL="http://agnt-host:11434/v1/chat/completions"
fi

echo "VS Code workspace: $WORKSPACE"
echo "Project devcontainer: $CONTAINER_NAME"
echo "Container workspace: $CONTAINER_WORKSPACE"
echo "Chat endpoint: $CHAT_URL"

CONTAINER_SETUP="/opt/agnt/vscode-setup.sh"
if ! "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -f "$CONTAINER_SETUP" >/dev/null 2>&1; then
    CONTAINER_SETUP="/tmp/agnt-host-managed/vscode-setup.sh"
    CONTAINER_MCP="/tmp/agnt-host-managed/mcp_server.sh"
    "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" mkdir -p /tmp/agnt-host-managed >/dev/null
    "$CONTAINER_RUNTIME" cp "$AGNT_DIR/vscode-setup.sh" "$CONTAINER_NAME:$CONTAINER_SETUP"
    "$CONTAINER_RUNTIME" cp "$AGNT_DIR/mcp_server.sh" "$CONTAINER_NAME:$CONTAINER_MCP"
fi

"$CONTAINER_RUNTIME" exec \
    --env AGNT_WORKSPACE="$CONTAINER_WORKSPACE" \
    --env AGNT_CHAT_URL="$CHAT_URL" \
    --env AGNT_OLLAMA_MODEL="$MODEL" \
    --env AGNT_OLLAMA_MODELS="${MODELS:-$MODEL}" \
    --env AGNT_CHAT_CONTEXT_WINDOW="$CONTEXT_WINDOW" \
    "$CONTAINER_NAME" \
    bash "$CONTAINER_SETUP" \
    --workspace "$CONTAINER_WORKSPACE" \
    --chat-url "$CHAT_URL" \
    --model "$MODEL" \
    --models "${MODELS:-$MODEL}" \
    --context-window "$CONTEXT_WINDOW" \
    "${EXTRA_ARGS[@]}"
