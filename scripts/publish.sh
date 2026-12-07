#!/usr/bin/env bash
# Tag the release commit (HEAD), publish the npm host, then list it in the MCP
# Registry. A re-run skips each step already done.
#
#   scripts/publish.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V=$(node -p "require('./package.json').version")
PKG=$(node -p "require('./package.json').name")

# The registry matches the published package's mcpName and version against
# server.json, and finds out only after npm has taken the version for good.
FAIL=0
[ "$(node -p "require('./package.json').mcpName")" = "$(node -p "require('./server.json').name")" ] \
    || { echo "Error: package.json's mcpName is not server.json's name." >&2; FAIL=1; }
for SRV in "$(node -p "require('./server.json').version")" "$(node -p "require('./server.json').packages[0].version")"; do
    [ "$SRV" = "$V" ] || { echo "Error: server.json says $SRV, package.json $V." >&2; FAIL=1; }
done
[ "$(node -p "require('./tools.json').length" 2>/dev/null || echo 0)" -gt 0 ] \
    || { echo "Error: tools.json is empty — 'just regen'." >&2; FAIL=1; }
[ "$FAIL" -eq 0 ] || { echo "Nothing was published." >&2; exit 1; }

# --exit-code answers 2 for "no such tag"; anything else means origin was not reached.
REMOTE=0
git ls-remote --exit-code --tags origin "refs/tags/$V" >/dev/null || REMOTE=$?
case $REMOTE in
0) echo "· tag $V is on origin" ;;
2)
    if git rev-parse -q --verify "refs/tags/$V" >/dev/null; then
        if [ "$(git rev-parse "$V^{commit}")" != "$(git rev-parse HEAD)" ]; then
            echo "Error: the local tag $V names another commit than HEAD." >&2
            exit 1
        fi
    else
        git tag -a "$V" -m "$V"
    fi
    git push -q origin "refs/tags/$V" ;;
*)
    echo "Error: could not reach origin to look for tag $V." >&2
    exit 1 ;;
esac

if [ "$(npm view "$PKG@$V" version 2>/dev/null)" = "$V" ]; then
    echo "· $PKG@$V is on npm"
else
    npm publish --access public
fi
# Asks the registry first, so it does nothing once the version is listed.
"$HERE/mcp-registry.sh"
