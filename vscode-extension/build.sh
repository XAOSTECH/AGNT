#!/usr/bin/env bash
# Build AGNT Ollama VS Code extension inside a container.
# When called from the host, proxies into agnt-host (which has npm).
# When called from inside any container, runs the build directly.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

in_container() { [[ -f /.dockerenv || -f /run/.containerenv ]]; }

if ! in_container; then
    RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
    if [[ -z "$RUNTIME" ]]; then
        command -v podman >/dev/null 2>&1 && RUNTIME="podman" || RUNTIME="docker"
    fi
    echo "[agnt-ext] proxying build into agnt-host via $RUNTIME"
    exec "$RUNTIME" exec agnt-host bash -c \
        'cd /workspace/AGNT/vscode-extension && bash build.sh'
fi

# --- running inside the container ---
cd "$SCRIPT_DIR"

echo "[agnt-ext] installing dependencies"
npm install --quiet

echo "[agnt-ext] compiling TypeScript"
npx tsc -p .

echo "[agnt-ext] packaging VSIX"
npx vsce package --no-dependencies --out agnt-ollama.vsix

echo
echo "[agnt-ext] built: $SCRIPT_DIR/agnt-ollama.vsix"
echo
echo "Install (from PRC devcontainer terminal):"
echo "  code --install-extension /workspaces/PRC/AGNT/vscode-extension/agnt-ollama.vsix"
echo "Then: Ctrl+Shift+P → Developer: Reload Window"
