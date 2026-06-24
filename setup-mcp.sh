#!/usr/bin/env bash
# Patches llama-mcp-server to support LLAMA_MODEL env var and configures
# Claude Desktop to use it.
set -euo pipefail

LLAMA_URL="${LLAMA_URL:-http://127.0.0.1:8080}"
LLAMA_MODEL="${LLAMA_MODEL:-}"
NPM_PREFIX="${HOME}/npm-global"
CONFIG="${HOME}/.config/Claude/claude_desktop_config.json"

usage() {
  echo "Usage: LLAMA_MODEL='MyModel' LLAMA_URL='http://...' bash setup-mcp.sh"
  echo ""
  echo "  LLAMA_MODEL  Model ID to route to (required)"
  echo "  LLAMA_URL    llama.cpp server URL (default: http://127.0.0.1:8080)"
  exit 1
}

if [[ -z "$LLAMA_MODEL" ]]; then
  echo "Error: LLAMA_MODEL is required."
  echo ""
  # Try to list available models
  if command -v curl &>/dev/null; then
    echo "Models available at ${LLAMA_URL}:"
    curl -s "${LLAMA_URL}/v1/models" 2>/dev/null \
      | python3 -c "import json,sys; [print(' -', m['id']) for m in json.load(sys.stdin).get('data',[])]" 2>/dev/null \
      || echo "  (could not reach server)"
  fi
  echo ""
  usage
fi

echo "==> Installing llama-mcp-server to ${NPM_PREFIX}"
mkdir -p "${NPM_PREFIX}"
npm config set prefix "${NPM_PREFIX}"
npm install -g llama-mcp-server

CLIENT_JS="$(find "${NPM_PREFIX}" -name "client.js" -path "*llama-mcp-server/dist*" | head -1)"
CONFIG_JS="$(find "${NPM_PREFIX}" -name "config.js" -path "*llama-mcp-server/dist*" | head -1)"

if [[ -z "$CLIENT_JS" || -z "$CONFIG_JS" ]]; then
  echo "Error: could not find llama-mcp-server dist files in ${NPM_PREFIX}"
  exit 1
fi

echo "==> Patching ${CONFIG_JS}"
# Idempotent: only patch if modelId not already present
if ! grep -q "modelId" "${CONFIG_JS}"; then
  python3 - "${CONFIG_JS}" <<'PYEOF'
import sys, re
path = sys.argv[1]
src = open(path).read()
src = src.replace(
    "serverPath: z.string().default('llama-server'),",
    "serverPath: z.string().default('llama-server'),\n    modelId: z.string().optional(),"
)
src = src.replace(
    "serverPath: process.env.LLAMA_SERVER_PATH ?? 'llama-server',",
    "serverPath: process.env.LLAMA_SERVER_PATH ?? 'llama-server',\n        modelId: process.env.LLAMA_MODEL,"
)
open(path, 'w').write(src)
print("  patched config.js")
PYEOF
else
  echo "  config.js already patched, skipping"
fi

echo "==> Patching ${CLIENT_JS}"
if ! grep -q "const modelId" "${CLIENT_JS}"; then
  python3 - "${CLIENT_JS}" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path).read()
src = src.replace(
    "    const timeout = config.timeout;",
    "    const timeout = config.timeout;\n    const modelId = config.modelId;"
)
src = src.replace(
    "                messages,\n                max_tokens: options?.max_tokens ?? 256,",
    "                messages,\n                ...(modelId && { model: modelId }),\n                max_tokens: options?.max_tokens ?? 256,"
)
open(path, 'w').write(src)
print("  patched client.js")
PYEOF
else
  echo "  client.js already patched, skipping"
fi

BINARY="${NPM_PREFIX}/bin/llama-mcp-server"
if [[ ! -f "$BINARY" ]]; then
  echo "Error: binary not found at ${BINARY}"
  exit 1
fi

echo "==> Updating Claude Desktop config: ${CONFIG}"
if [[ ! -f "$CONFIG" ]]; then
  echo '{"mcpServers":{}}' > "${CONFIG}"
fi

python3 - "${CONFIG}" "${BINARY}" "${LLAMA_URL}" "${LLAMA_MODEL}" <<'PYEOF'
import sys, json
path, binary, url, model = sys.argv[1:]
cfg = json.load(open(path))
cfg.setdefault("mcpServers", {})
cfg["mcpServers"]["local-qwen-subagent"] = {
    "command": binary,
    "args": [],
    "env": {
        "LLAMA_SERVER_URL": url,
        "LLAMA_MODEL": model
    }
}
json.dump(cfg, open(path, 'w'), indent=2)
print(f"  set model={model} url={url}")
PYEOF

echo ""
echo "Done. Restart Claude Desktop to apply changes."
echo "Test: ask Claude to use the llama_chat tool."
