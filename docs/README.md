# AGNT

AGNT is a host-managed local coding-agent runner. It keeps inference, model files, prompt caches and the selected runtime on the host.

It does not use BYOK, cloud API keys or model-provider credentials. A Hugging Face key is not required for manually downloaded GGUF files.

## Architecture

```text
Host
├── llama.cpp build or Ollama installation
├── llama.cpp GGUF files or Ollama model store
├── cache/runtime
└── sessions/<session-id>

Development container
├── /opt/agnt/agent.sh - read-only host mount
├── /opt/agnt/mcp_server.sh - read-only host mount
└── /workspaces/AGNT - workspace bind mount

llama.cpp endpoint: http://127.0.0.1:9931
Ollama endpoint: http://127.0.0.1:11434
Container llama.cpp endpoint: http://host.containers.internal:9931
Container Ollama endpoint: http://host.containers.internal:11434
```

llama.cpp and Ollama both serve OpenAI-compatible chat-completions endpoints. Agent iteration happens in `agent.sh`; an inference endpoint has no agent loop of its own. MCP tools and file operations are handled by `mcp_server.sh`.

## Easy setup

Run the installer without model downloads or forced container pulls:

```bash
./install.sh --interactive
```

It offers host, container and combined setup. Container setup prefers a local Podman or Docker `devcontrol/dev-tools:latest` image and only mounts the AGNT scripts, workspace and session directory. It never mounts llama.cpp or model storage into the container.

The preferred image reference is the dev-control
[dev-tools Dockerfile](https://github.com/XAOSTECH/dev-control/blob/main/config/containers/dev-tools.Dockerfile).
Use an image already built by dev-control when available. The setup scripts do not build or pull that image automatically.

Prepare llama.cpp on the host and repair missing build tools:

```bash
./install.sh --runtime llama --mode host \
    --install-build-deps --clone-llama --build-llama --cuda
```

The build-dependency step installs the C/C++ compiler, CMake, Ninja and common build tools with apt, DNF, Pacman or Zypper. On Ubuntu or Debian, it fixes the reported `CMAKE_C_COMPILER` failure by installing `build-essential`.

Prepare Ollama on the host:

```bash
./install.sh --runtime ollama --mode host --install-ollama
```

Configure an already-running OpenAI-compatible endpoint without provider credentials:

```bash
./install.sh --runtime openai --mode host \
    --api-url http://127.0.0.1:1234/v1/chat/completions
```

Prefer an existing local container image:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime podman \
    --container-image devcontrol/dev-tools:latest \
    --container-smoke
```

Use Docker instead of Podman when Docker is the available local engine:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime docker \
    --container-image devcontrol/dev-tools:latest
```

The installer saves local configuration in `config.env` and `~/.config/agnt/config.env`. Neither file is a credential store. Model GGUF files and Ollama model downloads remain operator-controlled.

Use `--check` or `--dry-run` before changing an unfamiliar host:

```bash
./install.sh --check
./install.sh --runtime llama --mode both --dry-run
```

Pulling a container image is explicit:

```bash
./containerise.sh --pull-image --recreate
```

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

## Ollama alternative

Ollama is a redundant host runtime and does not depend on a llama.cpp checkout. It provides a separate model manager and an OpenAI-compatible endpoint at port `11434`.

Use `mcp-setup.sh --print-env` to inspect detected runtimes. Use `run_ollama.sh --check` to verify the host binary and print the endpoint without starting Ollama.

```bash
./run_ollama.sh
```

Or select it through the runtime chooser:

```bash
./run_runtime.sh ollama
```

The Ollama runner:

- defaults to `0.0.0.0:11434`;
- disables Ollama cloud features;
- sets a 32K context by default;
- keeps a model resident with `OLLAMA_KEEP_ALIVE=-1`;
- enables a local warm conversation-cache policy;
- places persistent KV cache state under `cache/ollama-kv`.

It does not install Ollama, pull models or add credentials. Ollama model management remains an operator-controlled host task.

Select Ollama from the agent with:

```bash
AGNT_RUNTIME=ollama \
AGNT_API_URL=http://127.0.0.1:11434/v1/chat/completions \
AGNT_MODEL_NAME=qwen3.5:4b \
./agent.sh --workspace /path/to/project --session project "Implement the next task."
```

For another OpenAI-compatible local runtime, set `AGNT_RUNTIME=openai` and `AGNT_API_URL` to that runtime's chat-completions endpoint. The agent does not require a provider key for a local endpoint.

## Run the agent

Run the agent on the host or from a container that can reach `host.containers.internal:9931`.

```bash
./agent.sh --workspace /workspaces/AGNT --session AGNT "Improve the local agent."
```

The llama endpoint is the default. Set `AGNT_API_URL` explicitly to switch the endpoint, for example to `http://host.containers.internal:11434/v1/chat/completions` for Ollama.

Host one-shot use:

```bash
./agent.sh --workspace /path/to/project --session project "Implement the next task."
```

Resume an existing session with the same ID. The active context is stored in `sessions/<session-id>/messages.json`; the complete event log is stored in `sessions/<session-id>/transcript.jsonl`.

The context window retains the system prompt and the latest messages. The full session log remains on disk for operator inspection.

## Sub-agent delegation

The parent agent can spawn bounded sub-agents for independent subtasks:

- `spawn_subagent` runs one named subtask and returns a verified result.
- `spawn_subagents` runs a small list sequentially.
- Sub-agent output is persisted as a child session under the parent session.
- Sub-agents inherit the selected llama.cpp, Ollama or OpenAI-compatible endpoint.
- Sub-agents inherit the workspace and approval policy.
- Sub-agent shell and file tools use the same MCP boundary as the parent.

Sub-agent defaults:

- `AGNT_ALLOW_SUBAGENTS=1`
- `AGNT_MAX_SUBAGENTS=3`
- `AGNT_MAX_SUBAGENT_DEPTH=2`
- `AGNT_MAX_SUBAGENT_BATCH=3`
- `AGNT_SUBAGENT_MAX_ITERATIONS=10`
- `AGNT_SUBAGENT_CONTEXT_MESSAGES=40`
- `AGNT_SUBAGENT_TIMEOUT=900`
- `AGNT_SUBAGENT_MAX_OUTPUT=16384`

Set `AGNT_ALLOW_SUBAGENTS=0` to disable delegation completely. Set `AGNT_MAX_SUBAGENT_DEPTH=1` to allow one sub-agent level without grandchildren.

Sub-agent sessions are stored below the parent session:

```text
sessions/<parent-id>/subagents/<child-id>/messages.json
sessions/<parent-id>/subagents/<child-id>/transcript.jsonl
sessions/<parent-id>/subagents/<child-id>/state.json
sessions/<parent-id>/subagents.jsonl
```

Sub-agent delegation is model-directed. The parent remains responsible for synthesising results and verifying work. Sub-agents do not provide unrestricted recursive execution.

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

They should not mount llama.cpp source, GGUF files, Ollama model storage or runtime caches into container images or container filesystems. The container calls the selected host server through `host.containers.internal:9931` or `host.containers.internal:11434`.

VS Code integration is optional. The same reusable runner can operate outside VS Code, so Copilot BYOK or provider configuration is not part of AGNT.

## Testing

Runtime model, CUDA, container reachability and benchmark tests belong to the operator environment. Static shell and JSON checks are kept small.

Check the host runtime:

```bash
./mcp-setup.sh --check
curl -fsS http://127.0.0.1:9931/health
curl -fsS http://127.0.0.1:11434/api/tags
```

Check an existing dev-tools container:

```bash
./containerise.sh --check
./containerise.sh --runtime llama --smoke
./containerise.sh --runtime ollama --smoke
```

Run a keyless endpoint turn inside the container:

```bash
podman exec \
    --env AGNT_API_URL=http://host.containers.internal:9931/v1/chat/completions \
    --env AGNT_APPROVAL_MODE=deny \
    --env AGNT_ALLOW_SUBAGENTS=0 \
    agnt-dev-tools \
    /opt/agnt/agent.sh \
    --session container-smoke \
    --workspace /workspace \
    --result-only \
    "Reply exactly: CONTAINER_OK"
```

For Docker, replace `podman exec` with `docker exec`.
