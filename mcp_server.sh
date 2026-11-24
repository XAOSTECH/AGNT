#!/usr/bin/env bash
# Secure File-Editing MCP Server

exec 2>> mcp_server.log

while IFS= read -r line; do
  [ -z "$line" ] && continue

  id=$(echo "$line" | jq -r '.id // null')
  method=$(echo "$line" | jq -r '.method // empty')

  case "$method" in
    "initialize")
      echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"protocolVersion\":\"2024-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"secure-coder-mcp\",\"version\":\"1.0\"}}}"
      ;;

    "tools/list")
      echo '{"jsonrpc":"2.0","id":'$id',"result":{"tools":['
      echo '{"name":"file_write","description":"Write or scaffold code to a file.","inputSchema":{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}},'
      echo '{"name":"sys_exec","description":"Run safely contained shell commands (e.g. ls, cat, linters).","inputSchema":{"type":"object","properties":{"command":{"type":"string"}},"required":["command"]}}'
      echo ']}}'
      ;;

    "tools/call")
      tool_name=$(echo "$line" | jq -r '.params.name')
      
      if [ "$tool_name" == "file_read" ]; then
        path=$(echo "$line" | jq -r '.params.arguments.path')
        if [ -f "$path" ]; then
          file_content=$(cat "$path")
          escaped_content=$(jq -n --arg txt "$file_content" '$txt')
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":$escaped_content}]}}"
        else
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"Error: File not found.\"}]}}"
        fi

      elif [ "$tool_name" == "file_write" ]; then
        path=$(echo "$line" | jq -r '.params.arguments.path')
        content=$(echo "$line" | jq -r '.params.arguments.content')
        
        # Security: Pause JSON-RPC and ask the human directly via the terminal driver
        echo -e "\n\033[1;31m[SECURITY ALERT]\033[0m AI wants to WRITE to \033[1;33m$path\033[0m" > /dev/tty
        read -p "Allow? (y/N): " -n 1 -r conf < /dev/tty
        echo "" > /dev/tty
        
        if [[ "$conf" =~ ^[Yy]$ ]]; then
          mkdir -p "$(dirname "$path")"
          printf '%s\n' "$content" > "$path"
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"File written successfully.\"}]}}"
        else
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
        fi

      elif [ "$tool_name" == "sys_exec" ]; then
        cmd=$(echo "$line" | jq -r '.params.arguments.command')
        
        echo -e "\n\033[1;36m[EXEC ALERT]\033[0m AI wants to RUN: \033[1;33m$cmd\033[0m" > /dev/tty
        read -p "Allow? (y/N): " -n 1 -r conf < /dev/tty
        echo "" > /dev/tty

        if [[ "$conf" =~ ^[Yy]$ ]]; then
          # Capture both stdout and stderr
          raw_output=$(eval "$cmd" 2>&1)
          
          # If a command has no output, explicitly state that so the agent isn't confused
          if [ -z "$raw_output" ]; then
             raw_output="Command executed successfully with no output."
          fi
          
          # Safely escape string for JSON transport
          escaped_output=$(jq -n --arg txt "$raw_output" '$txt')
          
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":$escaped_output}]}}"
        else
          echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ACTION DENIED BY OPERATOR.\"}]}}"
        fi
      fi
      ;;
  esac
done
