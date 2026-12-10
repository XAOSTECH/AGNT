#!/usr/bin/env bash
# Secure File-Editing MCP Server

exec 2>>/tmp/mcp_server.log

while IFS= read -r line; do
    [ -z "$line" ] && continue

    id=$(echo "$line" | jq -r '.id // null')
    method=$(echo "$line" | jq -r '.method // empty')

    case "$method" in
        "initialize")
            echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"protocolVersion\":\"2024-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"secure-coder-mcp\",\"version\":\"2.0\"}}}"
            ;;

        "tools/list")
            echo '{"jsonrpc":"2.0","id":'$id',"result":{"tools":['
            echo '{"name":"list_dir","description":"List files in a directory.","inputSchema":{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}},'
            echo '{"name":"file_read","description":"Read the full contents of a file.","inputSchema":{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}},'
            echo '{"name":"file_write","description":"Create a NEW file or completely overwrite an existing file.","inputSchema":{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}},'
            echo '{"name":"file_append","description":"Append additional content to the end of an existing file without erasing existing text.","inputSchema":{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}},'
            echo '{"name":"file_replace","description":"Replace an exact existing text block in a file with new text.","inputSchema":{"type":"object","properties":{"path":{"type":"string"},"old_text":{"type":"string"},"new_text":{"type":"string"}},"required":["path","old_text","new_text"]}},'
            echo '{"name":"sys_exec","description":"Run shell commands inside the workspace.","inputSchema":{"type":"object","properties":{"command":{"type":"string"}},"required":["command"]}}'
            echo ']}}'
            ;;

        "tools/call")
            tool_name=$(echo "$line" | jq -r '.params.name')

            if [ "$tool_name" == "list_dir" ]; then
                path=$(echo "$line" | jq -r '.params.arguments.path // "."')
                if [ -d "$path" ]; then
                    listing=$(ls -la "$path" 2>&1)
                    escaped=$(jq -n --arg txt "$listing" '$txt')
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":$escaped}]}}"
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Error: Directory not found: $path\"}]}}"
                fi

            elif [ "$tool_name" == "file_read" ]; then
                path=$(echo "$line" | jq -r '.params.arguments.path')
                if [ -f "$path" ]; then
                    content=$(cat "$path")
                    escaped=$(jq -n --arg txt "$content" '$txt')
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":$escaped}]}}"
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Error: File not found: $path\"}]}}"
                fi

            elif [ "$tool_name" == "file_write" ]; then
                path=$(echo "$line" | jq -r '.params.arguments.path')
                content=$(echo "$line" | jq -r '.params.arguments.content')

                echo -e "\n\033[1;31m[SECURITY ALERT]\033[0m AI wants to OVERWRITE/CREATE \033[1;33m$path\033[0m" >/dev/tty
                read -p "Allow? (y/N): " -n 1 -r conf </dev/tty
                echo "" >/dev/tty

                if [[ "$conf" =~ ^[Yy]$ ]]; then
                    mkdir -p "$(dirname "$path")"
                    printf '%s\n' "$content" >"$path"
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"File written successfully.\"}]}}"
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
                fi

            elif [ "$tool_name" == "file_append" ]; then
                path=$(echo "$line" | jq -r '.params.arguments.path')
                content=$(echo "$line" | jq -r '.params.arguments.content')

                echo -e "\n\033[1;34m[APPEND ALERT]\033[0m AI wants to APPEND to \033[1;33m$path\033[0m" >/dev/tty
                read -p "Allow? (y/N): " -n 1 -r conf </dev/tty
                echo "" >/dev/tty

                if [[ "$conf" =~ ^[Yy]$ ]]; then
                    mkdir -p "$(dirname "$path")"
                    printf '\n%s\n' "$content" >>"$path"
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Content appended successfully.\"}]}}"
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
                fi

            elif [ "$tool_name" == "file_replace" ]; then
                path=$(echo "$line" | jq -r '.params.arguments.path')
                old_text=$(echo "$line" | jq -r '.params.arguments.old_text')
                new_text=$(echo "$line" | jq -r '.params.arguments.new_text')

                if [ ! -f "$path" ]; then
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Error: File not found: $path\"}]}}"
                    continue
                fi

                echo -e "\n\033[1;33m[EDIT ALERT]\033[0m AI wants to PATCH \033[1;33m$path\033[0m" >/dev/tty
                read -p "Allow? (y/N): " -n 1 -r conf </dev/tty
                echo "" >/dev/tty

                if [[ "$conf" =~ ^[Yy]$ ]]; then
                    # Safely perform exact string replacement via Python/awk/perl or jq
                    result=$(PATH_ARG="$path" OLD_ARG="$old_text" NEW_ARG="$new_text" awk '
            BEGIN {
              old = ENVIRON["OLD_ARG"]
              new = ENVIRON["NEW_ARG"]
              RS = "^$"
            }
            {
              idx = index($0, old)
              if (idx == 0) {
                print "NOT_FOUND" > "/dev/stderr"
                exit 1
              }
              print substr($0, 1, idx - 1) new substr($0, idx + length(old))
            }
          ' "$path" 2>/dev/null)

                    if [ $? -eq 0 ]; then
                        printf '%s' "$result" >"$path"
                        echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Exact text replaced successfully.\"}]}}"
                    else
                        echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Error: old_text not found verbatim in $path. Read the file again to get exact text.\"}]}}"
                    fi
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
                fi

            elif [ "$tool_name" == "sys_exec" ]; then
                cmd=$(echo "$line" | jq -r '.params.arguments.command')

                echo -e "\n\033[1;36m[EXEC ALERT]\033[0m AI wants to RUN: \033[1;33m$cmd\033[0m" >/dev/tty
                read -p "Allow? (y/N): " -n 1 -r conf </dev/tty
                echo "" >/dev/tty

                if [[ "$conf" =~ ^[Yy]$ ]]; then
                    raw_output=$(eval "$cmd" 2>&1)
                    [ -z "$raw_output" ] && raw_output="Command executed successfully with no output."
                    escaped_output=$(jq -n --arg txt "$raw_output" '$txt')
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":$escaped_output}]}}"
                else
                    echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
                fi
            fi
            ;;
    esac
done
