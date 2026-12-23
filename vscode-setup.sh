#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
fi
AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"
if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi

usage() {
    cat <<EOF
Usage: vscode-setup.sh [options]

Create VS Code MCP and Chat model configuration for AGNT.

Options:
  --workspace PATH
  --chat-url URL
  --model NAME
  --context-window COUNT
  --chat-models-file PATH
  --chat-model-name NAME
  --dry-run
  -h, --help

The script writes:
  <workspace>/.mcp.json
  <VS Code user directory>/chatLanguageModels.json

It uses 127.0.0.1 on the host and host.containers.internal in a container.
The Ollama API key field is a non-secret dummy value because Ollama ignores auth.
EOF
}

WORKSPACE="${AGNT_WORKSPACE:-$(cd -- "$SCRIPT_DIR/.." 2>/dev/null && pwd -P || pwd -P)}"
MODEL="${AGNT_OLLAMA_MODEL:-mistral}"
CONTEXT_WINDOW="${AGNT_CHAT_CONTEXT_WINDOW:-32768}"
CHAT_MODEL_NAME="${AGNT_CHAT_MODEL_NAME:-AGNT Ollama $MODEL}"
CHAT_MODELS_FILE="${AGNT_CHAT_MODELS_FILE:-}"
CHAT_URL="${AGNT_CHAT_URL:-}"
DRY_RUN=0

in_container() {
    [[ -f /.dockerenv || -f /run/.containerenv ]]
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --chat-url)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --chat-url requires a URL" >&2
                exit 2
            }
            CHAT_URL="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --model requires a model name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --context-window)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --context-window requires a number" >&2
                exit 2
            }
            CONTEXT_WINDOW="$2"
            shift 2
            ;;
        --chat-models-file)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --chat-models-file requires a path" >&2
                exit 2
            }
            CHAT_MODELS_FILE="$2"
            shift 2
            ;;
        --chat-model-name)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --chat-model-name requires a name" >&2
                exit 2
            }
            CHAT_MODEL_NAME="$2"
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
            echo "vscode-setup.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ ! -d "$WORKSPACE" ]]; then
    echo "vscode-setup.sh: workspace not found: $WORKSPACE" >&2
    exit 2
fi
WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

if ! in_container; then
    cat >&2 <<'EOF'
[vscode-setup] This script must run inside the PRC devcontainer.
Open a VS Code terminal (already inside the devcontainer) and run:
  bash /workspaces/PRC/AGNT/vscode-setup.sh [options]
EOF
    exit 1
fi

if [[ -z "$CHAT_URL" ]]; then
    CHAT_URL="http://host.containers.internal:11434/v1/chat/completions"
fi

if [[ -z "$CHAT_MODELS_FILE" ]]; then
    CHAT_MODELS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/chatLanguageModels.json"
fi

MCP_FILE="$WORKSPACE/.mcp.json"

echo "VS Code workspace: $WORKSPACE"
echo "Chat endpoint: $CHAT_URL"
echo "Chat model: $CHAT_MODEL_NAME ($MODEL)"
echo "MCP config: $MCP_FILE"
echo "Chat models: $CHAT_MODELS_FILE"

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ write MCP config"
    echo "+ merge Chat model provider"
    exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "vscode-setup.sh: jq is required." >&2
    exit 1
fi

mkdir -p -- "$(dirname -- "$CHAT_MODELS_FILE")" "$WORKSPACE"

if [[ -f "$CHAT_MODELS_FILE" ]]; then
    cp -- "$CHAT_MODELS_FILE" "$CHAT_MODELS_FILE.bak"
    if ! jq -e 'type == "array"' "$CHAT_MODELS_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing chatLanguageModels.json is not a JSON array." >&2
        echo "Backed up at $CHAT_MODELS_FILE.bak" >&2
        exit 1
    fi
fi

jq -n \
    --arg name "AGNT Ollama" \
    --arg model "$MODEL" \
    --arg model_name "$CHAT_MODEL_NAME" \
    --arg url "$CHAT_URL" \
    --argjson context "$CONTEXT_WINDOW" \
    '[
      {
        name:$name,
        vendor:"customendpoint",
        apiKey:"ollama",
        apiType:"chat-completions",
        models:[
          {
            id:$model,
            name:$model_name,
            url:$url,
            apiType:"chat-completions",
            toolCalling:true,
            vision:false,
            contextWindow:$context,
            maxOutputTokens:4096
          }
        ]
      }
    ]' >"$CHAT_MODELS_FILE.agnt-template"

if [[ -f "$CHAT_MODELS_FILE" ]]; then
    jq -n \
        --slurpfile current "$CHAT_MODELS_FILE" \
        --slurpfile agnt "$CHAT_MODELS_FILE.agnt-template" \
        '$current[0] | map(select(.name != "AGNT Ollama")) + $agnt[0]' \
        >"$CHAT_MODELS_FILE.tmp"
    mv -- "$CHAT_MODELS_FILE.tmp" "$CHAT_MODELS_FILE"
else
    mv -- "$CHAT_MODELS_FILE.agnt-template" "$CHAT_MODELS_FILE"
fi
rm -f -- "$CHAT_MODELS_FILE.agnt-template"

jq -n \
    --arg workspace "$WORKSPACE" \
    --arg mcp_server "$AGNT_DIR/mcp_server.sh" \
    --arg api_url "$CHAT_URL" \
    --arg model "$MODEL" \
    '{
      mcpServers:{
        agnt:{
          type:"stdio",
          command:"/bin/bash",
          args:["--noprofile","--norc",$mcp_server],
          cwd:$workspace,
          env:{
            AGNT_WORKSPACE:$workspace,
            AGNT_APPROVAL_MODE:"ask",
            AGNT_RUNTIME:"ollama",
            AGNT_API_URL:$api_url,
            AGNT_MODEL_NAME:$model,
            AGNT_OLLAMA_MODEL:$model
          },
          tools:["*"]
        }
      }
    }' >"$MCP_FILE.tmp"
mv -- "$MCP_FILE.tmp" "$MCP_FILE"

echo
echo "VS Code setup complete."
echo "1. Run Developer: Reload Window."
echo "2. Open Chat, select Manage Language Models."
echo "3. Select AGNT Ollama -> $CHAT_MODEL_NAME."
