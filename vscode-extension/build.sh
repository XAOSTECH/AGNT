#!/usr/bin/env bash
# Build AGNT Ollama VS Code extension and produce a .vsix package.
# Run from any location; script resolves its own directory.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "[agnt-ext] installing dependencies"
npm install --quiet

echo "[agnt-ext] compiling TypeScript"
npx tsc -p .

echo "[agnt-ext] packaging VSIX"
npx vsce package --no-dependencies --out agnt-ollama.vsix

echo "[agnt-ext] built: $SCRIPT_DIR/agnt-ollama.vsix"
echo
echo "Install with:"
echo "  code --install-extension $SCRIPT_DIR/agnt-ollama.vsix"
echo "Then: Ctrl+Shift+P → Developer: Reload Window"
