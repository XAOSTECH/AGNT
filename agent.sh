#!/usr/bin/env bash

SCRIPT_DIR="\$(cd "(dirname "{BASH_SOURCE[0]}")" &> /dev/null && pwd)"
LLAMA_API="\${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}"
MCP_SERVER="\$SCRIPT_DIR/mcp_server.sh"

coproc MCP { "\$MCP_SERVER"; }

cleanup() {
  if [[ -n "\${MCP_PID:-}" ]]; then
    kill "\$MCP_PID" 2>/dev/null
  fi
}
trap cleanup EXIT

call_mcp() {
  if ! kill -0 "\$MCP_PID" 2>/dev/null; then
      echo "MCP Server died unexpectedly." >&2
      exit 1
  fi
  echo "\(1" >&"\){MCP[1]}"
  read -r resp <&"\${MCP[0]}"
  echo "\$resp"
}

INIT_CALL=\$(jq -n -c '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-25","capabilities":{},"clientInfo":{"name":"bash-agent","version":"2.0"}}}')
call_mcp "\$INIT_CALL" > /dev/null

SYSTEM_PROMPT="You are a senior systems engineer and technical author operating inside a project workspace.
To use a tool, output ONLY a single raw JSON object (no markdown fences, no commentary).

Tools:
- {\"tool\": \"file_read\", \"arguments\": {\"path\": \"...\"}}
- {\"tool\": \"file_write\", \"arguments\": {\"path\": \"...\", \"content\": \"...\"}}
- {\"tool\": \"sys_exec\", \"arguments\": {\"command\": \"...\"}}

STRICT EXECUTION RULES:
1. When asked for multiple sections or lessons, NEVER combine them into one file. Write ONE dedicated markdown file per topic across consecutive iterations (e.g., Week1/01_conditional_jumps.md, Week1/02_loops.md, Week1/03_subroutines.md).
2. Each file MUST be comprehensive (at least 600 words) including: architectural overview, affected CPU flags/registers, complete runnable x86-64 NASM assembly examples with line-by-line comments, common pitfalls, and 2 practice exercises.
3. Only output final plain-text completion message AFTER every topic has its own separate file written."



# Persist conversation history across follow-ups
MESSAGES=$(jq -n --arg sys "\(SYSTEM_PROMPT" '[{"role": "system", "content": \)sys}]')

process_turn() {
  local user_prompt="\$1"
  MESSAGES=(echo "MESSAGES" | jq --arg user "\(user_prompt" '. + [{"role": "user", "content": \)user}]')

  local max_iterations=10
  local iteration=0

  while [ iteration -lt max_iterations ]; do
    ((iteration++))
    echo -e "\n\033[1;30mThinking (Step iteration/max_iterations)...\033[0m"
    
    PAYLOAD=$(jq -n --argjson msgs "$MESSAGES" '{"messages": $msgs, "temperature": 0.2, "max_tokens": 4096}')

    RESPONSE=\$(curl -s "\(LLAMA_API" -H "Content-Type: application/json" -d "\)PAYLOAD")

    AI_OUT=(echo "RESPONSE" | jq -r '.choices[0].message.content // empty')

    if [ -z "\$AI_OUT" ]; then
      echo -e "\033[1;31m[Error]\033[0m Empty response from llama-server."
      break
    fi

    CLEAN_JSON=(echo "AI_OUT" | sed -E 's/^```json//g; s/^```//g; s/```$//g')
    
    if echo "$CLEAN_JSON" | jq -e '.tool' >/dev/null 2>&1; then
      TOOL_NAME=$(echo "$CLEAN_JSON" | jq -r '.tool')
      echo -e "\033[1;36m[Tool Call]\033[0m: $TOOL_NAME"
      
      MCP_CALL=$(jq -c -n --arg name "$TOOL_NAME" --argjson args "$(echo "$CLEAN_JSON" | jq .arguments)" \
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":$name,"arguments":$args}}')
      
      MCP_RESP=$(call_mcp "$MCP_CALL")
      TOOL_RESULT=$(echo "$MCP_RESP" | jq -r '.result.content[0].text')
      
      echo -e "\033[1;32m[Observation]\033[0m: ${TOOL_RESULT:0:200}..."
      
      MESSAGES=$(echo "$MESSAGES" | jq --arg ai "$AI_OUT" --arg res "$TOOL_RESULT" \
        '. + [{"role": "assistant", "content": $ai}, {"role": "user", "content": ("Observation: " + $res)}]')
    else
      echo -e "\n\033[1;35m[Agent]\033[0m:\n$AI_OUT"
      MESSAGES=$(echo "$MESSAGES" | jq --arg ai "$AI_OUT" '. + [{"role": "assistant", "content": $ai}]')
      break
    fi
  done
}

# One-shot mode if an argument is passed; otherwise start interactive chat
if [ -n "$1" ]; then
  process_turn "$1"
else
  echo -e "\033[1;34mInteractive Agent Started.\033[0m Type 'exit' to quit, or '/clear' to reset memory."
  while true; do
    echo -ne "\n\033[1;33mYou > \033[0m"
    read -r user_input
    [[ "$user_input" == "exit" || "$user_input" == "quit" ]] && break
    [[ -z "$user_input" ]] && continue
    if [[ "$user_input" == "/clear" ]]; then
      MESSAGES=$(jq -n --arg sys "$SYSTEM_PROMPT" '[{"role": "system", "content": $sys}]')
      echo "Conversation memory cleared."
      continue
    fi
    process_turn "$user_input"
  done
fi
