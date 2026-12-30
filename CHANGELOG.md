
## [0.1.4] - 2026-12-30

### Added
- add multi-model chatLanguageModels.json generation (AGNT_OLLAMA_MODELS)
- print generated models JSON to terminal after every vscode-setup.sh run
- add --print-models-json flag for on-demand JSON regeneration without file writes
- add --models flag to vscode-setup.sh for comma-separated multi-model override
- add --ollama-models flag and 'a' menu option to install.sh for extra model registration
- fix context window: non-split models keep full context (32768) when split mode is on
- add --print-models-block for provider-only JSON with no outer []
- add --ollama-extension-only to remove AGNT customendpoint provider entries safely
- add host-managed vscode-host-setup.sh for project containers that do not mount AGNT
- make Ollama.ollama the default VS Code provider path
- forward split-inference flags through containerise.sh
- print copy-ready chatLanguageModels.json immediately after Ollama runner setup
- keep split-model stdout clean so the derived model ID is not polluted

## [0.1.3] - 2026-12-30

### Added
- add GPU+CPU split inference mode (--split-inference flag)
- add _agnt_model_layers and _agnt_split_multiplier functions for time-cost estimates
- display per-model wall-time multiplier in interactive install menu when split mode is on
- set OLLAMA_GPU_OVERHEAD=0 and OLLAMA_MAX_LOADED_MODELS=1 in runner when split mode is on
- use reduced context window (AGNT_SPLIT_CTX_SIZE) in vscode-setup when split mode is on
- create derived Ollama split tags with num_ctx and num_gpu parameters
- make interactive Ollama model selection override saved AGNT_OLLAMA_MODEL
- add GPU and system-RAM resource detection and logging to runtime/resources.log
- add HuggingFace public GGUF model browser (no credentials) to the install model menu
- add VRAM-fit labels to the interactive Ollama model menu
- extend curated model list to 8 tool-capable entries
- log detected GPU inside the runner container at Ollama start

## [0.1.1] - 2026-12-25

### Added
- add optional vLLM container serving scaffold
- remove VSIX build dependency
- expose tool capabilities
- add mutation checkpoints
- add Plan mode and repository map
- add loopback ports and GPU passthrough
- align devcontainer MCP templates
- add container smoke check
- improve Ollama provider
- add container MCP setup preflight
- route inference through agnt-host
- make AGNT setup container-first
- add local Ollama language model provider
- add complexity pre-flight to route effort and tool set
- add per-step elapsed time and tool argument verbosity
- add conversation compaction
- write chat endpoint and MCP config
- add one-shot MCP and model setup
- run host chat inside agnt-host
- add standalone runner profiles
- add all and purge modes
- remove runtime state combinations
- automate runtime model setup
- support host and container runtimes
- add dev-tools host fallback
- remove host-only pollution
- remove stale AGNT containers
- add dedicated service container
- recognise saved host config
- reuse local dev-tools image
- add cross platform host setup
- spawn bounded subagents
- add subagent session mode
- detect Ollama runtimes
- add Ollama host alternative
- support runtime-neutral endpoints
- sandbox host workspace tools
- add persistent host sessions
- add host llama server runner
- adapt file_read + file_write + add  list_dir + file_append + file_replace
- use common_fit_params + Ministral
- set expanded token context + harden SYSTEM_PROMPT
- internal checklist + extra tool +pass max_tokens to PAYLOAD + fix(agent+mcp_server): fix \ artefacts + use printf
- add one-shot and agent mode + add  file_read excemption
- container files + run dispatcher + gitignore + use 9931

### Fixed
- resolve chat model registration against the active VS Code profile
- enable Copilot harness direct endpoints for remote and devcontainer sessions
- declare supported edit-tool metadata for Custom Endpoint models
- replace forced-tool smoke payloads with natural tool choice and tool-result follow-up
- reject Ollama models that do not advertise tool calling for VS Code agent setup
- prove Chat Completions tool negotiation in the VS Code smoke check
- preserve loopback Ollama endpoints while an agent is re-executed inside agnt-host
- verify Ollama model tool capability in runner and installer checks
- expose built-in edit tools and AGNT MCP tools through a workspace agent
- preflight custom-agent and Ollama tool-calling configuration
- remove unsupported fields from generated workspace MCP configuration
- extend the official documentation allowlist for AGNT dependencies
- add hallucination guardrails and bounded official-document fetch
- log Ollama cache integrity and migrate legacy download caches
- add workspace codebase search and read-only Git MCP tools
- document profile-scoped chatLanguageModels and add a workspace snippet
- align Custom Endpoint metadata with VS Code 1.151.1
- remove unsupported direct-endpoint setting from generated VS Code setup
- avoid Podman network attachment on reruns with pasta runtimes
- unify generated environment format
- apply ShellCheck and shfmt remediation
- support Docker and Podman aliases
- verify loopback and GPU profile
- reject host runtime execution
- remove host mode from setup interfaces
- mount selected workspace in runner
- align package licence
- use llama endpoint in agnt-host
- check container inference endpoint
- check runner container state
- tidy setup instructions
- harden protocol and workspace boundaries
- translate local endpoints for containers
- always estimate complexity; fix colours and word-boundary patterns
- default URLs to host.containers.internal
- bind inference port to all interfaces
- forward model name into container re-exec
- report Ollama 400 payload
- preserve Ollama and session state
- cache archive and prune stale images
- cache runtime archive and model state
- self-heal Ollama container setup
- persist Ollama runtime cache
- persist Ollama runtime state
- avoid repeat installs and pulls
- show container Ollama progress
- prepare Ollama host prerequisites
- install Ollama container prerequisites
- reuse dev-tools host image
- bind API ports to loopback
- separate workspace from inference
- launch container inference runner
- route launchers into containers
- support interactive sudo elevation
- apply ShellCheck, shfmt and CodeQL remediation

### Changed
- docs(container): guide secure local AI patterns
- docs(changelog): record container integration improvements
- docs(readme): add container VS Code integration guide
- refactor(project): container-first ops and per-step inference timing
- chore(dc-init): load workflows,actions,docs
- docs(readme): document runner and cleanup
- docs(readme): describe Ollama prerequisites
- docs(readme): describe dev-tools runner
- docs(readme): guide dev-tools host setup
- docs(readme): document container runner recovery
- chore(deps)(deps): bump signpath/github-action-submit-signing-request
- chore(deps)(deps): bump XAOSTECH/dev-control/.github/actions/identity
- docs(readme): add setup test workflows
- docs(readme): document subagent delegation
- docs(readme): document runtime alternatives
- docs(readme): document host local agent architecture
- chore: pre-refactor cleanup
- chore(workflows): update source-resolved action dependencies
- chore(dc-init): load all templates
- chore(gitignore): reformat + add models

## Unreleased

### Added
- add host-neutral container configuration
- add VS Code MCP setup preflight
- add project devcontainer smoke check
- add Plan and Act agent modes
- add project instruction loading and lightweight repository maps
- add session-local mutation checkpoints
- add explicit NVIDIA and AMD GPU passthrough profiles

### Fixed
- route llama.cpp and Ollama launchers through agnt-host
- translate loopback endpoints for project devcontainers
- harden MCP protocol and workspace path boundaries
- bind inference ports only to loopback
- use container ports inside the inference runner
- reject host agent and runtime launch
- remove the unnecessary VS Code VSIX build dependency

### Changed
- make container mode the default and reject host runtime launch
- use the VS Code custom endpoint fallback with workspace MCP
- document project devcontainer to agnt-host integration

## [0.1.0] - 2026-12-23

### Added
- write chat endpoint and MCP config
- add one-shot MCP and model setup
- run host chat inside agnt-host
- add standalone runner profiles
- add all and purge modes
- remove runtime state combinations
- automate runtime model setup
- support host and container runtimes
- add dev-tools host fallback
- remove host-only pollution
- remove stale AGNT containers
- add dedicated service container
- recognise saved host config
- reuse local dev-tools image
- add cross platform host setup
- spawn bounded subagents
- add subagent session mode
- detect Ollama runtimes
- add Ollama host alternative
- support runtime-neutral endpoints
- sandbox host workspace tools
- add persistent host sessions
- add host llama server runner
- adapt file_read + file_write + add  list_dir + file_append + file_replace
- use common_fit_params + Ministral
- set expanded token context + harden SYSTEM_PROMPT
- internal checklist + extra tool +pass max_tokens to PAYLOAD + fix(agent+mcp_server): fix \ artefacts + use printf
- add one-shot and agent mode + add  file_read excemption
- container files + run dispatcher + gitignore + use 9931

### Fixed
- apply ShellCheck and shfmt remediation
- cache archive and prune stale images
- cache runtime archive and model state
- self-heal Ollama container setup
- persist Ollama runtime cache
- persist Ollama runtime state
- avoid repeat installs and pulls
- show container Ollama progress
- prepare Ollama host prerequisites
- install Ollama container prerequisites
- reuse dev-tools host image
- bind API ports to loopback
- separate workspace from inference
- launch container inference runner
- route launchers into containers
- support interactive sudo elevation
- apply ShellCheck, shfmt and CodeQL remediation

### Changed
- docs(readme): document runner and cleanup
- docs(readme): describe Ollama prerequisites
- docs(readme): describe dev-tools runner
- docs(readme): guide dev-tools host setup
- docs(readme): document container runner recovery
- chore(deps)(deps): bump signpath/github-action-submit-signing-request
- chore(deps)(deps): bump XAOSTECH/dev-control/.github/actions/identity
- docs(readme): add setup test workflows
- docs(readme): document subagent delegation
- docs(readme): document runtime alternatives
- docs(readme): document host local agent architecture
- chore: pre-refactor cleanup
- chore(dc-init): load workflows,actions,docs
- chore(workflows): update source-resolved action dependencies
- chore(dc-init): load all templates
- chore(gitignore): reformat + add models

