#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
WORKSPACE="${AGNT_WORKSPACE:-$AGNT_DIR}"
CHAT_URL="${AGNT_CHAT_URL:-http://host.containers.internal:11434/v1/chat/completions}"
MODEL="${AGNT_OLLAMA_MODEL:-${AGNT_MODEL_NAME:-mistral}}"

usage() {
    cat <<EOF
Usage: vscode-smoke.sh [options]

Options:
  --workspace PATH
  --chat-url URL
  --model NAME
  -h, --help

Check endpoint, Ollama model, MCP protocol and workspace file access from
inside a project devcontainer. This script does not start, pull or install
anything.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "vscode-smoke.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --chat-url)
            [[ $# -ge 2 ]] || {
                echo "vscode-smoke.sh: --chat-url requires a URL" >&2
                exit 2
            }
            CHAT_URL="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "vscode-smoke.sh: --model requires a name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "vscode-smoke.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ ! -f /.dockerenv && ! -f /run/.containerenv ]]; then
    echo "vscode-smoke.sh: run this check inside the project devcontainer." >&2
    exit 1
fi
if [[ ! -d "$WORKSPACE" ]]; then
    echo "vscode-smoke.sh: workspace not found: $WORKSPACE" >&2
    exit 1
fi
WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"

for dependency in curl jq; do
    if ! command -v "$dependency" >/dev/null 2>&1; then
        echo "vscode-smoke.sh: $dependency is required." >&2
        exit 1
    fi
done

MCP_SERVER=""
if [[ -f /opt/agnt/mcp_server.sh ]]; then
    MCP_SERVER="/opt/agnt/mcp_server.sh"
elif [[ -f "$AGNT_DIR/mcp_server.sh" ]]; then
    MCP_SERVER="$AGNT_DIR/mcp_server.sh"
else
    echo "vscode-smoke.sh: MCP server not found." >&2
    exit 1
fi

TAGS_URL=""
SHOW_URL=""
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

echo "Workspace: $WORKSPACE"
echo "Chat endpoint: $CHAT_URL"
echo "Ollama model: $MODEL"
echo "MCP server: $MCP_SERVER"

TAGS_BODY="$(curl -fsS --max-time 10 "$TAGS_URL")"
if ! jq -e --arg model "$MODEL" '
    any(.models[]?;
        (.name == $model)
        or (.name | startswith($model + ":")))
' >/dev/null <<<"$TAGS_BODY"; then
    echo "Smoke check failed: model not present." >&2
    exit 1
fi
echo "PASS: runner endpoint reachable and model present"

SHOW_BODY="$(curl -fsS --max-time 10 \
    -H "Content-Type: application/json" \
    --data-binary "$(jq -nc --arg model "$MODEL" '{model:$model}')" \
    "$SHOW_URL")"
if ! jq -e '.capabilities | index("tools")' >/dev/null 2>&1 <<<"$SHOW_BODY"; then
    echo "Smoke check failed: model does not advertise tool calling." >&2
    exit 1
fi
echo "PASS: model advertises tool calling"

CHAT_PAYLOAD="$(jq -nc \
    --arg model "$MODEL" \
    '{
        model:$model,
        messages:[
            {role:"system",content:"Reply exactly: CHAT_OK"},
            {role:"user",content:"Reply exactly: CHAT_OK"}
        ],
        stream:false,
        temperature:0
    }')"
CHAT_BODY="$(curl -fsS --max-time 120 \
    -H "Content-Type: application/json" \
    --data-binary "$CHAT_PAYLOAD" \
    "$CHAT_URL")"
CHAT_TEXT="$(jq -r '.choices[0].message.content // .choices[0].text // empty' <<<"$CHAT_BODY")"
if [[ -z "$CHAT_TEXT" ]]; then
    echo "Smoke check failed: chat completion returned no text." >&2
    exit 1
fi
echo "PASS: chat completion returned text"

TOOL_PAYLOAD="$(jq -nc \
    --arg model "$MODEL" \
    '{
        model:$model,
        messages:[
            {role:"system",content:"Use available tools when they are appropriate. When a tool matches the task, call it instead of answering from memory."},
            {role:"user",content:"Call agnt_tool_proof once with value AGNT_TOOL_OK."}
        ],
        tools:[
            {
                type:"function",
                function:{
                    name:"agnt_tool_proof",
                    description:"Return the supplied proof value.",
                    parameters:{
                        type:"object",
                        properties:{
                            value:{type:"string"}
                        },
                        required:["value"],
                        additionalProperties:false
                    }
                }
            }
        ],
        stream:false,
        temperature:0
    }')"
TOOL_BODY="$(curl -fsS --max-time 120 \
    -H "Content-Type: application/json" \
    --data-binary "$TOOL_PAYLOAD" \
    "$CHAT_URL")"
if ! jq -e '
    .choices[0].message.tool_calls[0].function.name == "agnt_tool_proof"
    and (.choices[0].message.tool_calls[0].function.arguments | fromjson | .value == "AGNT_TOOL_OK")
' >/dev/null 2>&1 <<<"$TOOL_BODY"; then
    echo "Smoke check failed: Chat Completions tool negotiation did not return the proof tool call." >&2
    exit 1
fi

TOOL_CALL_ID="$(jq -r '.choices[0].message.tool_calls[0].id // empty' <<<"$TOOL_BODY")"
TOOL_CALLS="$(jq -c '.choices[0].message.tool_calls // []' <<<"$TOOL_BODY")"
FOLLOWUP_PAYLOAD="$(jq -nc \
    --arg model "$MODEL" \
    --arg id "$TOOL_CALL_ID" \
    --argjson tool_calls "$TOOL_CALLS" \
    '{
        model:$model,
        messages:[
            {role:"system",content:"A tool result has been supplied. Use it in your final answer."},
            {role:"assistant",content:null,tool_calls:$tool_calls},
            (
                {role:"tool",content:"AGNT_TOOL_OK"}
                + (if $id == "" then {} else {tool_call_id:$id} end)
            )
        ],
        stream:false,
        temperature:0
    }')"
FOLLOWUP_BODY="$(curl -fsS --max-time 120 \
    -H "Content-Type: application/json" \
    --data-binary "$FOLLOWUP_PAYLOAD" \
    "$CHAT_URL")"
FOLLOWUP_TEXT="$(jq -r '.choices[0].message.content // empty' <<<"$FOLLOWUP_BODY")"
if [[ "$FOLLOWUP_TEXT" != *"AGNT_TOOL_OK"* ]]; then
    echo "Smoke check failed: Chat Completions did not incorporate the tool result." >&2
    exit 1
fi
echo "PASS: Chat Completions natural tool choice and tool-result follow-up"

PROOF_REL=".tmp/agnt-mcp-write-proof-$$.txt"
PROOF_ABS="$WORKSPACE/$PROOF_REL"
mkdir -p -- "$WORKSPACE/.tmp"
rm -f -- "$PROOF_ABS"
trap 'rm -f -- "$PROOF_ABS"' EXIT

MCP_OUTPUT="$(printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-25","capabilities":{},"clientInfo":{"name":"vscode-smoke","version":"1"}}}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"file_read","arguments":{"path":".mcp.json"}}}' \
    "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"codebase_search\",\"arguments\":{\"query\":\"mcpServers\",\"path\":\".\",\"glob\":\"*.json\",\"limit\":20}}}" \
    '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"git_status","arguments":{}}}' \
    "{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"tools/call\",\"params\":{\"name\":\"file_write\",\"arguments\":{\"path\":\"$PROOF_REL\",\"content\":\"proof-v1\"}}}" \
    "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"file_replace\",\"arguments\":{\"path\":\"$PROOF_REL\",\"old_text\":\"proof-v1\",\"new_text\":\"proof-v2\"}}}" \
    "{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"file_read\",\"arguments\":{\"path\":\"$PROOF_REL\"}}}" \
    '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"official_doc_fetch","arguments":{"url":"https://code.visualstudio.com/docs/agent-customization/mcp-servers","max_bytes":2048}}}' \
    '{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"official_doc_fetch","arguments":{"url":"https://example.com/not-official","max_bytes":2048}}}' \
    '{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"file_read","arguments":{"path":".github/agents/agnt.agent.md"}}}' \
    | AGNT_WORKSPACE="$WORKSPACE" \
        AGNT_AGENT_MODE=act \
        AGNT_APPROVAL_MODE=allow \
        "$MCP_SERVER")"

if ! jq -e '.id == 1 and .result.serverInfo.name == "host-coder-mcp"' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 1)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP initialize response invalid." >&2
    exit 1
fi

if ! jq -e \
    '.id == 2
        and any(.result.tools[]?; .name == "file_read")
        and any(.result.tools[]?; .name == "list_dir")
        and any(.result.tools[]?; .name == "codebase_search")
        and any(.result.tools[]?; .name == "git_status")
        and any(.result.tools[]?; .name == "file_write")
        and any(.result.tools[]?; .name == "file_replace")
        and any(.result.tools[]?; .name == "official_doc_fetch")' \
    >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 2)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP tool list is incomplete." >&2
    exit 1
fi

if ! jq -e \
    '.id == 3 and (.result.content[0].text | length > 0)' \
    >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 3)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP workspace read failed." >&2
    exit 1
fi
echo "PASS: MCP initialize, tool list and workspace read"

if ! jq -e '.id == 4 and (.result.content[0].text | contains("mcpServers"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 4)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP codebase search failed." >&2
    exit 1
fi

if ! jq -e '.id == 5 and (.result.content[0].text | length > 0)' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 5)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP Git status failed." >&2
    exit 1
fi

if ! jq -e '.id == 6 and (.result.content[0].text | contains("File written successfully"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 6)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP file create failed." >&2
    exit 1
fi

if ! jq -e '.id == 7 and (.result.content[0].text | contains("Exact text replaced successfully"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 7)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP file replace failed." >&2
    exit 1
fi

if ! jq -e '.id == 8 and (.result.content[0].text == "proof-v2")' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 8)' 2>/dev/null)"; then
    echo "Smoke check failed: MCP file verification failed." >&2
    exit 1
fi

if ! jq -e '.id == 9 and (.result.content[0].text | startswith("Fetched official documentation:"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 9)' 2>/dev/null)"; then
    echo "Smoke check failed: official documentation fetch failed." >&2
    exit 1
fi

if ! jq -e '.id == 10 and (.result.content[0].text | contains("not in the official documentation allowlist"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 10)' 2>/dev/null)"; then
    echo "Smoke check failed: official documentation allowlist rejection failed." >&2
    exit 1
fi

if ! jq -e '.id == 11 and (.result.content[0].text | contains("agnt/*")) and (.result.content[0].text | contains("edit"))' >/dev/null 2>&1 \
    <<<"$(printf '%s\n' "$MCP_OUTPUT" | jq -c 'select(.id == 11)' 2>/dev/null)"; then
    echo "Smoke check failed: AGNT workspace agent is missing edit or MCP tools." >&2
    exit 1
fi

echo "PASS: MCP codebase search"
echo "PASS: MCP Git status"
echo "PASS: MCP file create, replace and read"
echo "PASS: MCP official documentation fetch"
echo "PASS: MCP official documentation allowlist"
echo "PASS: AGNT custom agent edit and MCP tool configuration"
echo "PASS: AGNT VS Code container smoke check"
