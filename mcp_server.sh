#!/usr/bin/env bash

set -u
set -o pipefail

AGNT_WORKSPACE="${AGNT_WORKSPACE:-$PWD}"
APPROVAL_MODE="${AGNT_APPROVAL_MODE:-ask}"
MAX_FILE_BYTES="${AGNT_MAX_FILE_BYTES:-1048576}"
ALLOW_EXEC="${AGNT_MCP_ALLOW_EXEC:-0}"
EXEC_TIMEOUT="${AGNT_MCP_EXEC_TIMEOUT:-30}"
AGNT_LOG="${AGNT_LOG:-/tmp/agnt-mcp.log}"

exec 2>>"$AGNT_LOG"

if [[ ! -d "$AGNT_WORKSPACE" ]]; then
    echo "AGNT workspace not found: $AGNT_WORKSPACE" >&2
    exit 2
fi
ROOT="$(cd -- "$AGNT_WORKSPACE" && pwd -P)"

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

arg_is_in_workspace() {
    local arg="$1"
    local resolved
    resolved="$(resolve_path "$arg")"
    path_is_in_workspace "$resolved"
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
    command_is_allowed "$command_name" "${argv[@]:1}" || {
        echo "Command is not allowed: $command_name"
        return 1
    }

    local arg
    for arg in "${argv[@]:1}"; do
        case "$arg" in
            -C | --git-dir=* | --work-tree=* | -exec | -execdir | -ok | -okdir | -c)
                echo "This command argument is not allowed: $arg"
                return 1
                ;;
            /*)
                arg_is_in_workspace "$arg" || {
                    echo "Absolute path is outside the workspace: $arg"
                    return 1
                }
                ;;
            ../* | */../* | .)
                echo "Relative path is outside the workspace: $arg"
                return 1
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

    id="$(jq -c '.id // null' <<<"$line")"
    method="$(jq -r '.method // empty' <<<"$line")"

    if [[ "$method" == "initialize" ]]; then
        jq -nc \
            --argjson id "$id" \
            '{jsonrpc:"2.0",id:$id,result:{protocolVersion:"2024-11-25",capabilities:{tools:{}},serverInfo:{name:"host-coder-mcp",version:"2.0"}}}'
        continue
    fi

    if [[ "$method" == "notifications/initialized" ]]; then
        continue
    fi

    if [[ "$method" == "tools/list" ]]; then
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
                        {name:"sys_exec",description:"Run an allowlisted command inside the workspace.",inputSchema:{type:"object",properties:{command:{type:"string"}},required:["command"]}}
                    ]
                }
            }'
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
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ -e "$resolved" ]]; then
                send_result "$id" "Error: file already exists. Use file_replace or file_append: $path"
            elif ask_operator "creating $path"; then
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
            resolved="$(resolve_path "$path")"
            if ! path_is_in_workspace "$resolved"; then
                send_result "$id" "Error: path is outside the selected workspace: $path"
            elif [[ ! -f "$resolved" ]]; then
                send_result "$id" "Error: file not found: $path"
            elif ask_operator "appending to $path"; then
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

        *)
            send_error "$id" "Unknown tool: $tool_name"
            ;;
    esac
done
