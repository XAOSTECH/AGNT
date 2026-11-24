#!/usr/bin/env bash

# 1. Resolve absolute path to the script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"

LLAMA_API="${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}"
MCP_SERVER="$SCRIPT_DIR/mcp_server.sh"

# Start the MCP coproc
coproc MCP { "$MCP_SERVER"; }

# 2. Ensure coproc terminates cleanly regardless of how the script exits
cleanup() {
  if [[ -n "${MCP_PID:-}" ]]; then
    kill "$MCP_PID" 2>/dev/null
  fi
}
trap cleanup EXIT

call_mcp() {
  # Safety check in case the MCP server crashed
  if ! kill -0 "$MCP_PID" 2>/dev/null; then
      echo "MCP Server died unexpectedly." >&2
      exit 1
  fi
  echo "$1" >&"${MCP[1]}"
  read -r resp <&"${MCP[0]}"
  echo "$resp"
}

INIT_CALL=$(jq -n -c '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-25","capabilities":{},"clientInfo":{"name":"bash-agent","version":"1.0"}}}')
call_mcp "$INIT_CALL" > /dev/null

run_agent() {
  local user_prompt="$1"
  
  # 3. Update System Prompt to give the agent an explicit exit strategy
  SYSTEM_PROMPT="You are a senior developer assistant. You can scaffold code and write files.
If you need to use a tool, respond ONLY with raw JSON format. No markdown ticks. No explanations.
Example to write a file:
{\"tool\": \"file_write\", \"arguments\": {\"path\": \"app/main.py\", \"content\": \"print('hello')\"}}
Example to run a command:
{\"tool\": \"sys_exec\", \"arguments\": {\"command\": \"ls -la\"}}

CRITICAL: When you have successfully completed the task, or if an operation fails repeatedly and you cannot proceed, reply with standard text (NOT JSON) explaining the final status to the user to end the process."

  MESSAGES=$(jq -n --arg sys "$SYSTEM_PROMPT" --arg user "$user_prompt" \
    '[{"role": "system", "content": $sys}, {"role": "user", "content": $user}]')

  # 4. Add a circuit breaker to prevent infinite tool loops
  local max_iterations=10
  local iteration=0

  while [ $iteration -lt $max_iterations ]; do
    ((iteration++))
    echo -e "\n\033[1;30mThinking (Iteration $iteration/$max_iterations)...\033[0m"
    
    PAYLOAD=$(jq -n --argjson msgs "$MESSAGES" '{"messages": $msgs, "temperature": 0.1}')

    RESPONSE=$(curl -s "$LLAMA_API" \
      -H "Content-Type: application/json" \
      -d "$PAYLOAD")

    AI_OUT=$(echo "$RESPONSE" | jq -r '.choices[0].message.content // empty')
    echo -e "\033[1;36m[Raw AI Output]\033[0m: $AI_OUT"

    if [ -z "$AI_OUT" ]; then
      echo -e "\033[1;31m[Error]\033[0m Received empty response from llama-server. Is the server running?"
      break
    fi

    # Strip potential markdown if the AI hallucinated it
    CLEAN_JSON=$(echo "$AI_OUT" | sed -E 's/```json//g; s/```//g')
    
    # 5. Safely check if the output is valid tool JSON
    if echo "$CLEAN_JSON" | jq -e '.tool' >/dev/null 2>&1; then
      TOOL_NAME=$(echo "$CLEAN_JSON" | jq -r '.tool')
      
      MCP_CALL=$(jq -c -n --arg name "$TOOL_NAME" --argjson args "$(echo "$CLEAN_JSON" | jq .arguments)" \
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":$name,"arguments":$args}}')
      
      MCP_RESP=$(call_mcp "$MCP_CALL")
      TOOL_RESULT=$(echo "$MCP_RESP" | jq -r '.result.content[0].text')
      
      echo -e "\033[1;32m[Observation]\033[0m: $TOOL_RESULT"
      
      # Append assistant action and environment observation
      MESSAGES=$(echo "$MESSAGES" | jq --arg ai "$AI_OUT" --arg res "$TOOL_RESULT" \
        '. + [{"role": "assistant", "content": $ai}, {"role": "user", "content": ("Observation: " + $res)}]')
    else
      # It didn't output JSON, meaning it intends to speak to the user and finish
      echo -e "\n\033[1;35m[Agent Final Answer]\033[0m:\n$AI_OUT"
      break
    fi
  done

  if [ $iteration -eq $max_iterations ]; then
      echo -e "\n\033[1;31m[Warning]\033[0m Reached maximum iterations ($max_iterations). Exiting to prevent infinite loop."
  fi
}

run_agent "$1"
