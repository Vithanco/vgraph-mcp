#!/usr/bin/env bash
# List the npm host in the MCP Registry at the version its server.json names.
#
#   scripts/mcp-registry.sh          # log in and publish, retrying; nothing to do when listed
#   scripts/mcp-registry.sh --has    # exit 0 when the registry lists that version
#
# The registry stalls a TLS handshake now and then (one connection in six, on
# 2026-11-21), so every step is retried. A publish that timed out may still have
# landed, and the registry refuses a version twice, so each attempt asks first.
set -euo pipefail

NAME=$(node -p "require('./server.json').name")
VER=$(node -p "require('./server.json').version")
REGISTRY=https://registry.modelcontextprotocol.io

listed() {
    [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 \
        "$REGISTRY/v0/servers/${NAME/\//%2F}/versions/$VER")" = 200 ]
}

if [ "${1:-}" = --has ]; then
    listed
    exit
fi

if ! command -v mcp-publisher >/dev/null 2>&1; then
    echo "· mcp-publisher not installed, so the registry entry was skipped —"
    echo "  'brew install mcp-publisher', then 'just publish-node'."
    exit 0
fi

# DNS auth, not GitHub: it is what earns the com.vithanco namespace rather than
# io.github.vithanco. The token is short-lived, so log in right before publishing.
KEY="${MCP_SIGNING_KEY:-$HOME/.config/mcp-publisher/vithanco-ed25519.pem}"
login() {
    [ -f "$KEY" ] || return 0
    mcp-publisher login dns --domain vithanco.com \
        --private-key "$(openssl pkey -in "$KEY" -outform DER | tail -c 32 | xxd -p -c 64)"
}
if [ ! -f "$KEY" ]; then
    echo "· no signing key at $KEY — using whatever session mcp-publisher holds."
    echo "  (set MCP_SIGNING_KEY if it lives elsewhere)"
fi

TRIES=${MCP_RETRIES:-4}
DELAY=${MCP_RETRY_DELAY:-15}
# The registry checks npm for the version, and one npm took a minute ago may not
# show to it yet (2026-11-28). Waiting for npm does not use up an attempt.
NPM_POLLS=${MCP_NPM_POLLS:-30}
NPM_DELAY=${MCP_NPM_DELAY:-20}
attempt=1
polls=0
while [ "$attempt" -le "$TRIES" ]; do
    if listed; then
        echo "✓ $NAME $VER is listed in the MCP Registry"
        exit 0
    fi
    echo "Publishing $NAME $VER to the MCP Registry (attempt $attempt of $TRIES)..."
    out=""
    if login && out=$(mcp-publisher publish 2>&1); then
        echo "$out"
        echo "✓ $NAME $VER is listed in the MCP Registry"
        exit 0
    fi
    echo "$out" >&2
    if [[ $out == *"was not found"* ]]; then
        if [ "$polls" -ge "$NPM_POLLS" ]; then
            echo "npm still does not show $VER to the MCP Registry after $NPM_POLLS checks." >&2
            echo "Once 'npm view' lists it, finish with 'just publish-node'." >&2
            exit 1
        fi
        polls=$((polls + 1))
        echo "· npm does not show $VER to the registry yet; waiting ${NPM_DELAY}s ($polls of $NPM_POLLS)"
        sleep "$NPM_DELAY"
        continue
    fi
    [ "$attempt" -lt "$TRIES" ] && sleep $((DELAY * attempt))
    attempt=$((attempt + 1))
done
if listed; then
    echo "✓ $NAME $VER is listed in the MCP Registry"
    exit 0
fi
echo "The MCP Registry did not take $NAME $VER after $TRIES attempts." >&2
echo "npm has it; finish with 'just publish-node', which goes straight to the registry." >&2
exit 1
