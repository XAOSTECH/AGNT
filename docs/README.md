# AGNT

<p align="center">
  <a href="https://github.com/XAOSTECH/AGNT"><img alt="GitHub repo" src="https://img.shields.io/badge/GitHub-XAOSTECH%2FAGNT-181717?style=for-the-badge&logo=github"></a>
  <a href="https://github.com/XAOSTECH/AGNT/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/XAOSTECH/AGNT?style=for-the-badge&logo=semantic-release&color=blue"></a>
  <a href="https://github.com/XAOSTECH/AGNT/blob/main/LICENSE"><img alt="Licence" src="https://img.shields.io/badge/licence-GPL--3.0-green?style=for-the-badge"></a>
</p>
<p align="center">
  <a href="https://github.com/XAOSTECH/AGNT/actions/workflows/bash-lint.yml"><img alt="CI Status" src="https://github.com/XAOSTECH/AGNT/actions/workflows/bash-lint.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/XAOSTECH/AGNT/issues"><img alt="Issues" src="https://img.shields.io/github/issues/XAOSTECH/AGNT?style=flat-square&logo=github&color=yellow"></a>
  <a href="https://github.com/XAOSTECH/AGNT/pulls"><img alt="Pull Requests" src="https://img.shields.io/github/issues-pr/XAOSTECH/AGNT?style=flat-square&logo=github&color=purple"></a>
  <a href="https://github.com/XAOSTECH/AGNT/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/XAOSTECH/AGNT?style=flat-square&logo=github&color=gold"></a>
</p>
<p align="center">
  <img alt="Last Commit" src="https://img.shields.io/github/last-commit/XAOSTECH/AGNT?style=flat-square&logo=git&colour=blue">
  <img alt="Stability" src="https://img.shields.io/badge/stability-experimental-orange?style=flat-square">
  <img alt="Maintenance" src="https://img.shields.io/maintenance/yes/2026?style=flat-square">
</p>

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
└── /workspaces/AGNT - workspace bind mount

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

It offers host and container runner setup. Container setup creates `agnt-host` from `devcontrol/dev-tools:latest`. It does not create or manage VS Code workspaces.

If `devcontrol/dev-tools:latest` is missing, interactive setup offers to:

- create or reuse the dev-tools image through dev-control;
- fall back to installing dependencies and running the host agent runner directly.

The host fallback changes host packages or services. Undo host build cleanup with `./cleanup.sh --remove-host-deps --remove-mcp-config`, remove optional llama.cpp source/build separately, and remove host Ollama only if no longer wanted.

Container setup exposes these profiles:

- `dev-tools` - reuse `devcontrol/dev-tools:latest`; preferred;
- `ubuntu26.04` - build an Ubuntu 26.04 standalone runner;
- `cuda` - build from an operator-selected CUDA base image;
- `lightweight` - build a smaller Ubuntu 26.04 runner.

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

Create the llama.cpp host runner container with the dev-tools profile:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime podman \
    --container-profile dev-tools \
    --model Ministral-8B-Instruct-2410-Q5_K_M.gguf
```

Create the Ollama host runner container and install Ollama inside it:

```bash
./install.sh --runtime ollama --mode container \
    --container-runtime podman \
    --container-profile dev-tools \
    --ollama-model mistral \
    --install-ollama --pull-model
```

Use Docker instead of Podman where Docker is the available engine:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime docker \
    --container-profile dev-tools \
    --pull-image --recreate-container
```

## Host CLI chat and external containers

When `AGNT_MODE=container`, host CLI chat runs inside `agnt-host`:

```bash
./agent.sh --workspace /home/user/PRO/AGNT
```

The host script starts or reuses `agnt-host`, mounts the selected workspace at `/workspace`, and executes `/opt/agnt/agent.sh` inside the runner. The chat process is containerised even though it is launched from the host terminal.

Manual host check:

```bash
AGNT_MODE=container ./agent.sh \
    --workspace /home/user/PRO/AGNT \
    "Reply exactly: HOST_RUNNER_OK"

podman inspect agnt-host --format '{{range .Mounts}}{{println .Source "=>" .Destination}}{{end}}'
```

The mount list must include the selected workspace at `/workspace`.

If the Chat Completions request returns HTTP 400, rerun with the same prompt and capture the response body:

```bash
curl -sS -i \
    -H 'Content-Type: application/json' \
    -d '{
        "model": "mistral",
        "messages": [
            {"role":"system","content":"Reply exactly: CHAT_OK"},
            {"role":"user","content":"Reply exactly: CHAT_OK"}
        ],
        "stream": false,
        "temperature": 0.15
    }' \
    http://127.0.0.1:11434/v1/chat/completions
```

Do not repeat the model pull. Ollama can reuse `mistral` from `/root/.ollama`. Keep `AGNT_HOST` recreation out of the loop until the 400 response is identified.

If `agnt-host` was recreated or Ollama was not installed in the new container:

```bash
./install.sh --runtime ollama --mode container \
    --container-profile dev-tools \
    --container-runtime podman \
    --ollama-model mistral \
    --install-ollama --pull-model
```

Then rerun host chat:

```bash
./agent.sh --workspace /home/user/PRO/AGNT \
    "Reply exactly: HOST_RUNNER_OK"
```

Verify Ollama and the persistent mount:

```bash
curl -fsS http://127.0.0.1:11434/api/tags
podman exec -u root agnt-host ollama list
podman inspect agnt-host --format '{{range .Mounts}}{{println .Source "=>" .Destination}}{{end}}'
```

`agnt-host` is not the intended VS Code workspace. An existing or separate workspace container should keep its own VS Code session and reach the runner endpoint through `host.containers.internal`.

Example:

- llama.cpp: `http://host.containers.internal:9931/v1/chat/completions`
- Ollama: `http://host.containers.internal:11434/v1/chat/completions`

AGNT does not replace or attach to VS Code's Copilot model. The VS Code Chat provider may use a separate local OpenAI-compatible endpoint, while `/opt/agnt/mcp_server.sh` supplies workspace file and shell tools to an MCP-enabled VS Code configuration.

For a one-shot VS Code setup, run:

```bash
./vscode-setup.sh \
    --workspace /workspaces/AGNT \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral
```

On the host rather than inside a container, omit `--chat-url` to use `http://127.0.0.1:11434/v1/chat/completions`.

The script writes:

- `<workspace>/.mcp.json` for the native workspace MCP server
- `~/.config/Code/User/chatLanguageModels.json` for the Custom Endpoint model

The chat model uses a dummy `apiKey: "ollama"` value. Ollama ignores authentication; no secret or provider key is used.

Ready-to-copy references:

- [MCP config](./templates/vscode-mcp.json.example)
- [Chat model config](./templates/chatLanguageModels.json.example)

The installer saves local configuration in `config.env` and `~/.config/agnt/config.env`. Neither file is a credential store. Model GGUF files and Ollama model downloads remain operator-controlled.

Use `--check` or `--dry-run` before changing an unfamiliar host:

```bash
./install.sh --check
./install.sh --runtime llama --mode container --dry-run
```

Pulling a container image is explicit:

```bash
./run_inference_container.sh llama --pull-image --recreate
```

## Container resource passthrough

The dev-tools category image is used as-is. AGNT does not add GPU flags or install host resource packages. Podman and Docker containers created from the existing dev-tools image keep the resource passthrough already configured on this host.

## Dev-control and standalone container templates

Dev-control owns reusable workspace/devcontainer image generation. AGNT does not generate or overwrite a project `.devcontainer` directory.

The relevant dev-control workflow is:

- [Container generator documentation](https://github.com/XAOSTECH/dev-control/blob/main/docs/README.md#dc-container--devcontainer-generator)
- [Container generator script](https://github.com/XAOSTECH/dev-control/blob/main/scripts/containerise.sh)
- [Dev-Control installation guide](https://github.com/XAOSTECH/dev-control/blob/main/docs/INSTALL.md)

Build the reusable dev-tools image only when it is missing locally:

```bash
dc contain --base --dev-tools --defaults
dc contain --img --dev-tools
```

AGNT also ships operator-readable standalone profiles:

- [dev-tools devcontainer reference](./templates/dev-tools.devcontainer.json.example)
- [VS Code MCP reference](./templates/vscode-mcp.json.example)
- [VS Code Chat model reference](./templates/chatLanguageModels.json.example)
- [Ubuntu 26.04 Containerfile](./templates/ubuntu26.04.Containerfile)
- [CUDA Containerfile](./templates/cuda.Containerfile)
- [Lightweight Containerfile](./templates/lightweight.Containerfile)

Use or build a standalone profile explicitly:

```bash
./containerise.sh --profile ubuntu26.04 --runtime llama --dry-run
./containerise.sh --profile ubuntu26.04 --runtime llama --build-llama

./containerise.sh --profile lightweight --runtime ollama --install-ollama --pull-model --dry-run

./containerise.sh \
    --profile cuda \
    --runtime llama \
    --cuda-base-image docker.io/nvidia/cuda:TAG-ubuntu26.04 \
    --dry-run
```

CUDA requires an operator-selected base image. AGNT does not guess or download a CUDA image tag.

## Clean up the earlier runner

Preview removal of all AGNT containers and host runtime setup:

```bash
./cleanup.sh --all --dry-run
./cleanup.sh --all
```

`--all` retains model, session and Ollama state. Remove everything, including model/session state, with:

```bash
./cleanup.sh --purge --dry-run
./cleanup.sh --purge
```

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

Model and session deletion is explicit:

```bash
./cleanup.sh --remove-model-files --dry-run
./cleanup.sh --remove-model-files
./cleanup.sh --remove-session-files --dry-run
./cleanup.sh --remove-session-files
./cleanup.sh --remove-ollama-state --dry-run
./cleanup.sh --remove-ollama-state
```

Use `./install.sh --replace-runtime` when switching runtime or run style. The replacement step removes the previous AGNT containers or host runtime but leaves model and session files by default.

## Host setup

The host keeps manually downloaded GGUF files in `models/`. The inference container mounts that directory read-only.

Use `mcp-setup.sh --check` to recognise the host runtime and container image. It does not clone AGNT, clone llama.cpp or download models.

Optional host llama.cpp source is not required for containerised inference. It can be removed after the container runner is verified.

## Start the llama.cpp runner

Container mode listens on host port `9931` and uses the existing dev-tools image.

```bash
AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf \
./run_inference_container.sh llama --build-llama
```

If the container image is already available, omit `--pull-image`:

```bash
AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf \
./run_inference_container.sh llama
```

Useful environment overrides:

- `AGNT_MODEL=Ministral-8B-Instruct-2410-Q5_K_M.gguf`
- `AGNT_CONTAINER_IMAGE=devcontrol/dev-tools:latest`
- `AGNT_CONTAINER_RUNTIME=podman`
- `AGNT_PORT=9931`
- `AGNT_CTX_SIZE=32768`
- `AGNT_PARALLEL=1`
- `AGNT_N_GPU_LAYERS=99`

## Ollama alternative

Ollama is a redundant inference runtime and does not depend on a llama.cpp checkout. Container mode installs Ollama inside `agnt-host`; host mode installs Ollama on the host.

The installer detects missing `curl` and `zstd` prerequisites. Host mode installs them through the host package manager. Container mode installs them inside `agnt-host` without changing the host.

Container setup shows each stage with an `[agnt-host]` prefix: dependency checks, package installation, Ollama binary verification, service startup and model pull.

```bash
./install.sh --runtime ollama --mode container \
    --ollama-model mistral \
    --install-ollama --pull-model
```

Start or reuse the runner without recreating it:

```bash
./run_inference_container.sh ollama
```

Host mode:

```bash
./install.sh --runtime ollama --mode host \
    --install-ollama --ollama-model mistral --pull-model
./run_ollama.sh
```

Ollama model pulls require `--pull-model`; this script does not guess or download credentials or provider keys.

Model cache state is mounted at `AGNT_MODELS_DIR/ollama` and appears inside the runner at `/root/.ollama`. An existing model is detected with `ollama show`; it is not downloaded again. Interrupted pulls leave resumable Ollama blob state in that directory.

The Ollama runtime archive is cached at `AGNT/cache/downloads/ollama/`. Apt package downloads are cached at `AGNT/cache/apt/`. Recreating `agnt-host` extracts the cached runtime archive without retaining an extracted runtime tree.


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

- `AGNT_CONTEXT_MESSAGES=80`
- `AGNT_COMPACT_CONTEXT_MESSAGES=40`
- `AGNT_COMPACT_KEEP_MESSAGES=12`
- `AGNT_ALLOW_SUBAGENTS=1`
- `AGNT_MAX_SUBAGENTS=3`
- `AGNT_MAX_SUBAGENT_DEPTH=2`
- `AGNT_MAX_SUBAGENT_BATCH=3`
- `AGNT_SUBAGENT_MAX_ITERATIONS=10`
- `AGNT_SUBAGENT_CONTEXT_MESSAGES=40`
- `AGNT_SUBAGENT_TIMEOUT=900`
- `AGNT_SUBAGENT_MAX_OUTPUT=16384`

Set `AGNT_ALLOW_SUBAGENTS=0` to disable delegation completely. Set `AGNT_MAX_SUBAGENT_DEPTH=1` to allow one sub-agent level without grandchildren.

When active context reaches `AGNT_COMPACT_CONTEXT_MESSAGES`, AGNT asks the same selected endpoint for a concise technical summary, preserves the system prompt and the newest `AGNT_COMPACT_KEEP_MESSAGES` turns, and writes the compaction event to the transcript. If summarisation fails, it falls back to retaining the system prompt and newest `AGNT_CONTEXT_MESSAGES` turns.

In interactive mode, enter `/compact` to request compaction immediately. `/clear` starts a new context, and `/session` prints the active session paths.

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

`agnt-host` reuses `devcontrol/dev-tools:latest` and publishes its inference endpoint on the host loopback. It only mounts AGNT scripts, source and model/cache state required by the selected runtime.

The host CLI wrapper [agent.sh](./agent.sh) re-executes inside `agnt-host` when `AGNT_MODE=container`. It mounts the selected workspace at `/workspace`, and MCP tools operate only inside that mounted workspace.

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

Run a keyless endpoint turn from an existing workspace or VS Code devcontainer:

```bash
AGNT_API_URL=http://host.containers.internal:9931/v1/chat/completions \
AGNT_APPROVAL_MODE=deny \
AGNT_ALLOW_SUBAGENTS=0 \
./agent.sh \
    --session container-smoke \
    --workspace /workspaces/AGNT \
    --result-only \
    "Reply exactly: CONTAINER_OK"
```
