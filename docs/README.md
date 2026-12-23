# AGNT

AGNT is a host-managed local coding-agent runner. It keeps inference, model files, prompt caches and the selected runtime on the host.

It does not use BYOK, cloud API keys or model-provider credentials. A Hugging Face key is not required for manually downloaded GGUF files.

## Architecture

```text
Host
├── devcontrol/dev-tools:latest host runner container
├── manually downloaded llama.cpp GGUF files
├── Ollama model store
├── cache/runtime
└── sessions/<session-id>

Development container
├── devcontrol/dev-tools:latest
├── /opt/agnt/agent.sh - read-only host mount
├── /opt/agnt/mcp_server.sh - read-only host mount
├── /workspaces/PRC - workspace bind mount
└── host inference endpoint

llama.cpp endpoint: http://127.0.0.1:9931
Ollama endpoint: http://127.0.0.1:11434
Container llama.cpp endpoint: http://host.containers.internal:9931
Container Ollama endpoint: http://host.containers.internal:11434
```

llama.cpp and Ollama both serve OpenAI-compatible chat-completions endpoints. Agent iteration happens in `agent.sh`; an inference endpoint has no agent loop of its own. MCP tools and file operations are handled by `mcp_server.sh`.

## Dev-tools host runner

AGNT reuses `devcontrol/dev-tools:latest` as the host runner container. The existing image supplies the shell, build tools and host resource access already present on the machine:

```text
Host
├── Podman or Docker
├── agnt-host
├── AGNT/models mounted read-only
├── AGNT/cache mounted for persistent inference cache
└── host port 9931 or 11434

Workspace container
├── AGNT agent scripts
├── workspace bind mount
└── host inference endpoint
```

## Easy setup

Run the installer without model downloads or forced container pulls:

```bash
./install.sh --interactive
```

It offers host, container and combined setup. Container setup creates a host runner or workspace container from `devcontrol/dev-tools:latest`. Add `--start-inference` when llama.cpp or Ollama should run inside that reused image.

If `devcontrol/dev-tools:latest` is missing, interactive setup offers to:

- create or reuse the dev-tools image through dev-control;
- fall back to installing dependencies and running the host agent runner directly.

The host fallback changes host packages or services. Undo host build cleanup with `./cleanup.sh --remove-host-deps --remove-mcp-config`, remove optional llama.cpp source/build separately, and remove host Ollama only if no longer wanted.

Prepare llama.cpp on the host and repair missing build tools:

```bash
./install.sh --runtime llama --mode host \
    --install-build-deps --clone-llama --build-llama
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

Create the dev-tools workspace container without starting inference:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime podman \
    --pull-image --recreate-container
```

Add `--start-inference` to run llama.cpp inside the reused dev-tools image:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime podman \
    --pull-image --recreate-container \
    --start-inference --container-smoke
```

Use Docker instead of Podman when Docker is the available local engine:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime docker \
    --pull-image --recreate-container
```

## Quick dev-tools workspace container

Reuse the existing `devcontrol/dev-tools:latest` 26.04 image without rebuilding it:

```bash
cd AGNT
./containerise.sh \
    --runtime llama \
    --container-runtime podman \
    --container-image devcontrol/dev-tools:latest \
    --pull-image \
    --recreate
```

Omit `--pull-image` if the image is already available locally. The command creates `agnt-dev-tools`, mounts the workspace at `/workspaces/PRC`, and mounts only [agent.sh](agent.sh) and [mcp_server.sh](mcp_server.sh) read-only under `/opt/agnt`.

In VS Code, use `Dev Containers: Attach to Running Container` and select `agnt-dev-tools`. No AGNT model, llama.cpp source or Ollama model storage is copied into the workspace container.

Start the dev-tools host runner after the workspace container exists:

```bash
./run_inference_container.sh llama --pull-image --recreate
```

Test the connection from inside the workspace container:

```bash
podman exec agnt-dev-tools curl -fsS http://host.containers.internal:9931/health
podman exec agnt-dev-tools bash -lc \
  'AGNT_API_URL=http://host.containers.internal:9931/v1/chat/completions AGNT_APPROVAL_MODE=deny AGNT_ALLOW_SUBAGENTS=0 /opt/agnt/agent.sh --session container-smoke --workspace /workspaces/PRC --result-only "Reply exactly: CONTAINER_OK"'
```

The installer saves local configuration in `config.env` and `~/.config/agnt/config.env`. Neither file is a credential store. Model GGUF files and Ollama model downloads remain operator-controlled.

Use `--check` or `--dry-run` before changing an unfamiliar host:

```bash
./install.sh --check
./install.sh --runtime llama --mode both --dry-run
```

Pulling a container image is explicit:

```bash
./run_inference_container.sh llama --pull-image --recreate
```

## Container resource passthrough

The dev-tools category image is used as-is. AGNT does not add GPU flags or install host resource packages. Podman and Docker containers created from the existing dev-tools image keep the resource passthrough already configured on this host.

## Clean up the earlier runner

Inspect the known AGNT containers before removal:

```bash
podman ps -a --filter name=agnt
./cleanup.sh --dry-run
./cleanup.sh --remove-agent-container --remove-inference-containers
```

If a host llama.cpp process was started manually, find the listener instead of killing a process name:

```bash
ss -ltnp 'sport = :9931'
```

Stop only the exact PID shown for that server, after confirming it belongs to AGNT:

```bash
./cleanup.sh --remove-host-listener <PID>
```

Remove container and host-runner pollution first with a dry-run:

```bash
./cleanup.sh --dry-run
./cleanup.sh --remove-host-deps --remove-mcp-config --dry-run
```

Then remove only the known AGNT containers and local host configuration:

```bash
./cleanup.sh --remove-agent-container --remove-inference-containers
./cleanup.sh --remove-host-deps --remove-mcp-config
```

`--remove-host-deps` removes only CMake, Ninja and pkg-config. It preserves `build-essential` and the GCC/G++ toolchain. It does not remove a host Ollama installation or model state.

After containerised inference has passed, remove the old llama.cpp build and source separately:

```bash
./cleanup.sh --remove-host-build --dry-run
./cleanup.sh --remove-host-build
./cleanup.sh --remove-host-source --dry-run
./cleanup.sh --remove-host-source
```

Remove a host Ollama binary and service only if Ollama is no longer needed outside AGNT:

```bash
./cleanup.sh --remove-host-ollama --dry-run
./cleanup.sh --remove-host-ollama
```

The cleanup script never removes model GGUF files or session directories. `--remove-host-source` removes only a verified AGNT/llama.cpp Git checkout. Host Ollama model state under `~/.ollama` is also preserved.

## Host setup

The host keeps manually downloaded GGUF files in `models/`. The inference container mounts that directory read-only.

Use `mcp-setup.sh --check` to recognise the host runtime and container image. It does not clone AGNT, clone llama.cpp or download models.

Optional host llama.cpp source is not required for containerised inference. It can be removed after the container runner is verified.

## Start the containerised llama.cpp server

The default container listens on host port `9931` and uses a 32K context, quantised K/V cache, Flash Attention and persistent prompt caches.

```bash
AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf \
./run_inference_container.sh llama --pull-image --recreate
```

If the container image is already available, omit `--pull-image`:

```bash
AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf \
./run_inference_container.sh llama --recreate
```

Useful environment overrides:

- `AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf`
- `AGNT_CONTAINER_IMAGE=devcontrol/dev-tools:latest`
- `AGNT_CONTAINER_RUNTIME=podman`
- `AGNT_PORT=9931`
- `AGNT_CTX_SIZE=32768`
- `AGNT_PARALLEL=1`
- `AGNT_N_GPU_LAYERS=99`

The compatibility wrappers reuse the dev-tools host runner rather than starting a separate inference image.

## Ollama alternative

Ollama is a redundant inference runtime and does not depend on a llama.cpp checkout. It runs in the same dev-tools category image when the Ollama binary is already present in that image or mounted into it.

```bash
./run_inference_container.sh ollama --pull-image --recreate
```

The compatibility wrapper `run_ollama.sh` also starts the container runner:

```bash
./run_ollama.sh --recreate
```

It does not install Ollama, pull models or add credentials. Ollama model management remains an operator-controlled task.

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
./agent.sh --workspace /workspaces/PRC --session prc "Improve the local agent."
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

They should mount the workspace and named VS Code state separately. The host-runner container reuses `devcontrol/dev-tools:latest`; the VS Code workspace container can use the same image without copying it or creating a separate large base layer.

VS Code integration is optional. The same reusable runner can operate outside VS Code, so Copilot BYOK or provider configuration is not part of AGNT.

## Testing

Runtime model loading, container reachability and benchmark tests belong to the operator environment.

Check the host runtime:

```bash
./mcp-setup.sh --check
curl -fsS http://127.0.0.1:9931/health
curl -fsS http://127.0.0.1:11434/api/tags
```

Check the dev-tools host runner:

```bash
./run_inference_container.sh llama --check
./run_inference_container.sh ollama --check
podman ps --filter name=agnt-host
```

Check the dev-tools workspace container:

```bash
./containerise.sh --check
podman exec agnt-dev-tools curl -fsS http://host.containers.internal:9931/health
podman exec agnt-dev-tools bash -lc 'command -v curl && test -r /opt/agnt/agent.sh'
```

Run a keyless endpoint turn from an existing workspace or VS Code devcontainer:

```bash
AGNT_API_URL=http://host.containers.internal:9931/v1/chat/completions \
AGNT_APPROVAL_MODE=deny \
AGNT_ALLOW_SUBAGENTS=0 \
./agent.sh \
    --session container-smoke \
    --workspace /workspaces/PRC \
    --result-only \
    "Reply exactly: CONTAINER_OK"
```
