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

AGNT is a host-managed checkout for a containerised local coding-agent runner. It keeps inference, model files, prompt caches and runtime state inside containers or persistent mounted state.

It does not use BYOK, cloud API keys or model-provider credentials. A Hugging Face key is not required for manually downloaded GGUF files.

## Architecture

```text
Host
├── Podman or Docker
├── AGNT checkout
├── agnt-host inference container
└── persistent model, cache and session mounts

Development container
├── devcontrol/dev-tools:latest
├── /opt/agnt/agent.sh - read-only host mount
├── /opt/agnt/mcp_server.sh - read-only host mount
└── project workspace - bind mount

llama.cpp endpoint: http://127.0.0.1:9931
Ollama endpoint: http://127.0.0.1:11434
Container llama.cpp endpoint: http://host.containers.internal:9931
Container Ollama endpoint: http://host.containers.internal:11434
```

llama.cpp and Ollama both serve OpenAI-compatible chat-completions endpoints; an inference endpoint has no agent loop of its own. For the VS Code chat window the agent loop is VS Code's own Agent Host, which calls the runner and executes built-in and MCP tools inside the project container. `agent.sh` is an optional terminal or headless agent loop for use without VS Code and is not required for the chat-window path. MCP tools and file operations are handled by `mcp_server.sh`.

## AGNT inference container

AGNT reuses `devcontrol/dev-tools:latest` as the inference container. The existing image supplies the shell and build tools used by the runner:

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

Run the installer in container mode without forced image pulls or model downloads:

```bash
./install.sh --interactive
```

Interactive setup offers a model menu for the Ollama runtime. It first detects your host GPU, VRAM, and system RAM (via `nvidia-smi` and `/proc/meminfo`) and logs them to `runtime/resources.log`. Each curated model is tagged with its fit for the detected VRAM:

- `[fits]` – the model sits comfortably in VRAM.
- `[tight]` – the model is within ~2 GB of VRAM capacity; Ollama handles the overflow with system RAM.
- `[large]` – the model exceeds VRAM substantially; it will run slowly via heavy CPU offloading.

The menu also shows any models already downloaded in your Ollama model store and offers a **HuggingFace browser** (`h`) that queries the public HuggingFace API (no credentials required) for GGUF models matching your search query, labelled with the same VRAM fit indicator. Use this to discover community models not in the curated list, then download them manually with `ollama pull hf.co/OWNER/REPO:tag`.

For the hardware in this example (RTX 8 GB VRAM, 2×8 GB system RAM):

| Model | VRAM label |
|---|---|
| qwen3-coder:30b | `[large]` – 19 GB needed |
| devstral | `[large]` – 15 GB needed |
| qwen3-coder:14b | `[tight]` – 9 GB needed, Ollama offloads ~1 GB to RAM |
| qwen3-coder:8b | `[fits]` – 5.2 GB ✓ recommended |
| qwen2.5-coder:7b | `[fits]` – 4.7 GB ✓ |

Interactive selection overrides a saved `AGNT_OLLAMA_MODEL`; leaving the model selection blank keeps the saved model. Pass `--ollama-model NAME` to suppress the menu and select a model non-interactively.

### Split inference mode

For models larger than your VRAM, Ollama automatically distributes transformer layers across GPU and CPU. This costs only wall-clock time – the model's reasoning quality and context capacity are unchanged because the full weight matrix is still used for every token; only the memory bus doing the work is slower.

Enable split inference to run a larger model at a time penalty:

```bash
./install.sh --interactive --split-inference
# or combined with a specific context window size:
./install.sh --interactive --split-inference --split-ctx 8192
# or override the estimated GPU layer count:
./install.sh --interactive --split-inference --split-gpu-layers 29
```

The interactive model menu then replaces `[large]` and `[tight]` labels with a measured time multiplier per model:

```
  Split inference: ON  (GPU+CPU layer split, OLLAMA_GPU_OVERHEAD=0)
  Context window : 8192 tokens (saves VRAM for model layers)

  3) qwen3-coder:14b               [split ~3.4x slower]  [downloaded]
     strong coding 14B – needs CPU offloading on 8 GB VRAM
  1) qwen3-coder:30b               [split ~7.0x slower]
     strong coding 30B MoE, 3.3B active per token
```

The multiplier is estimated from the layer count, weight-per-layer, available VRAM, and the memory-bandwidth ratio between GPU and CPU (RTX 8 GB vs DDR4 dual-channel ≈ 10×). It reflects the actual architectural cost of moving activations across a PCIe/RAM bus on each forward pass.

For the RTX 8 GB / 16 GB DDR4 reference system:

| Model | Layers on GPU / CPU | Estimated speed |
|---|---|---|
| qwen3-coder:30b | 16 / 32 | ~7× slower than a 7B in VRAM |
| devstral (24B) | ~20 / 28 | ~5.2× slower |
| qwen3-coder:14b | 29 / 11 | ~3.4× slower |
| qwen3-coder:8b | fits entirely | baseline |

When split inference creates a derived model, it uses a tag such as `qwen3-coder:14b-agnt-split`. The derived tag is created from the original Ollama model and carries `PARAMETER num_ctx 8192` plus `PARAMETER num_gpu 29` when that parameter is accepted by the installed Ollama version. If Ollama rejects `num_gpu`, AGNT retries with context-only settings and Ollama performs automatic split scheduling. The VS Code model entry uses the derived tag while the runner retains the original tag for explicit pulls.

Enable split inference globally by setting `AGNT_SPLIT_INFERENCE=1` in your user config (`~/.config/agnt/config.env`) or in the repo `config.env`. Use `AGNT_SPLIT_CTX_SIZE=8192` to override the context window for the VS Code model entry (smaller context = less KV cache VRAM = more layers on GPU).

Set `AGNT_SPLIT_GPU_LAYERS=29` to override estimated GPU layers, or pass `--split-gpu-layers 29`. Use `0` for CPU-only, `-1` is not accepted by the AGNT validation but the derived context-only fallback asks Ollama to decide automatically.

**What the runner actually changes when split mode is on:**
- `OLLAMA_GPU_OVERHEAD=0` removes Ollama's default VRAM reservation (~500 MB), giving those layers back to the model.
- `OLLAMA_MAX_LOADED_MODELS=1` prevents a second model from fragmenting VRAM while the split model is loaded.
- `OLLAMA_NUM_PARALLEL=1` avoids simultaneous requests that would otherwise require duplicate KV cache on GPU.

You do not need to change quantisation or use a different model file. Ollama handles the split automatically at load time.

Container setup creates `agnt-host` from `devcontrol/dev-tools:latest`. It does not create or manage project devcontainers.

Configure VS Code from the host, so AGNT does not need to be mounted into every project container:

```bash
./vscode-host-setup.sh --workspace /absolute/path/to/project --ollama-extension-only
```

The host wrapper discovers the running project devcontainer through Podman or Docker labels and mounts, copies the setup scripts into the container only when `/opt/agnt/vscode-setup.sh` is unavailable, and runs setup inside that container. It does not install Ollama or Node.js on the host. Use `--customendpoint-fallback` only for a customendpoint provider that is explicitly required; the official Ollama extension is the default.

If `devcontrol/dev-tools:latest` is missing, create or reuse it through dev-control:

```bash
dc contain --base --dev-tools --defaults
dc contain --img --dev-tools
```

Container setup exposes these profiles:

- `dev-tools` - reuse `devcontrol/dev-tools:latest`; preferred;
- `ubuntu26.04` - build an Ubuntu 26.04 standalone runner;
- `cuda` - build from an operator-selected CUDA base image;
- `lightweight` - build a smaller Ubuntu 26.04 runner.

For an existing OpenAI-compatible endpoint, keep the endpoint outside AGNT and use container mode:

```bash
./install.sh --runtime openai --mode container \
    --api-url http://127.0.0.1:1234/v1/chat/completions
```

Create the llama.cpp runner container with the dev-tools profile:

```bash
./install.sh --runtime llama --mode container \
    --container-runtime podman \
    --container-profile dev-tools \
    --model Ministral-8B-Instruct-2410-Q5_K_M.gguf
```

Create the Ollama runner container and install Ollama inside it:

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

## Container CLI chat and VS Code

The default `AGNT_MODE=container` starts or reuses `agnt-host`, mounts the selected project workspace at `/workspace`, and runs the agent inside the runner.

From the project devcontainer terminal:

```bash
AGNT_MODE=container \
./agent.sh --workspace "$PWD" \
    "Reply exactly: HOST_RUNNER_OK"
```

The mount list must contain the project workspace at `/workspace`. The inference service remains inside `agnt-host` and is published only on the container runtime's loopback.

From a project devcontainer, reach Ollama and llama.cpp through:

- llama.cpp: `http://host.containers.internal:9931/v1/chat/completions`
- Ollama: `http://host.containers.internal:11434/v1/chat/completions`

When `agnt-host` is on the same user-defined container network, use `http://agnt-host:11434/v1/chat/completions`. In runtimes that do not provide shared DNS, use `host.docker.internal` or `host.containers.internal` only when those aliases forward the loopback host port.

AGNT does not replace or attach to VS Code's Copilot model. It registers a custom chat-completions endpoint and workspace MCP server. Run setup inside the project devcontainer:

```bash
bash AGNT/vscode-setup.sh \
    --workspace "$PWD" \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral
```

For a VS Code agent, the selected Ollama model must advertise the `tools` capability through `/api/show`. Setup rejects an Ollama model that does not advertise tool support; pass `--allow-unsupported-tools` only for a chat-only endpoint.

Verified tool-capable Ollama examples include `mistral`, `llama3.2`, `qwen2.5-coder`, `qwen3` and `qwen3.5:4b`. The `/api/show` result is authoritative for the exact model tag in use; model documentation alone is not enough.

Tool advertising and repository-editing reliability are different. `mistral` is not an established repository-editing default. Prefer an agentic coding model such as `devstral` or `qwen3-coder:30b` for real edit trials when its hardware footprint is available.

The setup script writes:

- `<workspace>/.mcp.json` for the workspace MCP server;
- `<workspace>/.github/copilot-instructions.md` for workspace tool routing;
- `<workspace>/.github/agents/agnt.agent.md` for Copilot built-in and AGNT MCP tools;
- the active VS Code profile's `chatLanguageModels.json` for the custom endpoint;
- `<workspace>/.vscode/settings.json` enables Copilot harness BYOK models.

### Multi-model registration and JSON management

`vscode-setup.sh` registers all models in `AGNT_OLLAMA_MODELS` (space-separated) as a single `AGNT Ollama` provider entry in `chatLanguageModels.json`, each with the shared runner URL. After writing the file it always prints the generated JSON block to the terminal:

```
── chatLanguageModels.json file (full top-level array) ──
[ ... ]
── end ──
```

The full top-level array is required when replacing or copying the complete `chatLanguageModels.json` file. For adding one provider entry to an existing array, use the provider-only block:

```bash
bash vscode-setup.sh --print-models-block
# or
bash vscode-setup.sh --print-models-block --models qwen3-coder:8b,mistral
```

The provider block begins with `{` and has no outer `[]`. Keep the outer array in the complete file.

Regenerate the display at any time without touching files:

```bash
bash vscode-setup.sh --print-models-json
# or force a specific set:
bash vscode-setup.sh --print-models-json --models qwen3-coder:8b,qwen3-coder:14b-agnt-split,mistral
```

To add models to the VS Code picker without changing the runner model, use the `a` option in the interactive menu, or set `AGNT_OLLAMA_MODELS` directly in `config.env` or `~/.config/agnt/config.env`:

```bash
# in config.env – runner pulls qwen3-coder:8b; both models appear in VS Code
export AGNT_OLLAMA_MODEL="qwen3-coder:8b"
export AGNT_OLLAMA_MODELS="qwen3-coder:8b mistral qwen2.5-coder:7b"
```

When split inference is on, only the derived split model (e.g. `qwen3-coder:14b-agnt-split`) receives the reduced context window; all other models in the list keep the full 32768-token context window.

`chatLanguageModels.json` is profile-scoped. VS Code 1.151.1 resolves it from the active profile's `languageModelsResource`; it does not watch `.vscode/chatLanguageModels.json` or another workspace-local drop-in file. The Agents window profile inherits the default profile's language-model resource.

You may keep [chatLanguageModels.workspace-snippet.json.example](./templates/chatLanguageModels.workspace-snippet.json.example) in a project for documentation or copy operations, but VS Code will not load it automatically.
Pass `--chat-models-file` with an exact profile `chatLanguageModels.json` path when the active VS Code profile is not the default profile.

`vscode-setup.sh` resolves the active VS Code profile from workspace profile associations when available. For a named profile that does not inherit language models, it writes to `<profile-root>/profiles/<profile-id>/chatLanguageModels.json`. It writes to the default profile resource for the default and Agents-window profiles.

For the Copilot harness in a devcontainer or remote session, setup enables both `chat.agentHost.byokModels.enabled` and `chat.agentHost.byokModels.directEndpoints.enabled`. The direct-endpoint setting is experimental and may not expose an HTTP endpoint that is only reachable on the remote host. For this container-to-container setup, keep the Ollama URL reachable inside the remote/container network and verify it in the Chat Debug view.

### Register models with the official Ollama extension (recommended)

The 2026 path for local models in VS Code is the official Ollama extension (`Ollama.ollama`), which Microsoft's model-providers documentation recommends over the deprecated built-in Ollama provider. The generated devcontainer adds the extension and sets `ollama.endpoint` to the runner base URL (for example `http://agnt-host:11434`), so the runner's tool-capable models appear in the model picker with native `/api/show` capability detection. `vscode-setup.sh` also writes `ollama.endpoint` into `<workspace>/.vscode/settings.json`, derived from the chat URL.

The official extension registers models under the third-party vendor `ollama-models`. A devcontainer is remote from the editor's perspective, and VS Code forwards only built-in BYOK vendors over direct endpoints, so an extension-provided vendor can be filtered out of a remote Copilot harness session. AGNT therefore keeps the `customendpoint` registration as the reliable fallback: `customendpoint` is on the built-in vendor allowlist. Use the Ollama extension model where it appears in the picker; use the `AGNT Ollama` custom endpoint model when the extension model is missing from a remote agent session.

If the customendpoint path repeatedly crashes in VS Code Agent Host, use the extension-only setup to remove only the `AGNT Ollama` provider entry while preserving unrelated providers:

```bash
bash vscode-setup.sh --ollama-extension-only --workspace "$PWD"
```

This mode writes `[]` or preserves unrelated provider objects in `chatLanguageModels.json`; it does not add or reproduce an Ollama customendpoint group.

The chat model uses a dummy `apiKey: "ollama"` value because Ollama ignores authentication. It is not a secret.

The model visibility toggle is owned by VS Code. Open **Chat: Manage Language Models**, find **AGNT Ollama mistral**, and enable its eye icon if hidden. AGNT does not write VS Code's internal `chatModelVisibility` storage key.

No npm install, VS Code extension build or VSIX installation is required. `.mcp.json` supplies workspace tools and `chatLanguageModels.json` supplies the local chat model.
The setup script preserves existing `.github/copilot-instructions.md` and `.github/agents/agnt.agent.md` files; it only creates the reference files when they are absent.
The generated agent exposes the VS Code `read`, `search`, `edit` and `execute` tool aliases plus the complete `agnt/*` MCP namespace. It also includes project custom instructions.

The custom endpoint model is registered with `vendor: "customendpoint"`, `apiType: "chat-completions"`, `toolCalling: true`, `contextWindow` and `maxOutputTokens`. VS Code 1.151.1 derives `maxInputTokens` as `contextWindow - maxOutputTokens`; model-level `apiType` is not required.
The model entry also declares `editTools` for VS Code edit-tool selection. This metadata does not prove that an individual model will issue correct edit calls. A coding-model trial is still required.
VS Code's built-in `#codebase` tool belongs to the Copilot integration and is not a tool call supplied by a custom endpoint. AGNT supplies repository awareness through MCP tools such as `repo_map`, `codebase_search`, `git_status`, `git_diff`, `git_log`, `file_read` and file mutation tools. The workspace instruction file directs the model to verify repository facts with those tools.

The workspace MCP file is limited to fields supported for root `.mcp.json`: local stdio entries use `type`, `command`, `args` and `env`. Tool availability comes from the MCP server's `tools/list` response; `cwd` and `tools:["*"]` are not supported in root `.mcp.json` and must not be added to new configurations.

For a project that does not contain the AGNT checkout, set `AGNT_DIR` on the host and add the reusable mount fragment to that project devcontainer:

```bash
export AGNT_DIR=/absolute/path/to/AGNT
bash "$AGNT_DIR/vscode-setup.sh" --print-mounts
```

The mount fragment bind-mounts only these AGNT files:

- `agent.sh`
- `mcp_server.sh`
- `vscode-setup.sh`
- `sessions`

It does not mount the AGNT checkout or project repository wholesale. The target project container can then run:

```bash
bash /opt/agnt/vscode-setup.sh \
    --workspace "$PWD" \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral
```

Ready reference: [project devcontainer template](./templates/project-devcontainer.json.example).

Before setup or after a container rebuild, run:

```bash
bash AGNT/vscode-setup.sh \
    --workspace "$PWD" \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral \
    --check
```

For a full read-only smoke check, run:

```bash
bash AGNT/vscode-smoke.sh \
    --workspace "$PWD" \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral
```

The smoke script verifies the endpoint, model, MCP initialisation, tool list and workspace file read. It does not start, pull or install anything.
It also verifies Ollama `/api/show` tool capability and a natural two-turn Chat Completions tool call. The first turn asks the model to choose a proof tool; the second turn supplies the tool result and requires the model to incorporate it.

The smoke script also proves MCP file editing:

- creates a uniquely named `.tmp/agnt-mcp-write-proof-*.txt` file;
- replaces `proof-v1` with `proof-v2`;
- reads the replaced content;
- removes only the temporary proof file.

It verifies codebase search and read-only Git status at the same time.
It also verifies an allowlisted official-document fetch and rejects a non-allowlisted URL.

### Verify a real VS Code edit

The terminal smoke is not proof that VS Code has delivered tools or that a model can edit. Use this disposable test once setup is complete:

1. Reload VS Code or run **Developer: Reload Window** after setup writes the profile model.
2. Run **Chat: Manage Language Models**, enable **AGNT Ollama mistral** in the eye control, and select the **Copilot** harness.
3. Select the **AGNT** custom agent and start a new chat.
4. Enable **chat.agentHost.agentDebugLog.enabled**, open **Developer: Open Agent Debug Logs**, and keep it visible.
5. Send a read-only proof first: `Use AGNT's repository tools to find AGNT/vscode-setup.sh and report the file path and its purpose. Do not edit anything.` Inspect the Chat Debug view and confirm the request contains file/search tool definitions and the response executes a read or search tool.
6. Send an edit proof in a throwaway file inside the workspace: `Create AGNT/.tmp/vscode-edit-proof.txt containing "proof-v1", replace it with "proof-v2", read the file back, and leave it at that state.`
7. Inspect the tool call and tool response in Agent Debug Logs. Expand the call to confirm the exact path and arguments. Read the file again or ask the model to read it before it claims completion.

Interpret the result by evidence:

- If edit/search tools are absent from the Chat Debug tool definitions, fix VS Code model, profile, MCP, harness or server discovery before blaming the model.
- If edit/search tools are present but the model only answers text, use a coding model with strong tool-calling behaviour, such as `devstral` or `qwen3-coder:30b`, and repeat with identical prompts.
- If a tool call is emitted but not executed, inspect approval, server output and Agent Debug Logs for the actual HTTP or MCP error.
- If the edit executes and a follow-up read confirms `proof-v2`, the model, VS Code tool routing and MCP/built-in edit paths are working.

Ready-to-copy references:

- [MCP config](./templates/vscode-mcp.json.example)
- [Chat model config](./templates/chatLanguageModels.json.example)
- [Copilot workspace instructions](./templates/copilot-instructions.md.example)
- [Copilot AGNT agent](./templates/agnt.agent.md.example)

Official VS Code references:

- [Add and use MCP servers](https://code.visualstudio.com/docs/agent-customization/mcp-servers)
- [Choose and configure language models](https://code.visualstudio.com/docs/agent-customization/language-models)
- [Add model providers and local models](https://code.visualstudio.com/docs/agent-customization/model-providers)
- [Workspace MCP configuration source](https://github.com/microsoft/vscode/blob/main/src/vs/platform/mcp/common/mcpWorkspaceConfiguration.ts)
- [Profile language-model resource source](https://github.com/microsoft/vscode/blob/main/src/vs/platform/userDataProfile/common/userDataProfile.ts)

Use `--check` or `--dry-run` before changing a runner:

```bash
./install.sh --check
./install.sh --runtime llama --mode container --dry-run
```

Pulling a container image is explicit:

```bash
./run_inference_container.sh llama --pull-image --recreate
```

## Container resource passthrough

The dev-tools category image is reused. AGNT adds GPU passthrough flags only when the selected NVIDIA or AMD profile is used and binds inference ports to loopback. It does not install host runtime packages.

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

## Remove runner containers

Preview container removal:

```bash
./cleanup.sh --remove-agent-container --remove-inference-containers --dry-run
```

Remove only the known AGNT containers:

```bash
./cleanup.sh --remove-agent-container --remove-inference-containers
```

Model, cache and session state are retained unless explicitly removed.

Model and session deletion is explicit:

```bash
./cleanup.sh --remove-model-files --dry-run
./cleanup.sh --remove-model-files
./cleanup.sh --remove-session-files --dry-run
./cleanup.sh --remove-session-files
./cleanup.sh --remove-ollama-state --dry-run
./cleanup.sh --remove-ollama-state
```

Use `./install.sh --replace-runtime` when switching runtime or container profile. The replacement step removes the previous AGNT containers but leaves model and session files by default.

## Container setup

The checkout keeps manually downloaded GGUF files in `models/`. The inference container mounts that directory read-only.

Use `mcp-setup.sh --check` to recognise the checkout and container runtime. It does not clone AGNT, clone llama.cpp or download models.

llama.cpp source is optional for containerised inference. The container profile builds or reuses the source mount only inside `agnt-host`.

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
- `AGNT_GPU=auto|nvidia|amd|none`

## Ollama alternative

Ollama is a redundant inference runtime and does not depend on a llama.cpp checkout. Container mode installs Ollama inside `agnt-host` only.

The installer detects missing `curl` and `zstd` prerequisites inside `agnt-host` and does not change the host package manager.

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

Ollama model pulls require `--pull-model`; this script does not guess or download credentials or provider keys.

Model cache state is mounted at `AGNT_MODELS_DIR/ollama` and appears inside the runner at `/root/.ollama`. An existing model is detected with `ollama show`; it is not downloaded again. Interrupted pulls leave resumable Ollama blob state in that directory.

The Ollama runtime archive is cached at `AGNT/cache/downloads/ollama/`. Apt package downloads are cached at `AGNT/cache/apt/`. Recreating `agnt-host` extracts the cached runtime archive without retaining an extracted runtime tree.

The runner reports the Ollama cache decision explicitly:

- cached archive path, size and SHA-256;
- zstd integrity result;
- SHA and download URL sidecar values;
- whether the archive was reused, recovered or downloaded;
- final archive size, SHA-256 and URL.

If a legacy cache exists outside `AGNT/cache/downloads/ollama/`, setup copies matching or newer archive and sidecar files into the canonical cache before starting `agnt-host`. It does not delete the legacy cache.


Select Ollama from the agent with:

```bash
AGNT_RUNTIME=ollama \
AGNT_API_URL=http://host.containers.internal:11434/v1/chat/completions \
AGNT_MODEL_NAME=qwen3.5:4b \
./agent.sh --workspace "$PWD" --session project "Implement the next task."
```

For another OpenAI-compatible local runtime, set `AGNT_RUNTIME=openai` and `AGNT_API_URL` to that runtime's chat-completions endpoint. The agent does not require a provider key for a local endpoint.

## vLLM backend comparison

vLLM is a high-throughput inference and serving engine. It is not a coding-agent loop, repository index or VS Code integration.
The benefit is optional: vLLM can improve throughput and GPU utilisation for longer-running or shared workloads, while AGNT continues to provide the project loop, MCP tools, approvals and sessions.
It is deliberately not a requirement or a default. Ollama or llama.cpp remain simpler choices for one-off local use.

The useful vLLM ideas for AGNT are:

- serve models through an OpenAI-compatible Chat Completions endpoint;
- use PagedAttention, continuous batching, prefix caching and streaming;
- use tensor, pipeline, data and expert parallelism where the hardware supports it;
- enable tool calling with a model-specific parser and chat template;
- use structured outputs only where a model and serving parser support it.

AGNT can use vLLM as a separate container backend while keeping MCP, workspace files, approvals and sessions inside AGNT.
The optional scaffold does not install vLLM on the host or pull an image or model without explicit flags:

```bash
./run_vllm_container.sh \
    --container-runtime podman \
    --model "$VLLM_MODEL" \
    --tool-call-parser "$VLLM_TOOL_PARSER" \
    --pull-image \
    --recreate
```

For a local model directory instead of a public model ID:

```bash
./run_vllm_container.sh \
    --container-runtime podman \
    --model-path /absolute/path/to/model \
    --tool-call-parser "$VLLM_TOOL_PARSER" \
    --pull-image \
    --recreate
```

Then connect the existing `agnt-host` runner to the optional server:

```bash
./install.sh \
    --runtime openai \
    --mode container \
    --network agnt \
    --api-url http://agnt-vllm:8000/v1/chat/completions
```

The vLLM container must be on the same container network as `agnt-host`, expose a Chat Completions endpoint, and use a model with working tool-call support. vLLM tool calling requires `--enable-auto-tool-choice`, a model-specific `--tool-call-parser`, and, when needed, `--chat-template`. It does not provide AGNT's workspace search or file editing.
Use `--check` to verify health and `--stop` to stop and remove only the named vLLM container.

Use Ollama when the goal is the smallest local setup or a simple desktop/container model store. Use llama.cpp for a direct GGUF server and explicit CPU/GPU build control. Use vLLM when throughput, batching, tensor parallelism or structured serving features matter more than setup simplicity.

Official references:

- [vLLM overview](https://docs.vllm.ai/en/latest/)
- [vLLM OpenAI-compatible server](https://docs.vllm.ai/en/latest/serving/online_serving/)
- [vLLM tool calling](https://docs.vllm.ai/en/latest/features/tool_calling/)
- [vLLM structured outputs](https://docs.vllm.ai/en/latest/features/structured_outputs/)
- [vLLM Docker deployment](https://docs.vllm.ai/en/latest/deployment/docker/)

## Run the agent

Run the agent from a project devcontainer that can reach `host.containers.internal:9931`.

```bash
./agent.sh --workspace "$PWD" --session AGNT "Improve the local agent."
```

The llama endpoint is the default. Set `AGNT_API_URL` explicitly to switch the endpoint, for example to `http://host.containers.internal:11434/v1/chat/completions` for Ollama.

Container CLI use:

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
- asks for approval before writes and shell commands by default in CLI use;
- uses VS Code-native approval when `AGNT_APPROVAL_MODE=allow` is set by the VS Code setup;
- exposes read-only `plan` mode with `repo_map`, `list_dir` and `file_read`;
- exposes `codebase_search`, `git_status`, `git_diff` and `git_log` for workspace and repository awareness;
- exposes `official_doc_fetch` for bounded reads from allowlisted VS Code, Microsoft Learn, Ollama, Docker, vLLM, MCP and repository documentation hosts;
- exposes mutation tools only in `act` mode;
- creates session-local checkpoints before workspace writes;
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

The container CLI wrapper [agent.sh](./agent.sh) re-executes inside `agnt-host` when `AGNT_MODE=container`. It mounts the selected workspace at `/workspace`, and MCP tools operate only inside that mounted workspace.

VS Code integration is optional. The same reusable runner can operate outside VS Code, so Copilot BYOK or provider configuration is not part of AGNT.

## Container security and 2026 patterns

The secure default is containment:

- inference runs in `agnt-host`, not in a host Ollama or llama.cpp process;
- published inference ports bind only to `127.0.0.1`;
- project source is mounted read-write only at the workspace path;
- the MCP server enforces a workspace boundary;
- shell execution starts disabled;
- VS Code Manual or session approvals remain the outer approval boundary;
- mutations create session-local checkpoints that can be listed and restored;
- Docker and Podman sockets are never mounted into `agnt-host`.

Use Plan mode for repository investigation:

```bash
./agent.sh --plan --workspace "$PWD" "Analyse the codebase and propose changes."
```

Use Act mode for edits:

```bash
./agent.sh --act --workspace "$PWD" "Implement the approved change."
```

Project instructions are loaded from `.agnt/rules.md`, `AGENT.md`, `.github/AGENT.md`, or `AGENTS.md`, up to 16 KiB per file. A lightweight `repo_map` tool supplies a tracked-file map for codebase context.
Prompts and tool schemas require workspace evidence before a file or repository fact is reported. Official external facts must come from `official_doc_fetch` or an exact user-provided source; AGNT does not infer skill or file names from model memory.

GPU passthrough is explicit:

- NVIDIA containers use `--gpus all` for Docker or the NVIDIA CDI device for Podman;
- AMD containers use AMD CDI devices;
- `AGNT_GPU=none` disables GPU passthrough;
- `AGNT_GPU=auto` detects common local NVIDIA or AMD devices;
- Metal is not available through a Linux container. On Apple hardware, use a containerized desktop model runner or Docker Model Runner and configure AGNT with its OpenAI-compatible endpoint.

Pinning is the preferred reproducibility boundary:

- pin the container runtime and image digest;
- pin Ollama or llama.cpp runtime versions;
- pin GGUF model files with SHA-256 checksums;
- pin VS Code extension and MCP package versions;
- keep `--dry-run`, `--check`, smoke and loopback checks operator-visible.

Useful official references:

- [VS Code Language Model Chat Provider API](https://code.visualstudio.com/api/extension-guides/ai/language-model-chat-provider)
- [VS Code agent approvals](https://code.visualstudio.com/docs/agents/run/approvals)
- [VS Code MCP servers](https://code.visualstudio.com/docs/agent-customization/mcp-servers)
- [Ollama Docker and tool calling](https://docs.ollama.com/docker)
- [llama.cpp Docker and function calling](https://github.com/ggml-org/llama.cpp/blob/master/docs/docker.md)
- [Docker MCP Gateway](https://docs.docker.com/ai/mcp-catalog-and-toolkit/mcp-gateway/)
- [AMD Container Toolkit](https://github.com/ROCm/container-toolkit)
- [Aider repository map](https://aider.chat/docs/repomap.html)

Docker MCP Gateway is suitable only as an optional, project-specific tool tier. It should receive a narrow profile and explicit tool allowlists. Container mutation tools and host-runtime access should remain separate and approved.

Continue and Roo are not maintained implementation targets: Continue is read-only/final 2.0.0 and Roo was shut down on 2026-05-15. Cline, Aider and VS Code's native APIs are useful design references rather than bundled dependencies.

## Testing

Runtime model loading, container reachability and benchmark tests belong to the operator environment.

Check setup recognition without starting or installing anything:

```bash
./mcp-setup.sh --check
```

Check the `agnt-host` runner container:

```bash
./run_inference_container.sh llama --check
./run_inference_container.sh ollama --check
podman ps --filter name=agnt-host
```

From a project devcontainer, run the complete VS Code smoke check:

```bash
bash AGNT/vscode-smoke.sh \
    --workspace "$PWD" \
    --chat-url http://host.containers.internal:11434/v1/chat/completions \
    --model mistral
```

For an agent-loop smoke test, run:

```bash
AGNT_API_URL=http://host.containers.internal:9931/v1/chat/completions \
AGNT_APPROVAL_MODE=deny \
AGNT_ALLOW_SUBAGENTS=0 \
./agent.sh \
    --session container-smoke \
    --workspace "$PWD" \
    --result-only \
    "Reply exactly: CONTAINER_OK"
```
