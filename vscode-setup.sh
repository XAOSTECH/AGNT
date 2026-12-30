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
  --models NAME[,NAME...]   comma-separated list of models to register (default: AGNT_OLLAMA_MODELS)
  --context-window COUNT
  --chat-models-file PATH
  --chat-model-name NAME
  --approval-mode ask|allow|deny
  --allow-unsupported-tools
  --print-mounts
  --print-chat-model
  --print-models-json       print the chatLanguageModels JSON block to stdout without writing files
  --print-models-block      print one provider object, without the outer [] array
  --ollama-extension-only   remove AGNT customendpoint entries and prefer Ollama.ollama
  --customendpoint-fallback add and maintain AGNT customendpoint entries
  --check
  --dry-run
  -h, --help

The script writes:
  <workspace>/.mcp.json
  <workspace>/.github/copilot-instructions.md
  <workspace>/.github/agents/agnt.agent.md
  <VS Code user directory>/chatLanguageModels.json

After writing, it prints the generated models JSON block so you can inspect or copy it.
Run --print-models-json at any time to regenerate the display without touching files.

The Ollama API key field is a non-secret dummy value because Ollama ignores auth.
For Ollama models, setup rejects models whose /api/show metadata does not advertise tools.
Use --allow-unsupported-tools only for a chat-only endpoint.
EOF
}

WORKSPACE="${AGNT_WORKSPACE:-$PWD}"
if [[ "${AGNT_SPLIT_INFERENCE:-0}" == "1" && -n "${AGNT_OLLAMA_SPLIT_MODEL:-}" ]]; then
    MODEL="${AGNT_OLLAMA_SPLIT_MODEL}"
else
    MODEL="${AGNT_OLLAMA_MODEL:-mistral}"
fi
# Comma- or space-separated list of all models to register.
# AGNT_OLLAMA_MODELS overrides if set; otherwise defaults to the single MODEL.
MODELS_LIST="${AGNT_OLLAMA_MODELS:-$MODEL}"
if [[ "${AGNT_SPLIT_INFERENCE:-0}" == "1" && -z "${AGNT_CHAT_CONTEXT_WINDOW:-}" ]]; then
    CONTEXT_WINDOW="${AGNT_SPLIT_CTX_SIZE:-8192}"
else
    CONTEXT_WINDOW="${AGNT_CHAT_CONTEXT_WINDOW:-32768}"
fi
CHAT_MODEL_NAME="${AGNT_CHAT_MODEL_NAME:-AGNT Ollama $MODEL}"
CHAT_MODELS_FILE="${AGNT_CHAT_MODELS_FILE:-}"
CHAT_URL="${AGNT_CHAT_URL:-}"
APPROVAL_MODE="${AGNT_VSCODE_APPROVAL_MODE:-allow}"
ALLOW_UNSUPPORTED_TOOLS="${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}"
CHECK_ONLY=0
PRINT_MOUNTS=0
PRINT_CHAT_MODEL=0
PRINT_MODELS_JSON=0
PRINT_MODELS_BLOCK=0
OLLAMA_EXTENSION_ONLY="${AGNT_VSCODE_OLLAMA_EXTENSION_ONLY:-1}"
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
            MODELS_LIST="$2"
            shift 2
            ;;
        --models)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --models requires a comma-separated list" >&2
                exit 2
            }
            MODELS_LIST="${2//,/ }"
            MODEL="${MODELS_LIST%% *}"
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
        --approval-mode)
            [[ $# -ge 2 ]] || {
                echo "vscode-setup.sh: --approval-mode requires ask, allow or deny" >&2
                exit 2
            }
            APPROVAL_MODE="$2"
            shift 2
            ;;
        --allow-unsupported-tools)
            ALLOW_UNSUPPORTED_TOOLS=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --print-mounts)
            PRINT_MOUNTS=1
            shift
            ;;
        --print-chat-model)
            PRINT_CHAT_MODEL=1
            shift
            ;;
        --print-models-json)
            PRINT_MODELS_JSON=1
            shift
            ;;
        --print-models-block)
            PRINT_MODELS_BLOCK=1
            shift
            ;;
        --ollama-extension-only)
            OLLAMA_EXTENSION_ONLY=1
            shift
            ;;
        --customendpoint-fallback)
            OLLAMA_EXTENSION_ONLY=0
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
            echo "vscode-setup.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$PRINT_MOUNTS" == "1" ]]; then
    cat <<EOF
{
  "runArgs": [
    "--network=agnt",
    "--add-host=host.containers.internal:host-gateway",
    "--add-host=host.docker.internal:host-gateway"
  ],
  "mounts": [
    "source=\${localEnv:AGNT_DIR}/agent.sh,target=/opt/agnt/agent.sh,type=bind,readonly",
    "source=\${localEnv:AGNT_DIR}/mcp_server.sh,target=/opt/agnt/mcp_server.sh,type=bind,readonly",
    "source=\${localEnv:AGNT_DIR}/vscode-setup.sh,target=/opt/agnt/vscode-setup.sh,type=bind,readonly",
    "source=\${localEnv:AGNT_DIR}/sessions,target=/opt/agnt/sessions,type=bind"
  ],
  "containerEnv": {
    "AGNT_DIR": "/opt/agnt",
    "AGNT_RUNTIME": "ollama",
    "AGNT_API_URL": "http://agnt-host:11434/v1/chat/completions",
    "AGNT_MODEL_NAME": "mistral",
    "AGNT_OLLAMA_MODEL": "mistral",
    "AGNT_VSCODE_APPROVAL_MODE": "allow",
    "AGNT_ALLOW_UNSUPPORTED_TOOLS": "0"
  },
  "customizations": {
    "vscode": {
      "settings": {
        "chat.agentHost.byokModels.enabled": true,
        "chat.agentHost.byokModels.directEndpoints.enabled": true,
        "ollama.endpoint": "http://agnt-host:11434"
      },
      "extensions": [
        "Ollama.ollama",
        "GitHub.copilot-chat"
      ]
    }
  }
}
EOF
    exit 0
fi

if [[ "$PRINT_CHAT_MODEL" == "1" ]]; then
    jq -n \
        --arg name "AGNT Ollama" \
        --arg model "${MODEL:-mistral}" \
        --arg model_name "${CHAT_MODEL_NAME:-AGNT Ollama mistral}" \
        --arg url "${CHAT_URL:-http://agnt-host:11434/v1/chat/completions}" \
        --argjson context "${CONTEXT_WINDOW:-32768}" \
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
                toolCalling:true,
                vision:false,
                contextWindow:$context,
                editTools:["find-replace","multi-find-replace","apply-patch","code-rewrite"],
                maxOutputTokens:4096
              }
            ]
          }
        ]'
    exit 0
fi

# generate_models_json  url  models_list  base_context
# Builds a single "AGNT Ollama" customendpoint provider entry with one models[]
# element per model in models_list (space-separated).  Applies per-model context
# and naming.  Writes to stdout.
generate_models_json() {
    local chat_url="$1"
    local models_list="$2"
    local base_ctx="${3:-32768}"
    local split_on="${AGNT_SPLIT_INFERENCE:-0}"
    local split_ctx="${AGNT_SPLIT_CTX_SIZE:-8192}"
    local split_derived="${AGNT_OLLAMA_SPLIT_MODEL:-}"
    # When split mode is on, non-split models keep the full context window.
    local full_ctx="${AGNT_CHAT_CONTEXT_WINDOW:-32768}"
    [[ "$full_ctx" -lt 1024 ]] && full_ctx=32768

    local models_array="[]"
    for m in $models_list; do
        local ctx
        if [[ "$split_on" == "1" && -n "$split_derived" ]]; then
            if [[ "$m" == "$split_derived" ]]; then
                ctx="$split_ctx"
            else
                ctx="$full_ctx"
            fi
        else
            ctx="$base_ctx"
        fi
        local display_name="AGNT Ollama $m"
        models_array="$(jq -n \
            --argjson arr "$models_array" \
            --arg id "$m" \
            --arg name "$display_name" \
            --arg url "$chat_url" \
            --argjson ctx "$ctx" \
            '$arr + [{
                id: $id,
                name: $name,
                url: $url,
                toolCalling: true,
                vision: false,
                contextWindow: $ctx,
                editTools: ["find-replace","multi-find-replace","apply-patch","code-rewrite"],
                maxOutputTokens: 4096
            }]')"
    done

    jq -n \
        --argjson models "$models_array" \
        '[{
            name: "AGNT Ollama",
            vendor: "customendpoint",
            apiKey: "ollama",
            apiType: "chat-completions",
            models: $models
        }]'
}

if [[ "$PRINT_MODELS_JSON" == "1" ]]; then
    if ! command -v jq >/dev/null 2>&1; then
        echo "vscode-setup.sh: jq is required." >&2
        exit 1
    fi
    if [[ "$OLLAMA_EXTENSION_ONLY" == "1" ]]; then
        jq -n '[]'
    else
        _url="${CHAT_URL:-http://agnt-host:11434/v1/chat/completions}"
        generate_models_json "$_url" "$MODELS_LIST" "$CONTEXT_WINDOW"
    fi
    exit 0
fi

if [[ "$PRINT_MODELS_BLOCK" == "1" ]]; then
    if ! command -v jq >/dev/null 2>&1; then
        echo "vscode-setup.sh: jq is required." >&2
        exit 1
    fi
    if [[ "$OLLAMA_EXTENSION_ONLY" == "1" ]]; then
        exit 0
    else
        _url="${CHAT_URL:-http://agnt-host:11434/v1/chat/completions}"
        generate_models_json "$_url" "$MODELS_LIST" "$CONTEXT_WINDOW" | jq '.[0]'
    fi
    exit 0
fi

if [[ ! -d "$WORKSPACE" ]]; then
    echo "vscode-setup.sh: workspace not found: $WORKSPACE" >&2
    exit 2
fi
WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

if [[ -z "$CHAT_URL" ]]; then
    if ! in_container; then
        CHAT_URL="http://127.0.0.1:11434/v1/chat/completions"
    elif getent hosts agnt-host >/dev/null 2>&1; then
        CHAT_URL="http://agnt-host:11434/v1/chat/completions"
    else
        case "${AGNT_CONTAINER_RUNTIME:-}" in
            docker)
                CHAT_URL="http://host.docker.internal:11434/v1/chat/completions"
                ;;
            podman)
                CHAT_URL="http://host.containers.internal:11434/v1/chat/completions"
                ;;
            *)
                if command -v podman >/dev/null 2>&1 && ! command -v docker >/dev/null 2>&1; then
                    CHAT_URL="http://host.containers.internal:11434/v1/chat/completions"
                elif command -v docker >/dev/null 2>&1; then
                    CHAT_URL="http://host.docker.internal:11434/v1/chat/completions"
                else
                    CHAT_URL="http://host.containers.internal:11434/v1/chat/completions"
                fi
                ;;
        esac
    fi
fi

case "$CHAT_URL" in
    http://* | https://*)
        ;;
    *)
        echo "vscode-setup.sh: --chat-url must be an HTTP or HTTPS URL." >&2
        exit 2
        ;;
esac
if [[ "$CHAT_URL" == *$'\n'* || "$CHAT_URL" == *$'\r'* || "$CHAT_URL" == *[[:space:]]* ]]; then
    echo "vscode-setup.sh: --chat-url must not contain whitespace." >&2
    exit 2
fi

case "$APPROVAL_MODE" in
    ask | allow | deny)
        ;;
    *)
        echo "vscode-setup.sh: --approval-mode requires ask, allow or deny" >&2
        exit 2
        ;;
esac

if [[ ! "$CONTEXT_WINDOW" =~ ^[0-9]+$ ]] || [[ "$CONTEXT_WINDOW" -lt 1024 ]]; then
    echo "vscode-setup.sh: --context-window must be an integer of at least 1024" >&2
    exit 2
fi

if [[ -z "$CHAT_MODELS_FILE" ]]; then
    resolve_chat_models_file() {
        local -a roots=()
        local root=""
        local fallback=""
        local storage=""
        local profile_id=""
        local language_models_inherited=""

        if [[ -n "${VSCODE_USER_DATA:-}" ]]; then
            roots+=("$VSCODE_USER_DATA")
        fi
        if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
            roots+=("$XDG_CONFIG_HOME/Code/User")
            roots+=("$XDG_CONFIG_HOME/Code - Insiders/User")
        fi
        roots+=("$HOME/.vscode-server/data/User")
        roots+=("$HOME/.vscode-server-insiders/data/User")
        roots+=("$HOME/.config/Code/User")
        roots+=("$HOME/.config/Code - Insiders/User")

        for root in "${roots[@]}"; do
            [[ -n "$root" ]] || continue
            if [[ -f "$root/chatLanguageModels.json" && -z "$fallback" ]]; then
                fallback="$root/chatLanguageModels.json"
            fi

            storage="$root/globalStorage/storage.json"
            [[ -f "$storage" ]] || continue

            profile_id="$(jq -r --arg workspace "$WORKSPACE" '
                (.profileAssociations.workspaces // {})
                | to_entries[]
                | select(
                    .key == ("file://" + $workspace)
                    or (.key | contains($workspace))
                )
                | .value
            ' "$storage" 2>/dev/null | sed -n '1p')"
            [[ -n "$profile_id" && "$profile_id" != "null" ]] || continue

            if [[ "$profile_id" == "__default__profile__" || "$profile_id" == "agents" ]]; then
                printf '%s\n' "$root/chatLanguageModels.json"
                return 0
            fi

            language_models_inherited="$(jq -r --arg id "$profile_id" '
                (.userDataProfiles // [])
                | map(
                    select(
                        (.location? // "") == $id
                        or (.location? // "") == ("file://" + $id)
                        or (((.location? // "") | split("/") | .[-1]) == $id)
                    )
                  )
                | .[0].useDefaultFlags.languageModels // false
            ' "$storage" 2>/dev/null | sed -n '1p')"

            if [[ "$language_models_inherited" == "true" ]]; then
                printf '%s\n' "$root/chatLanguageModels.json"
            else
                printf '%s\n' "$root/profiles/$profile_id/chatLanguageModels.json"
            fi
            return 0
        done

        if [[ -n "$fallback" ]]; then
            printf '%s\n' "$fallback"
            return 0
        fi
        printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/chatLanguageModels.json"
    }
    CHAT_MODELS_FILE="$(resolve_chat_models_file)"
fi

MCP_FILE="$WORKSPACE/.mcp.json"
MCP_SERVER=""
MCP_AGNT_DIR=""
if [[ -f "/opt/agnt/mcp_server.sh" ]]; then
    MCP_SERVER="/opt/agnt/mcp_server.sh"
    MCP_AGNT_DIR="/opt/agnt"
elif [[ -f "$AGNT_DIR/mcp_server.sh" ]]; then
    MCP_SERVER="$AGNT_DIR/mcp_server.sh"
    MCP_AGNT_DIR="$AGNT_DIR"
else
    echo "vscode-setup.sh: AGNT MCP server not found." >&2
    echo "Mount $AGNT_DIR/mcp_server.sh at /opt/agnt/mcp_server.sh or run setup from the AGNT checkout." >&2
    exit 1
fi

echo "VS Code workspace: $WORKSPACE"
echo "Chat endpoint: $CHAT_URL"
echo "Chat model: $CHAT_MODEL_NAME ($MODEL)"
echo "MCP config: $MCP_FILE"
echo "Chat models: $CHAT_MODELS_FILE"
echo "MCP server: $MCP_SERVER"
echo "MCP approval: $APPROVAL_MODE"
echo "MCP shell execution: disabled by default"

derive_native_ollama_urls() {
    case "$CHAT_URL" in
        */v1/chat/completions)
            TAGS_URL="${CHAT_URL%/v1/chat/completions}/api/tags"
            SHOW_URL="${CHAT_URL%/v1/chat/completions}/api/show"
            ;;
        */api/chat)
            TAGS_URL="${CHAT_URL%/api/chat}/api/tags"
            SHOW_URL="${CHAT_URL%/api/chat}/api/show"
            ;;
        *)
            TAGS_URL="${CHAT_URL%/}/api/tags"
            SHOW_URL="${CHAT_URL%/}/api/show"
            ;;
    esac
}

probe_ollama_tool_support() {
    command -v curl >/dev/null 2>&1 || return 2
    command -v jq >/dev/null 2>&1 || return 2
    derive_native_ollama_urls

    local tags_body
    tags_body="$(curl -fsS --max-time 10 "$TAGS_URL" 2>/dev/null)" || return 2
    if ! jq -e --arg model "$MODEL" '
        any(.models[]?;
            (.name == $model)
            or (.name | startswith($model + ":")))
    ' >/dev/null 2>&1 <<<"$tags_body"; then
        return 3
    fi

    local show_body
    show_body="$(curl -fsS --max-time 10 \
        -H "Content-Type: application/json" \
        --data-binary "$(jq -nc --arg model "$MODEL" '{model:$model}')" \
        "$SHOW_URL" 2>/dev/null)" || return 2

    if jq -e '.capabilities | index("tools")' >/dev/null 2>&1 <<<"$show_body"; then
        return 0
    fi
    return 1
}

if probe_ollama_tool_support; then
    echo "Tool calling: advertised for $MODEL"
else
    probe_status=$?
    if [[ "$probe_status" == "3" ]]; then
        echo "Ollama model is not present: $MODEL" >&2
        if [[ "$ALLOW_UNSUPPORTED_TOOLS" == "0" ]]; then
            echo "Pull the model first, then rerun setup." >&2
            exit 1
        fi
        echo "Unsupported-tools override enabled: continuing." >&2
    elif [[ "$probe_status" == "1" ]]; then
        echo "Tool calling: not advertised by model metadata ($MODEL)" >&2
        echo "A VS Code agent edit cannot be considered reliable with this model." >&2
        if [[ "$ALLOW_UNSUPPORTED_TOOLS" == "0" ]]; then
            echo "Use a model whose capabilities include tools, or pass --allow-unsupported-tools." >&2
            exit 1
        fi
        echo "Unsupported-tools override enabled: continuing." >&2
    else
        echo "Tool calling capability check skipped: Ollama model metadata unavailable."
    fi
fi

case "${MODEL,,}" in
    mistral | mistral:* | ministral* | mistral-nemo* | mistral-small*)
        echo "Coding-agent suitability: $MODEL advertises tools, but it is not established as a strong repository-editing model."
        echo "Prefer an agentic coding model such as devstral or qwen3-coder:30b for real multi-file edits."
        ;;
    devstral* | qwen2.5-coder* | qwen3-coder* | llama3.1* | llama3.2*)
        echo "Coding-agent candidate: $MODEL advertises tools and is suitable for a VS Code agent trial."
        ;;
esac

if [[ "$CHECK_ONLY" == "1" ]]; then
    if ! command -v jq >/dev/null 2>&1; then
        echo "vscode-setup.sh: jq is required for preflight checks." >&2
        exit 1
    fi
    if [[ -f "$MCP_FILE" ]] && ! jq -e '.mcpServers.agnt' "$MCP_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing MCP config does not contain mcpServers.agnt." >&2
        exit 1
    fi

    if [[ -f "$CHAT_MODELS_FILE" ]] && ! jq -e 'type == "array"' "$CHAT_MODELS_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing chat model config is not a JSON array." >&2
        exit 1
    fi

    if [[ -f "$CHAT_MODELS_FILE" ]] \
        && ! jq -e --arg model "$MODEL" '
            any(.[]?;
                .vendor == "customendpoint"
                and .apiType == "chat-completions"
                and any(.models[]?;
                    .id == $model
                    and .toolCalling == true
                    and ((.editTools // []) | index("apply-patch") != null)
                    and ((.contextWindow // 0) > 0 or (.maxInputTokens // 0) > 0)
                    and (.maxOutputTokens // 0) > 0))
        ' "$CHAT_MODELS_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: custom endpoint model configuration is incomplete." >&2
        exit 1
    fi

    WORKSPACE_SETTINGS="$WORKSPACE/.vscode/settings.json"
    if [[ -f "$WORKSPACE_SETTINGS" ]] \
        && ! jq -e '
            ."chat.agentHost.byokModels.enabled" == true
            and ."chat.agentHost.byokModels.directEndpoints.enabled" == true
        ' "$WORKSPACE_SETTINGS" >/dev/null 2>&1; then
        echo "vscode-setup.sh: Copilot harness BYOK settings are not enabled." >&2
        exit 1
    fi

    WORKSPACE_INSTRUCTIONS="$WORKSPACE/.github/copilot-instructions.md"
    if [[ ! -f "$WORKSPACE_INSTRUCTIONS" ]]; then
        echo "vscode-setup.sh: Copilot workspace instructions are missing: $WORKSPACE_INSTRUCTIONS" >&2
        exit 1
    fi

    WORKSPACE_AGENT="$WORKSPACE/.github/agents/agnt.agent.md"
    if [[ ! -f "$WORKSPACE_AGENT" ]]; then
        echo "vscode-setup.sh: AGNT workspace agent is missing: $WORKSPACE_AGENT" >&2
        exit 1
    elif ! grep -Fq "agnt/*" "$WORKSPACE_AGENT" \
        || ! grep -Fq "'edit'" "$WORKSPACE_AGENT"; then
        echo "vscode-setup.sh: AGNT workspace agent is missing edit or agnt/* tools." >&2
        exit 1
    fi

    echo "Preflight complete."
    exit 0
fi

if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ write MCP config"
    echo "+ merge Chat model provider"
    echo "+ enable Copilot harness BYOK settings"
    echo "+ create Copilot workspace instructions if absent"
    echo "+ create AGNT workspace agent if absent"
    exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "vscode-setup.sh: jq is required." >&2
    exit 1
fi

mkdir -p -- "$(dirname -- "$CHAT_MODELS_FILE")" "$WORKSPACE"

if [[ -f "$CHAT_MODELS_FILE" ]]; then
    if ! jq -e 'type == "array"' "$CHAT_MODELS_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing chatLanguageModels.json is not a JSON array." >&2
        exit 1
    fi
fi

if [[ "$OLLAMA_EXTENSION_ONLY" == "1" ]]; then
    if [[ -f "$CHAT_MODELS_FILE" ]]; then
        jq 'map(select(.name != "AGNT Ollama"))' "$CHAT_MODELS_FILE" \
            >"$CHAT_MODELS_FILE.tmp"
        mv -- "$CHAT_MODELS_FILE.tmp" "$CHAT_MODELS_FILE"
        echo "Ollama-extension-only: removed AGNT customendpoint provider from $CHAT_MODELS_FILE"
    else
        jq -n '[]' >"$CHAT_MODELS_FILE"
    fi
else
    generate_models_json "$CHAT_URL" "$MODELS_LIST" "$CONTEXT_WINDOW" \
        >"$CHAT_MODELS_FILE.agnt-template"

    if [[ -f "$CHAT_MODELS_FILE" ]]; then
        jq -n \
            --slurpfile current "$CHAT_MODELS_FILE" \
            --slurpfile agnt "$CHAT_MODELS_FILE.agnt-template" \
            '$current[0]
             | map(
                 select(
                     .name != "AGNT Ollama"
                 )
             ) + $agnt[0]' \
            >"$CHAT_MODELS_FILE.tmp"
        mv -- "$CHAT_MODELS_FILE.tmp" "$CHAT_MODELS_FILE"
    else
        mv -- "$CHAT_MODELS_FILE.agnt-template" "$CHAT_MODELS_FILE"
    fi
    rm -f -- "$CHAT_MODELS_FILE.agnt-template"
fi

jq -n \
    --arg workspace "$WORKSPACE" \
    --arg mcp_server "$MCP_SERVER" \
    --arg mcp_agnt_dir "$MCP_AGNT_DIR" \
    --arg api_url "$CHAT_URL" \
    --arg model "$MODEL" \
    --arg approval "$APPROVAL_MODE" \
    --arg allow "$ALLOW_UNSUPPORTED_TOOLS" \
    '{
      mcpServers:{
        agnt:{
          type:"stdio",
          command:"/bin/bash",
          args:["--noprofile","--norc",$mcp_server],
          env:{
            AGNT_WORKSPACE:$workspace,
            AGNT_DIR:$mcp_agnt_dir,
            AGNT_APPROVAL_MODE:$approval,
            AGNT_MCP_ALLOW_EXEC:"0",
            AGNT_ALLOW_UNSUPPORTED_TOOLS:$allow,
            AGNT_RUNTIME:"ollama",
            AGNT_API_URL:$api_url,
            AGNT_MODEL_NAME:$model,
            AGNT_OLLAMA_MODEL:$model
          }
        }
      }
    }' >"$MCP_FILE.tmp"

if [[ -f "$MCP_FILE" ]]; then
    if ! jq -e 'type == "object"' "$MCP_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing MCP config is not a JSON object." >&2
        exit 1
    fi
    if ! jq -e '(.mcpServers // {}) | type == "object"' "$MCP_FILE" >/dev/null 2>&1; then
        echo "vscode-setup.sh: existing MCP config has a non-object mcpServers value." >&2
        exit 1
    fi
    jq -n \
        --slurpfile current "$MCP_FILE" \
        --slurpfile agnt "$MCP_FILE.tmp" \
        '($current[0] // {}) as $base
         | $base
         | .mcpServers=((.mcpServers // {}) + $agnt[0].mcpServers)' \
        >"$MCP_FILE.merged"
    mv -- "$MCP_FILE.merged" "$MCP_FILE"
else
    mv -- "$MCP_FILE.tmp" "$MCP_FILE"
fi
rm -f -- "$MCP_FILE.tmp"

merge_boolean_setting() {
    local settings_file="$1"
    local setting_name="$2"
    local setting_value="$3"

    mkdir -p -- "$(dirname -- "$settings_file")"
    if [[ -f "$settings_file" ]]; then
        if ! jq -e 'type == "object"' "$settings_file" >/dev/null 2>&1; then
            echo "vscode-setup.sh: settings file is not valid JSON: $settings_file" >&2
            echo "Add $setting_name=$setting_value manually." >&2
            return 0
        fi
        jq -n \
            --slurpfile current "$settings_file" \
            --arg name "$setting_name" \
            --argjson value "$setting_value" \
            '$current[0] | .[$name]=$value' \
            >"$settings_file.tmp"
        mv -- "$settings_file.tmp" "$settings_file"
    else
        jq -n \
            --arg name "$setting_name" \
            --argjson value "$setting_value" \
            '{($name):$value}' \
            >"$settings_file"
    fi
}

merge_string_setting() {
    local settings_file="$1"
    local setting_name="$2"
    local setting_value="$3"

    mkdir -p -- "$(dirname -- "$settings_file")"
    if [[ -f "$settings_file" ]]; then
        if ! jq -e 'type == "object"' "$settings_file" >/dev/null 2>&1; then
            echo "vscode-setup.sh: settings file is not valid JSON: $settings_file" >&2
            echo "Add $setting_name=$setting_value manually." >&2
            return 0
        fi
        jq -n \
            --slurpfile current "$settings_file" \
            --arg name "$setting_name" \
            --arg value "$setting_value" \
            '$current[0] | .[$name]=$value' \
            >"$settings_file.tmp"
        mv -- "$settings_file.tmp" "$settings_file"
    else
        jq -n \
            --arg name "$setting_name" \
            --arg value "$setting_value" \
            '{($name):$value}' \
            >"$settings_file"
    fi
}

remove_setting() {
    local settings_file="$1"
    local setting_name="$2"

    [[ -f "$settings_file" ]] || return 0
    if ! jq -e 'type == "object"' "$settings_file" >/dev/null 2>&1; then
        echo "vscode-setup.sh: settings file is not valid JSON: $settings_file" >&2
        return 0
    fi
    if jq -e --arg name "$setting_name" 'has($name)' "$settings_file" >/dev/null 2>&1; then
        jq -n \
            --slurpfile current "$settings_file" \
            --arg name "$setting_name" \
            '$current[0] | del(.[$name])' \
            >"$settings_file.tmp"
        mv -- "$settings_file.tmp" "$settings_file"
    fi
}

merge_copilot_instructions() {
    local instructions_file="$1"
    [[ -f "$instructions_file" ]] && {
        echo "Copilot workspace instructions preserved: $instructions_file"
        return 0
    }

    mkdir -p -- "$(dirname -- "$instructions_file")"
    cat >"$instructions_file" <<'EOF'
# AGNT workspace instructions

Use VS Code tools autonomously:

- use built-in read and search tools to inspect the workspace;
- use built-in edit tools to change existing files;
- use built-in terminal tools for commands and tests;
- use AGNT MCP tools for repository evidence and AGNT-specific operations.

For repository changes:

- inspect the target and related code before editing;
- use edit or replace tools for existing files;
- preserve unrelated content;
- verify the result and report only performed checks;
- never claim that `#codebase` ran unless a workspace search tool returned evidence.

AGNT MCP tools include `repo_map`, `codebase_search`, `file_read`, `file_write`, `file_replace`, `file_append`, `git_status`, `git_diff`, `git_log` and `official_doc_fetch`.

Do not invent files, skills, URLs or repository facts. Report file and line references only for paths that exist in the workspace.
EOF
    echo "Copilot workspace instructions created: $instructions_file"
}

merge_custom_agent() {
    local agent_file="$1"
    [[ -f "$agent_file" ]] && {
        echo "AGNT workspace agent preserved: $agent_file"
        return 0
    }

    mkdir -p -- "$(dirname -- "$agent_file")"
    cat >"$agent_file" <<'EOF'
---
name: AGNT
description: Implement and review repository work with workspace, MCP and file-editing tools
tools: ['read', 'search', 'edit', 'execute', 'agnt/*', 'web']
include-custom-instructions: true
---

Act autonomously within the available tools.

For repository work:

1. Inspect relevant workspace files and repository state.
2. Use read and search tools for evidence.
3. Use edit tools for existing files and do not repeat untouched content.
4. Use MCP tools when repository or AGNT-specific context is required.
5. Use terminal tools only for bounded validation or operator-approved commands.
6. Verify edits, tests and tool outputs before reporting completion.

Do not claim that `#codebase` ran unless the workspace search tool actually returned evidence.
Do not invent files, skills, URLs, line numbers or test results.
EOF
    echo "AGNT workspace agent created: $agent_file"
}

WORKSPACE_SETTINGS="$WORKSPACE/.vscode/settings.json"
merge_boolean_setting "$WORKSPACE_SETTINGS" "chat.agentHost.byokModels.enabled" "true"
merge_boolean_setting "$WORKSPACE_SETTINGS" "chat.agentHost.byokModels.directEndpoints.enabled" "true"

OLLAMA_BASE_URL="$CHAT_URL"
case "$OLLAMA_BASE_URL" in
    */v1/chat/completions)
        OLLAMA_BASE_URL="${OLLAMA_BASE_URL%/v1/chat/completions}"
        ;;
    */api/chat)
        OLLAMA_BASE_URL="${OLLAMA_BASE_URL%/api/chat}"
        ;;
esac
merge_string_setting "$WORKSPACE_SETTINGS" "ollama.endpoint" "$OLLAMA_BASE_URL"

merge_copilot_instructions "$WORKSPACE/.github/copilot-instructions.md"
merge_custom_agent "$WORKSPACE/.github/agents/agnt.agent.md"

MACHINE_SETTINGS="${VSCODE_MACHINE_SETTINGS:-$HOME/.vscode-server/data/Machine/settings.json}"
if [[ -d "$(dirname -- "$MACHINE_SETTINGS")" ]]; then
    merge_boolean_setting "$MACHINE_SETTINGS" "chat.agentHost.byokModels.enabled" "true"
    merge_boolean_setting "$MACHINE_SETTINGS" "chat.agentHost.byokModels.directEndpoints.enabled" "true"
fi

echo
echo "VS Code setup complete."
echo
if [[ "$OLLAMA_EXTENSION_ONLY" != "1" ]]; then
    echo "── chatLanguageModels.json file (full top-level array) ──"
    generate_models_json "$CHAT_URL" "$MODELS_LIST" "$CONTEXT_WINDOW"
    echo "── end ──"
    echo
    echo "── provider block (no outer [] – for insertion into an existing array) ──"
    generate_models_json "$CHAT_URL" "$MODELS_LIST" "$CONTEXT_WINDOW" | jq '.[0]'
    echo "── end ──"
    echo
fi
echo
echo "Written to: $CHAT_MODELS_FILE"
echo
echo "Preferred path (official Ollama extension):"
echo "  1. Install Ollama.ollama in this devcontainer's VS Code."
echo "  2. It reads ollama.endpoint=$OLLAMA_BASE_URL and lists runner models in the picker."
echo "  3. Run Developer: Reload Window, then pick an AGNT Ollama model in Chat."
if [[ "$OLLAMA_EXTENSION_ONLY" != "1" ]]; then
    echo "Fallback path (customendpoint Copilot harness):"
    echo "  4. Open Chat → Manage Language Models → find 'AGNT Ollama'."
    echo "  5. If a blank custom endpoint entry appears, remove it."
else
    echo "Customendpoint provider: removed; only Ollama.ollama is registered."
fi
echo
echo "Regenerate the JSON at any time (no file writes):"
echo "  bash vscode-setup.sh --print-models-json"
echo "  bash vscode-setup.sh --print-models-block"
