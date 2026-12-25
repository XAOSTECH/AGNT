#!/usr/bin/env bash

set -u
set -o pipefail

AGNT_WORKSPACE="${AGNT_WORKSPACE:-$PWD}"
APPROVAL_MODE="${AGNT_APPROVAL_MODE:-ask}"
AGENT_MODE="${AGNT_AGENT_MODE:-act}"
MAX_FILE_BYTES="${AGNT_MAX_FILE_BYTES:-1048576}"
ALLOW_EXEC="${AGNT_MCP_ALLOW_EXEC:-0}"
EXEC_TIMEOUT="${AGNT_MCP_EXEC_TIMEOUT:-30}"
AGNT_LOG="${AGNT_LOG:-/tmp/agnt-mcp.log}"
AGNT_DIR="${AGNT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
AGENT_SH="${AGNT_AGENT_SH:-$AGNT_DIR/agent.sh}"
SESSIONS_DIR="${AGNT_SESSIONS_DIR:-$AGNT_DIR/sessions}"
PARENT_SESSION_ID="${AGNT_SESSION_ID:-default}"
PARENT_SESSION_DIR="${AGNT_SESSION_DIR:-}"
if [[ -z "$PARENT_SESSION_DIR" ]]; then
    PARENT_SESSION_DIR="$SESSIONS_DIR/$PARENT_SESSION_ID"
fi
CHECKPOINT_DIR="${AGNT_CHECKPOINT_DIR:-$PARENT_SESSION_DIR/checkpoints}"
SUBAGENT_DEPTH="${AGNT_SUBAGENT_DEPTH:-0}"
MAX_SUBAGENT_DEPTH="${AGNT_MAX_SUBAGENT_DEPTH:-2}"
MAX_SUBAGENTS="${AGNT_MAX_SUBAGENTS:-3}"
SUBAGENT_MAX_ITERATIONS="${AGNT_SUBAGENT_MAX_ITERATIONS:-10}"
SUBAGENT_TIMEOUT="${AGNT_SUBAGENT_TIMEOUT:-900}"
SUBAGENT_MAX_OUTPUT="${AGNT_SUBAGENT_MAX_OUTPUT:-16384}"
MAX_SUBAGENT_BATCH="${AGNT_MAX_SUBAGENT_BATCH:-3}"
ALLOW_SUBAGENTS="${AGNT_ALLOW_SUBAGENTS:-1}"
SUBAGENT_CONTEXT_MESSAGES="${AGNT_SUBAGENT_CONTEXT_MESSAGES:-40}"

exec 2>>"$AGNT_LOG"

if [[ ! -d "$AGNT_WORKSPACE" ]]; then
    echo "AGNT workspace not found: $AGNT_WORKSPACE" >&2
    exit 2
fi
ROOT="$(cd -- "$AGNT_WORKSPACE" && pwd -P)"

case "$AGENT_MODE" in
    plan | act)
        ;;
    *)
        echo "Invalid AGNT_AGENT_MODE: $AGENT_MODE" >&2
        exit 2
        ;;
esac

send_result() {
    local id="$1"
    local text="$2"
    jq -nc \
        --argjson id "$id" \
        --arg text "$text" \
        '{jsonrpc:"2.0",id:$id,result:{content:[{type:"text",text:$text}]}}'
}

send_error() {
    local id="$1"
    local message="$2"
    jq -nc \
        --argjson id "$id" \
        --arg message "$message" \
        '{jsonrpc:"2.0",id:$id,error:{code:-32602,message:$message}}'
}

resolve_path() {
    local path="$1"
    local candidate

    if [[ "$path" == /* ]]; then
        candidate="$path"
    else
        candidate="$ROOT/$path"
    fi

    realpath -m -- "$candidate"
}

path_is_in_workspace() {
    local path="$1"
    [[ "$path" == "$ROOT" || "$path" == "$ROOT/"* ]]
}

checkpoint_mutation() {
    local status="$1"
    local resolved="$2"
    local original="$3"
    local rel="${resolved#"$ROOT"/}"
    [[ -n "$rel" ]] || rel="."

    local id
    id="$(date -u +%Y%m%dT%H%M%SZ)-${RANDOM}"
    local checkpoint_path="$CHECKPOINT_DIR/$id"
    mkdir -p -- "$checkpoint_path"

    if [[ "$status" == "modified" && -f "$original" ]]; then
        cp -p -- "$original" "$checkpoint_path/original"
    fi

    jq -nc \
        --arg id "$id" \
        --arg status "$status" \
        --arg path "$rel" \
        --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{id:$id,status:$status,path:$path,time:$time}' \
        >"$checkpoint_path/state.json"

    CHECKPOINT_ID="$id"
}

list_checkpoints() {
    mkdir -p -- "$CHECKPOINT_DIR"
    local output="No checkpoints found."
    local count=0
    local state
    if [[ -d "$CHECKPOINT_DIR" ]]; then
        local -a states=()
        while IFS= read -r -d '' state; do
            states+=("$state")
        done < <(find "$CHECKPOINT_DIR" -mindepth 2 -maxdepth 2 -name state.json -print0 2>/dev/null | sort -z)
        if ((${#states[@]} > 0)); then
            output="Checkpoints:"
            for state in "${states[@]}"; do
                [[ -f "$state" ]] || continue
                local id status path time
                id="$(jq -r '.id // ""' "$state" 2>/dev/null)"
                status="$(jq -r '.status // ""' "$state" 2>/dev/null)"
                path="$(jq -r '.path // ""' "$state" 2>/dev/null)"
                time="$(jq -r '.time // ""' "$state" 2>/dev/null)"
                [[ -n "$id" && -n "$path" ]] || continue
                output+=$'\n'"- $id | $status | $path | $time"
                ((count += 1))
            done
            if ((count == 0)); then
                output="No checkpoints found."
            fi
        fi
    fi
    printf '%s' "$output"
}

restore_checkpoint() {
    local id="$1"
    [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || {
        RESTORE_RESULT="Invalid checkpoint ID."
        return 0
    }

    local checkpoint_path="$CHECKPOINT_DIR/$id"
    local state="$checkpoint_path/state.json"
    [[ -f "$state" ]] || {
        RESTORE_RESULT="Checkpoint not found: $id"
        return 0
    }

    local status path
    status="$(jq -r '.status // ""' "$state" 2>/dev/null)"
    path="$(jq -r '.path // ""' "$state" 2>/dev/null)"
    [[ -n "$status" && -n "$path" ]] || {
        RESTORE_RESULT="Checkpoint state is invalid: $id"
        return 0
    }

    local resolved
    resolved="$(resolve_path "$path")"
    if ! path_is_in_workspace "$resolved"; then
        RESTORE_RESULT="Checkpoint path is outside the workspace: $path"
        return 0
    fi

    if [[ "$status" == "created" ]]; then
        if [[ -e "$resolved" ]] && ask_operator "restoring checkpoint $id by removing $path"; then
            rm -f -- "$resolved"
            RESTORE_RESULT="Checkpoint restored: $id removed $path"
        else
            RESTORE_RESULT="Checkpoint restore denied or file already absent: $id"
        fi
    elif [[ "$status" == "modified" && -f "$checkpoint_path/original" ]]; then
        if ask_operator "restoring checkpoint $id over $path"; then
            mkdir -p -- "$(dirname -- "$resolved")"
            cp -p -- "$checkpoint_path/original" "$resolved"
            RESTORE_RESULT="Checkpoint restored: $id restored $path"
        else
            RESTORE_RESULT="Checkpoint restore denied: $id"
        fi
    else
        RESTORE_RESULT="Checkpoint cannot be restored: $id"
    fi
}

ask_operator() {
    local action="$1"

    case "$APPROVAL_MODE" in
        allow)
            return 0
            ;;
        deny)
            return 1
            ;;
        ask)
            ;;
        *)
            echo "Invalid AGNT_APPROVAL_MODE: $APPROVAL_MODE" >&2
            return 1
            ;;
    esac

    if [[ ! -r /dev/tty || ! -w /dev/tty ]]; then
        echo "Action denied: no interactive operator terminal." >&2
        return 1
    fi

    printf '\nAllow %s? (y/N): ' "$action" >/dev/tty
    local confirmation=""
    IFS= read -r -n 1 confirmation </dev/tty
    printf '\n' >/dev/tty
    [[ "$confirmation" =~ ^[Yy]$ ]]
}

spawn_subagent_task() {
    local task="$1"
    local name="${2:-}"

    if [[ "${ALLOW_SUBAGENTS:-1}" != "1" ]]; then
        SUBAGENT_RESULT='{"status":"denied","result":"Sub-agent spawning is disabled."}'
        return 0
    fi

    if [[ ! "$SUBAGENT_DEPTH" =~ ^[0-9]+$ || ! "$MAX_SUBAGENT_DEPTH" =~ ^[0-9]+$ ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Invalid sub-agent depth configuration."}'
        return 0
    fi
    if [[ ! "$MAX_SUBAGENTS" =~ ^[0-9]+$
        || ! "$SUBAGENT_MAX_ITERATIONS" =~ ^[0-9]+$
        || ! "$SUBAGENT_TIMEOUT" =~ ^[0-9]+$
        || ! "$SUBAGENT_MAX_OUTPUT" =~ ^[0-9]+$ ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Invalid sub-agent resource limit."}'
        return 0
    fi
    if [[ ! -x "$AGENT_SH" ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Host agent.sh is not available for sub-agent spawning."}'
        return 0
    fi

    if ((SUBAGENT_DEPTH >= MAX_SUBAGENT_DEPTH)); then
        SUBAGENT_RESULT='{"status":"denied","result":"Maximum sub-agent depth reached."}'
        return 0
    fi

    if [[ -z "$PARENT_SESSION_DIR" ]]; then
        PARENT_SESSION_DIR="$SESSIONS_DIR/$PARENT_SESSION_ID"
    fi
    mkdir -p -- "$PARENT_SESSION_DIR"

    local count_file="$PARENT_SESSION_DIR/subagents.count"
    local registry_file="$PARENT_SESSION_DIR/subagents.jsonl"
    local count=0
    if [[ -f "$count_file" ]]; then
        count="$(cat -- "$count_file" 2>/dev/null || printf '0')"
    fi
    [[ "$count" =~ ^[0-9]+$ ]] || count=0

    if ((count >= MAX_SUBAGENTS)); then
        SUBAGENT_RESULT='{"status":"denied","result":"Maximum sub-agent count reached for this parent session."}'
        return 0
    fi

    if [[ ${#task} -eq 0 ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Sub-agent task cannot be empty."}'
        return 0
    fi
    if [[ ${#task} -gt 65536 ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Sub-agent task exceeds the 65536-character limit."}'
        return 0
    fi

    local slug
    if [[ -n "$name" ]]; then
        slug="$(printf '%s' "$name" | sed -E 's/[^A-Za-z0-9._-]+/_/g' | cut -c1-40)"
    else
        slug="task"
    fi
    [[ -n "$slug" ]] || slug="task"

    local timestamp
    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    local child_id="sub-${slug}-${timestamp}-${RANDOM}"
    local next_depth=$((SUBAGENT_DEPTH + 1))
    local next_count=$((count + 1))
    printf '%s\n' "$next_count" >"${count_file}.tmp"
    mv -f -- "${count_file}.tmp" "$count_file"

    jq -nc \
        --arg event "started" \
        --arg parent "$PARENT_SESSION_ID" \
        --arg id "$child_id" \
        --arg name "$name" \
        --arg task "$task" \
        --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --argjson depth "$next_depth" \
        '{event:$event,parent:$parent,id:$id,name:$name,task:$task,depth:$depth,time:$time}' \
        >>"$registry_file"

    local output_file
    output_file="$(mktemp "$PARENT_SESSION_DIR/subagent-output.XXXXXX")"
    local status=0

    if command -v timeout >/dev/null 2>&1; then
        timeout --signal=TERM --kill-after=5s "${SUBAGENT_TIMEOUT}s" env \
            AGNT_RESULT_ONLY=1 \
            AGNT_SUBAGENT_DEPTH="$next_depth" \
            AGNT_MAX_SUBAGENT_DEPTH="$MAX_SUBAGENT_DEPTH" \
            AGNT_MAX_SUBAGENTS="$MAX_SUBAGENTS" \
            AGNT_SUBAGENT_MAX_ITERATIONS="${SUBAGENT_MAX_ITERATIONS}" \
            AGNT_SUBAGENT_TIMEOUT="$SUBAGENT_TIMEOUT" \
            AGNT_SUBAGENT_MAX_OUTPUT="$SUBAGENT_MAX_OUTPUT" \
            AGNT_CONTEXT_MESSAGES="$SUBAGENT_CONTEXT_MESSAGES" \
            AGNT_SUBAGENT_PARENT_DIR="$PARENT_SESSION_DIR" \
            AGNT_PARENT_SESSION_ID="$PARENT_SESSION_ID" \
            AGNT_SESSIONS_DIR="$SESSIONS_DIR" \
            AGNT_SESSION_ID="$child_id" \
            AGNT_SESSION_DIR="$PARENT_SESSION_DIR/subagents/$child_id" \
            AGNT_SUBAGENT_REGISTRY="$PARENT_SESSION_DIR/subagents/$child_id/subagents.jsonl" \
            AGNT_WORKSPACE="$ROOT" \
            AGNT_APPROVAL_MODE="$APPROVAL_MODE" \
            AGNT_MCP_ALLOW_EXEC="$ALLOW_EXEC" \
            AGNT_MCP_EXEC_TIMEOUT="$EXEC_TIMEOUT" \
            AGNT_AGENT_MODE="$AGENT_MODE" \
            AGNT_API_URL="${AGNT_API_URL:-}" \
            AGNT_MODEL_NAME="${AGNT_MODEL_NAME:-}" \
            LLAMA_API_URL="${LLAMA_API_URL:-}" \
            AGNT_RUNTIME="${AGNT_RUNTIME:-llama}" \
            "$AGENT_SH" --session "$child_id" --workspace "$ROOT" --result-only "$task" \
            >"$output_file" 2>&1 || status=$?
    else
        env \
            AGNT_RESULT_ONLY=1 \
            AGNT_SUBAGENT_DEPTH="$next_depth" \
            AGNT_MAX_SUBAGENT_DEPTH="$MAX_SUBAGENT_DEPTH" \
            AGNT_MAX_SUBAGENTS="$MAX_SUBAGENTS" \
            AGNT_SUBAGENT_MAX_ITERATIONS="${SUBAGENT_MAX_ITERATIONS}" \
            AGNT_SUBAGENT_TIMEOUT="$SUBAGENT_TIMEOUT" \
            AGNT_SUBAGENT_MAX_OUTPUT="$SUBAGENT_MAX_OUTPUT" \
            AGNT_CONTEXT_MESSAGES="$SUBAGENT_CONTEXT_MESSAGES" \
            AGNT_SUBAGENT_PARENT_DIR="$PARENT_SESSION_DIR" \
            AGNT_PARENT_SESSION_ID="$PARENT_SESSION_ID" \
            AGNT_SESSIONS_DIR="$SESSIONS_DIR" \
            AGNT_SESSION_ID="$child_id" \
            AGNT_SESSION_DIR="$PARENT_SESSION_DIR/subagents/$child_id" \
            AGNT_SUBAGENT_REGISTRY="$PARENT_SESSION_DIR/subagents/$child_id/subagents.jsonl" \
            AGNT_WORKSPACE="$ROOT" \
            AGNT_APPROVAL_MODE="$APPROVAL_MODE" \
            AGNT_MCP_ALLOW_EXEC="$ALLOW_EXEC" \
            AGNT_MCP_EXEC_TIMEOUT="$EXEC_TIMEOUT" \
            AGNT_AGENT_MODE="$AGENT_MODE" \
            AGNT_API_URL="${AGNT_API_URL:-}" \
            AGNT_MODEL_NAME="${AGNT_MODEL_NAME:-}" \
            LLAMA_API_URL="${LLAMA_API_URL:-}" \
            AGNT_RUNTIME="${AGNT_RUNTIME:-llama}" \
            "$AGENT_SH" --session "$child_id" --workspace "$ROOT" --result-only "$task" \
            >"$output_file" 2>&1 || status=$?
    fi

    local result
    result="$(sed -E 's/\x1B\[[0-9;]*[[:alpha:]]//g' "$output_file" | tr -d '\r' | head -c "$SUBAGENT_MAX_OUTPUT")"
    [[ -n "$result" ]] || result="Sub-agent returned no final result."

    local result_status="completed"
    if ((status == 124 || status == 137)); then
        result_status="timeout"
    elif ((status != 0)); then
        result_status="error"
    fi

    jq -nc \
        --arg event "completed" \
        --arg parent "$PARENT_SESSION_ID" \
        --arg id "$child_id" \
        --arg status "$result_status" \
        --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --arg result "$result" \
        --argjson exit_code "$status" \
        '{event:$event,parent:$parent,id:$id,status:$status,exit_code:$exit_code,time:$time,result:$result}' \
        >>"$registry_file"

    rm -f -- "$output_file"

    SUBAGENT_RESULT="$(jq -nc \
        --arg id "$child_id" \
        --arg status "$result_status" \
        --argjson depth "$next_depth" \
        --arg result "$result" \
        '{id:$id,status:$status,depth:$depth,result:$result}')"
}

spawn_subagent_batch() {
    local tasks_json="$1"

    if [[ ! "$MAX_SUBAGENT_BATCH" =~ ^[0-9]+$ ]]; then
        SUBAGENT_RESULT='{"status":"error","result":"Invalid sub-agent batch limit."}'
        return 0
    fi

    if ! jq -e --argjson limit "$MAX_SUBAGENT_BATCH" 'type == "array" and length > 0 and length <= $limit' >/dev/null 2>&1 <<<"$tasks_json"; then
        SUBAGENT_RESULT='{"status":"error","result":"spawn_subagents requires a non-empty array within the batch limit."}'
        return 0
    fi

    local batch='[]'
    local item name task
    while IFS= read -r item; do
        [[ -n "$item" ]] || continue
        name="$(jq -r '.name // ""' <<<"$item")"
        task="$(jq -r '.task // ""' <<<"$item")"
        spawn_subagent_task "$task" "$name"
        batch="$(jq -c --argjson result "$SUBAGENT_RESULT" '. + [$result]' <<<"$batch")"
    done < <(jq -c '.[]' <<<"$tasks_json")

    SUBAGENT_RESULT="$batch"
}

arg_is_in_workspace() {
    local arg="$1"
    local resolved
    resolved="$(resolve_path "$arg")"
    path_is_in_workspace "$resolved"
}

plan_command_is_allowed() {
    local command_name="$1"
    shift

    case "$command_name" in
        git)
            [[ $# -gt 0 ]] || return 1
            case "$1" in
                status | diff | log | show | grep | branch | rev-parse | ls-files | check-ignore | check-ref-format)
                    return 0
                    ;;
                *)
                    return 1
                    ;;
            esac
            ;;
        ls | pwd | find | rg | grep | cat | head | tail | wc | stat | file | which | jq | sed | awk | sort | cut | tr | diff | test | true | false | env | printf | echo | dirname | basename | realpath | uname | date | nproc | lscpu | free | df | du | ps)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

command_is_allowed() {
    local command_name="$1"
    shift

    case "$command_name" in
        git)
            [[ $# -gt 0 ]] || return 1
            case "$1" in
                status | diff | log | show | grep | branch | rev-parse | ls-files | check-ignore | check-ref-format)
                    return 0
                    ;;
                *)
                    [[ "$ALLOW_EXEC" == "1" ]] && return 0
                    return 1
                    ;;
            esac
            ;;
        ls | pwd | find | rg | grep | cat | head | tail | wc | stat | file | which | jq | sed | awk | sort | cut | tr | diff | test | true | false | env | printf | echo | dirname | basename | realpath | uname | date | nproc | lscpu | free | df | du | ps)
            return 0
            ;;
        bash | sh | make | cmake | ninja | cargo | go | python | python3 | node | npm | npx | pytest)
            [[ "$ALLOW_EXEC" == "1" ]] && return 0
            return 1
            ;;
        *)
            return 1
            ;;
    esac
}

execute_command() {
    local command="$1"

    case "$command" in
        *';'* | *'|'* | *'>'* | *'<'* | *'&'* | *'`'* | *'$('*)
            echo "Shell operators are not permitted in sys_exec."
            return 1
            ;;
    esac

    local -a argv=()
    read -r -a argv <<<"$command"
    [[ ${#argv[@]} -gt 0 ]] || {
        echo "The command is empty."
        return 1
    }

    local command_name="${argv[0]}"
    if [[ "$AGENT_MODE" == "plan" ]]; then
        plan_command_is_allowed "$command_name" "${argv[@]:1}" || {
            echo "Plan mode denies mutating or build commands: $command_name"
            return 1
        }
    else
        command_is_allowed "$command_name" "${argv[@]:1}" || {
            echo "Command is not allowed: $command_name"
            return 1
        }
    fi

    local arg
    local resolved_arg=""
    local option_value=""
    for arg in "${argv[@]:1}"; do
        case "$arg" in
            -C | --git-dir=* | --work-tree=* | -exec | -execdir | -ok | -okdir | -c)
                echo "This command argument is not allowed: $arg"
                return 1
                ;;
            -*)
                option_value="${arg#*=}"
                if [[ "$option_value" == /* ]]; then
                    arg_is_in_workspace "$option_value" || {
                        echo "Absolute path is outside the workspace: $arg"
                        return 1
                    }
                elif [[ "$option_value" == .. || "$option_value" == . || "$option_value" == ../* || "$option_value" == */../* ]]; then
                    echo "Relative path is outside the workspace: $arg"
                    return 1
                fi
                ;;
            /*)
                arg_is_in_workspace "$arg" || {
                    echo "Absolute path is outside the workspace: $arg"
                    return 1
                }
                ;;
            .. | . | ../* | */../*)
                echo "Relative path is outside the workspace: $arg"
                return 1
                ;;
            *)
                resolved_arg="$(resolve_path "$arg")"
                path_is_in_workspace "$resolved_arg" || {
                    echo "Relative path is outside the workspace: $arg"
                    return 1
                }
                ;;
        esac
    done

    local executable
    executable="$(command -v -- "$command_name" 2>/dev/null)" || {
        echo "Executable not found: $command_name"
        return 1
    }

    local raw_output=""
    if command -v timeout >/dev/null 2>&1; then
        raw_output="$(cd -- "$ROOT" && timeout "${EXEC_TIMEOUT}s" "$executable" "${argv[@]:1}" 2>&1)"
    else
        raw_output="$(cd -- "$ROOT" && "$executable" "${argv[@]:1}" 2>&1)"
    fi
    local status=$?

    [[ -n "$raw_output" ]] || raw_output="Command completed with no output."
    printf '%s' "$raw_output"
    return "$status"
}

while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$line"; then
        echo "Ignoring malformed JSON-RPC input." >&2
        continue
    fi

    id="$(jq -c '.id // null' <<<"$line")"
    method="$(jq -r '.method // empty' <<<"$line")"

    if [[ "$method" == "initialize" ]]; then
        jq -nc \
            --argjson id "$id" \
            '{jsonrpc:"2.0",id:$id,result:{protocolVersion:"2024-11-25",capabilities:{tools:{}},serverInfo:{name:"host-coder-mcp",version:"2.0"}}}'
        continue
    fi

    if [[ "$method" == "ping" ]]; then
        jq -nc \
            --argjson id "$id" \
            '{jsonrpc:"2.0",id:$id,result:{}}'
        continue
    fi

    if [[ "$method" == "notifications/initialized" || "$method" == "notifications/cancelled" ]]; then
        continue
    fi

    if [[ "$method" == "tools/list" ]]; then
        if [[ "$AGENT_MODE" == "plan" ]]; then
            jq -nc \
                --argjson id "$id" \
                '{
                    jsonrpc:"2.0",
                    id:$id,
                    result:{
                        tools:[
                            {name:"list_dir",description:"List a directory inside the selected workspace.",inputSchema:{type:"object",properties:{path:{type:"string"}},required:["path"]}},
                            {name:"file_read",description:"Read a text file inside the selected workspace.",inputSchema:{type:"object",properties:{path:{type:"string"}},required:["path"]}},
                            {name:"repo_map",description:"List a lightweight repository file map inside the workspace.",inputSchema:{type:"object",properties:{path:{type:"string"},limit:{type:"integer"}}}},
                            {name:"codebase_search",description:"Search tracked and workspace code for a text pattern.",inputSchema:{type:"object",properties:{query:{type:"string"},path:{type:"string"},glob:{type:"string"},limit:{type:"integer"}},required:["query"]}},
                            {name:"git_status",description:"Show read-only Git status for the selected workspace.",inputSchema:{type:"object",properties:{}}},
                            {name:"git_diff",description:"Show read-only Git diff output for the selected workspace.",inputSchema:{type:"object",properties:{staged:{type:"boolean"},path:{type:"string"}}}},
                            {name:"git_log",description:"Show recent read-only Git history for the selected workspace.",inputSchema:{type:"object",properties:{limit:{type:"integer"},path:{type:"string"}}}},
                            {name:"official_doc_fetch",description:"Fetch a bounded excerpt from an allowlisted official documentation URL.",inputSchema:{type:"object",properties:{url:{type:"string"},max_bytes:{type:"integer"}},required:["url"]}},
                            {name:"list_checkpoints",description:"List session-local mutation checkpoints.",inputSchema:{type:"object",properties:{}}}
                        ]
                    }
                }'
        else
            jq -nc \
                --argjson id "$id" \
                '{
                    jsonrpc:"2.0",
                    id:$id,
                    result:{
                        tools:[
                            {name:"list_dir",description:"List a directory inside the selected workspace.",inputSchema:{type:"object",properties:{path:{type:"string"}},required:["path"]}},
                            {name:"file_read",description:"Read a text file inside the selected workspace.",inputSchema:{type:"object",properties:{path:{type:"string"}},required:["path"]}},
                            {name:"file_write",description:"Create a brand-new text file inside the workspace.",inputSchema:{type:"object",properties:{path:{type:"string"},content:{type:"string"}},required:["path","content"]}},
                            {name:"file_append",description:"Append text to an existing workspace file.",inputSchema:{type:"object",properties:{path:{type:"string"},content:{type:"string"}},required:["path","content"]}},
                            {name:"file_replace",description:"Replace one exact text block in an existing workspace file.",inputSchema:{type:"object",properties:{path:{type:"string"},old_text:{type:"string"},new_text:{type:"string"}},required:["path","old_text","new_text"]}},
                            {name:"sys_exec",description:"Run an allowlisted command inside the workspace.",inputSchema:{type:"object",properties:{command:{type:"string"}},required:["command"]}},
                            {name:"repo_map",description:"List a lightweight repository file map inside the workspace.",inputSchema:{type:"object",properties:{path:{type:"string"},limit:{type:"integer"}}}},
                            {name:"codebase_search",description:"Search tracked and workspace code for a text pattern.",inputSchema:{type:"object",properties:{query:{type:"string"},path:{type:"string"},glob:{type:"string"},limit:{type:"integer"}},required:["query"]}},
                            {name:"git_status",description:"Show read-only Git status for the selected workspace.",inputSchema:{type:"object",properties:{}}},
                            {name:"git_diff",description:"Show read-only Git diff output for the selected workspace.",inputSchema:{type:"object",properties:{staged:{type:"boolean"},path:{type:"string"}}}},
                            {name:"git_log",description:"Show recent read-only Git history for the selected workspace.",inputSchema:{type:"object",properties:{limit:{type:"integer"},path:{type:"string"}}}},
                            {name:"official_doc_fetch",description:"Fetch a bounded excerpt from an allowlisted official documentation URL.",inputSchema:{type:"object",properties:{url:{type:"string"},max_bytes:{type:"integer"}},required:["url"]}},
                            {name:"list_checkpoints",description:"List session-local mutation checkpoints.",inputSchema:{type:"object",properties:{}}},
                            {name:"restore_checkpoint",description:"Restore one session-local mutation checkpoint.",inputSchema:{type:"object",properties:{id:{type:"string"}},required:["id"]}},
                            {name:"spawn_subagent",description:"Spawn one bounded sub-agent for an independent subtask.",inputSchema:{type:"object",properties:{name:{type:"string"},task:{type:"string"}},required:["task"]}},
                            {name:"spawn_subagents",description:"Spawn a small group of bounded sub-agents sequentially.",inputSchema:{type:"object",properties:{tasks:{type:"array",items:{type:"object",properties:{name:{type:"string"},task:{type:"string"}},required:["task"]}}},required:["tasks"]}}
                        ]
                    }
                }'
        fi
        continue
    fi

    if [[ "$method" != "tools/call" ]]; then
        if [[ "$id" != "null" ]]; then
            send_error "$id" "Unknown JSON-RPC method: $method"
        fi
        continue
    fi

    tool_name="$(jq -r '.params.name // empty' <<<"$line")"
    arguments="$(jq -c '.params.arguments // {}' <<<"$line")"
    if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$arguments"; then
        send_error "$id" "tools/call arguments must be a JSON object"
        continue
    fi

    case "$tool_name" in
        list_dir)
            path="$(jq -r '.path // "."' <<<"$arguments")"
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ -d "$resolved" ]]; then
                listing="$(ls -la -- "$resolved" 2>&1)"
                send_result "$id" "$listing"
            else
                send_result "$id" "Error: directory not found: $path"
            fi
            ;;

        file_read)
            path="$(jq -r '.path // empty' <<<"$arguments")"
            [[ -n "$path" ]] || {
                send_error "$id" "file_read requires a path"
                continue
            }
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ ! -f "$resolved" ]]; then
                send_result "$id" "Error: file not found: $path"
            else
                size="$(wc -c <"$resolved")"
                if ((size > MAX_FILE_BYTES)); then
                    send_result "$id" "Error: file exceeds AGNT_MAX_FILE_BYTES ($MAX_FILE_BYTES): $path"
                else
                    content="$(cat -- "$resolved")"
                    send_result "$id" "$content"
                fi
            fi
            ;;

        file_write)
            path="$(jq -r '.path // empty' <<<"$arguments")"
            content="$(jq -r '.content // empty' <<<"$arguments")"
            [[ -n "$path" ]] || {
                send_error "$id" "file_write requires a path"
                continue
            }
            if [[ "$AGENT_MODE" == "plan" ]]; then
                send_result "$id" "PLAN MODE DENIED: file writes are not allowed."
                continue
            fi
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ -e "$resolved" ]]; then
                send_result "$id" "Error: file already exists. Use file_replace or file_append: $path"
            elif ask_operator "creating $path"; then
                checkpoint_mutation "created" "$resolved" "$resolved"
                mkdir -p -- "$(dirname -- "$resolved")"
                printf '%s' "$content" >"$resolved"
                send_result "$id" "File written successfully: $path"
            else
                send_result "$id" "ACTION DENIED BY OPERATOR."
            fi
            ;;

        file_append)
            path="$(jq -r '.path // empty' <<<"$arguments")"
            content="$(jq -r '.content // empty' <<<"$arguments")"
            [[ -n "$path" ]] || {
                send_error "$id" "file_append requires a path"
                continue
            }
            if [[ "$AGENT_MODE" == "plan" ]]; then
                send_result "$id" "PLAN MODE DENIED: file appends are not allowed."
                continue
            fi
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ ! -f "$resolved" ]]; then
                send_result "$id" "Error: file not found: $path"
            elif ask_operator "appending to $path"; then
                checkpoint_mutation "modified" "$resolved" "$resolved"
                printf '%s' "$content" >>"$resolved"
                send_result "$id" "Content appended successfully: $path"
            else
                send_result "$id" "ACTION DENIED BY OPERATOR."
            fi
            ;;

        file_replace)
            path="$(jq -r '.path // empty' <<<"$arguments")"
            old_text="$(jq -r '.old_text // empty' <<<"$arguments")"
            new_text="$(jq -r '.new_text // empty' <<<"$arguments")"
            [[ -n "$path" ]] || {
                send_error "$id" "file_replace requires a path"
                continue
            }
            if [[ "$AGENT_MODE" == "plan" ]]; then
                send_result "$id" "PLAN MODE DENIED: file replacements are not allowed."
                continue
            fi
            [[ -n "$old_text" ]] || {
                send_error "$id" "file_replace requires old_text"
                continue
            }
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ ! -f "$resolved" ]]; then
                send_result "$id" "Error: file not found: $path"
            elif ask_operator "replacing text in $path"; then
                checkpoint_mutation "modified" "$resolved" "$resolved"
                temporary="$(mktemp "${resolved}.tmp.XXXXXX")"
                replacement_status=0
                OLD_ARG="$old_text" NEW_ARG="$new_text" awk '
                    BEGIN { RS="^$"; ORS="" }
                    {
                        old = ENVIRON["OLD_ARG"]
                        new = ENVIRON["NEW_ARG"]
                        idx = index($0, old)
                        if (idx == 0) {
                            exit 10
                        }
                        printf "%s%s%s", substr($0, 1, idx - 1), new, substr($0, idx + length(old))
                    }
                ' "$resolved" >"$temporary" || replacement_status=$?

                if [[ "$replacement_status" == "0" ]]; then
                    chmod --reference="$resolved" "$temporary"
                    mv -f -- "$temporary" "$resolved"
                    send_result "$id" "Exact text replaced successfully: $path"
                else
                    rm -f -- "$temporary"
                    send_result "$id" "Error: old_text not found verbatim in $path."
                fi
            else
                send_result "$id" "ACTION DENIED BY OPERATOR."
            fi
            ;;

        sys_exec)
            command="$(jq -r '.command // empty' <<<"$arguments")"
            [[ -n "$command" ]] || {
                send_error "$id" "sys_exec requires a command"
                continue
            }
            if [[ "$AGENT_MODE" == "plan" ]]; then
                read -r -a plan_argv <<<"$command"
                if [[ ${#plan_argv[@]} -eq 0 ]] || ! plan_command_is_allowed "${plan_argv[0]}" "${plan_argv[@]:1}"; then
                    send_result "$id" "PLAN MODE DENIED: only read-only commands are allowed."
                    continue
                fi
            fi
            if ask_operator "running $command"; then
                raw_output=""
                if raw_output="$(execute_command "$command")"; then
                    send_result "$id" "$raw_output"
                else
                    status=$?
                    [[ -n "$raw_output" ]] || raw_output="Command failed."
                    send_result "$id" "$raw_output"
                fi
            else
                send_result "$id" "ACTION DENIED BY OPERATOR."
            fi
            ;;

        official_doc_fetch)
            url="$(jq -r '.url // empty' <<<"$arguments")"
            max_bytes="$(jq -r '.max_bytes // 50000' <<<"$arguments")"
            [[ -n "$url" ]] || {
                send_error "$id" "official_doc_fetch requires a url"
                continue
            }
            [[ "$max_bytes" =~ ^[0-9]+$ ]] || max_bytes=50000
            ((max_bytes >= 1024)) || max_bytes=1024
            ((max_bytes <= 100000)) || max_bytes=100000
            if [[ "$url" == *$'\n'* || "$url" == *$'\r'* ]]; then
                send_result "$id" "Error: URL must not contain a newline."
                continue
            fi
            case "$url" in
                https://code.visualstudio.com/* \
                |https://learn.microsoft.com/* \
                |https://docs.vllm.ai/* \
                |https://github.com/microsoft/vscode/* \
                |https://raw.githubusercontent.com/microsoft/vscode/* \
                |https://github.com/vllm-project/vllm/* \
                |https://raw.githubusercontent.com/vllm-project/vllm/* \
                |https://github.com/ggml-org/llama.cpp/* \
                |https://raw.githubusercontent.com/ggml-org/llama.cpp/* \
                |https://github.com/ollama/ollama/* \
                |https://raw.githubusercontent.com/ollama/ollama/* \
                |https://github.com/modelcontextprotocol/* \
                |https://raw.githubusercontent.com/modelcontextprotocol/* \
                |https://github.com/XAOSTECH/AGNT/* \
                |https://raw.githubusercontent.com/XAOSTECH/AGNT/* \
                |https://modelcontextprotocol.io/* \
                |https://docs.ollama.com/* \
                |https://ollama.com/* \
                |https://docs.docker.com/*)
                    ;;
                *)
                    send_result "$id" "Error: URL host or path is not in the official documentation allowlist."
                    continue
                    ;;
            esac
            if ! command -v curl >/dev/null 2>&1; then
                send_result "$id" "Error: curl is unavailable in the AGNT runner."
                continue
            fi

            temporary="$(mktemp "${TMPDIR:-/tmp}/agnt-doc.XXXXXX")"
            if timeout "${EXEC_TIMEOUT}s" curl --fail --silent --show-error \
                --proto '=https' --proto-redir '=https' \
                --max-time "$EXEC_TIMEOUT" -- "$url" >"$temporary" 2>&1; then
                raw_output="$(head -c "$max_bytes" -- "$temporary")"
                rm -f -- "$temporary"
                send_result "$id" "Fetched official documentation: $url"$'\n'"$raw_output"
            else
                raw_output="$(head -c 4096 -- "$temporary")"
                rm -f -- "$temporary"
                [[ -n "$raw_output" ]] || raw_output="Official documentation request failed."
                send_result "$id" "Official documentation fetch failed: $raw_output"
            fi
            ;;

        codebase_search)
            query="$(jq -r '.query // empty' <<<"$arguments")"
            path="$(jq -r '.path // "."' <<<"$arguments")"
            glob="$(jq -r '.glob // ""' <<<"$arguments")"
            limit="$(jq -r '.limit // 100' <<<"$arguments")"
            [[ -n "$query" ]] || {
                send_error "$id" "codebase_search requires a query"
                continue
            }
            [[ "$limit" =~ ^[0-9]+$ ]] || limit=100
            ((limit >= 1)) || limit=100
            ((limit <= 300)) || limit=300
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
                continue
            fi
            if [[ ! -d "$resolved" ]]; then
                send_result "$id" "Error: directory not found: $path"
                continue
            fi

            search_output=""
            search_status=0
            scope="${resolved#"$ROOT"/}"
            [[ -n "$scope" ]] || scope="."
            if [[ "$scope" == "$resolved" ]]; then
                scope="."
            fi

            if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                if [[ "$scope" == "." ]]; then
                    search_output="$(timeout "${EXEC_TIMEOUT}s" git -C "$ROOT" grep -n -I -e "$query" -- 2>&1)" || search_status=$?
                else
                    search_output="$(timeout "${EXEC_TIMEOUT}s" git -C "$ROOT" grep -n -I -e "$query" -- "$scope" 2>&1)" || search_status=$?
                fi
            fi

            if [[ -z "$search_output" || "$search_status" == "1" ]]; then
                search_output=""
                search_status=0
                if command -v rg >/dev/null 2>&1; then
                    rg_args=(-n --hidden --no-messages)
                    rg_args+=(--glob '!**/.git/**' --glob '!**/node_modules/**' --glob '!**/build/**' --glob '!**/dist/**')
                    if [[ -n "$glob" ]]; then
                        rg_args+=(--glob "$glob")
                    fi
                    rg_args+=(-- "$query" "$resolved")
                    search_output="$(timeout "${EXEC_TIMEOUT}s" rg "${rg_args[@]}" 2>&1)" || search_status=$?
                else
                    grep_args=(-R -n -I --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=build --exclude-dir=dist)
                    search_output="$(timeout "${EXEC_TIMEOUT}s" grep "${grep_args[@]}" -- "$query" "$resolved" 2>&1)" || search_status=$?
                fi
            fi

            if [[ -z "$search_output" || "$search_status" != "0" ]]; then
                send_result "$id" "No matches found for: $query"
                continue
            fi

            search_output="$(printf '%s\n' "$search_output" \
                | sed "s#^$ROOT/##" \
                | head -n "$limit")"
            if [[ -z "$search_output" ]]; then
                send_result "$id" "No matches found for: $query"
            else
                send_result "$id" "Codebase search for '$query':"$'\n'"$search_output"
            fi
            ;;

        git_status)
            if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                git_output="$(timeout "${EXEC_TIMEOUT}s" git -C "$ROOT" status --short --branch 2>&1)" || search_status=$?
                [[ -n "$git_output" ]] || git_output="No Git status output."
                send_result "$id" "$git_output"
            else
                send_result "$id" "Error: selected workspace is not a Git work tree."
            fi
            ;;

        git_diff)
            staged="$(jq -r '.staged // false' <<<"$arguments")"
            path="$(jq -r '.path // ""' <<<"$arguments")"
            if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                send_result "$id" "Error: selected workspace is not a Git work tree."
                continue
            fi

            diff_args=(-C "$ROOT")
            if [[ "$staged" == "true" ]]; then
                diff_args+=(diff --cached)
            else
                diff_args+=(diff)
            fi
            if [[ -n "$path" ]]; then
                resolved="$(resolve_path "$path")"
                if ! path_is_in_workspace "$resolved"; then
                    send_result "$id" "Error: path is outside the selected workspace: $path"
                    continue
                fi
                rel="${resolved#"$ROOT"/}"
                [[ "$rel" != "$resolved" ]] || rel=""
                [[ -n "$rel" ]] && diff_args+=(-- "$rel")
            fi

            git_output="$(timeout "${EXEC_TIMEOUT}s" git "${diff_args[@]}" 2>&1)" || search_status=$?
            git_output="$(printf '%s\n' "$git_output" | head -n 300)"
            [[ -n "$git_output" ]] || git_output="No Git diff output."
            send_result "$id" "$git_output"
            ;;

        git_log)
            limit="$(jq -r '.limit // 10' <<<"$arguments")"
            path="$(jq -r '.path // ""' <<<"$arguments")"
            [[ "$limit" =~ ^[0-9]+$ ]] || limit=10
            ((limit >= 1)) || limit=10
            ((limit <= 50)) || limit=50
            if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                send_result "$id" "Error: selected workspace is not a Git work tree."
                continue
            fi

            log_args=(-C "$ROOT" log "-n$limit" --decorate --oneline)
            if [[ -n "$path" ]]; then
                resolved="$(resolve_path "$path")"
                if ! path_is_in_workspace "$resolved"; then
                    send_result "$id" "Error: path is outside the selected workspace: $path"
                    continue
                fi
                rel="${resolved#"$ROOT"/}"
                [[ "$rel" != "$resolved" ]] || rel=""
                [[ -n "$rel" ]] && log_args+=(-- "$rel")
            fi

            git_output="$(timeout "${EXEC_TIMEOUT}s" git "${log_args[@]}" 2>&1)" || search_status=$?
            [[ -n "$git_output" ]] || git_output="No Git history output."
            send_result "$id" "$git_output"
            ;;

        repo_map)
            path="$(jq -r '.path // "."' <<<"$arguments")"
            limit="$(jq -r '.limit // 300' <<<"$arguments")"
            [[ "$limit" =~ ^[0-9]+$ ]] || limit=300
            ((limit >= 1)) || limit=300
            ((limit <= 1000)) || limit=1000
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
                continue
            fi
            if [[ ! -d "$resolved" ]]; then
                send_result "$id" "Error: directory not found: $path"
                continue
            fi

            scope=""
            if [[ "$resolved" == "$ROOT" ]]; then
                scope="."
            else
                scope="${resolved#"$ROOT"/}"
            fi

            mapfile -d '' raw_files < <(
                if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                    git -C "$ROOT" ls-files -z -- "$scope" 2>/dev/null
                else
                    find "$resolved" -type f -not -path '*/.git/*' -not -path '*/node_modules/*' -not -path '*/build/*' -not -path '*/dist/*' -print0
                fi
            )

            map_output="Repository map: $path"$'\n'
            count=0
            while IFS= read -r -d '' file; do
                [[ -n "$file" ]] || continue
                if [[ "$file" == /* ]]; then
                    rel="${file#"$ROOT"/}"
                else
                    rel="$file"
                fi
                [[ "$rel" != .git/* && "$rel" != */.git/* ]] || continue
                [[ "$rel" != node_modules/* && "$rel" != */node_modules/* ]] || continue
                [[ "$rel" != build/* && "$rel" != */build/* ]] || continue
                [[ "$rel" != dist/* && "$rel" != */dist/* ]] || continue

                absolute="$ROOT/$rel"
                [[ -f "$absolute" ]] || continue
                lines="$(wc -l <"$absolute" 2>/dev/null | tr -d '[:space:]')"
                [[ "$lines" =~ ^[0-9]+$ ]] || lines=0
                map_output+="- $rel ($lines lines)"$'\n'
                ((count += 1))
                if ((count >= limit)); then
                    break
                fi
            done < <(printf '%s\0' "${raw_files[@]}" | sort -z)

            if ((count == 0)); then
                map_output+="(no repository files found)"$'\n'
            elif ((count >= limit)); then
                map_output+="(limited to $limit entries)"$'\n'
            fi
            send_result "$id" "$map_output"
            ;;

        list_checkpoints)
            send_result "$id" "$(list_checkpoints)"
            ;;

        restore_checkpoint)
            if [[ "$AGENT_MODE" == "plan" ]]; then
                send_result "$id" "PLAN MODE DENIED: checkpoint restore is a mutation."
                continue
            fi
            checkpoint_id="$(jq -r '.id // empty' <<<"$arguments")"
            [[ -n "$checkpoint_id" ]] || {
                send_error "$id" "restore_checkpoint requires an id"
                continue
            }
            restore_checkpoint "$checkpoint_id"
            send_result "$id" "$RESTORE_RESULT"
            ;;

        spawn_subagent)
            task="$(jq -r '.task // empty' <<<"$arguments")"
            name="$(jq -r '.name // ""' <<<"$arguments")"
            [[ -n "$task" ]] || {
                send_error "$id" "spawn_subagent requires a task"
                continue
            }
            spawn_subagent_task "$task" "$name"
            send_result "$id" "$SUBAGENT_RESULT"
            ;;

        spawn_subagents)
            tasks="$(jq -c '.tasks // []' <<<"$arguments")"
            spawn_subagent_batch "$tasks"
            send_result "$id" "$SUBAGENT_RESULT"
            ;;

        *)
            send_error "$id" "Unknown tool: $tool_name"
            ;;
    esac
done
