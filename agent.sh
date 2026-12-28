#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"
EXPLICIT_AGNT_API_URL="${AGNT_API_URL:-}"
EXPLICIT_AGNT_MODE="${AGNT_MODE:-}"
EXPLICIT_AGNT_WORKSPACE="${AGNT_WORKSPACE:-}"
EXPLICIT_AGNT_RUNTIME="${AGNT_RUNTIME:-}"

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

AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -n "$EXPLICIT_AGNT_API_URL" ]]; then
    AGNT_API_URL="$EXPLICIT_AGNT_API_URL"
fi
if [[ -n "$EXPLICIT_AGNT_MODE" ]]; then
    AGNT_MODE="$EXPLICIT_AGNT_MODE"
fi
if [[ -n "$EXPLICIT_AGNT_WORKSPACE" ]]; then
    AGNT_WORKSPACE="$EXPLICIT_AGNT_WORKSPACE"
fi
if [[ -n "$EXPLICIT_AGNT_RUNTIME" ]]; then
    AGNT_RUNTIME="$EXPLICIT_AGNT_RUNTIME"
fi

LOCAL_LLM_API="${AGNT_API_URL:-${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}}"
if [[ "${AGNT_RUNNING_IN_CONTAINER:-0}" != "1" ]] \
    && [[ -f /.dockerenv || -f /run/.containerenv ]]; then
    LOCAL_LLM_API="${LOCAL_LLM_API/127.0.0.1/host.containers.internal}"
    LOCAL_LLM_API="${LOCAL_LLM_API/localhost/host.containers.internal}"
fi
MCP_SERVER="${AGNT_MCP_SERVER:-$SCRIPT_DIR/mcp_server.sh}"
if [[ -f /.dockerenv || -f /run/.containerenv || "${AGNT_RUNNING_IN_CONTAINER:-0}" == "1" ]]; then
    SESSIONS_DIR="${AGNT_SESSIONS_DIR:-/opt/agnt/sessions}"
else
    SESSIONS_DIR="${AGNT_SESSIONS_DIR:-$AGNT_DIR/sessions}"
fi
SESSION_ID="${AGNT_SESSION_ID:-default}"
WORKSPACE="${AGNT_WORKSPACE:-$PWD}"
APPROVAL_MODE="${AGNT_APPROVAL_MODE:-ask}"
MAX_ITERATIONS="${AGNT_MAX_ITERATIONS:-15}"
CONTEXT_MESSAGES="${AGNT_CONTEXT_MESSAGES:-80}"
COMPACT_CONTEXT_MESSAGES="${AGNT_COMPACT_CONTEXT_MESSAGES:-40}"
COMPACT_KEEP_MESSAGES="${AGNT_COMPACT_KEEP_MESSAGES:-12}"
API_TIMEOUT="${AGNT_API_TIMEOUT:-3600}"
MODEL_NAME="${AGNT_MODEL_NAME:-${AGNT_OLLAMA_MODEL:-}}"
RESULT_ONLY="${AGNT_RESULT_ONLY:-0}"
AGENT_MODE="${AGNT_AGENT_MODE:-act}"
SUBAGENT_DEPTH="${AGNT_SUBAGENT_DEPTH:-0}"
MAX_SUBAGENT_DEPTH="${AGNT_MAX_SUBAGENT_DEPTH:-2}"
PARENT_SESSION_ID="${AGNT_PARENT_SESSION_ID:-}"
PARENT_SESSION_DIR="${AGNT_SUBAGENT_PARENT_DIR:-}"
EXEC_TIMEOUT="${AGNT_MCP_EXEC_TIMEOUT:-30}"

if [[ ! "$CONTEXT_MESSAGES" =~ ^[0-9]+$ ]] || [[ "$CONTEXT_MESSAGES" -lt 8 ]]; then
    echo "agent.sh: AGNT_CONTEXT_MESSAGES must be an integer of at least 8." >&2
    exit 2
fi
if [[ ! "$COMPACT_CONTEXT_MESSAGES" =~ ^[0-9]+$ ]] || [[ "$COMPACT_CONTEXT_MESSAGES" -lt 4 ]]; then
    echo "agent.sh: AGNT_COMPACT_CONTEXT_MESSAGES must be an integer of at least 4." >&2
    exit 2
fi
if [[ "$COMPACT_CONTEXT_MESSAGES" -ge "$CONTEXT_MESSAGES" ]]; then
    COMPACT_CONTEXT_MESSAGES=$((CONTEXT_MESSAGES - 2))
fi
if [[ "$COMPACT_CONTEXT_MESSAGES" -lt 4 ]]; then
    COMPACT_CONTEXT_MESSAGES=4
fi
if [[ ! "$COMPACT_KEEP_MESSAGES" =~ ^[0-9]+$ ]] || [[ "$COMPACT_KEEP_MESSAGES" -lt 4 ]]; then
    echo "agent.sh: AGNT_COMPACT_KEEP_MESSAGES must be an integer of at least 4." >&2
    exit 2
fi

usage() {
    cat <<EOF
Usage: agent.sh [options] [prompt]

Run the reusable container AGNT loop against an OpenAI-compatible local endpoint.

Options:
  -s, --session ID  Use a persistent session ID
  -w, --workspace PATH  Use PATH as the MCP workspace
  --plan            Read-only planning mode
  --act             Allow approved workspace edits
  --resume ID       Resume a persistent session
  --clear           Start the selected session with no retained context
  --result-only     Print only the final sub-agent answer
  -h, --help        Show this help

Environment:
  AGNT_API_URL          OpenAI-compatible chat endpoint
  LLAMA_API_URL         Legacy llama.cpp endpoint override
  AGNT_RUNTIME          Runtime label for operator diagnostics
  AGNT_SESSION_ID       Default session ID
  AGNT_SESSIONS_DIR     Persistent session directory
  AGNT_WORKSPACE        MCP workspace boundary
  AGNT_APPROVAL_MODE    ask, allow or deny
  AGNT_MAX_ITERATIONS   Maximum tool turns per prompt
  AGNT_CONTEXT_MESSAGES Maximum messages kept in active context
  AGNT_COMPACT_CONTEXT_MESSAGES Messages that trigger automatic compaction
  AGNT_COMPACT_KEEP_MESSAGES Recent messages retained after compaction
  AGNT_API_TIMEOUT      curl timeout in seconds
  AGNT_MODEL_NAME       Optional model field sent to the endpoint
  AGNT_SUBAGENT_DEPTH   Current delegation depth
  AGNT_MAX_SUBAGENT_DEPTH  Maximum sub-agent delegation depth
  AGNT_MAX_SUBAGENTS    Maximum sub-agents per parent session
  AGNT_SUBAGENT_MAX_ITERATIONS  Maximum iterations for each sub-agent
  AGNT_SUBAGENT_TIMEOUT Maximum sub-agent wall-clock seconds
  AGNT_SUBAGENT_MAX_OUTPUT  Maximum sub-agent result characters
  AGNT_SUBAGENT_CONTEXT_MESSAGES  Maximum messages kept by each sub-agent
  AGNT_MAX_SUBAGENT_BATCH  Maximum tasks in one batch
  AGNT_ALLOW_SUBAGENTS  Set 0 to disable sub-agent spawning
  AGNT_RESULT_ONLY      Print only the final sub-agent answer
  AGNT_AGENT_MODE       plan or act

No API key or BYOK configuration is required.
EOF
}

CLEAR_SESSION=0
AGENT_FLAGS=()
POSITIONAL=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -s | --session | --resume)
            [[ $# -ge 2 ]] || {
                echo "agent.sh: $1 requires a session ID" >&2
                exit 2
            }
            SESSION_ID="$2"
            shift 2
            ;;
        -w | --workspace)
            [[ $# -ge 2 ]] || {
                echo "agent.sh: $1 requires a workspace path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --clear)
            CLEAR_SESSION=1
            AGENT_FLAGS+=(--clear)
            shift
            ;;
        --plan)
            AGENT_MODE="plan"
            AGENT_FLAGS+=(--plan)
            shift
            ;;
        --act)
            AGENT_MODE="act"
            AGENT_FLAGS+=(--act)
            shift
            ;;
        --result-only)
            RESULT_ONLY=1
            AGENT_FLAGS+=(--result-only)
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

in_container() {
    [[ -f /.dockerenv || -f /run/.containerenv ]]
}

case "${AGNT_MODE:-container}" in
    container)
        ;;
    *)
        echo "agent.sh: host agent execution is disabled." >&2
        echo "Use AGNT_MODE=container or run inside a project devcontainer." >&2
        exit 2
        ;;
esac

if [[ "${AGNT_MODE:-container}" == "container" ]] \
    && [[ "${AGNT_RUNNING_IN_CONTAINER:-0}" != "1" ]] \
    && ! in_container \
    && [[ -z "${AGNT_AGENT_NO_REEXEC:-}" ]]; then
    if [[ ! -d "$WORKSPACE" ]]; then
        echo "agent.sh: workspace not found: $WORKSPACE" >&2
        exit 2
    fi
    WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

    CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
    if [[ -z "$CONTAINER_RUNTIME" ]]; then
        if command -v podman >/dev/null 2>&1; then
            CONTAINER_RUNTIME="podman"
        elif command -v docker >/dev/null 2>&1; then
            CONTAINER_RUNTIME="docker"
        else
            echo "agent.sh: container mode requires Podman or Docker." >&2
            exit 1
        fi
    fi

    if ! command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1; then
        echo "agent.sh: container runtime was not found: $CONTAINER_RUNTIME" >&2
        exit 1
    fi

    echo "[agnt] target=container name=agnt-host runtime=$CONTAINER_RUNTIME"
    echo "[agnt-host] mounting workspace: $WORKSPACE -> /workspace"

    RUNNER_ARGS=(
        "${AGNT_RUNTIME:-llama}"
        --workspace "$WORKSPACE"
        --container-runtime "$CONTAINER_RUNTIME"
        --image "${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
    )
    if [[ "${AGNT_RUNTIME:-llama}" == "llama" && -n "${AGNT_MODEL:-}" ]]; then
        RUNNER_ARGS+=(--model "$AGNT_MODEL")
    elif [[ "${AGNT_RUNTIME:-llama}" == "ollama" && -n "${AGNT_OLLAMA_MODEL:-}" ]]; then
        RUNNER_ARGS+=(--model "${AGNT_OLLAMA_MODEL}")
    elif [[ "${AGNT_RUNTIME:-llama}" == "openai" && -n "$LOCAL_LLM_API" ]]; then
        RUNNER_ARGS+=(--api-url "$LOCAL_LLM_API")
    fi
    if [[ "${AGNT_BUILD_LLAMA:-0}" == "1" ]]; then
        RUNNER_ARGS+=(--build-llama)
    fi
    if [[ "${AGNT_INSTALL_OLLAMA:-0}" == "1" ]]; then
        RUNNER_ARGS+=(--install-ollama)
    fi
    if [[ "${AGNT_RUNTIME:-llama}" == "ollama" ]]; then
        RUNNER_ARGS+=(--install-ollama)
        if [[ -n "${AGNT_OLLAMA_MODEL:-}" || "${AGNT_PULL_MODEL:-0}" == "1" ]]; then
            RUNNER_ARGS+=(--pull-model)
        fi
    elif [[ "${AGNT_PULL_MODEL:-0}" == "1" ]]; then
        RUNNER_ARGS+=(--pull-model)
    fi

    "$SCRIPT_DIR/run_inference_container.sh" "${RUNNER_ARGS[@]}"

    CONTAINER_ARGS=()
    if [[ -t 0 ]]; then
        CONTAINER_ARGS+=(-it)
    else
        CONTAINER_ARGS+=(-i)
    fi

    CONTAINER_ENV=(
        AGNT_RUNNING_IN_CONTAINER=1
        AGNT_MODE=container
        AGNT_DIR=/opt/agnt
        AGNT_MCP_SERVER=/opt/agnt/mcp_server.sh
        AGNT_WORKSPACE=/workspace
        AGNT_SESSIONS_DIR=/opt/agnt/sessions
        AGNT_APPROVAL_MODE="$APPROVAL_MODE"
        AGNT_AGENT_MODE="$AGENT_MODE"
        AGNT_ALLOW_SUBAGENTS="${AGNT_ALLOW_SUBAGENTS:-1}"
    )

    if [[ "${AGNT_RUNTIME:-llama}" == "llama" ]]; then
        CONTAINER_ENV+=(AGNT_RUNTIME=llama AGNT_API_URL=http://127.0.0.1:9931/v1/chat/completions)
    elif [[ "${AGNT_RUNTIME:-llama}" == "ollama" ]]; then
        CONTAINER_ENV+=(AGNT_RUNTIME=ollama AGNT_API_URL=http://127.0.0.1:11434/v1/chat/completions)
        if [[ -n "$MODEL_NAME" ]]; then
            CONTAINER_ENV+=("AGNT_MODEL_NAME=$MODEL_NAME" "AGNT_OLLAMA_MODEL=$MODEL_NAME")
        fi
    else
        CONTAINER_API_URL="$LOCAL_LLM_API"
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            CONTAINER_API_URL="${CONTAINER_API_URL/127.0.0.1/host.containers.internal}"
            CONTAINER_API_URL="${CONTAINER_API_URL/localhost/host.containers.internal}"
        else
            CONTAINER_API_URL="${CONTAINER_API_URL/127.0.0.1/host.docker.internal}"
            CONTAINER_API_URL="${CONTAINER_API_URL/localhost/host.docker.internal}"
        fi
        CONTAINER_ENV+=(AGNT_RUNTIME=openai "AGNT_API_URL=$CONTAINER_API_URL")
    fi

    exec "$CONTAINER_RUNTIME" exec \
        "${CONTAINER_ARGS[@]}" \
        agnt-host \
        env "${CONTAINER_ENV[@]}" \
        /opt/agnt/agent.sh \
        -w /workspace \
        -s "$SESSION_ID" \
        "${AGENT_FLAGS[@]}" \
        "${POSITIONAL[@]}"
fi

if [[ ! "$SESSION_ID" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "agent.sh: invalid session ID: $SESSION_ID" >&2
    exit 2
fi

if [[ ! -d "$WORKSPACE" ]]; then
    echo "agent.sh: workspace not found: $WORKSPACE" >&2
    exit 2
fi
WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

case "$AGENT_MODE" in
    plan | act)
        ;;
    *)
        echo "agent.sh: AGNT_AGENT_MODE must be plan or act" >&2
        exit 2
        ;;
esac

if [[ "${AGNT_RUNTIME:-}" == "ollama" && -n "$MODEL_NAME" ]]; then
    if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        SHOW_URL="${LOCAL_LLM_API%/v1/chat/completions}/api/show"
        if SHOW_BODY="$(curl -fsS --max-time 10 \
            -H "Content-Type: application/json" \
            --data-binary "$(jq -nc --arg model "$MODEL_NAME" '{model:$model}')" \
            "$SHOW_URL" 2>/dev/null)" \
            && jq -e '.capabilities | index("tools")' >/dev/null 2>&1 <<<"$SHOW_BODY"; then
            [[ "$RESULT_ONLY" == "0" ]] && echo -e "\033[1;32m[Tool support]\033[0m Ollama advertises tools for $MODEL_NAME"
        elif [[ -n "${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}" && "${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}" == "1" ]]; then
            [[ "$RESULT_ONLY" == "0" ]] && echo -e "\033[1;33m[Tool support]\033[0m unsupported-tools override enabled"
        else
            echo "agent.sh: Ollama model $MODEL_NAME does not advertise tool calling or metadata is unavailable." >&2
            echo "Choose a model with tools, or set AGNT_ALLOW_UNSUPPORTED_TOOLS=1 only for chat-only use." >&2
            exit 1
        fi
    fi
fi

if [[ -n "$PARENT_SESSION_DIR" ]]; then
    SESSION_DIR="$PARENT_SESSION_DIR/subagents/$SESSION_ID"
else
    SESSION_DIR="$SESSIONS_DIR/$SESSION_ID"
fi
MESSAGES_FILE="$SESSION_DIR/messages.json"
TRANSCRIPT_FILE="$SESSION_DIR/transcript.jsonl"
STATE_FILE="$SESSION_DIR/state.json"

PROJECT_RULES=""
append_project_rules() {
    local rules_file="$1"
    local rules_text=""
    [[ -f "$rules_file" ]] || return 0
    rules_text="$(head -c 16384 -- "$rules_file" 2>/dev/null || true)"
    [[ -n "$rules_text" ]] || return 0
    if [[ -n "$PROJECT_RULES" ]]; then
        PROJECT_RULES+=$'\n\n'
    fi
    PROJECT_RULES+="[$rules_file]"$'\n'"$rules_text"
}

append_project_rules "$WORKSPACE/.agnt/rules.md"
append_project_rules "$WORKSPACE/AGENT.md"
append_project_rules "$WORKSPACE/.github/AGENT.md"
append_project_rules "$WORKSPACE/AGENTS.md"

SYSTEM_PROMPT="You are a meticulous senior software engineer and technical writer working inside a project workspace.
To call a tool, respond only with one raw JSON object. Do not use markdown fences or commentary.

Available tools:
1. list_dir: {\"tool\":\"list_dir\",\"arguments\":{\"path\":\".\"}}
2. file_read: {\"tool\":\"file_read\",\"arguments\":{\"path\":\"relative/file.ext\"}}
3. file_write: {\"tool\":\"file_write\",\"arguments\":{\"path\":\"relative/new-file.ext\",\"content\":\"...\"}}
4. file_append: {\"tool\":\"file_append\",\"arguments\":{\"path\":\"relative/file.ext\",\"content\":\"...\"}}
5. file_replace: {\"tool\":\"file_replace\",\"arguments\":{\"path\":\"relative/file.ext\",\"old_text\":\"exact text\",\"new_text\":\"replacement\"}}
6. sys_exec: {\"tool\":\"sys_exec\",\"arguments\":{\"command\":\"git status --short\"}}
7. spawn_subagent: {\"tool\":\"spawn_subagent\",\"arguments\":{\"name\":\"focused-task\",\"task\":\"Inspect one bounded subtask and return a verified summary.\"}}
8. spawn_subagents: {\"tool\":\"spawn_subagents\",\"arguments\":{\"tasks\":[{\"name\":\"review-code\",\"task\":\"Review one area and report findings.\"}]}}
9. repo_map: {\"tool\":\"repo_map\",\"arguments\":{\"path\":\".\",\"limit\":300}}
10. list_checkpoints: {\"tool\":\"list_checkpoints\",\"arguments\":{}}
11. restore_checkpoint: {\"tool\":\"restore_checkpoint\",\"arguments\":{\"id\":\"checkpoint-id\"}}
12. codebase_search: {\"tool\":\"codebase_search\",\"arguments\":{\"query\":\"symbol or text\",\"path\":\".\",\"glob\":\"*.{ts,sh}\",\"limit\":100}}
13. git_status: {\"tool\":\"git_status\",\"arguments\":{}}
14. git_diff: {\"tool\":\"git_diff\",\"arguments\":{\"staged\":false,\"path\":\".\"}}
15. git_log: {\"tool\":\"git_log\",\"arguments\":{\"limit\":10,\"path\":\".\"}}
16. official_doc_fetch: {\"tool\":\"official_doc_fetch\",\"arguments\":{\"url\":\"https://code.visualstudio.com/docs/agent-customization/mcp-servers\",\"max_bytes\":50000}}

Mandatory workflow:
- Work continuously until the task is complete or blocked.
- Never invent installed skills, files, line numbers, URLs or repository facts.
- Verify workspace files with list_dir, file_read or codebase_search before citing them.
- If external official documentation is needed, use official_doc_fetch with an exact URL.
- Do not claim that a skill or file exists unless it was found by a workspace tool.
- Do not claim an API, command or tool behaviour from memory when an official source is available.
- Do not use or invent cloud-provider credentials, host runtimes or package downloads.
- Inspect files before editing them.
- Use codebase_search and repo_map to discover relevant code before broad file reading.
- Use git_status and git_diff to verify repository state and the impact of edits.
- Never use file_write on an existing file.
- Use file_replace only for an exact existing text block.
- Verify edited files after changing them.
- Keep shell commands inside the selected workspace.
- Delegate independent, bounded subtasks to subagents instead of repeatedly expanding one context.
- Do not spawn subagents for trivial steps or merely to duplicate the same context.
- Synthesise subagent findings and verify their claims before reporting completion.
- When blocked by approval or missing information, stop and explain the blocker.
- Do not claim a test or runtime action that was not performed.
- Active agent mode: $AGENT_MODE.
- In plan mode, use only read/list/repository-map tools and never edit files or run mutating commands."

if [[ -n "$PROJECT_RULES" ]]; then
    SYSTEM_PROMPT+="

Project instructions:
$PROJECT_RULES"
fi

TOOLS="$(jq -nc '[
    {
        type:"function",
        function:{
            name:"list_dir",
            description:"List a directory inside the selected workspace.",
            parameters:{type:"object",properties:{path:{type:"string"}},required:["path"]}
        }
    },
    {
        type:"function",
        function:{
            name:"file_read",
            description:"Read a text file inside the selected workspace.",
            parameters:{type:"object",properties:{path:{type:"string"}},required:["path"]}
        }
    },
    {
        type:"function",
        function:{
            name:"file_write",
            description:"Create a brand-new text file inside the selected workspace.",
            parameters:{type:"object",properties:{path:{type:"string"},content:{type:"string"}},required:["path","content"]}
        }
    },
    {
        type:"function",
        function:{
            name:"file_append",
            description:"Append text to an existing file inside the selected workspace.",
            parameters:{type:"object",properties:{path:{type:"string"},content:{type:"string"}},required:["path","content"]}
        }
    },
    {
        type:"function",
        function:{
            name:"file_replace",
            description:"Replace one exact text block in an existing workspace file.",
            parameters:{type:"object",properties:{path:{type:"string"},old_text:{type:"string"},new_text:{type:"string"}},required:["path","old_text","new_text"]}
        }
    },
    {
        type:"function",
        function:{
            name:"sys_exec",
            description:"Run an allowlisted command inside the selected workspace.",
            parameters:{type:"object",properties:{command:{type:"string"}},required:["command"]}
        }
    },
    {
        type:"function",
        function:{
            name:"spawn_subagent",
            description:"Spawn one bounded sub-agent session for an independent subtask.",
            parameters:{
                type:"object",
                properties:{
                    name:{type:"string",description:"Short stable sub-agent name."},
                    task:{type:"string",description:"Self-contained task, scope and expected result."}
                },
                required:["task"]
            }
        }
    },
    {
        type:"function",
        function:{
            name:"spawn_subagents",
            description:"Spawn a small bounded group of sub-agents sequentially for independent subtasks.",
            parameters:{
                type:"object",
                properties:{
                    tasks:{
                        type:"array",
                        items:{
                            type:"object",
                            properties:{
                                name:{type:"string",description:"Short stable sub-agent name."},
                                task:{type:"string",description:"Self-contained task, scope and expected result."}
                            },
                            required:["task"]
                        }
                    }
                },
                required:["tasks"]
            }
        }
    },
    {
        type:"function",
        function:{
            name:"repo_map",
            description:"List the workspace repository map, including prioritised project files.",
            parameters:{
                type:"object",
                properties:{
                    path:{type:"string",description:"Relative repository directory."},
                    limit:{type:"integer",description:"Maximum file entries."}
                }
            }
        }
    },
    {
        type:"function",
        function:{
            name:"codebase_search",
            description:"Search workspace code and tracked files for a text pattern.",
            parameters:{
                type:"object",
                properties:{
                    query:{type:"string",description:"Text or regular expression to search for."},
                    path:{type:"string",description:"Workspace-relative directory or file."},
                    glob:{type:"string",description:"Optional file glob, for example '*.ts'."},
                    limit:{type:"integer",description:"Maximum output lines."}
                },
                required:["query"]
            }
        }
    },
    {
        type:"function",
        function:{
            name:"git_status",
            description:"Show read-only Git status for the workspace.",
            parameters:{type:"object",properties:{}}
        }
    },
    {
        type:"function",
        function:{
            name:"git_diff",
            description:"Show read-only Git diff output.",
            parameters:{
                type:"object",
                properties:{
                    staged:{type:"boolean",description:"Show staged changes instead of unstaged changes."},
                    path:{type:"string",description:"Optional workspace-relative path."}
                }
            }
        }
    },
    {
        type:"function",
        function:{
            name:"git_log",
            description:"Show recent read-only Git history.",
            parameters:{
                type:"object",
                properties:{
                    limit:{type:"integer",description:"Maximum commit entries."},
                    path:{type:"string",description:"Optional workspace-relative path."}
                }
            }
        }
    },
    {
        type:"function",
        function:{
            name:"official_doc_fetch",
            description:"Fetch a bounded excerpt from an allowlisted official documentation URL.",
            parameters:{
                type:"object",
                properties:{
                    url:{type:"string",description:"Exact HTTPS URL on an allowlisted official documentation host."},
                    max_bytes:{type:"integer",description:"Maximum response bytes, from 1024 to 100000."}
                },
                required:["url"]
            }
        }
    },
    {
        type:"function",
        function:{
            name:"list_checkpoints",
            description:"List session-local mutation checkpoints.",
            parameters:{type:"object",properties:{}}
        }
    },
    {
        type:"function",
        function:{
            name:"restore_checkpoint",
            description:"Restore one session-local mutation checkpoint.",
            parameters:{
                type:"object",
                properties:{id:{type:"string",description:"Checkpoint ID."}},
                required:["id"]
            }
        }
    }
]')"

mkdir -p -- "$SESSION_DIR"
if [[ -f /.dockerenv || -f /run/.containerenv || "${AGNT_RUNNING_IN_CONTAINER:-0}" == "1" ]]; then
    chmod u+rwx,g+rwx,o-rwx "$SESSION_DIR" 2>/dev/null || true
fi

if [[ "$CLEAR_SESSION" == "1" ]]; then
    rm -f -- "$MESSAGES_FILE" "$STATE_FILE"
    if [[ -f "$TRANSCRIPT_FILE" ]]; then
        archive="$SESSION_DIR/transcript-$(date -u +%Y%m%dT%H%M%SZ).jsonl"
        mv -- "$TRANSCRIPT_FILE" "$archive"
    fi
fi

if [[ -f "$MESSAGES_FILE" ]] && jq -e 'type == "array"' "$MESSAGES_FILE" >/dev/null 2>&1; then
    MESSAGES="$(jq -c --arg sys "$SYSTEM_PROMPT" '
        if length == 0 then [{"role":"system","content":$sys}]
        elif .[0].role != "system" then [{"role":"system","content":$sys}] + .
        else .[0] = {"role":"system","content":$sys} | .
        end
    ' "$MESSAGES_FILE")"
else
    MESSAGES="$(jq -nc --arg sys "$SYSTEM_PROMPT" '[{"role":"system","content":$sys}]')"
fi

if [[ ! -f "$TRANSCRIPT_FILE" ]]; then
    : >"$TRANSCRIPT_FILE"
fi

save_state() {
    if [[ ! -w "$SESSION_DIR" ]] || [[ -e "$MESSAGES_FILE" && ! -w "$MESSAGES_FILE" ]]; then
        echo "agent.sh: session directory is not writable: $SESSION_DIR" >&2
        exit 1
    fi
    jq -c . >"$MESSAGES_FILE.tmp" <<<"$MESSAGES"
    mv -- "$MESSAGES_FILE.tmp" "$MESSAGES_FILE"

    jq -nc \
        --arg session "$SESSION_ID" \
        --arg workspace "$WORKSPACE" \
        --arg updated "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --arg parent "${PARENT_SESSION_ID:-}" \
        --argjson subagent_depth "$SUBAGENT_DEPTH" \
        --argjson messages "$(jq 'length' <<<"$MESSAGES")" \
        --argjson context_messages "$CONTEXT_MESSAGES" \
        --argjson compact_context_messages "$COMPACT_CONTEXT_MESSAGES" \
        --argjson compact_keep_messages "$COMPACT_KEEP_MESSAGES" \
        '{session:$session,workspace:$workspace,updated_at:$updated,message_count:$messages,parent_session:(if $parent == "" then null else $parent end),subagent_depth:$subagent_depth,context_messages:$context_messages,compact_context_messages:$compact_context_messages,compact_keep_messages:$compact_keep_messages}' \
        >"$STATE_FILE"
}

append_transcript() {
    local event="$1"
    local payload="$2"
    jq -nc \
        --arg event "$event" \
        --arg session "$SESSION_ID" \
        --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --arg payload "$payload" \
        '{session:$session,event:$event,time:$time,payload:$payload}' \
        >>"$TRANSCRIPT_FILE"
}

fallback_trim_context() {
    local message_count
    message_count="$(jq 'length' <<<"$MESSAGES")"
    local recent_count=$((CONTEXT_MESSAGES - 1))
    if [[ "$recent_count" -lt 4 ]]; then
        recent_count=4
    fi
    if [[ "$recent_count" -ge "$message_count" ]]; then
        return 0
    fi
    MESSAGES="$(jq -c --argjson recent "$recent_count" '
        .[0:1] + .[-$recent:]
    ' <<<"$MESSAGES")"
    append_transcript "context_fallback" "Fallback trimming retained the system prompt and newest $recent_count messages"
    if [[ "$RESULT_ONLY" == "0" ]]; then
        echo -e "\033[1;33m[Context]\033[0m Compaction was unavailable; retained the newest $recent_count messages."
    fi
    save_state
}

compact_context() {
    local force="${1:-0}"
    local message_count
    message_count="$(jq 'length' <<<"$MESSAGES")"

    if [[ "$force" == "0" ]] && [[ "$message_count" -le "$COMPACT_CONTEXT_MESSAGES" ]]; then
        return 0
    fi

    local compact_keep="$COMPACT_KEEP_MESSAGES"
    if [[ "$compact_keep" -lt 4 ]]; then
        compact_keep=4
    fi
    if [[ "$compact_keep" -ge "$message_count" ]]; then
        compact_keep=$((message_count - 2))
    fi
    if [[ "$compact_keep" -lt 2 ]]; then
        if [[ "$force" == "1" ]]; then
            echo "Not enough conversation context to compact."
        fi
        return 0
    fi

    local old_messages
    old_messages="$(jq -c --argjson keep "$compact_keep" '
        .[1:(length-$keep)]
    ' <<<"$MESSAGES")"
    local old_count
    old_count="$(jq 'length' <<<"$old_messages")"
    if [[ "$old_count" -lt 2 ]]; then
        if [[ "$force" == "1" ]]; then
            echo "Not enough conversation context to compact."
        else
            fallback_trim_context
        fi
        return 0
    fi

    local compact_payload
    compact_payload="$(jq -nc \
        --argjson msgs "$old_messages" \
        '{
            messages:[
                {role:"system",content:"Compact this conversation into a concise technical state summary. Preserve: current goal, constraints, decisions, file paths, commands, verification results, unresolved blockers, and the next action. Omit repetition and tool verbosity."},
                {role:"user",content:"Summarise this prior conversation state."},
                {role:"assistant",content:"Prior conversation follows:"},
                {role:"user",content:($msgs | tostring)}
            ],
            temperature:0.1,
            max_tokens:1024,
            stream:false
        }')"
    if [[ -n "$MODEL_NAME" ]]; then
        compact_payload="$(jq -c --arg model "$MODEL_NAME" '.model=$model' <<<"$compact_payload")"
    fi

    local compact_response=""
    if compact_response="$(curl --fail-with-body --silent --show-error \
        --max-time "$API_TIMEOUT" \
        --header "Content-Type: application/json" \
        --data-binary "$compact_payload" \
        "$LOCAL_LLM_API")"; then
        local summary
        summary="$(jq -r '.choices[0].message.content // .choices[0].text // empty' <<<"$compact_response")"
        if [[ -n "$summary" ]]; then
            local recent
            recent="$(jq -c --argjson keep "$compact_keep" '
                .[(length-$keep):]
            ' <<<"$MESSAGES")"
            MESSAGES="$(jq -nc \
                --arg system "$SYSTEM_PROMPT" \
                --arg summary "$summary" \
                --argjson recent "$recent" \
                '[{"role":"system","content":$system},{"role":"user","content":"Compacted prior context:"},{"role":"assistant","content":$summary}] + $recent')"
            append_transcript "context_compaction" "Compacted $message_count messages to system summary plus $compact_keep recent messages"
            if [[ "$RESULT_ONLY" == "0" ]]; then
                echo -e "\033[1;35m[Context]\033[0m Compacted prior conversation; $compact_keep recent messages retained."
            fi
            save_state
            return 0
        fi
    fi

    fallback_trim_context
}

trim_context() {
    compact_context 0
}

estimate_complexity() {
    local prompt="$1"
    local wc
    wc="$(echo "$prompt" | wc -w)"
    local modify_pat='creat|writ|edit|replac|delet|remov|refactor|implement|fix|build|deploy|install|commit|patch|generat|format|setup|init|clone|merge|push|pull|renam|mov'
    # tech_stems: partial match OK – "direct" matches directory/directories, "folder" unambiguous
    local tech_stems='direct|folder'
    # tech_words: whole-word only – avoids "run" ⊂ "RUNNER", "test" ⊂ "latest", "file" ≠ "files"
    local tech_words='files?|code|scripts?|git|test|run|exec'

    # Short prompt with no modification stems and no technical signals → trivial
    if [[ "$wc" -le 15 ]] \
        && ! echo "$prompt" | grep -qiE "$modify_pat|$tech_stems" \
        && ! echo "$prompt" | grep -qwiE "$tech_words"; then
        echo "trivial"; return
    fi

    # Long prompt or multiple modification signals → complex
    local mod_hits
    mod_hits="$(echo "$prompt" | grep -oiE "$modify_pat" | wc -l || echo 0)"
    if [[ "${mod_hits:-0}" -ge 2 ]] || [[ "$wc" -gt 50 ]]; then
        echo "complex"; return
    fi

    # Ambiguous: single LLM micro-call (20s budget)
    if [[ -n "${MODEL_NAME:-}" ]]; then
        local est_payload est_out
        est_payload="$(jq -nc \
            --arg m "$MODEL_NAME" \
            --arg t "$prompt" \
            '{model:$m,messages:[{role:"user",content:("One word only — trivial, moderate, or complex:\ntrivial = factual / conversational, no workspace needed\nmoderate = read or inspect files only\ncomplex = edit, create, or run commands\n\nTask: "+$t)}],temperature:0.0,stream:false}')"
        if est_out="$(curl --silent --max-time 20 \
            -H "Content-Type: application/json" \
            -d "$est_payload" \
            "$LOCAL_LLM_API" 2>/dev/null \
            | jq -r '.choices[0].message.content // empty' \
            | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"; then
            [[ "$est_out" == *trivial* ]] && {
                echo "trivial"; return
            }
            [[ "$est_out" == *complex* ]] && {
                echo "complex"; return
            }
            [[ "$est_out" == *moderate* ]] && {
                echo "moderate"; return
            }
        fi
    fi

    echo "moderate"
}

save_state
append_transcript "session_start" "Session loaded"

coproc MCP { env \
    AGNT_WORKSPACE="$WORKSPACE" \
    AGNT_APPROVAL_MODE="$APPROVAL_MODE" \
    AGNT_DIR="$AGNT_DIR" \
    AGNT_SESSIONS_DIR="$SESSIONS_DIR" \
    AGNT_SESSION_ID="$SESSION_ID" \
    AGNT_SESSION_DIR="$SESSION_DIR" \
    AGNT_SUBAGENT_REGISTRY="$SESSION_DIR/subagents.jsonl" \
    AGNT_SUBAGENT_DEPTH="$SUBAGENT_DEPTH" \
    AGNT_MAX_SUBAGENT_DEPTH="${AGNT_MAX_SUBAGENT_DEPTH:-2}" \
    AGNT_MAX_SUBAGENTS="${AGNT_MAX_SUBAGENTS:-3}" \
    AGNT_SUBAGENT_MAX_ITERATIONS="${AGNT_SUBAGENT_MAX_ITERATIONS:-10}" \
    AGNT_SUBAGENT_CONTEXT_MESSAGES="${AGNT_SUBAGENT_CONTEXT_MESSAGES:-40}" \
    AGNT_SUBAGENT_TIMEOUT="${AGNT_SUBAGENT_TIMEOUT:-900}" \
    AGNT_SUBAGENT_MAX_OUTPUT="${AGNT_SUBAGENT_MAX_OUTPUT:-16384}" \
    AGNT_MAX_SUBAGENT_BATCH="${AGNT_MAX_SUBAGENT_BATCH:-3}" \
    AGNT_ALLOW_SUBAGENTS="${AGNT_ALLOW_SUBAGENTS:-1}" \
    AGNT_AGENT_MODE="$AGENT_MODE" \
    AGNT_MODEL_NAME="$MODEL_NAME" \
    AGNT_API_URL="$LOCAL_LLM_API" \
    AGNT_MCP_ALLOW_EXEC="${AGNT_MCP_ALLOW_EXEC:-0}" \
    AGNT_MCP_EXEC_TIMEOUT="$EXEC_TIMEOUT" \
    "$MCP_SERVER"; }

cleanup() {
    if [[ -n "${MCP_PID:-}" ]] && kill -0 "$MCP_PID" 2>/dev/null; then
        kill "$MCP_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

call_mcp() {
    if [[ -z "${MCP_PID:-}" ]] || ! kill -0 "$MCP_PID" 2>/dev/null; then
        echo "MCP server died unexpectedly." >&2
        exit 1
    fi
    printf '%s\n' "$1" >&"${MCP[1]}"
    if ! IFS= read -r response <&"${MCP[0]}"; then
        echo "MCP server returned no response." >&2
        exit 1
    fi
    printf '%s' "$response"
}

INIT_CALL="$(jq -nc '
    {
        jsonrpc:"2.0",
        id:1,
        method:"initialise",
        params:{
            protocolVersion:"2024-11-25",
            capabilities:{},
            clientInfo:{name:"host-agent",version:"2.0"}
        }
    }
')"
call_mcp "$INIT_CALL" >/dev/null
MCP_REQUEST_ID=1

process_turn() {
    local user_prompt="$1"
    MESSAGES="$(jq -c --arg prompt "$user_prompt" '
        . + [{"role":"user","content":$prompt}]
    ' <<<"$MESSAGES")"
    save_state
    append_transcript "user" "$user_prompt"

    local turn_start
    turn_start="$(date +%s)"
    local iteration=0
    while [[ "$iteration" -lt "$MAX_ITERATIONS" ]]; do
        ((iteration += 1))
        if [[ "$RESULT_ONLY" == "0" ]]; then
            echo -e "\n\033[0;37mThinking (step $iteration/$MAX_ITERATIONS)...\033[0m"
        fi

        trim_context

        local payload
        if [[ -n "$MODEL_NAME" ]]; then
            payload="$(jq -nc \
                --argjson msgs "$MESSAGES" \
                --argjson tools "$TOOLS" \
                --arg model "$MODEL_NAME" \
                '{model:$model,messages:$msgs,tools:$tools,temperature:0.15}')"
        else
            payload="$(jq -nc \
                --argjson msgs "$MESSAGES" \
                --argjson tools "$TOOLS" \
                '{messages:$msgs,tools:$tools,temperature:0.15}')"
        fi

        local step_start
        step_start="$(date +%s)"
        local response
        local http_status=""
        local http_body=""
        local http_output
        if http_output="$(curl --silent --show-error \
            --max-time "$API_TIMEOUT" \
            --write-out $'\n%{http_code}' \
            --header "Content-Type: application/json" \
            --data-binary "$payload" \
            "$LOCAL_LLM_API")"; then
            http_status="${http_output##*$'\n'}"
            http_body="${http_output%$'\n'*}"
            if [[ "$http_status" == "200" ]]; then
                response="$http_body"
            else
                echo -e "\033[1;31m[Error]\033[0m The local LLM endpoint returned HTTP $http_status."
                if [[ -n "$http_body" ]]; then
                    echo -e "\033[1;31m[Response]\033[0m $http_body"
                    append_transcript "error" "HTTP $http_status: $http_body"
                fi
                break
            fi
        else
            echo -e "\033[1;31m[Error]\033[0m The local LLM endpoint request failed."
            echo -e "\033[1;31m[URL]\033[0m $LOCAL_LLM_API"
            echo -e "\033[1;31m[Payload]\033[0m $payload"
            break
        fi

        local step_elapsed
        step_elapsed="$(($(date +%s) - step_start))"

        if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$response"; then
            echo -e "\033[1;31m[Error]\033[0m The endpoint returned invalid JSON."
            break
        fi

        local api_error
        api_error="$(jq -r '.error.message // (.error | tostring) // empty' <<<"$response" 2>/dev/null)"
        if [[ -n "$api_error" && "$api_error" != "null" ]]; then
            echo -e "\033[1;31m[Error]\033[0m $api_error"
            append_transcript "error" "$api_error"
            break
        fi

        local ai_out
        ai_out="$(jq -r '.choices[0].message.content // .choices[0].text // empty' <<<"$response")"
        if [[ -z "$ai_out" ]]; then
            ai_out="$(jq -r '.choices[0].message.tool_calls[0].function.arguments // empty' <<<"$response")"
        fi

        local clean_json=""
        if [[ -n "$ai_out" ]]; then
            clean_json="$(sed -E 's/^```json[[:space:]]*//I; s/^```[[:space:]]*//I; s/[[:space:]]*```$//' <<<"$ai_out")"
        fi

        local tool_name=""
        local tool_args="{}"
        if jq -e 'type == "object" and (.tool | type == "string")' >/dev/null 2>&1 <<<"$clean_json"; then
            tool_name="$(jq -r '.tool' <<<"$clean_json")"
            tool_args="$(jq -c '.arguments // {}' <<<"$clean_json")"
        else
            local native_tool_name
            local native_tool_args
            native_tool_name="$(jq -r '.choices[0].message.tool_calls[0].function.name // empty' <<<"$response")"
            native_tool_args="$(jq -c '.choices[0].message.tool_calls[0].function.arguments // {}' <<<"$response")"
            if [[ -n "$native_tool_name" ]]; then
                tool_name="$native_tool_name"
                if jq -e 'type == "string"' >/dev/null 2>&1 <<<"$native_tool_args"; then
                    local native_tool_args_text
                    native_tool_args_text="$(jq -r '.' <<<"$native_tool_args")"
                    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$native_tool_args_text"; then
                        tool_args="$(jq -c '.' <<<"$native_tool_args_text")"
                    else
                        tool_args="{}"
                    fi
                elif jq -e 'type == "object"' >/dev/null 2>&1 <<<"$native_tool_args"; then
                    tool_args="$(jq -c '.' <<<"$native_tool_args")"
                fi
            fi
        fi

        if [[ -n "$tool_name" ]]; then
            if [[ "$RESULT_ONLY" == "0" ]]; then
                local tool_detail
                tool_detail="$(jq -r 'to_entries|map("\(.key)=\(.value|tostring|if length>50 then .[0:50]+"…" else . end)")|join(" ")' <<<"$tool_args" 2>/dev/null || true)"
                echo -e "\033[1;36m[Tool]\033[0m $tool_name${tool_detail:+ ($tool_detail)} \033[0;37m[${step_elapsed}s]\033[0m"
            fi
            ((MCP_REQUEST_ID += 1))
            MCP_CALL="$(jq -nc \
                --argjson id "$MCP_REQUEST_ID" \
                --arg name "$tool_name" \
                --argjson args "$tool_args" \
                '{jsonrpc:"2.0",id:$id,method:"tools/call",params:{name:$name,arguments:$args}}')"

            MCP_RESPONSE="$(call_mcp "$MCP_CALL")"
            if jq -e '.error' >/dev/null 2>&1 <<<"$MCP_RESPONSE"; then
                TOOL_RESULT="$(jq -r '.error.message // "MCP tool call failed"' <<<"$MCP_RESPONSE")"
            else
                TOOL_RESULT="$(jq -r '.result.content[0].text // "MCP tool returned no text"' <<<"$MCP_RESPONSE")"
            fi

            if [[ "$RESULT_ONLY" == "0" ]]; then
                echo -e "\033[1;32m[Observation]\033[0m ${TOOL_RESULT:0:240}"
            fi
            append_transcript "tool_call" "$tool_name"
            append_transcript "observation" "$TOOL_RESULT"

            local native_tool_calls
            native_tool_calls="$(jq -c '.choices[0].message.tool_calls // []' <<<"$response")"
            if jq -e 'length > 0' >/dev/null 2>&1 <<<"$native_tool_calls"; then
                local native_tool_call_id
                native_tool_call_id="$(jq -r '.[0].id // empty' <<<"$native_tool_calls")"
                MESSAGES="$(jq -c \
                    --arg ai "$ai_out" \
                    --arg observation "$TOOL_RESULT" \
                    --arg id "$native_tool_call_id" \
                    --argjson tool_calls "$native_tool_calls" '
                    . + [
                        {
                            role:"assistant",
                            content:(if $ai == "" then null else $ai end),
                            tool_calls:$tool_calls
                        },
                        (
                            {role:"tool",content:$observation}
                            + (if $id == "" then {} else {tool_call_id:$id} end)
                        )
                    ]
                ' <<<"$MESSAGES")"
            else
                MESSAGES="$(jq -c \
                    --arg ai "$ai_out" \
                    --arg observation "$TOOL_RESULT" '
                    . + [
                        {"role":"assistant","content":$ai},
                        {"role":"user","content":"Observation: "+$observation}
                    ]
                ' <<<"$MESSAGES")"
            fi
            save_state
            continue
        fi

        if [[ -z "$ai_out" ]]; then
            echo -e "\033[1;31m[Error]\033[0m The endpoint returned no assistant content."
            append_transcript "error" "The endpoint returned no assistant content"
            break
        fi

        if [[ "$RESULT_ONLY" == "1" ]]; then
            printf '%s\n' "$ai_out"
        else
            echo -e "\n\033[1;35m[Agent]\033[0m (${step_elapsed}s):\n$ai_out"
        fi
        MESSAGES="$(jq -c --arg ai "$ai_out" '
            . + [{"role":"assistant","content":$ai}]
        ' <<<"$MESSAGES")"
        save_state
        append_transcript "assistant" "$ai_out"
        return 0
    done

    if [[ "$iteration" -ge "$MAX_ITERATIONS" ]]; then
        if [[ "$RESULT_ONLY" == "1" ]]; then
            echo "Sub-agent reached maximum tool iterations ($MAX_ITERATIONS)." >&2
        else
            echo -e "\n\033[1;33m[Warning]\033[0m Reached maximum tool iterations ($MAX_ITERATIONS)."
        fi
        append_transcript "warning" "Reached maximum tool iterations"
    fi
}

COMPLEXITY="${AGNT_COMPLEXITY:-}"
if [[ -z "$COMPLEXITY" ]] && [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    [[ "$RESULT_ONLY" == "0" ]] && echo -e "\033[0;37m[checking task complexity...]\033[0m"
    COMPLEXITY="$(estimate_complexity "$(printf '%s ' "${POSITIONAL[@]}")")"
fi
COMPLEXITY="${COMPLEXITY:-complex}"

if [[ "$RESULT_ONLY" == "0" ]] && [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    mode_desc=""
    case "$COMPLEXITY" in
        trivial) mode_desc="direct answer, no tools" ;;
        moderate) mode_desc="inspect tools, up to 5 steps" ;;
        *) mode_desc="full tools, up to $MAX_ITERATIONS steps" ;;
    esac
    echo -e "\033[1;34m[complexity: $COMPLEXITY | $mode_desc]\033[0m"
fi

case "$COMPLEXITY" in
    trivial)
        TOOLS='[]'
        MAX_ITERATIONS=1
        # Only reset the system prompt for sessions that have no prior conversation.
        if [[ "$AGENT_MODE" != "plan" ]] && [[ "$(jq 'length' <<<"$MESSAGES")" -le 1 ]]; then
            SYSTEM_PROMPT="You are a helpful assistant. Reply directly in plain text without tool calls. Never invent installed skills, files, line numbers, URLs or repository facts. Use only verified context, and say when information cannot be verified."
            MESSAGES="$(jq -c --arg sys "$SYSTEM_PROMPT" '
                if length > 0 and .[0].role == "system" then .[0].content = $sys
                else [{role:"system",content:$sys}] + .
                end
            ' <<<"$MESSAGES")"
        fi
        ;;
    moderate)
        TOOLS="$(jq -c '[.[]|select(.function.name|IN("list_dir","file_read","sys_exec","codebase_search","git_status","git_diff","git_log","official_doc_fetch"))]' <<<"$TOOLS")"
        MAX_ITERATIONS=5
        ;;
esac

if [[ "$AGENT_MODE" == "plan" ]]; then
    TOOLS="$(jq -c '[.[]|select(.function.name|IN("list_dir","file_read","repo_map","codebase_search","git_status","git_diff","git_log","official_doc_fetch"))]' <<<"$TOOLS")"
    MAX_ITERATIONS=10
    if [[ "$RESULT_ONLY" == "0" ]]; then
        echo -e "\033[1;34m[mode: plan | read-only tools]\033[0m"
    fi
elif [[ "$RESULT_ONLY" == "0" ]]; then
    echo -e "\033[1;34m[mode: act | edits require approval]\033[0m"
fi

if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    PROMPT="$(printf '%s ' "${POSITIONAL[@]}")"
    PROMPT="${PROMPT% }"
    process_turn "$PROMPT"
else
    if [[ "$RESULT_ONLY" == "0" ]]; then
        echo -e "\033[1;34mInteractive AGNT session:\033[0m $SESSION_ID"
        echo "Workspace: $WORKSPACE"
        echo "Commands: exit, quit, /clear, /compact, /session"
    fi

    while true; do
        echo -ne "\n\033[1;33mYou > \033[0m"
        if ! IFS= read -r user_input; then
            break
        fi
        [[ "$user_input" == "exit" || "$user_input" == "quit" ]] && break
        [[ -z "$user_input" ]] && continue

        case "$user_input" in
            /clear)
                MESSAGES="$(jq -nc --arg sys "$SYSTEM_PROMPT" '[{"role":"system","content":$sys}]')"
                save_state
                echo "Conversation memory cleared."
                continue
                ;;
            /session)
                echo "Session: $SESSION_ID"
                echo "State: $STATE_FILE"
                echo "Transcript: $TRANSCRIPT_FILE"
                continue
                ;;
            /compact)
                compact_context 1
                continue
                ;;
        esac

        process_turn "$user_input"
    done
fi
