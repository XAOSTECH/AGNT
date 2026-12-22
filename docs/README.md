# AGNT

AGNT is a host-managed local coding-agent runner. It keeps inference, model files, prompt caches and the llama.cpp checkout on the host.

It does not use BYOK, cloud API keys or model-provider credentials. A Hugging Face key is not required for manually downloaded GGUF files.

## Architecture

```text
Host
├── llama.cpp build
├── models/*.gguf
├── cache/prompt
├── cache/slots
└── sessions/<session-id>

Development container
├── /opt/agnt/agent.sh - read-only host mount
├── /opt/agnt/mcp_server.sh - read-only host mount
└── /workspaces/AGNT - workspace bind mount

Host llama-server:9931
Container endpoint: http://host.containers.internal:9931
```

llama.cpp serves an OpenAI-compatible chat-completions endpoint. Agent iteration happens in `agent.sh`; the endpoint has no agent loop of its own. MCP tools and file operations are handled by `mcp_server.sh`.

## Host setup

The host checkout is expected to contain:

- `llama.cpp/build/bin/llama-server`
- a GGUF file in `models/`
- the AGNT scripts in the checkout root

Use `mcp-setup.sh --check` to recognise the host runtime. It does not clone AGNT, clone llama.cpp or download models.

For a fresh llama.cpp host checkout, clone and build it outside a development container, using a CUDA build for NVIDIA hardware:

```bash
git clone https://github.com/ggml-org/llama.cpp llama.cpp
cd llama.cpp
cmake -B build -DGGML_CUDA=ON
cmake --build build --config Release -t llama-server -j
```

Put manually downloaded GGUF files in `models/`. The runner uses `AGNT_MODEL` or the first GGUF in the directory when no model is specified.

## Start the host server

The default model server listens on `0.0.0.0:9931` and uses a 32K context, quantised K/V cache, Flash Attention and persistent prompt caches.

```bash
./run.sh
```

For an NVIDIA CUDA host:

```bash
./run_cuda.sh
```

Useful environment overrides:

- `AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf`
- `AGNT_HOST=127.0.0.1`
- `AGNT_PORT=9931`
- `AGNT_CTX_SIZE=32768`
- `AGNT_PARALLEL=1`
- `AGNT_N_GPU_LAYERS=99`
- `AGNT_LLAMA_SERVER=/absolute/path/to/llama-server`

One model can be selected directly:

```bash
./run_cuda.sh --model models/Qwen2.5-Coder-7B-Instruct-Q5_K_M.gguf
```

Multiple manually downloaded GGUF files can be served through llama.cpp router mode:

```bash
./run_cuda.sh --router
```

llama.cpp is responsible for downloads through `-hf` or Hugging Face flags only when the operator explicitly supplies them. AGNT does not contain credentials or automated download steps.

## Run the agent

Run the agent on the host or from a container that can reach `host.containers.internal:9931`.

```bash
./agent.sh --workspace /workspaces/AGNT --session AGNT "Improve the local agent."
```

Host one-shot use:

```bash
./agent.sh --workspace /path/to/project --session project "Implement the next task."
```

Resume an existing session with the same ID. The active context is stored in `sessions/<session-id>/messages.json`; the complete event log is stored in `sessions/<session-id>/transcript.jsonl`.

The context window retains the system prompt and the latest messages. The full session log remains on disk for operator inspection.

## MCP workspace boundary

`mcp_server.sh` resolves file paths beneath `AGNT_WORKSPACE`. It:

- denies writes outside the workspace;
- denies existing-file writes through `file_write`;
- asks for approval before writes and shell commands;
- denies shell execution when no interactive terminal is available;
- disables shell execution unless `AGNT_MCP_ALLOW_EXEC=1`;
- rejects shell operators and shell expansion in `sys_exec`;
- limits plain file reads to `AGNT_MAX_FILE_BYTES`.

The defaults are:

- `AGNT_APPROVAL_MODE=ask`
- `AGNT_MCP_ALLOW_EXEC=0`
- `AGNT_MAX_FILE_BYTES=1048576`
- `AGNT_MCP_EXEC_TIMEOUT=30`

Set `AGNT_APPROVAL_MODE=allow` only when operator approval is deliberately outside the process. Set `AGNT_MCP_ALLOW_EXEC=1` only for commands that should include build or test executables.

## Container boundary

Devcontainer configurations should mount only these host files:

- `AGNT/agent.sh`
- `AGNT/mcp_server.sh`

They should not mount llama.cpp source, GGUF models or model caches into container images or container filesystems. The container calls the host server through `host.containers.internal:9931`.

VS Code integration is optional. The same reusable runner can operate outside VS Code, so Copilot BYOK or provider configuration is not part of AGNT.

## Testing

Runtime model, CUDA, container reachability and benchmark tests belong to the operator environment. Static shell and JSON checks are kept small.
