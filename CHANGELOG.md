

## Unreleased

### Added
- add host-neutral container configuration
- add VS Code MCP setup preflight
- add project devcontainer smoke check
- add native Ollama endpoint and model provider improvements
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
- align native provider licence metadata
- reject host agent and runtime launch

### Changed
- make container mode the default and reject host runtime launch
- prefer the native VS Code Ollama provider and retain custom endpoint fallback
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

