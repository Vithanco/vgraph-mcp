#!/usr/bin/env bash
# The hosted image pinned swift:6.3 after VGraph moved to 6.4, and a release
# failed on Cloud Build over code every other build compiled. The image must
# build with the Swift that VGraph's .swift-version names, as CI does.
set -uo pipefail

cd "$(dirname "$0")/.."
WANT="swift:$(tr -d '[:space:]' < ../.swift-version)-noble"
HAVE=$(sed -n 's/^FROM \(swift:[^ ]*\).*/\1/p' Dockerfile)
[ "$HAVE" = "$WANT" ] || { echo "FAIL: the Dockerfile builds with $HAVE, VGraph pins $WANT" >&2; exit 1; }
