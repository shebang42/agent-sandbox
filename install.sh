#!/usr/bin/env bash
#
# One-time setup for the agent sandbox:
#   - builds the sandbox image (this also checks the prerequisites, starts the
#     container system and creates the private state dir where logins persist)
#   - links `agent-sandbox` onto your PATH (~/.local/bin)
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

chmod +x "$SCRIPT_DIR/agent-sandbox"

echo "==> Building the sandbox image (first build downloads the base image; give it a few minutes)"
"$SCRIPT_DIR/agent-sandbox" build

echo "==> Linking agent-sandbox into $BIN_DIR"
mkdir -p "$BIN_DIR"
ln -sf "$SCRIPT_DIR/agent-sandbox" "$BIN_DIR/agent-sandbox"

echo
echo "Done."
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo
     echo "NOTE: $BIN_DIR is not on your PATH yet. Add this to your shell rc:"
     echo "      export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac
echo
echo "Next steps:"
echo "  1. cd into a project under your projects root (default: ~/code, ~/dev, ~/src)"
echo "  2. Run:  agent-sandbox claude     (first run only: type /login to sign in)"
echo "  3. Or:   agent-sandbox pi"
